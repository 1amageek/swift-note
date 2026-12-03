import CoreGraphics
import Foundation
import NoteCore
import Observation
import Synchronization
import SwiftUI

/// Apple Pencil ink on a `Note` (Ink SPEC). The app keeps one in its state, sets the
/// input (tool or eraser), and hands it its strokes with `Note.noteInk(_:strokes:onEdit:)`:
///
/// ```swift
/// @State private var ink = InkLayer()
///
/// Note {
///     NoteContents(items, frame: \.frame) { item in ItemView(item) }
/// }
/// .noteInk(ink, strokes: model.strokes) { edit in model.apply(edit) }
/// ```
///
/// Committed strokes are drawn in the note's Canvas pass from raster tiles (I-R-1); the
/// stroke being drawn is drawn by a UIKit layer on iOS (I-R-4). The app owns and
/// persists the strokes; each user operation arrives as one `InkEdit` (I-D-5).
@MainActor
@Observable
public final class InkLayer {

    /// What Pencil does: draw with a tool, erase, or nothing.
    public var input: InkInput = .draw(.pen())
    /// Fingers draw too (one finger draws; two fingers still pan and zoom). iOS.
    public var allowsFingerDrawing = false {
        didSet {
            #if os(iOS)
            // The recognizer only sees the touch types it allows: it must learn of the
            // change now, not on its next reset (which never comes if it saw no touch).
            platform?.recognizer.updateAllowedTouchTypes()
            #endif
        }
    }
    /// The mouse or trackpad draws and erases instead of selecting and moving contents
    /// (an app's drawing mode). macOS.
    public var allowsPointerDrawing = false
    /// Where committed ink is drawn relative to the contents.
    public let placement: NoteLayer.Placement
    /// How long an ended stroke waits for estimated values (force, angles, location) to
    /// be updated before it is committed with the values it has (I-IN-4, O-INK-4).
    public var estimatedUpdateTimeout: Duration = .milliseconds(500)

    /// Lets the app take a Pencil stroke at its start (world point, content under it):
    /// returning true reports the stroke through `onClaimedStroke` instead of drawing it
    /// (I-IN-8).
    @ObservationIgnored public var claimsStroke: (@MainActor (CGPoint, NoteHit?) -> Bool)?
    @ObservationIgnored public var onClaimedStroke: (@MainActor (InkClaimedStroke) -> Void)?
    /// Double tap and squeeze, with the user's preferred action (I-IN-10).
    @ObservationIgnored public var onPencilAction: (@MainActor (InkPencilAction) -> Void)?
    /// Pencil hover over the surface, nil when it leaves (I-IN-10).
    @ObservationIgnored public var onHover: (@MainActor (InkHover?) -> Void)?
    /// A tile could not be rasterized; its region keeps being drawn as vectors.
    @ObservationIgnored public var onRenderFailure: (@MainActor (InkRasterError) -> Void)?

    /// Read by the Canvas pass; bumped when a tile lands.
    private(set) var tileRevision = 0

    @ObservationIgnored let index = InkIndex()
    /// The app's strokes the index was last brought to.
    @ObservationIgnored private var lastSnapshot: AnyObject?
    @ObservationIgnored let tiles: InkTileCache
    @ObservationIgnored var editHandler: ((InkEdit) -> Void)?
    @ObservationIgnored private(set) var host: NoteInputHost?
    /// Whether the Pencil measures force, learned from committed strokes (I-D-7); nil
    /// until a stroke with force values was committed.
    @ObservationIgnored private(set) var measuresForce: Bool?
    /// The stroke or eraser drag in progress.
    @ObservationIgnored private(set) var capture: InkStrokeCapture?
    /// The edit handler when `capture` began: its edit goes there (I-IN-11).
    @ObservationIgnored private var captureHandler: ((InkEdit) -> Void)?
    /// Ended strokes whose edit is not emitted yet, in drawing order: they wait for their
    /// estimated values or for a stroke before them (I-IN-11).
    @ObservationIgnored private(set) var settling: [(capture: InkStrokeCapture, handler: ((InkEdit) -> Void)?)] = []
    /// Committed strokes still shown by the live layer until a pass draws them.
    @ObservationIgnored private(set) var handoffs: [UUID: InkStrokeCapture] = [:]
    /// The eraser of the drag in progress.
    @ObservationIgnored private var eraser: InkEraser?
    /// Strokes the current stroke-eraser drag will remove, in marking order.
    @ObservationIgnored private(set) var eraserMarks: [UUID] = []
    /// What a pixel-eraser drag leaves of each stroke it touched (parameter ranges).
    @ObservationIgnored private(set) var eraserRemaining: [UUID: [ClosedRange<Double>]] = [:]
    /// The erased parts of each touched stroke, shown dimmed (I-E-8).
    @ObservationIgnored private var eraserDimmed: [UUID: Path] = [:]
    /// The zoom at the drag's start (I-E-1).
    @ObservationIgnored private var eraserZoom: CGFloat = 1
    /// The eraser's last disc: each move erases along the hull from it.
    @ObservationIgnored private var eraserDisc: InkErasing.Disc?
    @ObservationIgnored private let drawn = DrawnStrokes()
    @ObservationIgnored var liveRenderer: (any InkLiveRendering)?
    #if os(iOS) || os(macOS)
    @ObservationIgnored var platform: InkPlatformInput?
    #endif

    /// - Parameter maximumTiles: the tile cache bound (I-R-7); at least twice a full
    ///   screen of tiles (an 11-inch iPad needs about 30 at 512 px).
    public init(placement: NoteLayer.Placement = .belowContents, maximumTiles: Int = 96) {
        self.placement = placement
        tiles = InkTileCache(maximumTiles: maximumTiles)
        tiles.onTileRendered = { [weak self] in self?.tileRevision &+= 1 }
        tiles.onFailure = { [weak self] error in self?.onRenderFailure?(error) }
    }

    // MARK: - Queries (I-Q-1, I-Q-2)

    /// IDs of the strokes whose bounds meet a world rectangle, in drawing order.
    public func strokes(intersecting rect: CGRect) -> [UUID] {
        index.ids(intersecting: rect)
    }

    /// IDs of the strokes drawn within `distance` of a world point, in drawing order.
    public func strokes(near point: CGPoint, within distance: CGFloat) -> [UUID] {
        index.ids(near: point, within: distance)
    }

    /// Bounds of all strokes; nil when there are none.
    public var bounds: CGRect? { index.bounds }

    /// Bounds of one stroke as drawn.
    public func bounds(of id: UUID) -> CGRect? { index.entries[id]?.bounds }

    /// An image of a world region at `scale` pixels per world point, rendered off the main
    /// actor with the geometry the screen uses (I-R-9).
    public func image(of region: CGRect, scale: CGFloat, colorScheme: ColorScheme = .light) async throws -> CGImage {
        let size = try Self.pixelSize(of: region, scale: scale)
        let items = index.ids(intersecting: region).compactMap { id -> (path: Path, color: CGColor)? in
            guard let entry = index.entries[id] else { return nil }
            return (entry.path, entry.stroke.color.cgColor(in: colorScheme))
        }
        let task = Task.detached(priority: .userInitiated) {
            try InkRasterizer.render(items, rect: region, pixelWidth: size.width, pixelHeight: size.height)
        }
        return try await task.value
    }

    /// An image of the given strokes in a world region (I-R-9), whether or not a layer
    /// shows them: for example a preview saved right after an edit, before a pass has
    /// drawn it. Rendered off the main actor with the geometry the screen uses.
    public nonisolated static func image<Strokes: Collection & Sendable>(
        of strokes: Strokes,
        in region: CGRect,
        scale: CGFloat,
        colorScheme: ColorScheme = .light
    ) async throws -> CGImage where Strokes.Element == InkStroke {
        let size = try pixelSize(of: region, scale: scale)
        let task = Task.detached(priority: .userInitiated) {
            let items = strokes.compactMap { stroke -> (path: Path, color: CGColor)? in
                guard InkOutline.bounds(of: stroke).intersects(region) else { return nil }
                return (InkOutline.path(for: stroke), stroke.color.cgColor(in: colorScheme))
            }
            return try InkRasterizer.render(items, rect: region, pixelWidth: size.width, pixelHeight: size.height)
        }
        return try await task.value
    }

    /// The world bounds of the given strokes as drawn (I-Q-1); nil when there are none.
    public nonisolated static func bounds<Strokes: Collection>(of strokes: Strokes) -> CGRect? where Strokes.Element == InkStroke {
        strokes.reduce(nil) { (bounds: CGRect?, stroke) in
            let rect = InkOutline.bounds(of: stroke)
            return bounds.map { $0.union(rect) } ?? rect
        }
    }

    private nonisolated static func pixelSize(of region: CGRect, scale: CGFloat) throws -> (width: Int, height: Int) {
        guard region.width > 0, region.height > 0, region.width.isFinite, region.height.isFinite,
              scale.isFinite, scale > 0 else { throw InkRasterError.invalidSize }
        let width = Int((region.width * scale).rounded(.up)), height = Int((region.height * scale).rounded(.up))
        guard width > 0, height > 0, width <= 16_384, height <= 16_384 else { throw InkRasterError.invalidSize }
        return (width, height)
    }

    // MARK: - Canvas pass (N-LAYER-1)

    /// The layer's drawing for one pass: brings the index to the app's strokes, plans
    /// tiles for the visible region, and records which handed-off strokes it shows.
    func drawing<Strokes: RandomAccessCollection<InkStroke>>(
        strokes snapshot: InkStrokesSnapshot<Strokes>, context: NoteLayerContext
    ) -> NoteLayerDrawing {
        _ = tileRevision
        tiles.configure(displayScale: context.displayScale, colorScheme: context.colorScheme)
        // The app's strokes are compared only when the app gave a new snapshot, not on
        // every frame of a pan (NF-PERF-1).
        if lastSnapshot !== snapshot {
            lastSnapshot = snapshot
            let changes = index.sync(snapshot.strokes)
            tiles.noteChanges(added: changes.added, removed: changes.removed)
            settleHandoffs()
        }

        let scheme = context.colorScheme
        let plan = tiles.plan(visible: context.visibleWorld, zoom: context.viewport.zoom, index: index)
        let images = plan.images
        let regions = plan.vectorRegions.map { rect in
            (rect, index.ids(intersecting: rect).compactMap { id in
                index.entries[id].map { ($0.path, $0.stroke.color.color(in: scheme)) }
            })
        }
        let pendingIDs = index.ordered(plan.pending)
        let pending = pendingIDs.compactMap { id in index.entries[id].map { ($0.path, $0.stroke.color.color(in: scheme)) } }
        var area = Path()
        for item in images { area.addRect(item.clip ?? item.rect) }
        let imageArea = area
        let shown = handoffs.filter { $0.value.applied == true && index.entries[$0.key] != nil }.map(\.key)
        let drawn = drawn

        return NoteLayerDrawing { [weak self] context in
            for item in images {
                var tileContext = context
                if let clip = item.clip { tileContext.clip(to: Path(clip)) }
                tileContext.draw(Image(decorative: item.image, scale: 1), in: item.rect)
            }
            for (rect, items) in regions {
                var regionContext = context
                regionContext.clip(to: Path(rect))
                for (path, color) in items { regionContext.fill(path, with: .color(color)) }
            }
            // Strokes added since their tile's image: over the images only, so a stroke in
            // a vector region is not filled twice (translucent markers would darken).
            if !pending.isEmpty {
                var pendingContext = context
                pendingContext.clip(to: imageArea)
                for (path, color) in pending { pendingContext.fill(path, with: .color(color)) }
            }
            if !shown.isEmpty, drawn.add(shown) {
                Task { @MainActor [weak self] in self?.passDrew(drawn.take()) }
            }
        }
    }

    /// The app's strokes after an edit: a handed-off stroke the app stored waits for a
    /// pass; one it did not store leaves the live layer (I-R-4).
    private func settleHandoffs() {
        for (id, capture) in handoffs where capture.applied == nil {
            answer(id, present: index.entries[id] != nil)
        }
    }

    private func answer(_ id: UUID, present: Bool) {
        guard var capture = handoffs[id] else { return }
        let effects = capture.appApplied(present: present)
        update(capture, effects: effects)
    }

    func passDrew(_ ids: Set<UUID>) {
        for id in ids {
            guard var capture = handoffs[id] else { continue }
            let effects = capture.passDrew()
            update(capture, effects: effects)
        }
    }

    private func update(_ capture: InkStrokeCapture, effects: [InkStrokeCapture.Effect]) {
        handoffs[capture.id] = capture.phase == .done ? nil : capture
        if effects.contains(.clearLive) { refreshLive() }
    }

    // MARK: - Input (I-IN-1..I-IN-9), in screen points of the surface

    /// A Pencil (or allowed finger) touch began. Returns false when ink does not take it
    /// (a content takes it, or the input is off), so the touch goes to the surface.
    @discardableResult
    func began(_ first: InkCapturedSample) -> Bool {
        guard capture == nil, let host else { return false }
        let viewport = host.viewport
        let world = worldSample(first, viewport: viewport)
        let hit = host.content(at: world.sample.location)
        let blocked = input == .none || hit?.takesPencil == true
        let claimed = !blocked && (claimsStroke?(world.sample.location, hit) ?? false)
        var next: InkStrokeCapture
        var erasing = false
        switch input {
        case .draw(let tool):
            next = InkStrokeCapture(kind: tool.kind, color: tool.color, width: tool.width / Double(max(viewport.zoom, 0.0001)))
        case .erase(let tool):
            next = InkStrokeCapture(kind: .pen, color: .black, width: 0)
            erasing = true
            eraser = tool
            eraserZoom = max(viewport.zoom, 0.0001)
            eraserMarks = []
            eraserRemaining = [:]
            eraserDimmed = [:]
            eraserDisc = nil
        case .none:
            next = InkStrokeCapture(kind: .pen, color: .black, width: 0)
        }
        let effects = next.begin(world, blocked: blocked, claimed: claimed, erasing: erasing)
        if blocked {
            return false
        }
        // The eraser acts on what is drawn, also on strokes still waiting (I-IN-11).
        if erasing { commitSettling() }
        capture = next
        captureHandler = editHandler
        perform(effects)
        if erasing { erase(at: world.sample) }
        return true
    }

    func moved(_ measured: [InkCapturedSample], predicted: [InkCapturedSample]) {
        guard let phase = capture?.phase, let host else { return }
        let viewport = host.viewport
        let world = measured.map { worldSample($0, viewport: viewport) }
        if phase == .active(.eraser) {
            for sample in world { erase(at: sample.sample) }
            refreshLive()
            return
        }
        // In place: a copy of the capture would copy its samples on every event.
        let effects = capture?.move(world, predicted: predicted.map { worldSample($0, viewport: viewport).sample }) ?? []
        perform(effects)
    }

    /// Updated estimated values for the sample with `updateIndex`, in screen points.
    func updated(_ updateIndex: Int, with values: InkCapturedSample, final: Bool) {
        guard let host else { return }
        let world = worldSample(values, viewport: host.viewport).sample
        if let waiting = settling.firstIndex(where: { $0.capture.expectsUpdate(updateIndex) }) {
            _ = settling[waiting].capture.update(updateIndex, with: world, final: final)
            emitSettled()
        } else if capture != nil {
            // A turn brings several updates: they are drawn together (I-R-4).
            let effects = capture?.update(updateIndex, with: world, final: final) ?? []
            if effects.contains(.showLive) { liveRenderer?.setNeedsRender() }
        }
    }

    func noLongerExpected(_ updateIndex: Int) {
        if let waiting = settling.firstIndex(where: { $0.capture.expectsUpdate(updateIndex) }) {
            _ = settling[waiting].capture.noLongerExpected(updateIndex)
            emitSettled()
        } else if capture != nil {
            let effects = capture?.noLongerExpected(updateIndex) ?? []
            perform(effects)
        }
    }

    func ended() {
        guard var current = capture else { return }
        let erasing = current.phase == .active(.eraser)
        let effects = current.end()
        if erasing {
            capture = current
            perform(effects)
            finishErasing(commit: true)
            return
        }
        capture = nil
        let isStroke = current.phase == .ended || current.phase == .committed
        // The stroke waits its turn, so the next touch can begin now (I-IN-11).
        if isStroke { settling.append((current, captureHandler)) }
        captureHandler = nil
        perform(effects)
        guard isStroke else { return }
        emitSettled()
        if current.phase == .ended {
            let id = current.id
            let timeout = estimatedUpdateTimeout
            Task { [weak self] in
                do { try await Task.sleep(for: timeout) } catch { return }
                self?.timeOut(id)
            }
        }
    }

    func cancelled() {
        guard var current = capture else { return }
        let erasing = current.phase == .active(.eraser)
        let effects = current.cancel()
        capture = nil
        captureHandler = nil
        perform(effects)
        if erasing { finishErasing(commit: false) }
        refreshLive()
    }

    func timeOut(_ id: UUID) {
        guard let waiting = settling.firstIndex(where: { $0.capture.id == id }) else { return }
        _ = settling[waiting].capture.timeout()
        emitSettled()
    }

    /// Commits every waiting stroke with the values it has (I-IN-11).
    private func commitSettling() {
        for index in settling.indices { _ = settling[index].capture.timeout() }
        emitSettled()
    }

    /// Emits the edits of the strokes that settled, in drawing order, up to the first that
    /// still waits.
    private func emitSettled() {
        while let first = settling.first, first.capture.phase == .committed {
            settling.removeFirst()
            handOff(first.capture)
            first.handler?(.add(first.capture.stroke))
        }
    }

    /// A committed stroke is shown by the live layer until a pass draws it. The next pass
    /// tells whether the app stored it; if no pass comes (the app changed nothing), the
    /// answer is taken after `estimatedUpdateTimeout`.
    private func handOff(_ current: InkStrokeCapture) {
        if let measured = current.measuresForce { measuresForce = measured }
        handoffs[current.id] = current
        refreshLive()
        let id = current.id
        let wait = estimatedUpdateTimeout
        Task { [weak self] in
            do { try await Task.sleep(for: wait) } catch { return }
            guard let self, self.handoffs[id]?.applied == nil else { return }
            self.answer(id, present: self.index.entries[id] != nil)
        }
    }

    /// Erases along the eraser's path since its last sample, so a fast drag misses
    /// nothing between samples (I-E-2).
    private func erase(at sample: InkSample) {
        guard let eraser else { return }
        let radius = CGFloat(eraser.width / 2 * eraser.sizeFactor(altitude: sample.altitude)) / eraserZoom
        let disc = InkErasing.Disc(center: sample.location, radius: radius)
        defer { eraserDisc = disc }
        guard eraser.erasesParts else {
            // The stroke eraser: whole strokes along the segment (I-E-4).
            let found = eraserDisc.map { index.ids(alongSegmentFrom: $0.center, to: disc.center, within: radius) }
                ?? index.ids(near: disc.center, within: radius)
            for id in found where !eraserMarks.contains(id) {
                eraserMarks.append(id)
            }
            return
        }
        let discs = eraserDisc.map { InkErasing.discs(from: $0, to: disc) } ?? [disc]
        var changed = Set<UUID>()
        for disc in discs {
            for id in index.ids(near: disc.center, within: disc.radius) {
                guard let stroke = index.entries[id]?.stroke else { continue }
                let left = eraserRemaining[id] ?? [InkErasing.domain(of: stroke)]
                guard !left.isEmpty else { continue }
                let touched = InkErasing.touched(stroke, by: disc)
                guard !touched.isEmpty else { continue }
                let next = InkErasing.subtract(touched, from: left)
                if next != left || eraserRemaining[id] == nil {
                    eraserRemaining[id] = next
                    changed.insert(id)
                }
            }
        }
        for id in changed {
            guard let stroke = index.entries[id]?.stroke, let left = eraserRemaining[id] else { continue }
            eraserDimmed[id] = InkErasing.erasedPath(of: stroke, remaining: left)
        }
    }

    /// One edit per drag with the touched strokes still stored, in the app's order:
    /// `erase` for the stroke eraser (I-E-4), `split` for the pixel kinds (I-E-5).
    private func finishErasing(commit: Bool) {
        let marks = Set(eraserMarks)
        let remaining = eraserRemaining
        let erasesParts = eraser?.erasesParts == true
        eraser = nil
        eraserMarks = []
        eraserRemaining = [:]
        eraserDimmed = [:]
        eraserDisc = nil
        capture = nil
        let handler = captureHandler
        captureHandler = nil
        refreshLive()
        guard commit else { return }
        if erasesParts {
            let splits = index.order.compactMap { id -> InkSplit? in
                guard let left = remaining[id], let stroke = index.entries[id]?.stroke else { return nil }
                return InkSplit(original: stroke, pieces: InkErasing.pieces(of: stroke, remaining: left))
            }
            guard !splits.isEmpty else { return }
            handler?(.split(splits))
            return
        }
        guard !marks.isEmpty else { return }
        let strokes = index.order.filter(marks.contains).compactMap { index.entries[$0]?.stroke }
        guard !strokes.isEmpty else { return }
        handler?(.erase(strokes))
    }

    private func perform(_ effects: [InkStrokeCapture.Effect]) {
        for effect in effects {
            switch effect {
            case .claim: host?.claimInput()
            case .release: host?.releaseInput()
            case .showLive, .clearLive: refreshLive()
            // A stroke's edit goes out in its turn (`emitSettled`).
            case .emit: break
            case .report(let phase): onClaimedStroke?(phase)
            }
        }
    }

    // MARK: - Live layer (I-R-4)

    /// Strokes the live layer shows now: committed ones awaiting a pass, those waiting for
    /// their values, then the one in progress with its prediction. Eraser marks are shown
    /// dimmed.
    var liveStrokes: [(id: UUID, samples: [InkSample], kind: InkKind, color: InkColor, width: Double)] {
        var result = handoffs.values.filter(\.showsLive).sorted { $0.id.uuidString < $1.id.uuidString }
            .map { ($0.id, $0.samples, $0.kind, $0.color, $0.width) }
        for capture in settling.map(\.capture) + (capture.map { [$0] } ?? []) where capture.showsLive {
            var samples = capture.predicted.isEmpty ? capture.samples : capture.samples + capture.predicted
            // Force is still captured (a Pencil with pressure is recognized at its commit),
            // but a Pencil known to measure none is drawn as it will be committed (I-D-7).
            if measuresForce == false {
                for index in samples.indices { samples[index].force = nil }
            }
            result.append((capture.id, samples, capture.kind, capture.color, capture.width))
        }
        return result
    }

    /// What the eraser drag will remove, in world space: whole marked strokes, or the
    /// erased parts of touched ones (I-E-8). Strokes the app removed meanwhile are left out.
    var dimmedPaths: [Path] {
        if eraser?.erasesParts == true {
            // The touched strokes only, in drawing order; ones the app removed are left out.
            return index.ordered(Set(eraserDimmed.keys)).compactMap { eraserDimmed[$0] }
        }
        return eraserMarks.compactMap { index.entries[$0]?.path }
    }

    private func refreshLive() {
        liveRenderer?.render()
    }

    /// What the live layer draws now; nil without a surface.
    var liveContent: InkLiveContent? {
        host.map { InkLiveContent(strokes: liveStrokes, dimmed: dimmedPaths, viewport: $0.viewport) }
    }

    private func worldSample(_ captured: InkCapturedSample, viewport: Viewport) -> InkCapturedSample {
        var sample = captured.sample
        sample.location = viewport.screenToWorld(sample.location)
        return InkCapturedSample(sample: sample, updateIndex: captured.updateIndex)
    }

    // MARK: - Installation (N-INPUT-1)

    func attach(_ host: NoteInputHost) {
        // The old surface may go away after the new one comes.
        if let old = self.host, old !== host { detach(old) }
        self.host = host
    }

    func detach(_ host: NoteInputHost) {
        guard self.host === host else { return }
        if capture != nil { cancelled() }
        commitSettling()
        self.host = nil
    }
}

extension InkLayer: NoteInputExtension {
    public nonisolated func install(in host: NoteInputHost) {
        MainActor.assumeIsolated {
            attach(host)
            #if os(iOS) || os(macOS)
            installPlatformInput(in: host)
            #endif
        }
    }

    public nonisolated func uninstall(from host: NoteInputHost) {
        MainActor.assumeIsolated {
            #if os(iOS) || os(macOS)
            uninstallPlatformInput(from: host)
            #endif
            detach(host)
        }
    }
}

/// What the live layer draws.
struct InkLiveContent {
    var strokes: [(id: UUID, samples: [InkSample], kind: InkKind, color: InkColor, width: Double)]
    var dimmed: [Path]
    var viewport: Viewport
}

/// Draws the live layer (I-R-4); the platform adapters implement it with Core Animation.
@MainActor
protocol InkLiveRendering: AnyObject {
    /// Draws the layer's `liveContent` now.
    func render()
    /// Draws it once at the end of this main-thread turn, unless `render` comes first.
    func setNeedsRender()
}

/// Which handed-off strokes a Canvas pass drew: written by the renderer (any thread),
/// taken on the main actor.
final class DrawnStrokes: Sendable {
    private let ids = Mutex<Set<UUID>>([])

    /// Adds drawn strokes; true when the set was empty (the caller schedules a take).
    func add(_ drawn: [UUID]) -> Bool {
        ids.withLock { set in
            let wasEmpty = set.isEmpty
            set.formUnion(drawn)
            return wasEmpty
        }
    }

    func take() -> Set<UUID> {
        ids.withLock { set in
            defer { set = [] }
            return set
        }
    }
}

/// A Pencil double tap or squeeze (I-IN-10).
public struct InkPencilAction: Sendable, Equatable {
    public enum Gesture: Sendable, Equatable { case tap, squeeze }
    public enum Preference: Sendable, Equatable {
        case ignore, switchEraser, switchPrevious, showColorPalette, showInkAttributes, showContextualPalette, runSystemShortcut, other
    }
    public let gesture: Gesture
    /// The action the user chose in Settings.
    public let preference: Preference
    /// Where the Pencil hovered when it happened, in world space, if it did.
    public let hoverLocation: CGPoint?
}

/// Pencil hover (I-IN-10).
public struct InkHover: Sendable, Equatable {
    public let location: CGPoint
    /// 1 at the maximum detected distance, approaching 0 near the screen.
    public let zOffset: Double
}

/// The app's strokes as given by one evaluation of its body; identity tells whether they
/// may have changed.
final class InkStrokesSnapshot<Strokes: RandomAccessCollection<InkStroke>> {
    let strokes: Strokes

    init(_ strokes: Strokes) {
        self.strokes = strokes
    }
}
