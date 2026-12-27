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
        #expect(inputs == ["\u{8}", "\u{7F}", UIKeyCommand.inputEscape, "d"], "and Command-D (SPEC, Copy)")
        #expect(host.canBecomeFirstResponder)
        host.deleteKey()
        #expect(edits.value == [.delete(["a"])])

        editing.value = "a"
        host.setEditing(true)
        #expect((host.keyCommands ?? []).map(\.input) == [UIKeyCommand.inputEscape], "Delete belongs to the edited content")
        host.escapeKey()
        #expect(editing.value == nil)
    }

    /// A note that pastes, with what it was asked to paste.
    static func pastingNote(_ pasted: Box<[CGPoint?]>, canPaste: Box<Bool>) -> some View {
        Note(selection: Binding<Set<String>>.constant([])) {
            NoteContents([Item(id: "a", frame: CGRect(x: 10, y: 10, width: 50, height: 50))], frame: \.frame) { _ in Color.gray }
        }
        .onNotePaste(canPaste: { canPaste.value }, perform: { pasted.value.append($0) })
    }

    @Test("The paste action is the note's while it can paste, and pastes with no place (SPEC, Paste)")
    func pasteAction() throws {
        let pasted = Box<[CGPoint?]>([])
        let canPaste = Box(true)
        let (window, root) = Self.host(Self.pastingNote(pasted, canPaste: canPaste))
        defer { window.isHidden = true }
        let host = try #require(Self.surfaceHost(in: root))
        let paste = #selector(UIResponderStandardEditActions.paste(_:))
        #expect(host.canPerformAction(paste, withSender: nil))
        host.paste(nil)
        #expect(pasted.value == [nil])
        canPaste.value = false
        #expect(!host.canPerformAction(paste, withSender: nil), "nothing to paste: the action goes on up the chain")
    }

    /// Pointer samples delivered directly to the recognizer of a window-hosted note.
    private final class PointerSample: UITouch {
        var point = CGPoint(x: 200, y: 150)
        var kind = UITouch.TouchType.indirectPointer
        override var type: UITouch.TouchType { kind }
        override var tapCount: Int { 1 }
        override func location(in view: UIView?) -> CGPoint { point }
    }

    private final class PointerEvent: UIEvent {
        var buttons = ButtonMask.secondary
        override var buttonMask: ButtonMask { buttons }
    }

    @Test("Secondary down opens an empty-space hold immediately, including a stationary release")
    func pointerSecondary() throws {
        let holds = Box<[NoteHold]>([])
        let items = [Item(id: "a", frame: CGRect(x: 10, y: 10, width: 50, height: 50))]
        let note = Note(selection: .constant(Set<String>())) {
            NoteContents(items, frame: \.frame) { _ in Color.gray }
        }.onNoteHold { holds.value.append($0) }
        let (window, root) = Self.host(note)
        defer { window.isHidden = true }
        let host = try #require(Self.surfaceHost(in: root))
        let observer = try #require(host.gestureRecognizers?.compactMap { $0 as? PressObserver }.first)
        let click = PointerSample()
        let event = PointerEvent()
        observer.touchesBegan([click], with: event)
        #expect(holds.value.first?.source == .secondaryClick)
        #expect(holds.value.first?.isPointer == true)
        observer.touchesEnded([click], with: event)
        #expect(holds.value.map(\.phase) == [.began, .ended])
        #expect(holds.value.allSatisfy { $0.location == click.point })
        #expect(host.hosting.rootView.state.pressOpenedMenu)
        observer.reset()
        click.point = CGPoint(x: 30, y: 30)
        observer.touchesBegan([click], with: event)
        observer.touchesEnded([click], with: event)
        #expect(holds.value.count == 2)
        observer.reset()
        click.point = CGPoint(x: 240, y: 120)
        observer.touchesBegan([click], with: event)
        click.point = CGPoint(x: 292, y: 120)
        observer.touchesMoved([click], with: event)
        observer.touchesCancelled([click], with: event)
        observer.reset()
        #expect(holds.value.suffix(3).map(\.phase) == [.began, .moved, .cancelled])
        #expect(holds.value.last?.location == click.point)
        #expect(!host.hosting.rootView.state.isHolding)
    }

    @Test("Only a stationary primary pointer opens a pointer hold. A quick click and a rectangle stay ordinary")
    func pointerPrimary() async throws {
        let holds = Box<[NoteHold]>([])
        let note = Note(selection: .constant(Set<String>())) {
            NoteContents([Item](), frame: \.frame) { _ in Color.gray }
        }.onNoteHold { holds.value.append($0) }
        let (window, root) = Self.host(note)
        defer { window.isHidden = true }
        let host = try #require(Self.surfaceHost(in: root))
        let observer = try #require(host.gestureRecognizers?.compactMap { $0 as? PressObserver }.first)
        let state = host.hosting.rootView.state
        let pointer = NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)
        #expect(observer.allowedTouchTypes.isEmpty || observer.allowedTouchTypes.contains(pointer))
        let event = PointerEvent()
        event.buttons = .primary
        let click = PointerSample()
        observer.touchesBegan([click], with: event)
        observer.touchesEnded([click], with: event)
        #expect(!state.pressOpenedMenu)
        observer.reset()
        observer.touchesBegan([click], with: event)
        click.point.x += 20
        observer.touchesMoved([click], with: event)
        observer.touchesEnded([click], with: event)
        observer.reset()
        #expect(!state.pressOpenedMenu)
        let start = click.point
        observer.touchesBegan([click], with: event)
        click.point.x += 2
        observer.touchesMoved([click], with: event)
        #expect(holds.value.isEmpty)
        let deadline = ContinuousClock.now + .seconds(3)
        while holds.value.isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(holds.value.first?.location == start)
        click.point.y -= 52
        observer.touchesMoved([click], with: event)
        observer.touchesEnded([click], with: event)
        observer.reset()
        #expect(holds.value.map(\.phase) == [.began, .moved, .ended])
        #expect(holds.value.allSatisfy { $0.isPointer && $0.source == .press })
        #expect(holds.value.last?.location == click.point)
        #expect(!state.isHolding && state.pressOpenedMenu)
        click.kind = .direct
        observer.touchesBegan([click], with: event)
        #expect(!state.pressOpenedMenu)
        host.handleMenuPress(state: .began, at: click.point)
        host.handleMenuPress(state: .ended, at: click.point)
        #expect(holds.value.count == 5)
        #expect(holds.value.last?.isPointer == false)
    }

    @Test("A stationary touch can open a hold before SwiftUI sends a drag update")
    func holdBeforeDrag() throws {
        let holds = Box<[NoteHold]>([])
        let selection = Box<Set<String>>(["a"])
        let items = [Item(id: "a", frame: CGRect(x: 10, y: 10, width: 50, height: 50))]
        let note = Note(selection: Binding(get: { selection.value }, set: { selection.value = $0 })) {
            NoteContents(items, frame: \.frame) { _ in Color.gray }
        }
        .onNoteHold { holds.value.append($0) }
        let (window, root) = Self.host(note)
        defer { window.isHidden = true }
        let host = try #require(Self.surfaceHost(in: root))
        let state = host.hosting.rootView.state
        let start = CGPoint(x: 200, y: 150)
        let moved = CGPoint(x: 200, y: 98)
        host.onPress?(1, start, false)
        host.handleMenuPress(state: .began, at: CGPoint(x: 202, y: 150))
        #expect(holds.value.first?.location == start)
        host.handleMenuPress(state: .changed, at: moved)
        host.handleMenuPress(state: .ended, at: moved)
        #expect(holds.value.map(\.phase) == [.began, .moved, .ended])
        #expect(holds.value.allSatisfy { $0.source == .press })
        #expect(state.pressOpenedMenu && !state.isHolding)
        #expect(selection.value == ["a"])
        host.onPress?(1, CGPoint(x: 58, y: 30), false)
        #expect(!state.pressOpenedMenu)
        host.handleMenuPress(state: .began, at: CGPoint(x: 63, y: 30))
        host.handleMenuPress(state: .ended, at: CGPoint(x: 63, y: 30))
        #expect(holds.value.count == 3, "a press starting on content cannot drift into a hold")
        host.onPress?(1, start, false)
        host.handleMenuPress(state: .began, at: start)
        host.handleMenuPress(state: .cancelled, at: start)
        #expect(holds.value.map(\.phase) == [.began, .moved, .ended, .began, .cancelled])
        #expect(state.pressOpenedMenu && !state.isHolding)
    }

    @Test("A long press the note took as a hold reports its moves and release, or its cancel, and opens no menu (SPEC, Holding Empty Space)")
    func hold() throws {
        let pasted = Box<[CGPoint?]>([])
        let (window, root) = Self.host(Self.pastingNote(pasted, canPaste: Box(true)))
        defer { window.isHidden = true }
        let host = try #require(Self.surfaceHost(in: root))
        let phases = Box<[(NoteHold.Phase, CGPoint)]>([])
        let decide = host.onMenuPress
        let holds = host.holds
        #expect(host.menuPress.minimumPressDuration == NoteHold.systemPressDuration, "a note that takes no holds keeps UIKit's long press")
        host.onMenuPress = { _ in .hold }
        host.holds = NoteHostHolds(isOffered: { true }, update: { phase, point in phases.value.append((phase, point)) })
        #expect(host.menuPress.minimumPressDuration == NoteHold.duration, "a hold is recognized after the hold duration")
        defer {
            host.onMenuPress = decide
            host.holds = holds
        }
        host.handleMenuPress(state: .began, at: CGPoint(x: 200, y: 150))
        host.handleMenuPress(state: .changed, at: CGPoint(x: 220, y: 150))
        host.handleMenuPress(state: .ended, at: CGPoint(x: 230, y: 160))
        #expect(phases.value.map(\.0) == [.moved, .ended])
        #expect(phases.value.last?.1 == CGPoint(x: 230, y: 160))
        #expect(host.menuPoint == nil, "no menu opens")

        host.handleMenuPress(state: .began, at: CGPoint(x: 50, y: 50))
        host.handleMenuPress(state: .cancelled, at: CGPoint(x: 50, y: 50))
        host.handleMenuPress(state: .changed, at: CGPoint(x: 60, y: 50))
        #expect(phases.value.map(\.0) == [.moved, .ended, .cancelled], "nothing after the cancel")
        #expect(pasted.value.isEmpty)
    }

    @Test("The long-press menu: fingers only, alongside the surface's gestures; the system's Paste only; its paste lands at the press, a later one has no place (P-3, P-4)")
    func menuPress() throws {
        let pasted = Box<[CGPoint?]>([])
        let canPaste = Box(true)
        let (window, root) = Self.host(Self.pastingNote(pasted, canPaste: canPaste))
        defer { window.isHidden = true }
        let host = try #require(Self.surfaceHost(in: root))
        #expect(host.menuPress.allowedTouchTypes == [NSNumber(value: UITouch.TouchType.direct.rawValue)])
        #expect(host.gestureRecognizer(host.menuPress, shouldRecognizeSimultaneouslyWith: UIPanGestureRecognizer()))

        // No press on empty space is in progress (no touch reached the note): the note keeps
        // the menu closed.
        host.handleMenuPress(state: .began, at: CGPoint(x: 200, y: 150))
        host.handleMenuPress(state: .ended, at: CGPoint(x: 200, y: 150))
        #expect(host.menuPoint == nil)

        // The note opened the menu (its decision is PasteMenuPressTests'): released, the
        // menu is at the press and the surface takes the system's Paste.
        let decide = host.onMenuPress
        host.onMenuPress = { _ in .paste }
        defer { host.onMenuPress = decide }
        host.handleMenuPress(state: .began, at: CGPoint(x: 200, y: 150))
        #expect(host.menuPoint == nil, "the menu opens on release")
        host.handleMenuPress(state: .ended, at: CGPoint(x: 201, y: 151))
        #expect(host.menuPoint == CGPoint(x: 200, y: 150))
        #expect(host.isFirstResponder)
        host.paste(nil)
        host.paste(nil)
        #expect(pasted.value == [CGPoint(x: 200, y: 150), nil], "the world point of the press (zoom 1, no offset), then none")

        host.handleMenuPress(state: .began, at: CGPoint(x: 50, y: 50))
        host.handleMenuPress(state: .cancelled, at: CGPoint(x: 50, y: 50))
        host.handleMenuPress(state: .ended, at: CGPoint(x: 50, y: 50))
        #expect(host.menuPoint == nil, "a cancelled hold opens nothing")

        let paste = UICommand(title: "Paste", action: #selector(UIResponderStandardEditActions.paste(_:)))
        let copy = UICommand(title: "Copy", action: #selector(UIResponderStandardEditActions.copy(_:)))
        let suggested: [UIMenuElement] = [UIMenu(children: [copy, UIMenu(children: [paste])]), UIAction(title: "Other") { _ in }]
        let kept = SurfaceHostView<EmptyView>.commands(suggested, keeping: [#selector(UIResponderStandardEditActions.paste(_:))])
        #expect(kept.count == 1 && (kept.first as? UICommand)?.action == #selector(UIResponderStandardEditActions.paste(_:)))
    }

    /// A note that copies, with what it copied and duplicated.
    static func copyingNote(_ copied: Box<[[String]]>, selection: Box<Set<String>>) -> some View {
        Note(selection: Binding(get: { selection.value }, set: { selection.value = $0 })) {
            NoteContents([Item(id: "a", frame: CGRect(x: 10, y: 10, width: 50, height: 50))], frame: \.frame) { _ in Color.gray }
        }
        .onNoteCopy(canCopy: { _ in true }, copy: { copied.value.append($0); return true }, duplicate: { copied.value.append(["dup"] + $0) })
    }

    @Test("Copy, cut and duplicate are the note's while it can copy and the surface has the keys; Command-D is a key command (SPEC, Copy)")
    func copyActions() throws {
        let copied = Box<[[String]]>([])
        let selection = Box<Set<String>>(["a"])
        let (window, root) = Self.host(Self.copyingNote(copied, selection: selection))
        defer { window.isHidden = true }
        let host = try #require(Self.surfaceHost(in: root))
        let copy = #selector(UIResponderStandardEditActions.copy(_:))
        let duplicate = #selector(UIResponderStandardEditActions.duplicate(_:))
        #expect(host.becomeFirstResponder())
        #expect(host.canPerformAction(copy, withSender: nil) && host.canPerformAction(duplicate, withSender: nil))
        #expect((host.keyCommands ?? []).contains { $0.input == "d" && $0.modifierFlags == .command && $0.action == duplicate })
        host.copy(nil)
        host.duplicate(nil)
        #expect(copied.value == [["a"], ["dup", "a"]])
        _ = host.resignFirstResponder()
        #expect(!host.canPerformAction(copy, withSender: nil), "a text input inside has the keys: the action is not the note's")
        selection.value = []
        _ = host.becomeFirstResponder()
        #expect(!host.canPerformAction(copy, withSender: nil), "nothing selected")
    }

    @Test("A content's held press opens its menu on release unless the finger moved on; the menu keeps Cut, Copy and Duplicate (SPEC, Copy)")
    func selectionMenu() throws {
        let copied = Box<[[String]]>([])
        let selection = Box<Set<String>>(["a"])
        let (window, root) = Self.host(Self.copyingNote(copied, selection: selection))
        defer { window.isHidden = true }
        let host = try #require(Self.surfaceHost(in: root))
        let decide = host.onMenuPress
        host.onMenuPress = { _ in .selection }
        defer { host.onMenuPress = decide }
        host.handleMenuPress(state: .began, at: CGPoint(x: 30, y: 30))
        host.handleMenuPress(state: .changed, at: CGPoint(x: 60, y: 30))
        host.handleMenuPress(state: .ended, at: CGPoint(x: 60, y: 30))
        #expect(host.openMenu == nil, "moved on: a drag, no menu")
        host.handleMenuPress(state: .began, at: CGPoint(x: 30, y: 30))
        host.handleMenuPress(state: .changed, at: CGPoint(x: 34, y: 33))
        host.handleMenuPress(state: .ended, at: CGPoint(x: 34, y: 33))
        #expect(host.openMenu == .selection && host.menuPoint == nil, "the content's menu; a paste from it has no place")
        #expect(host.isFirstResponder)

        let names: [(String, Selector)] = [
            ("Cut", #selector(UIResponderStandardEditActions.cut(_:))), ("Copy", #selector(UIResponderStandardEditActions.copy(_:))),
            ("Paste", #selector(UIResponderStandardEditActions.paste(_:))), ("Duplicate", #selector(UIResponderStandardEditActions.duplicate(_:))),
        ]
        let suggested: [UIMenuElement] = [UIMenu(children: names.map { UICommand(title: $0.0, action: $0.1) })]
        let kept = SurfaceHostView<EmptyView>.commands(suggested, keeping: SurfaceHostView<EmptyView>.selectionActions)
        #expect(kept.compactMap { ($0 as? UICommand)?.title } == ["Cut", "Copy", "Duplicate"])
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

    @Test("An empty TextKit 2 editor shows its prompt on first update, and reuses it after typing")
    func emptyEditorPrompt() throws {
        let view = NoteTextEditor.FocusingTextView(usingTextLayoutManager: true)
        view.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
        #expect(view.textLayoutManager != nil)
        view.prompt = NoteTextLayout(attributed: NSAttributedString(string: "Title"), width: 200)
        let prompt = try #require(view.subviews.compactMap { $0 as? NoteTextEditor.PromptView }.first)
        #expect(!prompt.isHidden && !prompt.isUserInteractionEnabled)
        view.text = "A"
        view.updatePrompt()
        #expect(prompt.isHidden)
        view.text = ""
        view.updatePrompt()
        #expect(!prompt.isHidden)
        view.prompt = nil
        #expect(prompt.isHidden)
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
