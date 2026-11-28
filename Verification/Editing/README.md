# Groups, lock and read-only — model check

Model: [Editing.tla](Editing.tla), written from the Stage 3b contract in
[Sources/NoteCore/SPEC.md](../../Sources/NoteCore/SPEC.md) (G-2..G-4, L-1, L-2, RO-1)
before the Swift implementation. It is a specification-derived model and proves
nothing about Swift code by itself. Geometry is abstract: a drop may choose any
container the contract allows, or none. The app applies each edit at once and may
change locks, parents and containers at any time, also during a drag.

## Run

```bash
java -XX:+UseParallelGC -cp path/to/tla2tools.jar tlc2.TLC \
  -workers auto -deadlock -checkpoint 0 -metadir "${TMPDIR:-/tmp}/tlc-editing" \
  -config Editing.cfg Editing.tla
```

## Properties

| Property | Contract |
|---|---|
| `StaysAcyclic` | G-1, G-3: the parent links stay a forest after every applied edit |
| `ReadOnlyNoEdits` | RO-1 |
| `NoPinnedChange` | L-2: no edit moves, re-parents or deletes a pinned content |
| `WithDescendants` | G-2, G-4: a move or delete includes every descendant of what it names |
| `ValidDrop` | G-3: a root is dropped only into a container that is not moved and not pinned |
| `NoDragFromPinned` | L-2: a press on a pinned content starts no drag |

## Result (2026-11-28), C = 3 contents, every forest, lock set, container set, read-only

```
Model checking completed. No error has been found.
52261600 states generated, 50744 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 7.
```

The first run violated `WithDescendants`: the app made a content a member of a container
during the container's drag, and the release did not move it. The contract now cancels a
drag when the app pins a moving content, changes its parent or changes its descendants
(G-2), as a frame change already does.

| Mutant | Result |
|---|---|
| A move leaves out descendants | `WithDescendants` violated |
| A drop into a pinned container | `ValidDrop` violated |
| Delete while read-only | `ReadOnlyNoEdits` violated |
| App changes during a drag never cancel it | `NoPinnedChange` violated |
| A press on a pinned content starts a drag | `NoDragFromPinned` violated (first passed: added the property) |
| A drop into the root's own descendant | equivalent: descendants always move with the root, so `t \notin moved` already excludes them |
