#if DEBUG
import SwiftUI
import Observation

/// The demo app's model: objects in back-to-front order, selection, editing and
/// viewport. Every user-visible change goes through here and registers its own undo,
/// as an app built on NoteCore would (NoteCore emits one `NoteEdit` per operation and
/// never writes app data).
@MainActor
@Observable
final class DemoBoard {
    var items: [DemoItem]
    var links: [DemoLink] = []
    var selection: Set<UUID> = []
    var editing: UUID?
    var viewport = Viewport()
    var canvasSize: CGSize = .zero
    var usesKeynoteLook = true
    var interaction: String?
    var lastEvent = "Ready"

    @ObservationIgnored var undoManager: UndoManager?

    static let zoomLimits = NoteConfiguration().zoomLimits

    init(items: [DemoItem]) {
        self.items = items
    }

    func item(_ id: UUID) -> DemoItem? {
        items.first { $0.id == id }
    }

    var selectedItems: [DemoItem] {
        items.filter { selection.contains($0.id) }
    }

    var selectedLinks: [DemoLink] {
        links.filter { selection.contains($0.id) }
    }

    func setLink(_ id: UUID, route: NoteConnectorStyle.Route? = nil, cornerRadius: CGFloat? = nil, label: String?? = nil, actionName: String) {
        guard let index = links.firstIndex(where: { $0.id == id }) else { return }
        let previous = links[index]
        if let route { links[index].route = route }
        if let cornerRadius { links[index].cornerRadius = cornerRadius }
        if let label { links[index].label = label }
        registerUndo(actionName) { board in
            guard let index = board.links.firstIndex(where: { $0.id == id }) else { return }
            board.links[index] = previous
        }
    }

    // MARK: - Edits from the note

    func apply(_ edit: NoteEdit<UUID>) {
        switch edit {
        case .move(let changes, let routes, _):
            setFrames(Dictionary(uniqueKeysWithValues: changes.map { ($0.id, $0.after) }), actionName: "Move")
            setJoints(Dictionary(uniqueKeysWithValues: routes.map { ($0.id, $0.after) }), actionName: "Move")
            lastEvent = "Moved \(changes.count) object\(changes.count == 1 ? "" : "s")"
        case .resize(let change):
            // A table or fitting text follows its content: the resize is an edit of the
            // content (T-R1, T-R4), applied together with the frame as one undo step.
            if let item = item(change.id) {
                switch item.kind {
                case .table:
                    var table = item.table
                    table.resize(to: change.after.size, font: item.tableFont, style: item.tableStyle)
                    set(item.id, \.table, to: table, actionName: "Resize")
                case .sticky where item.sizing == .fitSize, .title where item.sizing == .fitSize, .text where item.sizing == .fitSize:
                    let factor = NoteTextBox.fontScale(resizing: change.before.size, to: change.after.size, insets: item.textInsets)
                    let scaled = (item.fontSize * factor * 2).rounded() / 2
                    set(item.id, \.fontSize, to: min(max(scaled, 6), 200), actionName: "Resize")
                default:
                    break
                }
            }
            setFrames([change.id: change.after], actionName: "Resize")
            lastEvent = "Resized to \(Int(change.after.width)) × \(Int(change.after.height))"
        case .fitSlots(let changes):
            for change in changes { item(change.id)?.frame = change.after }
        case .autoResize(let change):
            // The frame follows the text or table: part of the edit that caused it, not an
            // undo step of its own.
            item(change.id)?.frame = change.after
        case .delete(let ids):
            remove(Set(ids), actionName: "Delete")
        case .arrange(let changes, let routes):
            setFrames(Dictionary(uniqueKeysWithValues: changes.map { ($0.id, $0.after) }), actionName: "Arrange")
            setJoints(Dictionary(uniqueKeysWithValues: routes.map { ($0.id, $0.after) }), actionName: "Arrange")
            lastEvent = "Arranged \(changes.count) object\(changes.count == 1 ? "" : "s")"
        case .reroute(let change):
            setJoints([change.id: change.after], actionName: "Edit Joints")
            lastEvent = "Edited joints"
        case .connect(let connection):
            addLink(DemoLink(connection: connection), actionName: "Connect")
            lastEvent = "Connected"
        }
    }

    func noteInteraction(_ event: NoteInteractionEvent<UUID>) {
        switch event {
        case .began(let kind):
            interaction = Self.describe(kind)
        case .ended(let kind, let committed):
            interaction = nil
            if !committed { lastEvent = "Cancelled \(Self.describe(kind).lowercased())" }
        }
    }

    func tap(_ tap: NoteTap<UUID>) {
        guard tap.count == 2 else { return }
        switch tap.target {
        case .empty:
            let item = add(.text, centeredAt: tap.location)
            editing = item.id
        case .content(let id):
            if let item = item(id) { lastEvent = "Double-clicked \(item.kind.label.lowercased())" }
        case .connector:
            lastEvent = "Double-clicked a connector"
        }
    }

    private static func describe(_ kind: NoteInteractionEvent<UUID>.Kind) -> String {
        switch kind {
        case .drag(let ids): "Moving \(ids.count)"
        case .resize: "Resizing"
        case .rectangleSelection: "Selecting"
        case .connect: "Connecting"
        case .reroute: "Moving a joint"
        case .viewport: "Moving the view"
        }
    }

    // MARK: - Commands

    @discardableResult
    func add(_ kind: DemoKind, centeredAt center: CGPoint? = nil) -> DemoItem {
        let size = DemoItem.defaultSize(kind)
        let center = center ?? nextCenter()
        let frame = CGRect(x: (center.x - size.width / 2).rounded(), y: (center.y - size.height / 2).rounded(),
                           width: size.width, height: size.height)
        let item: DemoItem
        switch kind {
        case .title: item = DemoItem(kind, frame: frame, text: "Title", tint: .gray)
        case .text: item = DemoItem(kind, frame: frame, tint: .gray)
        case .sticky: item = DemoItem(kind, frame: frame, tint: DemoTint.allCases[items.count % 5])
        case .table: item = DemoItem(kind, frame: frame, tint: .sky)
        default: item = DemoItem(kind, frame: frame, tint: .sky)
        }
        insert([(item, items.count)], actionName: "Add \(kind.label)")
        selection = [item.id]
        lastEvent = "Added \(kind.label.lowercased())"
        return item
    }

    /// Center of the visible area, cascading so repeated adds do not stack exactly.
    private func nextCenter() -> CGPoint {
        let center = viewport.screenToWorld(CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2))
        let step = CGFloat(items.count % 6) * 16
        return CGPoint(x: center.x + step, y: center.y + step)
    }

    func addCards(_ count: Int) {
        let bounds = items.reduce(CGRect.null) { $0.union($1.frame) }
        let origin = CGPoint(x: (bounds.isNull ? 0 : bounds.maxX) + 120, y: bounds.isNull ? 0 : bounds.minY)
        let columns = 40
        var added: [(DemoItem, Int)] = []
        for index in 0..<count {
            let frame = CGRect(x: origin.x + CGFloat(index % columns) * 140, y: origin.y + CGFloat(index / columns) * 100,
                               width: 124, height: 84)
            let item = DemoItem(.sticky, frame: frame, text: "Card \(index + 1)", tint: DemoTint.allCases[index % 6], fontSize: 13)
            added.append((item, items.count + index))
        }
        insert(added, actionName: "Add \(count) Cards")
        lastEvent = "Added \(count) cards; scroll right or press Fit"
    }

    func duplicateSelection() {
        let copies = selectedItems.map { $0.duplicate(offset: 24) }
        guard !copies.isEmpty else { return }
        insert(copies.enumerated().map { ($1, items.count + $0) }, actionName: "Duplicate")
        selection = Set(copies.map(\.id))
        lastEvent = "Duplicated \(copies.count)"
    }

    func deleteSelection() {
        remove(selection, actionName: "Delete")
    }

    func bringSelectionToFront() {
        let ids = selection
        reorder(items.filter { !ids.contains($0.id) }.map(\.id) + items.filter { ids.contains($0.id) }.map(\.id), actionName: "Bring to Front")
        lastEvent = "Brought to front"
    }

    func sendSelectionToBack() {
        let ids = selection
        reorder(items.filter { ids.contains($0.id) }.map(\.id) + items.filter { !ids.contains($0.id) }.map(\.id), actionName: "Send to Back")
        lastEvent = "Sent to back"
    }

    // MARK: - Viewport

    func zoom(by factor: CGFloat) {
        viewport = viewport.zoomed(by: factor, anchor: CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2), limits: Self.zoomLimits)
    }

    func actualSize() {
        zoom(by: 1 / viewport.zoom)
    }

    func fit() {
        let bounds = items.reduce(CGRect.null) { $0.union($1.frame) }
        guard !bounds.isNull, canvasSize.width > 0, canvasSize.height > 0 else { return }
        let padding: CGFloat = 48
        let zoom = min(
            (canvasSize.width - padding * 2) / max(bounds.width, 1),
            (canvasSize.height - padding * 2) / max(bounds.height, 1)
        )
        let clamped = min(max(zoom, Self.zoomLimits.lowerBound), min(Self.zoomLimits.upperBound, 1.5))
        viewport = Viewport(
            offset: CGPoint(x: canvasSize.width / 2 - bounds.midX * clamped, y: canvasSize.height / 2 - bounds.midY * clamped),
            zoom: clamped
        )
    }

    // MARK: - Undoable primitives

    func setFrames(_ frames: [UUID: CGRect], actionName: String) {
        var previous: [UUID: CGRect] = [:]
        for (id, frame) in frames {
            guard let item = item(id) else { continue }
            previous[id] = item.frame
            item.frame = frame
        }
        registerUndo(actionName) { $0.setFrames(previous, actionName: actionName) }
    }

    func set<Value>(_ id: UUID, _ keyPath: ReferenceWritableKeyPath<DemoItem, Value>, to value: Value, actionName: String) {
        guard let item = item(id) else { return }
        let previous = item[keyPath: keyPath]
        item[keyPath: keyPath] = value
        registerUndo(actionName) { $0.set(id, keyPath, to: previous, actionName: actionName) }
    }

    func updateTable(_ id: UUID, actionName: String, _ change: (inout NoteTableContent) -> Void) {
        guard let item = item(id) else { return }
        var table = item.table
        change(&table)
        set(id, \.table, to: table, actionName: actionName)
    }

    private func insert(_ entries: [(DemoItem, Int)], actionName: String) {
        for (item, index) in entries.sorted(by: { $0.1 < $1.1 }) {
            items.insert(item, at: min(index, items.count))
        }
        let ids = Set(entries.map { $0.0.id })
        registerUndo(actionName) { $0.remove(ids, actionName: actionName) }
    }

    func setJoints(_ joints: [UUID: [NoteJoint]], actionName: String) {
        guard !joints.isEmpty else { return }
        var previous: [UUID: [NoteJoint]] = [:]
        for (id, value) in joints {
            guard let index = links.firstIndex(where: { $0.id == id }) else { continue }
            previous[id] = links[index].connection.joints
            links[index].connection.joints = value
        }
        registerUndo(actionName) { $0.setJoints(previous, actionName: actionName) }
    }

    func addLink(_ link: DemoLink, actionName: String) {
        links.append(link)
        registerUndo(actionName) { $0.remove([link.id], actionName: actionName) }
    }

    private func remove(_ ids: Set<UUID>, actionName: String) {
        let removedLinks = links.enumerated().filter { ids.contains($0.element.id) }.map { ($0.element, $0.offset) }
        let removed = items.enumerated().filter { ids.contains($0.element.id) }.map { ($0.element, $0.offset) }
        guard !removed.isEmpty || !removedLinks.isEmpty else { return }
        links.removeAll { ids.contains($0.id) }
        if !removedLinks.isEmpty {
            registerUndo(actionName) { board in
                for (link, index) in removedLinks.sorted(by: { $0.1 < $1.1 }) {
                    board.links.insert(link, at: min(index, board.links.count))
                }
            }
        }
        guard !removed.isEmpty else {
            selection.subtract(ids)
            lastEvent = "Deleted \(removedLinks.count) connector\(removedLinks.count == 1 ? "" : "s")"
            return
        }
        items.removeAll { ids.contains($0.id) }
        selection.subtract(ids)
        if let editing, ids.contains(editing) { self.editing = nil }
        lastEvent = "Deleted \(removed.count)"
        registerUndo(actionName) { $0.insert(removed, actionName: actionName) }
    }

    private func reorder(_ order: [UUID], actionName: String) {
        let previous = items.map(\.id)
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        items = order.compactMap { byID[$0] }
        registerUndo(actionName) { $0.reorder(previous, actionName: actionName) }
    }

    private func registerUndo(_ actionName: String, _ undo: @escaping @MainActor (DemoBoard) -> Void) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { board in
            MainActor.assumeIsolated { undo(board) }
        }
        undoManager.setActionName(actionName)
    }
}

extension DemoBoard {

    /// A product launch board: title, notes, three lanes with sticky notes, a milestone
    /// table and a few shapes.
    static func launchPlan() -> DemoBoard {
        var milestones = NoteTableContent(rows: 6, columns: 4, columnWidth: 90, rowHeight: 28)
        milestones.columnWidths = [150, 90, 70, 90]
        let rows = [
            ["Milestone", "Owner", "Due", "Status"],
            ["Pricing page", "Aki", "Jan 12", "Done"],
            ["Beta invites", "Ren", "Jan 19", "In progress"],
            ["Screenshots", "Mio", "Jan 26", "In progress"],
            ["Press kit", "Sora", "Feb 2", "Not started"],
            ["Launch", "Team", "Feb 9", "Not started"],
        ]
        for (row, values) in rows.enumerated() {
            for (column, value) in values.enumerated() { milestones[row, column] = value }
        }

        let lanes: [(String, CGFloat, DemoTint)] = [("To do", 40, .gray), ("Doing", 300, .gray), ("Done", 560, .gray)]
        var items: [DemoItem] = []
        for (_, x, tint) in lanes {
            items.append(DemoItem(.rectangle, frame: CGRect(x: x, y: 170, width: 240, height: 430), tint: tint))
        }
        items.append(DemoItem(.title, frame: CGRect(x: 40, y: 32, width: 360, height: 44), text: "Launch plan — Q1", tint: .gray))
        items.append(DemoItem(
            .text, frame: CGRect(x: 40, y: 92, width: 520, height: 40),
            text: "Drag to move, drag a corner to resize, double-click to edit (the map too). Select an object and drag from a dot to connect; select a line to move, add (middle dots) or remove (double-click) joints. ⌫ deletes, ⌘Z undoes.",
            tint: .gray, fontSize: 13
        ))
        for (title, x, _) in lanes {
            items.append(DemoItem(.text, frame: CGRect(x: x + 16, y: 182, width: 120, height: 24), text: title, tint: .gray, fontSize: 15, sizing: .fitSize))
        }
        let notes: [(String, CGFloat, CGFloat, DemoTint)] = [
            ("Press kit\n• logo pack\n• founder quotes", 60, 220, .yellow),
            ("App Store screenshots", 60, 370, .orange),
            ("Beta invites\n• 200 users\n• feedback form", 320, 220, .pink),
            ("Pricing page", 580, 220, .mint),
            ("Domain & email", 580, 370, .sky),
        ]
        var stickies: [DemoItem] = []
        for (text, x, y, tint) in notes {
            let sticky = DemoItem(.sticky, frame: CGRect(x: x, y: y, width: 200, height: 130), text: text, tint: tint)
            stickies.append(sticky)
            items.append(sticky)
        }
        items.append(DemoItem(.text, frame: CGRect(x: 840, y: 136, width: 200, height: 24), text: "Milestones", tint: .gray, fontSize: 15, sizing: .fitSize))
        let table = DemoItem(.table, frame: CGRect(x: 840, y: 170, width: 400, height: 168), tint: .sky, table: milestones)
        items.append(table)
        items.append(DemoItem(.text, frame: CGRect(x: 840, y: 386, width: 200, height: 24), text: "Launch venue", tint: .gray, fontSize: 15, sizing: .fitSize))
        let map = DemoItem(.map, frame: CGRect(x: 840, y: 420, width: 300, height: 200), tint: .gray)
        items.append(map)
        items.append(DemoItem(.ellipse, frame: CGRect(x: 1180, y: 420, width: 150, height: 110), tint: .lavender))
        let board = DemoBoard(items: items)
        board.links = [
            DemoLink(connection: NoteConnection(source: NoteEndpoint(stickies[0].id), target: NoteEndpoint(stickies[1].id)), label: "then"),
            DemoLink(connection: NoteConnection(source: NoteEndpoint(stickies[2].id, port: NotePort.trailing), target: NoteEndpoint(stickies[3].id, port: NotePort.leading))),
            // A connector into one table row, routed through a joint.
            DemoLink(connection: NoteConnection(
                source: NoteEndpoint(stickies[2].id, port: NotePort.top),
                target: NoteEndpoint(table.id, port: NoteTable.port(row: 2, side: .leading)),
                joints: [NoteJoint(CGPoint(x: 420, y: 150))]
            ), label: "tracked in", route: .orthogonal, cornerRadius: 12),
            DemoLink(connection: NoteConnection(source: NoteEndpoint(stickies[4].id), target: NoteEndpoint(map.id)), label: "venue"),
        ]
        return board
    }
}
#endif
