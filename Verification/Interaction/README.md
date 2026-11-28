# Interaction state machine — model check

Model: [Interaction.tla](Interaction.tla), written from the Stage 2 contract in
[Sources/NoteCore/SPEC.md](../../Sources/NoteCore/SPEC.md) before the Swift
implementation. It is a specification-derived model; it is not generated from
the Swift code and proves nothing about the Swift code by itself.

## Run

```bash
java -XX:+UseParallelGC -cp path/to/tla2tools.jar tlc2.TLC \
  -workers auto -deadlock -metadir "${TMPDIR:-/tmp}/tlc-interaction" \
  -config Interaction.cfg Interaction.tla
```

`-metadir` keeps TLC's state files (gigabytes for larger bounds) out of the
repository. `-deadlock` disables deadlock reporting: the bound constraint makes states at
the bound terminal, which is expected.

## Result with insert presses (2026-11-28, review fix)

`PressInsert` starts a joint drag whose live joints already hold the inserted joint
(`baseRoute`); `jmoved` records a move since the press. New property
`JointEditNeedsMove`: a joint drag emits a reroute only after it moved.

```
Model checking completed. No error has been found.
613607968 states generated, 21384448 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 13.
```

| Mutant | Result |
|---|---|
| Release compares only with the joints at the press (the reviewed defect: an insert click emitted a reroute) | `JointEditNeedsMove` violated |

Not modeled: J-5 routes (unit tested), connector endpoints and dangling (unit tested).

## Result with auto-fit (2026-11-27, Stage 2d)

With the `AutoFit` transition (a fitting content reports a size):

```
Model checking completed. No error has been found.
133262560 states generated, 4844160 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 13.
```

| Mutant | Result |
|---|---|
| Auto-fit a content during its drag or resize | `BeforeIsAppValue` violated |
| Auto-fit to the size the content already has | `EditsNonEmpty` violated |

## Result with delete (2026-11-27, Stage 2b)

Same bounds as below, with the `DeleteSelection` transition:

```
Model checking completed. No error has been found.
100129152 states generated, 3951360 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 13.
```

D-1 and D-2 are checked by the restated `EditsOnlyAtRelease` and
`BeforeIsAppValue`. Mutants, each rejected:

| Mutant | Result |
|---|---|
| Delete while editing | `EditsOnlyAtRelease` violated |
| Delete names contents that are not present | `BeforeIsAppValue` violated |
| Delete during a drag | `EditsOnlyAtRelease` violated |

## Result with editing mode (2026-11-27, Stage 2c)

Same bounds plus `Editable = {a, c}`:

```
Model checking completed. No error has been found.
61416736 states generated, 2406992 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 13.
```

Added properties: `EditingNotInteracting` (E-1), `EditingWritesValid` (E-2),
`PressEndsEditing` (E-3). Mutants, each rejected:

| Mutant | Result |
|---|---|
| A double click makes a non-editable content the edited one | `EditingWritesValid` violated |
| A press on a content keeps editing | `PressEndsEditing` violated |
| The app setting `editing` to a dragged content does not remove it from the drag | `EditingNotInteracting` violated |

## Result (2026-11-27, Stage 2, before editing mode)

Bounds: 3 contents (2 resizable), positions {0, 1}, sizes {1, 2}, at most 1
edit and 2 app changes per behavior.

```
Model checking completed. No error has been found.
25850928 states generated, 1226960 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 13.
```

Checked: `TypeOK`, `Structure` (S-1, S-7), `StartIsCurrent`, `EditsNonEmpty`
(S-3), `ResizeWithinLimits` (S-8), and the action properties
`EditsOnlyAtRelease` (S-2), `BeforeIsAppValue` (S-4), `CancelIsSilent` (S-5),
`SelectionAddsOnlyPresent` (S-6).

A larger run (positions {0, 1, 2}, 2 edits) explored 54.6 million distinct states
without a violation before it was stopped; it is not a completed check.

## Counterexample found and fixed

The first contract kept a snapshot of the selection when a rectangle
selection started and wrote `snapshot ∪ rectangle` at release. TLC found:
additive rectangle press with selection {a} → the app removes `a` and clears
the selection → release writes {a}, re-adding a removed ID and discarding the
app's change (violates S-6). The contract now uses the selection current at
release.

## Mutation check

Each mutant changes one line of the model; TLC must reject it.

| Mutant | Result |
|---|---|
| Emit a move edit even when nothing changed | `EditsNonEmpty` violated |
| Keep a content in the drag after the app changed or removed it | `Structure` violated |
| Cancel writes the rectangle preview into the selection | `CancelIsSilent` violated |
| Drop `∩ present` at rectangle release | Not detected: equivalent mutant, because the app removing a content also removes it from the preview (`Leave`) |

## Scope

- Not modeled: geometry beyond one coordinate and one size, multiple
  simultaneous pointers, viewport input (independent by contract), and
  liveness (an interaction ends only when the user releases or cancels).
- The Swift implementation is checked against the same transitions by
  `InteractionMachineTests`; that correspondence is by tests, not by proof.

## Result with connection drag (2026-11-27, Stage 2h)

`PressPort`, `ConnectMove`, `ConnectRelease`, and the K-3 cases of `AppRemove` and
`AppSetEditing`; `Connectable = {a, b}`, `RejectedTargets = {c}`; new invariant
`ConnectionsAccepted`; `Structure`, `EditsOnlyAtRelease`, `BeforeIsAppValue`,
`CancelIsSilent`, `EditingNotInteracting` and `PressEndsEditing` extended. Run with
`-checkpoint 0` (no duplicate state files on disk):

```
Model checking completed. No error has been found.
161432576 states generated, 5887584 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 13.
```

Mutants (bound `MaxAppChanges = 1`), each rejected:

| Mutant | Result |
|---|---|
| Release connects without the rule's acceptance | `ConnectionsAccepted` violated |
| A port press keeps editing | `PressEndsEditing` violated |
| The source disappearing does not cancel | `Structure` violated |

Not modeled: connector selection (an idle selection write, like an additive press)
and connector geometry.

## Result with joints and handles (2026-11-28, Stages 2i and 2h K-1)

`PressJoint`, `JointMove`, `JointRelease`, `RemoveJoint`, `AppRemoveConnector`,
`AppReroute` (connectors `{k}`, routes `{0, 1}`), and `PressPort` from a declared
handle of an unselected content (`DeclaredHandles = {b}`):

```
Model checking completed. No error has been found.
543000992 states generated, 18662656 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 13.
```

Mutants (bound `MaxAppChanges = 1`), each rejected:

| Mutant | Result |
|---|---|
| A joint release emits an edit although nothing changed | `EditsNonEmpty` violated |
| The app changing the joints does not cancel a joint drag | `Structure` violated |
| A joint press keeps editing | `PressEndsEditing` violated |

Not modeled: J-5 (joints carried in a move edit) and geometry.
