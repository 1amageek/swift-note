# Ink stroke lifecycle — model check

Model: [Ink.tla](Ink.tla), written from [Sources/NoteInk/SPEC.md](../../Sources/NoteInk/SPEC.md)
(I-IN-2..I-IN-9, I-E-4, I-E-5, I-E-8, I-R-4, I-R-5, I-D-5) and NoteCore Stage 2k N-INPUT-2 before the Swift
implementation. It is a specification-derived model; it proves nothing about Swift code
by itself. One Pencil touch (a stroke, a claimed or blocked touch, or an eraser drag)
with the app, the Canvas pass, NoteCore's interaction and the viewport as environment.
Samples are abstract (count, indices still expecting estimated updates, whether
predicted samples are shown).

## Run

```bash
java -XX:+UseParallelGC -cp path/to/tla2tools.jar tlc2.TLC \
  -workers auto -deadlock -checkpoint 0 -metadir "${TMPDIR:-/tmp}/tlc-ink" \
  -config Ink.cfg Ink.tla
```

`-deadlock` disables deadlock reporting: finished touches are terminal states.

## Properties

| Property | Contract |
|---|---|
| `OneEdit` | I-D-5: at most one edit per touch; `add` only for ink; `erase` only for a stroke-eraser drag and `split` only for a pixel-eraser drag, each listing exactly the touched strokes the app still stores (I-E-5), and none when none is left; a cancelled stroke emits nothing |
| `DimmedWhileErasing` | I-E-8: what an eraser drag will remove is shown dimmed while the drag is active and only then |
| `NoPredictedCommitted` | I-IN-3: committed samples never include predicted ones |
| `AddOnlyWhenSettled` | I-IN-4: the add edit only after the end, when no sample expects updates or the wait timed out |
| `NeverMissing` | I-R-4, I-R-5: an ink stroke is shown live from its first sample; after commit it is shown live or by the Canvas; the Canvas shows only what the app stored; a cancelled stroke and non-ink touches show nothing live |
| `ClaimBlocksNoteCore` | N-INPUT-2: while the Pencil holds its claim, NoteCore runs no interaction, emits no edit and the viewport stays; taking the claim cancels NoteCore's interaction without an edit |
| `EndedCommits` (liveness) | An ended stroke commits (the timeout guarantees it) |
| `LiveRetires` (liveness) | A stored stroke stops being drawn by the live layer |
| `RejectedLeaves` (liveness) | A stroke the app does not store disappears |

## Result (2026-11-28)

```
Model checking completed. No error has been found.
6694 states generated, 1756 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 16.
```

Bounds: `MaxSamples = 3`, `MaxMarked = 2`. Eraser kinds (2026-11-28): `ekind` (stroke or
pixel eraser), `vanished` (touched strokes the app removed during the drag) and
`dimmed` were added; the erasing geometry is checked by `InkErasingTests`.

| Mutant | Result |
|---|---|
| Commit when ended without waiting for updates or the timeout | `AddOnlyWhenSettled` violated |
| Predictions kept at the end and committed | `NoPredictedCommitted` violated |
| A cancelled stroke emits an add | `OneEdit` violated |
| The live layer is removed at commit, before a pass drew the stroke | `NeverMissing` violated |
| A finger starts a NoteCore interaction during a stroke | `ClaimBlocksNoteCore` violated |
| A late estimated update after a timeout commit emits a second edit | `OneEdit` violated |
| A pixel-eraser drag emits `erase` instead of `split` | `OneEdit` violated |
| The dimming stays after the drag ends | `DimmedWhileErasing` violated |
| The edit also lists touched strokes the app removed during the drag | `OneEdit` violated |

## Several strokes (I-IN-11)

The model is of one touch and did not change: each stroke keeps its own lifecycle. Strokes
that wait for estimated values at the same time are outside it; their order is checked by
enumeration in Swift (`InkLayerTests`), not by TLC.

## Transition table for `InkStrokeCapture` (pure state machine)

States: `idle`, `active(origin)`, `ended`, `committed`, `cancelled`, `done`; origin is
`ink`, `claimed`, `blocked` or `eraser`. Display state (`live`, `applied`, `drawn`)
belongs to the stroke after commit. "Claim" is N-INPUT-2.

| Event | Guard | Effect |
|---|---|---|
| `begin(sample, blocked, claimed)` | `idle` | blocked → `active(blocked)`, no claim, nothing drawn (the content gets the touch). claimed → `active(claimed)`, take claim, report `began` to the app, nothing drawn. eraser tool → `active(eraser)`, take claim. Otherwise → `active(ink)`, take claim, samples = [sample] (record its `estimationUpdateIndex` if it expects updates), live layer shows it. Taking the claim cancels NoteCore's running interaction silently |
| `move(samples, predicted)` | `active(ink)` | append measured samples (record expecting ones by update index); replace predicted samples with `predicted`; update the live layer |
| `move(samples, _)` | `active(claimed)` | report `moved` with world samples to the app |
| `move(samples, _)` | `active(eraser)` | mark strokes the path touches: whole (stroke eraser) or their touched ranges (pixel eraser); shown dimmed |
| `estimatedUpdate(index, final)` | stroke has a sample with `index` (any of `active`, `ended`, `committed`) | update that sample's values; if `final`, it no longer expects updates. After `committed`, change nothing that was emitted |
| `noLongerExpected(index)` | as above | the sample no longer expects updates |
| `end` | `active(ink)` | → `ended`; drop predicted samples; release claim; if no sample expects updates, `commit` at once |
| `end` | `active(eraser)` | → `done`; release claim; clear the dimming; for the touched strokes still stored emit one edit: `erase` (stroke eraser) or `split` with their pieces (pixel eraser); none if none is left |
| `end` | `active(claimed)` / `active(blocked)` | → `done`; release claim (claimed: report `ended`); no ink edit |
| `cancel` | `active(_)` | ink → `cancelled`, live layer cleared; others → `done` (claimed: report `cancelled`); release claim; no edit |
| `timeout` | `ended` and some sample still expects updates | settled: `commit` |
| `commit` (internal) | `ended` and settled (none expecting, or timed out) | → `committed`; emit one `add` edit with the measured samples only; the live layer keeps showing the stroke |
| `appApplied(present)` | `committed`, not yet answered | present → wait for `passDrew`; absent → clear the live layer |
| `passDrew(revision)` | `committed`, applied, the revision contains the stroke | clear the live layer (the pass shows the stroke from now on, as a pending vector then from tiles) |
| finger touch | claim held | ignored by NoteCore (palm) |
| viewport change | claim held | not applied |
