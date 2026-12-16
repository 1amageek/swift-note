import CoreGraphics
import SwiftUI
import Testing
@testable import NoteCore

/// SPEC NoteCore, Holding Empty Space: when a held press or a secondary press begins a hold,
/// and what the app is told. Platform-free: the state the iOS and macOS hosts call.
@Suite("Holding empty space")
@MainActor
struct NoteHoldTests {
    final class App {
        var holds: [NoteHold] = []
        var pasted: [CGPoint?] = []
        var selection: Set<String> = ["a"]
        var editing: String?
        var events: [NoteInteractionEvent<String>] = []
    }

    static func state(_ app: App, holds: Bool = true) -> SurfaceState<String> {
        let state = SurfaceState<String>()
        state.pasteHandling = NotePasteHandling(canPaste: { true }, perform: { app.pasted.append($0) })
        if holds { state.holdHandler = { app.holds.append($0) } }
        state.selectionBinding = Binding(get: { app.selection }, set: { app.selection = $0 })
        state.editingBinding = Binding(get: { app.editing }, set: { app.editing = $0 })
        state.interactionHandler = { app.events.append($0) }
        state.adopt(Viewport(offset: CGPoint(x: 100, y: 50), zoom: 2), limits: 0.1...8)
        return state
    }

    @Test("A held press on empty space begins a hold instead of the paste menu; its moves and release follow in order with world points")
    func heldPress() {
        let app = App()
        let state = Self.state(app)
        state.pressEmpty(additive: false, at: CGPoint(x: 10, y: 10))
        #expect(state.menuPress(at: CGPoint(x: 120, y: 70)) == .hold)
        #expect(state.machine.mode == .idle, "the rectangle is cancelled")
        #expect(state.pressOpenedMenu, "its release is no tap")
        #expect(app.selection == ["a"], "no selection is written (H-2)")
        state.continueHold(.moved, at: CGPoint(x: 140, y: 70))
        state.continueHold(.ended, at: CGPoint(x: 160, y: 90))
        #expect(app.holds == [
            NoteHold(phase: .began, location: CGPoint(x: 120, y: 70), worldLocation: CGPoint(x: 10, y: 10)),
            NoteHold(phase: .moved, location: CGPoint(x: 140, y: 70), worldLocation: CGPoint(x: 20, y: 10)),
            NoteHold(phase: .ended, location: CGPoint(x: 160, y: 90), worldLocation: CGPoint(x: 30, y: 20)),
        ])
        state.continueHold(.moved, at: .zero)
        #expect(app.holds.count == 3, "nothing is reported outside a hold (H-1)")
        #expect(app.pasted.isEmpty)
    }

    @Test("No hold on content, from a secondary press while editing, read-only or with the input claimed; without onNoteHold the paste menu is as before")
    func refuses() {
        let app = App()
        let state = Self.state(app)
        state.pressContent("a", additive: false, at: .zero, framesInDataOrder: { ids in ids.map { ($0, CGRect(x: 0, y: 0, width: 10, height: 10)) } })
        #expect(state.menuPress(at: .zero) != .hold, "a press on content is no hold")
        state.cancelInteraction()

        // A press on empty space ends editing; a secondary press while editing begins nothing.
        app.editing = "a"
        state.isEmptyAt = { _ in true }
        #expect(!state.beginHold(at: .zero, fromPress: false))
        app.editing = nil

        state.isReadOnly = true
        state.pressEmpty(additive: false, at: .zero)
        #expect(!state.beginHold(at: .zero, fromPress: true))
        state.cancelInteraction()
        state.isReadOnly = false

        state.setInputClaimed(true)
        state.pressEmpty(additive: false, at: .zero)
        #expect(state.menuPress(at: .zero) == nil, "a claimed input (ink) is the extension's")
        state.setInputClaimed(false)
        state.cancelInteraction()
        #expect(app.holds.isEmpty)

        let plain = Self.state(App(), holds: false)
        plain.pressEmpty(additive: false, at: .zero)
        #expect(plain.menuPress(at: .zero) == .paste, "without onNoteHold the long press opens the paste menu")
    }

    @Test("A secondary press begins a hold only while idle on empty space; one hold at a time")
    func secondaryPress() {
        let app = App()
        let state = Self.state(app)
        var empty = false
        state.isEmptyAt = { _ in empty }
        #expect(!state.beginHold(at: CGPoint(x: 120, y: 70), fromPress: false), "something lies there")
        empty = true
        #expect(state.beginHold(at: CGPoint(x: 120, y: 70), fromPress: false))
        #expect(!state.beginHold(at: CGPoint(x: 120, y: 70), fromPress: false), "a hold is under way")
        state.continueHold(.cancelled, at: CGPoint(x: 120, y: 70))
        #expect(app.holds.map(\.phase) == [.began, .cancelled])
        #expect(app.holds.allSatisfy { $0.source == .secondaryClick }, "each phase says what began it")
        #expect(app.holds.first?.worldLocation == CGPoint(x: 10, y: 10))

        state.pressEmpty(additive: false, at: .zero)
        #expect(!state.beginHold(at: .zero, fromPress: false), "a press under way is no secondary press")
        state.cancelInteraction()
    }
}
