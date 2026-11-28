--------------------------------- MODULE Ink ---------------------------------
(*
 One Pencil stroke (or eraser drag) through capture, commit and the live-to-Canvas
 handoff, with NoteCore's interaction and viewport as the environment. Written from
 Sources/Ink/SPEC.md (I-IN-2..I-IN-9, I-R-4, I-R-5, I-D-5) and NoteCore Stage 2k
 N-INPUT-2, independently of any Swift code.

 Samples are abstract: `n` measured samples, `expecting` the indices whose estimated
 values still expect an update, `predicted` whether predicted samples are shown.
 `origin` is what the Pencil touch became at its begin: ink, claimed by the app,
 blocked (it began on a content that takes Pencil input), or an eraser drag.
 An eraser drag is a stroke eraser ("vector": removes touched strokes whole) or a
 pixel eraser ("pixel": bitmap and fixed-width bitmap, which replace touched strokes by
 their pieces); the geometry is outside this model (section 4.1, unit tests).
*)
EXTENDS Naturals, Sequences, FiniteSets

CONSTANTS MaxSamples, MaxMarked

VARIABLES
    mode,        \* "idle", "active", "ended", "committed", "cancelled", "done"
    origin,      \* "none", "ink", "claimed", "blocked", "eraser"
    n,           \* measured samples
    expecting,   \* sample indices still expecting estimated updates
    predicted,   \* predicted samples are shown after the measured ones
    timedOut,    \* the configured wait for updates elapsed
    marked,      \* strokes the eraser drag marked
    ekind,       \* "none", "vector", "pixel": the eraser's kind
    vanished,    \* marked strokes the app removed during the drag
    dimmed,      \* the live layer shows what the drag will remove, dimmed
    edits,       \* edits emitted for this touch, in order
    live,        \* the live UIKit layer shows the stroke
    applied,     \* "none", "applied", "rejected": what the app did with the add edit
    drawn,       \* a Canvas pass drew a layer revision containing the stroke
    tiled,       \* the stroke is in its tiles (else drawn as a pending vector)
    nc,          \* NoteCore interaction: "idle", "active"
    ncEdits,     \* edits NoteCore emitted
    panned       \* toggles when the viewport changes

vars == <<mode, origin, n, expecting, predicted, timedOut, marked, ekind, vanished, dimmed,
          edits, live, applied, drawn, tiled, nc, ncEdits, panned>>
eraser == <<ekind, vanished, dimmed>>
display == <<applied, drawn, tiled>>

\* N-INPUT-2: the Pencil holds a claim while a stroke or eraser drag is active.
ClaimHeld == mode = "active" /\ origin \in {"ink", "claimed", "eraser"}
Settled == expecting = {} \/ timedOut

Init ==
    /\ mode = "idle" /\ origin = "none" /\ n = 0 /\ expecting = {} /\ predicted = FALSE
    /\ timedOut = FALSE /\ marked = 0 /\ edits = <<>> /\ live = FALSE
    /\ ekind = "none" /\ vanished = 0 /\ dimmed = FALSE
    /\ applied = "none" /\ drawn = FALSE /\ tiled = FALSE
    /\ nc \in {"idle", "active"} /\ ncEdits = 0 /\ panned = FALSE

-----------------------------------------------------------------------------
(* Pencil *)

\* begin(sample, blocked, claimed). A blocked touch goes to the content: no claim.
\* Any other begin cancels a running NoteCore interaction silently.
Begin(o, expects, k) ==
    /\ mode = "idle"
    /\ o \in {"ink", "claimed", "blocked", "eraser"}
    /\ origin' = o
    /\ ekind' = IF o = "eraser" THEN k ELSE "none"
    /\ UNCHANGED <<vanished, dimmed>>
    /\ mode' = "active"
    /\ n' = IF o = "ink" THEN 1 ELSE 0
    /\ expecting' = IF o = "ink" /\ expects THEN {1} ELSE {}
    /\ live' = (o = "ink")
    /\ nc' = IF o = "blocked" THEN nc ELSE "idle"
    /\ UNCHANGED <<predicted, timedOut, marked, edits, display, ncEdits, panned>>

\* move(samples, predicted): measured samples are appended; predictions are replaced.
Move(expects, p) ==
    /\ mode = "active" /\ origin = "ink" /\ n < MaxSamples
    /\ n' = n + 1
    /\ expecting' = IF expects THEN expecting \cup {n + 1} ELSE expecting
    /\ predicted' = p
    /\ UNCHANGED <<ekind, vanished, dimmed, mode, origin, timedOut, marked, edits, live, display, nc, ncEdits, panned>>

\* estimatedUpdate(index, final: true) and noLongerExpected(index) settle a sample;
\* a non-final update changes values only. They may arrive before or after the end,
\* and after a timeout commit (then they change nothing).
Settle(i) ==
    /\ i \in expecting
    /\ mode \in {"active", "ended", "committed"}
    /\ expecting' = expecting \ {i}
    /\ UNCHANGED <<ekind, vanished, dimmed, mode, origin, n, predicted, timedOut, marked, edits, live, display, nc, ncEdits, panned>>

\* The eraser marks strokes it touches; the live layer dims what it will remove.
Mark ==
    /\ mode = "active" /\ origin = "eraser" /\ marked < MaxMarked
    /\ marked' = marked + 1
    /\ dimmed' = TRUE
    /\ UNCHANGED <<mode, origin, n, expecting, predicted, timedOut, edits, live, display, nc, ncEdits, panned, ekind, vanished>>

\* The app removes a marked stroke during the drag (another edit, a sync): it is no
\* longer erased by this drag.
AppRemovesMarked ==
    /\ mode = "active" /\ origin = "eraser" /\ vanished < marked
    /\ vanished' = vanished + 1
    /\ UNCHANGED <<mode, origin, n, expecting, predicted, timedOut, marked, edits, live, display, nc, ncEdits, panned, ekind, dimmed>>

\* end: an ink stroke waits for its estimated values; predictions are dropped. An
\* eraser drag emits one erase edit if it marked anything. A claimed or blocked touch
\* ends without an ink edit.
End ==
    /\ mode = "active"
    /\ IF origin = "ink"
       THEN /\ mode' = "ended" /\ predicted' = FALSE /\ UNCHANGED edits
       ELSE /\ mode' = "done" /\ UNCHANGED predicted
            /\ edits' = IF origin = "eraser" /\ marked - vanished > 0
                        THEN Append(edits, [kind |-> IF ekind = "vector" THEN "erase" ELSE "split",
                                            count |-> marked - vanished, predicted |-> FALSE])
                        ELSE edits
    /\ dimmed' = FALSE
    /\ UNCHANGED <<origin, n, expecting, timedOut, marked, live, display, nc, ncEdits, panned, ekind, vanished>>

\* cancel (touchesCancelled): nothing is emitted; the live stroke goes at once.
Cancel ==
    /\ mode = "active"
    /\ mode' = IF origin = "ink" THEN "cancelled" ELSE "done"
    /\ live' = FALSE
    /\ predicted' = FALSE
    /\ dimmed' = FALSE
    /\ UNCHANGED <<origin, n, expecting, timedOut, marked, edits, display, nc, ncEdits, panned, ekind, vanished>>

\* timeout: the configured wait for estimated updates elapsed.
Timeout ==
    /\ mode = "ended" /\ expecting # {} /\ ~timedOut
    /\ timedOut' = TRUE
    /\ UNCHANGED <<ekind, vanished, dimmed, mode, origin, n, expecting, predicted, marked, edits, live, display, nc, ncEdits, panned>>

\* One add edit with the measured samples, once settled.
Commit ==
    /\ mode = "ended" /\ Settled
    /\ mode' = "committed"
    /\ edits' = Append(edits, [kind |-> "add", count |-> n, predicted |-> predicted])
    /\ UNCHANGED <<ekind, vanished, dimmed, origin, n, expecting, predicted, timedOut, marked, live, display, nc, ncEdits, panned>>

-----------------------------------------------------------------------------
(* The app and the Canvas pass *)

\* appApplied(present): the app stores the stroke, or does not.
AppApplies(present) ==
    /\ mode = "committed" /\ applied = "none"
    /\ applied' = IF present THEN "applied" ELSE "rejected"
    /\ UNCHANGED <<ekind, vanished, dimmed, mode, origin, n, expecting, predicted, timedOut, marked, edits, live, drawn, tiled, nc, ncEdits, panned>>

\* passDrew: a Canvas pass drew a layer revision with the stroke (pending vector).
PassDraws ==
    /\ applied = "applied" /\ ~drawn
    /\ drawn' = TRUE
    /\ UNCHANGED <<ekind, vanished, dimmed, mode, origin, n, expecting, predicted, timedOut, marked, edits, live, applied, tiled, nc, ncEdits, panned>>

\* Its tiles are rasterized; later passes draw it from tiles.
Tiled ==
    /\ drawn /\ ~tiled
    /\ tiled' = TRUE
    /\ UNCHANGED <<ekind, vanished, dimmed, mode, origin, n, expecting, predicted, timedOut, marked, edits, live, applied, drawn, nc, ncEdits, panned>>

\* The live layer lets go once the pass shows the stroke, or the app rejected it.
RemoveLive ==
    /\ live /\ (drawn \/ applied = "rejected")
    /\ live' = FALSE
    /\ UNCHANGED <<ekind, vanished, dimmed, mode, origin, n, expecting, predicted, timedOut, marked, edits, display, nc, ncEdits, panned>>

-----------------------------------------------------------------------------
(* NoteCore and fingers *)

FingerBegins ==
    /\ nc = "idle" /\ ~ClaimHeld
    /\ nc' = "active"
    /\ UNCHANGED <<ekind, vanished, dimmed, mode, origin, n, expecting, predicted, timedOut, marked, edits, live, display, ncEdits, panned>>

FingerEnds ==
    /\ nc = "active"
    /\ nc' = "idle"
    /\ ncEdits' = (ncEdits + 1) % 2
    /\ UNCHANGED <<ekind, vanished, dimmed, mode, origin, n, expecting, predicted, timedOut, marked, edits, live, display, panned>>

Pan ==
    /\ ~ClaimHeld
    /\ panned' = ~panned
    /\ UNCHANGED <<ekind, vanished, dimmed, mode, origin, n, expecting, predicted, timedOut, marked, edits, live, display, nc, ncEdits>>

Next ==
    \/ \E o \in {"ink", "claimed", "blocked", "eraser"}, e \in BOOLEAN, k \in {"vector", "pixel"} : Begin(o, e, k)
    \/ \E e, p \in BOOLEAN : Move(e, p)
    \/ \E i \in 1..MaxSamples : Settle(i)
    \/ Mark \/ AppRemovesMarked \/ End \/ Cancel \/ Timeout \/ Commit
    \/ \E present \in BOOLEAN : AppApplies(present)
    \/ PassDraws \/ Tiled \/ RemoveLive
    \/ FingerBegins \/ FingerEnds \/ Pan

Spec == Init /\ [][Next]_vars
        /\ WF_vars(Timeout) /\ WF_vars(Commit) /\ WF_vars(PassDraws) /\ WF_vars(RemoveLive)

-----------------------------------------------------------------------------
(* Properties *)

TypeOK ==
    /\ mode \in {"idle", "active", "ended", "committed", "cancelled", "done"}
    /\ origin \in {"none", "ink", "claimed", "blocked", "eraser"}
    /\ n \in 0..MaxSamples /\ expecting \subseteq 1..n
    /\ predicted \in BOOLEAN /\ timedOut \in BOOLEAN /\ marked \in 0..MaxMarked
    /\ ekind \in {"none", "vector", "pixel"} /\ vanished \in 0..marked /\ dimmed \in BOOLEAN
    /\ live \in BOOLEAN /\ applied \in {"none", "applied", "rejected"}
    /\ drawn \in BOOLEAN /\ tiled \in BOOLEAN /\ nc \in {"idle", "active"}

\* I-D-5: at most one edit per touch; an add only for ink, an erase only for an
\* eraser drag that marked something; never an edit for a cancelled stroke.
OneEdit ==
    /\ Len(edits) <= 1
    /\ \A i \in 1..Len(edits) :
        /\ edits[i].kind = "add" => origin = "ink"
        /\ edits[i].kind = "erase" => (origin = "eraser" /\ ekind = "vector" /\ edits[i].count > 0)
        /\ edits[i].kind = "split" => (origin = "eraser" /\ ekind = "pixel" /\ edits[i].count > 0)
        \* I-E-5: only strokes still stored at the end are erased.
        /\ edits[i].kind \in {"erase", "split"} => edits[i].count = marked - vanished
    /\ mode = "cancelled" => edits = <<>>
    /\ (origin = "eraser" /\ mode = "done" /\ marked = vanished) => edits = <<>>

\* I-E-8: what an eraser drag will remove is shown dimmed while it is active, and only
\* then.
DimmedWhileErasing ==
    /\ dimmed => (mode = "active" /\ origin = "eraser")
    /\ (mode = "active" /\ origin = "eraser" /\ marked > 0) => dimmed

\* I-IN-3: predicted samples are never committed.
NoPredictedCommitted ==
    \A i \in 1..Len(edits) : ~edits[i].predicted

\* I-IN-4: the add edit is emitted only after the end, once settled.
AddOnlyWhenSettled ==
    [][(Len(edits') > Len(edits) /\ edits'[Len(edits')].kind = "add")
        => (mode = "ended" /\ Settled)]_vars

\* I-R-4, I-R-5: from the first sample until the Canvas shows it, the stroke is shown by
\* the live layer; the Canvas shows only what the app stored.
NeverMissing ==
    /\ (origin = "ink" /\ mode \in {"active", "ended"}) => live
    /\ (mode = "committed" /\ applied # "rejected") => (live \/ drawn)
    /\ drawn => applied = "applied"
    /\ mode = "cancelled" => ~live
    /\ origin \in {"claimed", "blocked", "eraser"} => ~live

\* N-INPUT-2: while the Pencil holds the claim, NoteCore runs no interaction, emits no
\* edit, and the viewport stays.
ClaimBlocksNoteCore ==
    /\ ClaimHeld => nc = "idle"
    /\ [][ClaimHeld /\ ClaimHeld' => UNCHANGED <<nc, ncEdits, panned>>]_vars
    /\ [][(~ClaimHeld /\ ClaimHeld') => (nc' = "idle" /\ ncEdits' = ncEdits)]_vars

\* Liveness: an ended stroke commits; a stored stroke stops being drawn live; a
\* rejected one disappears.
EndedCommits == (mode = "ended") ~> (mode = "committed")
LiveRetires == (mode = "committed" /\ applied = "applied") ~> ~live
RejectedLeaves == (applied = "rejected") ~> ~live
=============================================================================
