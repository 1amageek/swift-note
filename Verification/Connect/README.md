# Connection drafts — model check

Model: [Connect.tla](Connect.tla), written from the Stage 3e contract in
[Sources/NoteCore/SPEC.md](../../Sources/NoteCore/SPEC.md) (CN-3, CN-4) before the Swift
implementation. It is a specification-derived model and proves nothing about Swift code
by itself. Contents are abstract, the rule refuses `a -> c` and self-loops, and `other`
stands for any interaction a press starts that is not a connection draft.
`PointerCancel` stands for the pointer-side cancellations (a cancelled gesture, an input
claim, a two-finger gesture); `Cancel` for the app's `cancel()` and the surface going
away.

## Run

```bash
java -XX:+UseParallelGC -cp path/to/tla2tools.jar tlc2.TLC \
  -workers auto -deadlock -checkpoint 0 -metadir "${TMPDIR:-/tmp}/tlc-connect" \
  -config Connect.cfg Connect.tla
```

## Properties

| Property | Contract |
|---|---|
| `OneOwner` | CN-3: a draft has exactly one owner, the pointer or the app |
| `DraftConsistent` | K-3: the source is present; a target is present and judged by the rule |
| `OutcomesFollowRule` | CN-4: connect edits only for accepted pairs, rejections only for refused ones |
| `Alternate`, `CommittedMatchesEdits` | CN-4: began and ended alternate; ended is committed exactly when an edit came with it |
| `PointerLeavesAppDraft`, `AppLeavesPointerDraft` | CN-3: one owner's steps never move or end the other's draft |
| `OneOutcome` | CN-4: one ending has at most one outcome |

## Result (2026-11-28), three contents, at most 8 steps

```
Model checking completed. No error has been found.
209068 states generated, 43410 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 9.
```

| Mutant | Result |
|---|---|
| A pointer release ends any draft, also the app's | `PointerLeavesAppDraft` violated |
| The app begins while another interaction is active | `Alternate` violated |
| A refused target also emits a connect edit | `OutcomesFollowRule` violated |
| Pointer moves change any draft's target | `PointerLeavesAppDraft` violated |
| A cancelled pointer gesture (or a claim, or a two-finger gesture) ends any draft | `PointerLeavesAppDraft` violated |
| A draft whose target is absent at the end reports a rejection | equivalent: K-3 clears a removed target, so a set target is always present at the end |
