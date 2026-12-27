# swift-note

A canvas for SwiftUI notes and diagrams on iOS 26+ and macOS 26+: any SwiftUI view as a
content, connectors between contents, Apple Pencil ink, and tables — drawn through one
`Canvas`, with the app owning all data.

| Module | What it provides |
|---|---|
| `NoteCore` | The note: contents, connectors, selection, editing, resize, rotation, groups, lock, viewport, live views, tables, documents, snapshots |
| `NoteFlow` | Directed-graph rules, flow ports and pluggable layouts on top of NoteCore |
| `NoteInk` | Apple Pencil and pointer drawing, three erasers, tiled rendering |
| `SwiftNote` | Re-exports the three modules |

## Design

- **The app owns the data.** Frames, connections, strokes and table contents live in the
  app's model. The note reports every user change as one edit (`NoteEdit`, `InkEdit`) for
  the app to apply and register for undo; it never writes the data itself.
- **NoteCore owns capabilities; the app owns the UI.** Resizing, joint editing,
  connection drafts and table editing are actions on public contexts. NoteCore ships a
  default UI built on the same contexts, and the app can replace any of it: which
  handles exist, where, their hit areas, gestures and look.
- **Contents are any SwiftUI view.** They are drawn as `Canvas` symbols, admitted only
  near the visible region, so panning and zooming stay within frame budgets with tens of
  thousands of contents. Views that need to be live (maps, web views, video) use
  `LiveNode`: a live view while used, a poster image otherwise.

## Installation

```swift
// Package.swift
dependencies: [
    .package(url: "https://github.com/1amageek/swift-note.git", from: "0.7.0"),
],
targets: [
    .target(name: "App", dependencies: [.product(name: "SwiftNote", package: "swift-note")]),
]
```

## Usage

### Contents and connectors

```swift
import SwiftUI
import SwiftNote

struct Card: Identifiable { let id: String; var frame: CGRect; var title: String }
struct Link: Identifiable { let id: String; var connection: NoteConnection<String>; var title: String? = nil }

struct BoardView: View {
    @State private var cards: [Card] = []
    @State private var links: [Link] = []
    @State private var selection: Set<String> = []
    @State private var editing: String?

    var body: some View {
        Note(selection: $selection, editing: $editing) {
            NoteContents(cards, frame: \.frame) { card in
                Text(card.title).frame(maxWidth: .infinity, maxHeight: .infinity).background(.yellow)
            }
            .editable { _ in true }
            .connectable { _ in true }
            NoteConnectors(links, connection: \.connection)
        }
        .onNoteEdit { edit in apply(edit) }
    }

    private func apply(_ edit: NoteEdit<String>) {
        switch edit {
        case .move(let changes, _, _), .arrange(let changes, _), .fitSlots(let changes):
            for change in changes { cards.firstIndex { $0.id == change.id }.map { cards[$0].frame = change.after } }
        case .resize(let change), .autoResize(let change):
            cards.firstIndex { $0.id == change.id }.map { cards[$0].frame = change.after }
        case .delete(let ids):
            cards.removeAll { ids.contains($0.id) }
        case .connect(let connection):
            links.append(Link(id: UUID().uuidString, connection: connection))
        case .reroute(let change):
            links.firstIndex { $0.id == change.id }.map { links[$0].connection.joints = change.after }
        }
    }
}
```

A collection declares per-content behavior: `.editable`, `.resizeRule`,
`.connectable(start:target:)`, `.rotation(\.angle)`, `.parent(\.parentID)` and
`.container`, `.behindConnectors`, `.locked`, `.live`, `.loading`, `.takesPencil`, `.heldAs` and `.fillsSlots`. Several `NoteContents`
collections of different types can sit in one note, in drawing order.

### Connector styles

Give `NoteConnectors` the links, their connections and an optional label key path
(`String` or `String?`). Describe their appearance with modifiers.

```swift
NoteConnectors(links, connection: \.connection, label: \.title)
    .route { $0.connection.joints.isEmpty ? .curved : .straight }
    .curvature(minimum: 50, factor: 0.4)
    .stroke(.gray, lineWidth: 1.5)
    .dash([5, 5], speed: 30)
    .targetMark(.openArrow)
    .labelBackground(Color(white: 0.95))
    .labelPlacement(.longestSegment)
    .labelScale(.screen)
    .lineScale(.screen)
```

Each attribute accepts a fixed value or a function of the link. The last assignment
to each attribute wins. Setting a color alone preserves the width, and setting a
dash pattern alone preserves its speed.

```swift
NoteConnectors(links, connection: \.connection)
    .stroke { selection.contains($0.id) ? .accentColor : .gray }
    .lineWidth { selection.contains($0.id) ? 3 : 1.5 }
```

| Modifier | Default | Effect |
|---|---|---|
| `.route` | `.curved` | Straight, curved along port directions, or orthogonal |
| `.cornerRadius` | `0` | Rounds straight and orthogonal corners |
| `.curvature` | `max(24, length × 0.35)` | Sets how far a curved route bends |
| `.stroke`, `.lineWidth` | Gray (white 0.45), 1.5 | Sets color and width |
| `.dash`, `.dashSpeed` | Solid, stationary | Positive speed moves dashes toward the target, negative toward the source |
| `.sourceMark`, `.targetMark` | `.none`, `.arrow` | Chooses `.arrow`, `.openArrow`, `.dot` or `.none` |
| `.labelFont`, `.labelColor`, `.labelBackground` | `.caption`, line color, white | A nil color inherits the line color. A nil background removes the box. |
| `.labelPlacement` | `.middleSegment` | Use `.longestSegment` for the longest stretch |
| `.labelScale`, `.lineScale` | `.world` | Use `.screen` to keep label size or line width, dashes, speed and open arrows in screen points |

Use the same declaration for drawing and geometry. On the main actor,
`resolvedStyle(for:)` evaluates only the supplied link. Keep resolver inputs
stable between measurement and drawing. If you pass a `style:` closure,
modifiers override individual fields of the style it returns.

```swift
let connectors = NoteConnectors(links, connection: \.connection, label: \.title)
    .route(.straight)
    .stroke(.blue, lineWidth: 2)
    .labelPlacement(.longestSegment)
let geometry = NoteConnectorGeometry(
    from: source, through: link.connection.joints, to: target,
    style: connectors.resolvedStyle(for: link)
)
```

### Editing state, taps and drops

- **Editing**: a double click (or double tap) on an editable content starts editing it. The
  edited content's view reads `isNoteEditing` and takes input; `NoteTextBox` is a text
  content ready for this.
- **Taps**: `onNoteTap` reports taps on contents, connectors and empty space with their
  count.
- **Drops**: `onNoteDrop(of:perform:)` reports external drops by phase.
- **What a content view can read**: `isNoteSelected`, `isNoteHovered` and
  `isNoteDropTarget`.
- **Dragging an edited content**: `noteDragRegion()` marks a part of its view, such as a
  header, that moves it.

### Replacing the UI

```swift
Note { ... }
    // Outlines and the selection rectangle, drawn in the same pass as the contents.
    .noteSelectionDecoration { context, selection in
        NoteSelectionDecoration.drawStandard(in: &context, selection, color: .orange)
    }
    // Handles, joints and ports: here a single grip inside the bottom-trailing corner,
    // with the standard joints and ports kept.
    .noteAffordances { context in
        ZStack(alignment: .topLeading) {
            if context.isEnabled, let content = context.resizable, !content.isEdited {
                Circle().fill(.blue).frame(width: 14, height: 14)
                    .position(content.point(of: .bottomTrailing, inset: 10))
                    .noteAffordanceDrag { point in
                        context.resize.begin(content.id, handle: .bottomTrailing, at: point)
                    } update: { context.resize.update(to: $0) } end: { context.resize.end() } cancel: { context.resize.cancel() }
            }
            NoteStandardAffordances(context, parts: [.joints, .ports])
        }
    }
    // Controls near the selection, at a selected connector, or fixed on screen.
    .noteSelectionAccessory { selection in /* a toolbar */ }
    .noteConnectorAccessory { connector in /* buttons */ }
    .noteOverlay(alignment: .bottomTrailing) { /* a minimap */ }
```

Views of the app over the note (a bar, a dock) cover what the note draws, also a content
being dragged. To drag contents over them, put the drag layer on the view that holds the
note and those views; it takes no input:

```swift
ZStack(alignment: .bottom) {
    Note { /* ... */ }
    TimelineBar()
}
.noteDragLayer()    // dragged contents are drawn above the bar
```

How they look while they move is the app's, through a style, as for a button:

```swift
struct SmallOverBar: NoteDragLiftStyle {
    var isOverBar: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.content
            .animation(.snappy) { $0.scaleEffect(isOverBar ? 0.3 : 1, anchor: configuration.anchor) }
    }
}

.noteDragLayer(SmallOverBar(isOverBar: isOverBar))
```

NoteCore hit-tests no affordance itself: what the affordance layer does not offer, the
user cannot do. The actions still apply the content's rule, lock, rotation, snapping and
read-only mode, and each gesture ends in one edit.

### Tables

```swift
NoteContents(tables, frame: \.frame) { item in
    NoteTable(content: Bindable(item).table)    // the standard, Keynote-like editing UI
}
.editable { _ in true }
.editsOnTap { _ in true }   // a click shows the rows and columns to select
.resizeRule { _ in .fixed }
```

Selecting and editing text are separate. While a table is edited it takes its own presses:
a click selects a cell, a drag a range, a column name or row number the whole column or row,
and only a double click or double tap edits a cell's text. Escape stops editing the text,
then the table. The standard UI shows:

- a ring on the active cell and a tint on the selection;
- column names and row numbers around the table that select the whole column or row;
- a grip at their corner that moves the table;
- − / + buttons that remove or add columns and rows;
- drag targets on the borders;
- Merge / Unmerge when available.

Replace the UI, the keys and the focus with
`NoteTable(content:font:style:focus:commands:editingUI:)`. Its `NoteTableEditingContext`
gives the layout, the focused cell's editor, the focus moves, the column and row sizes,
row and column insertion and removal, the selection and merging, and the names
(`A`, `B`, … / `1`, `2`, …).

Custom controls can call `selectCell(_:)`, `selectRow(_:)`, `selectColumn(_:)`, and
`extendSelection(to:)`. Use `selectionKind` to identify which control is active and
`rect(of: context.selection)` to draw the selected range, including whole merged cells.
`focused` is the active cell; `isEditingText` says whether its text is edited, `editText(_:)`
starts it and `endTextEditing()` stops it. In a tap handler, `pressCount` (the system's click
or tap count) tells a double tap.

Merged cells are part of the table's data, so an app or an AI can build them directly:

```swift
var table = NoteTableContent(rows: 4, columns: 3)
table[0, 0] = "Quarter results"
table.merge(NoteTableCellRange(NoteTableCell(row: 0, column: 0), NoteTableCell(row: 0, column: 2)))
```

A merge keeps every text of its cells in its top-left cell, follows row and column
insertion and removal, and lies in the header rows or in the body rows. Tables saved
before merges existed open unchanged.

Every table declares a port at the middle of each row's sides
(`NoteTable.port(row:side:)`), so connectors can link rows. To keep the app's own handles
on a table as well, add them to the table's declaration (they are declared when the
table's geometry changes, so they may depend only on its size):

```swift
@Environment(\.noteContentPorts) private var declarePorts

NoteTable(content: $table)
    .environment(\.noteContentPorts, declarePorts?.appending { size in handles(in: size) })
```

A cell can hold another content of the note instead of text. The content stays a content
like any other; the cell decides where it is:

```swift
table.hold("photo", at: NoteTableCell(row: 1, column: 0), aspectRatio: 16 / 9)

NoteContents(items, frame: \.frame) { item in ... }
    .parent(\.parentID)                                  // the table
    .heldAs { $0.parentID == nil ? nil : $0.name }       // the name its cell holds
    .fillsSlots { $0.isPhoto }                           // may be dropped into a cell
```

`NoteEdit.fitSlots` gives the frames held contents need, and `NoteParentChange.slot` the cell
(`NoteTable.cell(ofSlot:)`) a content was dropped into, with `NoteTable(acceptsContents: true)`.
`NoteTableStyle.heldContentPadding` is the space around them, and any content view can offer
such places with `@Environment(\.noteContentSlots)`.

### Viewport

```swift
@State private var viewport = NoteViewportController<String>()

Note { ... }.noteViewportController(viewport)

viewport.fit(padding: 40, animation: .easeInOut(duration: 0.3))
viewport.center(on: "card-1", zoom: 1.5)
```

- **User input**: two fingers (iOS), or scroll and magnify (macOS), pan and zoom.
- **Switches**: `allowsPan` and `allowsZoom` in `NoteConfiguration` turn off the user's
  pan and zoom.
- **Writing back**: the live viewport goes back to the app's binding once, when a motion
  ends.

### Connections and Flow

Connections follow these rules:

- **Starting a drag**: from a selected content's ports, from a content's declared
  handles, or from its border or whole area (`.connectable(start:target:)`).
- **The rule**: `noteConnectionRule` decides each connection; `onNoteConnectionRejected`
  reports refused ones.
- **App-driven drafts**: a `NoteConnectionController` lets the app drive a draft, for
  example from a Pencil stroke.
- **Geometry**: `NoteConnectorGeometry` gives the exact geometry the note draws.

```swift
import NoteFlow

NodeView(node).flowPorts([.input(), .output()])            // ports drawn and declared as handles

Note { ... }
    .flowConnectionRule(FlowConnectionRule(maximumPerInput: 1), connections: edges.map(\.connection)) { endpoint in
        endpoint.port == "in" ? .input : endpoint.port == "out" ? .output : nil
    }

// A pluggable layout applied as one undoable edit.
if let edit = try FlowGraph(nodes: nodes, connectors: connectors).arrangement(by: MyLayout()) {
    apply(edit)
}
```

### Ink

```swift
@State private var ink = InkLayer()

Note { ... }
    .noteInk(ink, strokes: model.strokes) { edit in model.apply(edit) }

ink.input = .draw(.pen(.black, width: 3))      // or .marker(), .erase(.vector()), .erase(.bitmap())
ink.allowsPointerDrawing = true                // draw with the mouse or trackpad too
```

Apple Pencil draws while fingers keep selecting and moving contents. Pressure is
recorded when the hardware reports it.

### Documents and snapshots

- **Switching documents**: `noteDocument(id)` gives each document fresh note state. The
  previous one ends its interaction without an edit and does not write its viewport into
  the next.
- **Older data**: framework values decode their older shapes, such as connections saved
  before joints existed.
- **Snapshots**: `try note.snapshot(of: region, scale: 2)` renders a region offscreen. Its
  result lists what it could not draw as it is (`incomplete`): live contents without a
  poster, contents still loading, and connectors to ports a view declares.

## Build and test

```bash
swift build
env -u TOOLCHAINS swift test          # window-hosted tests need Xcode's toolchain

# iOS
xcodebuild -scheme NoteCore -destination 'generic/platform=iOS Simulator' build
xcodebuild test -scheme swift-note-Package -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)'

# Performance
# pan and app-edit timings at 1,000–20,000 contents (window-hosted, printed)
NOTE_BENCHMARK=1 env -u TOOLCHAINS swift test -c release --filter "NoteCoreBenchmark|DragBenchmark"
```

Checks that need hardware (Apple Pencil, a hardware keyboard, gestures over live
contents) were run on an iPad with a harness app kept outside this repository; the
module SPECs record them.

## Specification and verification

The contracts live in `SPEC.md` (package requirements) and in each module's `SPEC.md`
(`Sources/NoteCore/SPEC.md`, `Sources/NoteFlow/SPEC.md`, `Sources/NoteInk/SPEC.md`). Each stage
records its evidence: unit tests, window tests with real events, and mutants that the
tests must catch. Its open items are recorded with it.

The state machines are model-checked with TLA+ before they are implemented:

| Model | Covers |
|---|---|
| `Verification/Interaction` | Selection, drag, resize, connection drags, joints |
| `Verification/Editing` | Lock, read-only, groups |
| `Verification/Viewport` | Viewport motion, animations, document switches |
| `Verification/Connect` | Pointer and app-driven connection drafts |
| `Verification/Live` | Live views, posters, loading contents |
| `Verification/Ink` | Pencil strokes, erasers and claims |

Each directory's `README.md` gives the command and the results. A model is derived from
the contract, not from the code; the tests and mutants tie the code to the same
contract.
