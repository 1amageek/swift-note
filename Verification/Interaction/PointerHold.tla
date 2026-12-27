--------------------------- MODULE PointerHold ---------------------------
EXTENDS Naturals, Sequences
VARIABLES source, eligible, state, events, tap
vars == <<source, eligible, state, events, tap>>
Init == /\ source \in {"primary","secondary","other"} /\ eligible \in BOOLEAN
        /\ state = "down" /\ events = <<>> /\ tap = FALSE
Begin == /\ state = "down"
         /\ state' = IF ~eligible \/ source = "other" THEN "ignored"
                      ELSE IF source = "secondary" THEN "held" ELSE "waiting"
         /\ events' = IF state' = "held" THEN <<source>> ELSE <<>>
         /\ UNCHANGED <<source, eligible, tap>>
Wait == /\ state = "waiting" /\ state' \in {"ignored","held"}
        /\ events' = IF state' = "held" THEN <<source>> ELSE <<>>
        /\ UNCHANGED <<source, eligible, tap>>
Release == /\ state \in {"waiting","ignored","held"}
           /\ state' = "done"
           /\ events' = IF state = "held" THEN Append(events,source) ELSE events
           /\ tap' \in IF state = "held" THEN {FALSE} ELSE BOOLEAN
           /\ UNCHANGED <<source,eligible>>
Next == Begin \/ Wait \/ Release \/ (state = "done" /\ UNCHANGED vars)
Exclusive == /\ (events # <<>> => (eligible /\ source # "other" /\ ~tap))
             /\ (state = "held" => events = <<source>>)
             /\ (state = "done" => events \in {<<>>, <<source,source>>})
=============================================================================
