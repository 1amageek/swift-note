# NoteCore — Stage 1 Contract (Rendering Core)

Device evidence below names InkLab, an iPad harness app used for checks that need
hardware (Apple Pencil, a hardware keyboard, real fingers). It is kept outside this
repository.

Parent: [package SPEC](../../SPEC.md). Status: Stage 1 implemented and measured
(2026-11-27). Covers the package requirements NF-PERF-1, -3, -5..-12,
R-PLACE-1..-3, R-VIEW-1, -2, -4 and section 12 paths P1, P4 and P6. Selection,
drag, resize and edits (P2, P3, P5) are stage 2.

## Public contract

```swift
public struct Note<Data, Content>: View
    where Data: RandomAccessCollection, Data.Element: Identifiable,
          Data.Element.ID: Sendable, Content: View

Note(data, frame: \.frame) { element in ContentView(element) }
Note(data, frame: \.frame, viewport: $viewport) { element in ContentView(element) }
    .noteConfiguration(NoteConfiguration(...))
    .onNoteIssue { issues in ... }
```

- The app owns `data`. NoteCore reads only the element's `id` and the
  world-space frame through the key path, and calls the content closure only
  for admitted contents in the residency band (below). Any SwiftUI view can be
  a content.
- `Viewport` maps world to screen (`offset`, `zoom`). With a binding, NoteCore
  adopts external changes and writes the live viewport back once when a
  viewport interaction ends (120 ms after the last event); it does not write
  per frame.
- `NoteIssue` values (duplicate ID, invalid frame, invalid viewport) are
  delivered through `.onNoteIssue(_:)`; affected contents are not drawn and an
  invalid viewport is not adopted.

## Components and ownership

| Component | Owns | Lifetime |
|---|---|---|
| `Viewport/` | `Viewport` value and world/screen math | value |
| `Configuration/` | `NoteConfiguration` operational values | value |
| `Issues/` | `NoteIssue` | value |
| `ContentIndex/` | ID list, frames, ID→position map, uniform spatial grid built from app data; issues | one per `Note` identity, rebuilt when the app's inputs change |
| `Residency/` | Resident set (band with hysteresis) and ready set (admitted contents) | same as ContentIndex, updated per surface pass |
| `Rendering/` | `ChunkPlan`, `RenderSnapshot` and the `nonisolated` renderer factory `NoteRenderer.makeRenderer(snapshot:)` | value per pass |
| `Surface/` | `SurfaceState` (live viewport, admission pump, binding write-back), `NoteSurface` (per-pass composition), `ChunkView` (one chunk symbol) | `SurfaceState` per `Note` identity; views per pass |
| `Input/` | Platform hosts: macOS scroll/magnify, iOS two-finger pan and pinch | SwiftUI representable |

Data flow:

```text
app inputs change ──▶ Note.body ──▶ ContentIndex.sync                 O(N) plain values
                                    SurfaceInputHost(content: NoteSurface)
viewport event / admission tick ──▶ NoteSurface.body (inside the host)
     grid query (leave band)            O(cells + band)
     Residency.update                   O(band), ≤ admissionsPerPass new contents
     ChunkPlan (ready, by data order)   O(R log R)
     RenderSnapshot (visible chunks, placeholders)
     Canvas(renderer: NoteRenderer.makeRenderer(snapshot:)) {
         ForEach(chunks) { ChunkView(...).tag(chunk.key) }   // Equatable: unchanged chunks are skipped
     }
```

## Why chunk symbols

`GraphicsContext.resolveSymbol(id:)` scans the whole symbol list and compares
tags on every call (Time Profiler, package SPEC 12.3). With one symbol per
content, a pass costs O(visible × ready); at 20k dense contents this was 29 ms
per pan pass. Grouping ready contents into chunk symbols by data position
makes the scan O(visible chunks × chunks) and keeps the drawing order equal to
data order.

## Invariants

- I-1: Viewport changes never call `ContentIndex.sync` and never re-run the
  bodies of already admitted contents; only newly admitted contents are
  evaluated.
- I-2: Resident set ⊆ contents intersecting the leave band; every content
  intersecting the enter band is resident. Enter band ⊆ leave band (hysteresis).
- I-3: Ready set ⊆ resident set. At most `admissionsPerPass` contents become
  ready per pass, visible before non-visible, nearest to the visible center
  first. A content stays ready while resident.
- I-4: While resident contents are not ready, the surface requests further
  passes; with none pending no extra passes are requested.
- I-5: The renderer reads only its `RenderSnapshot` value. It draws, in world
  space under the viewport transform, placeholders of visible non-ready
  contents and then visible chunk symbols in ascending key order. A chunk whose
  symbol cannot be resolved in that pass is drawn as placeholders of its
  contents.
- I-6: A content whose ID duplicates an earlier element, or whose frame is not
  finite with a positive size (read from `size`, not the standardized
  `width`/`height`), is excluded from the index and reported once per sync.
- I-7: Spatial grid queries return exactly the positions whose frames intersect
  the query rectangle (differential-tested against a linear scan).
- I-8: Chunk `k` holds the ready contents at positions in
  `[k·contentsPerChunk, (k+1)·contentsPerChunk)`; admitting or changing one
  content changes only its own chunk value.

## Configuration values

Defaults follow the benchmark rule. Reference: this Mac, macOS 27.2, Swift
6.4.1, release, `NoteCoreBenchmark`, 20k dense contents (about 675 visible),
continuous 10 pt pans. Budget: p95 pan pass ≤ 8.3 ms (120 Hz).

| Value | Default | Rule and evidence |
|---|---|---|
| `contentsPerChunk` | 32 | Lowest pan p95 among 16/32/64/128/256 (4.99 ms; 16: 5.01, 64: 7.44, 128: 6.45, 256: 7.73) |
| `admissionsPerPass` | 16 | Largest of 4/8/16/32 with pan p95 within budget (16: 7.60 ms; 32: 10.44 ms). Drains a 1,190-content band in about 1.1 s |
| `enterMargin` / `leaveMargin` | 0.5 / 1.5 screens | Band size had little effect on pan cost once symbols were chunked; kept from the first measurement |
| `gridCellSize` | 512 | Band query at 20k: 0.04 ms; not a bottleneck |
| `zoomLimits` | 0.1...4 | A tenth to four times: far enough to overview, near enough to edit |

Changing a default requires re-running the `NoteCoreBenchmark` tests (`chunks`,
`admissions`, `margins`, `density`).

`NoteCoreBenchmark` is a window-hosted test suite
(`Tests/NoteCoreTests/NoteCoreBenchmarkTests.swift`), run with
`NOTE_BENCHMARK=1 env -u TOOLCHAINS swift test -c release --filter NoteCoreBenchmark`.
Measurements dated before 2026-11-29 ran the same scenarios as an executable target;
`NoteCoreBenchmark --x` in them names the test `x`.

## Measured results (2026-11-27, default configuration)

Real input path: synthesized pixel scroll-wheel events sent to the window.

| Path | 1k | 5k | 20k dense (two runs) |
|---|---|---|---|
| P1 pan 10 pt, median / p95 | 0.54 / 1.97 ms | 4.16 / 6.68 ms | 6.2–9.7 / 7.9–11.9 ms |
| Content bodies per pan pass (max) | 5 | 16 | 16 (new admissions only) |
| P4 app moves one content, median | 1.4 ms | 7.2 ms | 15.7–16.5 ms |
| P6 first pass | 9.8 ms | 5.0 ms | 4.6–13.3 ms |

20k at half and a third of the density: pan p95 4.1 ms and 2.5 ms.

Not met yet: 20k dense p95 exceeded 8.3 ms in one of two runs (run-to-run
variation about 1.5x). P4 re-evaluates every ready chunk because any app data
change advances `indexRevision`; reducing it to the changed chunks needs a
per-content change signal and is open.

## Failure handling

- Duplicate IDs and invalid frames: excluded and reported (I-6), never drawn as
  if valid.
- Zoom from input is clamped to `zoomLimits`; a non-finite or non-positive
  factor is ignored. An invalid viewport from the binding is not adopted and is
  reported as `NoteIssue.invalidViewport`.
- A ready content missing from the index is an internal invariant violation and
  stops with `preconditionFailure`.

## Verification

| Contract | Evidence |
|---|---|
| I-2, I-3, I-4 | `ResidencyTests` |
| I-6, I-7 | `ContentIndexTests`, `SpatialGridTests` (differential) |
| I-8 | `ChunkPlanTests` |
| Issue delivery, invalid viewport | `NoteIssueDeliveryTests` (real `Note` in an `NSWindow`) |
| Viewport math, clamping | `ViewportTests` |
| I-1, I-5, P1, P4, P6, binding write-back | `NoteCoreBenchmark` (macOS, real scroll events) |
| iOS | `xcodebuild` build for iOS Simulator; runtime checked on an iPad in Stage 3g (2026-11-29) |
| Zoom by magnify | Unit-tested math only; no synthesized magnify event yet |

---

# NoteCore — Stage 2 Contract (Selection and Editing Interactions)

Status: contract for implementation (2026-11-27). Covers package R-SEL-1/2,
R-EDIT-1/2, R-EVT-1/2/3, R-UNDO-1/2, NF-PERF-4, paths P2, P3, P5 and AC-9.
Z-order (R-EDIT-3), editing mode (R-EDIT-4), delete (R-EDIT-5), groups and
snapping are stage 2b. The state machine below is model-checked in
[Verification/Interaction](../../Verification/Interaction/Interaction.tla)
before implementation.

## Public contract (additions)

```swift
Note(data, frame: \.frame, selection: $selection, viewport: $viewport) { ... }
    .onNoteEdit { (edit: NoteEdit<ID>) in ... }              // one per committed operation
    .onNoteInteraction { (event: NoteInteractionEvent<ID>) in ... }  // began / ended
    .noteResizeRule { element in NoteResizeRule(...) }       // per-content opt-out and size limits
```

- `NoteEdit<ID>` is `.move([NoteFrameChange<ID>])` or `.resize([NoteFrameChange<ID>])`;
  each change carries `id`, `before` and `after` frames. NoteCore never writes the
  app's data and registers no undo. The app applies `after` (or not) and may
  register undo by applying `before`.
- Selection is the app's `Binding<Set<ID>>`. NoteCore writes it on tap and at the
  end of a rectangle selection, never per frame.

## Interaction state machine

At most one pointer interaction is active: `idle`, `drag`, `resize`, `rect`.
Viewport input (scroll, magnify) is independent and does not change this state.

| From | Event | Condition | To | Effects |
|---|---|---|---|---|
| idle | press on content `c` | additive (Command) | idle | toggle `c` in selection (written) |
| idle | press on content `c` | not additive | drag | if `c` ∉ selection, selection := {c} (written); moving := selection ∩ present; start := their frames |
| idle | press on resize handle of `c` | selection = {c}, rule allows | resize | start := frame of `c` |
| idle | press on empty space | — | rect | remember `additive`; preview := {} |
| drag | pointer moves | — | drag | override frames := start + translation |
| resize | pointer moves | — | resize | override size := clamp(start size + translation, rule limits) |
| rect | pointer moves | — | rect | preview := contents intersecting the rectangle; highlight (additive ? selection : {}) ∪ preview |
| drag / resize | release | some override differs from start | idle | emit exactly one edit with before = start, after = override; clear overrides |
| drag / resize | release | no change | idle | no edit; clear overrides |
| rect | release | — | idle | selection := additive ? current selection ∪ (preview ∩ present) : preview ∩ present (written once). Uses the selection current at release, so app changes made during the rectangle are kept (TLC counterexample to a press-time snapshot, see Verification/Interaction/README.md) |
| any active | cancel (Escape, gesture cancelled, view disappears) | — | idle | no edit, no selection write from rect; clear overrides |
| drag | app removes or changes the frame of a moving content | others remain | drag | drop it from moving and from overrides |
| drag / resize | app removes or changes every content of the interaction | — | idle | cancel |

## Invariants (model-checked)

- S-1: At most one pointer interaction is active.
- S-2: Edits are emitted only by the release transitions of drag and resize;
  at most one per operation; never during an interaction (NF-PERF-4).
- S-3: An edit is never empty, and every change has `before ≠ after`.
- S-4: Every change's `before` equals the app's frame at emission time, so
  applying `before` after `after` restores the previous display (R-UNDO-2).
- S-5: Cancel emits no edit and leaves the selection as it was before the rect
  interaction.
- S-6: NoteCore writes only present IDs into the selection.
- S-7: While idle there are no override frames; the display equals app data.
- S-8: Resize results stay within the content's rule limits.

## Rendering during interactions (P2)

Moving contents are drawn as one separate drag-layer symbol laid out at their
start frames and translated by the renderer, so a drag frame does not change
any chunk or re-run any content body. A resized content is drawn as its own
symbol at the override size, its descendants above it at their frames; only its
body is re-laid out per frame. Selection
outlines, resize handles and the rectangle are drawn by the renderer from the
snapshot.

## Stage 2 verification (2026-11-27)

| Contract | Evidence |
|---|---|
| S-1..S-8 (model) | TLC, [Verification/Interaction/README.md](../../Verification/Interaction/README.md): exhaustive within bounds, 1,226,960 states, no violation; 3 of 4 mutants rejected (the 4th is equivalent) |
| Transitions and S-1..S-8 (Swift) | `InteractionMachineTests` (13 tests, including the TLC counterexample scenario) |
| Resize geometry | `ResizeHandleTests` |
| Real `Note`, synthesized mouse events | `NoteInteractionIntegrationTests`: click selects, drag emits one move edit with exact frames, handle resizes, rectangle selects, click on empty clears |
| P2, P3 | `DragBenchmarkTests` (`NOTE_BENCHMARK=1 swift test -c release --filter DragBenchmark`) |

Measured (release, 20k dense = about 675 visible):

| | 1k | 5k | 20k dense |
|---|---|---|---|
| Drag frame median / p95, 1 content | 0.74 / 1.75 ms | 4.05 / 4.88 ms | 4.91 / 6.52 ms |
| Drag frame median / p95, 40 contents | 0.73 / 2.05 ms | 3.60 / 5.38 ms | 9.56 / 15.04 ms |
| Content bodies evaluated per drag frame | 0 | 0 | 0 |
| Commit including the app applying the edit, 1 / 40 contents | 2.6 / 5.0 ms | 10.0 / 14.5 ms | 21.0 / 51.3 ms |

Not met: P3 requires framework work O(M) at commit. Applying the edit changes the
app's data, so `ContentIndex.sync` runs (O(N)) and every ready chunk is
re-evaluated because `indexRevision` advanced. This is the same open gap as P4.

Test environment notes:
- Synthesized clicks reach the surface only when its hosting view accepts first
  mouse, because the test process is not the active app. `SurfaceHostingTesting`
  turns that on for tests; production keeps AppKit's default (first click on an
  inactive window only activates it), as macOS apps do.
- A test running on the main actor must wait with `await Task.sleep`, not a nested
  `RunLoop.run`, or the admission pump (`.task`) cannot run.

Not verified: real HID input in an active app, iOS runtime, and the gesture
cancellation path (no synthesized cancel).

---

# NoteCore — Stage 2c Contract (Text and Editing Mode)

Status: contract for implementation (2026-11-27). Covers package R-EDIT-4,
R-INPUT-4 and the Keynote-like ability to place and type text.

Canvas symbols are drawings and accept no input, so typing needs the real view.
While a content is being edited, NoteCore mounts that one content's real SwiftUI
view above the Canvas at its screen frame and does not draw it in the Canvas.

## Public contract (additions)

```swift
Note(data, frame: \.frame, selection: $selection, editing: $editing) { element in
    NoteTextBox(text: binding(for: element))        // or any view reading \.isNoteEditing
}
.noteEditable { element in element.kind == .text }  // default: no content is editable
.onNoteDoubleClick { target in ... }                // .content(ID) or .empty(world point)
```

- `editing` is the app's `Binding<ID?>`. NoteCore writes it when a double click
  starts editing an editable content and when editing ends (Escape, or a press
  anywhere on the surface outside the edited content).
- The edited content's view sees `\.isNoteEditing == true` and receives input.
  `NoteTextBox` shows `Text` normally and a focused `TextEditor` while edited.
- `onNoteDoubleClick` reports every double click with its target, so the app can
  create a text content at an empty point and set `editing` to it. (Superseded by
  Stage 3d T-1: `onNoteTap` with count 2; the declaration form by Stage 3a.)
- NoteCore never writes text; the app's binding does.

## Transitions (added to the Stage 2 machine)

| From | Event | Condition | Effects |
|---|---|---|---|
| idle | double click on content `c` | `c` editable | editing := c; selection := {c}; report `.content(c)` |
| idle | double click on content `c` | not editable | report `.content(c)` |
| idle | double click on empty space | — | report `.empty(point)` |
| any press | press on the surface | editing ≠ nil | editing := nil first, then the press as before |
| editing | Escape | — | editing := nil |
| drag / resize | the app sets editing to a content of the interaction | — | it leaves the interaction (cancel if nothing remains) |

The edited content cannot be pressed through the Canvas: its live view is on top.

## Invariants (model-checked)

- E-1: The edited content is never part of an active drag or resize.
- E-2: NoteCore writes `editing` only to nil or to a present, editable content.
- E-3: Every NoteCore press ends editing before acting.

## Out of scope in 2c

Growing a text box to fit its text while typing, text styling controls, and
keyboard-only creation of text are left to the app or later stages.

## Stage 2c verification (2026-11-27)

| Contract | Evidence |
|---|---|
| E-1..E-3 (model) | TLC: 2,406,992 states, no violation; 3 of 3 editing mutants rejected ([README](../../Verification/Interaction/README.md)) |
| Editing transitions (Swift) | `InteractionMachineTests` (4 editing tests) |
| Double click edits text, typing reaches the app, a press outside ends editing, focus leaves the editor | `NoteTextIntegrationTests` (real `Note`, synthesized events) |
| Non-editable double click, empty double click with its world point | `NoteTextIntegrationTests` |

Implementation findings:
- The second click of a double click is also a press of the pointer gesture, and
  SwiftUI may end the double-click gesture first. A press that has not moved is
  released before the double click is handled, so the order does not matter.
- After editing ends SwiftUI can keep the removed text field in the hierarchy
  (alpha 0) with its field editor still first responder, so typing would still
  reach it. The host resigns focus inside itself when editing ends
  (`SurfaceHostingView.setEditing`; `endEditing(true)` on iOS).
- Additive selection reads the modifiers of the triggering event
  (`NSApp.currentEvent`), not the keyboard state when the callback runs.

Measured typing into an edited `NoteTextBox` (release, `NoteCoreBenchmark
--typing`, about 675 contents visible at 5k and 20k, admissions drained first):

| Keystroke median / p95 | 1k | 5k | 20k dense |
|---|---|---|---|
| App data as a value array | 3.7 / 4.4 ms | 13.6 / 14.5 ms | 34.3 / 41.4 ms |
| App data as `@Observable` elements | 1.6 / 4.9 ms | 3.9 / 10.3 ms | 5.1 / 13.2 ms |

With `@Observable` elements a keystroke changes one object, not the array, so
`Note` is not re-created and no chunk is re-rendered; the median meets the
8.3 ms budget at every size and p95 does not at 5k and 20k. With a value
array every keystroke re-creates `Note` (P4): `ContentIndex.sync` is O(N) and
every ready chunk is re-evaluated. Recommendation for large notes: give the
note `@Observable` elements.

Measurement correction: earlier typing numbers in this section, and the typing
comparison used to reject a per-element version scheme for `Equatable`
elements, were taken while admissions were still running (the drain counted
only `CardView` bodies). They are void. The version scheme was reverted for
its correctness caveat (state captured outside the element would not refresh
content); its speed effect for value arrays is unmeasured.

`NoteTextBox` displays through a value-only `Equatable` view, which cut its body
re-evaluations to 0.2% of samples in the value-array profile.

---

# NoteCore — Stage 2b Contract (Z-order and Delete)

Status: contract for implementation (2026-11-27). Covers package R-EDIT-3 and
R-EDIT-5.

## Z-order

- Z-order is the app's data order: later elements are drawn above earlier ones
  and win hit testing. Bring-to-front and send-to-back are reorderings of the
  app's data; NoteCore needs no operation for them.
- Contents being dragged or resized are drawn above all others until the
  operation ends, then return to their data-order position. A resized container's
  descendants are drawn with it, above it in data order, so a container never covers
  its members while it is resized (as a dragged container moves with them).
- Z-1: A collection may declare contents behind the connectors
  (`NoteContents.behindConnectors`; none by default). The drawing order is then: contents
  behind the connectors, connectors, the other contents, each kind of content in data
  order. So a connector shows over a container or an area it crosses, and an undeclared
  content is in front of every declared one whatever the data order. With none declared
  the order is the data order above.
- Z-2: Hit testing follows Z-1: an undeclared content, then a connector, then a declared
  content. G-5 applies among the contents of one kind. Connection handles and start areas
  (Stage 3e CN-2) keep their priority.
- Z-3: While a declared content is dragged or resized, it is drawn above all resting
  contents as any other, then the connectors with an end among the contents the operation
  draws, then its undeclared contents: what the operation lifts never covers its own
  connectors. An operation on undeclared contents only lifts no connector.
- Z-4: A content drawn by a live view (edited or live, Stage 2j) is above the connectors
  while it is, declared or not: live views are above the Canvas.

## Delete

| From | Event | Condition | Effects |
|---|---|---|---|
| idle | Delete or Forward Delete key on the surface | editing = nil, selection ∩ present ≠ {} | emit `.delete(ids)` with selection ∩ present in data order |
| editing / any active interaction | Delete key | — | no edit (the key belongs to the editor or the interaction) |

- NoteCore never removes contents or writes the selection on delete. The app
  removes the contents (after a confirmation if it wants one), or does nothing
  to decline.

## Invariants (model-checked)

- D-1: Delete edits are emitted only while idle and not editing.
- D-2: A delete edit's IDs are non-empty and present at emission.
- S-2 is restated: every appended edit is either a release of drag or resize,
  or D-1's delete.

## Stage 2b verification (2026-11-27)

| Contract | Evidence |
|---|---|
| D-1, D-2 (model) | TLC: 3,951,360 states, no violation; 3 of 3 delete mutants rejected |
| Delete transitions (Swift) | `InteractionMachineTests` (2 delete tests) |
| Click then Delete emits one delete edit | `NoteInteractionIntegrationTests.deleteKey` (real key event) |
| Delete while editing edits the text, not the contents | `NoteTextIntegrationTests.deleteWhileEditing` |
| Z-1 drawing order | `ChunkPlanTests.behindConnectors`, `NoteDocumentTests.behindConnectors` (pixels) |
| Z-2 hit order | `ContentIndexTests.behindConnectors`, `NoteConnectorIntegrationTests.connectorOverContainer` (real presses) |
| Z-3 lifted connectors | `NoteConnectorIntegrationTests.draggedContainerKeepsConnectors` (pixels during a drag and a resize) |
| Z-order is data order for hit testing; reordering the data changes it | `NoteInteractionIntegrationTests.zOrderIsDataOrder`, `ContentIndexTests.topmost`, `ChunkPlanTests.grouping` |

A click on the surface makes the macOS host the first responder so the Delete
key reaches it; the live editor is a subview and keeps its own clicks. On iOS the
host becomes first responder on a press (Stage 3g G-1, G-2; checked on an iPad).

## Paste (2026-12-08)

The surface answers the platform's paste action (`paste:`: Command-V, and Edit › Paste
on macOS) from the responder chain, as it answers Delete. What is pasted is the app's:
NoteCore does not read the pasteboard and creates no content.

| From | Event | Condition | Effects |
|---|---|---|---|
| idle | the paste action reaches the surface | editing = nil, not read-only, the app gave `onNotePaste` and its `canPaste` is true | call the app's `perform` once |
| idle | the platform asks whether paste is possible (menu validation, `canPerformAction`) | same | answer true; otherwise false, so Edit › Paste is disabled and the action goes on up the chain |
| editing / any active interaction | the paste action | — | not taken: the editor (first responder while editing) pastes into its text |

- P-1: `perform` is called only while idle, not editing and not read-only, and only after
  `canPaste` answered true for that action.
- P-2: NoteCore emits no edit and writes no selection for a paste.
- On macOS the paste action is taken by the plain responder after the hosting view in the
  chain (`SurfaceResponder`, which also ends editing on an unhandled Escape), not by the
  hosting view: NSHostingView validates the menu items it is the target of and disabled Edit ›
  Paste, so Command-V did nothing in an app (found 2026-12-08, the first version answered on
  the hosting view; its test called the action directly and missed the menu).
- P-3: `perform` is given the world point the person asked to paste at: the point of the
  long press that opened the menu (below), nil for a paste with no place (Command-V, Edit ›
  Paste). The app decides where a paste with no place goes.

### The long-press menu (iOS, 2026-12-08)

An iPad without a hardware keyboard has no Command-V and no Edit menu, so a long press on
empty space opens the system edit menu with Paste. Paste is the system's own command, sent
up the responder chain to the surface (`paste:`), so the app reads the pasteboard inside the
system's paste action as with Command-V.

| From | Event | Condition | Effects |
|---|---|---|---|
| rect (a press on empty space, one finger, not moved beyond UIKit's allowable movement) | held for the long-press duration | not editing, not read-only, no input extension claims the input, no viewport gesture, the app gave `onNotePaste` and its `canPaste` is true | the rectangle is cancelled (no selection written, `ended(committed: false)`); the release of that press is no tap; on release the edit menu opens at the press with the system's Paste only, the surface first responder |
| rect | held | any condition false | nothing: the rectangle goes on |
| (menu) | Paste chosen | `canPaste` (P-1) | `perform` with the press's world point (P-3) |
| (menu) | dismissed, or any new press | — | the press's point is forgotten: a later paste has no place |

- P-4: The long press is the fingers' only (`UITouch.TouchType.direct`): a Pencil held still
  is the app's (ink), and a press on content, a connector, a port or a handle is not a
  press on empty space, so a hold there moves or connects as before.

| Contract | Evidence |
|---|---|
| A paste after a click calls `perform` once and emits no edit; Edit › Paste targeting the surface is enabled and Command-V, its key equivalent, pastes once; with `canPaste` false the surface answers no paste, so Edit › Paste finds no target (macOS, the responder chain of a real window and a real menu) | `NoteInteractionIntegrationTests.pasteAction` (red before the fix below) |
| While a text is edited the text view is the paste target and `perform` is not called | `NoteTextIntegrationTests.pasteWhileEditing` |
| iOS answers `canPerformAction(paste:)` and calls `perform` by the same rule | `NoteIOSInputTests.pasteAction` (simulator, real `Note` in a window; the action is called directly, as UIKit offers no key synthesis) |
| A held press on empty space cancels the rectangle without a selection and marks its release no tap; on content, read-only, with the input claimed or nothing to paste it does nothing; P-3 points | `PasteMenuPressTests` (the surface state with its machine; platform-free) |
| The pointer gesture acts on nothing more after the menu opened and reports no tap on release | `NoteSurface.pointerGesture` (read; no touch synthesis on iOS) |
| The long-press recognizer is fingers only and recognizes with the surface's others; the menu keeps the system's Paste only; a menu paste gives the press's point, a later one none | `NoteIOSInputTests.menuPress` (simulator; UIKit offers no touch synthesis, so the recognizer's handler is called with its states) |
| The system's Paste in the edit menu shows no paste prompt | not verified (no device run) |

## Holding Empty Space (2026-12-16)

An app can take a hold on empty space (`onNoteHold`), for example to open its own menu at the
place: a finger's long press on iOS (the press of the long-press menu, P-4), and on either platform a
secondary click (a right click, a two-finger click) or a left click held still. The note
decides what empty space is and reports the hold as it goes, in the note's own space (points
from its top left) and in the world; what opens and what is chosen are the app's. Without
`onNoteHold` nothing here changes: a long press opens the paste menu as above, a secondary
click does nothing, a held click is a rectangle.

| From | Event | Condition | Effects |
|---|---|---|---|
| rect (a press on empty space, the finger or the pointer not moved beyond `SurfaceHostView.menuSlop`) | held for the hold duration (`NoteHold.duration`, 0.35 s, on iOS and macOS; 2026-12-16, shorter than UIKit's 0.5 s: "長押し時間が少し長いな"; the paste and copy menus keep UIKit's when the app takes no holds) | the app gave `onNoteHold`; not editing, not read-only, no input extension claims the input, no viewport gesture | the rectangle is cancelled (no selection written, `ended(committed: false)`); the press is no tap and acts on nothing more; `began` with the press's point. The paste menu does not open |
| idle (iOS) | a finger or primary pointer held for the same duration before the surface receives its first drag update | a pending touch began on empty space (same hit test as a secondary press), content interaction enabled, same hold conditions as above | report a press hold at the original touch location. Ignore delayed drag and tap events for this touch even after release or cancellation. The next touch acts normally |
| idle (macOS and iOS) | a secondary mouse down | the same conditions; no port, start area, content or connector under the point | `began` with its point; no context menu |
| holding | the finger or the pointer moves (the left or the secondary button held) | — | `moved` with its point |
| holding | it is released | — | `ended` with its point |
| holding | the long press is cancelled | — | `cancelled` |
| rect, idle | any condition false | — | nothing: the press goes on as before |

- H-1: One hold reports `began` once, then any number of `moved`, then `ended` or
  `cancelled` once; nothing is reported outside a hold.
- H-2: A hold writes no selection and emits no edit; it is the app's.
- H-3: Each phase says what began the hold (`source`): a press held still (a long press, a
  held click) or a secondary click. The input kind (`isPointer`) stays fixed until termination.
- On iPad the press observer forwards indirect pointer input only to opted-in notes.
  A single unmodified primary press waits 0.35 s at the original point. Release, movement
  over 10 pt, cancellation or reset before recognition leaves the regular gesture alone.
  Secondary down requests a hold immediately. A consumed press cannot become a surface tap.
  Direct touch and Pencil retain their own recognizers.

| Contract | Evidence |
|---|---|
| A held press on empty space begins a hold that cancels its rectangle without a selection; its moves and release are reported in order with world points; no hold on content, read-only, while editing or with the input claimed; without `onNoteHold` the paste menu is as before; a secondary press begins one only on empty space | `NoteHoldTests` (the surface state; platform-free) |
| A secondary click on empty space reports `began` and its release `ended`, on a content nothing; a left click held still past the hold duration reports a hold and no tap, one released at once is a tap (macOS, a real window) | `NoteInteractionIntegrationTests.secondaryClickHold`, `heldClickHold` |
| iPad primary and secondary pointer phases, slop, cancellation, item exclusion and input identity | `NoteIOSInputTests`, `Verification/Interaction/PointerHold.tla` |
| UIKit recognizes the hold before the first drag update, including cancellation, the next press and a press on content | `NoteIOSInputTests.holdBeforeDrag` and `Verification/Interaction/HoldOrdering.tla` (event ordering) |
| The long press reports the hold's phases on iOS | `NoteIOSInputTests.hold` (simulator; the recognizer's handler is called with its states) |

## Copy (2026-12-08)

The surface answers the platform's copy, cut and duplicate actions (`copy:`, `cut:`:
Command-C, Command-X, Edit › Copy and Cut; `duplicate:`, which the app's own Duplicate item
or Command-D sends; on iOS also the system's commands of a held press's menu). What is copied
and how is the app's (`onNoteCopy(canCopy:copy:duplicate:)`): NoteCore reads and writes no
pasteboard. NoteCore decides when the actions are the note's, what they act on, and removes
what a cut copied.

| From | Event | Condition | Effects |
|---|---|---|---|
| idle (a content may be edited) | the copy action reaches the surface | the app gave `onNoteCopy`, the selection has present contents or connectors (C-2) and `canCopy` is true for them | call `copy` once with them |
| idle | the cut action | same, and not read-only | call `copy`; when it returns true, end the editing of one of them and emit one `.delete` of them (C-4); when false, nothing |
| idle | the duplicate action | same, not read-only, and the app gave `duplicate` | call `duplicate` once with them; no edit |
| idle | the platform asks whether an action is possible (menu validation, `canPerformAction`) | the condition of that action | answer true; otherwise false, so the item is disabled and the action goes on up the chain |
| any active interaction | an action | — | not taken |

- C-1: The actions are the note's only while it is idle. While a content is edited they reach
  the note only when nothing inside it took them, and the surface answers them only while it
  is the first responder itself: a text view being typed in is before it in the chain, and an
  action that text view does not take (`duplicate:` on macOS; on iOS a copy with nothing
  selected) must not pass on to the note. A table whose cell text is not being typed (Stage 3o, the
  headers shown) leaves the keys to the surface, so its card is copied (2026-12-08, on the
  person's word).
- C-2: They act on the selected present contents and connectors as Delete takes them
  (`NoteDeletion`): a content with its descendants, the connectors attached, in data order;
  pinned contents are left out.
- C-3: Copy works on a read-only note; cut and duplicate do not.
- C-4: A cut is the app's copy and then, only when it copied, the note's deletion of the same
  IDs in one `.delete` edit, as Delete makes; editing of one of them ends first.
- C-5: Duplicate calls the app only; NoteCore emits no edit and writes no selection.

### The long-press menu on a content (iOS)

| From | Event | Condition | Effects |
|---|---|---|---|
| drag (a finger pressed a content, which the press selected) | held for the long-press duration within its allowable movement | the input not claimed, no viewport gesture, the copy action is the note's for the selection (C-1, C-2) | the release of that press is no tap; the press goes on (a move moves the content) |
| (held) | released within 10 points of the hold | copy is still possible | the edit menu opens at the hold with the system's Cut, Copy and Duplicate the surface can perform; the surface first responder |
| (held) | moved farther than 10 points | — | no menu: it is a drag |

- C-6: A held press on empty space opens the paste menu (SPEC, Paste); on a content, the
  selection's menu. A Pencil held still is the app's (P-4).

| Contract | Evidence |
|---|---|
| C-1..C-5 on the state: idle, editing, read-only, a refused copy, the cut's edit | `CopyActionTests` (platform-free) |
| Edit › Copy, Cut and a `duplicate:` item targeting the surface are enabled and their key equivalents act once; with nothing copyable they find no target (macOS, the responder chain of a real window and a real menu) | `NoteInteractionIntegrationTests.copyActions` |
| iOS answers `canPerformAction` for copy, cut and duplicate by the same rule, only as first responder; Command-D is a key command while nothing is edited | `NoteIOSInputTests.copyActions` (simulator; the actions are called directly) |
| A held press on a content returns `.selection` and marks its release no tap without cancelling the press; the host opens the content's menu on release within 10 points, not after a move; the menu keeps Cut, Copy and Duplicate | `CopyActionTests.held`, `NoteIOSInputTests.selectionMenu` (simulator; the recognizer's handler is called with its states) |
| While a table cell's text is typed, Copy is the text view's and Duplicate reaches no one; with the headers only, Copy and Duplicate act on the table card (macOS, a real window) | `NoteTableIntegrationTests.cellEditing` |
| The system's Duplicate appears in a content's edit menu on a device | not verified (no device run) |

---

# NoteCore — Stage 2d Contract (Text Sizing)

Status: contract for implementation (2026-11-27). Text needs both behaviors
Keynote has: text laid out inside a fixed box, and a box that follows its text.

## Public contract (additions)

```swift
NoteTextBox(text: $text, sizing: .fixed)      // frame fixed; text wraps at its width and is clipped
NoteTextBox(text: $text, sizing: .fitHeight)  // width fixed; height follows the wrapped text
NoteTextBox(text: $text, sizing: .fitSize)    // width and height follow the text (no wrapping)

@Environment(\.noteFitContent) var fit        // any content view can request its size
fit(CGSize(width: w, height: h))
```

- A fitting content reports the size its content needs, measured where it is
  drawn (a Canvas symbol or the live editor; `onGeometryChange` works in both,
  verified by a probe).
- NoteCore never writes the frame. It emits `NoteEdit.autoResize(change)` with
  `before` = the app's frame and `after` = the same origin with the reported
  size. The app applies it (or not) and may coalesce it with text undo.

## Rules

- A report equal to the app's size (within 0.5 pt) emits nothing.
- The same (app frame, reported size) pair is emitted at most once, so an app
  that declines an auto-resize is not asked again until something changes.
- No auto-resize is emitted for a content that is part of an active drag or
  resize; it is re-measured after the operation commits.

## Invariants (model-checked)

- F-1: An auto-resize names a present content that is not part of an active
  drag or resize, and its `before` is the app's current size.
- F-2: An auto-resize is never empty (`before ≠ after`).
- S-2 is restated again: appended edits are releases of drag or resize,
  deletes (D-1), or auto-resizes satisfying F-1.

## Stage 2d verification (2026-11-27)

| Contract | Evidence |
|---|---|
| F-1, F-2 (model) | TLC: 4,844,160 states, no violation; 2 of 2 auto-fit mutants rejected |
| Fit decision rules (tolerance, once per frame and size, not during drag) | `FitTests` (5 tests) |
| `.fixed` keeps its frame; `.fitHeight` keeps width and takes the wrapped height; `.fitSize` takes one line; applied requests are not repeated | `NoteTextSizingIntegrationTests.modes` (real `Note`) |
| Typing a new line into a `.fitHeight` box grows it, width unchanged | `NoteTextSizingIntegrationTests.typingGrows` |

Findings:
- `onGeometryChange` reports sizes inside Canvas symbols (probe), so a content
  is measured where it is drawn, whether a chunk symbol or the live editor.
- Wrapped text can be narrower than the width it wraps at; `.fitHeight`
  measures at the full proposed width so the box keeps its width (found by
  `NoteTextSizingIntegrationTests`).

Limits: a content is measured only once it is admitted (near the visible
region); a resize of a `.fitHeight` box changes its width with the resize rule
and its height follows by a later auto-resize, so the app sees two edits.

## Text layout with TextKit 2 (2026-11-27)

Supersedes the measurement notes of Stage 2d: text is no longer laid out with
SwiftUI `Text` anywhere.

Problem found by `NoteTextFontTests` (8 fonts: system 13 and 24, serif 18,
monospaced 15, Helvetica Neue 20, bold 16, `.title`, `.caption`; two lines with
descenders): SwiftUI `Text` and TextKit 2 choose different line heights for
many fonts. Measured on two lines, fit height (Text) vs TextKit 2 used height:
serif 44 / 42, monospaced 38 / 36, bold 38 / 36, Helvetica Neue 46 / 47.12, and
the display's second line was up to 1 pt off the editor's. Forcing one exact
line height on both (`.lineHeight(.exact)` and paragraph min/max line height)
fixed every font except text styles: TextKit 2 still adds the font's leading
between lines for system UI fonts such as `.caption` (leading 1.223) even with
`usesFontLeading = false`, which an offscreen probe reproduced.

Design now: `NoteTextLayout` lays text out with TextKit 2 (`NSTextContentStorage`
+ `NSTextLayoutManager`, `lineFragmentPadding` 0, `usesFontLeading` false, as
NSTextLayoutManager.h advises for UI text). The display draws its layout
fragments into a `Canvas` (works inside Canvas symbols, verified by a probe),
the fit request uses its `usageBoundsForTextContainer`, and the live editor is an
`NSTextView` / `UITextView` created with `init(usingTextLayoutManager: true)` and
the same settings. While typing, the macOS editor requests its fit from its own
`usageBoundsForTextContainer` (Apple documents that property as the one views observe
to trigger a resize). The iOS editor measures the typed text with a separate
`NoteTextLayout` of the same font, alignment and width: a non-scrolling `UITextView`
sets its container to its own height, so its own layout holds only the lines that fit
the old height. It also keeps its container unbounded in height (`layoutSubviews`), so
the last line of a fitting box, a fraction of a point taller than the pixel-rounded
height, is laid out; the view's bounds clip a fixed box's overflow and it does not scroll. Return inserts a line break (a vertical
`TextField` submits on macOS; `TextEditor` keeps 5 pt padding).

Verified (`NoteTextFontTests`, `NoteTextLineBreakTests`):

| | Result |
|---|---|
| Display vs editor glyph bounds, 8 fonts | within 0.5 pt (one Retina pixel) on every edge |
| Fit height vs editor's TextKit 2 used height, 8 fonts | equal (`.caption` 26.0 / 26.0, `.title` 51.91 / 51.91) |
| Editor uses TextKit 2 before and after drawing | `textLayoutManager != nil` |
| Font size change 13 → 26 pt on a fitHeight box | height 32 → 60, equal to the editor's layout |
| Return in `.fixed`, `.fitHeight`, `.fitSize` | inserts a line break; fitting boxes grow to two lines |
| iOS: typing into a `.fitHeight` box in a note (`NoteIOSTextEditorSizingTests`) | the box grows with each wrapped line; the editor's own lines fill its bounds, the last line is laid out; no layout pending once idle. Fails with the unbounded container removed |
| iOS: typing past the bottom of a `.fixed` box | frame unchanged, content offset zero (no scroll to the caret) |
| `.autocorrectionDisabled()` around a text box or editor | correction and spell checking off (iOS: `autocorrectionType`, `spellCheckingType` `.no`; macOS: continuous spell checking, correction and replacement off); without it the platform defaults stay |

`NoteFitAction` is `Equatable` by (note, content), so rebuilding a content's view
does not invalidate a display whose text did not change. Typing (release,
`NoteCoreBenchmark --typing`):

| Keystroke median / p95 | 1k | 5k | 20k dense |
|---|---|---|---|
| `@Observable` elements | 2.7 / 4.0 ms | 6.8 / 9.0 ms | 7.7 / 12.9 ms |
| Value array | 7.4 / 10.4 ms | 27.9 / 33.3 ms | 46.2 / 48.4 ms |

The value-array path regressed against the `Text` display (13.6 ms at 5k): every
keystroke still updates every ready content (P4), and the display now carries
more dynamic properties. Time Profiler shows TextKit 2 layout itself at 0.8%.

---

# NoteCore — Stage 2e Contract (Tables)

Status: contract for implementation (2026-11-27). Keynote-like tables as note
contents.

## Public contract (additions)

```swift
public struct NoteTableContent: Sendable, Hashable, Codable  // app-owned value
    columnWidths: [CGFloat], minimumRowHeights: [CGFloat], cells: [[String]], headerRowCount: Int
    insertRow(at:), removeRow(at:), insertColumn(at:width:), removeColumn(at:)

NoteTable(content: $table, font: .body)                     // a content view

@Environment(\.noteEditingStartPoint) var point             // content-local double-click point
@Environment(\.noteEndEditing) var endEditing               // ends the note's editing
```

- `cells` is always rectangular: `rows == minimumRowHeights.count`, every row has
  `columnWidths.count` strings. The mutating helpers keep this; an app value
  that breaks it is normalized for display (missing cells are empty).
- Layout: a row's height is the larger of its minimum and its tallest cell's
  TextKit 2 text height plus vertical padding; the table's size is the sum of
  column widths by the sum of row heights. The table requests that size through
  `noteFitContent`, so the app receives `NoteEdit.autoResize` when the grid
  grows or shrinks. Give tables a fixed resize rule.
- Display and editing lay cell text out with `NoteTextLayout` (TextKit 2), the
  same as text boxes.

## Editing (inside the live table view)

| Event | Effect |
|---|---|
| Editing starts | active cell := the cell under `noteEditingStartPoint`, else (0, 0) |
| Click a cell | active cell := that cell |
| Tab / Shift-Tab | next / previous cell in reading order, wrapping at the ends |
| Return | the cell below; stays in the last row |
| Option-Return | line break inside the cell |
| Escape | the note's editing ends (`noteEndEditing`) |
| App changes the table's shape | active cell is clamped into the new bounds |

- The active cell's editor is a TextKit 2 text view laid out like the display
  cell; it does not request a note fit (the table does, from its grid).
- Cell navigation is local, single-threaded view state with no interaction with
  other contents; it is verified by unit tests (including shape changes), not by
  a TLA+ model.

## Also in this stage

- Escape ends editing of a text box too. The platform text view maps Escape to
  `complete:` / `cancelOperation:`; the editor handles both and calls
  `noteEndEditing`.

## Stage 2e verification (2026-11-27)

| Contract | Evidence |
|---|---|
| Table shape helpers keep cells rectangular; header count follows inserts and removes; last row and column stay; malformed values normalize | `NoteTableTests` |
| Tab / Shift-Tab wrap, Return stays in the last row, the active cell clamps when the table shrinks | `NoteTableTests` |
| Rows grow to multi-line text; size and hit testing follow the grid | `NoteTableTests.layout` |
| The table's frame follows its grid (3 x 90 by 3 x 26 → 270 x 78) | `NoteTableIntegrationTests.fitsGrid` |
| Double click edits the clicked cell; Tab, Return, Option-Return; the row grows and the table refits; Escape ends editing | `NoteTableIntegrationTests.cellEditing` (real events) |
| Escape ends editing of a text box | `NoteTableIntegrationTests.escapeEndsTextEditing` |

Pan over 2,000 tables of 4 x 3 cells (release, `NoteCoreBenchmark --tables`;
about 28 tables visible, 175-230 resident):

| `admissionsPerPass` | Pan median / p95 / max | Band filled in |
|---|---|---|
| 16 (default) | 0.66 / 10.36 / 15.76 ms | 103 ms |
| 8 | 0.65 / 8.52 / 13.17 ms | 122 ms |
| 4 | 0.65 / 5.66 / 6.24 ms | 213 ms |
| 2 | 0.87 / 3.80 / 4.24 ms | 403 ms |

The cost of a pass with admissions grows with the TextKit 2 layouts the admitted
contents create (12 per table). Table-heavy notes should use 4; the default 16
was chosen for card-like contents. A cost-aware admission budget is open.
Pan cost did not depend on the number of tables (400 vs 2,000: equal).

Not in this stage: column and row resizing by dragging grid lines, cell
selection ranges, merged cells, per-cell styles, and per-row connection points
(planned with the Flow module). iOS keyboard navigation is stage 3.

---

# NoteCore — Stage 2f Contract (Appearance Belongs to the App)

Status: contract for implementation (2026-11-27). NoteCore owns
behavior (selection, resize, editing, hit areas, layout) and the app owns how it
looks. NoteCore keeps a standard look only as a default the app can reuse or
replace.

| Look | Owner | API |
|---|---|---|
| Contents | app | content `@ViewBuilder`; `\.isNoteSelected`, `\.isNoteEditing` |
| Selection outlines, rectangle selection | app (default: standard drawer) | `.noteSelectionDecoration { context, selection in }` draws in the Canvas pass; `NoteSelectionDecoration.standard` is the default and can be called from a custom drawer |
| Affordances: resize handles, connector joints, ports (which, where, hit areas, gestures, look) | app (default: `NoteStandardAffordances`) | `.noteAffordances { context in View }` with the actions of `NoteAffordanceContext` (Stage 3i) |
| Table editing UI: focus ring, how a cell is focused, navigation, border targets | app (default: the standard table UI) | `NoteTable(...) { context in View }` with `NoteTableEditingContext` (Stage 3i) |
| Controls near the selection | app | `.noteSelectionAccessory { selection in View }` in screen coordinates above the surface |
| Table grid, header background, padding, header font, active cell | app (default: standard style) | `NoteTable(content:font:style:)` with `NoteTableStyle` |
| Text color, alignment, insets | app | `NoteTextBox(text:font:color:alignment:insets:prompt:sizing:)` |
| Placeholder | app | `NoteConfiguration.placeholderColor` / `placeholderCornerRadius` |

## Rules

- The decoration drawer is `@Sendable` and receives a value
  (`NoteSelectionContext`), because the renderer is built by a `nonisolated`
  factory from a value snapshot. It runs in the same pass as the contents, so
  decorations never lag behind pan, zoom or drag.
- `NoteSelectionContext` carries, in screen space, the frames of highlighted
  visible contents, the resize handle centers (only when one resizable content is
  selected and idle, or during its resize), the handle hit size, the rectangle
  of a rectangle selection, the zoom, and the interaction phase.
- Resize handle hit testing stays with NoteCore (`NoteConfiguration.handleSize`)
  whatever the drawer draws. (Superseded by Stage 3i: the app's affordance layer has
  the hit areas; NoteCore keeps the resize behavior.)
- `\.isNoteSelected` is true in the views of selected contents; a selection
  change re-renders only the chunks of contents whose selection changed (P5).
- Text insets are part of the text box: display, editor and fit requests include
  them, so a fitting box with insets still fits its frame exactly.
- Samples live in `#if DEBUG` previews inside the module.

## Stage 2f verification (2026-11-27)

| Contract | Evidence |
|---|---|
| The drawer receives highlighted frames, handle centers, phase (idle, dragging, selectingRectangle) and the rectangle, in screen space; outlines follow a drag in the same pass | `NoteAppearanceTests.drawerContext` (real events) |
| The standard look is drawn by default; `noteSelectionDecoration(nil)` draws nothing | `NoteAppearanceTests.standardAndNone` (pixels) |
| `\.isNoteSelected` reaches content views; the accessory receives the selection bounds | `NoteAppearanceTests.selectionReachesApp` |
| Insets are included in fitSize and fitHeight requests | `NoteStyleTests.insetsFit` |
| Center alignment and text color reach the drawn glyphs | `NoteStyleTests.alignmentAndColor` (pixels) |
| Table cell padding sets row height; a zero grid width draws no grid | `NoteStyleTests.tableStyle` |

Each test above was checked against a mutant (standard look off by default, insets
dropped from fit, alignment ignored); all mutants failed the tests. The sample
`NoteAppearancePreview` (`#if DEBUG`) shows an app-designed selection, toolbar,
sticky notes and table. Full suite: 87 tests pass; iOS Simulator build succeeds.

### Stage 2f follow-up: sample board and the defects it found (2026-11-27)

The sample (`Sources/NoteCore/Previews/`, `#if DEBUG`, `#Preview("Board")`) is a
complete board built as an app would build it: app-owned `@Observable` objects,
undo registered by the app from `NoteEdit`, toolbar (insert, undo/redo, zoom, fit,
selection look), an inspector column, a status bar, a selection toolbar drawn with
`noteSelectionAccessory`, and 1,000 extra cards for scrolling at scale. Driving it
with real events found three NoteCore defects, fixed here:

| Defect | Fix | Evidence |
|---|---|---|
| Two single clicks at different places within the double-click interval were paired into a double click by `SpatialTapGesture(count: 2)`, so the user's real double click that followed was lost | macOS takes the system's click count: the hosting view records `NSEvent.clickCount` of each press before SwiftUI handles it, and the pointer gesture's press with count 2 is the double click. iOS keeps the tap-count gesture (FIXME, stage 3) | `NoteTextIntegrationTests.separateClicksAreNotDoubleClick` (failed before the fix) and the existing double-click tests |
| The press's click count was recorded in the hosting view's `mouseDown` and read by the pointer gesture, assuming `mouseDown` runs first. On macOS 27.2 SwiftUI handles the gesture first, so every double click read the previous press's count and was lost (found by review, 2026-11-28; the same tests fail at the earlier commit) | The two halves of a press (host click count, gesture press) pair in either order: whichever arrives second resolves it, matched by point (1.5 pt) within 0.25 s, so a press only the host saw (on a live editor) never pairs with a later one elsewhere | `PressPairingTests` (both orders; unpaired host press, rejected a location-blind mutant) and every window-hosted double-click test (red before the fix) |
| A selection change rebuilt every content of the affected chunks (up to `contentsPerChunk`), because `isNoteSelected` was part of chunk equality | Selection is an observable mirror read by a small per-content scope; chunk equality no longer depends on it | Selecting a content in the sample: NoteCore's share 18 ms (debug) |
| A fitting request changed a dimension by layout rounding (an editor under zoom 0.84 measured 280.28 for 280) when the other dimension changed | Tolerance is applied per dimension; a dimension within it keeps the frame's value | `FitTests.perDimensionTolerance` (failed before the fix) |

---

# NoteCore — Stage 2g Contract (Table Resizing)

Status: contract for implementation (2026-11-27).

- T-R1: The table's size follows its content (unchanged from 2e). A frame resize is an
  edit of the content: the app applies `.resize` to a table by calling
  `NoteTableContent.resize(to:font:style:)` with the font and style it gives
  `NoteTable`, which sets column widths proportionally to the new width and row
  minimum heights proportionally to the new height (a resize that keeps the height
  keeps the minimums, so rows still follow their text). A row never becomes shorter
  than its text; the resulting size can be taller than requested, and the table's
  fit request then gives the frame that height. An app that applies only the frame
  sees the frame return to the content's size (deterministic, independent of which
  contents are resident).
- T-R2: While a table is drawn at a size that differs from its content's size (during
  a live resize), it fills that size the same way, so the resize is visible as it
  happens.
- T-R3: While a table is edited, dragging a column's right border changes that
  column's width (minimum 24) and dragging a row's bottom border changes that row's
  minimum height (minimum 12); the frame follows through the fit request. These go
  through the content binding like typing.
- T-R4: A `.fitSize` text box follows the same rule: resized with
  `NoteResizeRule(keepsAspectRatio: true)`, its text is drawn scaled to the box during
  the resize (its width inside the insets; insets do not scale), and the app applies
  `.resize` by scaling its font size by `NoteTextBox.fontScale(resizing:to:insets:)`,
  the same factor; the box then fits the text at the new size, at the dragged width.
- T-R5: A content that fits its content and is drawn at a frame its content does not
  need asks for its size again; the note ignores such requests during a live resize,
  and repeats a request only after the app's frame changed (so a frame-only resize
  returns to the content's size).

# NoteCore — Stage 2h Contract (Connectors)

Status: contract for implementation (2026-11-27). Covers R-CONN-1, 2, 3 (styles,
label, arrows; not explicit waypoints), 5, R-SEL-1 for connectors, R-INPUT-1, and the
connection drag of R-FLOW-2 in its undirected form.

## Data

- The app supplies connectors with `NoteConnectors` (Stage 3a A-7): any
  `Identifiable` elements whose ID type is the contents' ID type, a key path to a
  `NoteConnection` (source and target `NoteEndpoint`s) and a per-connector
  `NoteConnectorStyle` (path: straight, curved or orthogonal; corner radius; color;
  width; dash; end marks; label with its font, text color and background box, or no
  box). IDs are unique across contents and connectors.
- C-1: A connector is drawn only when both endpoint contents are present and valid;
  otherwise it is reported once as `NoteIssue.danglingConnector(id)`. A duplicate ID
  (with a content or another connector) is reported as `duplicateID` and not drawn.

## Ports (connection points)

- Every content has the ports `top`, `bottom`, `leading`, `trailing` (side
  midpoints) and `center`. A content view can declare more through the environment
  action `noteContentPorts` (content-local positions with an outward direction);
  `NoteTable` declares `NoteTable.port(row:side:)` for every row on both sides.
- A declaration replaces the content's previous one. A content whose view declares ports
  itself and whose app declares more (a table with the app's handles) puts
  `noteContentPorts.appending(_:)` around that view: every declaration then carries the
  app's ports too, computed for the declared size. The view declares when its own
  geometry changes (a table: its row edges or width), so the appended ports may depend
  only on the size; app ports that change for another reason need a view that declares
  them itself.
- An endpoint names a port or none. With none, the connector attaches where the line
  between the two contents' centers leaves the content's frame. A named port that is
  not known (not declared yet or no longer) attaches like none.
- Declared ports are kept per content after its view leaves residency; positions
  scale with the frame until the view reports again. They are dropped when the content
  is removed from the data, so a new content reusing its ID never inherits them.

## Drawing and performance

- Connectors are drawn in the Canvas pass below the contents (above those declared
  behind them, Stage 2b Z-1), batched by stroke style, in world space (they scale with
  the zoom). Endpoints follow live frames during drags and resizes in the same pass.
- Labels are laid out in a box of at most 240 × 60 world units centered on the route
  and drawn in the rect they were measured in; the indexed bounds include that box.
- C-2 (NF-PERF-1): per pass, work is proportional to the connectors near the visible
  region plus the connectors attached to contents being dragged or resized, not to
  all connectors, and not to the number of selected connectors (the selection
  decoration builds paths only for highlighted connectors near the visible region).
  Connector bounds are indexed when the app's data changes; they contain the drawn
  route, its marks and label for every route, also curves through joints.

## Selection and hit testing

- Hit priority (R-INPUT-1): resize handle > port of the selected connectable content
  > content > connector > content declared behind the connectors (Stage 2b Z-2) > empty
  space. A connector is hit within 6 screen points of
  its path.
- Pressing a connector selects it (additive press toggles it); it does not start a
  drag. Rectangle selection selects connectors whose path bounds lie inside the
  rectangle. Delete emits one `.delete` naming the selected contents and connectors,
  plus the connectors attached to deleted contents, in data order (contents first),
  then connectors left out as dangling that attach to a deleted content.
- `NoteSelectionContext` carries the highlighted connectors' paths in screen space,
  the ports of the selected connectable content, and the connection draft; the
  standard drawer draws them.

## Connection drag

- Only contents allowed by `.noteConnectable(_:)` (none by default) show ports and
  start connections.
- K-1: Pressing a port of the only selected connectable content, or a handle of any
  connectable content (a port declared with `isHandle`, which its view draws as a
  visible handle, whether or not the content is selected), starts a connection drag
  (and ends editing). Other ports are pressable only on the selected content. While it moves, the target is the content under the
  pointer (and its port within the hit size), if any; the draft shows whether the
  rule `.noteConnectionRule(_:)` accepts the connection (default: different
  contents).
- K-2: Release emits exactly one `NoteEdit.connect(NoteConnection)` when the target
  is present and the rule accepts it; otherwise nothing. Either way the interaction
  ends (`.ended(.connect(source), committed:)`).
- K-3: If the source content disappears or becomes the edited one, the drag is
  cancelled silently; if the target disappears it is cleared.
- The model of K-1..K-3 extends `Verification/Interaction/Interaction.tla`.

# Flow — Stage F1

The Flow contract lives in [Sources/NoteFlow/SPEC.md](../NoteFlow/SPEC.md).

---

# NoteCore — Stage 2i Contract (Connector Paths and Joints)

Status: contract for implementation (2026-11-28). Covers the explicit routes of
R-CONN-3.

- J-1: `NoteConnection.joints` is an ordered list of `NoteJoint`s in world space; each
  has a point and optional incoming and outgoing control offsets. The route passes
  through every joint: straight routes as a polyline, orthogonal routes with right
  angles between consecutive points, curved routes as cubic segments whose controls at
  a joint are its offsets or, without them, a smooth tangent through its neighbors.
  An orthogonal route runs straight through a joint: the next segment starts along
  the axis of the previous one's last leg (a segment along an axis has one leg),
  unless that first leg would run back over the arriving one; then it turns first.
  (A joint exactly on the line behind the arriving leg cannot be reached otherwise.)
  An end without a port attaches toward its nearest joint.
- J-1a: `cornerRadius` rounds every corner of straight and orthogonal routes with an
  arc of that radius, limited to half of the corner's shorter segment, so arcs never
  overlap and stay inside their corner; 0 keeps sharp corners. Hit testing, bounds
  and insert handles use the same route.
- J-1b (2026-11-29): `curvature` sets how far a curved route's controls reach from a
  segment's ends along their directions, `max(minimum, length × factor)` (default
  `.standard`: 24, 0.35). `labelPlacement` puts the label on the middle of the middle
  segment (default) or of the longest one (chords for curves; the first of equally
  long ones). `labelScalesWithZoom` false keeps the label's text and box at their size
  on screen (drawn around the label point at 1 / zoom); its culling margin counts the
  box at zoom 0.1. `lineScalesWithZoom` false keeps the line width, dash lengths and
  dash speed in points on screen (end marks still scale); hit testing widens by the
  on-screen width and the culling margin counts it at zoom 0.1. Bounds, hit testing,
  insert handles and the accessory point use the same route and point; the index
  rebuilds bounds when a connector's curvature, screen sizing or end marks change.
  `EndMark.openArrow` draws two strokes meeting at the end with the line's width and
  dash, `openArrowLength` (9) long, at most the last segment's length, each reaching
  0.55 of that to the side; for a screen-sized line the length is in points on screen.
- J-2: When exactly one connector is selected and nothing is active, its joints show
  handles and every segment shows an insert handle at its middle along the route;
  inserting a joint there leaves the route unchanged. Hit priority puts
  joint and insert handles of the selected connector before ports, contents and
  connectors.
- J-3: Dragging a joint moves it; dragging an insert handle inserts a joint there and
  moves it; a double click on a joint removes it. Each operation emits exactly one
  `NoteEdit.reroute(NoteRouteChange)` with the connector's joints before and after, and
  none when nothing changed; a press without a move, also on an insert handle, inserts
  nothing. A press ends editing.
- J-4: If the connector disappears or the app changes its joints during a joint drag,
  the drag is cancelled silently; a release that finds the connector gone emits no edit
  and ends uncommitted.
- J-5: A drag that moves both ends of a connector moves its joints by the same
  translation, reported in the same `.move` edit (`routes`), so one operation stays
  one edit. A content leaving the drag (removed, moved by the app, or edited) stops only
  the routes of its connectors.
- The model of J-2..J-4 extends `Verification/Interaction/Interaction.tla`.

## Stage 2i verification (2026-11-28)

| Contract | Evidence |
|---|---|
| J-2..J-4 and K-1 handles (model) | `Verification/Interaction`: 18,662,656 states, no violation; 3 joint mutants rejected |
| J-1 routes through joints, explicit controls, nearest-joint attachment, bounds, reversing | `NoteJointTests.throughJoints`, `.explicitControls`, `.orthogonal`, `.endsAndBounds` |
| J-3, J-4 (implementation) | `NoteJointTests.dragJoint`, `.insertAndRemove`, `.cancelled` |
| J-5 joints follow a drag of both ends in the same edit | `NoteJointTests.routesFollow`, `NoteConnectorIntegrationTests.jointsFollowBothEnds` |
| Joint handles, insert handles, drag, insert, double-click removal with real events | `NoteConnectorIntegrationTests.joints` |
| J-1a corner radius: corners cut by arcs, limited, handles unchanged; bounds contain every route | `NoteJointTests.cornerRadius`, `.boundsContainRoute` |
| K-1 handles: a drag from an unselected node's handle connects | `FlowIntegrationTests.outputToInput` |

### Review fixes (2026-11-28)

| Defect | Fix | Evidence (each red before the fix) |
|---|---|---|
| The index's fast path replaced its records with the app's input, so after a connector was left out (duplicate ID) every later position named the wrong connector: drawing, hit testing and Delete (which deleted a content) used it | The fast path runs only when the last rebuild kept every connector and no content took a connector's ID | `NoteConnectorTests.fastPathKeepsExclusions`, `.fastPathNewContentCollision` |
| Indexed bounds used the distance between the contents' centers, so a curve through a far joint left them and was culled and not hit | The margin uses the longest segment (plus half a frame's diagonal at an end) | `NoteJointTests.boundsContainRoute` |
| An orthogonal insert handle sat on a corner, and inserting there flipped the alternation of every later segment | Handles at the middle along the route; the route runs straight through joints | `NoteJointTests.orthogonalInsertKeepsRoute` |
| Running straight through a joint turned the route back over itself when the next point lay behind (found in the sample's preview after the fix above) | The first leg turns when continuing would reverse | `NoteJointTests.orthogonalNoReversal` |
| Pressing an insert handle without moving emitted a reroute (a double click on it emitted two) | Release compares with the joints at the press including the inserted one | `NoteJointTests.insertWithoutMoving`; model `JointEditNeedsMove` |
| Editing a dragged content dropped every J-5 route | Only routes touching the edited content stop | `NoteJointTests.editingKeepsRoutes` |
| The selection decoration built paths for every selected connector each pass | Only highlighted connectors near the visible region | Source review (C-2); no benchmark (per pass work no longer scales with the selection) |
| Labels used a fixed white box and caption font (invisible with `.primary` in dark appearance), measured wrapped but drawn on one line | `labelFont`, `labelColor`, `labelBackground` (nil: no box); drawn in the measured rect | `NoteConnectorTests.labelStyle` (rejected a mutant that always draws the box) |
| An app moving onto the note could not keep its connectors' look: labels at the middle of the longest segment, labels and lines at a constant size on screen, open arrows at the end of routes through joints, and curves bent by its own constants (2026-11-29) | J-1b `labelPlacement`, `labelScalesWithZoom`, `lineScalesWithZoom`, `curvature`, `EndMark.openArrow`; defaults keep the earlier look | `NoteConnectorTests.labelPlacement`, `.curvature`, `.screenSizedLabel`, `.screenSizedLine`, `.openArrow`, `.boundsFollowStyle` (each rejects a mutant: placement ignored, curvature ignored, label, line or arrow screen size ignored, bounds kept when only curvature changes) |
| Dangling connectors attached to a deleted content were not deleted; a removed content's declared ports stayed | Both handled | `NoteConnectorTests.deletionIncludesDangling`, `.portsPruned` |
| A joint release on a connector that is gone reported `committed: true` | `committed: false` | `NoteJointTests.releaseGoneConnector` |

---

# NoteCore — Stage 2j Contract (LiveNode)

Status: contract for implementation (2026-11-28). Design: dual-phase drawing, poster
snapshots, interaction-end handoff, poster policies and context, mounted and native
snapshot providers.

## Purpose

The Canvas draws contents by rasterizing their SwiftUI views. Native views
(`PKCanvasView`, `MKMapView`, `WKWebView`, `AVPlayerView`) and views with their own
rendering loops cannot be drawn that way. `LiveNode { … }`, declared inside the
content closure, draws a poster image (a snapshot of the live view) in the Canvas pass,
and mounts the real view in an overlay above the Canvas while it is needed. Idle live
contents cost an image draw, so scrolling stays fast with many of them.

## Declaration and registration

- `LiveNode(mount:poster:) { live } placeholder: { … }` inside a content's view. In the
  Canvas pass it shows the poster or, without one, the placeholder; in the overlay it
  shows `live`.
- `.liveInput { element in … }` on `NoteContents` (2026-12-08): while it holds, the
  content is live (as with `.live`) and its row takes input without being edited, so the
  user operates its real view (a video player's own controls, seeking). Presses on the row
  reach the view, not the note: they select, move, tap and double tap nothing. The content
  is moved by its drag region (T-5), which gets a handle while its row takes input; a
  rectangle selects it as any content. The live condition alone (`.live`) gives no input.
- L-1: A LiveNode registers its content as live (with its mount policy) through the
  environment when its view appears, in the Canvas pass or in the overlay, and
  unregisters when it has disappeared from both (counted per content; the edited
  content is drawn only by the overlay). Only resident or mounted contents are
  registered; no pass evaluates every content. Registering during an interaction
  latches the content (its live view may change from then on).
- L-1a: Rows are bounded by residency: a registered content has an overlay row only
  while it is resident (or edited). A mounted row's own registration never keeps it
  mounted: leaving residency removes the row, its live registration ends with it, and
  the content unregisters once its Canvas view is gone too.

## Presentation (who draws)

Inputs per registered content: has a poster; whether the poster is sharp (L-7); mount
policy; intent (the content is edited, or the app keeps it live with `.noteLive(_:)`);
the app's input condition (`.liveInput`, also an intent); the handoff latch; whether the
viewport is being panned or zoomed. Checked in order:

| # | Condition | Draws | Row mounted | Row visible | Takes input |
|---|---|---|---|---|---|
| 1 | no poster (warmup) | overlay | yes | yes | if edited or under the input condition |
| 2 | panning or zooming, not edited | Canvas | if persistent | no | no |
| 3 | intent, handoff latch, or a poster that is not sharp | overlay | yes | yes | if edited or under the input condition |
| 4 | idle | Canvas | if persistent | no | no |

- L-2: Exactly one of Canvas and overlay draws a content at a time (the Canvas skips
  contents the overlay shows); a visible row is mounted; a row takes input only while
  visible and edited or under the app's input condition (never by the live condition
  alone), and always then while the viewport is still; the Canvas draws a live content only from a poster, and from a
  poster taken after the last interaction except while the viewport moves. An edited
  content stays mounted and visible while the viewport moves (as the text editor does).
- Contents without a LiveNode keep the existing rule: only the edited one is mounted
  (as its live editor).

## Handoff and capture

- L-3: When intent ends (editing ends or the app's live condition turns false), the
  row stays visible (not taking input) until the content's poster provider returns:
  on success the latch clears and the Canvas draws the fresh poster as its next frame;
  on failure the latch stays until the next intent edge; intent returning during the
  capture cancels it and the latch stays. Success means a fresh poster was stored at
  the content's current size and scale: no provider (the row is not mounted), a
  provider that returns nothing, and a capture below the required resolution are
  failures, reported (L-4); none keeps an earlier poster as the result. The provider
  reads the row's current state (size, scale, visibility) when it runs.
- L-3a: A latched content without intent whose provider registers again (its row
  mounted again, for example after a pan unmounted it) starts the interaction-end
  capture again, unless one is running.
- L-4: Posters come from the native provider registered through
  `\.noteLivePosterContext` if any, else from the mounted view (macOS: window capture
  via ScreenCaptureKit, cropped to the content; iOS: `drawHierarchy`). They are
  validated (enough pixels for the content's size at the minimum poster scale, L-7) and
  normalized to exactly `size × scale` pixels, where `scale` is the display scale, or
  less when the capture has fewer pixels (never below the minimum). A window capture whose content rectangle is clipped by
  the window image is rejected (`cropOutsideImage`), never stretched. Failures are
  reported to the app with the stage (`onNoteLiveFailure`), never replaced silently.
- L-5: The initial capture runs while in warmup, retried (50, 100, 200 ms) when the
  mounted view is ready, and again whenever a deferral (editing, panning) ends without
  a poster or the content's size changes (its poster was dropped, L-6).
- L-6: A poster belongs to a content size: it is dropped when the content's size
  changes (observed for registered contents), and all posters when the display scale
  changes. Posters of contents no longer in the app's data are dropped when the data
  changes. Unregistering a content
  (it left residency or was removed) drops its coordinator state, and its poster too
  when a handoff was pending (that poster predates the interaction), so it warms up
  again when it returns.

- L-7: The minimum poster scale is the display scale times the zoom bucket: 1 at zoom
  1 and above, else the largest power of two not above the zoom (0.5 for 0.5–0.99,
  0.25 for 0.25–0.49, …). A mounted view drawn zoomed out has fewer pixels than the
  display scale needs; its capture gives a poster at the scale it is drawn at, which
  is sharp where it is shown. A poster is sharp when its scale reaches the minimum for
  the current zoom; a content in the visible region whose poster is not sharp (the
  viewport zoomed in past it) is captured again when the viewport stops moving: its
  row shows the live view (row 3) until the sharper poster is stored. While the
  viewport moves, the Canvas keeps drawing the poster it has.

## Verification

- The presentation and handoff (L-2, L-3) are modeled in
  `Verification/Live/Live.tla` before implementation.
- Escape while a content is edited goes to the content first: a SwiftUI handler inside
  it (`onKeyPress(.escape)`, to close something of its own) wins and editing goes on.
  An Escape nothing inside handles ends editing: the surface's hosting view puts a
  responder between itself and its superview that catches it (an edited content
  without a text field), and a native view holding keyboard focus passes it up to the
  row's exit command (macOS; iOS is stage 3). Before this (review question Q2), the
  hosting view took every Escape before SwiftUI. Evidence: `EscapeRoutingTests`
  (`contentHandlesEscape` failed before; disabling the catcher fails
  `unhandledEscapeEndsEditing`).

## Stage 2j verification (2026-11-28)

| Contract | Evidence |
|---|---|
| L-2, L-3, L-1/L-6 corner cases (model) | `Verification/Live`: 100 states, no violation; two counterexamples changed the contract; 4 mutants rejected |
| Presentation properties for every input combination | `LiveNodeTests.presentationProperties` |
| Registration counting, poster sizes, display-scale drop | `LiveNodeTests.registration`, `.posters` |
| Handoff success, failure, cancellation; unregistering during a handoff; registering mid-interaction | `LiveNodeTests.handoffSuccess`, `.handoffFailureAndCancel`, `.unregisterAndRegisterDuringInteraction` |
| Warmup → first poster → Canvas, live view unmounted | `LiveNodeIntegrationTests.warmup` |
| Edited live view alone (no Canvas copy), held during the capture, fresh poster after | `LiveNodeIntegrationTests.editHandoff` (both mutants rejected: Canvas copy, no hold) |
| App live condition: shown, input passes to the note | `LiveNodeIntegrationTests.keptLive` |
| App input condition (2026-12-08): the model with `input` (44,330 states, no violation; 4 mutants rejected, `Verification/Live/README.md`); presentation for every input combination | `Verification/Live`, `LiveNodeTests.presentationProperties` |
| App input condition: the row takes the press (the note selects nothing, emits no tap), its drag region moves the content; without the condition the press is the note's | `LiveNodeIntegrationTests.liveInput` |
| Capture failure reported with its stage | `LiveNodeIntegrationTests.failure` |

Review fixes (2026-11-28): the review found that a mounted row kept itself registered
(rows were not bounded by residency), that the handoff counted a missing provider as
success and kept an earlier poster after a low-resolution capture, that the provider
used the row's state from when it was registered, and that posters of resized and
removed contents were kept. The model now derives registration from the Canvas view
and the row (3,516 states, 416 distinct, no violation, liveness
`LeftResidencyUnregisters` checked; 8 mutants rejected, see
`Verification/Live/README.md`).

| Contract | Evidence |
|---|---|
| L-1a rows bounded by residency; the poster is kept | `LiveNodeIntegrationTests.rowFollowsResidency` |
| L-3 the provider reads the current visibility | `LiveNodeIntegrationTests.mountedViewHandoff` (mounted-view capture through a test capturer) |
| L-3 no provider and low resolution are failures; L-3a retry | `LiveNodeTests.noProviderThenRetry`, `LiveNodeIntegrationTests.handoffBelowResolution` |
| L-4 native provider without a snapshot reported; clipped crops rejected | `LiveNodeIntegrationTests.nativeProviderReturnsNothing`, `LiveNodeTests.clippedCrop` |
| L-6 posters of resized and removed contents dropped; L-5 capture after a size change | `LiveNodeIntegrationTests.posterDroppedOnResize`, `.posterDroppedOnRemoval`, `LiveNodeTests.posterPruning` |
| Shutdown ends a viewport interaction | `LiveNodeTests.shutdownResetsViewportMoving` |

Decisions, on purpose: contents register through the environment
(no pass over every content); live means edited or kept live by the app (not hover);
the edited content stays live while the viewport moves; the initial capture has no
overlap flag (it deadlocked the capture when the trigger changed during a wait) and
reruns when a deferral ends; the interaction-end provider follows size and scale.
Not verified at runtime: ScreenCaptureKit and `drawHierarchy` captures of real native
views (the tests use a native provider), iOS.

Zoomed-out mounted-view captures (2026-11-28): below zoom 1 the mounted view is drawn
with fewer pixels than the display scale, and its capture failed
`insufficientResolution`, so the live view stayed up. L-7 keeps such a capture at the
scale it is drawn at and takes a sharper one when the zoom needs it:

| Contract | Evidence |
|---|---|
| L-7 in the model: a still viewport shows only sharp posters; a moving one never brings the live view up for sharpness | `Verification/Live`: 648 states, no violation; mutants (no sharpness rule; sharpness before panning) violate `CanvasPosterSharp` and `MovingKeepsCanvas` |
| The crop is the content's on-screen rectangle at zoom 2, 1 and 0.5 (the window rendered by its views; review question Q1) | `LiveCaptureGeometryTests.zoomedIn`, `.actualSize`, `.zoomedOut` (zoom 0.5 failed before L-7) |
| Zooming in past a zoomed-out poster recaptures once, and not again when zooming out | `LiveCaptureGeometryTests.zoomInRecaptures` (rejected a mutant without the sharpness rule) |
| Presentation for every input with sharpness; bucket scales; normalization between scales | `LiveNodeTests.presentationProperties`, `.minimumPosterScale`, `.normalizeBetweenScales` |

The window image in these tests is the window rendered by AppKit (`cacheDisplay`), not
ScreenCaptureKit: the crop geometry and scales are production's, the capture itself
is not (it needs the screen-recording permission).

---

# NoteCore — Stage 2k Contract (Extension Points for Ink)

Status: implemented (2026-11-28). Required by the Ink module
([Sources/NoteInk/SPEC.md](../NoteInk/SPEC.md) section 2.1). Each is a public contract any
module may use; none mentions ink. API: `NoteLayer` / `NoteLayerContext` /
`NoteLayerDrawing` with `Note.noteLayer(_:)`; `NoteInputExtension` / `NoteInputHost` /
`NoteHit` with `Note.noteInputExtension(_:)` and `Note.noteTakesPencil(_:)`.

- N-LAYER-1: World layers. The app (or a module) adds a layer below or above
  contents. A layer is a `Sendable` value snapshot with a `nonisolated` draw closure;
  the Canvas pass calls it in world space under the viewport transform with the
  visible world rectangle and the zoom, in the same pass as contents and connectors,
  so layers never lag a pan or zoom. The layer's `drawing` runs on the main actor
  while the surface prepares a pass; what it reads from observable state is tracked,
  so a change there redraws the pass only (no content symbol is rebuilt, `Note`'s body
  is not evaluated). The value it returns is called by the renderer when the pass is
  drawn, so a module knows what a pass showed (to retire temporary drawing).
- N-INPUT-1: Input extensions. On iOS a module attaches UIKit gesture recognizers to
  the surface host view and draws in a screen-space UIKit overlay view above the
  hosted surface (it takes no touches). On every platform it reads the current
  viewport (world ↔ screen) synchronously at event time, the hit test and the claims;
  on macOS the host view and a flipped overlay view (taking no clicks) are given too. Extensions are installed once per host and
  uninstalled when no longer given or when the host goes away (their claims end).
  On macOS the host view is a flipped container, as on iOS: the surface's
  `NSHostingView` is its first subview, the overlay above it, and views an extension
  adds go above both. SwiftUI owns the subviews of an `NSHostingView` (adding one there
  is unsupported and its hit test need not consult them), so nothing is added to it.
  The window's hit test asks the extension views first (topmost first), then the
  surface. A scroll or magnify that an extension view passes up reaches the container,
  which pans or zooms the surface as if it had landed there.
- N-INPUT-2: Claims. While an input extension reports a claim for a touch type (for
  example Pencil during a stroke, and fingers as palms), NoteCore starts no
  interaction from such touches and cancels its running interaction silently
  (Stage 2 S-5 semantics); the viewport does not move. The claim ends when the
  extension releases it. An app-driven connection draft (Stage 3e CN-3) is not pointer
  input: a claim leaves it running, so a Pencil stroke can drive it (R-FLOW-2).
- N-HIT-1: Public hit test: the topmost content at a world point (contents, then the
  edited content's live view), and an app predicate per content that says it takes
  Pencil input itself.
- Model: the claim (N-INPUT-2) is modeled with the Ink lifecycle in
  `Verification/Ink` (`ClaimBlocksNoteCore`).

## Stage 2k verification (2026-11-28)

| Contract | Evidence |
|---|---|
| N-LAYER-1 below and above contents; redraw from observed state without rebuilding contents | `NoteExtensionPointTests.layers` (pixels) |
| N-INPUT-1/2 install, claim cancels a running drag with no edit, blocks presses, release restores, removal uninstalls and drops claims | `NoteExtensionPointTests.claims` (a mutant without the pointer guard fails it) |
| N-HIT-1 topmost content, takes-Pencil predicate, edited content first | `NoteExtensionPointTests.hitTest` |
| N-HIT-1 read as the contents are now, after the app's data is reordered, grown or shrunk (the host's readers are replaced on every update) | `NoteExtensionPointTests.hitTestFollowsData` |
| iOS host (recognizers, overlay view) | build only; iPad runtime with the Ink stage |

# NoteCore — Stage 2l Contract (iOS Two-Finger Pan and Zoom)

Status: implemented (2026-11-28, user: 二本指は拡大とスクロールの両方にしてください).
Refines package R-VIEW-2 for iOS.

- N-TWO-1: One two-finger gesture pans and zooms at once. Between two updates of the
  gesture, the viewport is panned by the motion of the fingers' midpoint and then
  zoomed by the ratio of their distances around the new midpoint, so the world point
  under the midpoint stays under it while the fingers move, spread or pinch. Zoom
  limits clamp the zoom; the point under the midpoint still stays.
- N-TWO-2: The first step includes the motion and spread the recognizers report at
  recognition (their translation and scale), so nothing of the gesture after the
  recognizers start tracking is lost; their start threshold itself (about 10 pt in the
  simulator) is not caught up, as in a scroll view. When the touches stop being exactly
  two (one lifts, a third lands), the next update with two touches starts again from
  there, without a jump.
- N-TWO-3: The pan and the pinch recognizers recognize together; either one starting is
  enough (a pure scroll, a pure pinch, or both). They also recognize alongside the
  surface's SwiftUI recognizers: SwiftUI's responder recognizer begins as the first
  finger lands, and on iPad (fingers landing at different times) it kept the second
  finger from ever starting them (probe, 2026-11-28: pan and pinch stayed `possible`
  through every two-finger gesture, the viewport never moved).
- N-TWO-5: The gesture counts fingers only: a Pencil touch and a resting palm are not
  two fingers (Pencil writing in a content that takes it, with the palm down, does not
  pan). With finger drawing (Ink), the first finger's stroke recognizer does not keep
  the second finger from starting the gesture; the stroke is cancelled by Ink.
- N-TWO-4: When the two-finger gesture begins, the interaction the first finger started
  (a move, a selection rectangle) is cancelled without an edit, and that touch starts
  nothing more until it lifts. A press while the input is claimed (N-INPUT-2) does not
  move the viewport (as before).

| Contract | Evidence |
|---|---|
| N-TWO-1, N-TWO-2 arithmetic: the point under the midpoint stays, zoom follows the distance ratio, clamped zoom, catching up from touch-down, re-baselining | `TwoFingerTrackerTests` |
| N-TWO-3 on iPad (2nd gen 11-inch, real fingers) | Before: `Verification/InkLab` probe showed pan and pinch `possible` through every two-finger gesture and no surface pass. After: two-finger scroll, zoom and both at once work (checked by hand by the user, 2026-11-28); one-finger card moves and Pencil strokes unchanged (probe) |
| N-TWO-5 and N-TWO-3 with finger drawing on iPad | Two-finger scroll and zoom with Finger draws on and a staggered second finger, the first finger's stroke not kept; Finger draws off unchanged; Pencil with a palm on a Pencil-taking widget does not pan (checked by hand by the user, 2026-11-28; the state before the change was not run on the device, the defect was inferred from the N-TWO-3 probe result) |
| N-TWO-1..N-TWO-4 on the iOS host | iPad simulator with `Verification/InkLab` (synthesized two-finger gestures): a 200 pt two-finger drag scrolls 190; spreading 100 → 300 pt while moving 150 pt zooms 2.78× and keeps the content under the start midpoint within 25 pt (280 pt before: the pan and the pinch were applied separately, zoom before pan); staggered landings and landings on a card scroll without a jump, moving or selecting no card |

# NoteCore — Stage 3a Contract (Declaration API, NF-API-1)

Status: implemented (2026-11-28, user: API の組み立て方も変更). Package
plan: [SPEC.md section 13](../../SPEC.md).

## Shape

```swift
Note(selection: $selection, editing: $editing, viewport: $viewport) {
    NoteContents(cards, frame: \.frame) { card in CardView(card) }
        .editable { $0.isText }
    NoteContents(photos, frame: \.frame) { photo in PhotoView(photo) }
    NoteConnectors(links, connection: \.connection, label: \.title)
        .stroke(.gray, lineWidth: 2)
}
.onNoteEdit { edit in model.apply(edit) }
```

- A-1: `Note<ID, Contents>` takes a `@NoteContentBuilder` declaration. Its elements are
  collections, never single contents: `NoteContents` (a collection with a frame key
  path and a view builder) and `NoteConnectors`. The builder accepts any number of them,
  `if`, `if/else` and optionals. All elements share one `ID` type; IDs are unique across
  all collections and connectors (a duplicate is reported, as before).
- A-2: Evaluating the declaration costs O(number of collections): it never evaluates a
  content's view or reads elements. Elements are read when the index is rebuilt (one
  pass over plain geometry values, P4/P6), and views are built only for admitted
  contents (I-1, NF-PERF-6..12 unchanged).
- A-3: Data order is the declaration order: the contents of the first collection, then
  the second, and so on. Z-order and hit order (but Stage 2b Z-1, Z-2) and the order of
  edits follow it.
- A-4: Per-collection behavior is declared on the collection: `editable`, `resizeRule`,
  `connectable`, `live`, `takesPencil` (and in later phases rotation, lock, parent,
  container). They are evaluated only for the contents that need them (the selected one,
  the pressed one, the registered live ones), never for all N per pass.
  `behindConnectors` (Stage 2b Z-1) is read with the geometry when the index is rebuilt.
- A-5: Note-wide behavior stays on `Note`: connection rule, layers, input extensions,
  configuration, issue / edit / interaction / double-click / live-failure handlers,
  selection decoration and accessory.
- A-6: `NoteContent` is the public protocol of declarations; its one requirement is
  called by the note, not by apps.
- A-7: `NoteConnectors` takes the data, connection and an optional label key path
  (String or String?). Appearance is declared with fixed or per-element modifiers.
  Each copy owns its settings. The last assignment to a field wins. A stroke without
  a width and a dash without a speed preserve those fields. Explicit nil clears a
  label color or background. Screen and world sizing for lines and labels are independent.
  The existing style closure remains a supported base for clients sharing resolved
  geometry. With no overrides its result (or the default style) is unchanged.
  Construction reads no elements. At declaration on the main actor, each winning
  resolver runs once per element. O(1) settings per collection, one ordered pass over
  elements, no retained resolver in a record. Identity, endpoints, joints and label
  survive modifiers. Use the same numeric normalization as the style initializer.
  The resolved record feeds the existing index, geometry, input and renderer.
- A-8: A client can chain per-element path and label modifiers using inline
  optional checks and inferred values in a single declaration. On the main actor,
  `resolvedStyle(for:)` evaluates the same base and winning overrides for the supplied
  element in O(1) plus callback costs, without traversing the collection. Each
  call reads current inputs. With stable inputs it agrees with the declared
  record, so callers can compute matching geometry outside the note.

## Verification

| Contract | Evidence |
|---|---|
| A-8 inferred chains and public geometry | `Verification/ConnectorModifiers`, `NoteConnectorPublicTests`, `NoteConnectorModifierTests.example` |
| A-7 overwrite, independence and deferred evaluation | `Verification/ConnectorModifiers`, `NoteConnectorModifierTests`, `NoteConnectorIntegrationTests` |
| A-1 builder forms, several collections, shared ID, duplicates across collections | unit tests on the declaration |
| A-2, A-3 | existing integration tests migrated to the new shape; a test with two collections of different types (order, hit, edits) |
| A-1..A-4 builder forms, index across collections of different types, duplicate across collections, on-demand behavior | `NoteDeclarationTests` (mutant: collections read in reverse order, fails it) |
| A-1..A-3 on a real `Note`: both collections drawn, the later over the earlier and winning the press, edits for either | `NoteDeclarationIntegrationTests` (mutant: every chunk drawn with the first collection's views, fails it) |
| Existing behavior | every NoteCore, Flow and Ink test migrated to the declaration and passing (`env -u TOOLCHAINS swift test`) |
| Hot paths unchanged (NF-PERF) | `NoteCoreBenchmark`, N = 20k, same Mac, back to back: before pan median 7.03–7.23 ms, p95 9.65–11.20 ms, app move median 18.15–18.35 ms; after 6.35–7.05, 9.44–10.85, 18.70–20.51 ms. A first version that erased every content view (`AnyView` per content) and read elements through a closure measured app move 27.6–27.8 ms; chunks now hold one collection each (typed `ChunkView`, erased once per chunk) and collections append to the index directly |

# NoteCore — Stage 3b Contract (Lock, Read-Only, Snap, Groups, Rotation)

Status: implemented (2026-11-28). Package requirements: R-EDIT-6, R-EDIT-7,
R-EDIT-8, R-EDIT-9, R-GROUP-1..4, R-EDIT-1 (descendants), R-INPUT-1 (child before
container), R-UNDO-1.

## Declaration (per collection, A-4)

| Modifier | Read | Meaning |
|---|---|---|
| `locked { Element -> Bool }` | at index rebuild | the content is locked (L-1) |
| `rotation(\.angle)` (`KeyPath<Element, Angle>`) | at index rebuild | rotation about the frame's center; the frame is the unrotated frame (RT-1) |
| `parent(\.parentID)` (`KeyPath<Element, ID?>`) | at index rebuild | the content's container (G-1) |
| `container { Element -> Bool }` | at index rebuild | the content accepts contents dropped into it (G-3) |

`NoteConfiguration.isReadOnly` (RO-1) and `NoteConfiguration.snapGrid` (SN-1) are
note-wide.

## Hierarchy (G)

- G-1: A parent link naming a content that is not present is ignored and reported
  (`NoteIssue.missingParent`). Links that form a cycle are ignored and each content on it
  is reported (`NoteIssue.parentCycle`). The remaining links form a forest.
- G-2: A drag moves the selected contents that are not pinned (L-2) and all their
  descendants, each once, by the same translation; the edit lists them in data order. An
  app change during the drag that pins a moving content, changes a moving content's
  parent or changes the descendants of one cancels the drag without an edit (found by the
  model: a member added during the drag was not moved).
- G-3: Releasing a drag that moved re-parents each moved root (a moved content whose
  parent is not moved): its new parent is the front-most container that is not moved,
  not pinned, not a descendant of it, and whose frame (rotated, RT-8) contains the root's
  center after the move; none means top level. Changed parents travel in the same move
  edit (`NoteEdit.move(_:routes:parents:)`), so one operation is one edit.
- G-4: Delete removes the selected contents that are not pinned and all their
  descendants, then the connectors attached to any of them (Stage 2h order).
- G-5: A press hits a descendant before its ancestors, then the front-most content
  (R-INPUT-1; contents declared behind the connectors come after the others, Stage 2b
  Z-2). Drawing stays in data order: the app keeps containers before their
  members (R-EDIT-3).
- G-6: Resizing a container does not move its members. Rotation of a container does not
  rotate its members (the app owns rotation, RT-9).
- G-7: `NoteGroup.frame(enclosing:padding:header:)` returns the frame a container needs
  around frames (R-GROUP-4); grouping and ungrouping are the app's data changes.

## Lock (L)

- L-1: A content is effectively locked when it or an ancestor is locked.
- L-2: A content is pinned when it is effectively locked or has an effectively locked
  descendant. A pinned content can be selected (press, rectangle) but is not moved,
  resized, deleted, edited, re-parented or dropped into; a press on it starts no drag.
  Its resize handles are not offered.

## Read-only (RO)

- RO-1: With `isReadOnly`, presses and rectangles select, double clicks are reported and
  the viewport moves; no drag, resize, connection, joint drag, delete, editing start or
  auto-resize happens and no edit is emitted.

## Snap (SN)

- SN-1: With `snapGrid = g`, a drag's translation makes the pressed content's frame
  origin a multiple of `g`; a resize puts the moving corner of an unrotated content on
  multiples of `g`. Drawn frames during the operation equal the committed ones.

## Rotation (RT)

- RT-1: Rotation is about the frame's center. Geometry everywhere uses the rotated
  frame: the spatial index holds its bounding box.
- RT-2: Contents, placeholders, live views and the interaction layer are drawn rotated.
- RT-3: A press hits a content when the point is inside its rotated frame.
- RT-4: A selection rectangle selects a content whose rotated frame meets it.
- RT-5: `NoteSelectionContext.Item` carries the rotation and the four screen corners;
  resize handles sit at the rotated corners and the standard decoration draws the
  rotated outline.
- RT-6: Resizing a rotated content works in its own axes; the opposite corner stays
  fixed on screen.
- RT-7: Ports and connector ends rotate with their content.
- RT-8: Containment (G-3) uses the rotated frame.
- RT-9: NoteCore never changes a rotation: there is no rotation interaction or edit.
  The app changes the rotation in its data (its own handles and angles) and the note
  draws it.

## Verification plan

| Contract | Evidence |
|---|---|
| G-2..G-4, L-2, RO-1 (state transitions) | TLA+ model `Verification/Editing`, before implementation |
| G-1 forest, cycles, missing parents | unit tests on the index |
| SN-1, RT-3, RT-4, RT-6, RT-7, RT-8 geometry | unit and property tests |
| End to end | window integration tests: locked drag/delete, read-only, group drag and drop in/out, rotated hit/resize/connectors, snapped drag |

## Stage 3b verification, part 1 (2026-11-28): lock, read-only, snap, groups

| Contract | Evidence |
|---|---|
| G-2..G-4, L-2, RO-1 model | `Verification/Editing`: 50,744 states, no violation; 5 of 6 mutants rejected, 1 equivalent. The first run found that a member added during its container's drag was not moved: G-2 now cancels such a drag |
| G-1 forest, missing parents, cycles; L-1, L-2; G-5 child before container; G-2/G-3 move set, roots and drop targets (innermost, not moved, not pinned); RT-1/RT-3/RT-4 rotated hit and selection; RT-6 rotated resize (opposite corner fixed); SN-1 snapped drag and resize; G-2 app change cancels | `NoteHierarchyTests` |
| On a real `Note`: locked press selects without moving or resizing, not deleted; a press on a locked content moves no other selected content; read-only selects only; container drag moves members; member dragged out and content dragged in change parents in the move edit; delete cascades and keeps a container with a locked member; snapped drag | `NoteEditingIntegrationTests` (mutants: press ignores pins, drag without descendants, no drops, delete without members, read-only drags, app change never cancels; all fail the tests) |

## Stage 3b verification, part 2 (2026-11-28): rotation drawing, group frames

| Contract | Evidence |
|---|---|
| RT-7 connector ends leave through the rotated border, ports turn; G-7 group frame with padding, header and rotated members | `NoteRotationGeometryTests` |
| RT-2, RT-3, RT-5, RT-6 on a real `Note`: drawn rotated (pixels), hit only inside the rotated shape, outline corners and handles rotated, resizing from a rotated handle keeps the opposite corner | `NoteRotationIntegrationTests` (mutants: contents drawn unrotated, outline unrotated, handles unrotated, connector end unrotated, resize ignoring rotation; all fail the tests) |
| Hot paths (NF-PERF) | `NoteCoreBenchmark`, N = 20k, same session: Phase A pan median 7.09–7.14 ms, app move median 21.15–23.04 ms; Stage 3b 7.19–7.52 ms and 20.03–24.42 ms. A first version recorded rotation, parent, lock and container for every element of every collection: app move 27.5–30.0 ms (measured: the element loop took 10.3 ms at 20k); they are now recorded only for collections that declare them |

# NoteCore — Stage 3c Contract (Viewport Commands, Observation, Switches)

Status: implemented (2026-11-28). Package requirements: R-VIEW-3,
R-VIEW-5, R-VIEW-6, R-EVT-2.

- V-1: `NoteViewportController<ID>` (`@MainActor`, `@Observable`) is attached with
  `.noteViewportController(_:)`. Commands: `set(_:animation:)`, `pan(by:animation:)`,
  `zoom(by:anchor:animation:)` (anchor in the note's points, nil for its center),
  `fit(_:padding:animation:)` (the given contents, or all, by their rotated bounds) and
  `center(on:zoom:animation:)`. Without an animation the change is immediate. A command
  returns false and changes nothing when the controller is not attached, an ID is not a
  present content, or there is nothing to fit.
- V-2: Every command's result is clamped to the zoom limits; fit chooses the largest
  zoom at which the contents and the padding fit the note's size.
- V-3: An animation moves the viewport every frame along its curve and ends exactly at
  the target. A new command replaces a running animation, starting from the current
  viewport; a user pan or zoom stops it where it is.
- V-4 (R-VIEW-5): `viewport` is the live viewport and `isMoving` is true while the user
  or an animation moves it; both are observable on every change, also by a reader from
  before the note attached the controller. The app's viewport
  binding is still written once, when the motion ends.
- V-5 (R-EVT-2): `NoteInteractionEvent.Kind.viewport` begins when the viewport starts
  moving (user or animation) and ends, committed, when it has been still for the idle
  interval or an animation finished and nothing else moves it. Begin and end alternate.
- V-6 (R-VIEW-6): `NoteConfiguration.allowsPan` and `allowsZoom` turn off the user's pan
  and zoom (scroll, magnify, two fingers); commands still move the viewport. Fit is only
  requested by the app (no user operation fits), so it needs no switch.
- V-7: `viewport(fitting:padding:zoom:)` and `viewport(centeredOn:zoom:)` return the
  viewport a command would move to, and move nothing: the given contents (all when nil)
  by their rotated bounds, centered, at `zoom` when given (padding unused) or else at the
  fitting zoom of V-2; a world point centered at `zoom` or the current zoom. The zoom is
  clamped to the limits. Nil when no given content is present, the note has no size, a
  point is not finite, or `zoom` is not finite and positive. `fit` and `center` move to
  these viewports; an app moves to one with `set`, for example after checking a zoom it
  must not have clamped.

| Contract | Evidence |
|---|---|
| V-3..V-5 motion lifecycle | TLA+ model `Verification/Viewport` before implementation |
| V-1, V-2 command results; V-3 curve end and replacement; V-7 targets | unit tests on the controller |
| On a real `Note`: fit, center, animated set reaching its target, user scroll stopping an animation, events, switches | window tests |

## Stage 3c verification (2026-11-28)

| Contract | Evidence |
|---|---|
| V-3..V-5 model | `Verification/Viewport`: 252 states, no violation; 4 of 4 mutants rejected |
| V-1, V-2 commands, clamping, fit and center math, failures change nothing; fit by rotated bounds; V-3 animation ends at its target, replaced by a new command, stopped by a user pan; V-4/V-5 events alternate and the binding is written once at the end; V-6 switches stop user input only; curve ends | `NoteViewportControllerTests` |
| On a real `Note`: fit brings a far content into the middle (pixels), the binding is written back, an animated center lands exactly with one began/ended pair; scrolling does nothing with panning off and pans with it on | `NoteViewportIntegrationTests` |
| Review fix (2026-11-28, found by an intermittent full-suite failure): an idle latch whose sleep ended while the main actor was held (another job running) could be re-armed, and so cancelled, before it ran; it then ended the motion anyway and cleared the newer latch, which ended the next motion in the middle (an extra began/ended pair, V-5). The latch now checks its cancellation after the sleep. The model abstracts the latch as one step and does not show this race | `NoteViewportControllerTests.stalledMainActor` holds the main actor mid-animation; red before the fix, and red again with the check removed |
| Mutants: a user pan that keeps the animation, the pan switch ignored, fit by unrotated frames, no began event — all fail the tests. The guard that keeps the idle latch from ending a running animation is not distinguishable by tests (every frame re-arms the latch 8 ms apart); it protects a main thread stalled past the 120 ms latch and its model mutant is rejected |

# NoteCore — Stage 3d Contract (Taps, Drops, Hover, Drag Regions, Accessories, Overlays)

Status: contract for implementation (2026-11-28). Package requirements: R-INPUT-3,
R-INPUT-4, R-INPUT-5, R-SEL-2, R-LIVE-5, R-CONN-6, R-LAYER-2.

- T-1 (R-INPUT-4): `onNoteTap` reports every tap or click with what it landed on (a
  content, a connector, or empty space), its world location and its count: 1 when a
  press is released without moving (within the surface's slop), 2 for a double click or
  double tap. It replaces `onNoteDoubleClick` / `NoteDoubleClick` (count 2 with a content
  or empty target is the old double click). A double click still starts editing an
  editable content (E-2).
- T-2 (R-INPUT-5): `onNoteDrop(of:_:)` reports an external drag over the note by phase:
  entered, updated (with the location and the target under it), exited, and performed
  (with the item providers); the handler returns whether it accepts. Targets are found
  like presses (content before connector before empty space); the note emits no edit.
- T-3 (R-INPUT-3): `NoteConfiguration.allowsContentInteraction = false` suspends hit
  testing of contents and connectors: presses select, move, resize, connect and tap
  nothing, while the viewport still pans and zooms and contents stay drawn (for example
  while the app draws with a pen).
- T-4 (R-SEL-2): content views read `isNoteHovered` (the pointer is over the content, not
  over a content in front of it) and `isNoteDropTarget` (an external drag is over it), as
  they read `isNoteSelected`; both are observable and change only the views that read them.
  Focus is the edited content (E-1): the one content whose view takes keyboard input, read
  as `isNoteEditing`; the note holds no second focus state.
- T-5 (R-LIVE-5): `noteDragRegion()` marks a part of a content's view (a header) that
  moves the content when dragged while the content's live view takes input (it is
  edited, or under the app's input condition, `.liveInput`): the drag ends editing and
  moves the content like a press on it (lock, groups, snap and one move edit apply).
- T-6 (R-CONN-6): `noteConnectorAccessory` places an app view at the label point of each
  selected connector, in screen space above the contents.
- T-7 (R-LAYER-2): `noteOverlay(alignment:)` places screen-fixed app views above the note
  inside its host: scrolling and two-finger pans over them move the viewport; their own
  controls take clicks.

| Contract | Evidence |
|---|---|
| T-1..T-7 | window integration tests with real events (drops through the drop delegate with item providers) |

Implementation notes:
- A double click on a selected connector's joint handle (removing a joint, or on its
  insert handle) is a double click on the connector (T-1). (Superseded by Stage 3i UI-4:
  handles are affordances; a press on one is not a tap of the note.)
- The drag region handle (T-5) is a transparent view the note lays over the region,
  transformed like the content's live view. It belongs to the note, so the drag goes on
  when editing ends and the content's live view (with its region) goes away; it keeps the
  region measured at the drag's start. A cancelled drag cancels the interaction.
- SwiftUI's `DropInfo` cannot be made outside a drag session; the delegate's phases are
  functions of a location and item providers, called by the `DropDelegate` methods.

## Stage 3d verification (2026-11-28)

| Contract | Evidence |
|---|---|
| T-1 taps on a content, a connector and empty space with count 1 and their location; a double click on a connector (and on its insert handle) with count 2, whose second press is no single tap; a drag is no tap | `NoteInputIntegrationTests.taps` (window events) |
| T-2 phases, target and world location reach the app; acceptance follows the app; the drop target is set while over and cleared on exit and perform | `NoteDropTests` (delegate phases; a real drag session is not synthesized) |
| T-3 with content interaction off, presses select, move and tap nothing; scrolling still pans | `NoteInputIntegrationTests.suspended` |
| T-4 a content view reads hovered and drop target from the note's mirror | `NoteInputIntegrationTests.hoverAndDropTarget` (the mirror and scope; `onContinuousHover` is fed by the window server's pointer tracking, which synthesized events do not reach: the hover source is not covered) |
| T-5 dragging the header of an edited content ends editing and moves it with one move edit, also when its live view went away mid-drag | `NoteInputIntegrationTests.dragRegion` |
| T-6 the accessory is drawn at the selected connector's label point, not before selection | `NoteInputIntegrationTests.connectorAccessory` (pixels) |
| T-7 an overlay button takes its click (no tap reaches the note); scrolling over it pans | `NoteInputIntegrationTests.overlay` |
| Mutants: no single taps, the interaction switch ignored, the region lost when editing ends, the accessory not at the label point, hover not given to contents, drop acceptance ignored, handle double click unreported — 7 of 7 fail the tests | |
| iOS | `xcodebuild` for the iOS Simulator builds; iOS taps, drops and drag regions are not run on a device here (Phase G) |

# NoteCore — Stage 3e Contract (Connector Geometry, Connection Areas, Drafts, Rejection, Animated Connectors)

Status: contract for implementation (2026-11-28). Package requirements: R-CONN-4,
R-FLOW-1, R-FLOW-2, R-FLOW-3 (package F-2), R-FLOW-5. Layout (R-FLOW-4) is Flow Stage F2
([Flow SPEC](../NoteFlow/SPEC.md)); NoteCore adds the edit it produces (CN-6).

- CN-1 (R-CONN-4): `NoteConnectorGeometry` gives the geometry the note draws for a
  connector, from its two ends (`End`: a point and an optional outward direction) or from
  the two contents' frames, rotations and ports: the line, the end marks, the label point,
  the joints and the middles where joints are inserted. `End.border(of:rotation:toward:)`
  and `End.port(_:of:rotation:)` attach an end as the note does; `NotePort.standard(size:)`
  gives the ports every content has. The note draws through the same code, so for the same
  inputs the app's geometry equals the drawn one.
- CN-2 (R-FLOW-1): `.connectable(start:target:_:)` sets a collection's connection areas
  (`NoteConnectionArea`). Start areas: `.ports` (K-1, the default); `.border`, a press
  within the handle size (screen points) of the content's rotated border, inside or
  outside it, selected or not; `.content`, a press anywhere on the content (it then does
  not move by dragging; a click is still a tap, T-1). A `.border` or `.content` start has
  no port: the end attaches at the border (CN-1). Target areas: `.content` (the default:
  anywhere on the content or within the handle size of it, at the nearest port within
  reach or else the border); `.ports` (only within reach of a port); `.border` (only within
  the border band; at the nearest port within reach or else the border). When ports the
  content declares are within reach, the nearest of them is the target, before any
  standard port (which may sit at the same point). Press priority:
  joint handles, resize handles, ports, start areas, contents, connectors.
- CN-3 (R-FLOW-2): `NoteConnectionController`, attached with `.noteConnectionController`,
  exposes the draft (`draft`: source, location, target, whether the rule accepts it,
  whether the app drives it; observable, also by a reader from before the note attached
  the controller) and lets the app drive one: `begin(from:at:)`,
  `move(to:)`, `end()`, `cancel()`, all in world coordinates. `begin` fails (false, no
  change) unless no interaction is active, the source is present, connectable and not
  edited, and the note is not read-only. `move` resolves the target by CN-2's target areas
  and the rule. A draft has one owner: the pointer's moves and releases do not move or end
  the app's draft, the app's calls do not move or end the pointer's, and presses during a
  draft start nothing. The app's `cancel()` ends its draft; the source
  disappearing or becoming edited ends either draft (K-3); an input claim (N-INPUT-2), a
  two-finger gesture (N-TWO-4) and a cancelled pointer gesture end only the pointer's.
- CN-4 (R-FLOW-3, package F-2): a draft ending over a present target that the rule
  refuses reports `onNoteConnectionRejected` with the refused connection and emits no
  edit; over a present, accepted target it emits one `.connect` edit (K-2); otherwise
  neither. Exactly one `ended(.connect, committed:)` follows each began; `committed` is
  true only with the edit.
- CN-5 (R-FLOW-5): `NoteConnectorStyle.dashSpeed` (world units per second along the route
  from source to target; 0 keeps the dash still) moves a dashed connector's pattern. The
  note redraws on the display's timeline only while such a connector is drawn; with Reduce
  Motion the pattern stays still.
- CN-6 (R-FLOW-4): `NoteEdit.arrange(changes, routes:)` reports contents moved by a layout,
  each by its own translation, as one edit; `routes` resets the joints of connectors
  attached to moved contents.
- CN-7 (R-FLOW-2): `NoteConnectionController.source(at:)` returns where a press at a world
  point would start a draft, without starting one: the nearest declared handle port
  within the handle size on screen (front-most content first; not the edited content, not
  a content that is not connectable), else a `.border` or `.content` start area (CN-2);
  nil when there is none or the controller is not attached. The pointer's press uses the
  same lookup, so an app input that starts drafts (a Pencil stroke claimed at its start,
  I-IN-8) starts exactly where the pointer would.

| Contract | Evidence |
|---|---|
| CN-3, CN-4 ownership and outcomes | `Verification/Connect` model; machine tests |
| CN-1..CN-5 | unit tests and window integration tests with real events |
| CN-7 | unit tests on the targeting the press and `source(at:)` share |

Decisions in the contract's path:
- N-INPUT-2 was narrowed: a claim cancels the pointer's interaction only, since R-FLOW-2
  names Pencil-drawn connectors, which a claim would otherwise cancel.
- Escape ends editing only (as before Stage 3e); it does not end drafts.
- A `.border` or `.content` start has no port, so `FlowConnectionRule` (which reads only
  flow ports) refuses such drafts: Flow nodes start from `.ports`.

## Stage 3e verification (2026-11-28)

| Contract | Evidence |
|---|---|
| CN-3, CN-4 model | `Verification/Connect`: 43,410 states, no violation; 5 of 5 mutants rejected, 1 equivalent (see its README) |
| CN-3 the app begins only when idle, connectable and not edited; pointer moves, presses and releases leave its draft; the app cannot drive the pointer's; claims, two-finger gestures and cancelled pointer gestures leave it; the source disappearing or becoming edited ends it; `cancel`; read-only refuses | `NoteConnectionDraftTests.appDraft`, `.pointerDraft`, `.leaving` |
| CN-4 connect, rejection, nothing; an absent target is no rejection | `NoteConnectionDraftTests.outcomes`, `NoteConnectorTests.release` |
| CN-2 start areas (band inside and outside, in screen points; content; edited content excluded) and target areas (anywhere, ports only, border only; the rule judges) | `NoteConnectionDraftTests.startAreas`, `.targetAreas` |
| CN-1 public geometry equals the internal one with a rotated port, a border end and joints | `NoteConnectionDraftTests.geometry` |
| CN-5 phase moves toward the end, wraps at the period, odd patterns, solid or still lines do not move, non-finite speed is 0 | `NoteConnectionDraftTests.dashPhase` |
| On a real `Note`: a border start from an unselected content connects and its middle still moves it; a content start connects without moving; the app's draft finds its target, survives the user's click, connects, and is rejected over a refused target; a user drag over a refused target reports a rejection; the drawn path is the public geometry; a dash with a speed moves on screen and one without does not | `NoteConnectionIntegrationTests` (window events and pixels) |
| Mutants: the pointer moving or ending the app's draft, no rejection, a claim ending the app's draft, border and content starts ignored, a ports target accepting anywhere, the public geometry ignoring rotation, the renderer ignoring the phase, the timeline never running, the controller ignoring connectability, the start scan skipping the content under the point — 12 of 12 fail the tests | |
| Performance (release, 20,000 dense contents, `NoteCoreBenchmark --connectors`, same session, HEAD before vs after) | pan median 10.5–11.9 vs 9.9–11.2 ms; app moves one content median 29.9–49.0 vs 28.4–45.9 ms: no regression from the timeline wrap or the stroke key |
| iOS | `xcodebuild` NoteCore and NoteFlow for the iOS Simulator build |

Not covered: Reduce Motion stopping the dash (the environment value cannot be set from a
test; the code reads `accessibilityReduceMotion`); that the paused timeline costs nothing
(covered only by the unchanged benchmark); iOS runtime of start areas and app drafts
(Phase G).

# NoteCore — Stage 3f Contract (Documents: Decoding, Switching, Snapshots, Loading)

Status: contract for implementation (2026-11-28). Package requirements: R-DOC-2, R-DOC-3,
R-DOC-4, R-PLACE-4.

- D-1 (R-DOC-2): every framework value an app stores decodes each shape it has had.
  `NoteConnection` decodes the shape without `joints` (written before Stage 2i) as a
  connection without joints; `NoteJoint` decodes without its controls. `NoteTableContent`
  decodes and normalizes: rows and cells are padded or trimmed to the counts of
  `minimumRowHeights` and `columnWidths`, and the header count is clamped; a non-finite
  or negative width or height is a `DecodingError.dataCorrupted`. Encoding writes the
  current shape. References to missing contents are reported and not drawn
  (`danglingConnector`, `missingParent`, `parentCycle`, `invalidViewport`; existing).
- D-2 (R-DOC-3): `noteDocument(_:)` names the document the note shows. When it changes,
  the note cancels the active interaction or connection draft without an edit, stops a
  viewport animation and ends a viewport motion without writing the binding (an
  `ended(.viewport, committed: false)` follows its began), and forgets what it held per
  content of the previous document: declared ports, drag regions, hover and drop
  targets, live posters and handoffs. It then adopts the new document's viewport (V-1).
  Without `noteDocument`, a content whose ID is present before and after a data change
  is the same content.
- D-3 (R-DOC-4): `Note.snapshot(of:scale:)` renders a world region (all contents' rotated
  bounds when nil) offscreen with the note's contents, connectors and layers, without
  selection, editing or overlays, and returns the image with the contents it could not
  draw as they are (`incomplete`): live contents without a poster (drawn as their
  placeholder) and contents that are loading (D-4). An empty or non-finite region, or no
  contents to bound, is `NoteSnapshotError.emptyRegion`; an image wider or taller than
  16,384 pixels is `.tooLarge`; a renderer without an image is `.renderFailed`.
- D-4 (R-PLACE-4): `NoteContents.loading(_:)` tells the note which contents' data is still
  resolving; the app's view shows its own loading state. The note stores no live poster
  of a loading content (a capture is refused and the interaction-end handoff keeps the
  live view, L-3); when loading ends, a refused handoff is retried at once. Snapshots
  list loading contents as incomplete (D-3).

| Contract | Evidence |
|---|---|
| D-2 switch | `Verification/Viewport` (document switch) |
| D-4 posters | `Verification/Live` (loading) |
| D-1..D-4 | unit tests and window integration tests |

Implementation notes:
- D-2 keeps the note's state (index, residency, interaction state, live coordinator) in
  an inner view that `noteDocument` gives a new identity: a new document starts with
  fresh state and fresh content views by construction, and the previous surface shuts
  down. Resetting the old state in place raced with content views of the new document
  declaring ports and reading posters before the reset. `shutdown` now ends a viewport
  motion with `ended(.viewport, committed: false)` (also when the note disappears).
- D-3 renders `NoteSurface` with `ImageRenderer`; the note's input host is a platform
  view, which `ImageRenderer` does not draw. Ports declared from content views are
  registered by their lifecycle, which an offscreen pass does not run, so connectors to
  them are reported incomplete.
- D-4 refuses the poster in `LiveCoordinator.store`, the one entry of every capture
  path (handoff, initial, sharpen, app writes).

## Stage 3f verification (2026-11-28)

| Contract | Evidence |
|---|---|
| D-2 model | `Verification/Viewport`: 618 states with switches, no violation; 3 of 3 mutants rejected |
| D-4 model | `Verification/Live`: 1,736 states with loading, no violation; 6 of 6 mutants rejected |
| D-1 a connection without `joints` decodes; current shapes round-trip; a joint without controls; a ragged table is normalized and its header count clamped; a negative size is `dataCorrupted` | `NoteDocumentTests.connectionShapes`, `.tableShapes` |
| D-4 a capture is refused while loading and the latch stays; loading ending retries, also when it ends while the refused capture still runs | `NoteDocumentTests.loadingHandoff`, `.loadingEndsInFlight` |
| D-3 contents and connectors of all contents' bounds and of a region, transparent elsewhere, at a scale; 100 contents in one pass; live contents without a poster, loading contents and connectors to declared ports are incomplete; empty, non-finite and oversized regions are typed errors | `NoteDocumentTests.snapshot*` (pixels) |
| D-2 on a real `Note`: a switch mid-drag ends it uncommitted and the release edits nothing; a same-ID content of the new document does not inherit the old view's declared port; a switch during an animation writes neither document's binding, adopts the new viewport, and ends the motion with one uncommitted ended | `NoteDocumentIntegrationTests` (window events) |
| Mutants: no per-document state, a silent motion end on shutdown, the old connection shape failing, no table normalization, negative sizes accepted, posters stored while loading, no retry when loading ends, no retry from the completion, placeholders, loading contents or declared-port connectors not reported, no size limit, default admissions in the snapshot — 13 of 13 fail the tests | |

| Performance (release, `NoteCoreBenchmark`, same session, HEAD before vs after the per-document host) | 20,000 contents: pan median 9.21 vs 8.03 ms, app moves one content median 24.35 vs 23.03 ms; 1,000 and 5,000 likewise unchanged |

Not covered: a snapshot in dark appearance (the renderer uses the default environment);
LiveNode posters of the live note are not reused by snapshots (a live content always
draws its placeholder there and is reported incomplete); iOS runtime (Phase G).

# NoteCore — Stage 3g Contract (iOS Keys, Taps, Modifiers, Arbitration)

Status: implemented (2026-11-28); checked on an iPad (2026-11-29). Package requirements: the iOS
parts of R-INPUT-1, R-INPUT-2, R-INPUT-4 and R-EDIT-* keyboard editing.

- G-1: on iOS the Delete key (backspace and forward delete) of a hardware keyboard asks
  to delete the selection, as on macOS; while a content is edited it belongs to the
  content's input.
- G-2: Escape outside text input ends editing (a content without a text view); a text
  view's own Escape is found first from the first responder (G-5). The note's host
  becomes first responder on a press when no content is edited, and again when editing
  ends.
- G-3: a press reports UIKit's tap count, reset to 1 when the press is farther than 44
  points from the previous tap; double taps are paired with the surface's press as on
  macOS (no tap-count gesture). Count 2 starts editing an editable content (E-2) and
  reports `NoteTap` count 2 (T-1).
- G-4: Shift or Command held at a press makes it additive, read from the touch's event
  as the press begins.
- G-5: in a text box or table cell editor, Escape, Tab, Shift-Tab and Return go to the
  owner first; Escape then ends editing, unhandled Tab and Return insert their
  characters, Shift-Tab does nothing. While an input method composes marked text these
  keys are left to it.
- G-6: the note's two-finger recognizers do not take a touch that lands in a view inside
  a content that has recognizers of its own (a scroll view or a map in an edited
  content); the content handles it.

## Stage 3g verification (2026-11-28)

| Contract | Evidence |
|---|---|
| G-1, G-2 the host's key commands (Delete, forward delete and Escape; Escape only while editing), their actions deleting the selection and ending editing | `NoteIOSInputTests.surfaceKeys` (iPad simulator, `xcodebuild test`, a real `Note` in a `UIWindow`) |
| G-3 distance rule | `NoteIOSInputTests.tapDistance` |
| G-3 on a running note with synthesized touches: a tap reports count 1, a double tap one count 2, quick taps on two cards 340 points apart two count 1 | InkLab on the iPad Pro 11-inch simulator, Xcode device interaction (console and on-screen log) |
| G-4 order: the press observer records each press 40–90 ms before the surface's press reads it (5 of 5 presses) | same run, temporary logs (removed) |
| G-5 the editor's key commands, owner first, Escape ending editing, Tab and Return inserting, Shift-Tab nothing, none while marked text composes | `NoteIOSInputTests.editorKeys` (a real `UITextView`) |
| G-6 the rule: a scroll view and a view inside it handle their touches; the hosting view and a plain view do not | `NoteIOSInputTests.arbitration` |
| Mutants: the distance ignored, Delete offered while editing, the marked-text guard removed, the arbitration rule always false — each fails the iOS tests | |
| The package's tests that are not window-hosted, on iOS | `xcodebuild test -scheme swift-note-Package` on the iPad Pro 11-inch simulator: 153 + 7 + 25 tests pass |

Fix found during the iPad check (2026-11-29, Stage 2j iOS path): live posters on iOS
were opaque black. The mounted-view capture drew the nearest content-sized ancestor,
which held only the capture's own empty view (SwiftUI draws the live view's content in
the hosting view's layers, not in a sibling view). It now draws the nearest ancestor
that also holds the content, or else the nearest larger ancestor's region around the
node. Evidence: InkLab on the iPad simulator, temporary logs (removed): the target was
`UIKitPlatformViewHost` with a black center pixel before, `_UIHostingView` with the
list's rows after; the list shows its rows when not edited. A map captured before its
tiles load shows a blank map until it is captured again (MapKit timing; an app can
supply a native poster through `NoteLivePosterContext`, for example from
`MKMapSnapshotter`).

Device check (2026-11-29, the user's iPad Pro 11-inch 2nd generation with a hardware
keyboard and Apple Pencil, InkLab "入力確認" tab): all twelve checks behaved as listed —
Delete, Shift-tap, Escape on an edited list and in a text box, Return and Tab in a text
box, Return during Japanese conversion, Tab / Shift-Tab / Return between table cells,
one and two fingers on an edited list, a pinch on an edited map (the console shows
MapKit's pinch recognizing and the note's not; the note's viewport did not move), two
fingers on empty space moving the viewport, the Pencil checks, and the list and map
drawn when not edited (after the poster fix above).

Not verified: a map's first poster taken before its tiles load (shown as a blank map
until it is captured again; MapKit timing, not a NoteCore contract).

# NoteCore — Stage 3h Contract (Overridable Resize Affordances) — superseded

Superseded the same day by Stage 3i (user, 2026-11-29: the whole affordance layer, not a
handle declaration, is the app's to rewrite). Its `.resizeHandles` and
`noteResizeHandleStyle` were removed; its edge geometry (RH-4) stays.

# NoteCore — Stage 3i Contract (The UI Belongs to the App)

Status: contract for implementation (2026-11-29). Decision (user, 2026-11-29): NoteCore
keeps every capability (state, geometry, constraints, one edit per gesture) and ships a
default UI, but the whole UI is the app's to rewrite: which affordances exist, where,
their hit areas, gestures and look — for resize, connector joints, ports, and tables
(how a selected table is outlined, how the focused cell is chosen and shown). The
default UI is built only on the public API below, so an app can replace it or wrap it.
Package requirements: R-EDIT-2 / AC-3 (the default resizes with no app code), R-SEL-3,
R-CONN-*, R-PLACE-1 tables.

Affordances of the note:
- UI-1: `noteAffordances { context in View }` replaces the note's affordance layer, a
  SwiftUI layer above the contents in the note's coordinate space
  (`.noteSurface`). The default is `NoteStandardAffordances(context)`: corner resize
  handles of the only selected resizable content, joint and insert handles of the only
  selected connector, and the standard ports of the only selected connectable content.
  Passing a view without affordances leaves none; NoteCore hit-tests none of them itself.
- UI-2: `NoteAffordanceContext` gives, in the note's coordinates: the selection
  (`NoteSelectionContext`), the resizable content (id, frame, rotation, corners), the
  joints and insert points of the only selected connector, the ports of the only
  selected connectable content, the handle size and the selection color; and the
  actions. While an affordance's interaction runs, the context keeps listing it at the
  same identity (the resized content, the dragged joint's connector with the insert
  points of its route before the drag, the draft's source ports), so the view and its
  gesture stay.
- UI-3: actions, all in the note's coordinates: `resize.begin(id, handle:, at:)`,
  `.update(to:)`, `.end()`, `.cancel()` (RH-4 geometry, rule, lock, read-only, rotation,
  snapping, one `.resize` edit); `joint.begin(connector, index:, insert:, at:)`,
  `.update`, `.end`, `.cancel`, `joint.remove(connector, index:)` (J-2..J-4); 
  `connect.begin(from: endpoint, at:)`, `.update`, `.end`, `.cancel` (a pointer draft,
  K-2, CN-2..CN-4). A begin while another interaction runs, on an absent, locked,
  unresizable or edited content, or in a read-only note does nothing and returns false.
  `cancel` leaves no edit. The begin of a press ends editing first (E-3). Begins fail
  while the note is read-only, content interaction is suspended (T-3) or an input
  extension claims the input (N-INPUT-2); the context's `isEnabled` tells the layer to
  show nothing then. Each action moves, ends and cancels only its own kind of
  interaction. SwiftUI keeps a view whose drag runs until the drag ends (observed on
  macOS); a view that goes away before its drag ends cancels it and ignores the rest.
- UI-4: the standard selection decoration draws outlines, highlighted connectors, the
  draft, the target's ports during a draft and the selection rectangle; no affordance.
  A press an affordance view takes with its own gesture is not a tap of the note (as
  for overlays, T-7). The surface's press belongs to the Canvas and the affordance layer
  together (the affordance gestures are its children, so they win on every platform);
  a part of the layer without a gesture passes the press to the note. The layer draws
  above the Canvas and below live views, drag regions, accessories and overlays.
- UI-5: content-declared handle ports (`noteContentPorts` with `isHandle`, drawn by the
  content) and connection start areas (CN-2) stay declarations of the app.

Tables:
- UI-6: `NoteTable` keeps the table's capabilities: layout, row ports, the grid size
  request, editing one focused cell with a TextKit 2 editor, focus moves, column and row
  sizes with minimums, adding and removing rows and columns (the last one stays), and
  the coordinates of rows and columns (names A, B, …, AA; numbers 1, 2, …). Its default
  UI (`NoteStandardTableEditing`), after Keynote: a focus ring, a tap focuses a cell,
  Tab / Shift-Tab / Return move the focus, Escape ends editing, border drag targets, and
  outside the table a bar of column names above and of row numbers to the leading side
  (a click selects that column or row), a corner button that ends editing, and − / +
  buttons after the last column and below the last row.
- UI-7: `NoteTable(content:font:style:focus:) { context in View }` replaces the editing UI.
  `NoteTableEditingContext` gives the layout (cell, text, column and row geometry in the
  table's coordinates), the focused cell, the editor view for the focused cell (the app
  places it), the table drawn without the focused text, and the actions: `focus(_:)`,
  `next / previous / below` cells, `setColumnWidth(_:to:)`, `setRowHeight(_:to:)`
  (clamped to the minimums), `insertRow(at:)`, `removeRow(_:)`, `insertColumn(at:)`,
  `removeColumn(_:)`, `endEditing()`, and the names `columnName`, `rowName`, `cellName`. `commands` decides what the editor's Escape, Tab, Shift-Tab and Return
  do; the default is UI-6's.
- UI-8: `focus` (optional binding) lets the app read and set the focused cell; editing
  starts at the cell under the double-click point unless the app set one; the binding is
  set to nil when editing ends.
- UI-9: how a selected table is outlined is the note's decoration (UI-4) or the table's
  own view reading `isNoteSelected`; `NoteTable` draws no selection.

| Contract | Evidence |
|---|---|
| UI-1..UI-9 | window integration tests with real events: the default UI reproduces the earlier behavior; replaced UIs (a bottom-trailing-only resize grip inside a content's frame, no affordances, a custom table focus UI and navigation) work through the public API only |

## Stage 3i verification (2026-11-29)

| Contract | Evidence |
|---|---|
| UI-1 the standard layer resizes from a corner; a grip-only layer resizes from its grip inside the content and the corners are not handles; an empty layer offers no resize and no joint drag (NoteCore hit-tests none) | `NoteAffordanceIntegrationTests.standard`, `.gripOnly` (pixels and real events), `.none` |
| UI-1 the standard layer keeps every earlier behavior: joint move, insert and removal by double click, connection drags from ports, rotated resize, tables, snapping, lock | the existing connector, rotation, resize, hierarchy and table window tests pass with the affordance views (two expectations changed by UI-4, below) |
| UI-3 resize: refusals (absent, locked, another interaction, read-only), cancel without an edit, an edge resize, an edited content stops being edited; joints: no such joint, move, insert without a move is no edit, remove; connect: a non-connectable source is refused, a draft from a port to a target connects | `NoteAffordanceIntegrationTests.resizeActions`, `.jointAndConnectActions` |
| UI-4 the decoration gets no idle ports; a double click on an insert handle is not a tap of the note | `NoteConnectorIntegrationTests.connectDrag`, `NoteInputIntegrationTests.taps` (changed from Stage 2h and 3d) |
| UI-6 the standard table UI: double click, Tab, Return, Option-Return, Escape; a click focuses a cell; column names, + adds a column (the table refits), − removes the last row, a column header selects its column and a row header its row (2026-12-08, PR #1; they focused them before), the corner ends editing; names A…AA | `NoteTableIntegrationTests.cellEditing`, `NoteTableUIIntegrationTests.standardClickFocus`, `.standardStructure` (real events on controls outside the table's frame) |
| UI-7, UI-8 the app's table UI shows the focus its way (a yellow fill), its double click focuses, its Return moves right, the focus binding is read and set, the app's focus wins over the double-click point; column widths clamp | `NoteTableUIIntegrationTests.customUI`, `.appFocusFirst` |
| UI-9 the table draws no selection | `NoteTableUIIntegrationTests.noSelectionInTable` (pixels) |
| Mutants: the app layer ignored, resize ignoring lock or keeping editing, inserts dropped during a joint drag, remove doing nothing, connect ignoring connectability, the app's table UI, commands or focus binding ignored, the start point overriding the app's focus, no column minimum, a click not focusing in the standard table, structure changes not applied, column headers not focusing, wrong column names — 16 of 16 fail the tests | |

| Performance (release, `NoteCoreBenchmark`, same session, before Stage 3i vs after; the machine was loaded, both rounds slower than earlier days) | 20,000 contents: pan median 18.84 vs 18.38 ms, app moves one content 48.68 vs 46.09 ms; 1,000 and 5,000 likewise within noise |
| iOS | NoteCore and NoteFlow build; the package's tests that are not window-hosted pass on the iPad simulator (156 + 7 + 25) |

Review fixes (2026-11-29):
- The affordance actions began while content interaction was suspended (T-3), so in a
  pen mode a selected content could still be resized; and the standard layer showed
  dead handles in read-only notes. The context now has `isEnabled` (not read-only and
  content interaction on); begins also fail while the input is claimed; the standard
  layer shows nothing when disabled. Evidence: `NoteAffordanceIntegrationTests.disabled`
  (red before), `InkPointerTests.drawsOverHandle`. Mutants: suspension ignored, the
  standard layer ignoring `isEnabled`, removal ignoring the switch — each fails. The
  claim check in begins is not distinguishable by tests: on the Mac and on iPad the ink
  extension takes the press before SwiftUI's gestures, so it is kept as a second guard.
- `resize`, `joint` and `connect` shared one interaction, so `resize.end()` could commit
  a joint drag. Each action now moves, ends and cancels only its own kind
  (`.scopedActions`, red before; mutant fails).
- The table's `focus` binding kept the last cell after editing ended, so the next
  editing started there instead of at the double click. It is set to nil when editing
  ends (`NoteTableUIIntegrationTests.customUI`, red before; mutant fails).
- An affordance view hidden during its drag: observed on macOS, SwiftUI keeps the view's
  gesture until it ends (`onDisappear` follows `onEnded`), so the drag completes once
  and the note is not left busy (`.disappearingAffordance`). `noteAffordanceDrag`
  cancels if a view goes away before its drag ends, and ignores the rest of that drag;
  that path does not run on macOS and is not covered.
- The dead `jointHandle(at:)` was removed; `NoteSelectionContext` docs updated.

iOS affordance fix (2026-11-29, found by moving an app onto swift-note):
- On iOS no affordance took a touch: a press or tap on a resize handle acted on the
  note under it (`tap empty` past a corner, a move of the content inside one), in the
  0.1.0 code. Probe on the iPad simulator (InkLab, synthesized touches): the handle's
  frame contained the touch and the layer was enabled with the resizable content, but
  neither the handle's drag nor a plain tap gesture on it ever ran; with the surface's
  press gesture removed, the same drag resized. As siblings, iOS gave the press to the
  Canvas's gesture below the layer; `highPriorityGesture` on the handle did not change
  that. macOS was not affected (its window tests passed before and after).
- Fix: the surface's press gesture is attached to a container of the Canvas and the
  affordance layer, so an affordance's gesture is a child of it. Live views, drag
  regions, accessories and overlays stay outside: on iOS a SwiftUI gesture on a
  container also sees touches on the platform views inside it, which would turn a drag
  in an edited text view into a move of its content.
- Evidence after the fix, iPad simulator (InkLab, synthesized touches): a corner drag
  resizes a content selected by a tap and one selected by the app (one `.resize` edit);
  a tap on empty space deselects; a body drag moves; a drag on empty space selects by
  rectangle; a double tap edits a text box, typing enters text, a drag inside the
  edited text box does not move it, a tap outside ends editing. The same corner drag
  resizes a container in an app's board, from a bottom and a top corner. macOS: the full
  suite passes (277). Not covered by an automated test: the package has no iOS touch
  synthesis.

Not measured: the per-frame cost of the affordance views with a selected content or
connector (the benchmark pans with nothing selected). Not run on iOS: joint handles,
ports and the table editing UI (resize is, see the iOS affordance fix above).

Notes: the table's header bars and buttons are inside the table's view, so they scale
with the zoom and show while the table is edited; an app that wants them on selection
makes the table edited when it is selected, or draws its own in `noteAffordances`.

---

# NoteCore — Stage 3j Contract (Merged Cells and Cell Ranges)

Status: contract for implementation (2026-11-29). A table can merge a rectangle of
cells into one cell, as in Keynote and Numbers. The table owns the data, layout,
drawing, hit testing and navigation of merged cells; the editing context offers
selecting a range, merging it and unmerging; the standard UI uses them.

## Public contract (additions)

```swift
public struct NoteTableCellRange: Sendable, Hashable, Codable   // an inclusive rectangle
    init(_ a: NoteTableCell, _ b: NoteTableCell)                  // any two corners
    firstRow, firstColumn, lastRow, lastColumn; anchor; contains(_:); cellCount

NoteTableContent
    merges: [NoteTableCellRange]                                  // app-owned, normalized
    merge(_:) -> Bool, unmerge(containing:) -> Bool, mergedRange(containing:)

NoteTableEditingContext
    selection: NoteTableCellRange, selectionKind: SelectionKind, merges, range(of:)
    selectCell(_:), selectRow(_:), selectColumn(_:)
    extendSelection(to:), canMergeSelection, mergeSelection(), canUnmerge, unmerge()
```

## Data (TM)

- TM-1 A valid merge is inside the table, has at least two cells, lies entirely in the
  header rows or entirely in the body rows, and overlaps no other merge.
- TM-2 Covered cells are empty: only a merge's anchor (its top-left cell) holds text.
  `merge(_:)` keeps every non-empty text of the range, joined in reading order with a
  line break, in the anchor, and empties the other cells; it absorbs the merges the
  range contains and refuses (returns false, no change) a range that is invalid or
  partly overlaps a merge. `unmerge(containing:)` leaves the text in the anchor.
- TM-3 Writing a covered cell through the subscript writes its anchor.
- TM-4 Inserting a row or column inside a merge widens it; before it, moves it.
  Removing one inside a merge narrows it, and removing the anchor's row or column first
  moves the anchor's text to the cell that becomes the anchor; a merge left with one
  cell is removed.
- TM-5 Normalization (decoding, layout, every mutating helper) removes invalid merges —
  outside the table, single cells, crossing the header boundary (also after the app
  changes `headerRowCount`), and any overlapping an earlier merge in the array — and
  moves text left in covered cells into the anchor (TM-2). Data without `merges`
  decodes with none; a table without merges encodes without the key, as before.

## Layout and drawing (TL)

- TL-1 A merged cell's rectangle spans its rows and columns; its text wraps to the
  merged width.
- TL-2 Rows still fit single-row cells. A merge spanning several rows that needs more
  height than its rows have grows its last row by the difference; this holds when the
  table is fitted to a size too.
- TL-3 Grid lines are not drawn inside a merged cell.
- TL-4 `cell(at:)`, `cellRect(_:)` and `textRect(_:)` answer for the merge: a point in
  a covered cell is the anchor, and a covered cell's rectangle is the merged one.

## Editing (TE)

- TE-1 The focused cell is always an anchor or an unmerged cell; a focus on a covered
  cell (from the app's binding or a click) means its anchor.
- TE-2 Tab, Shift-Tab and Return skip covered cells: next and previous in reading order
  of the cells' anchors; below is the cell under the merge's last row, in the focused
  column.
- TE-3 A selection can be a cell, a rectangle from the focused cell to an extent cell,
  a whole row or a whole column. It grows until no merge crosses its border. The
  context reports the selection kind and, for a row or column, the requested index
  clamped to the grid. Focusing a cell collapses the selection to that cell's merge
  or the cell. Selecting a row or column moves text focus to its intersection with
  the previously focused column or row if that cell can take focus. Holding cells
  can be selected and preserve the current text focus. A cell, row or column selection
  belongs to the focus it was made with: when the focus moves otherwise (the app's
  focus binding, Tab, Return), it collapses to the focused cell's merge or the cell.
- TE-4 `mergeSelection()` merges the selection when it is a valid new merge (TM-1,
  more than one cell) and focuses its anchor; `unmerge()` unmerges the focused merge.
  The focused merge must be inside the selection. Both change the content through
  the table's binding, as other edits do.
- TE-5 The standard UI uses the context's actions. A click selects a cell, a drag
  selects a range, and a header click selects a row or column. The selection is
  highlighted. A button below the table's trailing corner merges the selection, or
  unmerges the focused merge.

## Verification plan

Unit tests for TM, TL and TE-1..TE-4 (data, layout and navigation are values and local
view state; no TLA+ model, as in Stage 2e). Each rule is checked to reject a mutant.
Window tests with real events (macOS) for TE-5. iPad simulator: the unit tests.

## Stage 3j verification (2026-11-29)

| Contract | Evidence |
|---|---|
| TM-1 refusals: a partial overlap, a single cell, outside the table, across the header boundary; a merge inside the header rows | `NoteTableMergeTests.refusals` |
| TM-2 merging keeps every non-empty text in reading order in the anchor, empties the rest, absorbs inner merges, takes any two corners | `NoteTableMergeTests.mergeKeepsText` |
| TM-2, TM-3 unmerging keeps the text; writing a covered cell writes the anchor | `NoteTableMergeTests.unmergeAndWrite` |
| TM-4 insert inside widens, before moves, after leaves; removing the anchor's row or column moves its text; one cell left removes the merge | `NoteTableMergeTests.insertAdjusts`, `.removeAdjusts` |
| TM-5 normalization drops invalid and overlapping merges (also after a header change) and moves covered text; older data decodes without merges, unmerged tables encode without the key, reversed corners decode in order | `NoteTableMergeTests.normalization`, `.coding` |
| TL-1, TL-4 merged rectangle, anchor under a covered point, text wrapped to the merged width | `NoteTableMergeTests.mergedGeometry`, `.wrapsToMergedWidth` |
| TL-2 a merge over rows grows its last row, also when fitted | `NoteTableMergeTests.spanGrowsLastRow` |
| TL-3 no grid line inside a merge; unmerged grids unchanged | `NoteTableMergeTests.gridSkipsMerges` |
| TE-1..TE-4 navigation skips covered cells; selections grow through chained merges; the context merges a valid selection, refuses one cell, an existing merge and the header boundary, unmerges, focuses the anchor of a covered cell | `NoteTableMergeTests.navigation`, `.selectionGrows`, `.contextActions` |
| TE-5 the standard UI: a drag selects (1, 0)…(2, 1), Merge merges it and typing goes to the merged cell, Unmerge splits it keeping the text | `NoteTableUIIntegrationTests.standardMerge` (real events, macOS; 3 runs) |
| TE-3 (2026-12-08, PR #1) cell, row and column selections through the context: a row or column grows across the merges it crosses, an index is clamped, a row and column across the header boundary does not merge, a holding cell is selected while the focus stays, Unmerge only for a merge inside the selection | `NoteTableUIIntegrationTests.customSelection` (macOS) |
| TE-3 (2026-12-08) a row or column selection collapses to the focused cell when the app moves the focus through its binding | `NoteTableUIIntegrationTests.appFocusCollapsesSelection` (red before: the row stayed selected) |
| TE-5 (2026-12-08, PR #1) the standard UI: a column header selects its column, a row header its row, a click back on a cell selects the cell | `NoteTableUIIntegrationTests.standardStructure` (real events, macOS) |
| Earlier table behavior unchanged | `NoteTableTests`, `NoteTableIntegrationTests`, `NoteTableUIIntegrationTests` (macOS); the package's non-window tests on the iPad simulator (176 + 25 + 7) |
| Mutants: absorbing, covered writes, widening, text moving with the anchor, the header rule, covered text, the encoding, span growth, grid gaps, anchor hit test, Tab skipping, Return under the span, repeated growth, the header rule in the context, anchor focus, merged wrap width, the editor's identity, the drag, the Merge and Unmerge buttons — 20 of 20 fail the tests | |

Found by the window test: after Merge, typing did not reach the merged cell. The button
press gave the keyboard focus to the surface, and the editor was kept because the
focused anchor did not change. The editor's identity is now the focused cell's range, so
Merge and Unmerge make a new editor that takes the focus (`standardMerge`, red before;
mutant fails).

Not run: the other window suites that host tables (connectors to table rows, Flow, ink,
extension points; their tables have no merges, and an unmerged table lays out and draws
the same lines as before, `gridSkipsMerges`), the table UI on iPad with touches, and the
pan benchmark with tables (an unmerged table adds one empty-array lookup per cell to its
layout).

# NoteCore — Stage 3k Contract (Slots: a Content in a Place of Another)

Status: implemented and verified (2026-12-04). A content can offer places, slots, that
hold other contents of the note: a table's cells are slots. A held content stays a content
like any other (its own view, selection, ports, connectors, live view and edits); the slot
only decides where it is. The note knows names and rectangles, never what a held content
is: what may be held, when, and what it means are the app's.

```text
content view ── declares slots (name, rectangle, what it holds) ──▶ note
app          ── declares which name each content is held under ───▶ note
note         ── reports the frames held contents need, and drops into slots ──▶ app
```

## Public contract (additions)

```swift
NoteSlot(name:frame:holds:accepts:)                 // a place, in the view's coordinates
@Environment(\.noteContentSlots) var declareSlots    // declareSlots?([NoteSlot], size:)
NoteContents.heldAs { element -> String? }           // the name its parent holds it under
NoteContents.fillsSlots { element -> Bool }          // may be dropped into a slot
NoteEdit.fitSlots([NoteFrameChange])                 // frames held contents need
NoteParentChange.slot                                // the slot a content was dropped into
NoteSelectionContext.dropSlot                        // where a release would land

NoteTableContent
    held: [NoteTableHeldContent]                     // name, cell, aspect ratio
    hold(_:at:aspectRatio:) -> Bool, release(_:), setAspectRatio(_:of:)
    heldContent(at:), cell(holding:), canHold(at:)
    geometry(font:style:) -> NoteTableGeometry       // cell rectangles without a view
NoteTable(content:..., acceptsContents:)
NoteTable.slot(row:column:), NoteTable.cell(ofSlot:)
```

## Slots (S)

- S-1 A declaration replaces the content's previous one, is kept while its view is not
  resident and is dropped with the content, as ports are. Slots scale with the frame until
  the view declares again.
- S-2 A content is held when its parent (G-1) declares a slot whose `holds` is the name the
  content is declared `heldAs`. Its frame is that slot's rectangle in the parent's frame.
  When the app's frame differs (tolerance as F-2), the note reports every differing frame
  of the pass in one `fitSlots`. It is not an operation of the user. A rotated parent holds
  nothing. While the parent's frame has another size than its slots were declared at (the
  app changed it and its view has not declared again), nothing is compared: the slots of
  another size are not places of this frame.
- S-3 Frames are compared once after every change of the app's data and every slot
  declaration, after the view update they happen in; no such change is missed, also when
  several happen in one frame. A report is repeated only after the app's frame or the slot's
  frame changed, so an app that declines is not asked again. A content that is, or whose
  parent is, in an active drag or resize is compared after it ends. A read-only note
  reports none (RO-1).
- S-4 Releasing a drag that moved puts each moved root declared `fillsSlots` whose center
  is in a slot that accepts and holds no present child of that content into it: the move
  edit's parent change carries the content as `after` and the slot's name, also when the
  parent stays the same. The front-most such content that is not moving, pinned or a
  descendant wins; a slot takes one content per release. Slots come before containers
  (G-3). A root released in the slot that holds it keeps its place (no parent change).
  Released elsewhere, G-3 applies.
- S-5 While a drag would end in a slot, `NoteSelectionContext.dropSlot` is that slot on
  screen; the standard decoration outlines it.
- S-6 Nothing else changes for a held content: hit testing finds it before its parent
  (G-5), it moves and is deleted with it (G-2, G-4); drawing stays in data order, the app
  keeps it after its parent.

## Tables (TS)

- TS-1 A cell holds at most one name and a name is held once. `hold` refuses (false, no
  change) a cell that is outside, already holds, or has text, a name already held, and an
  aspect ratio that is not finite or not positive. A covered cell means its merge's anchor.
- TS-2 Writing text into a holding cell changes nothing.
- TS-3 Inserting moves held names with their cells. Removing a row or column releases the
  names of its cells, except a merge's anchor that survives the removal, which keeps its
  name. The contents themselves are the app's: the note only no longer places them.
- TS-4 `merge` refuses a range with two held names, or with one and any text; the anchor
  keeps the name of a range with one. Unmerging leaves the name in the anchor.
- TS-5 A held content fills its cell, inside `NoteTableStyle.heldContentPadding` (none by
  default; the text's `cellPadding` does not apply). The cell needs the height its aspect
  ratio gives at that width, plus that padding; a merge over rows grows as for text (TL-2).
- TS-6 Normalization drops a name outside the table, held twice, in a cell that already
  holds, with an invalid ratio, or in a cell with text (text is never lost). Data without
  `held` decodes with none; a table without held names encodes without the key, as before.
- TS-7 A table declares one slot per holding cell (its content's rectangle, TS-5) and,
  with `acceptsContents`, one accepting slot per cell without text or a name. A table
  without either declares none.
- TS-8 Editing: a holding cell takes no focus (Tab, Shift-Tab, Return, clicks and the app's
  focus skip it). The edited table is drawn above the Canvas (Z-4), so it leaves its
  holding cells' contents unpainted, in the shape of `NoteTableStyle.heldContentCornerRadius`
  (the app draws the contents, so it draws their corners): the contents in them show through, where they are.

## Verification plan

Unit tests per rule, each rejected by a mutant. Window tests (macOS): S-2 and S-3 on a
real table that grows, S-4 with real drags, TS-8 by pixels. The table pan benchmark for
tables without held names (no slot work). No TLA+ model: the interaction machine keeps its
states; only the drop target of a release carries a slot.

## Stage 3k verification (2026-12-04)

| Contract | Evidence |
|---|---|
| S-1 scaling, S-2 needed frames, S-4 accepting, occupied, taken, locked and rotated | `SlotPlacementTests` |
| S-2, S-3 a held content follows a growing row, a moved table and a wider column; nothing is reported at rest; a declined report is not repeated; read-only | `NoteSlotIntegrationTests.follows`, `.declined` |
| S-2, S-3 the app changes a table, its frame and its contents' frames together, six times: no report, every content in its cell (0.4.0 sent contents to places of the old layout and could leave them there) | `NoteSlotIntegrationTests.changedTogether`, `SlotPlacementTests.frames` |
| S-4 in, within, to the next cell and out by real drags; a cell with text and a content not declared `fillsSlots` change nothing | `NoteSlotIntegrationTests.dropInAndOut` |
| S-5, S-6, TS-8 pixels while the table is edited | `NoteSlotIntegrationTests.dropSlot`, `.carries`, `.visibleWhileEdited` |
| TS-1..TS-8 | `NoteTableHeldTests` |
| Mutants: 15 tried, 14 rejected at once; the survivor (a slot that does not accept) is now rejected by `SlotPlacementTests.landing` by its assertion (not run again as a mutant). They ran before the padding and corner radius were added | |
| Earlier behavior, after the padding and corner radius of held contents were added | `swift test` (macOS): 328 + 29 + 7 tests pass; iPad simulator: 201 + 32 + 7 tests pass, both with `changedTogether`'s fix |
| Table pan, 2,000 tables, two runs each, p95 at 16 admissions | before 10.6 and 11.6 ms, after 11.7 and 11.9 ms; medians 0.35–0.38 and 0.40 ms |

Not verified: real fingers on an iPad; `heldContentCornerRadius` by pixels.


# NoteCore — Stage 3l Contract (Frame Motion)

The app lays its contents out, for example after a drop, and the contents go to their new
frames instead of appearing there.

- M-1 `noteFrameAnimation(_:value:)`: frames that the app changes together with another value
  of its own are moved to, from where the contents are drawn, by a spring or evenly, and end
  exactly at the app's frames, at the latest after 2 s. The first value moves nothing; frames
  changed without another value are drawn at once. Only drawing follows: the app's frames hold
  at once for hit testing, edits (`before`), rectangle selection and the index. What moves
  where and why is the app's.
- M-2 A motion starts where a content is drawn and, with a spring, at the speed it has: at its
  frame at rest, on the way of a running motion (which it replaces), or where the operation
  that caused the change left it, at the pointer's speed over its last 80 ms (at most 2,500
  points a second; none when it had stopped), so a dropped content goes from the drop to its
  place.
- M-3 Origins move. A size moves with it only for elements the app declares `animatesSize`,
  which do not bounce; another content has its new size at once. A content on its way is
  drawn with its descendants above it, as while it is resized. Connectors, selection,
  accessories and live views follow what is drawn.
- M-4 While the user operates, and with reduced motion, everything is drawn at the app's
  frames. A press during a motion acts on the app's frames. (Changed by Stage 3n MD-2: while
  the user drags, the contents that do not move with the drag still move.)
- M-5 A document switch, or the surface going away, ends the motion.

## Stage 3l verification (2026-12-04)

| Contract | Evidence |
|---|---|
| M-1 on the way and at the end (pixels), the app's frames meanwhile, no motion without a new value or for the first one; M-2 from the drop; a second change replaces the first; M-3 descendants above a content whose size moves; M-4 a drag during a motion | `NoteFrameMotionTests` (real `Note`, window events) |
| M-1 springs (fast at once, past the place and back, exact end), M-2 speeds kept, M-3 sizes | `FrameMotionTests` |
| Mutants: no descendants above a content, not from the drop, not from the way, no motion — all rejected | |
| Earlier behavior | `swift test` (macOS): 337 + 29 + 7 tests pass; iPad simulator: 205 + 32 + 7 tests pass |

Not verified: reduced motion by pixels; real fingers on an iPad.


# NoteCore — Stage 3m Contract (App-Driven Moves)

An app goes on with a drag that the note cannot: the document it began in is no longer shown.
Which document is shown, when, and what is moved between documents is the app's.

- AM-1 `NoteMoveController`, attached with `noteMoveController(_:)`: `begin(_:at:)` starts a
  move of contents the note shows, with their descendants (G-2, not locked ones), `move(to:)`
  moves it. Only while no interaction is active, and not in a read-only note. It is drawn,
  snaps and lifts as a pointer's move; the selection stays. The pointer, a claimed input and a
  two-finger gesture neither move, end nor cancel it (as CN-3 for drafts).
- AM-2 `end()` drops it as a release does (containers, slots) with one `.move` edit, also when
  it has not moved: the app may have put the contents there for it.
- AM-3 `cancel()`, a document switch, the surface going away and the app's data changing under
  it (as for a pointer's move) end it without an edit.
- AM-4 A document switch ends the interaction of the document no longer shown at once, also
  where the platform keeps its view until the touch ends (iOS): its release edits nothing.

## Stage 3m verification (2026-12-04)

| Contract | Evidence |
|---|---|
| AM-1, AM-2, AM-3 rules | `AppMoveMachineTests` |
| AM-1, AM-2 on a real `Note`: a drag goes on in the next document, drawn at the pointer, dropped into a container there; AM-3 cancel and switch | `NoteMoveControllerTests` (window events, macOS) |
| AM-4 macOS | `NoteMoveControllerTests.goesOn`, `NoteDocumentIntegrationTests` |
| Mutants: the pointer moves the app's move, its release ends it, an unmoved end reports nothing, a second begin answers true — all rejected | |
| Earlier behavior | `swift test` (macOS): 342 + 29 + 7 tests pass; iPad simulator: 205 + 32 + 7 tests pass |

On the iPad simulator an app that switches documents during a touch (there and back to the
first) got one edit, the app's. Not verified: AM-4 on iOS by an automated test or with the fix
taken out; real fingers on an iPad.


# NoteCore — Stage 3n Contract (Move Drafts and Motion During a Drag)

An app shows, while contents are dragged, where the other contents will go when they are
dropped (for example a group that makes room for a card, as icons do on a home screen). What
goes where is the app's; the note tells it what a release would do and draws the others moving.

- MD-1 `NoteMoveController.draft`: while contents are moved (the pointer's move or the app's,
  AM-1), what a release would report now: the moving contents with their frames at the press
  (`before`) and now (`after`), and the parent changes the drop would make (G-3, slots), the
  same as the `.move` edit of a release at that moment (a pointer's unmoved release reports no
  edit). Nil when nothing is moved or the controller is not attached. Observable on every
  change, as `NoteConnectionController.draft` (CN-3).
- MD-3 (2026-12-08) The draft of the pointer's move gives the pointer's world point
  (`pointer`): where the person means to put what they drag, which an app that lays contents
  out reads rather than the dragged frames (their center may be far from the pointer when a
  large content is grabbed at its edge). It is the press point plus the pointer's way, not
  snapped (SN-1 snaps the frames only). Nil for the app's move (AM-1): the app knows its own
  point.
- MD-2 (changes M-4, 2026-12-08) While the user drags, contents that do not move with the drag
  go to frames the app changes with its value (M-1, M-2), below the dragged contents; the
  dragged contents and their descendants follow the pointer and are never moved by a motion.
  During other operations (resize, rectangle selection, connection drafts, joints), and with
  reduced motion, everything is drawn at the app's frames, as before. Hit testing and drop
  targeting use the app's frames.

## Stage 3n verification

| Contract | Evidence |
|---|---|
| MD-1 | `NoteMoveDraftTests` (window events, macOS) |
| MD-3 | `NoteMoveControllerTests.draft` (window events, macOS), `appDraft` (nil); a snapped drag's pointer is not tested |
| MD-2 | `NoteFrameMotionTests.duringDrag` (pixels, window events, macOS) |


---

# NoteCore — Stage 3o Contract (Table Selection Apart from Text Editing)

User (2026-12-08): "選択状態とフォーカスは別のはず … 行、列を選択した時にTextFieldにフォーカス
されるようになっていますがこれは求めている挙動ではありません。セルをダブルタップした時のみ編集可能
にすべきです。" The chosen flow is Keynote's: a click on a table selects it and shows its row and
column controls; clicks and drags inside it select cells, rows and columns; only a double click
or double tap on a cell edits that cell's text.

While a table is edited (E-2) it is the note's one content taking input (T-4): its own view takes
presses and keys. Inside it, what is selected and whether a cell's text is being edited are two
states; selecting never starts text editing.

- TT-1 `NoteContents.editsOnTap(_:)`: a tap (T-1, count 1) without Shift or Command on an
  editable content (E-2) that the condition holds for makes it the edited content and the only
  selected one, as a double click does, unless other contents are still selected after the tap
  (a note without a selection binding has none). The content sees the tap's point as `noteEditingStartPoint`
  and `noteEditingStartTapCount == 1`; a double click gives 2; editing the app started gives
  nil for both. A press that moves the content is no tap and starts no editing. The note's
  model (E-1..E-3) is unchanged: the transition is the double click's with the stricter
  condition that the tap is not additive and leaves no other content selected.
- TT-2 The note gives the edited content's editing UI the system's count of the latest press on
  the note (`NoteTableEditingContext.pressCount`): the host's click count on macOS and the tap
  count on iOS (Stage 3g G-3), including presses on the edited content's own view. An editing
  UI reads it in its tap handler to tell a double tap from a tap. The first press of a double
  click on a table that is not edited yet is the note's (TT-1 edits it on that tap); the second
  lands on the table's view with count 2.
- TT-3 `NoteTableEditingContext`: `focused` is the active cell, from which a range extends and
  Tab, Shift-Tab and Return move; it always exists while the table is edited. `isEditingText`
  says whether the active cell's text editor is shown; `editor` is that editor while
  `isEditingText` and an empty view otherwise, and `table` skips the active cell's text only
  while `isEditingText`. `editText(_:)` focuses a cell and shows its editor; `endTextEditing()`
  hides it and keeps the selection.
- TT-4 `selectCell`, `selectRow`, `selectColumn`, `extendSelection`, merge and unmerge end text
  editing. `focus(_:)` (Tab, Return, the app's binding) keeps it as it is: Tab from an edited
  cell edits the next one.
- TT-5 Text editing starts on: a double-click start (`noteEditingStartTapCount == 2`) in the
  cell under the point, or in the app's focus when it set one (UI-8); `editText(_:)`. A tap
  start (count 1) and an app start (nil) select the cell under the point, or the app's focus,
  or (0, 0), and edit no text.
- TT-6 `NoteTable.standardCommands`: Escape in the cell editor ends text editing; the table
  stays edited with the cell selected, and the note's host takes the keys back. Escape while no
  text is edited reaches the note and ends editing (E-2). Delete while the table is edited is not the note's (the machine deletes nothing
  while editing): with cells selected and no text edited, it deletes nothing.
- TT-7 The standard UI (`NoteStandardTableEditing`): a tap on a cell selects it; a tap whose
  `pressCount` is 2 or more edits the cell's text; a drag selects a range; a column name or row
  number selects that column or row; none of them edits text. The ring marks the active cell,
  the tint the selection. The corner control at the column and row bars' meeting point is the
  table's drag region (T-5): dragging it moves the table (and ends editing); it no longer ends
  editing on a click.

Supersedes: the Stage 2e "Click a cell → active cell := that cell" row (a click selects; the
active cell's text is edited only by TT-5); UI-6's "a tap focuses a cell" and "a corner button
that ends editing"; UI-8's "editing starts at the cell under the double-click point" (now
TT-5); TE-3's "Selecting a row or column moves text focus" (it moves the active cell, TT-4).

## Stage 3o verification (2026-12-08)

| Contract | Evidence |
|---|---|
| TT-1, TT-5 a click on a declared table edits it with the clicked cell active and no text edited; typing changes no cell | `NoteTableUIIntegrationTests.tapEditsTable` (real events, macOS) |
| TT-1 a drag on an unedited table moves it and edits nothing; a click on an undeclared table only selects it | `NoteTableUIIntegrationTests.dragAndUndeclared` |
| TT-2 a double click on a cell of an unedited table (the table shown between the clicks) edits that cell's text | `NoteTableUIIntegrationTests.doubleClickFromUnedited` |
| TT-3, TT-4, TT-7 a click selects a cell and edits no text, a double click on it edits it; a column header selects the column with no text view first responder and typing changes no cell; Merge then a double click edits the merged cell | `NoteTableUIIntegrationTests.standardClickSelects`, `.standardStructure`, `.standardMerge` |
| TT-6 Escape stops the text (the table stays edited, typing changes nothing), a second Escape ends editing; Tab and Return keep editing text | `NoteTableIntegrationTests.cellEditing`, `NoteTableUIIntegrationTests.customUI` |
| TT-7 the corner grip moves the table by the drag with one move edit and ends editing | `NoteTableUIIntegrationTests.standardStructure` |
| TT-1 the machine: a plain tap edits and selects only the content; an additive tap, one that leaves others selected, and a tap on the edited content do not; a note without a selection binding edits | `InteractionMachineTests.tapEdits` |
| Earlier contracts | all 357 NoteCore tests pass (macOS); the iOS simulator build succeeds |
| Mutants: selecting edits text; a single tap edits text; `editsOnTap` ignored; the keys not returned after Escape — 4 of 4 fail the tests | |

Not verified: two quick clicks at different cells (the system's click count decides; synthesized
events carry the count they are given); iOS taps on a device or simulator (the host's tap count
path is Stage 3g's).

# NoteCore — Stage 3p Contract (Table Controls at Screen Size, the Corner Selects the Table)

Asked 2026-12-08 by the person, on the standard table UI: "テーブルのアフォーダンスが小さすぎて
使いにくい。左上の原点は選択したらテーブルを選択したことになるべきだし。行を増やすのは横方向でいい
が、列を増やすのは縦方向にUIを持たせるべきだろ。" The controls were 14 points of the table's own
space, so they shrank with the zoom; a click on the corner did nothing; the column buttons lay
side by side like the row buttons.

- TP-1 `EnvironmentValues.noteViewportZoom`: the note gives every content's live view the
  viewport's zoom (1 outside a note). A content reads it only for what keeps its size on the
  screen; the content itself is drawn at the zoom as before.
- TP-2 `noteDragRegion(onTap:)`: a press on the drag region (T-5) that ends without moving is a
  tap; the note counts it for that content (`noteDragRegionTaps`) and the content's `onTap`
  runs on the count's change, with the view's current state. A drag moves the content as
  before (T-5) and is no tap.
- TP-3 `NoteTableEditingContext.selectTable()` and `SelectionKind.table`: the whole table is
  selected: every cell is in the selection, the active cell stays where it was, no text is
  edited (TT-4). Like a row or column selection it holds while the active cell stays.
- TP-4 The standard UI (`NoteStandardTableEditing`) keeps its controls at a size on the screen,
  whatever the zoom (TP-1), and every control is one size: the column bar, the row bar, the
  corner and each − / + button are 28 points thick, with names at 12 points, 6 points from the
  table. The column buttons sit on the column bar's line and the row buttons in the row bar's
  column, so nothing stands out of the bars' lines (2026-12-08, the person, on bars of 22 and
  buttons of 28: "サイズもあってない").
- TP-7 The buttons are Liquid Glass (`glassEffect`, interactive): the corner, the − / + buttons
  and Merge, the corner tinted while the table is selected (2026-12-08, the person: "UIは
  リキッドグラスにすると言っているはずだし"; the first version drew outlines). The column and row
  bars are not: each name is a gray cell with a hairline border, darker while selected, as
  before (the person, on bars made glass: "テーブルの行と列までそれにしてどうするんだよ。そこは
  今まで通りでいいだろ").
- TP-5 Its corner selects the table on a tap (TP-2, TP-3) and moves it on a drag (TT-7); while
  the table is selected every column name and row number shows selected, and the tint covers
  the table.
- TP-6 The column buttons stand side by side to the right of the column bar, the row buttons one
  above the other below the row bar (2026-12-08, the person, on the first version, which had
  the column buttons one above the other and the row buttons side by side: "逆だろ"; chose to
  swap the directions and keep the places).

- TP-8 An edited table draws its grid and text at the screen's resolution at any zoom: the
  table's drawing is made at its size on the screen (its size × `noteViewportZoom`) and placed
  at 1 / zoom, so the note's zoom shows it pixel for pixel. Before, it was drawn at its own size
  and the live view's zoom stretched or shrank that picture, so a table went blurred the moment
  it was selected (2026-12-08, the person: "なぜかテーブルがボケている … 選択してアフォーダンスを
  表示した瞬間に滲みます。選択していなければ鮮明です"; measured with the text's sharpness against the
  table at rest: 0.34 at zoom 1.3, 0.77 at 0.8).
  The controls' text (the bars' names, Merge / Unmerge) is laid out at its type size on the
  screen and shown at 1 / zoom for the same reason: laid out at 12 / zoom points, it was drawn
  small and enlarged, blurred at high zooms (seen at 3.5).

Supersedes: TT-7's "the corner … no longer ends editing on a click" (a click now selects the
table); Stage 3i UI-6's sizes of the bars and buttons.

## Stage 3p verification (2026-12-08)

| Contract | Evidence |
|---|---|
| TP-2, TP-3, TP-5 a click on the corner selects the whole table, keeps the active cell and editing; a drag on it moves the table | `NoteTableUIIntegrationTests.standardStructure` (real events, macOS) |
| TP-1, TP-4 at zoom 0.5 the column +, the row − and the corner are hit at their 28-point screen places | `NoteTableUIIntegrationTests.controlsAtScreenSize` |
| TP-6 the column buttons on the column bar's line, the row buttons in the row bar's column | `standardStructure`, `controlsAtScreenSize` (their clicks land only there); window captures at zoom 1 and 0.6 |
| TP-7 glass on the corner and the buttons, gray cells for the bars | window captures (`screencapture -l`; `cacheDisplay` draws no glass) |
| TP-8 the edited table's text is as sharp as the table at rest | Auteur's table card captured edited and at rest, mean squared Laplacian of the body text, edited ÷ at rest: zoom 1.3 0.34 → 0.99, zoom 0.8 0.77 → 1.01, zoom 1.0 (whole and fractional offsets) 1.01 / 1.06 before and after |
| TP-8 the controls' text | captures at zoom 3.5, 1 and 0.5: the names sharp and the bars 28 points on the screen at each (at 3.5 the names were blurred before) |
| TP-8 a large table | a 1200 × 2400-point table edited at zoom 3.5 (the most Auteur allows) draws its grid and text, at its top and its middle |
| Earlier contracts | all 363 NoteCore tests pass (macOS); the table UI suites again after the controls' text change; iOS build |

Not verified: TP-8 by an automated test (the measure needs a window capture); iOS taps on the
corner and the buttons.

---

# NoteCore — Stage 3q Contract (A Text's Lead Paragraph)

Status: contract for implementation (2026-12-09). An app whose card shows a title above its
body (Auteur's note cards) edits both in place, in one text, as they look (the person:
"テキストの入力はKeynoteのように直接したい"; chosen: "表示と同じ見た目"). Two text boxes
in one content cannot: each editor takes the focus when it joins the window.

## Public contract (additions)

```swift
public struct NoteTextLead: Sendable, Equatable {
    public var font: Font
    public var color: Color?          // nil: the label color
    public var spacingAfter: CGFloat  // between the lead and the next paragraph
    public init(font: Font, color: Color? = nil, spacingAfter: CGFloat = 0)
}

NoteTextBox(text: $text, font: .body, color: .secondary, insets: insets,
            prompt: "Title", sizing: .fitHeight,
            lead: NoteTextLead(font: .headline, spacingAfter: 6))
```

## Rules

- TL-1 The lead paragraph is the text up to and including the first line break (all of it
  when there is none). It is drawn, measured and edited in the lead's font and color,
  followed by `spacingAfter`; the rest in the box's font and color. The display, the fit
  measurement and the editor (macOS and iOS) use the same attributes, so the editor shows
  the text where the display drew it and a fitting box takes the same height in both.
- TL-2 Typing a line break in the lead moves the text after it into the body; deleting the
  lead's line break joins the next paragraph into the lead. Text typed at a caret takes the
  attributes of the paragraph the caret is in (after the lead's line break: the body's).
- TL-3 While an input method composes (marked text), the editor sets no attributes and no
  typing attributes; they are set when the composition is committed, so composing is never
  interrupted. Nor does it write the app's text back while composing: the binding has not
  been told the marked text yet, and before this stage a re-render during a composition
  (a frame change, any update) replaced the text and ended it (found by
  `NoteTextLeadTests.composition`).
- TL-4 An empty box draws its prompt in the lead's font (secondary), and needs one line of
  the lead's height.
- TL-5 A box without a lead behaves as before (Stage 2d, TextKit 2).
- TL-6 While the editor holds no text (marked text counts as text), it shows the prompt
  where the display draws it, in the display's attributes (TL-4); it takes no events and
  goes as soon as anything is typed or composed. Added 2026-12-09: before, the prompt was
  drawn only by the display, so an empty box being edited showed nothing at all (found by
  Auteur, a picture card's empty title).

## Verification (2026-12-09)

| Rule | Evidence |
|---|---|
| TL-1 | `NoteTextLeadTests.layout`: a 24 pt bold lead over 13 pt body measures the lead line, `spacingAfter` and the body lines; a lead with no body measures the lead line alone (28.0), no spacing after a last paragraph. Auteur's note card, display and editing captured on a dark Canvas at zoom 1 and 2: the title and the body start at the same place |
| TL-2 | `NoteTextLeadTests.typing`: in a window, typing after the lead's line break takes the body's font, in the lead the lead's |
| TL-3 | `NoteTextLeadTests.composition`: marked text survives a re-render (red before the fix, green after) |
| TL-6 | `NoteIOSInputTests.emptyEditorPrompt` (iOS) and `NoteTextLeadTests.prompt` (macOS) cover first display, typing and clearing. The macOS test also covers marked text. |
| TL-4, TL-5 | The full `NoteCoreTests` (367 tests, 64 suites) pass on macOS; the package builds for the iOS Simulator. The iOS editor's fit and composition are compiled, not run |

---

# NoteCore — Stage 3r Contract (A Table Entered with Nothing Selected)

Status: contract for implementation (2026-12-09). A click on a table showed its bars and also
a ring and the column's and row's names selected around the clicked cell, so a table the
person had only selected looked as if a cell were selected (the person: "テーブルを選択して
セルを選択してない時にセルが選択状態になっている"). In Keynote the first click selects the table
and a second click a cell; the corner selects every cell, which is a third state.

## Public contract (changes)

```swift
public struct NoteTableEditingContext {
    public let selection: NoteTableCellRange?          // nil: nothing in the table is selected
    public let selectionKind: SelectionKind?           // nil exactly when `selection` is nil
}
```

## Rules

- TN-1 A tap start (`noteEditingStartTapCount == 1`) and an app start (nil) without the app's
  focus select nothing in the table: `selection` and `selectionKind` are nil. The active cell
  still exists (TT-3): the cell under the tap, or (0, 0), from which a drag, Tab or a later
  selection starts; no text is edited.
- TN-2 A double-click start edits the text of the cell under the point (TT-5); a start with the
  app's focus selects that cell (UI-8). Both select a cell as before.
- TN-3 Nothing stays selected until a selection (`selectCell`, `selectRow`, `selectColumn`,
  `selectTable`, `extendSelection`), `editText` or a focus move (`focus(_:)`, the app's
  binding), each of which selects what it did before.
- TN-4 With nothing selected, `canMergeSelection` and `canUnmerge` are false.
- TN-5 The standard UI draws the ring around the active cell only while a cell or a range is
  selected, or a row or a column (as before): not while nothing is selected and not while the
  whole table is (the corner selects every cell, none of them in particular). With nothing
  selected no name in the bars shows selected and no tint is drawn.

Supersedes: TT-5's "A tap start (count 1) and an app start (nil) select the cell under the
point, or the app's focus, or (0, 0)" (they make it the active cell and select nothing);
TT-7's "The ring marks the active cell" (TN-5).

## Stage 3r verification (2026-12-09)

| Rule | Evidence |
|---|---|
| TN-1, TN-4, TN-5 | `NoteTableUIIntegrationTests.clickSelectsNothing`: a click enters a header-less table with the clicked cell active, `selection` and `selectionKind` nil, no Merge, no ring (pixels); a second click selects the cell and rings it; the corner selects the table with the active cell kept. Red before the change (the first click selected the cell and drew its ring). `tapEditsTable` asserts nil after the click |
| TN-5 (whole table) | `NoteStandardTableEditing.showsRing`: false for nil and `.table`, true for a cell, range, row and column (`cacheDisplay` draws the corner-selected state black, so no pixels); Auteur's table card captured with `screencapture -l` after a click (no ring), a second click (the ring) and the corner (the tint, no ring) |
| TN-2, TN-3 | `doubleClickFromUnedited`, `standardClickSelects`, `standardStructure`, `customSelection`, `appFocusCollapsesSelection` unchanged and passing; the table suites (56 tests, 8 suites) pass on macOS |

---

# NoteCore — Stage 3s Contract (A Drag Above the App's Views)

Status: implemented (2026-12-15). Package requirement R-LAYER-4. The app puts
its own views over a note (Auteur: a Timeline bar the person drags cards onto, a dock of
Canvases); a card dragged over them went under them, because everything the note draws is
inside its view and its surface is hosted in a view of its own (`SurfaceInputHost`), so no
order inside the note can put a content above a view outside it.

## Public contract (additions)

```swift
extension View {
    /// Draws, above this view, the contents being dragged in the notes inside it.
    public func noteDragLayer() -> some View
    /// The same, showing the dragged contents through the app's style (DL-7).
    public func noteDragLayer<Style: NoteDragLiftStyle>(_ style: Style) -> some View
}

/// How a drag layer shows the contents it lifts, chosen by the app as a button style is.
@MainActor public protocol NoteDragLiftStyle {
    associatedtype Body: View
    typealias Configuration = NoteDragLiftConfiguration
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}

public struct NoteDragLiftConfiguration {
    public struct Content: View { /* the lifted contents as the note draws them */ }
    public let content: Content
    /// Their size on screen at the note's zoom, unscaled.
    public let size: CGSize
    /// Where they were pressed, in `content`'s frame.
    public let anchor: UnitPoint
}
```

The app applies it to the view that holds the note and the views a drag must go over; the drag
is drawn above all of them, inside the note's frame. Nothing else changes: the app's views take
the drag's drops and hover as before.

## Rules

- DL-1 What is lifted: the contents of a move (`.drag`, the person's or the app's through
  `NoteMoveController`), drawn at the pointer. Not lifted: contents on their way (MD-2), a
  resize, connectors (they stay under the app's views as they are under the contents, Z-1),
  and contents drawn by their live view at the time (L-2: a playing or edited content stays
  with its row, which is not moved between views). A move holding a content declared behind
  the connectors is not lifted (Z-3 draws connectors between its parts); it is drawn by the
  Canvas as before.
- DL-2 One drawer: a lifted content is never missing, and is drawn once once the layer shows
  its move. The Canvas leaves a move's contents to the layer only after the layer has drawn
  that move (it reports the move it shows, `SurfaceState.liftShown`); when the move ends, or
  the layer goes away, the Canvas draws them again. In the order that guarantees no gap, a
  pass may draw a content twice where the layer first shows it; none did in a real window.
  A note outside any layer, or a layer no note's drag reaches, changes nothing. Adding or
  removing the modifier changes the view's type, so SwiftUI makes the note again and its move
  ends (Stage 3f D-2).
- DL-3 The same drawing: the layer draws the lifted contents through the same chunk symbols,
  chunk context (selection, fit, ports, slots, live posters) and renderer as the Canvas, at
  the note's zoom, clipped to the note's frame. At the move's start (no travel) a lifted
  content shows the pixels it showed at rest; while it travels, its position is the Canvas's
  to within half a device pixel.
- DL-4 Cost: the layer builds its drawing when a move begins, when the viewport moves or the
  app's data changes during it, or when a lifted content's live presentation changes; a move
  frame changes only the layer's position. A move frame evaluates no content body (P2) and adds no rendering of the
  lifted contents. With no move, the layer reads no viewport, so a pan does not update it.
- DL-5 Input: the layer takes no press, hover or drop.
- DL-6 Nesting: the innermost layer takes the notes inside it; an outer layer does not draw
  them again.
- DL-7 The app's look (added 2026-12-15): how the lifted contents look while they move is
  the app's, through a `NoteDragLiftStyle` given to the layer; the note keeps nothing of it.
  The note gives the style the contents as it draws them, their size on screen and the point
  they were pressed at, and places the style's body centred on the contents, moving it with
  the drag outside the body: an animation in the body animates what the body changes, never
  the position. Without a style the contents are shown as drawn (DL-3). The body is evaluated
  when the style's value changes and on each move frame; the drawing it is given is not built
  or drawn again for either (DL-4), so a style that only transforms it (scale, opacity,
  shadow) costs no drawing. An app that reads the style's value in the body that declares the
  note declares the note again when it changes, which rebuilds the drawing once (DL-4, the
  app's data); reading it outside that body avoids it. Contents not lifted (DL-1) are not
  shown through the style.

## Design

| Part | Owner | Lifetime |
|---|---|---|
| `NoteDragLayer` (the modifier): reads the notes' lift sources and draws one `DragLiftView` per note above its content | `DragLayer/` | the app's view |
| `DragLiftSource`: the note's anchor and a builder of its lift view, published by `Note` (outside the hosted surface, so it reaches the app's tree); equal for the same note and app data, so a move frame does not change it | `DragLayer/` | value per `Note` pass |
| `DragLiftView`: reads the move from `SurfaceState`; places one `DragLiftCanvas`, shown through the app's style (DL-7, given by the layer), at the move's position | `DragLayer/` | while the note is inside a layer |
| `DragLiftCanvas`: one Canvas the size of the lifted contents at the zoom, drawing their symbol with `NoteRenderer`; `Equatable`, so a move frame skips it | `DragLayer/` | one per move (and zoom) |
| `SurfaceState.liftShown`: the move the layer shows (DL-2) | `Surface/` | per note |
| The lift plan (which contents, their start frames, the key of the move): one function used by both the surface and the layer, so they cannot disagree | `Surface/` | value per pass |

Per move frame: `NoteSurface` runs as before (P2), without the lifted symbol; `DragLiftView`
reads the translation and the viewport and changes one offset. The offset is rounded to the
device pixel grid from the content's position at the start (DL-3).

Not modelled in TLA+: DL-2 is one condition on two values the views read (the move's key and
the key the layer reports), checked in a real window at the begin, every frame, the end, a
cancel and the layer's removal.

## Verification plan

| Rule | Evidence |
|---|---|
| DL-1, DL-2, DL-5 | Window tests: a card dragged under an app view is seen above it with a layer and under it without; a translucent card is never drawn twice (its colour over white) nor missing at begin, frames, end, cancel and the layer's removal; a press on the app view still reaches it |
| DL-3 | Window test: at the move's start the pixels of the card equal its pixels at rest at zoom 0.5, 1 and 2 |
| DL-4 | `NoteCoreBenchmark/drags` with and without a layer at 20k dense: p95 within 8.3 ms, no content body per frame; the lift canvas renders once per move |
| DL-6 | Window test with two nested layers |

## Stage 3s verification (2026-12-15)

| Rule | Evidence |
|---|---|
| DL-1 | `NoteDragLayerTests.aboveTheBar`: a card moved over an app bar is blue over the bar with a layer and yellow without one; the bar shows where the card is not; the drop is one edit and the card is under the bar at rest. `pointerDrag`: the same for the person's drag with synthesized mouse events |
| DL-2 | `onceAndNeverMissing`: a card at half opacity read every pass at the begin, 10 frames, the end, a cancel and the layer's removal: never white, and drawn once after each settles; passes drawn twice: 0 |
| DL-3 | `samePixels`: the card's device pixels at rest and lifted at the start are equal at zoom 0.5, 1, 2 and at offset (10.25, 10.75), the card under the bar so the layer is the one drawing |
| DL-4 | `cost` (debug counters): 30 move frames evaluate and draw the lift canvas 0 times; a pan with no move does not touch it. `NoteCoreBenchmark/drags`, 20k dense, release, three runs alternating with the code before the change on the same machine (another process used several cores, so times varied about 2x between runs): no content body per frame with or without a layer; medians 3.4 to 5.6 ms with a layer against 4.0 to 8.4 ms without one and 6.7 to 8.4 ms before; p95 4.4 to 9.7 ms with a layer against 4.9 to 11.9 ms without one and 8.6 to 13.6 ms before. The 8.3 ms budget held in the quiet runs only, before and after alike. After DL-7 (the plain style in the path), two runs: p95 3.8 to 4.8 ms with a layer, 4.9 to 6.2 ms without, no content body per frame |
| DL-5 | `pressGoesThrough`: a click on the bar under a lifted card reaches the bar |
| DL-6 | `nested`: two nested layers draw a half-opaque card once |
| DL-7 | `style`: an app style scaling by 0.25 about the press point shows the card around the pointer, pressed at its centre and near its corner, and at zoom 2 with an offset, the bar showing where it was, and back at scale 1. `cost`: 10 changes of the style's value read outside the note's body, with move frames, evaluate and draw the lift canvas 0 times; read in the note's body, each change rebuilt it once |
| Other suites | `swift test`: 376 NoteCore tests, one failure, `LiveNodeIntegrationTests` L-3/L-4 at line 218, which fails the same way on the code before this stage |
| iOS | built through Auteur for the iPad simulator; not run on a device |

