import SwiftUI
#if os(macOS)
import AppKit
typealias NotePlatformFont = NSFont
typealias NotePlatformColor = NSColor
#else
import UIKit
typealias NotePlatformFont = UIFont
typealias NotePlatformColor = UIColor
#endif

/// TextKit 2 layout of a text box. The display, the size measurement and the live editor
/// all lay text out with TextKit 2 and the same settings, so they agree for every font
/// and size by construction.
///
/// SwiftUI `Text` and TextKit 2 choose different line heights for many fonts (measured:
/// serif, monospaced, bold, Helvetica Neue and text styles such as `.caption`), which is
/// why the display does not use `Text`.
@MainActor
final class NoteTextLayout {

    /// Applies the settings shared by every text box layout, including the editor's.
    static func configure(_ manager: NSTextLayoutManager, _ container: NSTextContainer) {
        container.lineFragmentPadding = 0
        // "Uses the leading as specified by the font. However, this isn't appropriate for
        // most UI text." (NSTextLayoutManager.h) Off for the display and the editor alike.
        manager.usesFontLeading = false
    }

    private let contentStorage = NSTextContentStorage()
    private let manager = NSTextLayoutManager()
    private let container: NSTextContainer

    /// - Parameter width: wrapping width, or nil for no wrapping.
    convenience init(text: String, font: NotePlatformFont, color: NotePlatformColor, width: CGFloat?, alignment: NSTextAlignment = .natural) {
        self.init(
            attributed: NSAttributedString(string: text, attributes: Self.attributes(font: font, color: color, alignment: alignment)),
            width: width
        )
    }

    /// - Parameter width: wrapping width, or nil for no wrapping.
    init(attributed: NSAttributedString, width: CGFloat?) {
        container = NSTextContainer(size: CGSize(width: width ?? .greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
        Self.configure(manager, container)
        manager.textContainer = container
        contentStorage.addTextLayoutManager(manager)
        contentStorage.attributedString = attributed
        manager.ensureLayout(for: manager.documentRange)
    }

    /// Size the laid-out text uses.
    var usedSize: CGSize {
        manager.usageBoundsForTextContainer.size
    }

    /// Draws the text with its top-left corner at the context origin. The context must
    /// be flipped (y down), as a SwiftUI `Canvas` context is.
    func draw(in context: CGContext) {
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
            fragment.draw(at: fragment.layoutFragmentFrame.origin, in: context)
            return true
        }
    }

    /// Text attributes shared by the display and the editor.
    static func attributes(font: NotePlatformFont, color: NotePlatformColor, alignment: NSTextAlignment, spacingAfter: CGFloat = 0) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.paragraphSpacing = spacingAfter
        return [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
    }

    static func alignment(_ alignment: TextAlignment) -> NSTextAlignment {
        switch alignment {
        case .leading: .natural
        case .center: .center
        case .trailing: alignmentTrailing
        }
    }

    private static var alignmentTrailing: NSTextAlignment {
        #if os(macOS)
        NSApplication.shared.userInterfaceLayoutDirection == .rightToLeft ? .left : .right
        #else
        UIApplication.shared.userInterfaceLayoutDirection == .rightToLeft ? .left : .right
        #endif
    }

    /// A SwiftUI color, or the label color when nil, as a fixed color for a color scheme,
    /// because the drawing context does not carry the view's appearance.
    static func color(_ color: Color?, secondary: Bool, scheme: ColorScheme) -> NotePlatformColor {
        guard let color else { return labelColor(secondary: secondary, scheme: scheme) }
        #if os(macOS)
        let dynamic = NSColor(color)
        var resolved = dynamic
        NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            resolved = NSColor(cgColor: dynamic.cgColor) ?? dynamic
        }
        return secondary ? resolved.withAlphaComponent(resolved.alphaComponent * 0.5) : resolved
        #else
        let resolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light))
        return secondary ? resolved.withAlphaComponent(0.5) : resolved
        #endif
    }

    /// The app's `Font` resolved to the `CTFont` SwiftUI would use.
    static func platformFont(_ font: Font, in context: Font.Context) -> NotePlatformFont {
        font.resolve(in: context).ctFont as NotePlatformFont
    }

    /// The label color (or the secondary label color) for a color scheme, as a fixed color,
    /// because the drawing context does not carry the view's appearance.
    static func labelColor(secondary: Bool, scheme: ColorScheme) -> NotePlatformColor {
        #if os(macOS)
        let dynamic: NSColor = secondary ? .secondaryLabelColor : .labelColor
        var resolved = dynamic
        NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            resolved = NSColor(cgColor: dynamic.cgColor) ?? dynamic
        }
        return resolved
        #else
        let dynamic: UIColor = secondary ? .secondaryLabel : .label
        return dynamic.resolvedColor(with: UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light))
        #endif
    }
}
