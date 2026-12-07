# Ink — Requirements and Contracts (Stage I1)

Device evidence below names InkLab, an iPad harness app used for checks that need
hardware (Apple Pencil, a hardware keyboard, real fingers). It is kept outside this
repository.

Status: implemented (2026-11-28), except where section 11 says otherwise. The user's
requirements: Apple Pencil drawing on a `Note`, built on UIKit input without
PencilKit, in a module separate from NoteCore. Public API: `InkLayer`,
`Note.noteInk(_:strokes:onEdit:)`, `InkStroke`, `InkSample`, `InkColor`, `InkKind`,
`InkTool`, `InkInput`, `InkEraser`, `InkEdit`, `InkSplit`, `InkClaimedStroke`, `InkPencilAction`, `InkHover`,
`InkFormatError`, `InkRasterError`.

Source changes: `InkInput.erase(radius:)` (a whole-stroke eraser by radius) became
`InkInput.erase(InkEraser)` (2026-11-28): use `.erase(.vector(width: 2 * radius))`;
`InkEdit` gained `split`, so a `switch` over it needs that case.

UI/UX: [DESIGN.md](DESIGN.md). Rendering measurement:
[Verification/InkRendering](../../Verification/InkRendering/README.md). Package
requirements this refines: [SPEC.md](../../SPEC.md) R-LAYER-1, R-LAYER-3, R-INPUT-2,
R-INPUT-3, AC-5, O-INK, O-TOOLS, O-METAL.

## 1. Evidence

| ID | Source | Contributes |
|---|---|---|
| E-APPLE | Apple documentation read 2026-11-28 (UITouch, UIEvent, UIPencilInteraction, UIHoverGestureRecognizer, UIUpdateLink, CAMetalLayer, "Leveraging touch input for drawing apps", WWDC24 10118 / 10214) | Input facts in section 4 |
| E-MEAS | [Verification/InkRendering](../../Verification/InkRendering/README.md) | Rendering choice in section 5 |
| E-ERASE | Read 2026-11-28: PencilKit SDK 27.2 `PKEraserTool.h` and docs (`vector`: "removes an entire drawn line"; `bitmap`: "removes only those portions of the drawing it touches"; `fixedWidthBitmap` iOS 16.4, undocumented; width API iOS 16.4), a probe on iOS 27.2 (`fixedWidthBitmap` width 16.4…80.4, default 16.4, the system tool picker's eraser; `bitmap` reports no range), WWDC20 10148 (a pixel eraser masks strokes and splits them into independent strokes), Apple Developer Forums 660126 (the bitmap eraser's size followed the Pencil's altitude); Xournal++ `EraseHandler.cpp` / `ErasableStroke.cpp` (standard eraser: per-segment parametric intersection, pieces built from interpolated cut points and the interior samples, one undo action per drag); Rnote `trash_comp.rs` (split mode; hit test loosened by half the stroke width) | Section 4.1 |

Pressure, tilt, hover, double tap, squeeze, Scribble, lasso and a ruler are lower
priority here.

## 2. Module boundary

```text
App
 └─ SwiftNote (umbrella)
     ├─ Ink       stroke values, geometry, tile renderer, erase and hit queries,
     │            raster export; iOS: Pencil input (UIKit) and the live stroke layer
     ├─ Flow
     └─ NoteCore  surface; + world layers, input extensions, public hit test (2.1)
```

- I-MOD-1: NoteInk depends on NoteCore only through its public API. NoteCore does not
  import NoteInk.
- I-MOD-2: No target in the package imports PencilKit.
- I-MOD-3: UIKit input code lives in NoteInk (its iOS platform adapter). Ink's values,
  geometry and rendering build on macOS and iOS, so a Mac shows ink drawn on an iPad.
- I-MOD-4: An app that does not use Ink pays nothing for it in NoteCore (no ink state,
  no extra pass work).

### 2.1 What NoteCore must provide (Stage 2k, contracts in NoteCore SPEC)

| ID | NoteCore contract | Used for |
|---|---|---|
| N-LAYER-1 | A world layer: a value snapshot with a `nonisolated` draw closure that the Canvas pass calls in world space under the viewport transform, below or above contents. The pass reports the layer revision it drew. | Committed ink (I-R-1), the handoff (I-R-4) |
| N-INPUT-1 | iOS: a module attaches UIKit gesture recognizers and a screen-space UIKit overlay view to the surface host, and reads the viewport (world ↔ screen) at event time. | Pencil input (I-IN-1), live stroke (I-R-4) |
| N-INPUT-2 | An input extension can claim a touch type while it is active: NoteCore cancels its own running interaction silently and starts none from claimed touches. | Palm rejection, R-INPUT-2 (I-IN-6) |
| N-HIT-1 | Public hit test: the topmost content at a world point, and whether the app marks it as taking Pencil input (for example a widget). | Blocking (I-IN-7) |

## 3. Data (app-owned)

The app owns and persists its strokes, as with contents (package O-OWNER): Ink reads
them and reports changes as edits.

- I-D-1: `InkStroke` is a `Codable`, `Sendable` value with a stable `id`, a `tool`
  (kind: pen or marker; color, with an optional light/dark adaptive flag; width) and
  its samples. A stroke's world bounds are derived from its samples and cached by Ink,
  not stored.
- I-D-2: `InkSample`: world location, time offset from the stroke start, force
  (normalized 0…1, or absent for input without force), altitude, azimuth (unit vector),
  roll (absent when the Pencil has none). Missing sensor values are absent, never
  invented values presented as measured.
- I-D-7: A Pencil without pressure (Apple Pencil (USB-C)) reports force, estimated and
  then updated, as zero (InkLab probe, 2026-11-28: 937 updates, all 0). A stroke whose
  settled force values are all zero therefore has no force: it is committed with force
  absent (drawn with the fixed curve, I-R-8). The layer then knows the Pencil measures
  no force and draws the live stroke without force, so it is as wide as it will be
  committed (I-R-4). Force is still captured: a committed stroke with any force above
  zero tells the layer the Pencil measures force (another Pencil was paired). The first
  stroke after the layer is created, and the first after a change of Pencil, change
  width when committed. A stroke committed by the bounded wait (I-IN-4) with zeros
  still estimated has no force either, but teaches the layer nothing.
- I-D-3: The encoded format carries a version; decoding accepts older versions and
  rejects unknown future ones with a typed error. The same format on iOS and macOS.
- I-D-4: Tool width is given in screen points while drawing; the stroke stores world
  width = width / zoom at the stroke's start, so a stroke looks as wide as the tool
  while it is drawn.
- I-D-5: Edits, one per user operation (package R-UNDO-1): `add(stroke)` for a stroke,
  `erase([stroke])` for one stroke-eraser drag (with the full strokes, so undo restores
  them), `split([InkSplit])` for one pixel-eraser drag (each touched stroke with its
  full value and the pieces that replace it, I-E-5). Unchanged results emit nothing.
  Ink registers no undo.
- I-D-6: Stroke identity is by `id`, never by array index (an index goes stale when
  strokes are added or removed). A stroke's value does not change under the same `id`: changing
  a stroke is an erase and an add.

## 4. Input (iOS, UIKit)

Facts used (E-APPLE): coalesced touches give every sample since the last event (up to
240 Hz for Pencil) and must be read while handling the event; predicted touches must
be discarded at the next event; force, altitude, azimuth, location and roll can be
estimated and updated later, keyed by `estimationUpdateIndex`, and
`touchesEstimatedPropertiesUpdated` also fires when an update is no longer expected;
some values may stay estimated forever; `preciseLocation(in:)` is for drawing only;
`UIUpdateLink` with `wantsLowLatencyEventDispatch` is Apple's low-latency path for
custom Pencil drawing (iOS 18+); `rollAngle` needs iOS 17.5 and Apple Pencil Pro.

- I-IN-1: Pencil touches are taken by an Ink gesture recognizer
  (`allowedTouchTypes = [.pencil]`) on the surface host (N-INPUT-1). Finger touches
  keep NoteCore's behavior (pan, pinch, select, move). A routing setting lets fingers
  draw too; one finger then draws, and two fingers pan and
  zoom. Whether the system preference `UIPencilInteraction.prefersPencilOnlyDrawing`
  sets the default is open (O-INK-5).
- I-IN-2: A stroke's samples are its coalesced touches, located with
  `preciseLocation(in:)` and converted to world space with the viewport at the event.
- I-IN-3: Predicted touches extend only the live display of the active stroke; they
  are replaced at every event and never stored or emitted.
- I-IN-4: Estimated values are updated in place in the stroke's samples by
  `estimationUpdateIndex`. A stroke's edit is emitted after it ended and no sample
  expects updates (all arrived or were declared no longer expected), or after a
  bounded wait whose owner is the Ink configuration (O-INK-4); its samples then keep
  the values they have. The stroke stays visible throughout (I-R-4).
- I-IN-11: A stroke that waits for its estimated values does not hold up the next touch:
  the next stroke begins and is drawn while it waits. Edits are emitted in the order the
  strokes were drawn, so a stroke that settled waits for the ones before it (each bounded
  by its own wait, I-IN-4). An update goes to the stroke that still expects its index. An
  eraser drag first commits the waiting strokes with the values they have, so it acts on
  what is drawn; so does detaching the layer from its surface. A stroke's edit goes to the
  edit handler the layer had when the stroke began.
- I-IN-12: A layer is on one surface at a time. A new surface may come before the old one
  goes away (an app showing another document): the layer leaves the old one when it takes
  the new one, and the old one going away changes nothing.
- I-IN-5: A cancelled touch (`touchesCancelled`) discards its stroke: no edit.
- I-IN-6: While a Pencil stroke is active, finger touches start and continue no
  NoteCore interaction (palm rejection); a NoteCore interaction running when the
  Pencil touches down is cancelled silently (N-INPUT-2). The viewport does not change
  during a stroke.
- I-IN-7: A Pencil touch that begins on a content the app marks as taking Pencil input
  (N-HIT-1), or on the edited content's live view, goes to that content, not to ink.
- I-IN-8: The app can claim a Pencil stroke when it begins (world point and the
  content under it): a claimed stroke is reported to the app by phase (began, moved,
  ended, cancelled; world samples) and is not drawn as ink (for example a stroke that
  starts on a handle becomes a connector).
- I-IN-9: Eraser tool (section 4.1): a drag erases what its path touches, by the
  eraser's kind; one edit per drag; what it will remove is shown as such during the
  drag (DESIGN.md).
- I-IN-10: Double tap and squeeze arrive through `UIPencilInteraction` and are
  reported to the app with the user's preferred action; Ink performs none itself.
  Hover is reported (location, `zOffset`) for an optional preview; it never draws or
  starts an action (HIG).

### 4.1 Erasing (E-ERASE)

Three kinds, named after PencilKit's `PKEraserTool.EraserType`. A pixel eraser keeps ink
vector: like Xournal++'s standard eraser and PencilKit's split strokes, it replaces a
touched stroke by the pieces left outside the eraser (I-D-6: new IDs).

| Kind | Removes | Size |
|---|---|---|
| `vector` | every stroke it touches, whole | `width` |
| `bitmap` | only the touched portions | `width`, grown by the Pencil's tilt (I-E-7) |
| `fixedWidthBitmap` | only the touched portions | `width` |

- I-E-1: Width is the eraser's diameter in screen points (PencilKit's `width`); its world
  radius is `width / 2 / zoom` with the zoom at the drag (the viewport does not change
  during a drag, I-IN-6), times the tilt factor for `bitmap`. Widths are at least 1.
- I-E-2: The eraser's region is the union of discs at its samples (world) and the hull
  swept between consecutive samples, approximated by discs at most a quarter of the
  radius apart (the boundary deviates by at most 0.8% of the radius).
- I-E-3: A stroke is touched where its drawn outline meets the region: its centerline
  point at parameter `t` (sample index plus fraction) is within `r + halfWidth(t)` of
  a disc center, where `halfWidth` is the outline's half width (I-R-8) interpolated
  linearly between samples. A one-sample stroke (a dot) is touched when its center is.
- I-E-4: `vector`: touched strokes are removed whole (the `erase` edit).
- I-E-5: Pixel kinds: a touched stroke is replaced by its pieces, one per maximal
  parameter range the region does not touch, in stroke order. A piece's samples are the
  sample interpolated at the range's start, the stroke's samples inside the range, and
  the sample interpolated at its end; location, time offset, force, altitude, azimuth
  (renormalized) and roll are interpolated linearly, and a value absent at either
  neighbor is absent (a stroke comes from one input, so its samples all have force or
  none, I-IN-2); time offsets start at the piece's first sample. Each piece has a new `id` and the stroke's kind, color and width.
  A range of zero length makes no piece; a stroke touched over its whole range has no
  pieces (it is removed). One `split` edit per drag lists the touched strokes still
  stored at the end, in the app's order; the app replaces each in place by its pieces.
- I-E-6: Removal is exact for the stroke's region as I-E-3 measures it (the centerline
  with the half width interpolated between samples): every kept parameter is outside
  the eraser's region by at least its half width, and every parameter the region does
  not touch is kept. The cut end of a piece is the outline's round cap, tangent to the
  region. The drawn outline (I-R-8) smooths its sides between samples, so where a cut
  falls between samples the drawn edge can differ from that region by the smoothing.
- I-E-7: `bitmap` size follows the Pencil's tilt like the side of a real eraser: factor
  `1 + 2 · clamp(1 − altitude / (π/4), 0, 1)` (1 at 45° and steeper, 3 when flat), per
  eraser sample; input without altitude (finger, mouse) uses 1. Apple does not document
  its rule (O-INK-10); this is Ink's.
- I-E-8: During the drag the removed portions (whole strokes for `vector`, the touched
  ranges for the pixel kinds) are drawn dimmed by the live layer; lifting emits the
  edit; a cancelled drag emits nothing and the dimming goes.

## 5. Rendering

Measured (E-MEAS, M4 Max, 120 Hz, 20,000 strokes): vector paths for every visible
stroke drop to about 60 Hz at zoom 0.25 (5,480 visible), merged paths too; raster
tiles hold 120 Hz at zoom 1 and 0.25; a dense 512 pt tile rasterizes in 5–9 ms.

- I-R-1: Committed strokes are drawn in the Canvas pass from a raster tile cache
  through a world layer (N-LAYER-1). A frame of pan or zoom draws tile images only:
  its work is proportional to the visible tiles, not to the strokes.
- I-R-2: Tiles have a level of detail: tile pixels per world point are display scale ×
  the smallest power of two not below the zoom (at least 1/64), so a tile is never
  magnified by more than 2× and is sharp when the viewport is still. Tile size in
  pixels is constant (one value owned by the Ink configuration).
- I-R-3: Tiles are rasterized off the main actor (Core Graphics, from cached stroke
  outlines) and published to the pass when complete. While the tile for the current
  level is missing, the pass draws the nearest available level scaled; a region with
  no tile at any level draws its strokes as vector paths. Nothing visible is ever left
  blank.
- I-R-4: The active stroke (and its predicted samples) is drawn in a screen-space
  UIKit layer above the surface (N-INPUT-1), updated directly in the input path, not
  through SwiftUI state. Estimated updates of one turn are drawn together, once, when the
  turn's transaction commits (or in the next turn, where no commit lays the layer out); a
  move draws them with it. A stroke that did not change is not rebuilt. It stays until a Canvas pass has drawn a layer revision that
  contains the committed stroke (N-LAYER-1), so the stroke is never missing for a
  frame; at most one frame shows both (the same pixels).
- I-R-5: Committed strokes not yet in their tiles at the current level are drawn as
  vector paths over the tiles.
- I-R-6: Adding, erasing or restoring strokes re-rasterizes only the tiles their bounds
  touch.
- I-R-7: The tile cache has a memory bound owned by the Ink configuration (rule: at
  least twice the tiles of a full screen at the current level); the least recently
  drawn tiles go first.
- I-R-8: A stroke's outline (variable width from force by the tool's curve; a fixed
  curve when force is absent) is built once and cached; a marker stroke is filled as
  one region, so it does not darken where it crosses itself.
- I-R-9: Raster export: an image of a world region at a scale, rendered off the main
  actor, with the same geometry as the screen (for example to send a page image to a
  model): of the strokes a layer shows (`image(of:scale:colorScheme:)`), or of any given
  strokes (`InkLayer.image(of:in:scale:colorScheme:)`, with `InkLayer.bounds(of:)`), so
  an app can render strokes no pass has drawn yet. An empty, non-finite or oversized
  (over 16,384 pixels a side) region or a non-positive scale is `InkRasterError.invalidSize`.

## 6. Queries

- I-Q-1: Strokes intersecting a world rectangle and strokes within a distance of a
  world point, answered from a spatial index, not a scan.
- I-Q-2: Bounds of a stroke and of all strokes; sample access for app processing (for
  example shape detection or path resolution).

## 7. Non-functional

- I-NF-1: Pan and zoom keep 120 Hz with 20,000 strokes on the target iPad (a 2nd
  generation 11-inch iPad Pro is the available device). Mac evidence exists (E-MEAS);
  the iPad run is required before Stage I1 is accepted.
- I-NF-2: Pencil input to the live stroke: samples are drawn in the same main-thread
  turn that receives them, and with `UIUpdateLink` low-latency dispatch when the
  measurement on iPad shows it helps. The latency is measured on iPad with a Pencil;
  no number is claimed before that.
- I-NF-3: Committing a stroke builds geometry and tiles only for that stroke; the main
  actor's per-change work over all strokes is one comparison of their IDs, read in
  place (no stroke is copied), and only when the app's body gave a new collection; a
  frame of pan or zoom does no work over all strokes.

## 8. Acceptance

| ID | Criterion | Verification |
|---|---|---|
| AC-I-1 | Pencil draws and one finger selects or moves, at the same time on the same surface; palm touches during a stroke do nothing | iPad with Pencil (manual), model of I-IN-6 |
| AC-I-2 | A stroke is never missing or doubled at commit (I-R-4) and its edit is emitted once, after its estimated values settle (I-IN-4) | TLA+ model before implementation; unit and window tests |
| AC-I-3 | 20,000 strokes pan and zoom at 120 Hz on the iPad (I-NF-1) | `Verification/InkRendering` on iPad |
| AC-I-4 | Ink and contents stay aligned under pan and zoom (package AC-5) | window test, iPad |
| AC-I-5 | Strokes saved on iPad decode on macOS and draw identically (I-D-3) | unit test |

## 9. Verification plan (before implementation)

1. TLA+ model `Verification/Ink`: stroke lifecycle (began, moved with predictions,
   estimated updates before and after the end, update no longer expected, timeout,
   cancelled), Pencil/finger arbitration (I-IN-6), and the live-to-tile handoff
   (I-R-4): exactly one edit per stroke, none for a cancelled or claimed stroke,
   predictions never stored, the stroke drawn in every state from first sample to
   tile.
2. iPad runs of `Verification/InkRendering` (AC-I-3).
3. iPad probe: Pencil latency with and without `UIUpdateLink` low-latency dispatch,
   and whether a UIKit layer change and a SwiftUI Canvas change made in the same turn
   are displayed in the same frame (I-R-4).

## 10. Open issues

| ID | Question | Notes |
|---|---|---|
| O-INK-1 | One module `NoteInk` with an iOS adapter, or `NoteInk` (values, rendering) plus a UIKit-only input module | **Implemented as recommended:** one module; the UIKit code is the iOS adapter in `Input/` (2026-11-28, user: 実装してください) |
| O-INK-2 | Stroke ID type: `UUID` or app-chosen | Ink strokes are not Note contents |
| O-INK-3 | Import of existing `PKDrawing` data needs PencilKit (I-MOD-2) | Existing PencilKit data would be imported by the app, outside this package |
| O-INK-4 | Bound on waiting for estimated updates | Value owned by Ink configuration; chosen from iPad measurement |
| O-INK-5 | Default routing: follow `prefersPencilOnlyDrawing`, or Pencil-only unless the app enables finger drawing | No Apple doc makes the preference mandatory |
| O-INK-6 | Metal for ink | Not needed for committed ink by E-MEAS (tiles hold 120 Hz on Mac); revisit if the iPad run or the live-stroke latency fails |
| O-INK-7 | Layer order: ink below contents or above | Both, as an app choice per layer |
| O-INK-8 | macOS mouse and trackpad drawing | **Implemented (2026-11-28):** `InkLayer.allowsPointerDrawing` (the app's drawing mode); a capture view in the surface host answers the window's hit test for presses ink takes, so the surface never sees them; scrolls pass to the host; tablet pressure and rotation are read, a mouse has none |
| O-INK-9 | Lasso selection, ruler, shape recognition | No current consumer; later |
| O-INK-11 | The Mac pointer capture view was an AppKit subview of the surface's `NSHostingView` and was found by the window's hit test only if the hosting view consulted its AppKit subviews | **Resolved (2026-12-07):** the surface host is a container holding the `NSHostingView`, the overlay and the extension views as siblings (NoteCore N-INPUT-1); AppKit's own hit test asks the capture view before the surface, so drawing no longer depends on how the hosting view treats AppKit subviews (checked with Xcode's toolchain; the open-source toolchain run was not repeated). Before: (2026-11-28, macOS 27.2.1) built with Xcode's toolchain the hosting view returned the subview, built with the open-source Swift 6.4.3 toolchain it returned itself, and on macOS 27 SwiftUI reports adding a subview to an `NSHostingView` as unsupported |
| O-INK-10 | PencilKit's exact `bitmap` versus `fixedWidthBitmap` behavior | Undocumented (E-ERASE); Ink's rule is I-E-7. Revisit if an Apple statement or an on-device PencilKit comparison shows another rule |

## 11. Implementation and verification (2026-11-28)

```text
Sources/NoteInk/
  Model/     InkStroke (versioned Codable), InkSample, InkColor, InkTool, InkInput, InkEdit
  Geometry/  InkOutline: variable-width outline, round caps, bounds
  Index/     InkIndex: ID sync, uniform grid, region / point / segment queries
  Tiles/     InkTiling (levels), InkTileCache (plan, fallback, LRU), InkRasterizer
  Capture/   InkStrokeCapture: the transition table of Verification/Ink
  Layer/     InkLayer (layer drawing, input entry points, handoff), Note.noteInk
  Input/     iOS adapter: Pencil recognizer, Core Animation live layer,
             UIPencilInteraction, hover
  Previews/  InkDemo (#Preview "Ink")
```

| Contract | Evidence |
|---|---|
| Lifecycle, handoff, claim, eraser kinds and their dimming (model) | `Verification/Ink`: 1,756 states, no violation; 9 mutants rejected |
| 4.1 erasing geometry: cut where the outline meets the eraser, variable width, dots and whole strokes, interpolation of cut samples, disc spacing, tilt factor; random strokes and drags keep exactly the untouched parts (I-E-6) | `InkErasingTests` (mutants: width ignored, nothing subtracted, no interpolation, sparse discs, all fail it) |
| I-D-7 a stroke with only zero force is committed without force (also when committed by the timeout, which teaches nothing); any force above zero is kept; the layer learns whether the Pencil measures force and draws the live stroke as it will be committed | `InkStrokeCaptureTests.zeroForceIsNoForce`, `NoteCoreTests/InkIntegrationTests.zeroForcePencil` (mutants: no stripping, no learning, live keeps force, zero counted as force, all fail them); the zero values themselves from the InkLab probe on iPad |
| Pixel eraser on a real `Note`: dimmed parts during the drag, one `split` in the app's order, pieces in place, cut points, the pass draws the gap; a stroke the app removed during the drag is left out and no longer dimmed; cancel erases nothing | `NoteCoreTests/InkIntegrationTests` (mutant: dimming of removed strokes kept, fails it) |
| I-D-2, I-D-3 format, versions, absent values; adaptive color | `InkModelTests` |
| I-R-8 outline width, caps, force curve, dot; I-Q-1 index sync and queries, oversized strokes | `InkOutlineTests` |
| I-R-1..I-R-7 levels, render then image, pending adds (also while re-rendering), erase as vectors, level fallback, LRU, appearance reset | `InkTileTests` (a mutant that drops pending strokes at render start fails it) |
| Transition table: claim, live, one add, predicted never stored, estimated updates before and after the end, timeout, no longer expected, cancel, claimed, blocked, rejected | `InkStrokeCaptureTests` (a mutant committing predicted samples fails it) |
| On a real `Note`: claim, world samples and width at zoom 2, live layer kept until a pass drew the stroke, pass drawing, pan alignment; eraser along its path in one edit; Pencil-taking content, claimed stroke, rejected stroke; estimated timeout; image export | `NoteCoreTests/InkIntegrationTests` (mutants: live cleared at commit, eraser by points only, both fail it) |
| I-IN-11 the next stroke while one waits, edits in drawing order, updates to the stroke that expects them, eraser and detach commit the waiting ones, each edit to its own handler | `InkLayerTests` (every order of ends, settles and timeouts of three strokes; mutants: a waiting stroke refuses the next one, edits emitted as they settle, both fail it) |
| I-IN-12 a new surface before the old one goes away: live layer, input and strokes | `InkLayerTests.surfaceReplaced` (fails without it) |
| I-R-4 a move is drawn at once; the estimated updates of one turn are drawn once, also without a layout; an unchanged stroke is not rebuilt | `InkLayerTests.updatesDrawOnce` |
| Sample renders on macOS and on the iPad simulator | Xcode Preview "Ink" |
| iOS build of Ink and SwiftNote | `xcodebuild -destination 'generic/platform=iOS Simulator'` |
| O-INK-8 Mac pointer drawing with real window events: off moves cards; on draws (claim, live layer, one add in world space, no force, drawn by the pass); a Pencil-taking content gets the press; eraser; scrolling still pans | `NoteCoreTests/InkPointerTests` |
| AC-I-3 / I-NF-1 on iPad Pro 11-inch (2nd gen), 20,000 strokes: panning over rendered tiles keeps 120 Hz at zoom 1 and 0.25 (0 long frames, main thread as without ink); panning into regions without tiles has about 1% long frames (vectors until tiles land) | `Verification/InkLab` (README); two per-frame costs over all strokes found there and fixed |

Not done or not verified:

- The iOS adapter (`Input/InkPlatformInput.swift`) was checked on an iPad with Apple
  Pencil (2026-11-28/29, by the user, InkLab): drawing, palm rejection, routing to
  Pencil-taking contents, estimated updates (86 of 86 settled in the logged stroke),
  double tap, squeeze and hover (AC-I-1, AC-I-2, AC-I-4).
- Erasers on iPad (2026-11-28): the three kinds were checked in the iPad simulator with
  finger drawing (`InkLab`: pixel cut, fixed-width cut, stroke erase, undo). The tilt of
  `bitmap` (I-E-7) needs a real Pencil. The Mac pointer erasers (stroke, pixel, fixed
  width) pass `InkPointerTests` with real window events when built with Xcode's
  toolchain (`env -u TOOLCHAINS swift test`); O-INK-11 (resolved) removed the dependence on it.
- `UIUpdateLink` low-latency dispatch (I-NF-2) is not used: whether it helps is decided
  by the iPad latency measurement.

