-------------------- MODULE ConnectorModifiers --------------------
EXTENDS Naturals, Sequences, FiniteSets
\* Two independent fields stand for color and width. A compound modifier
\* writes both. A resolver either returns a constant or reads its element.
Fields == {"color", "width"}
Elements == {1, 2}
Updates == [fields : (SUBSET Fields) \ {{}}, source : {"constant", "element"}]
Base == [f \in Fields |-> "base"]
Value(s, e) == IF s = "element" THEN e ELSE s
VARIABLES history, slots, output
vars == <<history, slots, output>>
Init == /\ history = <<>> /\ slots = Base /\ output = <<>>
Set(u) == /\ Len(history) < 4 /\ output = <<>>
          /\ history' = Append(history, u)
          /\ slots' = [f \in Fields |-> IF f \in u.fields THEN u.source ELSE slots[f]]
          /\ UNCHANGED output
Resolve == /\ Len(output) < Cardinality(Elements)
           /\ LET e == Len(output) + 1
              IN output' = Append(output, [id |-> e, label |-> e,
                     style |-> [f \in Fields |-> Value(slots[f], e)]])
           /\ UNCHANGED <<history, slots>>
Next == Resolve \/ (\E u \in Updates : Set(u))
\* Independent oracle scans all writes for the last one affecting a field.
Winner(f) == LET writes == {i \in DOMAIN history : f \in history[i].fields}
             IN IF writes = {} THEN "base"
                ELSE history[CHOOSE i \in writes : \A j \in writes : i >= j].source
LastWrite == \A f \in Fields : slots[f] = Winner(f)
Records == \A e \in DOMAIN output :
    /\ output[e].id = e /\ output[e].label = e
    /\ \A f \in Fields : output[e].style[f] = Value(Winner(f), e)
===================================================================
