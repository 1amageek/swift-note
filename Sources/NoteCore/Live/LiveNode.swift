import SwiftUI

/// A content part whose live view is real only while needed (L-1..L-6).
///
/// Declare it inside a note's content closure. In the Canvas pass it draws a poster (a
/// snapshot of the live view) or, before the first one exists, `placeholder`; in the
/// overlay above the Canvas it shows `content` as a real view: while the content is
/// edited (it then takes input), while the app keeps it live with `noteLive(_:)`,
/// while its first poster is taken, and until a fresh poster is taken when an
/// interaction ends.
///
/// ```swift
/// Note(editing: $editing) {
///     NoteContents(items, frame: \.frame) { item in
///         LiveNode(mount: .persistent) {
///             MapView(region: item.region)      // MKMapView inside
///         } placeholder: {
///             Color.secondary.opacity(0.1)
///         }
///     }
///     .editable { $0.isMap }                    // double click to use the map
/// }
/// ```
///
/// Native views that take their own snapshot register a provider through
/// `\.noteLivePosterContext`. Outside a note, `content` is shown as is.
public struct LiveNode<Content: View, Placeholder: View>: View {

    private let mount: NoteLiveMountPolicy
    private let poster: NoteLivePosterPolicy
    private let content: (NoteLiveContext) -> Content
    private let placeholder: () -> Placeholder

    @Environment(\.noteLiveHost) private var host

    public init(
        mount: NoteLiveMountPolicy = .onInteraction,
        poster: NoteLivePosterPolicy = .automatic,
        @ViewBuilder content: @escaping (NoteLiveContext) -> Content,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.mount = mount
        self.poster = poster
        self.content = content
        self.placeholder = placeholder
    }

    public init(
        mount: NoteLiveMountPolicy = .onInteraction,
        poster: NoteLivePosterPolicy = .automatic,
        @ViewBuilder content: @escaping () -> Content,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.init(mount: mount, poster: poster, content: { _ in content() }, placeholder: placeholder)
    }

    public var body: some View {
        if let host {
            LiveNodeCore(host: host, mount: mount, poster: poster, content: content, placeholder: placeholder)
        } else {
            content(NoteLiveContext(isInteractive: true, size: .zero))
        }
    }
}

extension LiveNode where Placeholder == Color {
    public init(
        mount: NoteLiveMountPolicy = .onInteraction,
        poster: NoteLivePosterPolicy = .automatic,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(mount: mount, poster: poster, content: { _ in content() }, placeholder: { Color.secondary.opacity(0.12) })
    }
}

// MARK: - Core

private struct LiveNodeCore<Content: View, Placeholder: View>: View {
    let host: LiveHost
    let mount: NoteLiveMountPolicy
    let poster: NoteLivePosterPolicy
    let content: (NoteLiveContext) -> Content
    let placeholder: () -> Placeholder

    @State private var registry = LiveSnapshotRegistry()
    @State private var readiness = 0
    /// The registration made when this view appeared, undone when it disappears.
    @State private var registered: (id: AnyHashable, phase: NoteRenderPhase)?

    private var coordinator: LiveCoordinator { host.coordinator }
    private var currentPoster: NoteLiveSnapshot? { coordinator.poster(for: host.id, size: host.size) }

    var body: some View {
        phaseBody
            .frame(width: host.size.width, height: host.size.height)
            .environment(\.noteRenderPhase, host.phase)
            .environment(\.noteLivePosterContext, posterContext)
            .onAppear { register() }
            .onDisappear { unregister() }
            .onChange(of: RegistrationKey(id: host.id, phase: host.phase, policy: mount)) {
                unregister()
                register()
            }
    }

    private struct RegistrationKey: Equatable {
        let id: AnyHashable
        let phase: NoteRenderPhase
        let policy: NoteLiveMountPolicy
    }

    private func register() {
        guard registered == nil else { return }
        coordinator.register(host.id, phase: host.phase, policy: mount)
        registered = (host.id, host.phase)
    }

    private func unregister() {
        guard let registered else { return }
        coordinator.unregister(registered.id, phase: registered.phase)
        self.registered = nil
    }

    @ViewBuilder
    private var phaseBody: some View {
        switch host.phase {
        case .rasterize:
            if let currentPoster {
                PosterImage(snapshot: currentPoster)
            } else {
                let _ = coordinator.snapshotProbe?.drewPlaceholder(host.id)
                placeholder()
            }
        case .live:
            ZStack {
                // A remounted view draws the poster under itself until it has content.
                if mount == .onInteraction, let currentPoster {
                    PosterImage(snapshot: currentPoster).allowsHitTesting(false)
                }
                content(NoteLiveContext(isInteractive: host.takesInput, size: host.size))
                    .overlay(alignment: .topLeading) {
                        LiveMountedViewSnapshotHost(
                            failure: { [coordinator, id = host.id] in coordinator.reportFailure($0, for: id) },
                            size: host.size,
                            scale: host.minimumPosterScale,
                            isSurfaceVisible: host.isSurfaceVisible,
                            registry: registry,
                            snapshotProviderReady: { readiness += 1 }
                        )
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
            }
            // Re-registered when the size, scale or visibility changes: the provider is a
            // copy of this view's values, and the handoff must capture with the current
            // ones (a row mounted hidden becomes visible when it is edited).
            .task(id: ProviderKey(id: host.id, size: host.size, scale: host.posterScale, visible: host.isSurfaceVisible,
                                  timing: poster.interactionEndCapture)) {
                let timing = poster.interactionEndCapture
                coordinator.setInteractionEndProvider({ timing == .automatic ? await refresh() : true }, for: host.id)
            }
            .task(id: SeedKey(id: host.id, size: host.size, missing: currentPoster == nil || host.needsSharperPoster,
                              readiness: readiness, scale: host.minimumPosterScale,
                              visible: host.isSurfaceVisible, deferred: host.defersWrites)) {
                await seedIfNeeded()
            }
            .onDisappear {
                coordinator.setInteractionEndProvider(nil, for: host.id)
            }
        }
    }

    private struct ProviderKey: Hashable {
        let id: AnyHashable
        let size: CGSize
        let scale: CGFloat
        let visible: Bool
        let timing: NoteLivePosterTiming
    }

    /// Includes `deferred`, so the initial capture runs again when a deferral ends (L-5),
    /// and the size: a poster belongs to a size (L-6), so a new size needs a capture even
    /// when the last one failed.
    private struct SeedKey: Hashable {
        let id: AnyHashable
        let size: CGSize
        let missing: Bool
        let readiness: Int
        let scale: CGFloat
        let visible: Bool
        let deferred: Bool
    }

    // MARK: - Posters

    /// `.task(id:)` cancels the previous capture when its key changes, so captures never
    /// overlap; a cancelled one stops before storing. (A "seeding" flag guarding against
    /// overlap would make the replacing task return while the cancelled one still holds
    /// the flag, leaving no capture at all.)
    private func seedIfNeeded() async {
        guard poster.initialCapture == .automatic, currentPoster == nil || host.needsSharperPoster, !host.defersWrites,
              host.isSurfaceVisible, registry.hasNativeProvider || registry.hasMountedProvider else { return }
        for delay in [50, 100, 200] {
            guard await Self.waitForStableFrame(milliseconds: delay) else { return }
            guard let snapshot = await produce() else { continue }
            guard !Task.isCancelled else { return }
            if store(snapshot) { return }
        }
    }

    /// The interaction-end capture: true only when a fresh poster was stored (L-3). A
    /// capture below the required resolution is a failure; the earlier poster predates
    /// the interaction and is never kept as the result.
    private func refresh() async -> Bool {
        guard await Self.waitForStableFrame(milliseconds: 50) else { return false }
        guard let snapshot = await produce(), !Task.isCancelled else { return false }
        return store(snapshot)
    }

    /// A snapshot from the native provider, or from the mounted view while it is visible.
    /// Every way of getting none is reported (L-4), except a mounted-view capture, which
    /// reports its own failure with its stage. Zoomed out, the mounted view has fewer
    /// pixels than the display scale; its poster keeps the scale it was drawn at, down to
    /// the zoom's minimum, and is taken again when the zoom needs more (L-7).
    private func produce() async -> NoteLiveSnapshot? {
        guard let provider = registry.preferredProvider(allowsMountedView: host.isSurfaceVisible) else {
            let reason = registry.hasMountedProvider ? "no native provider; the mounted view is hidden" : "no native provider and no mounted view"
            coordinator.reportFailure(NoteLiveFailure(stage: .noProvider, reason: reason), for: host.id)
            return nil
        }
        let snapshot = await provider.capture()
        if snapshot == nil, provider.isNative, !Task.isCancelled {
            coordinator.reportFailure(NoteLiveFailure(stage: .nativeCapture, reason: "the native provider returned no snapshot"), for: host.id)
        }
        return snapshot
    }

    @discardableResult
    private func store(_ snapshot: NoteLiveSnapshot) -> Bool {
        do {
            let normalized = try LiveSnapshotQuality.normalize(
                snapshot, logicalSize: host.size, minimumScale: host.minimumPosterScale, maximumScale: host.posterScale
            )
            // False while the content is loading (Stage 3f D-4).
            return coordinator.store(normalized, for: host.id, size: host.size)
        } catch {
            coordinator.reportFailure(NoteLiveFailure(stage: .normalization, reason: String(describing: error)), for: host.id)
            return false
        }
    }

    private var posterContext: NoteLivePosterContext {
        let host = host
        let registry = registry
        let coordinator = coordinator
        let store: @MainActor @Sendable (NoteLiveSnapshot) -> Bool = { snapshot in
            do {
                let normalized = try LiveSnapshotQuality.normalize(
                    snapshot, logicalSize: host.size, minimumScale: host.minimumPosterScale, maximumScale: host.posterScale
                )
                // False while the content is loading (Stage 3f D-4).
                return coordinator.store(normalized, for: host.id, size: host.size)
            } catch {
                coordinator.reportFailure(NoteLiveFailure(stage: .normalization, reason: String(describing: error)), for: host.id)
                return false
            }
        }
        return NoteLivePosterContext(
            writeHandler: { _ = store($0) },
            register: { registry.setNativeProvider($0) },
            unregister: { registry.setNativeProvider(nil) },
            allowsWrites: { !host.defersWrites },
            request: {
                guard await Self.waitForStableFrame(milliseconds: 50) else { return }
                guard let provider = registry.preferredProvider(allowsMountedView: host.isSurfaceVisible) else {
                    coordinator.reportFailure(NoteLiveFailure(stage: .noProvider, reason: "requested poster without a provider"), for: host.id)
                    return
                }
                let snapshot = await provider.capture()
                guard !Task.isCancelled else { return }
                guard let snapshot else {
                    if provider.isNative {
                        coordinator.reportFailure(NoteLiveFailure(stage: .nativeCapture, reason: "the native provider returned no snapshot"), for: host.id)
                    }
                    return
                }
                _ = store(snapshot)
            }
        )
    }

    private static func waitForStableFrame(milliseconds: Int) async -> Bool {
        do {
            try await Task.sleep(for: .milliseconds(milliseconds))
        } catch {
            return false
        }
        await Task.yield()
        return !Task.isCancelled
    }
}

private struct PosterImage: View {
    let snapshot: NoteLiveSnapshot

    var body: some View {
        Image(snapshot.cgImage, scale: snapshot.scale, label: Text(verbatim: ""))
            .resizable()
            .interpolation(.high)
    }
}
