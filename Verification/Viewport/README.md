# Viewport motion — model check

Model: [Viewport.tla](Viewport.tla), written from the Stage 3c contract in
[Sources/NoteCore/SPEC.md](../../Sources/NoteCore/SPEC.md) (V-3..V-5) before the Swift
implementation. It is a specification-derived model and proves nothing about Swift code
by itself. Positions are abstract; user gestures, commands with and without an animation,
animation frames and the idle latch are the steps.

## Run

```bash
java -XX:+UseParallelGC -cp path/to/tla2tools.jar tlc2.TLC \
  -workers auto -deadlock -checkpoint 0 -metadir "${TMPDIR:-/tmp}/tlc-viewport" \
  -config Viewport.cfg Viewport.tla
```

## Properties

| Property | Contract |
|---|---|
| `Alternate` | V-5: viewport began and ended events alternate, began first |
| `BindingWhenStill`, `NoWriteWhileMoving` | V-4: the app's binding is written once, when a motion ends |
| `ReachesTarget` | V-3: an animation ends at its target unless a user gesture stopped it or a command replaced it |
| `AnimationEnds`, `MotionEnds` | V-3, V-5: once gestures and commands stop, the animation and the motion end |

## Result (2026-11-28), Positions = {1, 2, 3}, at most 4 events

```
Model checking completed. No error has been found.
2838 states generated, 252 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 10.
```

Two first drafts of the properties were wrong, not the design: `ReachesTarget` did not
allow a command without an animation to replace one (V-3 allows it), and the liveness
properties did not assume that gestures and commands eventually stop (an app that issues
commands forever keeps the viewport moving).

| Mutant | Result |
|---|---|
| The binding is written while the motion goes on | `NoWriteWhileMoving` violated |
| A second began while moving | `Alternate` violated |
| An animation ends before its target | `ReachesTarget` violated |
| The idle latch ends a motion while an animation runs | `BindingWhenStill` violated |

## Result with document switches (2026-11-28, Stage 3f D-2)

`Switch(p)` shows the other document, whose binding holds `p`: the animation stops, a
motion ends without a write (with its ended event), and the note adopts `p`. `doc` and
`tdoc` (the document whose command started the animation) are added; new properties
`AnimationOfShownDocument` and `SwitchAdopts`.

```
Model checking completed. No error has been found.
8643 states generated, 618 distinct states found, 0 states left on queue.
```

| Mutant | Result |
|---|---|
| A switch keeps the running animation | `AnimationOfShownDocument` violated |
| A switch writes the old viewport into the binding | `BindingWhenStill` violated |
| A switch ends a motion without an ended event | `Alternate` violated |
