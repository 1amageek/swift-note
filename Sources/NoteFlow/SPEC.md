# Flow — Stage F1 Contract (Directed Graph Rules)

Flow builds graph semantics on NoteCore's public connector API
([NoteCore SPEC](../NoteCore/SPEC.md), Stages 2h and 2i).

Status: contract for implementation (2026-11-27). Module `NoteFlow` depends on NoteCore
only through its public API.

- `FlowPortKind` (`input`, `output`, `both`) and `FlowConnectionRule`
  (directed: output → input only; self-loops; duplicates; maximum connections per
  input port) decide whether a `NoteConnection` is allowed, given the existing
  connections and the kind of each endpoint's port.
- `Note.flowConnectionRule(_:connections:portKind:)` installs the rule as the note's
  connection rule; a drag from an input to an output is accepted as the reversed
  connection. `FlowConnectionRule.normalized(_:portKind:)` returns the connection as
  output → input, for the app to store from the `.connect` edit.
- `.flowPorts(_:)` declares a content's input and output ports as handles (K-1: a
  drag can start from them without selecting the content) and draws them inside the
  content's frame, so a node view gets visible input and output handles with one modifier.
- F-1: `accepts` is true exactly when the connection, read output → input
  (`normalized`), is not a self-loop (unless allowed), does not repeat an existing
  connection between the same ports (unless allowed), and does not exceed the target
  input's maximum. An endpoint without a kind (no port, a standard port, an unknown
  port) is not a flow port: such a connection is refused, so a drop on a node's body
  or a standard port cannot bypass the direction or the maximum. A port that may start
  and end is declared `.both`.

Review fix (2026-11-28): F-1 previously read endpoints without a kind as `both`, so
in the sample (`maximumPerInput: 1`) a drop on a full node's body was accepted and a
drag from an input-only node's standard `trailing` port gave it an output. Evidence:
`FlowConnectionRuleTests.direction`, `.maximum` (red before the fix).

## Stage 2h verification (2026-11-27)

| Contract | Evidence |
|---|---|
| K-1..K-3 (model) | `Verification/Interaction`: 5,887,584 states, no violation; 3 mutants rejected |
| K-1..K-3 (implementation) | `NoteConnectorTests` machine tests |
| C-1 dangling and duplicate IDs | `NoteConnectorTests.index`, `NoteConnectorIntegrationTests.dangling` |
| Border attachment, ports, routes, end marks | `NoteConnectorTests.border`, `.shapes`, `.ports` |
| Drawn below contents; follows a drag in the same pass | `NoteConnectorIntegrationTests.drawsAndFollows` (pixels) |
| C-2: connectors of moved contents drawn although their indexed bounds are off screen; index fast path after moves | `NoteConnectorTests.movedContents`, `.fastPath` (both checked against mutants) |
| Selection, Delete with attached connectors | `NoteConnectorIntegrationTests.selectAndDelete`, `NoteConnectorTests.deletion` (mutant rejected) |
| Connection drag: accepted, empty space, rejected by the rule | `NoteConnectorIntegrationTests.connectDrag` |
| Table row ports | `NoteConnectorIntegrationTests.tableRowPort` |

Performance (release, 20,000 dense contents, 19,900 curved connectors vs none;
`NoteCoreBenchmark --connectors`, two rounds each; this machine was noisy, baseline
P4 varied 23–43 ms between rounds):

| | No connectors | 19,900 connectors |
|---|---|---|
| Pan median | 8.2–15.4 ms | 10.0–18.2 ms |
| Pan p95 | 12.4–21.4 ms | 13.5–24.8 ms |
| App moves one content (P4) median | 22.9–43.3 ms | 39.2–69.5 ms |

Open: P4 grows by O(E) per app data change because the connectors given to
`noteConnectors` are read into records on every change (the same class as the open
O(N) P4 gap for contents). The index itself takes the fast path (about 0.8 ms for
19,900 connectors after one move).


## Stage F1 verification (2026-11-28)

| Contract | Evidence |
|---|---|
| F-1 direction, normalization, self-loops, duplicates, maximum per input | `NoteFlowTests/FlowConnectionRuleTests` |
| Handles from `.flowPorts`, drag from an unselected output to an input, reversed drags stored output → input, refused output → output and full inputs, with real events | `NoteCoreTests/FlowIntegrationTests` |
| iOS Simulator build of NoteCore and NoteFlow | `xcodebuild -scheme NoteCore/NoteFlow -destination 'generic/platform=iOS Simulator'` |

# Flow — Stage F2 Contract (Layout)

Status: contract for implementation (2026-11-28). Package requirement: R-FLOW-4.

- `FlowLayout` is the pluggable layout: given a `FlowGraph` (nodes with their frames and
  whether each is fixed, and the connections), it returns new origins. Flow ships no
  algorithm; the app plugs its own.
- `FlowGraph.arrangement(by:connectors:)` runs a layout and returns the result as one
  `NoteEdit.arrange` (NoteCore CN-6), for the app to apply through the same path as the
  user's edits (one undo step).
- F2-1: the edit holds a change for every node whose origin the layout changed, keeping
  its size; fixed nodes and IDs not in the graph are never changed; it is nil when
  nothing changes. `routes` resets (to no joints) the joints of every connector that has
  joints and is attached to a changed node.
- F2-2: a layout that throws, or returns a non-finite origin, yields a typed error
  (`FlowLayoutError`) and no edit.

| Contract | Evidence |
|---|---|
| F2-1, F2-2 | `NoteFlowTests/FlowLayoutTests` |

## Stage F2 verification (2026-11-28)

| Contract | Evidence |
|---|---|
| F2-1 one arrange edit: only changed nodes, sizes kept, fixed, unchanged and unknown IDs ignored, joints reset for connectors with joints attached to a changed node; no change is no edit | `FlowLayoutTests.arrangement`, `.noChange` |
| F2-2 a throwing layout and a non-finite origin are typed errors | `FlowLayoutTests.failures` |
| Mutants: fixed nodes arranged, routes reset only when both ends move — both fail the tests | |
