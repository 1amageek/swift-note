import SwiftUI
import UniformTypeIdentifiers

/// A pannable, zoomable surface that places the app's contents at world-space frames.
///
/// The app owns its data and declares it in collections (Stage 3a). The note reads each
/// element's `id` and frame, and builds a content's view only near the visible region.
/// Any SwiftUI view can be a content. The note never changes the app's data: moves and
/// resizes are reported as one `NoteEdit` per operation through `onNoteEdit(_:)`.
///
/// ```swift
/// Note(selection: $selection) {
///     NoteContents(cards, frame: \.frame) { card in CardView(card) }
///     NoteConnectors(links, connection: \.connection)
/// }
/// .onNoteEdit { edit in model.apply(edit) }
/// ```
public struct Note<ID: Hashable & Sendable, Contents: NoteContent>: View where Contents.ID == ID {

    private let contents: Contents
    private let selection: Binding<Set<ID>>?
    private let editing: Binding<ID?>?
    private let viewport: Binding<Viewport>?
    private var configuration = NoteConfiguration()
    private var issueHandler: (([NoteIssue<ID>]) -> Void)?
    private var editHandler: ((NoteEdit<ID>) -> Void)?
    private var interactionHandler: ((NoteInteractionEvent<ID>) -> Void)?
    private var tapHandler: ((NoteTap<ID>) -> Void)?
    private var pasteHandling: NotePasteHandling?
    private var holdHandler: (@MainActor (NoteHold) -> Void)?
    private var copyHandling: NoteCopyHandling<ID>?
    private var drop: NoteSurface<ID>.DropHandling?
    private var connectorAccessory: ((NoteConnectorAccessoryContext<ID>) -> AnyView)?
    private var overlays: [(alignment: Alignment, view: AnyView)] = []
    private var decoration: (@Sendable (inout GraphicsContext, NoteSelectionContext<ID>) -> Void)?
    private var usesStandardDecoration = true
    private var accessory: ((NoteSelectionContext<ID>) -> AnyView)?
    private var connectionRule: (NoteConnection<ID>) -> Bool = { $0.source.content != $0.target.content }
    private var liveFailureHandler: ((ID, NoteLiveFailure) -> Void)?
    private var layers: [NoteLayer] = []
    private var inputExtensions: [any NoteInputExtension] = []
    private var viewportController: NoteViewportController<ID>?
    private var connectionController: NoteConnectionController<ID>?
    private var moveController: NoteMoveController<ID>?
    private var rejectionHandler: ((NoteConnection<ID>) -> Void)?
    private var document: AnyHashable?
    private var affordances: ((NoteAffordanceContext<ID>) -> AnyView)?
    private var frameAnimation: (animation: NoteFrameAnimation, value: AnyHashable)?


    /// Creates a note.
    ///
    /// - Parameters:
    ///   - selection: the app's selection. Taps and rectangle selections write it; without
    ///     a binding nothing is selected and a drag moves only the pressed content.
    ///   - editing: the content being edited. A double click on an editable content sets it;
    ///     Escape or a press elsewhere on the note clears it.
    ///   - viewport: the app's viewport. The note adopts changes to it and writes the live
    ///     viewport back once when a pan or zoom ends.
    ///   - contents: the collections of contents and connectors, in drawing order.
    public init(
        selection: Binding<Set<ID>>? = nil,
        editing: Binding<ID?>? = nil,
        viewport: Binding<Viewport>? = nil,
        @NoteContentBuilder contents: () -> Contents
    ) {
        self.contents = contents()
        self.selection = selection
        self.editing = editing
        self.viewport = viewport
    }

    public var body: some View {
        // Stage 3f D-2: the note's state lives per document. Another document gets fresh
        // state; the previous surface shuts down (its interaction and viewport motion end
        // without an edit or a binding write).
        NoteDocumentHost(note: self, document: document)
    }

    /// The note for one document's state. Runs only when the app's inputs change;
    /// viewport changes and pointer moves are observed inside `NoteSurface`.
    fileprivate func content(
        index: ContentIndex<ID>, residency: Residency<ID>, state: SurfaceState<ID>, connectorIndex: ConnectorIndex<ID>
    ) -> some View {
        var declaration = NoteDeclaration<ID>()
        contents._declare(into: &declaration)
        let sources = declaration.sources
        // M-1: frames that come with another value of the app's are moved to.
        let isMoved = frameAnimation.map { state.frameMotionValue != nil && state.frameMotionValue != $0.value } ?? false
        let drawn = isMoved ? state.drawnStarts(Dictionary(zip(index.ids, index.frames)) { first, _ in first }) : [:]
        index.sync(sources, cellSize: configuration.gridCellSize)
        state.frameMotionValue = frameAnimation?.value
        if isMoved, let frameAnimation {
            var start: [ID: FrameMotion<ID>.Start] = [:]
            for (id, from) in drawn {
                guard let position = index.positionByID[id], index.frames[position] != from.frame else { continue }
                var from = from
                from.animatesSize = sources[index.sourceIndices[position]].animatesSize(at: index.dataOffsets[position])
                start[id] = from
            }
            state.startFrameMotion(from: start, to: { id in index.positionByID[id].map { index.frames[$0] } }, animation: frameAnimation.animation)
        }
        state.clearLeftFrames()
        connectorIndex.sync(declaration.connectors, contents: index, cellSize: configuration.gridCellSize)
        state.ports.prune { [index] id in index.positionByID[id] != nil }
        state.dragRegions.prune { [index] id in index.positionByID[id] != nil }
        state.slots.prune { [index] id in index.positionByID[id] != nil }
        state.neededSlotFrames = { [index, slots = state.slots] in SlotPlacement.frames(index: index, slots: slots) }
        if index.hasHeldContents { state.scheduleSlotFit() }
        state.viewportBinding = viewport
        state.isReadOnly = configuration.isReadOnly
        state.pasteHandling = pasteHandling
        state.holdHandler = holdHandler
        state.copyHandling = copyHandling
        state.presentSelection = { [index, connectorIndex] ids in NoteDeletion.of(ids, contents: index, connectors: connectorIndex) }
        state.allowsPan = configuration.allowsPan
        state.allowsZoom = configuration.allowsZoom
        viewportController?.attach(state: state, index: index, limits: configuration.zoomLimits)
        connectionController?.attach(
            state: state,
            targeting: ConnectionTargeting(index: index, sources: sources, ports: state.ports, rule: connectionRule, handleSize: configuration.handleSize),
            isPresent: { [index] id in index.positionByID[id] != nil }
        )
        moveController?.attach(
            state: state, index: index, connectors: connectorIndex,
            dropping: DropTargeting(index: index, sources: sources, slots: state.slots), grid: configuration.snapGrid
        )
        state.rejectionHandler = rejectionHandler
        state.selectionBinding = selection
        state.editingBinding = editing
        state.tapHandler = tapHandler
        state.frameOf = { id in index.positionByID[id].map { index.frames[$0] } }
        state.angleOf = { id in index.positionByID[id].map { index.rotation($0) } ?? 0 }
        state.editHandler = editHandler
        state.interactionHandler = interactionHandler
        let liveFailureHandler = liveFailureHandler
        state.live.failureHandler = liveFailureHandler.map { handler in
            { key, failure in
                if let id = key.base as? ID { handler(id, failure) }
            }
        }
        let limits = configuration.zoomLimits
        var loading = Set<ID>()
        for source in sources { source.collectLoading(into: &loading) }

        let surface = NoteSurface(
            sources: sources,
            index: index,
            indexRevision: index.revision,
            residency: residency,
            state: state,
            configuration: configuration,
            connectors: connectorIndex,
            connectionRule: connectionRule,
            decoration: usesStandardDecoration ? Self.standardDecoration(configuration) : decoration,
            accessory: accessory,
            layers: layers,
            drop: drop,
            connectorAccessory: connectorAccessory,
            overlays: overlays,
            affordances: affordances ?? { AnyView(NoteStandardAffordances($0)) }
        )

        return SurfaceInputHost(
            onPan: { delta in state.pan(by: delta) },
            onZoom: { factor, anchor in state.zoom(by: factor, anchor: anchor, limits: limits) },
            onDelete: {
                state.deleteSelection { ids in
                    NoteDeletion.of(ids, contents: index, connectors: connectorIndex)
                }
            },
            onPress: { clickCount, point, additive in
                state.recordPress(clickCount: clickCount, at: point)
                state.pressIsAdditive = additive
            },
            onEscape: { state.endEditing() },
            canPaste: { state.canPaste() },
            onPaste: { point in state.paste(at: point) },
            onMenuPress: { point in state.menuPress(at: point) },
            holds: NoteHostHolds(
                isOffered: { state.holdHandler != nil },
                begin: { point, fromPress in state.beginHold(at: point, fromPress: fromPress, isPointer: true) },
                update: { phase, point in state.continueHold(phase, at: point) }
            ),
            copyActions: NoteHostCopyActions(
                canCopy: { state.canCopy() }, canCut: { state.canCut() }, canDuplicate: { state.canDuplicate() },
                copy: { state.copySelection() }, cut: { state.cutSelection() }, duplicate: { state.duplicateSelection() }
            ),
            isEditing: (editing?.wrappedValue ?? nil) != nil,
            keysRevision: state.keysRevision,
            inputExtensions: inputExtensions,
            viewport: { state.viewport },
            hitTest: { world in
                Self.hit(at: world, index: index, sources: sources, editing: state.editing)
            },
            claimChanged: { claimed in state.setInputClaimed(claimed) },
            viewportGestureChanged: { active in state.setViewportGesture(active) },
            content: surface
        )
        .onChange(of: loading, initial: true) { _, loading in
            state.live.setLoading(Set(loading.map(AnyHashable.init)))
        }
        .onChange(of: viewport?.wrappedValue, initial: true) { _, newValue in
            guard let newValue else { return }
            if !state.adopt(newValue, limits: limits) {
                issueHandler?([.invalidViewport(newValue)])
            }
        }
        .onChange(of: selection?.wrappedValue, initial: true) { _, newValue in
            state.selectionMirror.update(newValue ?? [])
        }
        .onChange(of: editing?.wrappedValue) { _, newValue in
            state.editingChanged(to: newValue ?? nil)
        }
        .onChange(of: index.revision) {
            // After the update, so interaction events reach the app outside a view update.
            state.appDataChanged(
                frame: { id in index.positionByID[id].map { index.frames[$0] } },
                joints: { id in connectorIndex.positionByID[id].map { connectorIndex.records[$0].connection.joints } },
                hierarchy: NoteHierarchy.probe(index)
            )
        }
        .onChange(of: index.issueRevision, initial: true) {
            let issues = index.issues
            guard !issues.isEmpty else { return }
            issueHandler?(issues)
        }
        .onChange(of: connectorIndex.issueRevision, initial: true) {
            let issues = connectorIndex.issues
            guard !issues.isEmpty else { return }
            issueHandler?(issues)
        }
        .onDisappear {
            state.shutdown()
        }
        // Stage 3s: a drag layer above draws this note's moves. Published here, outside the
        // hosted surface, so it reaches the app's views.
        .anchorPreference(key: DragLiftPreference.self, value: .bounds) { anchor in
            [DragLiftSource(owner: ObjectIdentifier(state), revision: index.revision, anchor: anchor) { size, style in
                AnyView(DragLiftView(surface: surface, size: size, style: style))
            }]
        }
    }

    /// The topmost content at a world point for input extensions (N-HIT-1): the edited
    /// content first (its live view is above the Canvas), then the contents in reverse
    /// data order.
    static func hit(at world: CGPoint, index: ContentIndex<ID>, sources: [ContentSource<ID>], editing: ID?) -> NoteHit? {
        if let editing, let position = index.positionByID[editing], index.frames[position].contains(world) {
            return NoteHit(id: AnyHashable(editing), takesPencil: true)
        }
        guard let position = index.topmostPosition(at: world) else { return nil }
        let takesPencil = sources[index.sourceIndices[position]].takesPencil(at: index.dataOffsets[position])
        return NoteHit(id: AnyHashable(index.ids[position]), takesPencil: takesPencil)
    }

    // MARK: - Connectors

    /// Renders a world region of the note offscreen (Stage 3f D-3): its contents,
    /// connectors and layers, without selection, editing or overlays, for example for a
    /// document preview.
    ///
    /// - Parameters:
    ///   - region: the world region; nil for the rotated bounds of all contents.
    ///   - scale: pixels per world point.
    /// - Returns: the image and what it does not show as it is (`incomplete`).
    @MainActor
    public func snapshot(of region: CGRect? = nil, scale: CGFloat = 1) throws(NoteSnapshotError) -> NoteSnapshot<ID> {
        var declaration = NoteDeclaration<ID>()
        contents._declare(into: &declaration)
        let sources = declaration.sources
        var configuration = configuration
        // Every content in the region is admitted in the one pass the renderer draws.
        configuration.admissionsPerPass = .max
        let index = ContentIndex<ID>(cellSize: configuration.gridCellSize)
        index.sync(sources, cellSize: configuration.gridCellSize)
        let connectors = ConnectorIndex<ID>(cellSize: configuration.gridCellSize)
        connectors.sync(declaration.connectors, contents: index, cellSize: configuration.gridCellSize)

        let bounds: CGRect
        if let region {
            bounds = region
        } else {
            guard index.count > 0 else { throw .emptyRegion }
            bounds = (1..<index.count).reduce(index.bounds[0]) { $0.union(index.bounds[$1]) }
        }
        guard bounds.minX.isFinite, bounds.minY.isFinite, bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 0, bounds.height > 0, scale.isFinite, scale > 0 else { throw .emptyRegion }
        let limit = CGFloat(NoteSnapshotError.maximumPixels)
        guard (bounds.width * scale).rounded(.up) <= limit, (bounds.height * scale).rounded(.up) <= limit else { throw .tooLarge }

        let state = SurfaceState<ID>()
        state.isReadOnly = true
        state.adopt(Viewport(offset: CGPoint(x: -bounds.minX, y: -bounds.minY), zoom: 1), limits: 1...1)
        var loading = Set<ID>()
        for source in sources { source.collectLoading(into: &loading) }
        state.live.setLoading(Set(loading.map(AnyHashable.init)))
        let probe = SnapshotProbe()
        state.live.snapshotProbe = probe

        let surface = NoteSurface(
            sources: sources, index: index, indexRevision: index.revision, residency: Residency<ID>(),
            state: state, configuration: configuration, connectors: connectors, connectionRule: { _ in false },
            decoration: nil, accessory: nil, layers: layers
        )
        .frame(width: bounds.width, height: bounds.height)
        let renderer = ImageRenderer(content: surface)
        renderer.scale = scale
        guard let image = renderer.cgImage else { throw .renderFailed }

        var incomplete = Set(probe.placeholders.compactMap { $0.base as? ID })
        for id in loading {
            if let position = index.positionByID[id], index.bounds[position].intersects(bounds) { incomplete.insert(id) }
        }
        // Ports a content declares from its view are registered by its lifecycle, which an
        // offscreen pass does not run: such ends are drawn at the border.
        let standard = Set(NotePort.standard(size: CGSize(width: 1, height: 1)).map(\.name))
        for position in connectors.positions(intersecting: bounds) {
            let record = connectors.records[position]
            let ports = [record.connection.source.port, record.connection.target.port].compactMap { $0 }
            if ports.contains(where: { !standard.contains($0) }) { incomplete.insert(record.id) }
        }
        return NoteSnapshot(image: image, region: bounds, incomplete: incomplete)
    }

    /// Moves contents to frames the app changes together with `value`, from where they are
    /// drawn (Stage 3l), for example when the app lays contents out after a drop:
    ///
    /// ```swift
    /// Note(selection: $selection) { … }
    ///     .noteFrameAnimation(.spring(), value: model.layoutRevision)
    /// ```
    ///
    /// Only drawing follows: the app's frames hold at once for hit testing and edits. Frames
    /// changed without a change of `value` are drawn at once, and so is everything while the
    /// user drags or prefers reduced motion.
    public func noteFrameAnimation(_ animation: NoteFrameAnimation = .default, value: some Hashable & Sendable) -> Note {
        var copy = self
        copy.frameAnimation = (animation, AnyHashable(value))
        return copy
    }

    /// Names the document the note shows (Stage 3f D-2). When it changes, the note
    /// cancels the interaction, ends viewport motion without writing the binding, and
    /// starts the new document with fresh state (ports, drag regions, hover, live posters,
    /// content views), so a content of the new document that has the ID of an old one
    /// starts fresh; it then adopts the new document's viewport.
    public func noteDocument(_ id: some Hashable) -> Note {
        var copy = self
        copy.document = AnyHashable(id)
        return copy
    }

    /// Lets the app read the connection draft and drive one (Stage 3e CN-3).
    public func noteConnectionController(_ controller: NoteConnectionController<ID>) -> Note {
        var copy = self
        copy.connectionController = controller
        return copy
    }

    /// Attaches a controller that moves contents as the pointer would (Stage 3m).
    public func noteMoveController(_ controller: NoteMoveController<ID>) -> Note {
        var copy = self
        copy.moveController = controller
        return copy
    }

    /// Reports a connection the rule refused when a draft ended over it (Stage 3e CN-4,
    /// package F-2). Nothing is written; the app may explain why.
    public func onNoteConnectionRejected(_ handler: @escaping (NoteConnection<ID>) -> Void) -> Note {
        var copy = self
        copy.rejectionHandler = handler
        return copy
    }

    /// Decides whether a dragged connection may be made; checked while dragging (to show
    /// it) and on release. The default accepts any two different contents.
    public func noteConnectionRule(_ rule: @escaping (NoteConnection<ID>) -> Bool) -> Note {
        var copy = self
        copy.connectionRule = rule
        return copy
    }

    // MARK: - LiveNode

    /// Receives posters that could not be produced, with the content and stage (L-4).
    public func onNoteLiveFailure(_ handler: @escaping (ID, NoteLiveFailure) -> Void) -> Note {
        var copy = self
        copy.liveFailureHandler = handler
        return copy
    }

    /// Adds a world layer (N-LAYER-1), drawn under or over the contents in the order
    /// layers are added.
    public func noteLayer(_ layer: NoteLayer) -> Note {
        var copy = self
        copy.layers.append(layer)
        return copy
    }

    /// Adds an input extension (N-INPUT-1): on iOS it is installed on the surface host.
    public func noteInputExtension(_ inputExtension: any NoteInputExtension) -> Note {
        var copy = self
        copy.inputExtensions.append(inputExtension)
        return copy
    }

    /// Lets the app move the viewport (fit, center, animated changes) and observe it live
    /// (Stage 3c V-1, V-4).
    public func noteViewportController(_ controller: NoteViewportController<ID>) -> Note {
        var copy = self
        copy.viewportController = controller
        return copy
    }

    /// Replaces the note's operational configuration.
    public func noteConfiguration(_ configuration: NoteConfiguration) -> Note {
        var copy = self
        copy.configuration = configuration
        return copy
    }

    /// Receives problems found in the data or viewport. Contents with an issue are
    /// not drawn.
    public func onNoteIssue(_ handler: @escaping ([NoteIssue<ID>]) -> Void) -> Note {
        var copy = self
        copy.issueHandler = handler
        return copy
    }

    /// Receives one edit per committed move or resize. Apply `after` to the data to
    /// keep the result; apply `before` to undo it.
    public func onNoteEdit(_ handler: @escaping (NoteEdit<ID>) -> Void) -> Note {
        var copy = self
        copy.editHandler = handler
        return copy
    }

    /// Receives the begin and end of every pointer interaction.
    public func onNoteInteraction(_ handler: @escaping (NoteInteractionEvent<ID>) -> Void) -> Note {
        var copy = self
        copy.interactionHandler = handler
        return copy
    }

    /// Draws the selection: outlines and the rectangle of a rectangle selection. It runs
    /// in the same pass as the contents, in screen coordinates, and replaces the standard
    /// look (`NoteSelectionDecoration.drawStandard`), which it can call. Pass nil to draw
    /// nothing. Resize handles are views of `noteResizeHandleStyle` (Stage 3h).
    public func noteSelectionDecoration(
        _ draw: (@Sendable (inout GraphicsContext, NoteSelectionContext<ID>) -> Void)?
    ) -> Note {
        var copy = self
        copy.decoration = draw
        copy.usesStandardDecoration = false
        return copy
    }

    /// Places an app view at the label point of each selected connector, in screen space
    /// above the contents (Stage 3d T-6), for example buttons that act on the connector.
    public func noteConnectorAccessory<Accessory: View>(
        @ViewBuilder _ content: @escaping (NoteConnectorAccessoryContext<ID>) -> Accessory
    ) -> Note {
        var copy = self
        copy.connectorAccessory = { AnyView(content($0)) }
        return copy
    }

    /// Places screen-fixed app views above the note (Stage 3d T-7), for example a minimap
    /// or tool buttons: scrolling and two-finger pans over them still move the viewport,
    /// and their own controls take clicks. Several overlays are stacked in order.
    public func noteOverlay<Overlay: View>(alignment: Alignment = .topLeading, @ViewBuilder _ content: () -> Overlay) -> Note {
        var copy = self
        copy.overlays.append((alignment, AnyView(content())))
        return copy
    }

    /// Replaces the note's affordance layer (Stage 3i UI-1): the views the user presses
    /// to resize contents, move or insert joints, and start connections, above the
    /// contents in the `.noteSurface` coordinate space. The default is
    /// `NoteStandardAffordances(context)`, built on the same context, which a replacement
    /// can also contain. NoteCore hit-tests no affordance itself: what this view does not
    /// offer, the user cannot do (contents still move, and declared handle ports and
    /// connection start areas still work).
    ///
    /// ```swift
    /// // A resize grip at the bottom-trailing corner only, inside the content.
    /// .noteAffordances { context in
    ///     if let content = context.resizable, !content.isEdited {
    ///         Grip()
    ///             .position(content.point(of: .bottomTrailing, inset: 10))
    ///             .noteAffordanceDrag { point in
    ///                 context.resize.begin(content.id, handle: .bottomTrailing, at: point)
    ///             } update: { context.resize.update(to: $0) }
    ///               end: { context.resize.end() } cancel: { context.resize.cancel() }
    ///     }
    /// }
    /// ```
    public func noteAffordances<Affordances: View>(
        @ViewBuilder _ content: @escaping (NoteAffordanceContext<ID>) -> Affordances
    ) -> Note {
        var copy = self
        copy.affordances = { AnyView(content($0)) }
        return copy
    }

    /// Places app controls near the selection, above the note, in screen coordinates.
    public func noteSelectionAccessory<Accessory: View>(
        @ViewBuilder _ content: @escaping (NoteSelectionContext<ID>) -> Accessory
    ) -> Note {
        var copy = self
        copy.accessory = { AnyView(content($0)) }
        return copy
    }

    private static func standardDecoration(
        _ configuration: NoteConfiguration
    ) -> @Sendable (inout GraphicsContext, NoteSelectionContext<ID>) -> Void {
        let color = configuration.selectionColor
        let lineWidth = configuration.selectionLineWidth
        return { context, selection in
            NoteSelectionDecoration.drawStandard(in: &context, selection, color: color, lineWidth: lineWidth)
        }
    }

    /// Receives external drags of the given types over the note by phase, with what they
    /// are over (Stage 3d T-2). Return true to accept: while updating, the drag shows it can
    /// drop; when performed, the drop succeeds. The note itself emits no edit.
    public func onNoteDrop(of types: [UTType], perform handler: @escaping (NoteDrop<ID>) -> Bool) -> Note {
        var copy = self
        copy.drop = NoteSurface<ID>.DropHandling(types: types, handler: handler)
        return copy
    }

    /// Takes the platform's paste action (Command-V, Edit › Paste, and on iOS the Paste of the
    /// menu a long press on empty space opens) on the surface while it is idle and nothing is
    /// edited (SPEC, Paste). `canPaste` says whether the app has something to paste now (it
    /// decides whether Edit › Paste is enabled and whether the long-press menu opens);
    /// `perform` pastes it, given the world point the paste was asked at (the long press's),
    /// or nil when the paste has no place (Command-V, Edit › Paste). The note does not read
    /// the pasteboard and emits no edit: what is pasted is the app's.
    public func onNotePaste(canPaste: @escaping @MainActor () -> Bool, perform: @escaping @MainActor (CGPoint?) -> Void) -> Note {
        var copy = self
        copy.pasteHandling = NotePasteHandling(canPaste: canPaste, perform: perform)
        return copy
    }

    /// Takes holds on empty space (SPEC, Holding Empty Space): a finger's long press on iOS;
    /// on either platform a secondary click (a right click, a two-finger click) or a left click held
    /// still. The note decides what empty space is and reports each hold as it goes, `began`,
    /// `moved`, then `ended` or `cancelled`, at the point in the note's own space and in the
    /// world; it writes no selection and emits no edit. A long press then opens no paste menu:
    /// the app offers paste itself if it wants. Not while a content is edited or the note is
    /// read-only.
    public func onNoteHold(_ handler: @escaping @MainActor (NoteHold) -> Void) -> Note {
        var copy = self
        copy.holdHandler = handler
        return copy
    }

    /// Takes the platform's copy, cut and duplicate actions on the surface (SPEC, Copy):
    /// Command-C, Command-X and Edit › Copy and Cut; the `duplicate:` action, which the app's
    /// own menu item or key sends (Command-D); and on iOS the Cut, Copy and Duplicate of the
    /// menu a held press on a content opens. They act on the selected contents and connectors
    /// as Delete takes them (a group with its members, the connectors attached), in data order,
    /// while nothing else is under way; while a content is edited, only when its editor did not
    /// take the action (a cell's text being typed copies its text).
    ///
    /// `canCopy` says whether those can be copied (it decides whether the menu items are
    /// enabled); `copy` copies them, true when it did. A cut is a copy and then, only when it
    /// copied, the note's own deletion of the same contents and connectors in one `.delete`
    /// edit, as Delete makes. `duplicate` duplicates them in place (the note emits nothing);
    /// without it there is no duplicate action. Copy works on a read-only note; cut and
    /// duplicate do not.
    public func onNoteCopy(
        canCopy: @escaping @MainActor ([ID]) -> Bool,
        copy: @escaping @MainActor ([ID]) -> Bool,
        duplicate: (@MainActor ([ID]) -> Void)? = nil
    ) -> Note {
        var note = self
        note.copyHandling = NoteCopyHandling(canCopy: canCopy, copy: copy, duplicate: duplicate)
        return note
    }

    /// Receives every tap or click (count 1) and double tap or double click (count 2) with
    /// what it landed on: a content, a connector or empty space, and its world location
    /// (Stage 3d T-1).
    public func onNoteTap(_ handler: @escaping (NoteTap<ID>) -> Void) -> Note {
        var copy = self
        copy.tapHandler = handler
        return copy
    }
}

/// Gives each document its own note state (Stage 3f D-2), and ends the previous one's
/// interaction at the switch: on iOS a view that a touch is on stays until the touch ends,
/// and its release would edit a document no longer shown (Stage 3m AM-4).
private struct NoteDocumentHost<ID: Hashable & Sendable, Contents: NoteContent>: View where Contents.ID == ID {
    let note: Note<ID, Contents>
    let document: AnyHashable?
    @State private var shown = NoteShownState<ID>()

    var body: some View {
        NoteStateHost(note: note, shown: shown).id(document)
    }
}

/// The state of the document a note shows.
@MainActor
private final class NoteShownState<ID: Hashable & Sendable> {
    private weak var state: SurfaceState<ID>?

    func show(_ state: SurfaceState<ID>) {
        guard self.state !== state else { return }
        self.state?.shutdown()
        self.state = state
    }
}

/// Holds one document's note state (Stage 3f D-2); `NoteDocumentHost` gives it a new identity
/// per document.
private struct NoteStateHost<ID: Hashable & Sendable, Contents: NoteContent>: View where Contents.ID == ID {
    let note: Note<ID, Contents>
    let shown: NoteShownState<ID>

    @State private var index = ContentIndex<ID>(cellSize: NoteConfiguration().gridCellSize)
    @State private var residency = Residency<ID>()
    @State private var state = SurfaceState<ID>()
    @State private var connectorIndex = ConnectorIndex<ID>(cellSize: NoteConfiguration().gridCellSize)

    var body: some View {
        note.content(index: index, residency: residency, state: state, connectorIndex: connectorIndex)
            .onAppear { shown.show(state) }
    }
}
