import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

/// The per-frame part of a note: reads the live viewport and the pointer interaction,
/// runs residency for the visible region, and draws through one Canvas.
///
/// Its inputs from `Note` change only when the app's data changes (`indexRevision`).
/// Viewport changes reach it through `SurfaceState` and never re-run `ContentIndex.sync`
/// or the app's content view bodies (I-1).
struct NoteSurface<ID: Hashable & Sendable>: View {

    /// Changes when a pass leaves admissions pending, so `.task(id:)` restarts the pump.
    private struct PumpKey: Hashable {
        let generation: Int
    }

    /// Delay before the next admission pass, about one frame at 120 Hz.
    static var admissionPassDelay: Duration { .milliseconds(8) }

    /// The declared collections (Stage 3a); `index` names each content's collection.
    let sources: [ContentSource<ID>]
    let index: ContentIndex<ID>
    let indexRevision: Int
    let residency: Residency<ID>
    let state: SurfaceState<ID>
    let configuration: NoteConfiguration
    let connectors: ConnectorIndex<ID>
    let connectionRule: (NoteConnection<ID>) -> Bool
    /// The app's selection drawing; nil draws nothing.
    let decoration: (@Sendable (inout GraphicsContext, NoteSelectionContext<ID>) -> Void)?
    /// Controls the app places near the selection.
    let accessory: ((NoteSelectionContext<ID>) -> AnyView)?
    /// World layers (N-LAYER-1), in the order the app added them.
    let layers: [NoteLayer]
    /// External drops the app takes (T-2).
    var drop: DropHandling?
    /// App views on selected connectors (T-6).
    var connectorAccessory: ((NoteConnectorAccessoryContext<ID>) -> AnyView)?
    /// Screen-fixed app views (T-7).
    var overlays: [(alignment: Alignment, view: AnyView)] = []
    /// The affordance layer (Stage 3i UI-1).
    var affordances: (NoteAffordanceContext<ID>) -> AnyView = { AnyView(NoteStandardAffordances($0)) }

    struct DropHandling {
        let types: [UTType]
        let handler: (NoteDrop<ID>) -> Bool
    }

    /// The collection and offset of the content at `position` of the index (A-4).
    private func source(_ position: Int) -> (source: ContentSource<ID>, offset: Int) {
        (sources[index.sourceIndices[position]], index.dataOffsets[position])
    }

    /// True between the first change and the end of a pointer gesture.
    @State private var isPointerDown = false
    /// The current press was reported as a double click: its release is no single tap.
    @State private var pressWasDoubleClick = false
    /// The content whose drag region is being dragged and the region at the drag's start
    /// (T-5): its handle stays while it moves, also after its live view went away.
    @State private var regionDrag: (id: ID, region: CGRect)?
    /// Reset by SwiftUI when a region drag ends or is cancelled.
    @GestureState private var isRegionGestureActive = false
    /// Reset by SwiftUI when the gesture ends or is cancelled.
    @GestureState private var isGestureActive = false
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // What a hold without a rectangle finds empty, read from this declaration (SPEC, Holding Empty
        // Space). The reader holds this surface and so the state: it is dropped when the
        // surface goes away, so the state does not keep itself.
        let surface = self
        state.isEmptyAt = { world in surface.isEmpty(at: world) }
        return GeometryReader { proxy in
            self.surface(size: proxy.size)
                .onChange(of: proxy.size, initial: true) { _, size in state.surfaceSize = size }
        }
        .onAppear { state.isEmptyAt = { world in surface.isEmpty(at: world) } }
        .onDisappear { state.isEmptyAt = { _ in false } }
    }

    /// Nothing the user presses lies at a world point: no port, start area, content or
    /// connector (the order a press looks in).
    private func isEmpty(at world: CGPoint) -> Bool {
        guard configuration.allowsContentInteraction else { return false }
        let viewport = state.viewport
        let editing = state.editing
        if targeting.declaredPort(at: world, zoom: viewport.zoom, editing: editing) != nil { return false }
        if targeting.startArea(at: world, zoom: viewport.zoom, editing: editing) != nil { return false }
        if case .empty = target(at: world, viewport: viewport) { return true }
        return false
    }

    private func surface(size: CGSize) -> some View {
        let viewport = state.viewport
        let machine = state.machine
        let editing = state.editing
        _ = state.admissionTick
        _ = state.frameMotionTick

        let visibleWorld = viewport.screenToWorld(CGRect(origin: .zero, size: size))
        let enterRect = visibleWorld.insetBy(
            dx: -visibleWorld.width * configuration.enterMargin,
            dy: -visibleWorld.height * configuration.enterMargin
        )
        let leaveRect = visibleWorld.insetBy(
            dx: -visibleWorld.width * configuration.leaveMargin,
            dy: -visibleWorld.height * configuration.leaveMargin
        )

        // Value captures keep this pass consistent even if the index is rebuilt later.
        let ids = index.ids
        let frames = index.frames
        let offsets = index.dataOffsets
        let sourceIndices = index.sourceIndices
        let positionByID = index.positionByID

        let visible = residency.update(
            ids: ids,
            frames: frames,
            leaveBand: index.positions(intersecting: leaveRect),
            enterRect: enterRect,
            visibleRect: visibleWorld,
            admissions: configuration.admissionsPerPass
        )

        // M-1, M-4: contents on their way to the app's frames; while the user drags, those
        // that do not move with the drag (Stage 3n MD-2).
        let dragged: Set<ID>? = switch machine.mode {
        case .idle: []
        case .drag(let drag): Set(drag.start.map(\.id))
        case .rectangle, .connect, .joint, .resize: nil
        }
        var motion: [ID: CGRect] = [:]
        if !reduceMotion, let dragged {
            motion = state.motionFrames { id in positionByID[id].map { frames[$0] } }
            for id in dragged { motion[id] = nil }
        }
        // Live contents (L-2): who draws each registered one this pass.
        let overrides = machine.overrides.merging(motion) { operation, _ in operation }
        let live = liveState(editing: editing, overrides: overrides, frames: frames, positionByID: positionByID, offsets: offsets,
                             resident: residency.resident, visibleWorld: visibleWorld, zoom: viewport.zoom)

        // Stage 3s DL-2: a move the drag layer shows is drawn there, not here.
        let liftPlan = DragLiftPlan.of(machine.mode, index: index) { live.overlayOwned.contains($0) }
        let lifted: Set<ID> = liftPlan.flatMap { state.liftShown == $0.key ? $0.ids : nil } ?? []
        // Contents being dragged or resized are drawn by the interaction layer only; the
        // edited content and contents the overlay shows are drawn by their live views only.
        let drawnOperation = Self.interactionLayout(Self.interactionLayout(machine.mode, index: index), excluding: lifted)
        let operation = motion.isEmpty
            ? drawnOperation
            : Self.combined(
                motion: Self.interactionLayout(Self.motionLayout(motion, index: index, near: enterRect), excluding: dragged ?? []),
                operation: drawnOperation
            )
        var interaction = Self.interactionLayout(operation, excluding: live.overlayOwned)
        if let layout = interaction, index.hasRotation {
            // The layer holds the rotated contents (Stage 3b RT-2).
            let bounds = layout.entries.reduce(CGRect.null) { $0.union(RotatedFrame($1.frame, angle: angle($1.id)).bounds) }
            interaction = InteractionLayout(entries: layout.entries, bounds: bounds, translation: layout.translation)
        }
        var hidden = Set(interaction?.entries.map(\.id) ?? []).union(live.overlayOwned).union(lifted)
        if let editing, positionByID[editing] != nil {
            hidden.insert(editing)
        }
        var readyPositions: [Int] = []
        readyPositions.reserveCapacity(residency.ready.count)
        for id in residency.ready where !hidden.contains(id) {
            guard let position = positionByID[id] else {
                preconditionFailure("Residency invariant violated: a ready content is missing from the index")
            }
            readyPositions.append(position)
        }
        // Chunk bounds hold the rotated contents (Stage 3b RT-2).
        let rotations = index.rotations
        let hasRotation = index.hasRotation
        func placement(_ position: Int) -> RotatedFrame {
            RotatedFrame(frames[position], angle: hasRotation ? rotations[position] : 0)
        }
        let plan = ChunkPlan(
            positions: readyPositions, frames: index.bounds, sourceIndices: sourceIndices, dataOffsets: offsets,
            contentsPerChunk: configuration.contentsPerChunk, isBehindConnectors: index.isBehindConnectors
        )

        var layerFrames: [RotatedFrame] = []
        var chunks: [RenderSnapshot.Layer] = []
        var chunksBehind: [RenderSnapshot.Layer] = []
        for chunk in plan.chunks where chunk.bounds.intersects(visibleWorld) {
            let start = layerFrames.count
            for position in chunk.positions {
                layerFrames.append(placement(position))
            }
            let layer = RenderSnapshot.Layer(tag: chunk.key, origin: chunk.bounds.origin, frames: start..<layerFrames.count)
            if chunk.isBehindConnectors { chunksBehind.append(layer) } else { chunks.append(layer) }
        }
        // Z-3: the contents behind the connectors are a layer of their own, below the
        // connectors attached to what the operation draws.
        func isBehind(_ id: ID) -> Bool { positionByID[id].map(index.isBehindConnectors) ?? false }
        let interactionParts: [(tag: Int, entries: [(id: ID, frame: CGRect)])] = interaction.map { layout in
            [(NoteRenderer.interactionBehindTag, layout.entries.filter { isBehind($0.id) }),
             (NoteRenderer.interactionTag, layout.entries.filter { !isBehind($0.id) })].filter { !$0.1.isEmpty }
        } ?? []
        var interactionLayers: [Int: RenderSnapshot.Layer] = [:]
        if let interaction {
            for part in interactionParts {
                let start = layerFrames.count
                for entry in part.entries {
                    layerFrames.append(RotatedFrame(
                        entry.frame.offsetBy(dx: interaction.translation.width, dy: interaction.translation.height), angle: angle(entry.id)
                    ))
                }
                interactionLayers[part.tag] = .init(
                    tag: part.tag,
                    origin: CGPoint(
                        x: interaction.bounds.minX + interaction.translation.width,
                        y: interaction.bounds.minY + interaction.translation.height
                    ),
                    frames: start..<layerFrames.count
                )
            }
        }
        let readySet = residency.readySet
        var placeholders: [RotatedFrame] = []
        var placeholdersBehind: [RotatedFrame] = []
        for position in visible where !readySet.contains(ids[position]) && !hidden.contains(ids[position]) {
            if index.isBehindConnectors(position) {
                placeholdersBehind.append(placement(position))
            } else {
                placeholders.append(placement(position))
            }
        }

        let jointOverrides = machine.jointOverrides
        _ = state.ports.revision
        // An operation's contents behind the connectors would cover the connectors at rest
        // below them, so those attached to any content of the operation (also one a live
        // view draws) are lifted with it.
        let liftsConnectors = interactionLayers[NoteRenderer.interactionBehindTag] != nil
        let connectorDrawing = connectorDrawing(
            visibleWorld: visibleWorld, overrides: overrides, joints: jointOverrides,
            lifting: liftsConnectors ? Set(operation?.entries.map(\.id) ?? []) : []
        )

        let selection = state.selection
        let selectionContext = selectionContext(
            machine: machine, selection: selection, editing: editing, visibleWorld: visibleWorld,
            viewport: viewport, frames: frames, positionByID: positionByID, offsets: offsets, overrides: overrides
        )
        let decorate: (@Sendable (inout GraphicsContext) -> Void)?
        if let drawer = decoration {
            decorate = { (context: inout GraphicsContext) in drawer(&context, selectionContext) }
        } else {
            decorate = nil
        }
        // World layers draw from what they read now; a change there redraws this pass.
        let layerContext = NoteLayerContext(
            viewport: viewport, visibleWorld: visibleWorld, displayScale: max(displayScale, 1),
            isViewportMoving: state.isViewportMoving, colorScheme: colorScheme
        )
        let layersBelow = layers.filter { $0.placement == .belowContents }.map { $0.drawing(layerContext) }
        let layersAbove = layers.filter { $0.placement == .aboveContents }.map { $0.drawing(layerContext) }
        let snapshot = RenderSnapshot(
            viewport: viewport,
            layersBelow: layersBelow,
            layersAbove: layersAbove,
            connectorStrokes: connectorDrawing.resting.strokes,
            connectorFills: connectorDrawing.resting.fills,
            connectorLabels: connectorDrawing.resting.labels,
            lifted: connectorDrawing.lifted,
            chunksBehind: chunksBehind,
            chunks: chunks,
            interactionBehind: interactionLayers[NoteRenderer.interactionBehindTag],
            interaction: interactionLayers[NoteRenderer.interactionTag],
            layerFrames: layerFrames,
            placeholdersBehind: placeholdersBehind,
            placeholders: placeholders,
            placeholderColor: configuration.placeholderColor,
            placeholderCornerRadius: configuration.placeholderCornerRadius,
            decoration: decorate
        )
        let pumpKey: PumpKey? = residency.pendingCount > 0 ? PumpKey(generation: residency.generation) : nil
        let sources = sources
        let state = state
        let chunkContext = chunkContext()
        // An interaction layer may hold contents of several collections: one typed
        // chunk per collection, stacked in data order.
        var interactionSymbols: [(tag: Int, groups: [(source: Int, entries: [ChunkEntry<ID>])])] = []
        if let interaction {
            for part in interactionParts {
                var groups: [(source: Int, entries: [ChunkEntry<ID>])] = []
                for entry in part.entries {
                    guard let position = positionByID[entry.id] else { continue }
                    let item = ChunkEntry(
                        id: entry.id, dataOffset: offsets[position],
                        frame: entry.frame.offsetBy(dx: -interaction.bounds.minX, dy: -interaction.bounds.minY),
                        rotation: hasRotation ? rotations[position] : 0
                    )
                    if let last = groups.indices.last, groups[last].source == sourceIndices[position] {
                        groups[last].entries.append(item)
                    } else {
                        groups.append((sourceIndices[position], [item]))
                    }
                }
                interactionSymbols.append((part.tag, groups))
            }
        }

        // CN-5: the timeline runs only while a moving dash is drawn; it is always present
        // so the Canvas (and its symbols) keep their identity.
        let animatesConnectors = !reduceMotion && (connectorDrawing.resting.strokes + connectorDrawing.lifted.strokes).contains { $0.isAnimated }
        let canvas = TimelineView(.animation(paused: !animatesConnectors)) { timeline in
            Canvas(
                opaque: false,
                colorMode: .nonLinear,
                rendersAsynchronously: false,
                renderer: NoteRenderer.makeRenderer(snapshot: snapshot, time: animatesConnectors ? timeline.date.timeIntervalSinceReferenceDate : 0)
            ) {
                ForEach(plan.chunks, id: \.key) { chunk in
                    sources[sourceIndices[chunk.positions[0]]].chunk(
                        chunk.positions.map { position in
                            ChunkEntry(
                                id: ids[position],
                                dataOffset: offsets[position],
                                frame: frames[position].offsetBy(dx: -chunk.bounds.minX, dy: -chunk.bounds.minY),
                                rotation: hasRotation ? rotations[position] : 0
                            )
                        },
                        size: chunk.bounds.size,
                        context: chunkContext
                    )
                    .tag(chunk.key)
                }
                if let interaction {
                    ForEach(interactionSymbols, id: \.tag) { symbol in
                        ZStack(alignment: .topLeading) {
                            ForEach(symbol.groups.indices, id: \.self) { group in
                                sources[symbol.groups[group].source].chunk(
                                    symbol.groups[group].entries, size: interaction.bounds.size, context: chunkContext
                                )
                            }
                        }
                        .frame(width: interaction.bounds.width, height: interaction.bounds.height, alignment: .topLeading)
                        .tag(symbol.tag)
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .onContinuousHover(coordinateSpace: .local) { phase in
            // T-4: the content under the pointer, as a press would hit it.
            switch phase {
            case .active(let location) where configuration.allowsContentInteraction:
                let world = viewport.screenToWorld(location)
                if case .content(let id) = target(at: world, viewport: viewport) {
                    state.selectionMirror.hover(id)
                } else {
                    state.selectionMirror.hover(nil)
                }
            default:
                state.selectionMirror.hover(nil)
            }
        }
        .onChange(of: isRegionGestureActive) { wasActive, isActive in
            guard wasActive, !isActive else { return }
            // A region drag cancelled instead of ended leaves no interaction behind.
            Task { @MainActor in
                guard regionDrag != nil else { return }
                regionDrag = nil
                state.cancelPointerInteraction()
            }
        }
        .onChange(of: isGestureActive) { wasActive, isActive in
            guard wasActive, !isActive else { return }
            // `onEnded` clears `isPointerDown`; if the gesture was cancelled instead it
            // never runs. Check after the current update so the order does not matter.
            Task { @MainActor in
                guard isPointerDown else { return }
                isPointerDown = false
                state.cancelPointerInteraction()
            }
        }
        .task(id: pumpKey) {
            guard pumpKey != nil else { return }
            do {
                try await Task.sleep(for: Self.admissionPassDelay)
            } catch {
                return
            }
            state.requestAdmissionPass()
        }

        return ZStack(alignment: .topLeading) {
            // The surface's presses belong to the Canvas and the affordance layer together:
            // an affordance's own gesture, a child of this one, wins over it on every
            // platform. (As siblings, iOS gave the press to the Canvas below an affordance.)
            // Live views, drag regions, accessories and overlays stay outside, so a press
            // on them never reaches the surface.
            ZStack(alignment: .topLeading) {
                canvas
                affordances(affordanceContext(
                    selection: selectionContext, editing: editing, frames: frames, positionByID: positionByID, offsets: offsets, viewport: viewport
                ))
            }
            .gesture(pointerGesture(viewport: viewport))
            ForEach(live.rows, id: \.self) { id in
                if let position = positionByID[id] {
                    overlayRow(id: id, position: position, presentation: live.presentations[id], editing: editing,
                               overrides: overrides, frames: frames, offsets: offsets, viewport: viewport,
                               minimumPosterScale: live.minimumPosterScale, needsSharperPoster: live.unsharp.contains(id))
                        .environment(\.isNoteSelected, selection.contains(id))
                        .environment(\.isNoteHovered, state.selectionMirror.hovered == id)
                        .environment(\.isNoteDropTarget, state.selectionMirror.dropTarget == id)
                }
            }
            ForEach(dragRegionIDs(editing: editing, live: live), id: \.self) { id in
                dragRegionHandle(id: id, overrides: overrides, viewport: viewport)
            }
            if let connectorAccessory {
                ForEach(connectorAccessoryContexts(selection: selection, overrides: overrides, viewport: viewport), id: \.id) { context in
                    connectorAccessory(context).position(context.point)
                }
            }
            if let accessory {
                accessory(selectionContext)
            }
            ForEach(overlays.indices, id: \.self) { index in
                overlays[index].view
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: overlays[index].alignment)
            }
        }
        .coordinateSpace(.named(NoteSurfaceSpace.name))
        .modifier(DropModifier(drop: drop, delegate: dropDelegate(viewport: viewport)))
        .onChange(of: live.intents, initial: true) { old, new in
            state.live.updateIntents(new.active, among: old.registered.union(new.registered))
        }
        .onChange(of: displayScale) {
            // L-6: posters belong to a display scale.
            state.live.dropAllPosters()
        }
        .onChange(of: live.resizedPosters) { _, ids in
            // L-6: a poster belongs to the content's size.
            for id in ids { state.live.dropPoster(for: id) }
        }
        .onChange(of: indexRevision) {
            // L-6: posters of contents no longer in the app's data are dropped.
            let index = index
            state.live.retainPosters { key in (key.base as? ID).map { index.positionByID[$0] != nil } ?? false }
        }
    }

    // MARK: - Overlay rows (editing and LiveNode)

    /// What the overlay holds this pass: the presentation of every registered live
    /// content, the contents it draws instead of the Canvas, its rows (mounted live
    /// contents and the edited content) and the live intents.
    private struct LiveState {
        var presentations: [ID: LivePresentation] = [:]
        var overlayOwned: Set<ID> = []
        var rows: [ID] = []
        var intents = LiveIntents()
        /// The app's live condition per registered content.
        var kept: Set<ID> = []
        /// Registered contents whose poster was taken at another size than the app's
        /// frame (L-6).
        var resizedPosters: Set<AnyHashable> = []
        /// Visible contents whose poster has fewer pixels than the zoom needs (L-7).
        var unsharp: Set<ID> = []
        /// The least poster scale at the current zoom (L-7).
        var minimumPosterScale: CGFloat = 1
    }

    struct LiveIntents: Equatable {
        var active: Set<AnyHashable> = []
        var registered: Set<AnyHashable> = []
    }

    private func liveState(
        editing: ID?, overrides: [ID: CGRect], frames: [CGRect], positionByID: [ID: Int], offsets: [Int], resident: Set<ID>,
        visibleWorld: CGRect, zoom: CGFloat
    ) -> LiveState {
        var result = LiveState()
        let live = state.live
        let panning = state.isViewportMoving
        let minimumScale = LiveCoordinator.minimumPosterScale(displayScale: displayScale, zoom: zoom)
        result.minimumPosterScale = minimumScale
        // Only registered (resident or mounted) contents: never every content (L-1).
        for key in live.registrations.keys {
            guard let id = key.base as? ID, let position = positionByID[id] else { continue }
            let source = sources[index.sourceIndices[position]]
            let kept = source.isKeptLive(at: offsets[position])
            let input = source.takesLiveInput(at: offsets[position])
            let isEdited = editing == id
            let frame = overrides[id] ?? frames[position]
            let presentation = livePresentation(
                of: key, frame: frame, editing: isEdited, kept: kept, input: input, panning: panning,
                visibleWorld: visibleWorld, minimumScale: minimumScale
            )
            if frame.intersects(visibleWorld), !LiveCoordinator.isSharp(live.poster(for: key, size: frame.size), minimumScale: minimumScale) {
                result.unsharp.insert(id)
            }
            result.presentations[id] = presentation
            result.intents.registered.insert(key)
            if isEdited || kept || input {
                result.intents.active.insert(key)
            }
            if kept { result.kept.insert(id) }
            if presentation.owner == .overlay { result.overlayOwned.insert(id) }
            // L-1a: rows are bounded by residency. The row's own live registration keeps
            // the content registered, so without this check a mounted row would never go.
            if presentation.isMounted, resident.contains(id) { result.rows.append(id) }
            if live.hasPoster(sizedOtherThan: frames[position].size, for: key) { result.resizedPosters.insert(key) }
        }
        if let editing, positionByID[editing] != nil, !result.rows.contains(editing) {
            result.rows.append(editing)
        }
        result.rows.sort { (positionByID[$0] ?? 0) < (positionByID[$1] ?? 0) }
        return result
    }

    /// Who draws a registered content at `frame` this pass (L-2). Only a content in the visible
    /// region asks for a sharper poster (L-7).
    private func livePresentation(
        of key: AnyHashable, frame: CGRect, editing: Bool, kept: Bool, input: Bool, panning: Bool,
        visibleWorld: CGRect, minimumScale: CGFloat
    ) -> LivePresentation {
        state.live.presentation(
            for: key, size: frame.size, editing: editing, keep: kept, input: input, panning: panning,
            minimumScale: frame.intersects(visibleWorld) ? minimumScale : nil
        )
    }

    /// What every chunk view needs besides its entries, for this note's state.
    func chunkContext() -> ChunkContext<ID> {
        let state = state
        let ports = state.ports
        return ChunkContext<ID>(
            indexRevision: indexRevision,
            reportFit: { id, size in state.reportFit(id: id, size: size) },
            declarePorts: { id, list, size in ports.declare(id, ports: list, size: size) },
            declareSlots: { id, list, size in state.declareSlots(id, slots: list, size: size) },
            fitOwner: ObjectIdentifier(state),
            selection: state.selectionMirror,
            live: state.live
        )
    }

    // MARK: - Drag layer (Stage 3s)

    /// The move the drag layer draws now, decided as this pass decides it: the same plan,
    /// with the same contents left to their live views (DL-1, DL-2). `size` is the note's.
    func dragLiftPlan(size: CGSize, displayScale: CGFloat) -> DragLiftPlan<ID>? {
        let machine = state.machine
        guard case .drag(let drag) = machine.mode else { return nil }
        let viewport = state.viewport
        let visibleWorld = viewport.screenToWorld(CGRect(origin: .zero, size: size))
        let minimumScale = LiveCoordinator.minimumPosterScale(displayScale: displayScale, zoom: viewport.zoom)
        let editing = state.editing
        var drawnByLiveView: Set<ID> = []
        for entry in drag.start {
            let key = AnyHashable(entry.id)
            guard state.live.registrations[key] != nil, let position = index.positionByID[entry.id] else { continue }
            let source = sources[index.sourceIndices[position]]
            let offset = index.dataOffsets[position]
            let presentation = livePresentation(
                of: key, frame: machine.overrides[entry.id] ?? index.frames[position], editing: editing == entry.id,
                kept: source.isKeptLive(at: offset), input: source.takesLiveInput(at: offset),
                panning: state.isViewportMoving, visibleWorld: visibleWorld, minimumScale: minimumScale
            )
            if presentation.owner == .overlay { drawnByLiveView.insert(entry.id) }
        }
        return DragLiftPlan.of(machine.mode, index: index) { drawnByLiveView.contains($0) }
    }

    /// The symbol of a move's lifted contents, laid out at their frames at the press relative
    /// to the plan's bounds: one typed chunk per collection, in data order, as the interaction
    /// layer's.
    func dragLiftSymbol(_ plan: DragLiftPlan<ID>) -> AnyView {
        let context = chunkContext()
        var groups: [(source: Int, entries: [ChunkEntry<ID>])] = []
        for entry in plan.entries {
            guard let position = index.positionByID[entry.id] else { continue }
            let item = ChunkEntry(
                id: entry.id, dataOffset: index.dataOffsets[position],
                frame: entry.frame.offsetBy(dx: -plan.bounds.minX, dy: -plan.bounds.minY),
                rotation: index.rotation(position)
            )
            if let last = groups.indices.last, groups[last].source == index.sourceIndices[position] {
                groups[last].entries.append(item)
            } else {
                groups.append((index.sourceIndices[position], [item]))
            }
        }
        let sources = sources
        let size = plan.bounds.size
        return AnyView(
            ZStack(alignment: .topLeading) {
                ForEach(groups.indices, id: \.self) { group in
                    sources[groups[group].source].chunk(groups[group].entries, size: size, context: context)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        )
    }

    /// A content's real view above the Canvas, laid out at its world size and
    /// transformed to its screen frame: the edited content (its live editor) or a
    /// mounted LiveNode content. Visible and taking input as its presentation says.
    private func overlayRow(
        id: ID, position: Int, presentation: LivePresentation?, editing: ID?,
        overrides: [ID: CGRect], frames: [CGRect], offsets: [Int], viewport: Viewport,
        minimumPosterScale: CGFloat, needsSharperPoster: Bool
    ) -> some View {
        let frame = overrides[id] ?? frames[position]
        let screen = viewport.worldToScreen(frame)
        let (contentSource, offset) = source(position)
        let state = state
        let isEdited = editing == id
        let startTapCount: Int? = isEdited && state.editingStart?.id == id ? state.editingStart?.count : nil
        let pressCount = isEdited ? NotePressCountAction(owner: ObjectIdentifier(state)) { @MainActor [state] in state.lastPressCount } : nil
        let returnKeys = isEdited ? NoteReturnKeysAction(owner: ObjectIdentifier(state)) { @MainActor [state] in state.returnKeys() } : nil
        let isVisible = presentation?.isVisible ?? true
        let takesInput = presentation?.takesInput ?? isEdited
        let host = LiveHost(
            id: AnyHashable(id), size: frame.size, phase: .live, coordinator: state.live,
            takesInput: takesInput, isSurfaceVisible: isVisible,
            defersWrites: isEdited || contentSource.isKeptLive(at: offset) || contentSource.takesLiveInput(at: offset) || state.isViewportMoving,
            posterScale: max(displayScale, 1),
            minimumPosterScale: minimumPosterScale,
            needsSharperPoster: needsSharperPoster
        )
        return contentSource.view(at: offset)
            .environment(\.isNoteEditing, isEdited)
            .environment(\.noteLiveHost, host)
            .environment(\.noteRenderPhase, .live)
            .environment(\.noteFitContent, NoteFitAction(owner: ObjectIdentifier(state), id: id) { size in state.reportFit(id: id, size: size) })
            .environment(\.noteContentPorts, NotePortsAction(owner: ObjectIdentifier(state), id: id) { list, size in
                state.ports.declare(id, ports: list, size: size)
            })
            .environment(\.noteContentSlots, NoteSlotsAction(owner: ObjectIdentifier(state), id: id) { list, size in
                state.declareSlots(id, slots: list, size: size)
            })
            .environment(\.noteEditingStartPoint, isEdited && state.editingStart?.id == id ? state.editingStart?.point : nil)
            .environment(\.noteEditingStartTapCount, startTapCount)
            .environment(\.notePressCount, pressCount)
            .environment(\.noteReturnKeys, returnKeys)
            .environment(\.noteEndEditing, NoteEndEditingAction { state.endEditing() })
            .environment(\.noteDragRegionReport, NoteDragRegionReportAction(owner: ObjectIdentifier(state.dragRegions), id: id) { [regions = state.dragRegions] rect in regions.report(id, rect) })
            .environment(\.noteDragRegionTaps, state.dragRegions.taps[id] ?? 0)
            .environment(\.noteViewportZoom, viewport.zoom)
            // Native views render at the zoomed resolution; posters stay at the display's.
            .environment(\.displayScale, max(displayScale, 1) * max(viewport.zoom, 1))
            .frame(width: frame.width, height: frame.height)
            .coordinateSpace(.named(NoteContentSpace.name))
            .rotationEffect(.radians(angle(id)))
            .scaleEffect(viewport.zoom, anchor: .topLeading)
            .offset(x: screen.minX, y: screen.minY)
            .opacity(isVisible ? 1 : 0)
            .allowsHitTesting(takesInput)
            .id(id)
            #if os(macOS)
            .onExitCommand { if isEdited { state.endEditing() } }
            #endif
    }

    /// Whether a tap on `target` edits it (Stage 3o TT-1): an editable, unpinned content
    /// declared `editsOnTap`.
    private func editsOnTap(_ target: NoteTap<ID>.Target) -> Bool {
        guard case .content(let id) = target, let position = index.positionByID[id], !index.isPinned(position) else { return false }
        let (contentSource, offset) = source(position)
        return contentSource.isEditable(at: offset) && contentSource.editsOnTap(at: offset)
    }

    private func doubleClick(at screenPoint: CGPoint, viewport: Viewport) {
        let world = viewport.screenToWorld(screenPoint)
        let target = self.target(at: world, viewport: viewport)
        guard case .content(let id) = target, let position = index.positionByID[id] else {
            state.doubleClick(target, at: world, isEditable: false) { index.positionByID[$0] != nil }
            return
        }
        let (contentSource, offset) = source(position)
        let isEditable = !index.isPinned(position) && contentSource.isEditable(at: offset)
        state.doubleClick(.content(index.ids[position]), at: world, isEditable: isEditable) { index.positionByID[$0] != nil }
    }

    // MARK: - Interaction layer

    /// Frames the interaction layer lays its contents out at, and the translation the
    /// renderer applies. A drag keeps its start frames, so a drag frame changes only
    /// the translation and no SwiftUI view; a resize lays out its content at the
    /// override size, with its descendants above it at their frames.
    private struct InteractionLayout {
        let entries: [(id: ID, frame: CGRect)]
        let bounds: CGRect
        let translation: CGSize
    }

    private static func interactionLayout(_ layout: InteractionLayout?, excluding excluded: Set<ID>) -> InteractionLayout? {
        guard let layout else { return nil }
        guard !excluded.isEmpty else { return layout }
        let entries = layout.entries.filter { !excluded.contains($0.id) }
        guard !entries.isEmpty else { return nil }
        return InteractionLayout(entries: entries, bounds: layout.bounds, translation: layout.translation)
    }

    private static func interactionLayout(_ mode: InteractionMachine<ID>.Mode, index: ContentIndex<ID>) -> InteractionLayout? {
        switch mode {
        case .idle, .rectangle, .connect, .joint:
            return nil
        case .drag(let drag):
            let bounds = drag.start.reduce(CGRect.null) { $0.union($1.frame) }
            return InteractionLayout(entries: drag.start, bounds: bounds, translation: drag.translation)
        case .resize(let resize):
            let entries = NoteHierarchy.resizeSet(resize.id, frame: resize.frame, index: index)
            let bounds = entries.reduce(CGRect.null) { $0.union($1.frame) }
            return InteractionLayout(entries: entries, bounds: bounds, translation: .zero)
        }
    }

    /// MD-2: the contents on their way and, above them, the dragged ones at the pointer, in one
    /// layer whose frames are where each is drawn.
    private static func combined(motion: InteractionLayout?, operation: InteractionLayout?) -> InteractionLayout? {
        guard let operation else { return motion }
        guard let motion else { return operation }
        let moved = operation.entries.map { entry in
            (id: entry.id, frame: entry.frame.offsetBy(dx: operation.translation.width, dy: operation.translation.height))
        }
        let entries = motion.entries + moved
        return InteractionLayout(entries: entries, bounds: entries.reduce(CGRect.null) { $0.union($1.frame) }, translation: .zero)
    }

    /// The contents on their way with their descendants above them (M-3), as while a content
    /// is resized: at rest they would be covered by its layer.
    private static func motionLayout(_ motion: [ID: CGRect], index: ContentIndex<ID>, near area: CGRect) -> InteractionLayout? {
        var positions = Set<Int>()
        for id in motion.keys {
            guard let position = index.positionByID[id] else { continue }
            positions.insert(position)
            positions.formUnion(index.descendants(of: position))
        }
        let entries = positions.sorted().compactMap { position -> (id: ID, frame: CGRect)? in
            let id = index.ids[position], frame = motion[index.ids[position]] ?? index.frames[position]
            return frame.intersects(area) ? (id, frame) : nil
        }
        guard !entries.isEmpty else { return nil }
        return InteractionLayout(entries: entries, bounds: entries.reduce(CGRect.null) { $0.union($1.frame) }, translation: .zero)
    }

    // MARK: - Selection context

    /// The selection as the app draws it or places controls with, in screen space.
    private func selectionContext(
        machine: InteractionMachine<ID>,
        selection: Set<ID>,
        editing: ID?,
        visibleWorld: CGRect,
        viewport: Viewport,
        frames: [CGRect],
        positionByID: [ID: Int],
        offsets: [Int],
        overrides: [ID: CGRect]
    ) -> NoteSelectionContext<ID> {
        var items: [NoteSelectionContext<ID>.Item] = []
        for id in machine.highlighted(selection: selection) {
            let frame = overrides[id] ?? positionByID[id].map { frames[$0] }
            if let frame, RotatedFrame(frame, angle: angle(id)).bounds.intersects(visibleWorld) {
                items.append(.init(id, viewport.worldToScreen(frame), rotation: angle(id)))
            }
        }
        var handles: [CGPoint] = []
        var rectangle: CGRect?
        var ports: [CGPoint] = []
        var draft: NoteSelectionContext<ID>.Draft?
        let screen = CGAffineTransform(a: viewport.zoom, b: 0, c: 0, d: viewport.zoom, tx: viewport.offset.x, ty: viewport.offset.y)
        var connectorItems: [NoteSelectionContext<ID>.Connector] = []
        let jointOverrides = machine.jointOverrides
        if !connectors.isEmpty {
            // C-2: shapes only for highlighted connectors near the visible region (or
            // following a drag, or rerouted), however many are selected.
            let highlighted = machine.highlighted(selection: selection)
            var nearby = connectors.positions(intersecting: visibleWorld, attachedTo: overrides.keys)
            nearby += jointOverrides.keys.compactMap { connectors.positionByID[$0] }
            let candidates: [Int] = highlighted.count < nearby.count
                ? highlighted.compactMap { connectors.positionByID[$0] }
                : Set(nearby).filter { highlighted.contains(connectors.records[$0].id) }
            let visibleScreen = viewport.worldToScreen(visibleWorld)
            for position in Set(candidates).sorted() {
                let record = connectors.records[position]
                guard let shape = connectorShape(record, overrides: overrides, joints: jointOverrides) else { continue }
                let path = shape.line.applying(screen)
                if path.boundingRect.intersects(visibleScreen) {
                    connectorItems.append(.init(id: record.id, path: path))
                }
            }
        }
        var jointHandles: [CGPoint] = []
        var jointInserts: [CGPoint] = []
        let phase: NoteSelectionContext<ID>.Phase
        switch machine.mode {
        case .joint(let joint):
            phase = .movingJoint
            if let position = connectors.positionByID[joint.id],
               let shape = connectorShape(connectors.records[position], overrides: overrides, joints: jointOverrides) {
                jointHandles = shape.joints.map { viewport.worldToScreen($0) }
            }
        case .connect(let connect):
            phase = .connecting
            if let sourceFrame = liveFrame(connect.source.content, overrides: overrides) {
                let targetFrame = connect.target.flatMap { liveFrame($0.content, overrides: overrides) }
                let start = endPoint(connect.source, frame: sourceFrame, toward: connect.target.flatMap { target in targetFrame.map { endPoint(target, frame: $0, toward: nil).point } } ?? connect.current)
                let end = connect.target.flatMap { target in targetFrame.map { endPoint(target, frame: $0, toward: start.point) } }
                    ?? ConnectorGeometry.End(point: connect.current, direction: nil)
                let shape = ConnectorGeometry.shape(from: start, to: end, style: NoteConnectorStyle(route: .curved, targetMark: .none))
                draft = .init(
                    path: shape.line.applying(screen),
                    target: connect.target?.content,
                    targetFrame: targetFrame.map { viewport.worldToScreen($0) },
                    isAccepted: connect.accepted
                )
                if let target = connect.target, let targetFrame {
                    ports = state.ports.ports(of: target.content, frame: targetFrame, angle: angle(target.content)).map { viewport.worldToScreen($0.point) }
                }
            }
        case .rectangle(let selecting):
            phase = .selectingRectangle
            rectangle = viewport.worldToScreen(selecting.rect)
        case .resize:
            phase = .resizing
            handles = resizableAffordance(selection: selection, editing: editing, frames: frames, positionByID: positionByID, offsets: offsets, viewport: viewport)
                .map { content in NoteResizeHandle.corners.map { content.point(of: $0) } } ?? []
        case .idle:
            phase = .idle
            handles = resizableAffordance(selection: selection, editing: editing, frames: frames, positionByID: positionByID, offsets: offsets, viewport: viewport)
                .flatMap { content in content.isEdited ? nil : NoteResizeHandle.corners.map { content.point(of: $0) } } ?? []
            if let (_, shape) = selectedConnectorShape(selection: selection) {
                jointHandles = shape.joints.map { viewport.worldToScreen($0) }
                jointInserts = shape.segmentMiddles.map { viewport.worldToScreen($0) }
            }
        case .drag:
            phase = .dragging
        }
        _ = handles
        // Stable order for drawers and accessories: data order.
        items.sort { (positionByID[$0.id] ?? 0) < (positionByID[$1.id] ?? 0) }
        return NoteSelectionContext(
            phase: phase, items: items, handles: handles, handleSize: configuration.handleSize,
            rectangle: rectangle, zoom: viewport.zoom,
            connectors: connectorItems, ports: ports, draft: draft,
            joints: jointHandles, jointInserts: jointInserts,
            dropSlot: dropSlot(machine.mode, overrides: overrides).map { viewport.worldToScreen($0) }
        )
    }

    /// The only selected content and its frame, when it is present and connectable.
    private func connectableSelection(selection: Set<ID>) -> (ID, CGRect)? {
        guard selection.count == 1, let id = selection.first, let position = index.positionByID[id] else { return nil }
        let (contentSource, offset) = source(position)
        guard contentSource.isConnectable(at: offset) else { return nil }
        return (id, index.frames[position])
    }

    // MARK: - Connectors

    /// The only selected connector and its shape, when it is present.
    private func selectedConnectorShape(selection: Set<ID>) -> (ConnectorRecord<ID>, ConnectorGeometry.Shape)? {
        guard selection.count == 1, let id = selection.first, let position = connectors.positionByID[id] else { return nil }
        let record = connectors.records[position]
        guard let shape = connectorShape(record, overrides: [:]) else { return nil }
        return (record, shape)
    }

    private struct ConnectorDrawing {
        var resting = RenderSnapshot.Connectors()
        var lifted = RenderSnapshot.Connectors()
    }

    private struct StrokeKey: Hashable {
        let color: Color
        let lineWidth: CGFloat
        let dash: [CGFloat]
        let dashSpeed: CGFloat
        let scalesWithZoom: Bool
    }

    /// A content's frame as drawn: the interaction's override, or the app's frame.
    private func liveFrame(_ id: ID, overrides: [ID: CGRect]) -> CGRect? {
        overrides[id] ?? index.positionByID[id].map { index.frames[$0] }
    }

    /// A content's rotation in radians (Stage 3b RT-1).
    private func angle(_ id: ID) -> CGFloat {
        guard index.hasRotation, let position = index.positionByID[id] else { return 0 }
        return index.rotation(position)
    }

    /// One end of a connector at a frame: its port, or the border toward `reference`.
    private func endPoint(_ endpoint: NoteEndpoint<ID>, frame: CGRect, toward reference: CGPoint?) -> ConnectorGeometry.End {
        let angle = angle(endpoint.content)
        if let name = endpoint.port, let resolved = state.ports.resolve(endpoint.content, port: name, frame: frame, angle: angle) {
            return ConnectorGeometry.End(point: resolved.point, direction: resolved.direction)
        }
        return ConnectorGeometry.border(of: RotatedFrame(frame, angle: angle), toward: reference ?? ConnectorGeometry.center(frame))
    }

    private func connectorShape(_ record: ConnectorRecord<ID>, overrides: [ID: CGRect], joints: [ID: [NoteJoint]] = [:]) -> ConnectorGeometry.Shape? {
        let connection = record.connection
        let routeJoints = joints[record.id] ?? connection.joints
        guard let sourceFrame = liveFrame(connection.source.content, overrides: overrides),
              let targetFrame = liveFrame(connection.target.content, overrides: overrides) else { return nil }
        let registry = state.ports
        let sourceAngle = angle(connection.source.content), targetAngle = angle(connection.target.content)
        let (start, end) = ConnectorGeometry.ends(
            source: (sourceFrame, connection.source.port),
            target: (targetFrame, connection.target.port),
            joints: routeJoints,
            sourceAngle: sourceAngle,
            targetAngle: targetAngle
        ) { name, frame, isSource in
            registry.resolve(isSource ? connection.source.content : connection.target.content, port: name, frame: frame,
                             angle: isSource ? sourceAngle : targetAngle)
        }
        return ConnectorGeometry.shape(from: start, through: routeJoints, to: end, style: record.style)
    }

    /// Connectors near the visible region, plus those attached to contents being
    /// dragged or resized, batched by stroke style (C-2); those with an end in `lifting`
    /// apart (Stage 2b Z-3).
    private func connectorDrawing(
        visibleWorld: CGRect, overrides: [ID: CGRect], joints: [ID: [NoteJoint]], lifting: Set<ID>
    ) -> ConnectorDrawing {
        guard !connectors.isEmpty else { return ConnectorDrawing() }
        var positions = connectors.positions(intersecting: visibleWorld, attachedTo: overrides.keys)
        // Connectors whose joints move (a joint drag) may leave their indexed bounds.
        if !joints.isEmpty {
            positions = Array(Set(positions).union(joints.keys.compactMap { connectors.positionByID[$0] })).sorted()
        }
        let isLifted = { (position: Int) in
            let connection = connectors.records[position].connection
            return lifting.contains(connection.source.content) || lifting.contains(connection.target.content)
        }
        func draw(_ positions: [Int]) -> RenderSnapshot.Connectors {
            connectorBatches(positions, overrides: overrides, joints: joints)
        }
        guard !lifting.isEmpty else { return ConnectorDrawing(resting: draw(positions)) }
        return ConnectorDrawing(resting: draw(positions.filter { !isLifted($0) }), lifted: draw(positions.filter(isLifted)))
    }

    private func connectorBatches(_ positions: [Int], overrides: [ID: CGRect], joints: [ID: [NoteJoint]]) -> RenderSnapshot.Connectors {
        var drawing = RenderSnapshot.Connectors()
        var strokeIndex: [StrokeKey: Int] = [:]
        var fillIndex: [Color: Int] = [:]
        for position in positions {
            let record = connectors.records[position]
            guard let shape = connectorShape(record, overrides: overrides, joints: joints) else { continue }
            let style = record.style
            let key = StrokeKey(
                color: style.color, lineWidth: style.lineWidth, dash: style.dash, dashSpeed: style.dashSpeed,
                scalesWithZoom: style.lineScalesWithZoom
            )
            if let at = strokeIndex[key] {
                drawing.strokes[at] = RenderSnapshot.ConnectorStroke(
                    path: Self.appending(shape.line, to: drawing.strokes[at].path),
                    color: style.color, lineWidth: style.lineWidth, dash: style.dash, dashSpeed: style.dashSpeed,
                    scalesWithZoom: style.lineScalesWithZoom,
                    openArrows: drawing.strokes[at].openArrows + shape.openArrows
                )
            } else {
                strokeIndex[key] = drawing.strokes.count
                drawing.strokes.append(.init(
                    path: shape.line, color: style.color, lineWidth: style.lineWidth, dash: style.dash, dashSpeed: style.dashSpeed,
                    scalesWithZoom: style.lineScalesWithZoom, openArrows: shape.openArrows
                ))
            }
            if !shape.marks.isEmpty {
                if let at = fillIndex[style.color] {
                    drawing.fills[at] = .init(path: Self.appending(shape.marks, to: drawing.fills[at].path), color: style.color)
                } else {
                    fillIndex[style.color] = drawing.fills.count
                    drawing.fills.append(.init(path: shape.marks, color: style.color))
                }
            }
            if let label = style.label, !label.isEmpty {
                drawing.labels.append(.init(text: label, point: shape.labelPoint, style: style))
            }
        }
        return drawing
    }

    private static func appending(_ path: Path, to base: Path) -> Path {
        var result = base
        result.addPath(path)
        return result
    }

    /// The front-most connector within the hit tolerance of a world point.
    private func connector(at world: CGPoint, viewport: Viewport) -> ID? {
        guard !connectors.isEmpty else { return nil }
        let tolerance = Self.connectorHitTolerance / viewport.zoom
        let probe = CGRect(x: world.x - tolerance, y: world.y - tolerance, width: tolerance * 2, height: tolerance * 2)
        for position in connectors.positions(intersecting: probe).reversed() {
            let record = connectors.records[position]
            guard let shape = connectorShape(record, overrides: [:]) else { continue }
            let lineWidth = record.style.lineScalesWithZoom ? record.style.lineWidth : record.style.lineWidth / viewport.zoom
            let hitArea = shape.line.strokedPath(StrokeStyle(lineWidth: tolerance * 2 + lineWidth, lineCap: .round, lineJoin: .round))
            if hitArea.contains(world) { return record.id }
        }
        return nil
    }

    /// Connectors whose paths lie inside a world rectangle.
    private func connectors(inside rect: CGRect) -> [ID] {
        guard !connectors.isEmpty else { return [] }
        return connectors.positions(intersecting: rect).compactMap { position in
            let record = connectors.records[position]
            guard let shape = connectorShape(record, overrides: [:]), rect.contains(shape.line.boundingRect) else { return nil }
            return record.id
        }
    }

    /// Screen distance within which a press hits a connector.
    static var connectorHitTolerance: CGFloat { 6 }

    /// Screen distance a press may move and still be a tap (T-1).
    static var tapSlop: CGFloat { 3 }

    /// The only selected content, its frame and rule, when it is present and resizable.
    private func resizableSelection(
        selection: Set<ID>,
        frames: [CGRect],
        positionByID: [ID: Int],
        offsets: [Int]
    ) -> (ID, CGRect, NoteResizeRule)? {
        guard !configuration.isReadOnly, selection.count == 1, let id = selection.first, let position = positionByID[id],
              !index.isPinned(position) else { return nil }
        let rule = sources[index.sourceIndices[position]].resizeRule(at: offsets[position])
        guard rule.isResizable else { return nil }
        return (id, frames[position], rule)
    }

    // MARK: - Affordances (Stage 3i)

    /// The only selected resizable content (edited or not) while idle, or the content
    /// being resized (UI-2).
    private func resizableAffordance(
        selection: Set<ID>, editing: ID?, frames: [CGRect], positionByID: [ID: Int], offsets: [Int], viewport: Viewport
    ) -> NoteAffordanceContext<ID>.Resizable? {
        switch state.machine.mode {
        case .resize(let resize):
            return .init(id: resize.id, frame: viewport.worldToScreen(resize.frame), rotation: .radians(resize.angle), isEdited: false)
        case .idle:
            guard let (id, frame, _) = resizableSelection(selection: selection, frames: frames, positionByID: positionByID, offsets: offsets) else { return nil }
            return .init(id: id, frame: viewport.worldToScreen(frame), rotation: .radians(angle(id)), isEdited: id == editing)
        default:
            return nil
        }
    }

    private func affordanceContext(
        selection context: NoteSelectionContext<ID>, editing: ID?, frames: [CGRect], positionByID: [ID: Int], offsets: [Int], viewport: Viewport
    ) -> NoteAffordanceContext<ID> {
        let selection = state.selection
        var connector: NoteAffordanceContext<ID>.Connector?
        var ports: [NoteAffordanceContext<ID>.Port] = []
        switch state.machine.mode {
        case .joint(let joint):
            if let position = connectors.positionByID[joint.id] {
                let record = connectors.records[position]
                let live = connectorShape(record, overrides: [:], joints: state.machine.jointOverrides)
                let before = connectorShape(record, overrides: [:], joints: [joint.id: joint.start])
                connector = .init(
                    id: joint.id,
                    joints: live?.joints.map { viewport.worldToScreen($0) } ?? [],
                    inserts: before?.segmentMiddles.map { viewport.worldToScreen($0) } ?? []
                )
            }
        case .connect(let connect) where connect.owner == .pointer:
            if let frame = liveFrame(connect.source.content, overrides: [:]) {
                ports = state.ports.ports(of: connect.source.content, frame: frame, angle: angle(connect.source.content)).map {
                    .init(endpoint: NoteEndpoint(connect.source.content, port: $0.name), point: viewport.worldToScreen($0.point))
                }
            }
        case .idle:
            if let (record, shape) = selectedConnectorShape(selection: selection) {
                connector = .init(
                    id: record.id,
                    joints: shape.joints.map { viewport.worldToScreen($0) },
                    inserts: shape.segmentMiddles.map { viewport.worldToScreen($0) }
                )
            }
            if let (id, frame) = connectableSelection(selection: selection), id != editing {
                ports = state.ports.ports(of: id, frame: frame, angle: angle(id)).map {
                    .init(endpoint: NoteEndpoint(id, port: $0.name), point: viewport.worldToScreen($0.point))
                }
            }
        default:
            break
        }
        // UI-3: each action moves, ends and cancels only its own kind of interaction.
        func interaction(_ owns: @escaping (InteractionMachine<ID>.Mode) -> Bool) -> NoteAffordanceInteraction {
            NoteAffordanceInteraction(
                update: { point in if owns(state.machine.mode) { movePointer(to: point, viewport: state.viewport) } },
                end: { if owns(state.machine.mode) { releasePointer() } },
                cancel: { if owns(state.machine.mode) { state.cancelPointerInteraction() } }
            )
        }
        let resizing = interaction { if case .resize = $0 { true } else { false } }
        let jointMoving = interaction { if case .joint = $0 { true } else { false } }
        let connecting = interaction { if case .connect(let connect) = $0 { connect.owner == .pointer } else { false } }
        return NoteAffordanceContext(
            selection: context,
            isEnabled: affordancesEnabled,
            resizable: resizableAffordance(selection: selection, editing: editing, frames: frames, positionByID: positionByID, offsets: offsets, viewport: viewport),
            connector: connector,
            ports: ports,
            handleSize: configuration.handleSize,
            color: configuration.selectionColor,
            resize: NoteResizeAction(beginHandler: { id, handle, point in beginResize(id, handle: handle, at: point) }, interaction: resizing),
            joint: NoteJointAction(
                beginHandler: { id, index, insert, point in beginJoint(id, index: index, insert: insert, at: point) },
                removeHandler: { id, index in removeJoint(id, index: index) },
                interaction: jointMoving
            ),
            connect: NoteConnectAction(beginHandler: { endpoint, point in beginConnect(from: endpoint, at: point) }, interaction: connecting)
        )
    }

    /// Affordances work while the note is not read-only and content interaction is on
    /// (RO-1, T-3).
    private var affordancesEnabled: Bool {
        !configuration.isReadOnly && configuration.allowsContentInteraction
    }

    /// Whether an affordance may begin an interaction now: enabled, idle, and no input
    /// extension claims the input (N-INPUT-2).
    private var mayBeginAffordance: Bool {
        affordancesEnabled && !state.isInputClaimed && state.machine.mode == .idle
    }

    /// UI-3: a resize from an affordance; the content stops being edited first (E-3).
    private func beginResize(_ id: ID, handle: NoteResizeHandle, at point: CGPoint) -> Bool {
        guard mayBeginAffordance, let position = index.positionByID[id], !index.isPinned(position) else { return false }
        let rule = sources[index.sourceIndices[position]].resizeRule(at: index.dataOffsets[position])
        guard rule.isResizable else { return false }
        if state.editing == id { _ = state.endEditing() }
        state.pressHandle(
            id, handle: handle, at: state.viewport.screenToWorld(point), frame: index.frames[position], rule: rule,
            angle: angle(id), grid: configuration.snapGrid
        )
        return state.machine.isActive
    }

    /// UI-3: a joint drag from an affordance (J-2, J-3).
    private func beginJoint(_ id: ID, index jointIndex: Int, insert: Bool, at point: CGPoint) -> Bool {
        guard mayBeginAffordance, let position = connectors.positionByID[id] else { return false }
        let joints = connectors.records[position].connection.joints
        guard insert ? (0...joints.count).contains(jointIndex) : joints.indices.contains(jointIndex) else { return false }
        state.pressJoint(id, index: jointIndex, insert: insert, at: state.viewport.screenToWorld(point), joints: joints)
        return state.machine.isActive
    }

    /// UI-3: removes a joint (J-3). A joint press of the same click that has not moved is
    /// dropped first, without an edit.
    private func removeJoint(_ id: ID, index jointIndex: Int) -> Bool {
        guard affordancesEnabled, !state.isInputClaimed, let position = connectors.positionByID[id] else { return false }
        let joints = connectors.records[position].connection.joints
        guard joints.indices.contains(jointIndex) else { return false }
        let index = index
        let connectors = connectors
        state.removeJoint(id, index: jointIndex, joints: joints) { index.positionByID[$0] != nil || connectors.positionByID[$0] != nil }
        return true
    }

    /// UI-3: the user's connection draft from an affordance (K-2, CN-2).
    private func beginConnect(from endpoint: NoteEndpoint<ID>, at point: CGPoint) -> Bool {
        guard mayBeginAffordance, index.positionByID[endpoint.content] != nil else { return false }
        state.pressPort(
            endpoint, at: state.viewport.screenToWorld(point),
            isConnectable: targeting.isConnectable(endpoint.content), declared: true
        )
        return state.machine.isActive
    }

    // MARK: - Drag regions (T-5)

    /// Contents whose drag region gets a handle: those whose view takes input (the edited
    /// one, and those under the app's input condition, T-5), and the one being moved by its
    /// region.
    private func dragRegionIDs(editing: ID?, live: LiveState) -> [ID] {
        var ids: [ID] = []
        if let regionDrag { ids.append(regionDrag.id) }
        if let editing, editing != regionDrag?.id, state.dragRegions.regions[editing] != nil { ids.append(editing) }
        for id in live.rows where id != editing && id != regionDrag?.id {
            if live.presentations[id]?.takesInput == true, state.dragRegions.regions[id] != nil { ids.append(id) }
        }
        return ids
    }

    /// A transparent handle over a content's drag region, laid out and transformed like
    /// the content's live view. It belongs to the note, not to the content, so it keeps
    /// the drag when the content's live view goes away as editing ends (E-1, E-3 hold:
    /// the drag ends editing first).
    private func dragRegionHandle(id: ID, overrides: [ID: CGRect], viewport: Viewport) -> some View {
        let frame = overrides[id] ?? index.positionByID[id].map { index.frames[$0] } ?? .zero
        let region = regionDrag?.id == id ? regionDrag?.region ?? .zero : state.dragRegions.regions[id] ?? .zero
        let screen = viewport.worldToScreen(frame)
        return Color.clear
            .contentShape(Rectangle())
            .frame(width: region.width, height: region.height)
            .offset(x: region.minX, y: region.minY)
            .frame(width: frame.width, height: frame.height, alignment: .topLeading)
            .rotationEffect(.radians(angle(id)))
            .scaleEffect(viewport.zoom, anchor: .topLeading)
            .offset(x: screen.minX, y: screen.minY)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named(NoteSurfaceSpace.name))
                    .updating($isRegionGestureActive) { _, active, _ in active = true }
                    .onChanged { value in
                        let current = state.viewport
                        if regionDrag?.id != id {
                            regionDrag = (id, region)
                            state.endEditing()
                            pressContentByRegion(id, at: current.screenToWorld(value.startLocation))
                        }
                        movePointer(to: value.location, viewport: current)
                    }
                    .onEnded { value in
                        guard regionDrag?.id == id else { return }
                        regionDrag = nil
                        movePointer(to: value.location, viewport: state.viewport)
                        releasePointer()
                    }
                    // A press that ends without moving is a tap: the content's (TP-2).
                    .exclusively(before: TapGesture().onEnded { [regions = state.dragRegions] in regions.tap(id) })
            )
    }

    /// A press on `id` from its drag region: the same rules as a press on the content
    /// (L-2, G-2, SN-1).
    private func pressContentByRegion(_ id: ID, at world: CGPoint) {
        guard let position = index.positionByID[id] else { return }
        let index = index
        let connectors = connectors
        let snap = configuration.snapGrid.map { InteractionMachine<ID>.Snap(grid: $0, origin: index.frames[position].origin) }
        state.pressContent(
            id, additive: false, at: world,
            startsDrag: !index.isPinned(position),
            framesInDataOrder: { requested in NoteHierarchy.moveSet(requested, index: index) },
            hierarchy: { start in NoteHierarchy.hierarchy(start, index: index) },
            snap: snap,
            routesBetween: { moved in connectors.routes(between: moved) }
        )
    }

    // MARK: - Connector accessories (T-6)

    private func connectorAccessoryContexts(selection: Set<ID>, overrides: [ID: CGRect], viewport: Viewport) -> [NoteConnectorAccessoryContext<ID>] {
        selection.compactMap { connectors.positionByID[$0] }.sorted().compactMap { position in
            let record = connectors.records[position]
            guard let shape = connectorShape(record, overrides: overrides) else { return nil }
            return NoteConnectorAccessoryContext(id: record.id, point: viewport.worldToScreen(shape.labelPoint))
        }
    }

    // MARK: - External drops (T-2)

    /// What a press, tap, hover or external drag is over (Stage 2h hit priority, Stage 2b
    /// Z-2): a content, else a connector; a connector before a content behind it.
    private func target(at world: CGPoint, viewport: Viewport) -> NoteTarget<ID> {
        let content = index.topmostPosition(at: world)
        if let content, !index.isBehindConnectors(content) { return .content(index.ids[content]) }
        if let id = connector(at: world, viewport: viewport) { return .connector(id) }
        return content.map { .content(index.ids[$0]) } ?? .empty
    }

    private func dropDelegate(viewport: Viewport) -> NoteDropDelegate<ID>? {
        guard let drop else { return nil }
        let mirror = state.selectionMirror
        return NoteDropDelegate(
            types: drop.types,
            handler: drop.handler,
            locate: { location in
                let world = viewport.screenToWorld(location)
                return (target(at: world, viewport: viewport), world)
            },
            setTarget: { target in
                if case .content(let id) = target { mirror.drop(over: id) } else { mirror.drop(over: nil) }
            }
        )
    }

    // MARK: - Pointer gesture

    private func pointerGesture(viewport: Viewport) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .updating($isGestureActive) { _, active, _ in active = true }
            .onChanged { value in
                // An input extension owns the input (N-INPUT-2).
                guard !state.isInputClaimed else { return }
                // A two-finger pan or zoom owns this touch: it presses nothing, and its
                // later moves and release reach an idle machine (N-TWO-4).
                if state.isViewportGestureActive {
                    isPointerDown = true
                    return
                }
                // The press opened the long-press menu (SPEC, Paste): it acts on nothing more.
                #if os(iOS)
                // UIKit resets this on touch-down. Even the first update can arrive after lift.
                if state.pressOpenedMenu { return }
                #else
                if isPointerDown, state.pressOpenedMenu { return }
                #endif
                if !isPointerDown {
                    isPointerDown = true
                    pressWasDoubleClick = false
                    state.pressOpenedMenu = false
                    state.pressHeldForMenu = false
                    // T-3: with content interaction suspended a press acts on nothing.
                    guard configuration.allowsContentInteraction else { return }
                    press(at: value.startLocation, viewport: viewport)
                    // The system decides what a double click is (interval and distance; on
                    // iOS the host also requires the taps at one place, Stage 3g G-3): the
                    // second press of one has count 2, which the host reports before or
                    // after this press. A tap-count gesture would pair any two taps in
                    // time, even at different places.
                    let start = value.startLocation
                    state.surfacePressed(at: start) {
                        pressWasDoubleClick = true
                        doubleClick(at: start, viewport: viewport)
                    }
                }
                guard configuration.allowsContentInteraction else { return }
                movePointer(to: value.location, viewport: viewport)
            }
            .onEnded { value in
                guard isPointerDown else { return }
                isPointerDown = false
                guard configuration.allowsContentInteraction, !state.pressOpenedMenu else { return }
                // T-1: a press released without moving is a tap (unless it was the second
                // press of a double click, reported as such).
                let moved = hypot(value.translation.width, value.translation.height)
                var tapped: (target: NoteTap<ID>.Target, world: CGPoint)?
                if moved < Self.tapSlop, !pressWasDoubleClick, !state.pressOpenedMenu, !state.pressHeldForMenu, !state.isViewportGestureActive, !state.isInputClaimed {
                    let world = viewport.screenToWorld(value.startLocation)
                    let target = target(at: world, viewport: viewport)
                    state.tap(target, at: world)
                    tapped = (target, world)
                }
                movePointer(to: value.location, viewport: viewport)
                releasePointer()
                // Stage 3o TT-1: once the press is released and the selection settled.
                if let tapped, editsOnTap(tapped.target) {
                    state.tapEdit(tapped.target, at: tapped.world)
                }
            }
    }

    /// Releases the pointer interaction: commits it, dropping moved roots into the
    /// container under them (G-3).
    private func releasePointer() {
        let index = index
        let connectors = connectors
        let dropping = dropping
        state.releasePointer(
            isPresent: { index.positionByID[$0] != nil || connectors.positionByID[$0] != nil },
            dropTarget: dropping.target(moving: Set(state.machine.overrides.keys))
        )
    }

    private var dropping: DropTargeting<ID> {
        DropTargeting(index: index, sources: sources, slots: state.slots)
    }

    /// The slot a drag would end in, in world space (Stage 3k S-5).
    private func dropSlot(_ mode: InteractionMachine<ID>.Mode, overrides: [ID: CGRect]) -> CGRect? {
        guard case .drag(let drag) = mode, drag.translation != .zero, !state.slots.isEmpty else { return nil }
        let moving = Set(overrides.keys)
        for root in drag.hierarchy.roots {
            guard let frame = overrides[root], dropping.fillsSlots(root),
                  !SlotPlacement.staysInSlot(root, frame: frame, index: index, slots: state.slots) else { continue }
            if let landing = SlotPlacement.landing(root, frame: frame, moving: moving, index: index, slots: state.slots) { return landing.frame }
        }
        return nil
    }

    private func press(at screenPoint: CGPoint, viewport: Viewport) {
        let world = viewport.screenToWorld(screenPoint)
        let additive = isAdditiveModifierDown
        let frames = index.frames
        let positionByID = index.positionByID

        if !additive, let port = targeting.declaredPort(at: world, zoom: viewport.zoom, editing: state.editing) {
            state.pressPort(port, at: world, isConnectable: true, declared: true)
            return
        }
        // CN-2: border and content start areas, selected or not.
        if !additive, state.machine.mode == .idle,
           let source = targeting.startArea(at: world, zoom: viewport.zoom, editing: state.editing) {
            state.pressPort(source, at: world, isConnectable: true, declared: true)
            return
        }
        switch target(at: world, viewport: viewport) {
        case .content(let id):
            guard let position = positionByID[id] else {
                preconditionFailure("A hit content is missing from the index")
            }
            let connectors = connectors
            let index = index
            let snap = configuration.snapGrid.map { InteractionMachine<ID>.Snap(grid: $0, origin: frames[position].origin) }
            state.pressContent(
                id, additive: additive, at: world,
                // L-2: a press on a pinned content selects it and moves nothing.
                startsDrag: !index.isPinned(position),
                framesInDataOrder: { requested in NoteHierarchy.moveSet(requested, index: index) },
                hierarchy: { start in NoteHierarchy.hierarchy(start, index: index) },
                snap: snap,
                routesBetween: { moved in connectors.routes(between: moved) }
            )
        case .connector(let id):
            state.pressConnector(id, additive: additive)
        case .empty:
            state.pressEmpty(additive: additive, at: world)
        }
    }

    private func movePointer(to screenPoint: CGPoint, viewport: Viewport) {
        let ids = index.ids
        let targeting = targeting
        state.movePointer(
            to: viewport.screenToWorld(screenPoint),
            contents: { rect in
                Set(index.positions(meeting: rect).map { ids[$0] }).union(connectors(inside: rect))
            },
            connectTarget: { source, point in targeting.target(from: source, at: point, zoom: viewport.zoom) }
        )
    }

    /// Where connection drafts start and end (Stage 3e CN-2).
    private var targeting: ConnectionTargeting<ID> {
        ConnectionTargeting(index: index, sources: sources, ports: state.ports, rule: connectionRule, handleSize: configuration.handleSize)
    }

    private var isAdditiveModifierDown: Bool {
        #if os(macOS)
        // The modifiers of the event that caused the press, not the keyboard's state when
        // the gesture callback runs, which can differ.
        let flags = NSApp?.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
        return flags.contains(.command) || flags.contains(.shift)
        #else
        // The modifiers of the touch's event, which the host's press observer records as
        // the touch begins (Stage 3g G-4).
        return state.pressIsAdditive
        #endif
    }
}
