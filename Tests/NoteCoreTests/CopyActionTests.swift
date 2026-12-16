import CoreGraphics
import SwiftUI
import Testing
@testable import NoteCore

/// SPEC NoteCore, Copy: when copy, cut and duplicate are the note's, what they act on, the
/// cut's edit, and the held press on a content. Platform-free: the state the hosts call.
@Suite("Copy actions")
@MainActor
struct CopyActionTests {
    final class App {
        var selection: Set<String> = ["a", "b"]
        var editing: String?
        var canCopy = true
        var copies = true
        var copied: [[String]] = []
        var duplicated: [[String]] = []
        var edits: [NoteEdit<String>] = []
    }

    static func state(_ app: App, duplicates: Bool = true) -> SurfaceState<String> {
        let state = SurfaceState<String>()
        let canCopy: @MainActor ([String]) -> Bool = { _ in app.canCopy }
        let copy: @MainActor ([String]) -> Bool = { ids in
            app.copied.append(ids)
            return app.copies
        }
        let duplicate: @MainActor ([String]) -> Void = { ids in app.duplicated.append(ids) }
        state.copyHandling = NoteCopyHandling(canCopy: canCopy, copy: copy, duplicate: duplicates ? duplicate : nil)
        // As `NoteDeletion` gives them: present, in data order, with what belongs to them.
        state.presentSelection = { ids in ids.isEmpty ? [] : ids.sorted() + ["a-b"] }
        state.selectionBinding = Binding(get: { app.selection }, set: { app.selection = $0 })
        state.editingBinding = Binding(get: { app.editing }, set: { app.editing = $0 })
        state.editHandler = { app.edits.append($0) }
        return state
    }

    @Test("Copy gives the app the selection as Delete takes it; cut copies and then deletes the same in one edit; duplicate only calls the app (C-2, C-4, C-5)")
    func actions() {
        let app = App()
        let state = Self.state(app)
        #expect(state.canCopy() && state.canCut() && state.canDuplicate())
        #expect(state.copySelection())
        #expect(app.copied == [["a", "b", "a-b"]] && app.edits.isEmpty)
        #expect(state.duplicateSelection())
        #expect(app.duplicated == [["a", "b", "a-b"]] && app.edits.isEmpty && app.selection == ["a", "b"], "duplicate emits nothing (C-5)")
        #expect(state.cutSelection())
        #expect(app.copied.count == 2 && app.edits == [.delete(["a", "b", "a-b"])])
    }

    @Test("A refused copy cuts nothing; nothing selected or nothing copyable is no action; read-only copies only; no duplicate without the app's (C-1, C-3, C-4)")
    func refusals() {
        let app = App()
        let state = Self.state(app, duplicates: false)
        #expect(!state.canDuplicate() && !state.duplicateSelection())
        app.copies = false
        #expect(!state.cutSelection())
        #expect(app.copied.count == 1 && app.edits.isEmpty, "the copy failed: nothing is deleted")
        app.copies = true

        app.canCopy = false
        #expect(!state.canCopy() && !state.canCut() && !state.copySelection())
        app.canCopy = true
        app.selection = []
        #expect(!state.canCopy() && !state.cutSelection())
        app.selection = ["a"]

        state.isReadOnly = true
        #expect(state.canCopy() && !state.canCut() && !state.cutSelection())
        state.isReadOnly = false
    }

    @Test("While an interaction is under way the actions are not the note's; while a content is edited they are, and a cut of it ends its editing first (C-1, C-4)")
    func busyAndEditing() {
        let app = App()
        let state = Self.state(app)
        state.pressEmpty(additive: false, at: .zero)
        #expect(!state.canCopy() && !state.cutSelection(), "a rectangle is under way")
        state.cancelInteraction()

        app.selection = ["a"]
        app.editing = "a"
        #expect(state.canCopy())
        #expect(state.cutSelection())
        #expect(app.editing == nil, "the cut content's editing ended")
        #expect(app.edits == [.delete(["a", "a-b"])])

        app.editing = "z"
        app.selection = ["b"]
        #expect(state.cutSelection())
        #expect(app.editing == "z", "another content stays edited")
    }

    @Test("A held press on a content the press selected opens the selection's menu, its release no tap, the press going on; on empty space without paste handling, nothing (C-6)")
    func held() {
        let app = App()
        app.selection = []
        let state = Self.state(app)
        state.pressContent("a", additive: false, at: .zero, framesInDataOrder: { ids in ids.map { ($0, CGRect(x: 0, y: 0, width: 10, height: 10)) } })
        #expect(app.selection == ["a"])
        #expect(state.menuPress(at: .zero) == .selection)
        #expect(state.pressHeldForMenu, "its release is no tap")
        #expect(state.machine.isPointerDragOnContent, "the press goes on: a move still moves the content")
        state.cancelInteraction()
        state.pressHeldForMenu = false

        app.canCopy = false
        state.pressContent("a", additive: false, at: .zero, framesInDataOrder: { ids in ids.map { ($0, CGRect(x: 0, y: 0, width: 10, height: 10)) } })
        #expect(state.menuPress(at: .zero) == nil && !state.pressHeldForMenu, "nothing to copy: no menu")
        state.cancelInteraction()
        app.canCopy = true

        state.setInputClaimed(true)
        #expect(state.menuPress(at: .zero) == nil)
        state.setInputClaimed(false)
        state.pressEmpty(additive: false, at: .zero)
        #expect(state.menuPress(at: .zero) == nil, "empty space: the paste menu, which this note does not have")
        state.cancelInteraction()
    }
}
