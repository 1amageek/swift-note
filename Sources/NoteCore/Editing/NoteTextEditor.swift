import SwiftUI

/// The editing state of `NoteTextBox`: a platform text view with the TextKit 2 settings
/// of `NoteTextLayout`, so text stays where the display drew it and Return inserts a line
/// break. SwiftUI's `TextEditor` keeps a 5 pt line fragment padding, and a vertical
/// `TextField` treats Return as submit on macOS.
///
/// Both platform views are created with `init(usingTextLayoutManager: true)`, so they use
/// TextKit 2 explicitly; the code reads `textContainer` and `textLayoutManager`, never
/// `layoutManager`. While typing, a fitting box requests the size of the typed text: on
/// macOS the editor's own `usageBoundsForTextContainer` (the property Apple documents views
/// observe to trigger a resize); on iOS a separate `NoteTextLayout` with the same settings,
/// because a non-scrolling `UITextView` keeps its container as tall as itself (SPEC.md,
/// Text layout with TextKit 2).
/// Keys a text editor reports to its owner before handling them itself: Escape, Tab,
/// Shift-Tab and Return (Stage 3i UI-7).
public enum NoteTextCommand: Sendable, Hashable {
    case tab, backtab, newline, escape
}

extension NoteTextEditor {
    /// The box's prompt in the display's attributes (TL-4), for the editor to show while the
    /// box is empty (TL-6); nil when the box has none.
    @MainActor
    static func promptLayout(_ style: NoteTextStyle, environment: EnvironmentValues, width: CGFloat) -> NoteTextLayout? {
        guard !style.prompt.isEmpty else { return nil }
        let attributes = NoteTextAttributes(style, fontContext: environment.fontResolutionContext, scheme: environment.colorScheme, secondary: true)
        return NoteTextLayout(attributed: attributes.attributedString(style.prompt), width: style.wraps && width > 1 ? width : nil)
    }
}

#if os(macOS)
import AppKit

struct NoteTextEditor: NSViewRepresentable {

    @Binding var text: String
    let style: NoteTextStyle
    /// Handles a command key; returns true when handled. Unhandled Escape ends editing.
    var onCommand: (@MainActor (NoteTextCommand) -> Bool)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> FocusingTextView {
        let view = FocusingTextView(usingTextLayoutManager: true)
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        if let manager = view.textLayoutManager, let container = view.textContainer {
            NoteTextLayout.configure(manager, container)
        }
        view.delegate = context.coordinator
        view.string = text
        return view
    }

    func updateNSView(_ view: FocusingTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.text = $text
        coordinator.style = style
        coordinator.fit = context.environment.noteFitContent
        coordinator.endEditing = context.environment.noteEndEditing
        coordinator.onCommand = onCommand
        let environment = context.environment
        let attributes = NoteTextAttributes(style, fontContext: environment.fontResolutionContext, scheme: environment.colorScheme)
        coordinator.attributes = attributes
        // While an input method composes, the binding has not been told the marked text yet:
        // writing it back would end the composition (TL-3).
        if view.string != text, !view.hasMarkedText() {
            view.string = text
        }
        // TL-3: nothing is set while an input method composes.
        coordinator.restyle(view)
        // The prompt is laid out while the box is empty, where it shows (TL-6).
        if view.string.isEmpty || (view.prompt == nil) != style.prompt.isEmpty {
            view.prompt = NoteTextEditor.promptLayout(style, environment: environment, width: view.bounds.width)
        }
        // `.autocorrectionDisabled()` turns off spelling correction and checking (for
        // text that is not prose, such as code or formulas).
        // Otherwise the text view keeps the user's own settings.
        if environment.autocorrectionDisabled,
           view.isContinuousSpellCheckingEnabled || view.isAutomaticSpellingCorrectionEnabled || view.isAutomaticTextReplacementEnabled {
            view.isContinuousSpellCheckingEnabled = false
            view.isAutomaticSpellingCorrectionEnabled = false
            view.isAutomaticTextReplacementEnabled = false
        }
        if let container = view.textContainer {
            container.widthTracksTextView = style.wraps
            if !style.wraps {
                container.containerSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        var style = NoteTextStyle(font: .body, color: nil, alignment: .leading, insets: EdgeInsets(), prompt: "", sizing: .fixed)
        var fit: NoteFitAction?
        var endEditing: NoteEndEditingAction?
        var onCommand: (@MainActor (NoteTextCommand) -> Bool)?
        /// The text's attributes (Stage 3q), from the style in the view's environment.
        var attributes: NoteTextAttributes?
        init(text: Binding<String>) { self.text = text }

        /// Sets the lead's and the body's attributes and the typing attributes at the caret
        /// (TL-1, TL-2), unless an input method is composing (TL-3).
        func restyle(_ view: NSTextView) {
            guard let attributes, !view.hasMarkedText() else { return }
            if let storage = view.textStorage {
                attributes.apply(to: storage)
            }
            view.typingAttributes = attributes.typing(at: view.selectedRange().location, in: view.string as NSString)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? NSTextView, let attributes, !view.hasMarkedText() else { return }
            view.typingAttributes = attributes.typing(at: view.selectedRange().location, in: view.string as NSString)
        }

        /// NSTextView maps Escape to `complete:` (and `cancelOperation:`); both end editing
        /// unless the owner handles them. Tab, Shift-Tab and Return go to the owner first.
        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            let command: NoteTextCommand?
            switch selector {
            case #selector(NSResponder.cancelOperation(_:)), #selector(NSTextView.complete(_:)): command = .escape
            case #selector(NSResponder.insertTab(_:)): command = .tab
            case #selector(NSResponder.insertBacktab(_:)): command = .backtab
            case #selector(NSResponder.insertNewline(_:)): command = .newline
            default: command = nil
            }
            guard let command else { return false }
            if let onCommand, onCommand(command) {
                return true
            }
            if command == .escape, let endEditing {
                endEditing()
                return true
            }
            return false
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            (view as? FocusingTextView)?.updatePrompt()
            text.wrappedValue = view.string
            restyle(view)
            requestFit(view)
        }

        private func requestFit(_ view: NSTextView) {
            guard let fit, let manager = view.textLayoutManager else { return }
            manager.ensureLayout(for: manager.documentRange)
            let boxWidth = view.bounds.width + style.insets.leading + style.insets.trailing
            if let size = style.fitSize(used: manager.usageBoundsForTextContainer.size, boxWidth: boxWidth) {
                fit(size)
            }
        }
    }

    /// Takes keyboard focus when it joins a window, with the insertion point at the end.
    /// Shows the box's prompt while it holds no text, marked text included (TL-6).
    final class FocusingTextView: NSTextView {
        private let promptView = PromptView()

        /// The prompt laid out as the display lays it out; nil for a box without one.
        var prompt: NoteTextLayout? {
            didSet {
                promptView.layout = prompt
                updatePrompt()
            }
        }

        func updatePrompt() {
            if promptView.superview == nil {
                promptView.autoresizingMask = [.width, .height]
                addSubview(promptView)
            }
            promptView.frame = bounds
            promptView.isHidden = prompt == nil || !string.isEmpty
        }

        override func didChangeText() {
            super.didChangeText()
            updatePrompt()
        }

        override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
            updatePrompt()
        }

        override func unmarkText() {
            super.unmarkText()
            updatePrompt()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.makeFirstResponder(self)
            setSelectedRange(NSRange(location: (string as NSString).length, length: 0))
        }
    }

    /// Draws the prompt where the text would start; it takes no events.
    final class PromptView: NSView {
        var layout: NoteTextLayout? {
            didSet { needsDisplay = true }
        }

        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func draw(_ dirtyRect: NSRect) {
            guard let layout, let context = NSGraphicsContext.current?.cgContext else { return }
            layout.draw(in: context)
        }
    }
}
#endif

#if os(iOS)
import UIKit

/// Hardware-keyboard Escape, Tab, Shift-Tab and Return go to the owner first, as on macOS
/// (Stage 3g G-5): Escape ends editing unless the owner handles it; unhandled Tab and
/// Return insert their characters. Keys that confirm or cancel marked text (input
/// methods) are left to the text system.
struct NoteTextEditor: UIViewRepresentable {

    @Binding var text: String
    let style: NoteTextStyle
    var onCommand: (@MainActor (NoteTextCommand) -> Bool)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeUIView(context: Context) -> FocusingTextView {
        let view = FocusingTextView(usingTextLayoutManager: true)
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.textContainerInset = .zero
        if let manager = view.textLayoutManager {
            NoteTextLayout.configure(manager, view.textContainer)
        }
        view.delegate = context.coordinator
        view.text = text
        view.coordinator = context.coordinator
        return view
    }

    /// The size the container gives (a table cell's text rect, a text box inside its
    /// insets). A non-scrolling `UITextView` otherwise reports its unwrapped text as its
    /// intrinsic size, and SwiftUI would draw it wider than the cell, over its neighbors.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: FocusingTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        if let height = proposal.height, height.isFinite {
            return CGSize(width: width, height: height)
        }
        return CGSize(width: width, height: uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
    }

    func updateUIView(_ view: FocusingTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.text = $text
        coordinator.style = style
        coordinator.fit = context.environment.noteFitContent
        coordinator.onCommand = onCommand
        coordinator.endEditing = context.environment.noteEndEditing
        let environment = context.environment
        let attributes = NoteTextAttributes(style, fontContext: environment.fontResolutionContext, scheme: environment.colorScheme)
        coordinator.attributes = attributes
        // While an input method composes, the binding has not been told the marked text yet:
        // writing it back would end the composition (TL-3).
        if view.text != text, view.markedTextRange == nil {
            view.text = text
        }
        // TL-3: nothing is set while an input method composes.
        coordinator.restyle(view)
        // The prompt is laid out while the box is empty, where it shows (TL-6).
        if view.text.isEmpty || (view.prompt == nil) != style.prompt.isEmpty {
            view.prompt = NoteTextEditor.promptLayout(style, environment: environment, width: view.bounds.width)
        }
        // `.autocorrectionDisabled()` turns off correction and spell checking (for text that
        // is not prose, such as code or formulas). Applied when changed, so an edit in
        // progress keeps its keyboard.
        let correction: UITextAutocorrectionType = environment.autocorrectionDisabled ? .no : .default
        if view.autocorrectionType != correction {
            view.autocorrectionType = correction
            view.spellCheckingType = environment.autocorrectionDisabled ? .no : .default
            view.smartQuotesType = environment.autocorrectionDisabled ? .no : .default
            view.smartDashesType = environment.autocorrectionDisabled ? .no : .default
            view.autocapitalizationType = environment.autocorrectionDisabled ? .none : .sentences
        }
        view.textContainer.widthTracksTextView = style.wraps
        if !style.wraps {
            view.textContainer.size = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        var style = NoteTextStyle(font: .body, color: nil, alignment: .leading, insets: EdgeInsets(), prompt: "", sizing: .fixed)
        var fit: NoteFitAction?
        var onCommand: (@MainActor (NoteTextCommand) -> Bool)?
        var endEditing: NoteEndEditingAction?
        /// The text's attributes (Stage 3q), to style the editor and to measure the text as
        /// the display lays it out.
        var attributes: NoteTextAttributes?
        init(text: Binding<String>) { self.text = text }

        /// Sets the lead's and the body's attributes and the typing attributes at the caret
        /// (TL-1, TL-2), unless an input method is composing (TL-3).
        func restyle(_ view: UITextView) {
            guard let attributes, view.markedTextRange == nil else { return }
            attributes.apply(to: view.textStorage)
            view.typingAttributes = attributes.typing(at: view.selectedRange.location, in: view.text as NSString)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard let attributes, textView.markedTextRange == nil else { return }
            textView.typingAttributes = attributes.typing(at: textView.selectedRange.location, in: textView.text as NSString)
        }

        /// A key command: the owner first; Escape then ends editing, and Tab and Return
        /// insert their characters.
        func perform(_ command: NoteTextCommand, in view: UITextView) {
            if let onCommand, onCommand(command) { return }
            switch command {
            case .escape: endEditing?()
            case .tab: view.insertText("\t")
            case .newline: view.insertText("\n")
            case .backtab: break
            }
        }

        func textViewDidChange(_ textView: UITextView) {
            (textView as? FocusingTextView)?.updatePrompt()
            text.wrappedValue = textView.text
            restyle(textView)
            guard let fit, let attributes else { return }
            // Measured apart from the text view: a non-scrolling UITextView keeps its
            // container as tall as itself, so its own layout holds only the lines that fit
            // the old height, and a fitting box would shrink back to them.
            let layout = NoteTextLayout(
                attributed: attributes.attributedString(textView.text),
                width: style.wraps ? textView.bounds.width : nil
            )
            let boxWidth = textView.bounds.width + style.insets.leading + style.insets.trailing
            if let size = style.fitSize(used: layout.usedSize, boxWidth: boxWidth) {
                fit(size)
            }
        }
    }

    /// Takes keyboard focus when it joins a window, with the insertion point at the end.
    final class FocusingTextView: UITextView {
        weak var coordinator: Coordinator?
        // Create the overlay on first use. UIKit's TextKit 2 initializer can return
        // a subclass instance without running its stored property initializers.
        private lazy var promptView = PromptView()

        /// The prompt laid out as the display lays it out; nil for a box without one. Shown
        /// while the view holds no text, marked text included (TL-6).
        var prompt: NoteTextLayout? {
            didSet {
                promptView.layout = prompt
                updatePrompt()
            }
        }

        func updatePrompt() {
            if promptView.superview == nil {
                promptView.isUserInteractionEnabled = false
                promptView.backgroundColor = .clear
                promptView.contentMode = .redraw
                insertSubview(promptView, at: 0)
            }
            promptView.frame = bounds
            promptView.isHidden = prompt == nil || !text.isEmpty
        }

        override func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
            super.setMarkedText(markedText, selectedRange: selectedRange)
            updatePrompt()
        }

        override func unmarkText() {
            super.unmarkText()
            updatePrompt()
        }

        override var keyCommands: [UIKeyCommand]? {
            // Marked text (an input method composing) takes its own Return, Tab and Escape.
            guard markedTextRange == nil else { return super.keyCommands }
            return (super.keyCommands ?? []) + Self.commands
        }

        static let commands: [UIKeyCommand] = [
            command(UIKeyCommand.inputEscape, [], #selector(escapeKey)),
            command("\t", [], #selector(tabKey)),
            command("\t", .shift, #selector(backtabKey)),
            command("\r", [], #selector(returnKey)),
        ]

        private static func command(_ input: String, _ flags: UIKeyModifierFlags, _ action: Selector) -> UIKeyCommand {
            let command = UIKeyCommand(input: input, modifierFlags: flags, action: action)
            command.wantsPriorityOverSystemBehavior = true
            return command
        }

        @objc func escapeKey() { coordinator?.perform(.escape, in: self) }
        @objc func tabKey() { coordinator?.perform(.tab, in: self) }
        @objc func backtabKey() { coordinator?.perform(.backtab, in: self) }
        @objc func returnKey() { coordinator?.perform(.newline, in: self) }

        override func layoutSubviews() {
            super.layoutSubviews()
            // A non-scrolling UITextView sets its container to its own height, which the
            // layout rounds to pixels: a fitting box's last line, a fraction of a point
            // taller, would not be laid out at all. The view's bounds clip the text instead.
            if !isScrollEnabled, textContainer.size.height != .greatestFiniteMagnitude {
                textContainer.size = CGSize(width: textContainer.size.width, height: .greatestFiniteMagnitude)
                textLayoutManager?.textViewportLayoutController.layoutViewport()
            }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            becomeFirstResponder()
            selectedRange = NSRange(location: (text as NSString).length, length: 0)
        }
    }

    /// Draws the prompt where the text would start; it takes no touches.
    final class PromptView: UIView {
        var layout: NoteTextLayout? {
            didSet { setNeedsDisplay() }
        }

        override func draw(_ rect: CGRect) {
            guard let layout, let context = UIGraphicsGetCurrentContext() else { return }
            layout.draw(in: context)
        }
    }
}
#endif
