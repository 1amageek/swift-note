-------------------------------- MODULE Live --------------------------------
(*
 LiveNode presentation and interaction-end handoff of one content (NoteCore SPEC,
 Stage 2j), written from the contract independently of the Swift code.

 The app owns `editing`, `keep` (its live condition) and `input` (its input condition,
 2026-12-08: while it holds the content is live and its row takes input, for example a
 playing video whose own controls are used); the user owns panning and
 scrolling (`resident`). Registration is not an input: it follows the two views of
 the content, its Canvas view (`rast`, shown while resident and drawn by the Canvas)
 and its overlay row (`liveReg`, shown while the row exists). Views appear and
 disappear some steps after the condition changes (SwiftUI's lifecycle lags), so those
 are separate actions. NoteCore owns the latch and the capture. A capture needs a
 provider, which only a mounted row registers; a started capture either succeeds
 (fresh poster) or fails. `stale` records that the live view may have changed since
 the poster was taken (an interaction started). `failed` records that the last
 capture attempt failed (the latch then stays until the next intent edge, L-3).
 `sharp` records that the poster has enough pixels for the current zoom (L-7): the
 user zooming in past it clears it; a capture sets it.
 `loading` is the app's: the content's data is still resolving (Stage 3f D-4). No poster
 is stored while it holds (`posterLoading` records one that was); a capture refused for
 it (`refused`) is retried when loading ends.
*)
EXTENDS Naturals

CONSTANTS Policies   \* {"interaction", "persistent"}

VARIABLES resident, rast, liveReg, policy, poster, stale, editing, keep, input, input, panning,
          latch, capturing, failed, sharp, loading, posterLoading, refused, owed

vars == <<resident, rast, liveReg, policy, poster, stale, editing, keep, input, input, panning,
          latch, capturing, failed, sharp, loading, posterLoading, refused, owed>>


\* Steps that do not touch the loading state.
KeepLoading == UNCHANGED <<loading, posterLoading, refused>>

Intent == editing \/ keep \/ input
registered == rast \/ liveReg

\* The presentation of the contract's table, checked in order.
Owner ==
    IF ~registered THEN "canvas"
    ELSE IF ~poster THEN "overlay"
    ELSE IF panning /\ ~editing THEN "canvas"
    ELSE IF Intent \/ latch \/ ~sharp THEN "overlay"
    ELSE "canvas"

Visible == Owner = "overlay"
Mounted == registered /\ (Visible \/ policy = "persistent")
Hittable == Visible /\ (editing \/ input)

\* L-1a: a row exists for the edited content, and for a mounted content only while it
\* is resident. The row's own registration (inside `Mounted`) never keeps it alone.
RowExists == editing \/ (resident /\ Mounted)
\* The Canvas draws a resident content it owns and does not hide (the edited one).
CanvasShows == resident /\ Owner = "canvas" /\ ~editing

Init ==
    /\ resident \in BOOLEAN
    /\ rast = FALSE
    /\ liveReg = FALSE
    /\ policy \in Policies
    /\ poster = FALSE
    /\ stale = FALSE
    /\ editing = FALSE
    /\ keep = FALSE
    /\ input = FALSE
    /\ panning = FALSE
    /\ latch = FALSE
    /\ capturing = FALSE
    /\ failed = FALSE
    /\ sharp = TRUE
    /\ loading \in BOOLEAN
    /\ posterLoading = FALSE
    /\ refused = FALSE
    /\ owed = FALSE

\* Intent edges drive the coordinator.
SetIntent(e, k, i) ==
    /\ (e # editing \/ k # keep \/ i # input)
    /\ editing' = e
    /\ keep' = k
    /\ input' = i
    /\ UNCHANGED <<resident, rast, liveReg, policy, panning, sharp, loading, posterLoading>>
    /\ refused' = FALSE
    /\ LET was == Intent
           now == e \/ k \/ i
       IN IF ~was /\ now
          THEN \* rising edge: cancel any capture, latch the live view; it may now change
               \* (only a registered content has a live view to interact with)
               /\ latch' = registered
               /\ capturing' = FALSE
               /\ failed' = FALSE
               /\ stale' = IF registered THEN poster ELSE stale
               /\ UNCHANGED poster
          ELSE IF was /\ ~now /\ latch
          THEN \* falling edge while latched: capture through the provider; without one
               \* (no mounted row) the attempt waits for the row (L-3, L-3a)
               /\ capturing' = liveReg
               /\ failed' = FALSE
               /\ UNCHANGED <<poster, stale, latch>>
          ELSE UNCHANGED <<poster, stale, latch, capturing, failed, sharp>>

\* A capture stores a fresh poster at the current size; nothing else counts (L-3).
CaptureSucceeds ==
    /\ capturing /\ ~Intent /\ ~loading /\ ~refused
    /\ poster' = TRUE /\ posterLoading' = loading /\ refused' = FALSE /\ UNCHANGED loading
    /\ sharp' = TRUE
    /\ stale' = FALSE
    /\ latch' = FALSE
    /\ capturing' = FALSE
    /\ failed' = FALSE
    /\ UNCHANGED <<resident, rast, liveReg, policy, editing, keep, input, panning>>

CaptureFails ==
    /\ capturing /\ ~refused
    /\ capturing' = FALSE
    /\ failed' = TRUE
    /\ UNCHANGED <<resident, rast, liveReg, policy, poster, stale, editing, keep, input, panning, latch, sharp>>
    /\ UNCHANGED <<loading, posterLoading>> /\ refused' = FALSE

\* D-4: inside a running capture, the store refuses the poster while the content is
\* loading; the capture then completes without one.
RefuseStore_ == capturing /\ loading /\ ~refused /\ refused'

RefuseStore ==
    /\ capturing /\ loading /\ ~refused
    /\ refused' = TRUE
    /\ UNCHANGED <<resident, rast, liveReg, policy, poster, stale, editing, keep, input, panning, latch, sharp, loading, posterLoading, capturing, failed>>

Retry == latch /\ ~Intent /\ liveReg /\ registered

\* The refused capture completes: the latch stays. If loading ended while it ran, it is
\* retried now; otherwise it waits for loading to end.
RefusedCompletes ==
    /\ capturing /\ refused
    /\ IF ~loading /\ Retry
       THEN /\ capturing' = TRUE /\ failed' = FALSE /\ refused' = FALSE
       ELSE IF ~loading
       THEN /\ capturing' = FALSE /\ failed' = TRUE /\ refused' = FALSE
       ELSE /\ capturing' = FALSE /\ failed' = TRUE /\ UNCHANGED refused
    /\ UNCHANGED <<resident, rast, liveReg, policy, poster, stale, editing, keep, input, panning, latch, sharp, loading, posterLoading>>

\* D-4: the app's data starts or finishes resolving. When it finishes, a handoff refused
\* for it is retried at once through the mounted row's provider (a capture still running
\* retries from its completion).
SetLoading(l) ==
    /\ l # loading
    /\ loading' = l
    /\ IF ~l /\ refused /\ ~capturing
       THEN IF Retry
            THEN /\ capturing' = TRUE /\ failed' = FALSE /\ refused' = FALSE
            ELSE /\ refused' = FALSE /\ UNCHANGED <<capturing, failed>>
       ELSE UNCHANGED <<capturing, failed, refused>>
    /\ UNCHANGED <<resident, rast, liveReg, policy, poster, stale, editing, keep, input, panning, latch, sharp, posterLoading>>

\* L-3a: the mounted row registers its provider again (it appeared, or its size, scale
\* or visibility changed): a latched content without intent captures again.
ProviderRegisters ==
    /\ liveReg /\ registered /\ latch /\ ~Intent /\ ~capturing
    /\ capturing' = TRUE
    /\ failed' = FALSE
    /\ UNCHANGED <<resident, rast, liveReg, policy, poster, stale, editing, keep, input, panning, latch, sharp>>
    /\ UNCHANGED <<loading, posterLoading>> /\ refused' = FALSE

\* L-5: the initial capture while mounted without a poster and not deferred.
InitialCapture ==
    /\ registered /\ liveReg /\ ~poster /\ Mounted /\ ~Intent /\ ~panning /\ ~loading
    /\ poster' = TRUE /\ posterLoading' = loading /\ UNCHANGED <<loading, refused>>
    /\ sharp' = TRUE
    /\ stale' = FALSE
    /\ UNCHANGED <<resident, rast, liveReg, policy, editing, keep, input, panning, latch, capturing, failed>>

\* L-7: a poster that is not sharp is captured again while its row shows the live view,
\* once the viewport stops moving.
SharpenCapture ==
    /\ registered /\ liveReg /\ poster /\ ~sharp /\ Visible /\ ~Intent /\ ~latch /\ ~panning /\ ~loading
    /\ sharp' = TRUE /\ posterLoading' = loading /\ UNCHANGED <<loading, refused>>
    /\ stale' = FALSE
    /\ UNCHANGED <<resident, rast, liveReg, policy, poster, editing, keep, input, panning, latch, capturing, failed>>

\* L-7: the viewport zooms in past the poster's scale.
ZoomInPastPoster ==
    /\ poster /\ sharp
    /\ sharp' = FALSE
    /\ UNCHANGED <<resident, rast, liveReg, policy, poster, stale, editing, keep, input, panning, latch, capturing, failed>>
    /\ KeepLoading

SetPanning(p) ==
    /\ p # panning
    /\ panning' = p
    /\ UNCHANGED <<resident, rast, liveReg, policy, poster, stale, editing, keep, input, latch, capturing, failed, sharp>>
    /\ KeepLoading

SetResident(r) ==
    /\ r # resident
    /\ resident' = r
    /\ UNCHANGED <<rast, liveReg, policy, poster, stale, editing, keep, input, panning, latch, capturing, failed, sharp>>
    /\ KeepLoading

\* L-6: a size change drops the poster.
SizeChange ==
    /\ poster
    /\ poster' = FALSE
    /\ sharp' = TRUE
    /\ stale' = FALSE
    /\ UNCHANGED <<resident, rast, liveReg, policy, editing, keep, input, panning, latch, capturing, failed>>
    /\ posterLoading' = FALSE /\ UNCHANGED <<loading, refused>>

\* The first registration: registering during an interaction latches (L-1).
Registering ==
    /\ latch' = Intent
    /\ capturing' = FALSE
    /\ failed' = FALSE
    /\ stale' = (stale \/ (Intent /\ poster))
    /\ UNCHANGED <<poster, sharp>>
    /\ refused' = FALSE

\* The last unregistration drops coordinator state, and the poster when a handoff was
\* pending: it predates the interaction (L-6).
Unregistering ==
    /\ latch' = FALSE
    /\ capturing' = FALSE
    /\ failed' = FALSE
    /\ poster' = (poster /\ ~latch)
    /\ stale' = (stale /\ ~latch)
    /\ sharp' = (sharp \/ latch)
    /\ refused' = FALSE

RastAppear ==
    /\ ~rast /\ CanvasShows
    /\ rast' = TRUE
    /\ IF registered THEN UNCHANGED <<poster, stale, latch, capturing, failed, sharp, refused>> ELSE Registering
    /\ UNCHANGED <<resident, liveReg, policy, editing, keep, input, panning, loading>>
    /\ posterLoading' = (posterLoading /\ poster')

RastDisappear ==
    /\ rast /\ ~CanvasShows
    /\ rast' = FALSE
    /\ IF liveReg THEN UNCHANGED <<poster, stale, latch, capturing, failed, sharp, refused>> ELSE Unregistering
    /\ UNCHANGED <<resident, liveReg, policy, editing, keep, input, panning, loading>>
    /\ posterLoading' = (posterLoading /\ poster')

\* The row appears; its provider registers with it (L-3a).
LiveAppear ==
    /\ ~liveReg /\ RowExists
    /\ liveReg' = TRUE
    /\ IF registered
       THEN IF latch /\ ~Intent /\ ~capturing
            THEN /\ capturing' = TRUE
                 /\ failed' = FALSE
                 /\ refused' = FALSE
                 /\ UNCHANGED <<poster, stale, latch, sharp>>
            ELSE UNCHANGED <<poster, stale, latch, capturing, failed, sharp, refused>>
       ELSE Registering
    /\ UNCHANGED <<resident, rast, policy, editing, keep, input, panning, loading>>
    /\ posterLoading' = (posterLoading /\ poster')

\* The row is removed. A running capture loses its provider and can only fail, unless
\* the Canvas view keeps the content registered.
LiveDisappear ==
    /\ liveReg /\ ~RowExists
    /\ liveReg' = FALSE
    /\ IF rast THEN UNCHANGED <<poster, stale, latch, capturing, failed, sharp, refused>> ELSE Unregistering
    /\ UNCHANGED <<resident, rast, policy, editing, keep, input, panning, loading>>
    /\ posterLoading' = (posterLoading /\ poster')

Next0 ==
    \/ \E e, k, i \in BOOLEAN : SetIntent(e, k, i)
    \/ CaptureSucceeds
    \/ CaptureFails
    \/ RefuseStore
    \/ RefusedCompletes
    \/ \E l \in BOOLEAN : SetLoading(l)
    \/ ProviderRegisters
    \/ InitialCapture
    \/ \E p \in BOOLEAN : SetPanning(p)
    \/ \E r \in BOOLEAN : SetResident(r)
    \/ SizeChange
    \/ SharpenCapture
    \/ ZoomInPastPoster
    \/ RastAppear
    \/ RastDisappear
    \/ LiveAppear
    \/ LiveDisappear

\* Ghost: a refused store owes the latch a retry, until a capture starts again or the latch
\* or the intent ends it.
OwedNext ==
    owed' = IF RefuseStore_ THEN TRUE
            ELSE IF (capturing' /\ ~refused') \/ ~latch' \/ Intent' THEN FALSE
            ELSE owed

Next == Next0 /\ OwedNext

\* The view lifecycle eventually catches up with its conditions.
Spec == Init /\ [][Next]_vars
        /\ WF_vars(RastAppear /\ OwedNext) /\ WF_vars(RastDisappear /\ OwedNext)
        /\ WF_vars(LiveAppear /\ OwedNext) /\ WF_vars(LiveDisappear /\ OwedNext)

-----------------------------------------------------------------------------
(* Properties of the Stage 2j contract *)

\* L-2: a visible row is mounted; input only while visible and edited, or while the
\* app's input condition holds. The live condition alone (`keep`) gives no input.
RowConsistent ==
    /\ Visible => Mounted
    /\ Hittable => (Visible /\ (editing \/ input))

\* L-2 (2026-12-08): a content under the app's input condition takes input whenever the
\* viewport is still, so its own controls can be used without editing it.
AppInputHittable ==
    (registered /\ input /\ ~panning) => Hittable

\* L-2: the Canvas draws a live content only from a poster, fresh unless panning.
CanvasHasPoster ==
    (registered /\ Owner = "canvas") => (poster /\ (~stale \/ panning))

\* An edited content stays visible, also while the viewport moves.
EditedStaysLive ==
    (registered /\ editing) => Visible

\* L-3: after an interaction ends, the overlay stays until a capture succeeds.
HandoffHoldsOverlay ==
    (registered /\ latch /\ ~panning) => Visible

\* A capture is only in flight for a registered, latched content without intent.
CaptureScope ==
    capturing => (registered /\ latch /\ ~Intent)

\* L-3a: a latched content without intent whose row is mounted is capturing, or its
\* last attempt failed (then the latch waits for the next intent edge).
HandoffAttempted ==
    (registered /\ latch /\ ~Intent /\ liveReg) => (capturing \/ failed)

\* L-1a: a content that left residency and is not edited ends up unregistered: its
\* mounted row does not keep itself alive.
LeftResidencyUnregisters ==
    (~resident /\ ~editing) ~> (~registered \/ resident \/ editing)

\* L-7: when the viewport is still, the Canvas draws only a sharp poster.
CanvasPosterSharp ==
    (registered /\ Owner = "canvas" /\ ~panning) => sharp

\* L-7: while the viewport moves, a poster that is not sharp never brings the live view
\* up: the Canvas keeps drawing it (unless the content is edited or warming up).
MovingKeepsCanvas ==
    (registered /\ panning /\ ~editing /\ poster) => Owner = "canvas"

\* D-4: no poster the Canvas can draw was stored while the content was loading.
NoPosterWhileLoading == poster => ~posterLoading

\* D-4: a handoff refused for loading is retried as soon as loading ends.
LoadedRetries ==
    (owed /\ ~loading /\ latch /\ ~Intent /\ liveReg /\ registered) => capturing

TypeOK ==
    /\ resident \in BOOLEAN /\ rast \in BOOLEAN /\ liveReg \in BOOLEAN
    /\ poster \in BOOLEAN /\ stale \in BOOLEAN /\ failed \in BOOLEAN
    /\ editing \in BOOLEAN /\ keep \in BOOLEAN /\ input \in BOOLEAN /\ panning \in BOOLEAN
    /\ latch \in BOOLEAN /\ capturing \in BOOLEAN /\ policy \in Policies
    /\ sharp \in BOOLEAN
=============================================================================
