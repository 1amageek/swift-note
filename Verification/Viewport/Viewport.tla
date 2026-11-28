------------------------------- MODULE Viewport -------------------------------
(*
 The viewport's motion (NoteCore Stage 3c V-3..V-5), written from
 Sources/NoteCore/SPEC.md before the Swift implementation. Positions are abstract;
 a user gesture, a command or an animation frame moves the viewport; the idle latch
 ends a motion after the last move; the app's binding is written when a motion ends.
*)
EXTENDS Naturals, Sequences

CONSTANTS Positions, MaxEvents

VARIABLES
    current,     \* the live viewport
    target,      \* the running animation's target, or 0 for none
    moving,      \* a motion is in progress (began, not ended)
    latch,       \* something moved the viewport since the last idle tick
    stopped,     \* the last step was a user gesture or a command that stopped an animation
    binding,     \* the app's binding
    events,      \* the viewport events emitted, in order
    doc,         \* the document shown (Stage 3f D-2), 1 or 2
    tdoc         \* the document whose command started the running animation

vars == <<current, target, moving, latch, stopped, binding, events, doc, tdoc>>

Init ==
    /\ current \in Positions /\ binding = current
    /\ target = 0 /\ moving = FALSE /\ latch = FALSE /\ stopped = FALSE /\ events = <<>>
    /\ doc = 1 /\ tdoc = 1

Emit(e) == IF Len(events) < MaxEvents THEN Append(events, e) ELSE events
Begin == IF moving THEN events ELSE Emit("began")

\* A user pan or zoom: stops a running animation where it is (V-3).
User(p) ==
    /\ current' = p
    /\ stopped' = (target # 0)
    /\ target' = 0
    /\ latch' = TRUE /\ moving' = TRUE /\ events' = Begin
    /\ UNCHANGED <<binding, doc, tdoc>>

\* A command with an animation starts, or replaces, one from the current viewport.
Animate(t) ==
    /\ target' = t /\ moving' = TRUE /\ events' = Begin /\ stopped' = FALSE /\ tdoc' = doc
    /\ UNCHANGED <<current, latch, binding, doc>>

\* A command without an animation: the viewport jumps (and replaces an animation).
Jump(p) ==
    /\ current' = p /\ target' = 0 /\ stopped' = (target # 0)
    /\ latch' = TRUE /\ moving' = TRUE /\ events' = Begin
    /\ UNCHANGED <<binding, doc, tdoc>>

\* One animation frame moves toward the target; at the target the animation ends.
Frame ==
    /\ target # 0
    /\ \E p \in Positions : current' = p
    /\ target' = IF current' = target THEN 0 ELSE target
    /\ latch' = TRUE /\ stopped' = FALSE
    /\ UNCHANGED <<moving, binding, events, doc, tdoc>>

\* Idle tick: with no animation, a latch is cleared; one more quiet tick ends the motion
\* and writes the binding once (V-4, V-5).
Idle ==
    /\ moving /\ target = 0
    /\ IF latch THEN /\ latch' = FALSE /\ UNCHANGED <<moving, binding, events>>
       ELSE /\ moving' = FALSE /\ binding' = current /\ events' = Emit("ended") /\ UNCHANGED latch
    /\ stopped' = FALSE
    /\ UNCHANGED <<current, target, doc, tdoc>>

\* D-2: the app shows the other document, whose binding holds `p`. The animation stops,
\* a motion ends without writing, and the note adopts the new document's viewport.
Switch(p) ==
    /\ doc' = 3 - doc
    /\ current' = p /\ binding' = p
    /\ target' = 0 /\ stopped' = (target # 0)
    /\ latch' = FALSE /\ moving' = FALSE
    /\ events' = IF moving THEN Emit("ended") ELSE events
    /\ UNCHANGED tdoc

Next ==
    \/ \E p \in Positions : User(p) \/ Jump(p)
    \/ \E t \in Positions : Animate(t)
    \/ Frame
    \/ Idle
    \/ \E p \in Positions : Switch(p)

\* Frames reach the target eventually (the curve ends there).
Fair == WF_vars(Frame /\ current' = target) /\ WF_vars(Idle)
Spec == Init /\ [][Next]_vars /\ Fair

-----------------------------------------------------------------------------
TypeOK ==
    /\ current \in Positions /\ target \in Positions \cup {0}
    /\ moving \in BOOLEAN /\ latch \in BOOLEAN /\ stopped \in BOOLEAN

\* V-5: began and ended alternate, starting with began.
Alternate == \A i \in 1..Len(events) : events[i] = IF i % 2 = 1 THEN "began" ELSE "ended"

\* V-4: while still, the binding equals the live viewport (written once at the end).
BindingWhenStill == ~moving => binding = current

\* V-4: the binding is not written during a motion.
NoWriteWhileMoving == [][moving /\ moving' => binding' = binding]_vars

\* V-3: an animation ends at its target unless a user gesture stopped it or a command
\* replaced it.
ReachesTarget == [][(target # 0 /\ target' = 0) => (current' = target \/ stopped')]_vars

\* Liveness: once the user and the app stop issuing gestures and commands, a running
\* animation reaches its end and the motion ends.
\* D-2: a running animation belongs to the document shown.
AnimationOfShownDocument == target # 0 => tdoc = doc

\* D-2: a switch writes nothing into either document's binding beyond adopting the new one.
SwitchAdopts == [][doc' # doc => binding' = current']_vars

Moves == \E p \in Positions : User(p) \/ Jump(p) \/ Animate(p) \/ Switch(p)
Quiet == <>[][~Moves]_vars
AnimationEnds == Quiet => ((target # 0) ~> (target = 0))
MotionEnds == Quiet => (moving ~> ~moving)
=============================================================================
