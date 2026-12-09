import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The attributes of a text box's text (Stage 3q): the lead's for its lead paragraph, the
/// box's for the rest. The display, the fit measurement and the editor build them from the
/// same style, so they agree (TL-1).
struct NoteTextAttributes {
    let base: [NSAttributedString.Key: Any]
    let lead: [NSAttributedString.Key: Any]?

    /// - Parameter secondary: the prompt's dimmed colors.
    @MainActor
    init(_ style: NoteTextStyle, fontContext: Font.Context, scheme: ColorScheme, secondary: Bool = false) {
        let alignment = NoteTextLayout.alignment(style.alignment)
        base = NoteTextLayout.attributes(
            font: NoteTextLayout.platformFont(style.font, in: fontContext),
            color: NoteTextLayout.color(style.color, secondary: secondary, scheme: scheme),
            alignment: alignment
        )
        lead = style.lead.map { lead in
            NoteTextLayout.attributes(
                font: NoteTextLayout.platformFont(lead.font, in: fontContext),
                color: NoteTextLayout.color(lead.color, secondary: secondary, scheme: scheme),
                alignment: alignment,
                spacingAfter: lead.spacingAfter
            )
        }
    }

    /// The lead paragraph with its line break, and where its text ends (before the break);
    /// nil without a lead or text.
    func leadRange(in string: NSString) -> (range: NSRange, contentsEnd: Int)? {
        guard lead != nil, string.length > 0 else { return nil }
        var end = 0
        var contentsEnd = 0
        string.getParagraphStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: 0, length: 0))
        return (NSRange(location: 0, length: end), contentsEnd)
    }

    func attributedString(_ text: String) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: base)
        if let lead, let paragraph = leadRange(in: text as NSString) {
            result.setAttributes(lead, range: paragraph.range)
        }
        return result
    }

    /// Sets the lead's and the body's attributes where the text differs from them (TL-1,
    /// TL-2). The editor calls it only when no input method is composing (TL-3).
    func apply(to storage: NSMutableAttributedString) {
        let string = storage.string as NSString
        guard string.length > 0 else { return }
        var ranges: [(NSRange, [NSAttributedString.Key: Any])] = []
        if let lead, let paragraph = leadRange(in: string) {
            ranges.append((paragraph.range, lead))
            let restStart = NSMaxRange(paragraph.range)
            if restStart < string.length {
                ranges.append((NSRange(location: restStart, length: string.length - restStart), base))
            }
        } else {
            ranges.append((NSRange(location: 0, length: string.length), base))
        }
        for (range, attributes) in ranges {
            var effective = NSRange()
            let current = storage.attributes(at: range.location, longestEffectiveRange: &effective, in: range)
            if effective != range || (current as NSDictionary) != (attributes as NSDictionary) {
                storage.setAttributes(attributes, range: range)
            }
        }
    }

    /// What text typed at `location` takes (TL-2): the lead's up to the end of the lead's
    /// text, the body's after its line break. An empty text starts the lead.
    func typing(at location: Int, in string: NSString) -> [NSAttributedString.Key: Any] {
        guard let lead else { return base }
        guard let paragraph = leadRange(in: string) else { return lead }
        return location <= paragraph.contentsEnd ? lead : base
    }
}
