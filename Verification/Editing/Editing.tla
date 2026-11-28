------------------------------- MODULE Editing -------------------------------
(*
 Groups, lock and read-only on one note (NoteCore Stage 3b G-2..G-4, L-1, L-2, RO-1),
 written from Sources/NoteCore/SPEC.md before the Swift implementation. Geometry is
 abstract: a drop chooses any container (or none) the contract allows; frames are not
 modeled. The app applies each edit at once (its data is the source of truth), and may
 change locks and parents at any time, also during a drag.
*)
EXTENDS FiniteSets, Naturals

CONSTANTS C, None

VARIABLES
    parent,      \* the app's parent links (a forest)
    locked,      \* the app's locked contents
    containers,  \* contents that accept drops
    readOnly,
    selection,
    mode,        \* "idle", "drag"
    moving,      \* contents the drag moves
    pressed,     \* the content the drag started from
    edit         \* the last edit emitted: [kind, ids, parents]; kind "none" for no edit

vars == <<parent, locked, containers, readOnly, selection, mode, moving, pressed, edit>>
NoEdit == [kind |-> "none", ids |-> {}, parents |-> {}]

\* Ancestors through the parent links (bounded by |C|; links form a forest).
RECURSIVE AncP(_, _, _)
AncP(p, c, n) == IF n = 0 \/ p[c] = None THEN {} ELSE {p[c]} \cup AncP(p, p[c], n - 1)
Ancestors(c) == AncP(parent, c, Cardinality(C))
Descendants(c) == {d \in C : c \in Ancestors(d)}
Acyclic == \A c \in C : c \notin Ancestors(c)

\* L-1, L-2
EffectivelyLocked(c) == c \in locked \/ (Ancestors(c) \cap locked) # {}
Pinned(c) == EffectivelyLocked(c) \/ \E d \in Descendants(c) : EffectivelyLocked(d)

\* G-2: the selected contents that are not pinned, and all their descendants.
MoveSet(sel) == LET roots == {c \in sel : ~Pinned(c)} IN roots \cup UNION {Descendants(r) : r \in roots}

\* G-3: allowed drop targets of a moved root.
Targets(r, moved) == {t \in containers : t \notin moved /\ ~Pinned(t) /\ t \notin Descendants(r) /\ t # r}

Forests == {p \in [C -> C \cup {None}] : \A c \in C : c \notin AncP(p, c, Cardinality(C))}

Init ==
    /\ parent \in Forests
    /\ locked \in SUBSET C
    /\ containers \in SUBSET C
    /\ readOnly \in BOOLEAN
    /\ selection = {}
    /\ mode = "idle"
    /\ moving = {}
    /\ pressed = None
    /\ edit = NoEdit

\* A press selects; it starts a drag unless read-only (RO-1) or the pressed content is
\* pinned (L-2). The drag moves MoveSet of the selection it leaves.
Press(c, additive) ==
    /\ mode = "idle"
    /\ LET sel == IF additive THEN selection \cup {c} ELSE (IF c \in selection THEN selection ELSE {c}) IN
       /\ selection' = sel
       /\ IF readOnly \/ Pinned(c) \/ additive
          THEN /\ mode' = "idle" /\ moving' = {}
          ELSE /\ mode' = "drag" /\ moving' = MoveSet(sel)
    /\ pressed' = c
    /\ edit' = NoEdit
    /\ UNCHANGED <<parent, locked, containers, readOnly>>

\* Release after a move: one move edit; each moved root may change its parent (G-3).
Release ==
    /\ mode = "drag"
    /\ mode' = "idle"
    /\ moving' = {}
    /\ IF moving = {} THEN /\ edit' = NoEdit /\ UNCHANGED parent
       ELSE LET roots == {r \in moving : parent[r] \notin moving} IN
            \E choice \in [roots -> containers \cup {None}] :
               /\ \A r \in roots : choice[r] = None \/ choice[r] \in Targets(r, moving)
               /\ edit' = [kind |-> "move", ids |-> moving,
                           parents |-> {r \in roots : choice[r] # parent[r]}]
               \* The app applies the edit.
               /\ parent' = [c \in C |-> IF c \in roots THEN choice[c] ELSE parent[c]]
    /\ UNCHANGED <<locked, containers, readOnly, selection, pressed>>

\* Delete: the selected contents that are not pinned and their descendants (G-4).
Delete ==
    /\ mode = "idle" /\ ~readOnly
    /\ LET ids == MoveSet(selection) IN
       /\ ids # {}
       /\ edit' = [kind |-> "delete", ids |-> ids, parents |-> {}]
       \* The app removes them: their children become top level and the deleted are gone
       \* (modeled by removing their links and dropping them from the selection).
       /\ parent' = [c \in C |-> IF c \in ids \/ parent[c] \in ids THEN None ELSE parent[c]]
       /\ selection' = selection \ ids
    /\ UNCHANGED <<locked, containers, readOnly, mode, moving, pressed>>

\* The app changes a lock or a parent, or what accepts drops, at any time. During a drag,
\* a change that pins a moving content, changes a moving content's parent or changes the
\* descendants of one cancels the drag without an edit (G-2); other changes leave it.
AppChange ==
    /\ \E l \in SUBSET C, k \in SUBSET C, p \in Forests :
        LET n == Cardinality(C)
            PinnedIn(c) == c \in l \/ AncP(p, c, n) \cap l # {}
                \/ \E d \in C : c \in AncP(p, d, n) /\ (d \in l \/ AncP(p, d, n) \cap l # {})
            DescIn(c) == {d \in C : c \in AncP(p, d, n)}
            Disturbed == \E c \in moving : PinnedIn(c) \/ p[c] # parent[c] \/ DescIn(c) # Descendants(c)
        IN /\ locked' = l /\ containers' = k /\ parent' = p
           /\ IF mode = "drag" /\ Disturbed
              THEN /\ mode' = "idle" /\ moving' = {}
              ELSE /\ mode' = mode /\ moving' = moving
    /\ edit' = NoEdit
    /\ UNCHANGED <<readOnly, selection, pressed>>

Next ==
    \/ \E c \in C, a \in BOOLEAN : Press(c, a)
    \/ Release \/ Delete \/ AppChange

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
(* Properties *)

TypeOK ==
    /\ parent \in [C -> C \cup {None}]
    /\ mode \in {"idle", "drag"}
    /\ moving \subseteq C

\* The parent links stay a forest after every edit the app applies.
StaysAcyclic == Acyclic

\* RO-1: read-only emits no edit.
ReadOnlyNoEdits == readOnly => edit = NoEdit

\* L-2: no edit moves, re-parents or deletes a pinned content (as the app's data stands
\* when the edit is emitted, before it applies it).
NoPinnedChange ==
    [][edit'.kind # "none" => \A c \in edit'.ids : ~Pinned(c)]_vars

\* G-2, G-4: an edit's contents include every descendant of each of them.
WithDescendants ==
    [][edit'.kind # "none" => \A c \in edit'.ids : Descendants(c) \subseteq edit'.ids]_vars

\* G-3: a moved root is dropped only into a container that is not moved, not pinned and
\* not its own descendant.
ValidDrop ==
    [][(edit'.kind = "move") =>
        \A r \in edit'.parents : parent'[r] = None
            \/ (parent'[r] \in containers /\ parent'[r] \notin edit'.ids /\ ~Pinned(parent'[r]))]_vars

\* L-2: a press on a pinned content starts no drag.
NoDragFromPinned ==
    [][(mode = "idle" /\ mode' = "drag") => ~Pinned(pressed')]_vars
=============================================================================
