#if os(iOS)
import SwiftUI
import Testing
import UIKit
@testable import NoteCore

/// Stage 3g on the iOS simulator with real UIKit views: key commands of the note and of
/// its text editor (G-1, G-2, G-5), tap counts at a distance (G-3), and the viewport
/// recognizers' arbitration with views that handle gestures (G-6). UIKit offers no API
/// to synthesize hardware-key or touch events here; their delivery is checked by the
/// simulator run in the SPEC.
@Suite("Note iOS input")
@MainActor
struct NoteIOSInputTests {

    struct Item: Identifiable { let id: String; var frame: CGRect }

    final class Box<Value> {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    static func host(_ view: some View) -> (UIWindow, UIView) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let controller = UIHostingController(rootView: view)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        return (window, controller.view)
    }

    static func surfaceHost(in view: UIView) -> SurfaceHostView<NoteSurface<String>>? {
        if let host = view as? SurfaceHostView<NoteSurface<String>> { return host }
        for subview in view.subviews {
            if let host = surfaceHost(in: subview) { return host }
        }
        return nil
    }

    @Test("Delete and Escape key commands reach the note: Delete asks to delete the selection, Escape ends editing (G-1, G-2)")
    func surfaceKeys() throws {
        let edits = Box<[NoteEdit<String>]>([])
        let selection = Box<Set<String>>(["a"])
        let editing = Box<String?>(nil)
        let items = [Item(id: "a", frame: CGRect(x: 10, y: 10, width: 50, height: 50))]
        let note = Note(
            selection: Binding(get: { selection.value }, set: { selection.value = $0 }),
            editing: Binding(get: { editing.value }, set: { editing.value = $0 })
        ) {
            NoteContents(items, frame: \.frame) { _ in Color.gray }.editable { _ in true }
        }
        .onNoteEdit { edits.value.append($0) }
        let (window, root) = Self.host(note)
        defer { window.isHidden = true }
        let host = try #require(Self.surfaceHost(in: root))
        let inputs = (host.keyCommands ?? []).map(\.input)
        #expect(inputs == ["\u{8}", "\u{7F}", UIKeyCommand.inputEscape])
        #expect(host.canBecomeFirstResponder)
        host.deleteKey()
        #expect(edits.value == [.delete(["a"])])

        editing.value = "a"
        host.setEditing(true)
        #expect((host.keyCommands ?? []).map(\.input) == [UIKeyCommand.inputEscape], "Delete belongs to the edited content")
        host.escapeKey()
        #expect(editing.value == nil)
    }

    @Test("A second tap counts as a double tap only near the first (G-3)")
    func tapDistance() {
        typealias Host = SurfaceHostView<EmptyView>
        #expect(Host.tapCount(2, at: CGPoint(x: 100, y: 100), previous: CGPoint(x: 110, y: 120)) == 2)
        #expect(Host.tapCount(2, at: CGPoint(x: 100, y: 100), previous: CGPoint(x: 200, y: 100)) == 1)
        #expect(Host.tapCount(2, at: CGPoint(x: 100, y: 100), previous: nil) == 1)
        #expect(Host.tapCount(1, at: CGPoint(x: 100, y: 100), previous: CGPoint(x: 100, y: 100)) == 1)
    }

    @Test("Touches in a view that handles gestures itself, inside a content, are not the note's viewport gestures (G-6)")
    func arbitration() {
        let hosting = UIView()
        let plain = UIView()
        let scroll = UIScrollView()
        let inside = UIView()
        hosting.addSubview(plain)
        hosting.addSubview(scroll)
        scroll.addSubview(inside)
        #expect(!SurfaceHostView<EmptyView>.landsInGestureHandlingContent(hosting, hosting: hosting))
        #expect(!SurfaceHostView<EmptyView>.landsInGestureHandlingContent(plain, hosting: hosting))
        #expect(SurfaceHostView<EmptyView>.landsInGestureHandlingContent(scroll, hosting: hosting))
        #expect(SurfaceHostView<EmptyView>.landsInGestureHandlingContent(inside, hosting: hosting))
    }

    @Test("The text editor's Escape, Tab, Shift-Tab and Return go to the owner first, then end editing or insert; marked text keeps them (G-5)")
    func editorKeys() {
        let commands = Box<[NoteTextCommand]>([])
        let handles = Box<Bool>(false)
        let ended = Box<Int>(0)
        let coordinator = NoteTextEditor.Coordinator(text: .constant(""))
        coordinator.onCommand = { command in
            commands.value.append(command)
            return handles.value
        }
        coordinator.endEditing = NoteEndEditingAction { ended.value += 1 }
        let view = NoteTextEditor.FocusingTextView(usingTextLayoutManager: true)
        view.coordinator = coordinator
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        window.addSubview(view)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        view.frame = CGRect(x: 0, y: 0, width: 200, height: 100)

        let keys = (view.keyCommands ?? []).map { "\($0.input ?? "")|\($0.modifierFlags.rawValue)" }
        for key in [UIKeyCommand.inputEscape + "|0", "\t|0", "\t|\(UIKeyModifierFlags.shift.rawValue)", "\r|0"] {
            #expect(keys.contains(key), "\(key)")
        }
        view.returnKey()
        view.tabKey()
        view.backtabKey()
        #expect(view.text == "\n\t", "unhandled Return and Tab insert; Shift-Tab does nothing")
        view.escapeKey()
        #expect(ended.value == 1)
        handles.value = true
        view.returnKey()
        view.escapeKey()
        #expect(view.text == "\n\t" && ended.value == 1, "handled by the owner")
        #expect(commands.value == [.newline, .tab, .backtab, .escape, .newline, .escape])

        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
        let composing = (view.keyCommands ?? []).compactMap(\.input)
        #expect(!composing.contains("\r") && !composing.contains(UIKeyCommand.inputEscape), "an input method keeps its keys")
    }
}
#endif
