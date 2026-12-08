# LiveNode presentation and handoff — model check

Model: [Live.tla](Live.tla), written from the Stage 2j contract in
[Sources/NoteCore/SPEC.md](../../Sources/NoteCore/SPEC.md) before the Swift
implementation. One content; the capture outcome is nondeterministic.

```bash
java -cp path/to/tla2tools.jar tlc2.TLC -deadlock -checkpoint 0 \
  -metadir "${TMPDIR:-/tmp}/tlc-live" -config Live.cfg Live.tla
```

## Result (2026-11-28, revised after review)

Registration is no longer an input: it follows the content's Canvas view (shown while
resident) and its overlay row (L-1a: only while resident or edited); views appear and
disappear with lag, under weak fairness. A capture needs the mounted row's provider;
a remount retries a pending handoff (L-3a). Checked invariants plus the liveness
property `LeftResidencyUnregisters`.

```
Model checking completed. No error has been found.
3516 states generated, 416 distinct states found, 0 states left on queue.
```

Two counterexamples found while writing the contract changed it:

| Counterexample | Contract change |
|---|---|
| Editing ends, the content leaves residency before the capture, returns: the Canvas draws the poster from before the interaction | L-6: unregistering during a pending handoff drops the poster |
| Editing starts while the content is not registered (the edited content is drawn only by the overlay), then registers: no latch, stale poster | L-1: registration counts the Canvas pass and the overlay; registering during an interaction latches |

Mutants, each rejected:

| Mutant | Result |
|---|---|
| Interaction end clears the latch without waiting for the capture | `CanvasHasPoster` violated |
| Panning hides the edited content | `EditedStaysLive` violated |
| Unregistering keeps a poster from before the interaction | `CanvasHasPoster` violated |
| Registering during an interaction does not latch | `CanvasHasPoster` violated |
| A mounted row's own registration keeps the row (review finding B1) | `LeftResidencyUnregisters` violated |
| Interaction end without a provider counts as success (review finding H4) | `CanvasHasPoster` violated |
| A remounted row does not retry the pending handoff | `HandoffAttempted` violated |
| A capture succeeds keeping the poster from before the interaction (review finding H4) | `CanvasHasPoster` violated |

The first version (100 states) modeled registration as an independent input, so it
could not show a row keeping itself registered (B1); the review found it in the code.

## Result with sharp posters (2026-11-28, L-7)

`sharp` (the poster has enough pixels for the zoom) is cleared by `ZoomInPastPoster`
and set by every capture; `SharpenCapture` recaptures a visible, still content.
Presentation row 3 includes "poster not sharp".

```
Model checking completed. No error has been found.
5790 states generated, 648 distinct states found, 0 states left on queue.
```

| Mutant | Result |
|---|---|
| Presentation ignores sharpness | `CanvasPosterSharp` violated |
| Sharpness checked before panning (the live view comes up while zooming) | `MovingKeepsCanvas` violated |


## Result with loading contents (2026-11-28, Stage 3f D-4)

`loading` is the app's. A store inside a running capture is refused while it holds
(`RefuseStore`); the capture then completes without a poster (`RefusedCompletes`) and
the latch stays. Loading ending retries a refused handoff at once, or, while the refused
capture still runs, from its completion. `posterLoading` records a poster stored while
loading; the ghost `owed` records a retry the refusal owes until a capture starts again.
New invariants `NoPosterWhileLoading` and `LoadedRetries`.

```
Model checking completed. No error has been found.
17306 states generated, 1736 distinct states found, 0 states left on queue.
```

| Mutant | Result |
|---|---|
| A capture stores while loading | `NoPosterWhileLoading` violated |
| Loading ending does not retry | `LoadedRetries` violated |
| The initial capture runs while loading | `NoPosterWhileLoading` violated |
| A refused capture releases the latch | `CaptureScope` violated |
| Sharpening runs while loading | `NoPosterWhileLoading` violated |
| A capture refused in flight does not retry when loading ended meanwhile | `LoadedRetries` violated |

The earlier mutants were checked again on this model; "unregistering keeps a poster from
before the interaction" (poster and staleness kept) is still rejected by
`CanvasHasPoster`. Keeping the poster while clearing its staleness is a different change
that the model does not reject, since it then counts the poster as fresh.

## Result with the app's input condition (2026-12-08)

`input` (the app's `liveInput` condition, for example a playing video whose own controls are
used) is a third intent beside `editing` and `keep`: while it holds the content is live and
its row takes input. `Hittable` is `Visible /\ (editing \/ input)`; the new invariant
`AppInputHittable` says a content under the input condition takes input whenever the
viewport is still, and `RowConsistent` that the live condition alone gives none.

```
Model checking completed. No error has been found.
44330 states generated, 2504 distinct states found, 0 states left on queue.
```

| Mutant | Result |
|---|---|
| The input condition is not an intent (the content is not kept live by it) | `HandoffAttempted` violated |
| The row ignores the input condition (input only while edited, as before) | `AppInputHittable` violated |
| The live condition alone gives input | `RowConsistent` violated |
| A content under the input condition stays live while the viewport moves | `MovingKeepsCanvas` violated |
