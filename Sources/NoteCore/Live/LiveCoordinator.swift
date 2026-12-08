import CoreGraphics
import Observation

/// Live contents of one note: registrations, posters, intent edges and the
/// interaction-end handoff (L-1, L-3, L-6). Keys are type-erased content IDs, because
/// `LiveNode` does not know the note's ID type.
@MainActor
@Observable
final class LiveCoordinator {

    struct Registration: Equatable {
        var rasterize = 0
        var live = 0
        var policy: NoteLiveMountPolicy = .onInteraction
        var isEmpty: Bool { rasterize == 0 && live == 0 }
    }

    struct Poster: Equatable {
        let snapshot: NoteLiveSnapshot
        /// The content size the poster was taken at (L-6).
        let size: CGSize
    }

    private(set) var registrations: [AnyHashable: Registration] = [:]
    private(set) var posters: [AnyHashable: Poster] = [:]
    /// Contents whose overlay stays until their interaction-end capture succeeds.
    private(set) var latched: Set<AnyHashable> = []

    @ObservationIgnored private var intents: Set<AnyHashable> = []
    @ObservationIgnored private var providers: [AnyHashable: @MainActor () async -> Bool] = [:]
    @ObservationIgnored private var endTasks: [AnyHashable: Task<Void, Never>] = [:]
    @ObservationIgnored var failureHandler: ((AnyHashable, NoteLiveFailure) -> Void)?
    /// Contents whose data is still resolving (Stage 3f D-4): no poster is stored for them.
    @ObservationIgnored private(set) var loading: Set<AnyHashable> = []
    /// Contents a handoff capture was refused for because they were loading.
    @ObservationIgnored private var refused: Set<AnyHashable> = []
    /// Set only while a snapshot renders (D-3): records contents drawn as placeholders.
    @ObservationIgnored var snapshotProbe: SnapshotProbe?

    // MARK: - Registration (L-1)

    func register(_ id: AnyHashable, phase: NoteRenderPhase, policy: NoteLiveMountPolicy) {
        var registration = registrations[id] ?? Registration()
        let wasRegistered = !registration.isEmpty
        switch phase {
        case .rasterize: registration.rasterize += 1
        case .live: registration.live += 1
        }
        registration.policy = policy
        registrations[id] = registration
        // Registering during an interaction latches: the live view may change from now on.
        if !wasRegistered, intents.contains(id) {
            latched.insert(id)
        }
    }

    func unregister(_ id: AnyHashable, phase: NoteRenderPhase) {
        guard var registration = registrations[id] else { return }
        switch phase {
        case .rasterize: registration.rasterize = max(0, registration.rasterize - 1)
        case .live: registration.live = max(0, registration.live - 1)
        }
        guard registration.isEmpty else {
            registrations[id] = registration
            return
        }
        // L-6: the last registration drops coordinator state, and the poster when a
        // handoff was pending (it predates the interaction).
        registrations[id] = nil
        if latched.contains(id) {
            posters[id] = nil
        }
        latched.remove(id)
        intents.remove(id)
        providers[id] = nil
        refused.remove(id)
        endTasks.removeValue(forKey: id)?.cancel()
    }

    func isRegistered(_ id: AnyHashable) -> Bool {
        registrations[id] != nil
    }

    // MARK: - Posters (L-4, L-6)

    /// The poster for a content at `size`; nil when there is none or it was taken at
    /// another size.
    func poster(for id: AnyHashable, size: CGSize) -> NoteLiveSnapshot? {
        guard let poster = posters[id], abs(poster.size.width - size.width) < 0.5, abs(poster.size.height - size.height) < 0.5 else {
            return nil
        }
        return poster.snapshot
    }

    /// Stores a poster; false, storing nothing, while the content is loading (D-4).
    @discardableResult
    func store(_ snapshot: NoteLiveSnapshot, for id: AnyHashable, size: CGSize) -> Bool {
        guard !loading.contains(id) else {
            refused.insert(id)
            return false
        }
        posters[id] = Poster(snapshot: snapshot, size: size)
        return true
    }

    /// The contents that are loading now (D-4). A content that stops loading and whose
    /// handoff capture was refused for it captures again at once.
    func setLoading(_ ids: Set<AnyHashable>) {
        guard ids != loading else { return }
        let ended = loading.subtracting(ids)
        loading = ids
        // A capture still in flight retries from its completion.
        for id in ended where refused.contains(id) && endTasks[id] == nil {
            retryRefused(id)
        }
    }

    /// Retries the handoff of a content whose capture was refused while it was loading.
    private func retryRefused(_ id: AnyHashable) {
        refused.remove(id)
        guard latched.contains(id), !intents.contains(id), endTasks[id] == nil, let provider = providers[id] else { return }
        startHandoff(id, provider: provider)
    }


    func dropAllPosters() {
        posters.removeAll()
    }

    func dropPoster(for id: AnyHashable) {
        posters[id] = nil
    }

    /// Keeps only the posters of contents `isPresent` accepts (the app's data, L-6).
    func retainPosters(where isPresent: (AnyHashable) -> Bool) {
        let removed = posters.keys.filter { !isPresent($0) }
        for id in removed { posters[id] = nil }
    }

    /// True when the content has a poster taken at a size other than `size`.
    func hasPoster(sizedOtherThan size: CGSize, for id: AnyHashable) -> Bool {
        guard posters[id] != nil else { return false }
        return poster(for: id, size: size) == nil
    }

    func reportFailure(_ failure: NoteLiveFailure, for id: AnyHashable) {
        failureHandler?(id, failure)
    }

    // MARK: - Interaction (L-3)

    /// The provider the interaction-end handoff awaits; true when a poster was stored.
    ///
    /// L-3a: a provider registering for a latched content without intent (its row mounted
    /// again, or its size, scale or visibility changed) starts the capture unless one is
    /// running.
    func setInteractionEndProvider(_ provider: (@MainActor () async -> Bool)?, for id: AnyHashable) {
        providers[id] = provider
        if let provider, latched.contains(id), !intents.contains(id), endTasks[id] == nil {
            startHandoff(id, provider: provider)
        }
    }

    /// Applies intent edges for the given contents: those in `intent` are edited or kept
    /// live by the app.
    func updateIntents(_ intent: Set<AnyHashable>, among ids: some Sequence<AnyHashable>) {
        for id in ids {
            setIntent(intent.contains(id), for: id)
        }
    }

    func setIntent(_ active: Bool, for id: AnyHashable) {
        let was = intents.contains(id)
        guard was != active else { return }
        if active {
            intents.insert(id)
            endTasks.removeValue(forKey: id)?.cancel()
            if isRegistered(id) { latched.insert(id) }
            return
        }
        intents.remove(id)
        guard latched.contains(id) else { return }
        guard let provider = providers[id] else {
            // No mounted row: no fresh poster can be taken now. The latch stays; the row
            // mounting again retries (L-3, L-3a).
            reportFailure(NoteLiveFailure(stage: .noProvider, reason: "interaction ended while the live view was not mounted"), for: id)
            return
        }
        startHandoff(id, provider: provider)
    }

    /// The interaction-end capture: the latch clears only when a fresh poster was stored.
    private func startHandoff(_ id: AnyHashable, provider: @escaping @MainActor () async -> Bool) {
        endTasks[id] = Task { @MainActor [weak self] in
            let captured = await provider()
            guard let self, !Task.isCancelled else { return }
            self.endTasks[id] = nil
            if captured, !self.intents.contains(id) {
                self.latched.remove(id)
            }
            // A capture refused because the content was loading waits for loading to end;
            // if it already ended while the capture ran, retry now (D-4).
            if self.refused.contains(id), !self.loading.contains(id) {
                self.retryRefused(id)
            }
        }
    }

    /// - Parameter minimumScale: the poster scale the current zoom needs where the
    ///   content is shown (L-7); nil when it is not in the visible region.
    func presentation(
        for id: AnyHashable, size: CGSize, editing: Bool, keep: Bool, input: Bool = false, panning: Bool, minimumScale: CGFloat? = nil
    ) -> LivePresentation {
        let registration = registrations[id]
        let current = poster(for: id, size: size)
        return LivePresentation.resolve(
            registered: registration != nil,
            hasPoster: current != nil,
            policy: registration?.policy ?? .onInteraction,
            editing: editing,
            keep: keep,
            input: input,
            latched: latched.contains(id),
            panning: panning,
            sharp: Self.isSharp(current, minimumScale: minimumScale)
        )
    }

    /// Whether a poster has enough pixels where it is shown (L-7).
    static func isSharp(_ poster: NoteLiveSnapshot?, minimumScale: CGFloat?) -> Bool {
        guard let poster, let minimumScale else { return true }
        return poster.scale >= minimumScale - 0.001
    }

    /// The minimum poster scale at `zoom` (L-7): the display scale times the largest power
    /// of two not above the zoom, capped at 1.
    static func minimumPosterScale(displayScale: CGFloat, zoom: CGFloat) -> CGFloat {
        let display = max(displayScale, 1)
        guard zoom.isFinite, zoom > 0, zoom < 1 else { return display }
        return display * max(pow(2, floor(log2(zoom))), 1.0 / 64)
    }
}
