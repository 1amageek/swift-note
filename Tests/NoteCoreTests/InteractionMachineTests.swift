import CoreGraphics
import Testing
@testable import NoteCore

/// Transitions and properties of `Verification/Interaction/Interaction.tla`, checked
/// on the Swift state machine.
@Suite("InteractionMachine")
struct InteractionMachineTests {

    typealias Machine = InteractionMachine<String>

    /// App data used by the tests: present contents and their frames, in data order.
    struct App {
        var order = ["a", "b", "c"]
        var frames: [String: CGRect] = [
            "a": CGRect(x: 0, y: 0, width: 10, height: 10),
            "b": CGRect(x: 20, y: 0, width: 10, height: 10),
            "c": CGRect(x: 40, y: 0, width: 10, height: 10),
        ]
        var selection: Set<String> = []
        var editing: String?

        func ordered(_ ids: Set<String>) -> [(id: String, frame: CGRect)] {
            order.filter { ids.contains($0) }.compactMap { id in frames[id].map { (id, $0) } }
        }
        func contents(in rect: CGRect) -> Set<String> {
            Set(order.filter { frames[$0]?.intersects(rect) == true })
        }
        func isPresent(_ id: String) -> Bool { frames[id] != nil }
        /// Connections the machine reported as rejected (Stage 3e CN-4).
        var rejected: [NoteConnection<String>] = []

        mutating func apply(_ effects: [Machine.Effect]) -> (edits: [NoteEdit<String>], events: [NoteInteractionEvent<String>]) {
            var edits: [NoteEdit<String>] = []
            var events: [NoteInteractionEvent<String>] = []
            for effect in effects {
                switch effect {
                case .select(let ids):
                    // S-6: NoteCore only adds present contents.
                    #expect(ids.subtracting(selection).allSatisfy(isPresent))
                    selection = ids
                case .setEditing(let id):
                    // E-2: only nil or a present content.
                    #expect(id.map(isPresent) ?? true)
                    editing = id
                case .edit(let edit): edits.append(edit)
                case .event(let event): events.append(event)
                case .reject(let connection): rejected.append(connection)
                }
            }
            return (edits, events)
        }
    }

    @Test("Press on an unselected content selects it and drags it alone", .timeLimit(.minutes(1)))
    func pressSelectsAndDrags() {
        var app = App()
        app.selection = ["b"]
        var machine = Machine()
        let result = app.apply(machine.pressContent("a", additive: false, at: .zero, selection: app.selection, editing: nil, framesInDataOrder: app.ordered))
        #expect(app.selection == ["a"])
        #expect(result.events == [.began(.drag(["a"]))])
        guard case .drag(let drag) = machine.mode else { Issue.record("expected drag"); return }
        #expect(drag.start.map(\.id) == ["a"])
    }

    @Test("Press on a selected content drags the whole present selection in data order", .timeLimit(.minutes(1)))
    func dragsSelection() {
        var app = App()
        app.selection = ["c", "a", "gone"]
        var machine = Machine()
        _ = app.apply(machine.pressContent("c", additive: false, at: .zero, selection: app.selection, editing: nil, framesInDataOrder: app.ordered))
        #expect(app.selection == ["c", "a", "gone"])
        machine.move(to: CGPoint(x: 5, y: 7), contents: app.contents)
        let result = app.apply(machine.release(selection: app.selection, isPresent: app.isPresent))
        #expect(result.edits == [.move([
            NoteFrameChange(id: "a", before: CGRect(x: 0, y: 0, width: 10, height: 10), after: CGRect(x: 5, y: 7, width: 10, height: 10)),
            NoteFrameChange(id: "c", before: CGRect(x: 40, y: 0, width: 10, height: 10), after: CGRect(x: 45, y: 7, width: 10, height: 10)),
        ])])
        #expect(machine.mode == .idle)
    }

    @Test("Moves emit nothing until release, then exactly one edit (S-2)", .timeLimit(.minutes(1)))
    func oneEditAtRelease() {
        var app = App()
        var machine = Machine()
        _ = app.apply(machine.pressContent("b", additive: false, at: .zero, selection: app.selection, editing: nil, framesInDataOrder: app.ordered))
        for step in 1...20 {
            machine.move(to: CGPoint(x: CGFloat(step), y: 0), contents: app.contents)
            #expect(machine.overrides["b"]?.minX == 20 + CGFloat(step))
        }
        let result = app.apply(machine.release(selection: app.selection, isPresent: app.isPresent))
        #expect(result.edits.count == 1)
        #expect(result.events == [.ended(.drag(["b"]), committed: true)])
        #expect(machine.overrides.isEmpty)
    }

    @Test("A release without change emits no edit (S-3)", .timeLimit(.minutes(1)))
    func noEmptyEdit() {
        var app = App()
        var machine = Machine()
        _ = app.apply(machine.pressContent("b", additive: false, at: .zero, selection: app.selection, editing: nil, framesInDataOrder: app.ordered))
        machine.move(to: CGPoint(x: 3, y: 0), contents: app.contents)
        machine.move(to: .zero, contents: app.contents)
        let result = app.apply(machine.release(selection: app.selection, isPresent: app.isPresent))
        #expect(result.edits.isEmpty)
        #expect(result.events == [.ended(.drag(["b"]), committed: true)])
    }

    @Test("Additive press toggles and stays idle", .timeLimit(.minutes(1)))
    func additiveToggle() {
        var app = App()
        app.selection = ["a"]
        var machine = Machine()
        _ = app.apply(machine.pressContent("b", additive: true, at: .zero, selection: app.selection, editing: nil, framesInDataOrder: app.ordered))
        #expect(app.selection == ["a", "b"])
        _ = app.apply(machine.pressContent("a", additive: true, at: .zero, selection: app.selection, editing: nil, framesInDataOrder: app.ordered))
        #expect(app.selection == ["b"])
        #expect(machine.mode == .idle)
    }

    @Test("Cancel emits no edit and writes no selection (S-5)", .timeLimit(.minutes(1)))
    func cancelIsSilent() {
        var app = App()
        app.selection = ["a"]
        var machine = Machine()
        _ = app.apply(machine.pressEmpty(additive: false, at: CGPoint(x: -5, y: -5), editing: nil))
        machine.move(to: CGPoint(x: 60, y: 20), contents: app.contents)
        #expect(machine.highlighted(selection: app.selection) == ["a", "b", "c"])
        let result = app.apply(machine.cancel())
        #expect(app.selection == ["a"])
        #expect(result.edits.isEmpty)
        #expect(result.events == [.ended(.rectangleSelection, committed: false)])
    }

    @Test("Rectangle release uses the selection current at release (TLC counterexample)", .timeLimit(.minutes(1)))
    func rectangleUsesCurrentSelection() {
        var app = App()
        app.selection = ["a"]
        var machine = Machine()
        _ = app.apply(machine.pressEmpty(additive: true, at: CGPoint(x: 15, y: -5), editing: nil))
        machine.move(to: CGPoint(x: 35, y: 20), contents: app.contents)  // covers b
        // The app removes `a` and clears the selection during the rectangle.
        app.frames["a"] = nil
        app.order.removeAll { $0 == "a" }
        _ = app.apply(machine.appDataChanged(frame: { app.frames[$0] }))
        app.selection = []
        _ = app.apply(machine.release(selection: app.selection, isPresent: app.isPresent))
        #expect(app.selection == ["b"])
    }

    @Test("Rectangle drops contents removed during it", .timeLimit(.minutes(1)))
    func rectangleDropsRemoved() {
        var app = App()
        var machine = Machine()
        _ = app.apply(machine.pressEmpty(additive: false, at: CGPoint(x: -5, y: -5), editing: nil))
        machine.move(to: CGPoint(x: 60, y: 20), contents: app.contents)
        app.frames["c"] = nil
        _ = app.apply(machine.appDataChanged(frame: { app.frames[$0] }))
        _ = app.apply(machine.release(selection: app.selection, isPresent: app.isPresent))
        #expect(app.selection == ["a", "b"])
    }

    @Test("A content the app moves during a drag leaves it; before stays the app value (S-4)", .timeLimit(.minutes(1)))
    func appChangeDuringDrag() {
        var app = App()
        app.selection = ["a", "b"]
        var machine = Machine()
        _ = app.apply(machine.pressContent("a", additive: false, at: .zero, selection: app.selection, editing: nil, framesInDataOrder: app.ordered))
        machine.move(to: CGPoint(x: 4, y: 0), contents: app.contents)
        app.frames["b"] = CGRect(x: 100, y: 100, width: 10, height: 10)
        _ = app.apply(machine.appDataChanged(frame: { app.frames[$0] }))
        let result = app.apply(machine.release(selection: app.selection, isPresent: app.isPresent))
        #expect(result.edits.count == 1)
        for change in result.edits.flatMap(\.changes) {
            #expect(change.before == app.frames[change.id])
        }
        #expect(result.edits.flatMap(\.changes).map(\.id) == ["a"])
    }

    @Test("A drag left with nothing is cancelled", .timeLimit(.minutes(1)))
    func dragEmptiedIsCancelled() {
        var app = App()
        var machine = Machine()
        _ = app.apply(machine.pressContent("a", additive: false, at: .zero, selection: app.selection, editing: nil, framesInDataOrder: app.ordered))
        machine.move(to: CGPoint(x: 4, y: 0), contents: app.contents)
        app.frames["a"] = nil
        let result = app.apply(machine.appDataChanged(frame: { app.frames[$0] }))
        #expect(result.events == [.ended(.drag(["a"]), committed: false)])
        #expect(machine.mode == .idle)
        #expect(app.apply(machine.release(selection: app.selection, isPresent: app.isPresent)).edits.isEmpty)
    }

    @Test("Resize clamps to the rule, emits one edit, and is cancelled by an app change (S-8)", .timeLimit(.minutes(1)))
    func resize() {
        var app = App()
        app.selection = ["a"]
        let rule = NoteResizeRule(minimumSize: CGSize(width: 5, height: 5), maximumSize: CGSize(width: 30, height: 30))
        var machine = Machine()
        _ = app.apply(machine.pressHandle("a", handle: .bottomTrailing, at: CGPoint(x: 10, y: 10), frame: app.frames["a"]!, rule: rule, editing: nil))
        machine.move(to: CGPoint(x: 100, y: -100), contents: app.contents)
        #expect(machine.overrides["a"] == CGRect(x: 0, y: 0, width: 30, height: 5))
        let result = app.apply(machine.release(selection: app.selection, isPresent: app.isPresent))
        #expect(result.edits == [.resize(NoteFrameChange(id: "a", before: CGRect(x: 0, y: 0, width: 10, height: 10), after: CGRect(x: 0, y: 0, width: 30, height: 5)))])

        _ = app.apply(machine.pressHandle("a", handle: .bottomTrailing, at: .zero, frame: app.frames["a"]!, rule: rule, editing: nil))
        machine.move(to: CGPoint(x: 3, y: 3), contents: app.contents)
        app.frames["a"] = CGRect(x: 1, y: 1, width: 10, height: 10)
        let cancelled = app.apply(machine.appDataChanged(frame: { app.frames[$0] }))
        #expect(cancelled.events == [.ended(.resize("a"), committed: false)])
        #expect(machine.overrides.isEmpty)
    }

    @Test("A fixed rule does not start a resize", .timeLimit(.minutes(1)))
    func fixedRule() {
        var machine = Machine()
        #expect(machine.pressHandle("a", handle: .topLeading, at: .zero, frame: CGRect(x: 0, y: 0, width: 10, height: 10), rule: .fixed, editing: nil).isEmpty)
        #expect(machine.mode == .idle)
    }

    @Test("Presses are ignored while an interaction is active (S-1)", .timeLimit(.minutes(1)))
    func onePointerInteraction() {
        var app = App()
        var machine = Machine()
        _ = app.apply(machine.pressContent("a", additive: false, at: .zero, selection: app.selection, editing: nil, framesInDataOrder: app.ordered))
        #expect(machine.pressEmpty(additive: false, at: .zero, editing: nil).isEmpty)
        #expect(machine.pressContent("b", additive: false, at: .zero, selection: app.selection, editing: nil, framesInDataOrder: app.ordered).isEmpty)
        guard case .drag = machine.mode else { Issue.record("expected the drag to continue"); return }
    }

    // MARK: - Editing mode (E-1..E-3)

    @Test("Double click on an editable content edits and selects it", .timeLimit(.minutes(1)))
    func doubleClickEdits() {
        var app = App()
        app.selection = ["b"]
        let machine = Machine()
        _ = app.apply(machine.doubleClick("a", isEditable: true, selection: app.selection, editing: app.editing))
        #expect(app.editing == "a")
        #expect(app.selection == ["a"])
        #expect(machine.doubleClick("c", isEditable: false, selection: app.selection, editing: app.editing).isEmpty)
    }

    @Test("A plain tap edits a content declared editsOnTap and selects only it; an additive tap or one that leaves others selected does not (Stage 3o TT-1)", .timeLimit(.minutes(1)))
    func tapEdits() {
        let machine = Machine()
        var app = App()
        app.selection = ["a"]
        _ = app.apply(machine.tapEdit("a", isAdditive: false, selection: app.selection, editing: app.editing))
        #expect(app.editing == "a" && app.selection == ["a"])
        #expect(machine.tapEdit("a", isAdditive: false, selection: ["a"], editing: "a").isEmpty, "already edited")
        #expect(machine.tapEdit("a", isAdditive: true, selection: ["a"], editing: nil).isEmpty, "Shift or Command")
        #expect(machine.tapEdit("a", isAdditive: false, selection: ["a", "b"], editing: nil).isEmpty, "others selected")
        var unbound = App()
        _ = unbound.apply(machine.tapEdit("a", isAdditive: false, selection: [], editing: nil))
        #expect(unbound.editing == "a" && unbound.selection == ["a"], "a note without a selection binding")
    }

    @Test("Every press ends editing before acting (E-3)", .timeLimit(.minutes(1)))
    func pressEndsEditing() {
        var app = App()
        app.editing = "a"
        var machine = Machine()
        let effects = machine.pressContent("b", additive: false, at: .zero, selection: app.selection, editing: app.editing, framesInDataOrder: app.ordered)
        #expect(effects.first == .setEditing(nil))
        _ = app.apply(effects)
        #expect(app.editing == nil)
        _ = app.apply(machine.release(selection: app.selection, isPresent: app.isPresent))

        app.editing = "a"
        _ = app.apply(machine.pressEmpty(additive: false, at: CGPoint(x: 100, y: 100), editing: app.editing))
        #expect(app.editing == nil)
        _ = app.apply(machine.cancel())

        app.editing = "c"
        app.selection = ["b"]
        _ = app.apply(machine.pressHandle("b", handle: .topLeading, at: .zero, frame: app.frames["b"]!, rule: NoteResizeRule(), editing: app.editing))
        #expect(app.editing == nil)
    }

    @Test("The edited content cannot be pressed or resized through the Canvas", .timeLimit(.minutes(1)))
    func editedContentIgnored() {
        var app = App()
        app.editing = "a"
        app.selection = ["a"]
        var machine = Machine()
        #expect(machine.pressContent("a", additive: false, at: .zero, selection: app.selection, editing: app.editing, framesInDataOrder: app.ordered).isEmpty)
        #expect(machine.pressHandle("a", handle: .topLeading, at: .zero, frame: app.frames["a"]!, rule: NoteResizeRule(), editing: app.editing).isEmpty)
        #expect(machine.mode == .idle)
    }

    @Test("A content the app starts editing leaves the drag (E-1)", .timeLimit(.minutes(1)))
    func editingLeavesDrag() {
        var app = App()
        app.selection = ["a", "b"]
        var machine = Machine()
        _ = app.apply(machine.pressContent("a", additive: false, at: .zero, selection: app.selection, editing: nil, framesInDataOrder: app.ordered))
        machine.move(to: CGPoint(x: 3, y: 0), contents: app.contents)
        #expect(app.apply(machine.editingChanged(to: "b")).events.isEmpty)
        #expect(machine.overrides["b"] == nil)
        #expect(machine.overrides["a"] != nil)
        let cancelled = app.apply(machine.editingChanged(to: "a"))
        #expect(cancelled.events == [.ended(.drag(["a"]), committed: false)])
        #expect(machine.mode == .idle)
    }

    // MARK: - Delete (D-1, D-2)

    @Test("Delete names the present selection in data order (D-2)", .timeLimit(.minutes(1)))
    func deleteNamesPresentSelection() {
        var app = App()
        app.selection = ["c", "a", "gone"]
        let machine = Machine()
        let result = app.apply(machine.deleteSelection(selection: app.selection, editing: nil) { ids in
            app.order.filter { ids.contains($0) && app.isPresent($0) }
        })
        #expect(result.edits == [.delete(["a", "c"])])
        #expect(app.selection == ["c", "a", "gone"], "NoteCore does not write the selection on delete")
    }

    @Test("Delete is ignored while editing, during an interaction, and without a selection (D-1)", .timeLimit(.minutes(1)))
    func deleteIgnored() {
        var app = App()
        app.selection = ["a"]
        var machine = Machine()
        let present: (Set<String>) -> [String] = { ids in app.order.filter { ids.contains($0) } }
        #expect(machine.deleteSelection(selection: app.selection, editing: "a", presentInDataOrder: present).isEmpty)
        #expect(machine.deleteSelection(selection: [], editing: nil, presentInDataOrder: present).isEmpty)
        _ = app.apply(machine.pressContent("a", additive: false, at: .zero, selection: app.selection, editing: nil, framesInDataOrder: app.ordered))
        #expect(machine.deleteSelection(selection: app.selection, editing: nil, presentInDataOrder: present).isEmpty)
    }
}
