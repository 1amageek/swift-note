import CoreGraphics
import SwiftUI
import Testing
@testable import NoteCore

/// SPEC NoteCore, Paste, the long-press menu: the note's decision when a press on empty
/// space is held, and the place a paste is given (P-3). Platform-free: the state the iOS
/// host calls.
@Suite("Paste menu press")
@MainActor
struct PasteMenuPressTests {
    final class App {
        var canPaste = true
        var pasted: [CGPoint?] = []
        var selection: Set<String> = ["a"]
        var events: [NoteInteractionEvent<String>] = []
    }

    static func state(_ app: App) -> SurfaceState<String> {
        let state = SurfaceState<String>()
        state.pasteHandling = NotePasteHandling(canPaste: { app.canPaste }, perform: { app.pasted.append($0) })
        state.selectionBinding = Binding(get: { app.selection }, set: { app.selection = $0 })
        state.interactionHandler = { app.events.append($0) }
        return state
    }

    @Test("A held press on empty space cancels its rectangle without a selection and opens the menu; its paste lands at the press")
    func opens() {
        let app = App()
        let state = Self.state(app)
        state.adopt(Viewport(offset: CGPoint(x: 100, y: 50), zoom: 2), limits: 0.1...8)
        state.pressEmpty(additive: false, at: CGPoint(x: 10, y: 10))
        #expect(state.menuPress(at: CGPoint(x: 120, y: 70)) == .paste)
        #expect(state.machine.mode == .idle, "the rectangle is cancelled")
        #expect(state.pressOpenedMenu, "its release is no tap")
        #expect(app.selection == ["a"], "no selection is written (P-2)")
        #expect(state.canPaste(), "idle again, so the menu's Paste is enabled (P-1)")
        #expect(state.paste(at: CGPoint(x: 120, y: 70)))
        #expect(app.pasted == [CGPoint(x: 10, y: 10)], "the world point of the press (P-3)")
        #expect(state.paste(at: nil))
        #expect(app.pasted.last == .some(nil), "a paste with no place is given none")
    }

    @Test("No menu on content, read-only, with the input claimed or nothing to paste: the press goes on")
    func refuses() {
        let app = App()
        let state = Self.state(app)
        #expect(state.menuPress(at: .zero) == nil, "idle: no press on empty space")

        state.pressContent("a", additive: false, at: .zero, framesInDataOrder: { ids in ids.map { ($0, CGRect(x: 0, y: 0, width: 10, height: 10)) } })
        #expect(state.menuPress(at: .zero) == nil, "a hold on content moves it (the app copies nothing)")
        state.cancelInteraction()

        app.canPaste = false
        state.pressEmpty(additive: false, at: .zero)
        #expect(state.menuPress(at: .zero) == nil)
        #expect(state.machine.isRectangle && !state.pressOpenedMenu, "nothing to paste: the rectangle goes on")
        state.cancelInteraction()
        app.canPaste = true

        state.isReadOnly = true
        state.pressEmpty(additive: false, at: .zero)
        #expect(state.menuPress(at: .zero) == nil)
        state.cancelInteraction()
        state.isReadOnly = false

        state.setInputClaimed(true)
        state.pressEmpty(additive: false, at: .zero)
        #expect(state.menuPress(at: .zero) == nil, "a claimed input (ink) is the extension's")
        state.setInputClaimed(false)
        state.cancelInteraction()
        #expect(app.pasted.isEmpty)
    }
}
