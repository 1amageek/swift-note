# swift-note — Requirements (Draft)

Status: **Draft for discussion (2026-11-27). Nothing in this document is decided.**
Names, module boundaries and protocol shapes are working candidates and are
listed again in [Open Issues](#11-open-issues).

## 1. Purpose and Scope

A SwiftUI framework for placing arbitrary contents (cards, tables, text, images,
web pages, maps, media, ink regions, groups) freely on a pannable and zoomable
2D surface, and for connecting them. Node/edge graph editing is one optional
layer built on the same base.

- Reference model: Keynote, **only** for its free placement of heterogeneous
  objects. Slides, presentation and playback are not requirements.
- Contents, connectors, resize, z-order and editing state are first-class; the
  baseline contracts are listed in section 7.
- Platforms: iOS/iPadOS 26+ and macOS 26+ (floor shared by all consumers).

Out of scope: content-internal editing (the app's views own text editing,
web navigation, map state), slide/presentation features, design-tool features
not backed by a consumer need (rotation is undecided, see O-ROTATE), server or
collaboration sync.

## 2. Evidence

The requirements were collected from the needs of applications built on this kind of
surface. This document records the requirements and their acceptance; it does not
name those applications.

## 3. Terms

| Term | Meaning |
|---|---|
| Surface | The unbounded 2D world on which contents are placed (the "note") |
| Content | One placed object with an identity and a world-space frame |
| Connector | A line whose two ends attach to contents (optionally to a connection point on a content) |
| Connection point | A named attachment position on a content's frame, at any position along its border or inside it |
| World / screen space | Surface coordinates vs. view-local coordinates; related only by the viewport transform |
| Viewport | Offset and zoom mapping world space to screen space |
| Live content | Content whose real platform view must be mounted to work (WKWebView, Map, PDF, video, scroll views) |
| Poster | A cached raster of a content, drawn while its live view is not mounted or not interactive |
| Interaction | A short-lived operation that owns input: pan/zoom, drag, resize, connect, rect-select, edit |
| Layer | A world-aligned drawing plane that is not made of contents (ink, overlay strokes) |

## 4. Module Responsibilities (candidate)

```text
App
 └─ SwiftNote   (umbrella; re-exports the modules below)
     ├─ NoteInk  (proposed 2026-11-28, Sources/NoteInk/SPEC.md) Pencil ink without
     │           PencilKit: stroke values, tile renderer, iOS UIKit input
     ├─ NoteFlow graph semantics: directed handles, connection rules,
     │           edge routing, graph layout, connection drag
     └─ NoteCore surface, content/connector declaration, viewport,
                 interactions that edit app data (move/resize/z-order/
                 groups/delete), undo registration, rendering, input host,
                 live contents, layers, Codable value types
```

- R-MOD-1: NoteCore must not depend on or know about Flow.
- R-MOD-2: Flow must extend NoteCore only through NoteCore's public contracts.
- R-MOD-3: An app that uses only NoteCore must not pay for graph features
  (no handle resolution, no edge routing on its paths).
- R-MOD-4 (proposed 2026-11-28): Ink extends NoteCore only through NoteCore's public
  contracts (world layers, input extensions, hit test); NoteCore does not depend on
  Ink; no target imports PencilKit.

## 5. Functional Requirements

Priority: **M** must, **S** should, **C** could.

### 5.1 Placement and contents

| ID | Requirement | Pri |
|---|---|---|
| R-PLACE-1 | One surface holds heterogeneous contents (e.g. text, table, web, map, media, group) at the same time. | M |
| R-PLACE-2 | Each content has a stable string identity and a world-space frame (position and size). | M |
| R-PLACE-3 | The app supplies each content's SwiftUI view; any SwiftUI view, including `UIViewRepresentable`/`NSViewRepresentable`, can be a content. | M |
| R-PLACE-4 | Contents may show an app-defined loading state while their data resolves asynchronously; the framework does not treat missing data as success. | S |
| R-PLACE-5 | The number of contents is not limited by the framework; performance limits are stated by NF-PERF. | M |

### 5.2 Viewport

| ID | Requirement | Pri |
|---|---|---|
| R-VIEW-1 | The surface is unbounded; the app can pan and zoom it within configured zoom limits. | M |
| R-VIEW-2 | Pan and zoom are driven by native input: macOS scroll wheel/trackpad and magnify; iOS/iPadOS touch pan and pinch. | M |
| R-VIEW-3 | Programmatic viewport changes: set, pan, anchor zoom, fit to contents, **center on a content**; each immediate or animated. | M |
| R-VIEW-4 | World ↔ screen conversion for points and rectangles is public. | M |
| R-VIEW-5 | The app can observe viewport changes (e.g. semantic zoom into a portal content). | S |
| R-VIEW-6 | Pan, zoom and fit can each be disabled by configuration. | M |

### 5.3 Selection, hover, focus

| ID | Requirement | Pri |
|---|---|---|
| R-SEL-1 | Single, additive (Command) and rectangle selection of contents and connectors. | M |
| R-SEL-2 | Selection is app-owned state passed as a `Binding` (as `Map(selection:)`); contents are identified by a `Hashable` tag. Hover, focus and drop-target state are framework-internal and observable. Neither is stored on content values. | M |
| R-SEL-3 | Selection decorations and accessories (bars, inputs) are app-supplied views placed by the framework. | M |

### 5.4 Editing operations

| ID | Requirement | Pri |
|---|---|---|
| R-EDIT-1 | Move one or many selected contents by drag; descendants move with their group. | M |
| R-EDIT-2 | **Resize** is first-class: framework-provided resize interaction with per-content minimum/maximum size and an opt-out; one undo entry per gesture. | M |
| R-EDIT-3 | **Z-order** is first-class: bring to front/back and stable ordering; groups can be kept below their members. | M |
| R-EDIT-4 | **Editing state** is first-class: while a content is in editing mode, canvas keyboard shortcuts (e.g. Delete) and canvas gestures do not act on it. | M |
| R-EDIT-5 | Delete selection, with an app hook that can veto or confirm. | M |
| R-EDIT-6 | Read-only mode for the whole surface by one configuration (no per-content toggling needed). | S |
| R-EDIT-7 | Snap to grid. | C |
| R-EDIT-8 | **Rotation** is a content property: drawing, hit testing, selection, resize, connection points and containment follow it. The app decides how it is changed (handles, angles); NoteCore keeps no rotation UI. | M |
| R-EDIT-9 | **Lock**: a locked content (or one inside a locked group) can be selected but not moved, resized, rotated, deleted, edited or moved into or out of a group. | M |

### 5.5 Groups (hierarchy)

| ID | Requirement | Pri |
|---|---|---|
| R-GROUP-1 | Contents and connectors can be nested under a container content; parent assignment rejects cycles. | M |
| R-GROUP-2 | Removing a container removes descendants and nested connectors; ungroup reparents direct children. | M |
| R-GROUP-3 | Dragging a content into/out of a container assigns/clears its parent. | M |
| R-GROUP-4 | Group from selection and fit a container to its children with app-defined padding and header space. | S |

### 5.6 Connectors

| ID | Requirement | Pri |
|---|---|---|
| R-CONN-1 | A connector attaches each end to a content, or to a connection point of a content, and follows when contents move or resize. | M |
| R-CONN-2 | Connection points can be at any position on or inside a content's frame (e.g. one per table row), not only at fixed sides. | M |
| R-CONN-3 | Connectors have selectable path styles, optional explicit routes (polyline waypoints, controlled cubic route), label and arrow derived from the same path used for drawing and hit testing. | M |
| R-CONN-4 | Connector geometry is public so apps can compute their own routes and labels. | M |
| R-CONN-5 | Connectors pointing to missing contents or connection points are not drawn and are normalized on load; nonfinite geometry produces no path. | M |
| R-CONN-6 | Connector accessories (e.g. buttons on a connector) are app-supplied views. | S |

### 5.7 Graph layer (NoteFlow)

| ID | Requirement | Pri |
|---|---|---|
| R-FLOW-1 | Directed connection points (source/target) with configurable start and target hit areas (point, whole content, border). | M |
| R-FLOW-2 | Connection by dragging from a connection point; the draft is public so apps can drive it (e.g. pencil-drawn edges). | M |
| R-FLOW-3 | Pluggable connection validation, with accepted and rejected callbacks. | M |
| R-FLOW-4 | Pluggable graph layout applied as one operation. | M |
| R-FLOW-5 | Animated (dashed, moving) connectors. | S |

### 5.8 Live contents

| ID | Requirement | Pri |
|---|---|---|
| R-LIVE-1 | Live contents keep native views working while they are edited (or kept live): their own scroll, pan, zoom, text selection and playback then take priority over surface gestures inside their bounds; otherwise the surface's selection and movement take priority (NoteCore L-2; user, 2026-11-28). | M |
| R-LIVE-2 | Mount policies: mount on interaction, or keep mounted persistently to preserve native view identity and state. | M |
| R-LIVE-3 | While the viewport is being panned or zoomed, live contents are drawn from posters and native views do no per-frame relayout. | M |
| R-LIVE-4 | Poster capture from the mounted instance only (no second content tree), with manual and native-provider timing; capture failure keeps the live view visible and is reported as a typed failure. | M |
| R-LIVE-5 | A dedicated drag region (e.g. header) can move a live content whose body consumes drags. | M |

### 5.9 Layers and overlays

| ID | Requirement | Pri |
|---|---|---|
| R-LAYER-1 | Apps can add world-aligned layers below or above contents that pan and zoom with the surface (e.g. ink, feedback strokes) without redoing viewport math. | M |
| R-LAYER-2 | Screen-fixed overlays receive unconsumed scroll and pan events through to the surface. | M |
| R-LAYER-3 | Ink shares the surface's world coordinates and viewport transform with contents; drawing is blocked inside contents that take Pencil input. Proposed (2026-11-28): a separate `Ink` module on UIKit input without PencilKit (Sources/NoteInk/SPEC.md). | M |
| R-LAYER-4 | Contents the user drags can be drawn above the app's own views over the note (a bar, a dock), at a height the app chooses, without changing how they look or what a drag frame costs (NoteCore Stage 3s). | S |

### 5.10 Input and events

| ID | Requirement | Pri |
|---|---|---|
| R-INPUT-1 | Hit-testing priority is defined and public (currently: connection point > content > connector; child before container). | M |
| R-INPUT-2 | Finger and Apple Pencil input can be routed differently (e.g. finger pans, Pencil draws). | S |
| R-INPUT-3 | Hit testing can be suspended for a mode (e.g. pencil mode) without removing the view. | S |
| R-INPUT-4 | Tap and double-tap on contents, connectors and empty surface are reported with world location. | M |
| R-INPUT-5 | External drag-and-drop onto the surface, contents and connectors with phases. | M |
| R-EVT-1 | Changes the framework makes (move, resize, reorder, reparent, delete, connect) reach the app as writes to its bound data, committed once per user operation; per-frame interactive changes are held by the framework and not written back until commit. | M |
| R-EVT-2 | **Interaction lifecycle is observable**: begin and end of drag, resize, connect and viewport interaction. | M |
| R-EVT-3 | Changes the app makes to its own data are displayed without echoing back as framework changes or registering framework undo. | M |

### 5.11 Undo and persistence

| ID | Requirement | Pri |
|---|---|---|
| R-UNDO-1 | The framework registers no undo. Each user operation it commits (move, resize, reorder, group, ungroup, delete, connect, with cascades) is reported to the app as exactly one edit that carries the values before and after, so the app can apply it and register undo; unchanged results produce no edit. | M |
| R-UNDO-2 | Applying an edit's before-values restores the previous display exactly (inverse property), whatever undo system the app uses. | M |
| R-DOC-1 | The app persists its own data. Framework value types the app stores (geometry, connector routes, viewport) are `Codable`. | M |
| R-DOC-2 | Framework value types decode older shapes; references to missing contents are normalized or reported, not drawn. | M |
| R-DOC-3 | Replacing the bound data (e.g. switching documents) cancels running framework animations and interactions; several documents can be shown in turn by one surface. | M |
| R-DOC-4 | An offscreen snapshot of the surface or a region can be rendered (e.g. previews). | C |

## 6. Non-Functional Requirements

| ID | Requirement |
|---|---|
| NF-PERF-1 | **Scrolling is the top priority.** During continuous pan and zoom, per-frame work must scale with the visible contents, not with the total number of contents and connectors. |
| NF-PERF-2 | Frame-pacing budgets (p95 frame interval, hitch count) for 100 / 1,000 / 5,000 contents on Mac and iPad are fixed from the prototype measurement, not guessed. Owner: this SPEC; rule: a budget, once measured, must not regress. |
| NF-PERF-3 | Measurement uses the real input path (native scroll/magnify host) and the real rendering path, in release builds. |
| NF-PERF-4 | During a drag or resize, the framework holds the per-frame geometry and draws from it; the app's data is written once at commit. |
| NF-PERF-5 | Viewport changes do not re-evaluate content declarations; only framework state and rendering change. |
| NF-CONC-1 | The app's data is the single source of truth for contents, connectors and their geometry (O-OWNER, option a). Framework state (viewport if not bound, hover, in-flight interactions) is `@MainActor`. Rendering uses a value snapshot and does not read MainActor state while drawing. |
| NF-API-1 | Public contracts are protocols. Declared content resolves to concrete generic types through a result builder, as `MapContent` does; no existential storage on hot paths. Declaration initializers describe content and structural bindings. Chainable value modifiers describe appearance and optional behavior on the owning declaration (NoteCore A-7 for connectors). |
| NF-NAME-1 | Top-level public names must not collide with SDK types that apps import alongside (verified collisions include SwiftUI `Document`, `Link`, `Label`, `Scene`; SwiftUICore `Anchor`, `Animation`, `Edge`, `Path`, `Shape`, `Group`, `Canvas`, `Layout`, `Transition`). No public type may share a module's name. |

## 7. Baseline Contracts

These hold unless a requirement above changes them (a requirement wins). Their evidence
is in the stage verification sections of the module SPECs.

- Single Canvas; connectors batch-drawn; contents drawn as resolved symbols; off-screen
  contents and connectors are culled.
- Rendering draws from a value snapshot built once per update.
- Live content drawing ownership: exactly one of poster or live view is visible; hit
  testing only when interactive; viewport interaction uses the poster.
- Hierarchy is acyclic; cascade removal; child hit-tested before container.
- One edit per operation; no-op operations report nothing (R-UNDO-1).
- Programmatic animations end at their targets; immediate operations cancel them.
- Overlay content does not swallow unconsumed wheel events.
- Route geometry, labels and hit tests share one path; nonfinite input yields no path.

## 8. Failure Handling

- F-1: Invalid references (missing content, missing connection point) are never
  rendered as success; they produce no geometry and are reported or normalized.
- F-2: Rejected connections are reported through a callback; the app's data is not written.
- F-3: Poster capture failures are typed; the live view stays visible; no black
  or stale image is stored as if valid.
- F-4: Operations that would create a hierarchy cycle are rejected without
  changing state.
- F-5: Unsupported capabilities are typed errors or explicit unavailability, not
  silent fallbacks. Incomplete paths carry `FIXME(INCOMPLETE_IMPLEMENTATION)`.

## 9. Acceptance Criteria

| ID | Criterion | Verifies |
|---|---|---|
| AC-1 | A surface with text, table (one connection point per row), web and map contents renders, pans and zooms on macOS and iPadOS; a connector between two table rows follows both tables when moved. | R-PLACE, R-CONN-1/2, R-VIEW |
| AC-2 | Prototype budgets of NF-PERF-2 are met at 1,000 and 5,000 contents on Mac and iPad with the real input path. | NF-PERF |
| AC-3 | Resize, z-order and editing mode work without app-side workarounds (an app-built resize overlay, manual reordering, an app-tracked editing state). | R-EDIT-2/3/4 |
| AC-4 | Drag/resize/connect end is observable without observation polling (no polling of observed interaction state). | R-EVT-2 |
| AC-5 | An ink layer and contents stay aligned under pan and zoom on iPad; Pencil draws and finger pans when configured. | R-LAYER-3, R-INPUT-2 |
| AC-6 | All contracts in section 7 hold, verified by ported tests. | section 7 |
| AC-7 | An app importing NoteCore and SwiftUI can use SwiftUI `Canvas`, `Edge.Set`, `Group`, `Animation` unqualified. | NF-NAME-1 |
| AC-8 | Framework value types round-trip through `Codable`, decode older shapes, and references to missing contents are not drawn. | R-DOC |
| AC-9 | A drag, a resize and a delete each produce exactly one edit at commit; applying its before-values restores the previous display. | R-EVT-1, R-UNDO-1/2, NF-PERF-4 |

## 10. Contracts for Formal Verification (candidates)

| Contract | Method | Why |
|---|---|---|
| Interaction state machine: at most one input-owning interaction at a time; every begin reaches end or cancel; viewport interaction ends after input stops | TLA+ | Concurrent input sources (wheel, gestures, live views, drag handles) and timers |
| Live content drawing ownership across mount policy, poster availability, interaction and handoff | TLA+ | Async capture and handoff; an exhaustive unit test exists today |
| Hierarchy acyclicity and cascade under reparent, group, ungroup, drag-in/out and load | TLA+ (or Lean for the reparent function) | Structural invariant shared by many operations |
| Undo/redo is an inverse for each operation, one entry per operation | TLA+ | Ordering of grouped mutations |

## 11. Open Issues

| ID | Question | Notes |
|---|---|---|
| O-CONTENT | Is the base protocol a `Sendable` data contract stored in the store, or declarative builder content like `MapContent`? | **Leaning (2026-11-27): the MapKit design** — `NoteContent` / `NoteConnector` are display protocols with a builder `body`; app data stays plain `Identifiable`; state the framework changes is passed as `Binding` (as `Map(position:selection:)`). Evidence: MapKit deprecated `annotationItems:` + `MapAnnotationProtocol` (data + closure) in iOS 17 / macOS 14 for `MapContentBuilder`. Map never mutates its contents; this framework must (R-EDIT, R-UNDO). Unresolved conflicts: O-OWNER |
| O-OWNER | Who owns content data and geometry if O-CONTENT follows MapKit? | **Leaning (2026-11-27): (a) the app owns all data including frames**; R-SEL-2, R-EVT-1/3, R-UNDO-1, R-DOC-1..3, NF-CONC-1 and NF-PERF-4/5 were rewritten for it. It replaces a store-owned model. Original conflicts with NF-CONC-1 and section 7 ("store is the single source of truth"), R-UNDO-1 (store registers undo), R-DOC-1 (framework document round-trip), R-EVT-1/3. Candidates: (a) the app owns all data including frames, written back through bindings or commit events; (b) the framework owns geometry (frame, z-order, parent) keyed by tag, the app owns everything else. Per-frame drag write-back vs. commit-on-end affects NF-PERF-1 |
| O-NAMES | Final names: package `swift-note`; modules `NoteCore`, `NoteFlow`, `NoteInk`, `SwiftNote` (decided 2026-11-29: `Ink` and `Flow` collide with other packages' modules); main view `Note`; graph protocols `FlowNode`, `FlowEdge` | A client type named `Flow` breaks `Flow.X` qualification |
| O-POINTS | Do connection points live in NoteCore (positions only) with Flow adding direction? | Drives R-CONN-2 |
| O-ROTATE | Is rotation supported in NoteCore? | **Decided (user, 2026-11-28): yes, as R-EDIT-8**; the app owns the rotation UI |
| O-ZORDER | Are connectors ordered among contents or always below in one batch? | Trade-off with NF-PERF-1 |
| O-TOOLS | How do layers (Flow, ink) register new interactions with the input host? | A hard-coded connection drag cannot be extended. **Proposed (2026-11-28):** NoteCore input extensions (Ink SPEC N-INPUT-1/2): a module attaches UIKit recognizers and a screen overlay to the iOS host and can claim a touch type |
| O-INK | Is ink a NoteCore feature or an app layer on R-LAYER-1? | Several consumer apps need it. **Proposed (2026-11-28, user: no PencilKit, UIKit, separate module):** module `Ink` on NoteCore's world layer (N-LAYER-1) and input extensions |
| O-PAGES | Single unbounded surface only, or multiple pages per document? | Consumers either keep one surface or swap documents (R-DOC-3) |
| O-UNDO | Does the framework register undo for its own commits, or only report commits for the app to register? | **Leaning (2026-11-27): the app registers.** R-UNDO-1/2 rewritten |
| O-DECL | How does declared content carry geometry, z-order, parent and connection points to the framework? | Speed decides it (user, 2026-11-27): a Binding is acceptable only if nothing on the hot paths becomes heavy; otherwise use types that exclude the heavy parts. Candidate: a lightweight geometry channel read from app data separately from view declarations; must meet section 12 Measured: collection bindings are excluded (E-1); the mirror shape (E-3, NF-PERF-6..9) is the leading candidate |
| O-STORE | Is a public store type still needed once data is app-owned, or only bindings (data, selection, viewport)? | Replaces the earlier question on store type parameters |
| O-METAL | Is a Metal layer needed for connectors, ink or zoomed-out overviews with thousands of visible contents? | Not for content views (E-8). Ink (2026-11-28, Mac): raster tiles in the Canvas pass hold 120 Hz where vector paths fall to about 60 Hz (Verification/InkRendering); Metal not needed for committed ink unless the iPad run fails |
| O-PROTO | Prototype scope: Canvas vs plain views, declarative content resolution cost, commit-on-end drag (NF-PERF-4), no re-evaluation on viewport change (NF-PERF-5), iPad input | Feeds NF-PERF-2 |

## 12. Hot-Path Cost Bounds

Bounds are correctness requirements (NF-PERF-1). N = all contents and
connectors, V = visible ones, M = ones changed by the operation.
"Declaration" means evaluating the app's content builder or view closures.

| Path | Allowed per-event work | Must not happen | Status |
|---|---|---|---|
| P1 Viewport pan/zoom frame | O(V) drawing + sub-linear visible query | Declaration evaluation; reads of app data; allocation proportional to N | Requirement |
| P2 Drag/resize frame | O(M + connectors attached to M + V) | Writes to app data; declaration of unchanged contents | Requirement (NF-PERF-4) |
| P3 Commit at operation end | One edit; framework geometry update O(M) | Per-element writes that each invalidate the whole collection | Requirement |
| P4 App data change | Geometry update O(M) when changes are identifiable, else one pass over plain geometry values; declaration only for visible contents | Declaration of all N contents to recover geometry | Requirement |
| P5 Selection change | O(selection delta + V) | Declaration of unaffected contents | Requirement |
| P6 Load | One pass over plain geometry values; declaration for visible contents only | Declaration of off-screen contents | Requirement |

Each bound is checked by the prototype (O-PROTO) with instrumentation that
counts declaration evaluations and allocations per path, not only frame time.

### 12.1 Measured evidence (2026-11-27)

Probe: single SwiftUI `Canvas` + `resolveSymbol` surface, macOS 27.2, Swift 6.4.1, release build, visible `NSHostingView`.
Each row is the median of 7 runs of one synchronous update+display pass after
the mutation. The probe draws every content (no culling), so viewport rows
are O(N) by construction. Counts are exact; times varied up to about 2x
between runs for viewport rows.

| Variant | Mutation | Content bodies evaluated (N=1k / 5k) | Pass time N=1k | N=5k |
|---|---|---|---|---|
| A: surface reads one value array `[Item]` | move 1 content | 1 / 1 | 53 ms | 820–870 ms |
| B: `Binding<[Item]>` + `ForEach($items)` + `@Binding` content | move 1 content | **1,000 / 5,000** | 60–65 ms | 870–1,420 ms |
| C: per-content `@Observable` objects | move 1 content | 1 / 1 | 4 ms | 19–20 ms |
| D: framework mirror (stable ID list, per-content geometry box, unobserved frame snapshot for the renderer) | move 1 content | 1 / 1 | 6 ms | 28 ms |
| A, B, C, D | viewport offset | 0 / 0 | 5–8 ms | 15–34 ms |

Findings:
- E-1: A collection binding re-evaluates every content body on any single change (B).
- E-2: Even without bindings, a symbol `ForEach` over a changed value array makes one change cost far more than one content (A: 53 ms → about 850 ms for 5x contents).
- E-3: Keeping the `ForEach` input stable (IDs change only on add/remove) and giving each content its own observed geometry makes a single change cost about 30–40x less at 5k (C, D).
- E-4: Viewport changes evaluated no content body in any variant; remaining cost scaled with N because nothing was culled (P1 still unverified).

Requirements derived from the evidence:

| ID | Requirement |
|---|---|
| NF-PERF-6 | No content view receives a binding to the collection; each content view depends only on its own data and geometry. |
| NF-PERF-7 | The input of the symbol list changes only when contents are added, removed or reordered; geometry and data changes do not change it. |
| NF-PERF-8 | The renderer reads a plain geometry snapshot, not observed state; one revision value triggers redraw. |
| NF-PERF-9 | App data enters the framework through a diff by ID into framework-owned per-content geometry (variant D), so the app may use value arrays or observable objects without changing these bounds. |

### 12.2 Symbol residency (2026-11-27)

Same probe and method as 12.1, renderer built by a `nonisolated static`
factory from a value snapshot (`makeRenderer(snapshot:)`),
renderer culling on, about 700 contents on screen. "In renderer" is time
inside the renderer closure during the measured pass.

| Variant | Symbols kept in the `symbols:` list | Pan 10pt median (1k / 5k / 20k) | Pan 10pt worst | In renderer |
|---|---|---|---|---|
| E | all N | 4 / 16 / 37 ms | 45 ms at 20k | 0.2–1.2 ms |
| F | visible region only | 2 / 6 / 8 ms | 44–49 ms (spikes when 25–30 symbols enter) | up to 37 ms when symbols enter |
| G | visible region + 1–2 screen band with hysteresis | 2 / 7 / 14 ms | 54–78 ms (band crossing) | 0.2–1.6 ms |

Findings:
- E-5: Drawing resolved symbols is cheap (0.2–1.6 ms for about 700). The cost is SwiftUI's per-pass upkeep of every symbol in the list (about 1.9 µs each on this Mac) and the first resolution of a new symbol (about 1 ms each for a `Text` card).
- E-6: Limiting the list to the visible region removes the N term but turns entry into frame spikes; a residency band moves the spikes to band crossings. Neither meets a frame budget alone.
- E-8: Metal would not remove E-5's costs: SwiftUI declarations must still be rasterized to be drawn, and the measured drawing time is already small.

Requirements derived:

| ID | Requirement |
|---|---|
| NF-PERF-10 | The number of symbols kept in the list is bounded by the visible region plus a band, independent of N. |
| NF-PERF-11 | New symbols enter at a bounded rate per frame, nearest first; a content without a resolved symbol is drawn from a cached poster or an app placeholder, never left blank and never blocking the frame. |
| NF-PERF-12 | Content rendering stays on `Canvas` + `resolveSymbol` with a `nonisolated` renderer built from a value snapshot, so any SwiftUI declaration can be a content. Symbols are chunks of contents grouped by data order, never one symbol per content (E-9..E-11). Metal is a candidate only for primitive layers (connectors, ink, zoomed-out overview) where measurement shows drawing dominates (O-METAL). |

### 12.3 Stage 1 implementation findings (2026-11-27)

- E-9: Time Profiler of NoteCore with one symbol per content at 20k dense:
  80% of the main thread was in `GraphicsContext.resolveSymbol(id:)` →
  `SymbolRenderer.symbol(for:)` → `ViewTraitCollection.tagValue(for:)`, i.e. each
  resolve compares the requested tag with every symbol in the list. Switching
  generic tags to `Int` did not change the cost (29 ms per pan pass).
- E-10: One symbol holding all ready contents (ZStack at world positions) drew a
  steady pan in 0.83 ms median but cost 10 ms per pass when contents were added.
- E-11: Chunk symbols by data position (NoteCore `ChunkPlan`), with `Equatable`
  chunk views so unchanged chunks are skipped, brought the 20k dense pan pass to
  4.2–6.7 ms median. Measured defaults and results are in
  [Sources/NoteCore/SPEC.md](Sources/NoteCore/SPEC.md).
- E-12: `CGRect.width`/`height` are standardized (absolute); validity checks
  must read `size` to reject negative sizes. Found by `NoteIssueDeliveryTests`.

NF-PERF-10 and -11 hold for contents (bounded band, bounded admissions per
pass, placeholders); NF-PERF-12 was updated for chunk symbols.

## 13. Completion plan (2026-11-28)

The user asked to implement every requirement that is missing or partial (audit of
2026-11-28: 13 missing, 20 partial, 8 iOS `FIXME(INCOMPLETE_IMPLEMENTATION)` markers),
the declaration API of NF-API-1, rotation (R-EDIT-8) and lock (R-EDIT-9). Each phase
goes through the Development Workflow (contract, model check where state transitions
change, implementation, tests with mutants, platform checks) and is committed on its
own. Status is updated here as phases land.

| Phase | Requirements | Status |
|---|---|---|
| A. Declaration API | NF-API-1 (builder of content collections and connectors; per-collection properties), R-PLACE-1 across collections | done (NoteCore Stage 3a) |
| B. Editing | R-EDIT-9 lock, R-EDIT-6 read-only, R-EDIT-7 snap, R-GROUP-1..4 (+ R-EDIT-1 descendants, R-EDIT-3 groups below members, R-INPUT-1 child before container, R-UNDO-1 group edits), R-EDIT-8 rotation | done (NoteCore Stage 3b) |
| C. Viewport | R-VIEW-3 fit / center / animated, R-VIEW-5 continuous observation, R-VIEW-6 disable switches (pan and zoom; fit is only requested by the app), R-EVT-2 viewport begin/end | done (NoteCore Stage 3c) |
| D. Input and events | R-INPUT-4 single tap and connector double tap, R-INPUT-5 external drop, R-INPUT-3 app hit-test suspension, R-SEL-2 hover / focus / drop target, R-LIVE-5 drag region, R-CONN-6 connector accessories, R-LAYER-2 overlay pass-through | done (NoteCore Stage 3d) |
| E. Connectors and Flow | R-CONN-4 public geometry, R-FLOW-1 hit areas, R-FLOW-2 app-driven draft, R-FLOW-3 rejected callback, R-FLOW-4 layout, R-FLOW-5 animated connectors | done (NoteCore Stage 3e, Flow Stage F2) |
| F. Documents | R-DOC-2 versioned decoding, R-DOC-3 document switch, R-DOC-4 snapshot, R-PLACE-4 loading state | done (NoteCore Stage 3f) |
| G. iOS | Delete / Escape / Tab / Return keys, keyboard modifiers, tap counts and double-tap distance, gesture arbitration with live contents, Ink Pencil adapter evidence | done (NoteCore Stage 3g); checked on an iPad with a keyboard and Apple Pencil (2026-11-29) |

Decisions (user, 2026-11-28): R-LIVE-1 follows NoteCore L-2; rotation is a capability
without built-in UI; a locked content is selectable but unchangeable, and a locked group
locks its members.

