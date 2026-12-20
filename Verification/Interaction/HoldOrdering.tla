-------------------------- MODULE HoldOrdering --------------------------
EXTENDS Naturals
\* H-1/H-2. One touch, with either ordering of the first surface update and
\* recognition. The surface may deliver its entire gesture after finger-up.
VARIABLES eligible, phase, drag, consumed, effects
Init == /\ eligible \in BOOLEAN
        /\ phase = "down" /\ drag = "pending"
        /\ consumed = FALSE /\ effects = 0
Recognize == /\ phase = "down" /\ drag # "released"
             /\ phase' = IF eligible THEN "holding" ELSE "ignored"
             /\ consumed' = eligible
             /\ drag' = IF eligible /\ drag = "active" THEN "cancelled" ELSE drag
             /\ UNCHANGED <<eligible, effects>>
Finish == /\ phase = "holding" /\ phase' \in {"ended", "cancelled"}
          /\ UNCHANGED <<eligible, drag, consumed, effects>>
FirstUpdate == /\ drag = "pending"
               /\ drag' = IF consumed THEN "cancelled" ELSE "active"
               /\ UNCHANGED <<eligible, phase, consumed, effects>>
Release == /\ drag \in {"active", "cancelled"}
           /\ effects' = IF drag = "active" THEN effects + 1 ELSE effects
           /\ drag' = "released"
           /\ UNCHANGED <<eligible, phase, consumed>>
NextTouch == /\ drag = "released" /\ phase # "holding"
             /\ eligible' \in BOOLEAN
             /\ phase' = "down" /\ drag' = "pending"
             /\ consumed' = FALSE /\ effects' = 0
Next == Recognize \/ Finish \/ FirstUpdate \/ Release \/ NextTouch
Exclusive == /\ (consumed => (effects = 0 /\ drag # "active"))
             /\ ((phase \in {"holding", "ended", "cancelled"}) <=> consumed)
             /\ (phase # "down" => (consumed = eligible))
=============================================================================
