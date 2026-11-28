------------------------------ MODULE Interaction ------------------------------
(*
 Interaction state machine of NoteCore stage 2, written from
 Sources/NoteCore/SPEC.md ("Stage 2 Contract") independently of the Swift code.

 Geometry is abstracted to one coordinate per content (position) and one size.
 The app owns `present`, `appPos`, `appSize` and `sel` and may change them at any
 time, including during an interaction. NoteCore owns the interaction state and
 the override values, writes the selection and the editing binding, and emits
 edits. The edited content is shown by its live view on top of the Canvas, so
 it cannot be pressed through the Canvas.

 Values that only matter during an interaction (start and override values) are
 reset to a canonical value outside it, so equal situations are one state.
*)
EXTENDS Integers, FiniteSets, Sequences

CONSTANTS Contents,       \* content IDs
          Pos,            \* positions, a contiguous integer range
          Sizes,          \* sizes allowed by every content's resize rule
          Resizable,      \* contents whose rule allows resizing
          Editable,       \* contents whose rule allows editing
          Connectable,    \* contents allowed to start connections
          DeclaredHandles,\* connectable contents that declare their own (always visible) ports
          RejectedTargets,\* contents the connection rule never accepts as targets
          Connectors,     \* connector IDs
          Routes,         \* abstract joint lists a connector can have
          MaxOps,         \* bound on emitted edits (model checking only)
          MaxAppChanges,  \* bound on app changes (model checking only)
          None            \* model value: no content

VARIABLES present, appPos, appSize, sel,  \* app-owned
          editing,                         \* app-owned editing binding
          mode, moving, startPos, offPos,  \* drag
          target, startSize, offSize,      \* resize
          additive, preview,               \* rectangle selection
          csrc, ctgt,                      \* connection drag: source, target under the pointer
          kpresent, appRoute,              \* app-owned connectors and their joints
          jk, startRoute, offRoute,        \* joint drag: connector, joints at the press, live joints
          baseRoute, jmoved,               \* joints at the press with an inserted one; moved since the press
          edits,                           \* emitted edits, in order
          appChanges                       \* count of app changes (bound only)

vars == <<present, appPos, appSize, sel, editing, mode, moving, startPos, offPos,
          target, startSize, offSize, additive, preview, csrc, ctgt,
          kpresent, appRoute, jk, startRoute, offRoute, baseRoute, jmoved, edits, appChanges>>

\* The connection rule: different contents, and never a rejected target.
Accepts(s, t) == s # t /\ t \notin RejectedTargets

Translations == {-1, 0, 1}
MinPos == CHOOSE p \in Pos : \A q \in Pos : p <= q
MaxPos == CHOOSE p \in Pos : \A q \in Pos : p >= q
MinSize == CHOOSE s \in Sizes : \A t \in Sizes : s <= t
Clamp(p) == IF p < MinPos THEN MinPos ELSE IF p > MaxPos THEN MaxPos ELSE p
Canonical == [c \in Contents |-> MinPos]
MinRoute == CHOOSE r \in Routes : \A q \in Routes : r <= q

Idle == mode = "idle"

\* Ends any interaction and clears everything it held.
ResetInteraction ==
    /\ mode' = "idle"
    /\ moving' = {}
    /\ startPos' = Canonical
    /\ offPos' = Canonical
    /\ target' = None
    /\ startSize' = MinSize
    /\ offSize' = MinSize
    /\ additive' = FALSE
    /\ preview' = {}
    /\ csrc' = None
    /\ ctgt' = None
    /\ jk' = None
    /\ startRoute' = MinRoute
    /\ offRoute' = MinRoute
    /\ baseRoute' = MinRoute
    /\ jmoved' = FALSE

Init ==
    /\ present = Contents
    /\ appPos \in [Contents -> Pos]
    /\ appSize \in [Contents -> Sizes]
    /\ sel = {}
    /\ editing = None
    /\ mode = "idle"
    /\ moving = {}
    /\ startPos = Canonical
    /\ offPos = Canonical
    /\ target = None
    /\ startSize = MinSize
    /\ offSize = MinSize
    /\ additive = FALSE
    /\ preview = {}
    /\ csrc = None
    /\ ctgt = None
    /\ kpresent = Connectors
    /\ appRoute \in [Connectors -> Routes]
    /\ jk = None
    /\ startRoute = MinRoute
    /\ offRoute = MinRoute
    /\ baseRoute = MinRoute
    /\ jmoved = FALSE
    /\ edits = <<>>
    /\ appChanges = 0

-----------------------------------------------------------------------------
(* NoteCore transitions *)

PressContentAdditive(c) ==
    /\ Idle /\ c \in present /\ c # editing
    /\ sel' = IF c \in sel THEN sel \ {c} ELSE sel \cup {c}
    /\ editing' = None
    /\ UNCHANGED <<present, appPos, appSize, mode, moving, startPos, offPos,
                   target, startSize, offSize, additive, preview, csrc, ctgt, kpresent, appRoute, jk, startRoute, offRoute, baseRoute, jmoved, edits, appChanges>>

PressContent(c) ==
    /\ Idle /\ c \in present /\ c # editing
    /\ editing' = None
    /\ LET s == IF c \in sel THEN sel ELSE {c}
           m == s \cap present
       IN /\ sel' = s
          /\ mode' = "drag"
          /\ moving' = m
          /\ startPos' = [x \in Contents |-> IF x \in m THEN appPos[x] ELSE MinPos]
          /\ offPos' = [x \in Contents |-> IF x \in m THEN appPos[x] ELSE MinPos]
    /\ UNCHANGED <<present, appPos, appSize, target, startSize, offSize,
                   additive, preview, csrc, ctgt, kpresent, appRoute, jk, startRoute, offRoute, baseRoute, jmoved, edits, appChanges>>

DragMove(t) ==
    /\ mode = "drag"
    /\ offPos' = [x \in Contents |-> IF x \in moving THEN Clamp(startPos[x] + t) ELSE offPos[x]]
    /\ UNCHANGED <<editing, present, appPos, appSize, sel, mode, moving, startPos,
                   target, startSize, offSize, additive, preview, csrc, ctgt, kpresent, appRoute, jk, startRoute, offRoute, baseRoute, jmoved, edits, appChanges>>

DragRelease ==
    /\ mode = "drag"
    /\ LET changed == {x \in moving : offPos[x] # startPos[x]}
       IN edits' = IF changed = {} THEN edits
                   ELSE Append(edits, [kind |-> "move",
                                       changes |-> {[id |-> x, before |-> startPos[x], after |-> offPos[x]] : x \in changed}])
    /\ ResetInteraction
    /\ UNCHANGED <<editing, present, appPos, appSize, sel, kpresent, appRoute, appChanges>>

PressHandle(c) ==
    /\ Idle /\ sel = {c} /\ c \in present /\ c \in Resizable /\ c # editing
    /\ editing' = None
    /\ mode' = "resize"
    /\ target' = c
    /\ startSize' = appSize[c]
    /\ offSize' = appSize[c]
    /\ UNCHANGED <<present, appPos, appSize, sel, moving, startPos, offPos,
                   additive, preview, csrc, ctgt, kpresent, appRoute, jk, startRoute, offRoute, baseRoute, jmoved, edits, appChanges>>

ResizeMove(s) ==
    /\ mode = "resize" /\ s \in Sizes
    /\ offSize' = s
    /\ UNCHANGED <<editing, present, appPos, appSize, sel, mode, moving, startPos, offPos,
                   target, startSize, additive, preview, csrc, ctgt, kpresent, appRoute, jk, startRoute, offRoute, baseRoute, jmoved, edits, appChanges>>

ResizeRelease ==
    /\ mode = "resize"
    /\ edits' = IF offSize = startSize THEN edits
                ELSE Append(edits, [kind |-> "resize",
                                    changes |-> {[id |-> target, before |-> startSize, after |-> offSize]}])
    /\ ResetInteraction
    /\ UNCHANGED <<editing, present, appPos, appSize, sel, kpresent, appRoute, appChanges>>

PressEmpty(a) ==
    /\ Idle
    /\ editing' = None
    /\ mode' = "rect"
    /\ additive' = a
    /\ preview' = {}
    /\ UNCHANGED <<present, appPos, appSize, sel, moving, startPos, offPos,
                   target, startSize, offSize, csrc, ctgt, kpresent, appRoute, jk, startRoute, offRoute, baseRoute, jmoved, edits, appChanges>>

\* `preview` is the set of contents under the rectangle. The drawn highlight is
\* (additive ? sel : {}) \cup preview.
RectMove(r) ==
    /\ mode = "rect" /\ r \subseteq present
    /\ preview' = r
    /\ UNCHANGED <<editing, present, appPos, appSize, sel, mode, moving, startPos, offPos,
                   target, startSize, offSize, additive, csrc, ctgt, kpresent, appRoute, jk, startRoute, offRoute, baseRoute, jmoved, edits, appChanges>>

\* Uses the selection current at release, not a snapshot from the press, so an
\* app change to the selection during the rectangle is kept.
RectRelease ==
    /\ mode = "rect"
    /\ sel' = IF additive THEN sel \cup (preview \cap present) ELSE preview \cap present
    /\ ResetInteraction
    /\ UNCHANGED <<editing, present, appPos, appSize, kpresent, appRoute, edits, appChanges>>

Cancel ==
    /\ ~Idle
    /\ ResetInteraction
    /\ UNCHANGED <<editing, present, appPos, appSize, sel, kpresent, appRoute, edits, appChanges>>

DoubleClickContent(c) ==
    /\ Idle /\ c \in present /\ c # editing
    /\ IF c \in Editable
       THEN /\ editing' = c
            /\ sel' = {c}
       ELSE UNCHANGED <<editing, sel>>
    /\ UNCHANGED <<present, appPos, appSize, mode, moving, startPos, offPos,
                   target, startSize, offSize, additive, preview, csrc, ctgt, kpresent, appRoute, jk, startRoute, offRoute, baseRoute, jmoved, edits, appChanges>>

\* Delete key: one edit naming the present selected contents.
DeleteSelection ==
    /\ Idle /\ editing = None
    /\ sel \cap present # {}
    /\ edits' = Append(edits, [kind |-> "delete", ids |-> sel \cap present])
    /\ UNCHANGED <<present, appPos, appSize, sel, editing, mode, moving, startPos, offPos,
                   target, startSize, offSize, additive, preview, csrc, ctgt, kpresent, appRoute, jk, startRoute, offRoute, baseRoute, jmoved, appChanges>>

\* A fitting content reports the size it needs; one edit when it differs.
AutoFit(c, s) ==
    /\ c \in present /\ s \in Sizes /\ s # appSize[c]
    /\ c \notin moving /\ target # c
    /\ edits' = Append(edits, [kind |-> "fit", changes |-> {[id |-> c, before |-> appSize[c], after |-> s]}])
    /\ UNCHANGED <<present, appPos, appSize, sel, editing, mode, moving, startPos, offPos,
                   target, startSize, offSize, additive, preview, csrc, ctgt, kpresent, appRoute, jk, startRoute, offRoute, baseRoute, jmoved, appChanges>>

EndEditing ==
    /\ editing # None
    /\ editing' = None
    /\ UNCHANGED <<present, appPos, appSize, sel, mode, moving, startPos, offPos,
                   target, startSize, offSize, additive, preview, csrc, ctgt, kpresent, appRoute, jk, startRoute, offRoute, baseRoute, jmoved, edits, appChanges>>

\* K-1: a press on a port of the only selected connectable content, or on a declared
\* port of any connectable content.
PressPort(c) ==
    /\ Idle /\ c \in present /\ c \in Connectable /\ c # editing
    /\ (sel = {c} \/ c \in DeclaredHandles)
    /\ editing' = None
    /\ mode' = "connect"
    /\ csrc' = c
    /\ ctgt' = None
    /\ UNCHANGED <<present, appPos, appSize, sel, moving, startPos, offPos,
                   target, startSize, offSize, additive, preview, kpresent, appRoute, jk, startRoute, offRoute, baseRoute, jmoved, edits, appChanges>>

\* The pointer moves over a present content or over nothing.
ConnectMove(t) ==
    /\ mode = "connect" /\ (t = None \/ t \in present)
    /\ ctgt' = t
    /\ UNCHANGED <<editing, present, appPos, appSize, sel, mode, moving, startPos, offPos,
                   target, startSize, offSize, additive, preview, csrc, kpresent, appRoute, jk, startRoute, offRoute, baseRoute, jmoved, edits, appChanges>>

\* K-2: one connect edit when the target is present and accepted, otherwise none.
ConnectRelease ==
    /\ mode = "connect"
    /\ edits' = IF ctgt # None /\ ctgt \in present /\ Accepts(csrc, ctgt)
                THEN Append(edits, [kind |-> "connect", src |-> csrc, dst |-> ctgt])
                ELSE edits
    /\ ResetInteraction
    /\ UNCHANGED <<editing, present, appPos, appSize, sel, kpresent, appRoute, appChanges>>

\* J-2, J-3: a press on a joint (or insert) handle of a present connector starts a joint drag.
PressJoint(k) ==
    /\ Idle /\ k \in kpresent
    /\ editing' = None
    /\ mode' = "joint"
    /\ jk' = k
    /\ startRoute' = appRoute[k]
    /\ offRoute' = appRoute[k]
    /\ baseRoute' = appRoute[k]
    /\ jmoved' = FALSE
    /\ UNCHANGED <<present, appPos, appSize, sel, moving, startPos, offPos, target, startSize, offSize,
                   additive, preview, csrc, ctgt, kpresent, appRoute, edits, appChanges>>

\* J-3: a press on an insert handle starts a joint drag whose live joints already hold
\* the inserted joint (r): the route through it, which looks the same as before.
PressInsert(k, r) ==
    /\ Idle /\ k \in kpresent /\ r \in Routes /\ r # appRoute[k]
    /\ editing' = None
    /\ mode' = "joint"
    /\ jk' = k
    /\ startRoute' = appRoute[k]
    /\ offRoute' = r
    /\ baseRoute' = r
    /\ jmoved' = FALSE
    /\ UNCHANGED <<present, appPos, appSize, sel, moving, startPos, offPos, target, startSize, offSize,
                   additive, preview, csrc, ctgt, kpresent, appRoute, edits, appChanges>>

JointMove(r) ==
    /\ mode = "joint" /\ r \in Routes
    /\ offRoute' = r
    /\ jmoved' = TRUE
    /\ UNCHANGED <<editing, present, appPos, appSize, sel, mode, moving, startPos, offPos, target, startSize, offSize,
                   additive, preview, csrc, ctgt, kpresent, appRoute, jk, startRoute, baseRoute, edits, appChanges>>

\* J-3: one reroute edit when the joints changed by a move, otherwise none.
JointRelease ==
    /\ mode = "joint"
    /\ edits' = IF offRoute = startRoute \/ offRoute = baseRoute THEN edits
                ELSE Append(edits, [kind |-> "reroute", changes |-> {[id |-> jk, before |-> startRoute, after |-> offRoute]}])
    /\ ResetInteraction
    /\ UNCHANGED <<editing, present, appPos, appSize, sel, kpresent, appRoute, appChanges>>

\* A double click on a joint removes it: one reroute edit while idle.
RemoveJoint(k, r) ==
    /\ Idle /\ k \in kpresent /\ r \in Routes /\ r # appRoute[k]
    /\ edits' = Append(edits, [kind |-> "reroute", changes |-> {[id |-> k, before |-> appRoute[k], after |-> r]}])
    /\ UNCHANGED <<editing, present, appPos, appSize, sel, mode, moving, startPos, offPos, target, startSize, offSize,
                   additive, preview, csrc, ctgt, kpresent, appRoute, jk, startRoute, offRoute, baseRoute, jmoved, appChanges>>

\* J-4: the app removing the connector or changing its joints cancels a joint drag on it.
LeaveJoint(k) ==
    IF mode = "joint" /\ jk = k THEN ResetInteraction
    ELSE UNCHANGED <<mode, moving, startPos, offPos, target, startSize, offSize, additive, preview, csrc, ctgt, jk, startRoute, offRoute, baseRoute, jmoved>>

AppRemoveConnector(k) ==
    /\ k \in kpresent
    /\ kpresent' = kpresent \ {k}
    /\ LeaveJoint(k)
    /\ appChanges' = appChanges + 1
    /\ UNCHANGED <<editing, present, appPos, appSize, sel, appRoute, edits>>

AppReroute(k, r) ==
    /\ k \in kpresent /\ r \in Routes /\ r # appRoute[k]
    /\ appRoute' = [appRoute EXCEPT ![k] = r]
    /\ LeaveJoint(k)
    /\ appChanges' = appChanges + 1
    /\ UNCHANGED <<editing, present, appPos, appSize, sel, kpresent, edits>>

-----------------------------------------------------------------------------
(* App transitions. A content whose frame changes, or that disappears, leaves the
   interaction; an interaction with nothing left is cancelled. *)

Leave(c) ==
    IF mode = "connect"
    THEN UNCHANGED <<mode, moving, startPos, offPos, target, startSize, offSize, additive, preview, csrc, ctgt, jk, startRoute, offRoute, baseRoute, jmoved>>
    ELSE IF mode = "drag" /\ c \in moving
    THEN IF moving = {c}
         THEN ResetInteraction
         ELSE /\ moving' = moving \ {c}
              /\ startPos' = [startPos EXCEPT ![c] = MinPos]
              /\ offPos' = [offPos EXCEPT ![c] = MinPos]
              /\ UNCHANGED <<mode, target, startSize, offSize, additive, preview, csrc, ctgt, jk, startRoute, offRoute, baseRoute, jmoved>>
    ELSE IF mode = "resize" /\ target = c
         THEN ResetInteraction
         ELSE IF mode = "rect"
              THEN /\ preview' = preview \ {c}
                   /\ UNCHANGED <<mode, moving, startPos, offPos, target, startSize, offSize, additive, csrc, ctgt, jk, startRoute, offRoute, baseRoute, jmoved>>
              ELSE UNCHANGED <<mode, moving, startPos, offPos, target, startSize, offSize, additive, preview, csrc, ctgt, jk, startRoute, offRoute, baseRoute, jmoved>>

AppChange == appChanges' = appChanges + 1

\* K-3: the source disappearing or becoming edited cancels; the target disappearing clears it.
LeaveConnect(c) ==
    IF c = csrc THEN ResetInteraction
    ELSE /\ ctgt' = IF ctgt = c THEN None ELSE ctgt
         /\ UNCHANGED <<mode, moving, startPos, offPos, target, startSize, offSize, additive, preview, csrc, jk, startRoute, offRoute, baseRoute, jmoved>>

AppRemove(c) ==
    /\ c \in present
    /\ present' = present \ {c}
    /\ IF mode = "connect" THEN LeaveConnect(c) ELSE Leave(c)
    /\ AppChange
    /\ UNCHANGED <<editing, appPos, appSize, sel, kpresent, appRoute, edits>>

AppMove(c, p) ==
    /\ c \in present /\ p \in Pos /\ p # appPos[c]
    /\ appPos' = [appPos EXCEPT ![c] = p]
    /\ Leave(c) /\ AppChange
    /\ UNCHANGED <<editing, present, appSize, sel, kpresent, appRoute, edits>>

AppResize(c, s) ==
    /\ c \in present /\ s \in Sizes /\ s # appSize[c]
    /\ appSize' = [appSize EXCEPT ![c] = s]
    /\ Leave(c) /\ AppChange
    /\ UNCHANGED <<editing, present, appPos, sel, kpresent, appRoute, edits>>

AppSetSelection(s) ==
    /\ s # sel
    /\ sel' = s
    /\ AppChange
    /\ UNCHANGED <<editing, present, appPos, appSize, mode, moving, startPos, offPos,
                   target, startSize, offSize, additive, preview, csrc, ctgt, kpresent, appRoute, jk, startRoute, offRoute, baseRoute, jmoved, edits>>

AppSetEditing(e) ==
    /\ e # editing
    /\ editing' = e
    /\ IF e \in Contents
       THEN IF mode = "connect" /\ e = csrc THEN ResetInteraction ELSE Leave(e)
       ELSE UNCHANGED <<mode, moving, startPos, offPos, target, startSize, offSize, additive, preview, csrc, ctgt, jk, startRoute, offRoute, baseRoute, jmoved>>
    /\ AppChange
    /\ UNCHANGED <<present, appPos, appSize, sel, kpresent, appRoute, edits>>

Next ==
    \/ \E c \in Contents : PressContentAdditive(c) \/ PressContent(c) \/ PressHandle(c)
    \/ \E t \in Translations : DragMove(t)
    \/ DragRelease
    \/ \E s \in Sizes : ResizeMove(s)
    \/ ResizeRelease
    \/ \E a \in BOOLEAN : PressEmpty(a)
    \/ \E r \in SUBSET Contents : RectMove(r)
    \/ RectRelease
    \/ Cancel
    \/ \E c \in Contents : AppRemove(c)
    \/ \E c \in Contents, p \in Pos : AppMove(c, p)
    \/ \E c \in Contents, s \in Sizes : AppResize(c, s)
    \/ \E s \in SUBSET Contents : AppSetSelection(s)
    \/ \E c \in Contents : DoubleClickContent(c)
    \/ EndEditing
    \/ DeleteSelection
    \/ \E c \in Contents, s \in Sizes : AutoFit(c, s)
    \/ \E e \in Contents \cup {None} : AppSetEditing(e)
    \/ \E c \in Contents : PressPort(c)
    \/ \E t \in Contents \cup {None} : ConnectMove(t)
    \/ ConnectRelease
    \/ \E k \in Connectors : PressJoint(k) \/ AppRemoveConnector(k)
    \/ \E k \in Connectors, r \in Routes : PressInsert(k, r)
    \/ \E r \in Routes : JointMove(r)
    \/ JointRelease
    \/ \E k \in Connectors, r \in Routes : RemoveJoint(k, r) \/ AppReroute(k, r)

Spec == Init /\ [][Next]_vars

StateBound == Len(edits) <= MaxOps /\ appChanges <= MaxAppChanges

-----------------------------------------------------------------------------
(* Properties of the Stage 2 contract *)

TypeOK ==
    /\ present \subseteq Contents
    /\ sel \subseteq Contents
    /\ mode \in {"idle", "drag", "resize", "rect", "connect", "joint"}
    /\ kpresent \subseteq Connectors
    /\ jk \in Connectors \cup {None}
    /\ csrc \in Contents \cup {None}
    /\ ctgt \in Contents \cup {None}
    /\ moving \subseteq Contents
    /\ target \in Contents \cup {None}
    /\ editing \in Contents \cup {None}
    /\ additive \in BOOLEAN

\* S-1, S-7: one interaction; nothing held while idle; held contents are live.
Structure ==
    /\ (mode = "idle")   => (moving = {} /\ target = None /\ ~additive /\ preview = {}
                             /\ startPos = Canonical /\ offPos = Canonical
                             /\ csrc = None /\ ctgt = None)
    /\ (mode # "connect") => (csrc = None /\ ctgt = None)
    /\ (mode # "joint") => (jk = None /\ startRoute = MinRoute /\ offRoute = MinRoute /\ baseRoute = MinRoute /\ ~jmoved)
    /\ (mode = "joint") => (jk \in kpresent /\ startRoute = appRoute[jk] /\ moving = {} /\ target = None)
    /\ (mode = "connect") => (csrc \in present /\ csrc \in Connectable /\ moving = {} /\ target = None
                              /\ (ctgt = None \/ ctgt \in present))
    /\ (mode = "drag")   => (moving # {} /\ moving \subseteq present /\ target = None)
    /\ (mode = "resize") => (target \in present /\ target \in Resizable /\ moving = {})
    /\ (mode = "rect")   => (moving = {} /\ target = None /\ preview \subseteq present)

\* While an interaction is active its start values equal the app's current values;
\* this is what makes S-4 hold at release.
StartIsCurrent ==
    /\ (mode = "drag") => \A c \in moving : startPos[c] = appPos[c]
    /\ (mode = "resize") => startSize = appSize[target]

\* S-3: edits are never empty and every change is a real change.
EditsNonEmpty ==
    \A i \in 1..Len(edits) :
        IF edits[i].kind = "delete"
        THEN edits[i].ids # {}
        ELSE IF edits[i].kind = "connect"
        THEN edits[i].src # None /\ edits[i].dst # None
        ELSE /\ edits[i].changes # {}
             /\ \A ch \in edits[i].changes : ch.before # ch.after

\* S-8: resize results stay inside the rule limits, and only resizable contents resize.
ResizeWithinLimits ==
    \A i \in 1..Len(edits) :
        edits[i].kind = "resize" =>
            \A ch \in edits[i].changes : ch.after \in Sizes /\ ch.id \in Resizable

\* S-2 (restated with D-1): edits are appended one at a time, by a release from drag
\* or resize, or by a delete while idle and not editing.
EditsOnlyAtRelease ==
    [][Len(edits') > Len(edits) =>
        /\ Len(edits') = Len(edits) + 1
        /\ \/ (mode \in {"drag", "resize"} /\ mode' = "idle")
           \/ (edits'[Len(edits')].kind = "delete" /\ mode = "idle" /\ editing = None)
           \/ (edits'[Len(edits')].kind = "fit" /\ mode' = mode)
           \/ (edits'[Len(edits')].kind = "connect" /\ mode = "connect" /\ mode' = "idle")
           \/ (edits'[Len(edits')].kind = "reroute" /\ ((mode = "joint" /\ mode' = "idle") \/ (mode = "idle" /\ mode' = "idle")))]_vars

\* S-4: at emission, every change's `before` is the app's current value and its id
\* is present, so applying `before` restores the display. D-2: a delete names only
\* present contents.
BeforeIsAppValue ==
    [][Len(edits') > Len(edits) =>
        IF edits'[Len(edits')].kind = "delete"
        THEN edits'[Len(edits')].ids \subseteq present
        ELSE IF edits'[Len(edits')].kind = "connect"
        THEN {edits'[Len(edits')].src, edits'[Len(edits')].dst} \subseteq present
        ELSE IF edits'[Len(edits')].kind = "reroute"
        THEN \A ch \in edits'[Len(edits')].changes : ch.id \in kpresent /\ ch.before = appRoute[ch.id]
        ELSE \A ch \in edits'[Len(edits')].changes :
            /\ ch.id \in present
            /\ IF edits'[Len(edits')].kind = "move"
               THEN ch.before = appPos[ch.id]
               ELSE ch.before = appSize[ch.id]
            /\ (edits'[Len(edits')].kind = "fit") => (ch.id \notin moving /\ ch.id # target)]_vars

\* S-5: leaving an interaction other than by its release emits nothing and does not
\* write the selection.
CancelIsSilent ==
    [][(mode # "idle" /\ mode' = "idle" /\ ~(DragRelease \/ ResizeRelease \/ RectRelease \/ ConnectRelease \/ JointRelease))
        => (edits' = edits /\ sel' = sel)]_vars

\* S-6: NoteCore only adds present contents to the selection.
SelectionAddsOnlyPresent ==
    [][(appChanges' = appChanges) => ((sel' \ sel) \subseteq present)]_vars
\* E-1: the edited content is never part of an active drag or resize.
EditingNotInteracting ==
    editing # None => (editing \notin moving /\ target # editing /\ csrc # editing)

\* E-2: NoteCore writes `editing` only to None or to a present, editable content.
EditingWritesValid ==
    [][(editing' # editing /\ appChanges' = appChanges) =>
        (editing' = None \/ (editing' \in present /\ editing' \in Editable))]_vars

\* E-3: every NoteCore press ends editing before acting.
PressEndsEditing ==
    [][(\E c \in Contents : PressContentAdditive(c) \/ PressContent(c) \/ PressHandle(c) \/ PressPort(c))
        \/ (\E k \in Connectors : PressJoint(k))
        \/ (\E k \in Connectors, r \in Routes : PressInsert(k, r))
        \/ (\E a \in BOOLEAN : PressEmpty(a))
        => editing' = None]_vars

\* K-2: every connection edit connects two contents the rule accepts.
ConnectionsAccepted ==
    \A i \in 1..Len(edits) :
        edits[i].kind = "connect" => Accepts(edits[i].src, edits[i].dst)
\* J-3: a joint drag emits a reroute only after it moved; a press on an insert handle
\* without a move inserts nothing.
JointEditNeedsMove ==
    [][(mode = "joint" /\ mode' = "idle" /\ Len(edits') > Len(edits)) => jmoved]_vars
=============================================================================
