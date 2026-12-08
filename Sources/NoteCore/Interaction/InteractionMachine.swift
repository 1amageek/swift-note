import CoreGraphics

/// The pointer interaction state machine of the Stage 2 contract.
///
/// Each method corresponds to a transition of
/// `Verification/Interaction/Interaction.tla` and returns the effects the caller must
/// apply: selection writes, edits and interaction events. The machine never reads
/// app state itself; the caller passes the current selection and frames.
struct InteractionMachine<ID: Hashable & Sendable> {

    /// Who drives a draft (Stage 3e CN-3) or a move (Stage 3m AM-1): only its owner moves
    /// and ends it.
    enum Owner: Equatable { case pointer, app }

    struct Drag: Equatable {
        /// Moving contents with their frames at the press, in data order.
        let start: [(id: ID, frame: CGRect)]
        let origin: CGPoint
        var translation: CGSize
        /// The pointer now, not snapped (MD-3); nil until it moves (the press point then).
        var pointer: CGPoint? = nil
        /// Connectors whose two ends both move, with their ends and their joints at the
        /// press (J-5).
        var routes: [Route] = []
        /// The hierarchy of the moving contents at the press (Stage 3b G-2, G-3).
        var hierarchy = Hierarchy()
        /// SN-1: the grid and the pressed content's frame origin at the press.
        var snap: Snap?
        var owner: Owner = .pointer

        mutating func move(to point: CGPoint) {
            let raw = CGSize(width: point.x - origin.x, height: point.y - origin.y)
            translation = snap?.snapped(raw) ?? raw
            pointer = point
        }

        static func == (lhs: Drag, rhs: Drag) -> Bool {
            lhs.origin == rhs.origin && lhs.translation == rhs.translation && lhs.pointer == rhs.pointer
                && lhs.start.map(\.id) == rhs.start.map(\.id)
                && lhs.start.map(\.frame) == rhs.start.map(\.frame)
                && lhs.routes == rhs.routes && lhs.hierarchy == rhs.hierarchy && lhs.snap == rhs.snap && lhs.owner == rhs.owner
        }
    }

    /// The moving contents' places in the hierarchy at the press.
    struct Hierarchy: Equatable {
        /// Moving contents whose parent is not moving, in data order (G-3).
        var roots: [ID] = []
        /// The parent of every moving content at the press; absent for top-level ones.
        var parents: [ID: ID] = [:]
    }

    /// SN-1: a grid, and the frame origin that lands on it.
    struct Snap: Equatable {
        let grid: CGFloat
        let origin: CGPoint

        /// The translation that puts `origin` on the grid nearest `origin + raw`.
        func snapped(_ raw: CGSize) -> CGSize {
            let x = ((origin.x + raw.width) / grid).rounded() * grid
            let y = ((origin.y + raw.height) / grid).rounded() * grid
            return CGSize(width: x - origin.x, height: y - origin.y)
        }
    }

    /// What the app's data says now about the hierarchy, for an app change during a drag.
    struct HierarchyProbe {
        let parent: (ID) -> ID?
        let isPinned: (ID) -> Bool
        /// The roots and all their descendants.
        let moveSet: ([ID]) -> Set<ID>
    }

    struct Route: Equatable {
        let id: ID
        let ends: [ID]
        let joints: [NoteJoint]
    }

    /// Dragging one joint of a connector (J-3).
    struct JointDrag: Equatable {
        let id: ID
        let index: Int
        /// The connector's joints at the press.
        let start: [NoteJoint]
        /// The joints at the press with the dragged one inserted, if it was inserted.
        let base: [NoteJoint]
        let origin: CGPoint
        var joints: [NoteJoint]
    }

    struct Resize: Equatable {
        let id: ID
        let handle: ResizeHandle
        let start: CGRect
        let rule: NoteResizeRule
        let origin: CGPoint
        var frame: CGRect
        /// The content's rotation in radians (RT-6).
        var angle: CGFloat = 0
        /// SN-1 grid for the moving corner of an unrotated content.
        var grid: CGFloat?
    }

    struct Rectangle: Equatable {
        let additive: Bool
        let origin: CGPoint
        var current: CGPoint
        /// Contents under the rectangle.
        var preview: Set<ID>

        var rect: CGRect {
            CGRect(
                x: min(origin.x, current.x), y: min(origin.y, current.y),
                width: abs(current.x - origin.x), height: abs(current.y - origin.y)
            )
        }
    }

    struct Connect: Equatable {
        let source: NoteEndpoint<ID>
        var owner: Owner = .pointer
        var current: CGPoint
        /// The content (and port) under the pointer, if any.
        var target: NoteEndpoint<ID>?
        /// Whether the connection rule accepts the connection to `target`.
        var accepted: Bool
    }

    /// What lies under the pointer during a connection drag.
    struct ConnectTarget: Equatable {
        let endpoint: NoteEndpoint<ID>
        let accepted: Bool
    }

    enum Mode: Equatable {
        case idle
        case drag(Drag)
        case resize(Resize)
        case rectangle(Rectangle)
        case connect(Connect)
        case joint(JointDrag)
    }

    enum Effect: Equatable {
        case select(Set<ID>)
        case setEditing(ID?)
        case edit(NoteEdit<ID>)
        case event(NoteInteractionEvent<ID>)
        /// A connection the rule refused at the end of a draft (Stage 3e CN-4).
        case reject(NoteConnection<ID>)
    }

    private(set) var mode: Mode = .idle

    var isActive: Bool { mode != .idle }

    /// A drag that has not moved yet: a click in progress.
    var isUnmovedDrag: Bool {
        switch mode {
        case .drag(let drag): drag.translation == .zero
        case .joint(let joint): joint.joints == joint.base
        default: false
        }
    }

    /// Joints drawn instead of the app's while an interaction is active.
    var jointOverrides: [ID: [NoteJoint]] {
        switch mode {
        case .drag(let drag) where drag.translation != .zero:
            var result: [ID: [NoteJoint]] = [:]
            for route in drag.routes {
                result[route.id] = route.joints.map { $0.translated(by: drag.translation) }
            }
            return result
        case .joint(let joint):
            return [joint.id: joint.joints]
        default:
            return [:]
        }
    }

    /// Frames drawn instead of the app's frames while an interaction is active.
    var overrides: [ID: CGRect] {
        switch mode {
        case .idle, .rectangle, .connect, .joint:
            return [:]
        case .drag(let drag):
            var result: [ID: CGRect] = [:]
            for entry in drag.start {
                result[entry.id] = entry.frame.offsetBy(dx: drag.translation.width, dy: drag.translation.height)
            }
            return result
        case .resize(let resize):
            return [resize.id: resize.frame]
        }
    }

    /// Contents drawn as selected: the selection, or during a rectangle the preview
    /// combined with the selection it will add to.
    func highlighted(selection: Set<ID>) -> Set<ID> {
        if case .rectangle(let rectangle) = mode {
            return rectangle.additive ? selection.union(rectangle.preview) : rectangle.preview
        }
        return selection
    }

    // MARK: - Transitions

    /// Press on a present content. Additive presses toggle it and stay idle; other
    /// presses select it if needed and start dragging the selection. Every press ends
    /// editing first (E-3); the edited content itself is covered by its live view and
    /// cannot be pressed.
    ///
    /// - Parameter framesInDataOrder: frames of the given present IDs, in data order;
    ///   IDs that are not present are omitted.
    ///   - startsDrag: false selects without starting a drag: the note is read-only
    ///     (RO-1) or the pressed content is pinned (L-2).
    ///   - framesInDataOrder: the contents a drag of the given selection moves (the
    ///     selected ones that are not pinned and their descendants, G-2) with their
    ///     frames, in data order.
    ///   - hierarchy: the roots and parents of those contents (G-3).
    ///   - snap: SN-1 grid; the pressed content's frame origin lands on it.
    mutating func pressContent(
        _ id: ID,
        additive: Bool,
        at point: CGPoint,
        selection: Set<ID>,
        editing: ID?,
        startsDrag: Bool = true,
        framesInDataOrder: (Set<ID>) -> [(id: ID, frame: CGRect)],
        hierarchy: ([(id: ID, frame: CGRect)]) -> Hierarchy = { start in Hierarchy(roots: start.map(\.id)) },
        snap: Snap? = nil,
        routesBetween: (Set<ID>) -> [Route] = { _ in [] }
    ) -> [Effect] {
        guard mode == .idle, id != editing else { return [] }
        var effects = Self.endEditing(editing)
        if additive {
            var toggled = selection
            if toggled.remove(id) == nil {
                toggled.insert(id)
            }
            return effects + [.select(toggled)]
        }
        let dragged = selection.contains(id) ? selection : [id]
        if dragged != selection {
            effects.append(.select(dragged))
        }
        guard startsDrag else { return effects }
        let start = framesInDataOrder(dragged)
        guard !start.isEmpty else { return effects }
        let routes = routesBetween(Set(start.map(\.id))).filter { !$0.joints.isEmpty }
        mode = .drag(Drag(start: start, origin: point, translation: .zero, routes: routes, hierarchy: hierarchy(start), snap: snap))
        effects.append(.event(.began(.drag(Set(start.map(\.id))))))
        return effects
    }

    /// Press on a resize handle of the only selected content.
    mutating func pressHandle(
        _ id: ID,
        handle: ResizeHandle,
        at point: CGPoint,
        frame: CGRect,
        rule: NoteResizeRule,
        editing: ID?,
        angle: CGFloat = 0,
        grid: CGFloat? = nil
    ) -> [Effect] {
        guard mode == .idle, rule.isResizable, id != editing else { return [] }
        mode = .resize(Resize(id: id, handle: handle, start: frame, rule: rule, origin: point, frame: frame, angle: angle, grid: grid))
        return Self.endEditing(editing) + [.event(.began(.resize(id)))]
    }

    /// Press on empty space: starts a rectangle selection.
    mutating func pressEmpty(additive: Bool, at point: CGPoint, editing: ID?) -> [Effect] {
        guard mode == .idle else { return [] }
        mode = .rectangle(Rectangle(additive: additive, origin: point, current: point, preview: []))
        return Self.endEditing(editing) + [.event(.began(.rectangleSelection))]
    }

    /// Press on a port of the only selected connectable content, or on a port a
    /// connectable content declared itself (`declared`), selected or not (K-1).
    mutating func pressPort(_ source: NoteEndpoint<ID>, at point: CGPoint, isConnectable: Bool, declared: Bool = false, selection: Set<ID>, editing: ID?) -> [Effect] {
        guard mode == .idle, isConnectable, selection == [source.content] || declared, source.content != editing else { return [] }
        mode = .connect(Connect(source: source, current: point, target: nil, accepted: false))
        return Self.endEditing(editing) + [.event(.began(.connect(source.content)))]
    }

    /// The app begins a connection draft from `source` (Stage 3e CN-3): only when no
    /// interaction is active. The draft moves and ends only through the app's calls.
    mutating func beginConnection(_ source: NoteEndpoint<ID>, at point: CGPoint, isConnectable: Bool, editing: ID?) -> [Effect] {
        guard mode == .idle, isConnectable, source.content != editing else { return [] }
        mode = .connect(Connect(source: source, owner: .app, current: point, target: nil, accepted: false))
        return Self.endEditing(editing) + [.event(.began(.connect(source.content)))]
    }

    /// The app moves its draft (CN-3). False when no app draft is active.
    mutating func moveConnection(to point: CGPoint, connectTarget: (NoteEndpoint<ID>, CGPoint) -> ConnectTarget?) -> Bool {
        guard case .connect(var connect) = mode, connect.owner == .app else { return false }
        connect.current = point
        let found = connectTarget(connect.source, point)
        connect.target = found?.endpoint
        connect.accepted = found?.accepted ?? false
        mode = .connect(connect)
        return true
    }

    /// The app ends its draft like a release (K-2, CN-4). Nil when no app draft is active.
    mutating func endConnection(isPresent: (ID) -> Bool) -> [Effect]? {
        guard case .connect(let connect) = mode, connect.owner == .app else { return nil }
        mode = .idle
        return Self.finish(connect, isPresent: isPresent)
    }

    /// The app begins moving contents (Stage 3m AM-1): only when no interaction is active.
    /// The move follows and ends only through the app's calls; the selection stays.
    mutating func beginMove(
        _ start: [(id: ID, frame: CGRect)], at point: CGPoint, editing: ID?,
        hierarchy: Hierarchy, snap: Snap?, routes: [Route]
    ) -> [Effect] {
        guard mode == .idle, !start.isEmpty, !start.contains(where: { $0.id == editing }) else { return [] }
        mode = .drag(Drag(
            start: start, origin: point, translation: .zero, routes: routes.filter { !$0.joints.isEmpty },
            hierarchy: hierarchy, snap: snap, owner: .app
        ))
        return Self.endEditing(editing) + [.event(.began(.drag(Set(start.map(\.id)))))]
    }

    /// The app moves what it moves (AM-1). False when it moves nothing.
    mutating func moveMove(to point: CGPoint) -> Bool {
        guard case .drag(var drag) = mode, drag.owner == .app else { return false }
        drag.move(to: point)
        mode = .drag(drag)
        return true
    }

    /// The app ends its move like a release, also one that did not move (AM-2). Nil when it
    /// moves nothing.
    mutating func endMove(dropTarget: ((ID, CGRect) -> DropTarget)?) -> [Effect]? {
        guard case .drag(let drag) = mode, drag.owner == .app else { return nil }
        mode = .idle
        return Self.finish(drag, dropTarget: dropTarget)
    }

    /// Whether the app moves contents (AM-1).
    var isAppMove: Bool {
        if case .drag(let drag) = mode { return drag.owner == .app }
        return false
    }

    /// Whether the app, not the pointer, drives the interaction.
    var isAppDriven: Bool { isAppConnection || isAppMove }

    /// Whether an app-driven draft is active (CN-3).
    var isAppConnection: Bool {
        if case .connect(let connect) = mode { return connect.owner == .app }
        return false
    }

    /// The end of a draft (K-2, CN-4): a connect edit for a present, accepted target; a
    /// rejection for a present, refused one; otherwise neither.
    private static func finish(_ connect: Connect, isPresent: (ID) -> Bool) -> [Effect] {
        let kind = NoteInteractionEvent<ID>.Kind.connect(connect.source.content)
        guard let target = connect.target, isPresent(target.content), isPresent(connect.source.content) else {
            return [.event(.ended(kind, committed: false))]
        }
        let connection = NoteConnection(source: connect.source, target: target)
        guard connect.accepted else {
            return [.reject(connection), .event(.ended(kind, committed: false))]
        }
        return [.edit(.connect(connection)), .event(.ended(kind, committed: true))]
    }

    /// Press on a joint handle (`insert` false) or an insert handle (`insert` true, the
    /// new joint gets `index`) of a connector: starts dragging that joint (J-3).
    mutating func pressJoint(_ id: ID, index: Int, insert: Bool, at point: CGPoint, joints: [NoteJoint], editing: ID?) -> [Effect] {
        guard mode == .idle, index >= 0, insert ? index <= joints.count : index < joints.count else { return [] }
        var base = joints
        if insert { base.insert(NoteJoint(point), at: index) }
        mode = .joint(JointDrag(id: id, index: index, start: joints, base: base, origin: point, joints: base))
        return Self.endEditing(editing) + [.event(.began(.reroute(id)))]
    }

    /// Double click on a joint: removes it with one edit (J-3).
    func removeJoint(_ id: ID, index: Int, joints: [NoteJoint]) -> [Effect] {
        guard mode == .idle, joints.indices.contains(index) else { return [] }
        var after = joints
        after.remove(at: index)
        return [.edit(.reroute(NoteRouteChange(id: id, before: joints, after: after)))]
    }

    /// Press on a connector: selects it (or toggles it), ends editing, starts nothing.
    func pressConnector(_ id: ID, additive: Bool, selection: Set<ID>, editing: ID?) -> [Effect] {
        guard mode == .idle else { return [] }
        var next = selection
        if additive {
            if next.remove(id) == nil { next.insert(id) }
        } else {
            next = [id]
        }
        return Self.endEditing(editing) + (next == selection ? [] : [.select(next)])
    }

    /// Double click on a present content while idle: an editable content becomes the
    /// edited one and the only selected one.
    func doubleClick(_ id: ID, isEditable: Bool, selection: Set<ID>, editing: ID?) -> [Effect] {
        guard mode == .idle, id != editing, isEditable else { return [] }
        var effects: [Effect] = [.setEditing(id)]
        if selection != [id] {
            effects.append(.select([id]))
        }
        return effects
    }

    /// A tap without Shift or Command on a present content that a tap edits (Stage 3o TT-1):
    /// unless the tap left other contents selected, it becomes the edited one and the only
    /// selected one, as on a double click (E-2).
    func tapEdit(_ id: ID, isAdditive: Bool, selection: Set<ID>, editing: ID?) -> [Effect] {
        guard mode == .idle, id != editing, !isAdditive, selection.isSubset(of: [id]) else { return [] }
        var effects: [Effect] = [.setEditing(id)]
        if selection != [id] { effects.append(.select([id])) }
        return effects
    }

    /// Whether a paste may be taken now (P-1): idle and not editing.
    func acceptsPaste(editing: ID?) -> Bool {
        mode == .idle && editing == nil
    }

    /// Whether copy, cut and duplicate may act now (SPEC, Copy, C-1): idle. While a content
    /// is edited they reach the note only when its editor did not take them.
    var acceptsCopy: Bool {
        mode == .idle
    }

    /// A cut (C-4): the copied contents and connectors are deleted in one edit, as Delete
    /// deletes them; editing of one of them ends first.
    func cut(_ ids: [ID], editing: ID?) -> [Effect] {
        guard mode == .idle, !ids.isEmpty else { return [] }
        let ends = editing.map { ids.contains($0) } == true ? Self.endEditing(editing) : []
        return ends + [.edit(.delete(ids))]
    }

    /// The pointer presses a content and has not been released (SPEC, Copy, the long-press
    /// menu): the press's drag, the pointer's own.
    var isPointerDragOnContent: Bool {
        if case .drag(let drag) = mode { return drag.owner == .pointer }
        return false
    }

    /// A press on empty space is in progress (SPEC, Paste, the long-press menu).
    var isRectangle: Bool {
        if case .rectangle = mode { return true }
        return false
    }

    /// Delete key: one edit naming the present selected contents in data order (D-1, D-2).
    /// Ignored while editing (the key belongs to the editor) and during an interaction.
    ///
    /// - Parameter presentInDataOrder: the given IDs that are present, in data order.

    func deleteSelection(selection: Set<ID>, editing: ID?, presentInDataOrder: (Set<ID>) -> [ID]) -> [Effect] {
        guard mode == .idle, editing == nil else { return [] }
        let ids = presentInDataOrder(selection)
        return ids.isEmpty ? [] : [.edit(.delete(ids))]
    }

    /// The app's editing binding changed. A content of the interaction that becomes the
    /// edited one leaves the interaction, so E-1 holds.
    mutating func editingChanged(to editing: ID?) -> [Effect] {
        guard let editing else { return [] }
        switch mode {
        case .idle, .rectangle:
            return []
        case .connect(let connect):
            // K-3: the source becoming the edited content cancels.
            return connect.source.content == editing ? cancel() : []
        case .joint:
            return []
        case .drag(let drag):
            guard drag.start.contains(where: { $0.id == editing }) else { return [] }
            let kept = drag.start.filter { $0.id != editing }
            if kept.isEmpty { return cancel() }
            // Routes follow only while both of their ends are still dragged (J-5).
            let routes = drag.routes.filter { !$0.ends.contains(editing) }
            mode = .drag(Drag(start: kept, origin: drag.origin, translation: drag.translation, pointer: drag.pointer, routes: routes, owner: drag.owner))
            return []
        case .resize(let resize):
            return resize.id == editing ? cancel() : []
        }
    }

    private static func endEditing(_ editing: ID?) -> [Effect] {
        editing == nil ? [] : [.setEditing(nil)]
    }

    /// Pointer moved to `point`. Never produces effects (S-2).
    ///
    /// - Parameters:
    ///   - contents: present contents (and connectors) a selection rectangle selects.
    ///   - connectTarget: what a connection drag would connect to at a point.
    mutating func move(
        to point: CGPoint,
        contents: (CGRect) -> Set<ID>,
        connectTarget: (NoteEndpoint<ID>, CGPoint) -> ConnectTarget? = { _, _ in nil }
    ) {
        switch mode {
        case .idle:
            return
        case .joint(var joint):
            let moved = joint.base[joint.index].translated(by: CGSize(width: point.x - joint.origin.x, height: point.y - joint.origin.y))
            joint.joints = joint.base
            joint.joints[joint.index] = moved
            mode = .joint(joint)
        case .connect(var connect):
            // CN-3: the pointer does not move the app's draft.
            guard connect.owner == .pointer else { return }
            connect.current = point
            let found = connectTarget(connect.source, point)
            connect.target = found?.endpoint
            connect.accepted = found?.accepted ?? false
            mode = .connect(connect)
        case .drag(var drag):
            // AM-1: the pointer does not move what the app moves.
            guard drag.owner == .pointer else { return }
            drag.move(to: point)
            mode = .drag(drag)
        case .resize(var resize):
            let translation = CGSize(width: point.x - resize.origin.x, height: point.y - resize.origin.y)
            resize.frame = resize.handle.resized(resize.start, by: translation, rule: resize.rule, angle: resize.angle, grid: resize.grid)
            mode = .resize(resize)
        case .rectangle(var rectangle):
            rectangle.current = point
            rectangle.preview = rectangle.rect.isEmpty ? [] : contents(rectangle.rect)
            mode = .rectangle(rectangle)
        }
    }

    /// Where a moved root lands: its new parent, and the slot of it when it lands in one.
    struct DropTarget {
        var parent: ID?
        var slot: String?
    }

    /// The end of a move: an edit for a pointer's move that moved, and for every move of the
    /// app (AM-2: it may have put the contents where they are for it).
    private static func finish(_ drag: Drag, dropTarget: ((ID, CGRect) -> DropTarget)?) -> [Effect] {
        let kind = NoteInteractionEvent<ID>.Kind.drag(Set(drag.start.map(\.id)))
        guard drag.translation != .zero || drag.owner == .app else { return [.event(.ended(kind, committed: true))] }
        let draft = draft(of: drag, dropTarget: dropTarget)
        return [.edit(.move(draft.changes, routes: draft.routes, parents: draft.parents)), .event(.ended(kind, committed: true))]
    }

    /// MD-1: what a release of the move would report now; nil when nothing is moved.
    func moveDraft(dropTarget: ((ID, CGRect) -> DropTarget)?) -> NoteMoveDraft<ID>? {
        guard case .drag(let drag) = mode else { return nil }
        return Self.draft(of: drag, dropTarget: dropTarget)
    }

    /// The changes a release of `drag` makes: frames, routes, and the containers and slots the
    /// roots land in.
    private static func draft(of drag: Drag, dropTarget: ((ID, CGRect) -> DropTarget)?) -> NoteMoveDraft<ID> {
        let changes = drag.start.map { entry in
            NoteFrameChange(
                id: entry.id,
                before: entry.frame,
                after: entry.frame.offsetBy(dx: drag.translation.width, dy: drag.translation.height)
            )
        }
        let routes = drag.routes.map { route in
            NoteRouteChange(id: route.id, before: route.joints, after: route.joints.map { $0.translated(by: drag.translation) })
        }
        var parents: [NoteParentChange<ID>] = []
        if let dropTarget {
            let after = Dictionary(changes.map { ($0.id, $0.after) }, uniquingKeysWith: { first, _ in first })
            for root in drag.hierarchy.roots {
                guard let frame = after[root] else { continue }
                let target = dropTarget(root, frame)
                let before = drag.hierarchy.parents[root]
                if target.parent != before || target.slot != nil {
                    parents.append(NoteParentChange(id: root, before: before, after: target.parent, slot: target.slot))
                }
            }
        }
        let pointer = drag.owner == .pointer ? (drag.pointer ?? drag.origin) : nil
        return NoteMoveDraft(changes: changes, routes: routes, parents: parents, isDrivenByApp: drag.owner == .app, pointer: pointer)
    }

    /// Pointer released: commits the interaction.
    ///
    /// - Parameter dropTarget: where a moved root lands at its frame after the move (G-3,
    ///   Stage 3k S-4); without it no parent changes.
    mutating func release(selection: Set<ID>, isPresent: (ID) -> Bool, dropTarget: ((ID, CGRect) -> DropTarget)? = nil) -> [Effect] {
        // CN-3, AM-1: a pointer release does not end what the app drives.
        if isAppDriven { return [] }
        defer { mode = .idle }
        switch mode {
        case .idle:
            return []
        case .drag(let drag):
            return Self.finish(drag, dropTarget: dropTarget)
        case .joint(let joint):
            let kind = NoteInteractionEvent<ID>.Kind.reroute(joint.id)
            // A connector that is gone gets no edit (J-4).
            guard isPresent(joint.id) else { return [.event(.ended(kind, committed: false))] }
            // A press without a move, also of an insert handle, changes nothing (J-3).
            guard joint.joints != joint.base, joint.joints != joint.start else { return [.event(.ended(kind, committed: true))] }
            return [
                .edit(.reroute(NoteRouteChange(id: joint.id, before: joint.start, after: joint.joints))),
                .event(.ended(kind, committed: true)),
            ]
        case .resize(let resize):
            let ended = Effect.event(.ended(.resize(resize.id), committed: true))
            guard resize.frame != resize.start else { return [ended] }
            return [.edit(.resize(NoteFrameChange(id: resize.id, before: resize.start, after: resize.frame))), ended]
        case .rectangle(let rectangle):
            let hits = rectangle.preview.filter(isPresent)
            let next = rectangle.additive ? selection.union(hits) : hits
            let ended = Effect.event(.ended(.rectangleSelection, committed: true))
            return next == selection ? [ended] : [.select(next), ended]
        case .connect(let connect):
            return Self.finish(connect, isPresent: isPresent)
        }
    }

    /// Leaves the active interaction without an edit or a selection write (S-5).
    mutating func cancel() -> [Effect] {
        defer { mode = .idle }
        guard let kind = activeKind else { return [] }
        return [.event(.ended(kind, committed: false))]
    }

    /// The app's data changed. Contents whose frame changed or that disappeared leave
    /// the interaction; an interaction left with nothing is cancelled.
    ///
    /// - Parameters:
    ///   - frame: the app's current frame of a content, or nil if not present.
    ///   - joints: the app's current joints of a connector, or nil if not present.
    ///   - hierarchy: the app's hierarchy now; a drag whose moving contents became pinned,
    ///     changed parent or gained or lost descendants is cancelled (G-2).
    mutating func appDataChanged(frame: (ID) -> CGRect?, joints: (ID) -> [NoteJoint]? = { _ in nil }, hierarchy: HierarchyProbe? = nil) -> [Effect] {
        switch mode {
        case .idle:
            return []
        case .joint(let joint):
            // J-4: the connector disappearing or its joints changing cancels.
            return joints(joint.id) == joint.start ? [] : cancel()
        case .drag(let drag):
            if let hierarchy {
                let moving = Set(drag.start.map(\.id))
                let disturbed = drag.start.contains { entry in
                    frame(entry.id) != nil && (hierarchy.isPinned(entry.id) || hierarchy.parent(entry.id) != drag.hierarchy.parents[entry.id])
                } || hierarchy.moveSet(drag.hierarchy.roots.filter { frame($0) != nil }) != moving.filter { frame($0) != nil }
                if disturbed { return cancel() }
            }
            let kept = drag.start.filter { frame($0.id) == $0.frame }
            if kept.isEmpty { return cancel() }
            // A route keeps following only while both its ends are moved and the app has
            // not changed its joints.
            let keptIDs = Set(kept.map(\.id))
            let routes = drag.routes.filter { route in
                route.ends.allSatisfy(keptIDs.contains) && joints(route.id) == route.joints
            }
            if kept.count != drag.start.count || routes.count != drag.routes.count {
                mode = .drag(Drag(start: kept, origin: drag.origin, translation: drag.translation, pointer: drag.pointer, routes: routes, owner: drag.owner))
            }
            return []
        case .resize(let resize):
            return frame(resize.id) == resize.start ? [] : cancel()
        case .rectangle(var rectangle):
            let kept = rectangle.preview.filter { frame($0) != nil }
            if kept != rectangle.preview {
                rectangle.preview = kept
                mode = .rectangle(rectangle)
            }
            return []
        case .connect(var connect):
            // K-3: the source disappearing cancels; the target disappearing clears it.
            guard frame(connect.source.content) != nil else { return cancel() }
            if let target = connect.target, frame(target.content) == nil {
                connect.target = nil
                connect.accepted = false
                mode = .connect(connect)
            }
            return []
        }
    }

    private var activeKind: NoteInteractionEvent<ID>.Kind? {
        switch mode {
        case .idle: nil
        case .drag(let drag): .drag(Set(drag.start.map(\.id)))
        case .resize(let resize): .resize(resize.id)
        case .rectangle: .rectangleSelection
        case .connect(let connect): .connect(connect.source.content)
        case .joint(let joint): .reroute(joint.id)
        }
    }
}
