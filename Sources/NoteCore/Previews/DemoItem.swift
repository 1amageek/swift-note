#if DEBUG
import SwiftUI
import Observation

/// Kinds of objects on the demo board.
enum DemoKind: String, CaseIterable, Identifiable {
    case sticky, title, text, table, map, rectangle, ellipse, capsule

    var id: Self { self }

    var label: String {
        switch self {
        case .sticky: "Sticky"
        case .title: "Title"
        case .text: "Text"
        case .table: "Table"
        case .map: "Map"
        case .rectangle: "Rectangle"
        case .ellipse: "Ellipse"
        case .capsule: "Capsule"
        }
    }

    var symbol: String {
        switch self {
        case .sticky: "note.text"
        case .title: "textformat.size.larger"
        case .text: "text.alignleft"
        case .table: "tablecells"
        case .map: "map"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .capsule: "capsule"
        }
    }

    var isShape: Bool { self == .rectangle || self == .ellipse || self == .capsule }
    var hasText: Bool { self == .sticky || self == .title || self == .text }
}

/// Colors offered by the demo inspector.
enum DemoTint: String, CaseIterable, Identifiable {
    case yellow, orange, pink, mint, sky, lavender, gray

    var id: Self { self }

    var fill: Color {
        switch self {
        case .yellow: Color(red: 1.0, green: 0.92, blue: 0.55)
        case .orange: Color(red: 1.0, green: 0.80, blue: 0.60)
        case .pink: Color(red: 1.0, green: 0.78, blue: 0.84)
        case .mint: Color(red: 0.74, green: 0.93, blue: 0.84)
        case .sky: Color(red: 0.75, green: 0.87, blue: 1.0)
        case .lavender: Color(red: 0.86, green: 0.82, blue: 1.0)
        case .gray: Color(red: 0.93, green: 0.93, blue: 0.94)
        }
    }

    /// A darker shade for text drawn in this color.
    var ink: Color {
        switch self {
        case .yellow: Color(red: 0.55, green: 0.42, blue: 0.0)
        case .orange: Color(red: 0.75, green: 0.35, blue: 0.0)
        case .pink: Color(red: 0.75, green: 0.15, blue: 0.35)
        case .mint: Color(red: 0.05, green: 0.50, blue: 0.35)
        case .sky: Color(red: 0.10, green: 0.35, blue: 0.75)
        case .lavender: Color(red: 0.40, green: 0.25, blue: 0.75)
        case .gray: Color(red: 0.15, green: 0.15, blue: 0.18)
        }
    }
}

/// One object on the board. The app owns every value, including the frame; the note
/// reads `frame` and reports edits back through `onNoteEdit`.
@MainActor
@Observable
final class DemoItem: Identifiable {
    let id = UUID()
    var kind: DemoKind
    var frame: CGRect
    var text: String
    var tint: DemoTint
    var fontSize: CGFloat
    var alignment: TextAlignment
    var sizing: NoteTextSizing
    var table: NoteTableContent
    /// The map's visible region, kept by the app so a remounted map shows it again.
    var mapRegion = DemoMapRegion.tokyo

    init(
        _ kind: DemoKind,
        frame: CGRect,
        text: String = "",
        tint: DemoTint = .yellow,
        fontSize: CGFloat? = nil,
        alignment: TextAlignment = .leading,
        sizing: NoteTextSizing? = nil,
        table: NoteTableContent = NoteTableContent(rows: 3, columns: 3, columnWidth: 96, rowHeight: 26)
    ) {
        self.kind = kind
        self.frame = frame
        self.text = text
        self.tint = tint
        self.fontSize = fontSize ?? Self.defaultFontSize(kind)
        self.alignment = alignment
        self.sizing = sizing ?? Self.defaultSizing(kind)
        self.table = table
    }

    func duplicate(offset: CGFloat) -> DemoItem {
        let copy = DemoItem(kind, frame: frame.offsetBy(dx: offset, dy: offset), text: text, tint: tint,
                            fontSize: fontSize, alignment: alignment, sizing: sizing, table: table)
        copy.mapRegion = mapRegion
        return copy
    }

    /// The table's look; the same values must reach `NoteTable` and
    /// `NoteTableContent.resize(to:font:style:)`.
    var tableFont: Font { .system(size: fontSize) }
    /// Space between a text box's edge and its text; a sticky note has a margin.
    var textInsets: EdgeInsets { kind == .sticky ? EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14) : EdgeInsets() }

    var tableStyle: NoteTableStyle {
        NoteTableStyle(
            gridColor: tint.ink.opacity(0.25),
            background: .white,
            headerBackground: tint.fill,
            headerFont: .system(size: fontSize, weight: .semibold),
            // The background is white in both appearances, so the text is fixed too.
            textColor: Color(white: 0.1),
            cellPadding: CGSize(width: 8, height: 6),
            activeCellColor: tint.ink
        )
    }

    static func defaultFontSize(_ kind: DemoKind) -> CGFloat {
        switch kind {
        case .title: 34
        case .sticky: 15
        case .table: 13
        default: 14
        }
    }

    static func defaultSizing(_ kind: DemoKind) -> NoteTextSizing {
        switch kind {
        case .title: .fitSize
        case .text: .fitHeight
        default: .fixed
        }
    }

    static func defaultSize(_ kind: DemoKind) -> CGSize {
        switch kind {
        case .sticky: CGSize(width: 180, height: 140)
        case .title: CGSize(width: 240, height: 44)
        case .text: CGSize(width: 280, height: 40)
        case .table: CGSize(width: 288, height: 78)
        case .map: CGSize(width: 260, height: 180)
        case .rectangle: CGSize(width: 200, height: 120)
        case .ellipse: CGSize(width: 160, height: 120)
        case .capsule: CGSize(width: 200, height: 64)
        }
    }
}
/// A map region the app stores (plain values, so the model stays free of MapKit).
struct DemoMapRegion: Hashable {
    var latitude: Double
    var longitude: Double
    var latitudeDelta: Double
    var longitudeDelta: Double

    static let tokyo = DemoMapRegion(latitude: 35.681, longitude: 139.767, latitudeDelta: 0.05, longitudeDelta: 0.05)
}
#endif
