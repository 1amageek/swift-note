---------------------------- MODULE Connect ----------------------------
(***************************************************************************)
(* Connection drafts driven by the pointer or by the app (NoteCore Stage   *)
(* 3e CN-3, CN-4), written from the contract before the Swift code.        *)
(* Contents are abstract; the rule is a fixed set of refused pairs. "other"*)
(* stands for any non-connect interaction a press can start.               *)
(***************************************************************************)
EXTENDS Naturals, Sequences

CONSTANTS Contents, MaxSteps

\* The rule refuses a -> c (and self-loops, in Rule).
Refused == {<<"a", "c">>}

None == "none"

VARIABLES
    mode,      \* "idle", "connect", "other"
    owner,     \* "pointer", "app" or None
    src, tgt,  \* draft source and target (None without one)
    accepted,  \* whether the rule accepts src -> tgt
    down,      \* the pointer is pressed
    present,   \* contents in the app's data
    edits,     \* connect edits emitted
    rejects,   \* rejected connections reported
    events,    \* began / ended events of connect drafts
    last,      \* the last step, for step properties
    steps

vars == <<mode, owner, src, tgt, accepted, down, present, edits, rejects, events, last, steps>>

Rule(s, t) == <<s, t>> \notin Refused /\ s # t

Init ==
    /\ mode = "idle" /\ owner = None /\ src = None /\ tgt = None /\ accepted = FALSE
    /\ down = FALSE /\ present = Contents
    /\ edits = <<>> /\ rejects = <<>> /\ events = <<>>
    /\ last = "init" /\ steps = 0

Step(name) == last' = name /\ steps' = steps + 1

Idle == mode' = "idle" /\ owner' = None /\ src' = None /\ tgt' = None /\ accepted' = FALSE

\* K-2, CN-4: the end of a draft, whoever drives it.
Finish ==
    /\ Idle
    /\ IF tgt # None /\ tgt \in present /\ src \in present
       THEN IF accepted
            THEN /\ edits' = Append(edits, <<src, tgt>>) /\ rejects' = rejects
                 /\ events' = Append(events, [k |-> "ended", committed |-> TRUE])
            ELSE /\ rejects' = Append(rejects, <<src, tgt>>) /\ edits' = edits
                 /\ events' = Append(events, [k |-> "ended", committed |-> FALSE])
       ELSE /\ edits' = edits /\ rejects' = rejects
            /\ events' = Append(events, [k |-> "ended", committed |-> FALSE])

\* K-1 / CN-2: a press on a start area of a present content starts a pointer draft; any
\* other press may start another interaction. Presses during an interaction start nothing.
PointerPressPort(c) ==
    /\ ~down /\ down' = TRUE
    /\ IF mode = "idle" /\ c \in present
       THEN /\ mode' = "connect" /\ owner' = "pointer" /\ src' = c /\ tgt' = None /\ accepted' = FALSE
            /\ events' = Append(events, [k |-> "began"])
       ELSE UNCHANGED <<mode, owner, src, tgt, accepted, events>>
    /\ UNCHANGED <<present, edits, rejects>>
    /\ Step("pointerPress")

PointerPressOther ==
    /\ ~down /\ down' = TRUE
    /\ IF mode = "idle" THEN mode' = "other" ELSE UNCHANGED mode
    /\ UNCHANGED <<owner, src, tgt, accepted, present, edits, rejects, events>>
    /\ Step("pointerPress")

\* CN-3: pointer moves drive only the pointer's draft.
PointerMove(t) ==
    /\ down /\ (t = None \/ t \in present)
    /\ IF mode = "connect" /\ owner = "pointer"
       THEN tgt' = t /\ accepted' = (t # None /\ Rule(src, t))
       ELSE UNCHANGED <<tgt, accepted>>
    /\ UNCHANGED <<mode, owner, src, down, present, edits, rejects, events>>
    /\ Step("pointerMove")

PointerRelease ==
    /\ down /\ down' = FALSE
    /\ IF mode = "connect" /\ owner = "pointer" THEN Finish
       ELSE IF mode = "other" THEN /\ Idle /\ UNCHANGED <<edits, rejects, events>>
       ELSE UNCHANGED <<mode, owner, src, tgt, accepted, edits, rejects, events>>
    /\ UNCHANGED present
    /\ Step("pointerRelease")

\* A cancelled pointer gesture, a two-finger gesture or an input claim: ends only what
\* the pointer started (CN-3).
PointerCancel ==
    /\ down /\ down' = FALSE
    /\ IF mode = "connect" /\ owner = "pointer"
       THEN /\ Idle /\ events' = Append(events, [k |-> "ended", committed |-> FALSE])
       ELSE IF mode = "other" THEN /\ Idle /\ UNCHANGED events
       ELSE UNCHANGED <<mode, owner, src, tgt, accepted, events>>
    /\ UNCHANGED <<present, edits, rejects>>
    /\ Step("pointerCancel")

\* CN-3: the app begins only when nothing is active and the source is present.
AppBegin(c) ==
    /\ mode = "idle" /\ c \in present
    /\ mode' = "connect" /\ owner' = "app" /\ src' = c /\ tgt' = None /\ accepted' = FALSE
    /\ events' = Append(events, [k |-> "began"])
    /\ UNCHANGED <<down, present, edits, rejects>>
    /\ Step("appBegin")

AppMove(t) ==
    /\ mode = "connect" /\ owner = "app" /\ (t = None \/ t \in present)
    /\ tgt' = t /\ accepted' = (t # None /\ Rule(src, t))
    /\ UNCHANGED <<mode, owner, src, down, present, edits, rejects, events>>
    /\ Step("appMove")

AppEnd ==
    /\ mode = "connect" /\ owner = "app"
    /\ Finish
    /\ UNCHANGED <<down, present>>
    /\ Step("appEnd")

\* The app's cancel, or the surface going away, ends any interaction without an edit.
Cancel ==
    /\ mode # "idle"
    /\ Idle
    /\ events' = IF mode = "connect" THEN Append(events, [k |-> "ended", committed |-> FALSE]) ELSE events
    /\ UNCHANGED <<down, present, edits, rejects>>
    /\ Step("cancel")

\* K-3: the source disappearing ends the draft; the target disappearing clears it.
AppRemove(c) ==
    /\ c \in present
    /\ present' = present \ {c}
    /\ IF mode = "connect" /\ src = c
       THEN /\ Idle /\ events' = Append(events, [k |-> "ended", committed |-> FALSE])
       ELSE /\ UNCHANGED <<mode, owner, src, events>>
            /\ IF mode = "connect" /\ tgt = c THEN tgt' = None /\ accepted' = FALSE ELSE UNCHANGED <<tgt, accepted>>
    /\ UNCHANGED <<down, edits, rejects>>
    /\ Step("appRemove")

AppAdd(c) ==
    /\ c \notin present
    /\ present' = present \cup {c}
    /\ UNCHANGED <<mode, owner, src, tgt, accepted, down, edits, rejects, events>>
    /\ Step("appAdd")

Next ==
    /\ steps < MaxSteps
    /\ \/ \E c \in Contents : PointerPressPort(c) \/ AppBegin(c) \/ AppRemove(c) \/ AppAdd(c)
       \/ PointerPressOther
       \/ \E t \in Contents \cup {None} : PointerMove(t) \/ AppMove(t)
       \/ PointerRelease \/ PointerCancel \/ AppEnd \/ Cancel

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
TypeOK ==
    /\ mode \in {"idle", "connect", "other"}
    /\ owner \in {"pointer", "app", None}
    /\ src \in Contents \cup {None} /\ tgt \in Contents \cup {None}
    /\ present \subseteq Contents

\* CN-3: a draft has exactly one owner; nothing else has one.
OneOwner ==
    /\ (mode = "connect") <=> (owner # None)
    /\ (mode = "connect") <=> (src # None)

\* K-3: the source is present; a target is present and judged by the rule.
DraftConsistent ==
    mode = "connect" =>
        /\ src \in present
        /\ (tgt # None => tgt \in present /\ accepted = Rule(src, tgt))
        /\ (tgt = None => ~accepted)

\* CN-4: edits only for accepted pairs, rejections only for refused ones.
OutcomesFollowRule ==
    /\ \A i \in 1..Len(edits) : Rule(edits[i][1], edits[i][2])
    /\ \A i \in 1..Len(rejects) : ~Rule(rejects[i][1], rejects[i][2])

\* CN-4: began and ended alternate, began first; ended committed iff an edit came with it.
Alternate ==
    \A i \in 1..Len(events) :
        events[i].k = IF i % 2 = 1 THEN "began" ELSE "ended"

NumEnded(c) == Len(SelectSeq(events, LAMBDA e : e.k = "ended" /\ e.committed = c))
CommittedMatchesEdits == NumEnded(TRUE) = Len(edits)

\* CN-3: the pointer never moves or ends the app's draft, nor the app the pointer's.
PointerLeavesAppDraft ==
    [][(owner = "app" /\ last' \in {"pointerPress", "pointerMove", "pointerRelease", "pointerCancel"})
        => UNCHANGED <<mode, owner, src, tgt, accepted, edits, rejects>>]_vars
AppLeavesPointerDraft ==
    [][(owner = "pointer" /\ last' \in {"appBegin", "appMove", "appEnd"})
        => UNCHANGED <<mode, owner, src, tgt, accepted, edits, rejects>>]_vars

\* CN-4: one draft ends with at most one outcome.
OneOutcome ==
    [][Len(edits') + Len(rejects') <= Len(edits) + Len(rejects) + 1]_vars
=============================================================================
