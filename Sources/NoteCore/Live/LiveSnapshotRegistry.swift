import Foundation

/// The poster providers of one `LiveNode`: a native one registered by the live view, and
/// the mounted-view capture. The native provider wins (L-4).
@MainActor
final class LiveSnapshotRegistry {
    private var nativeProvider: (@MainActor () async -> NoteLiveSnapshot?)?
    private var mountedProvider: (@MainActor () async -> NoteLiveSnapshot?)?
    private var mountedToken: UUID?

    func setNativeProvider(_ provider: (@MainActor () async -> NoteLiveSnapshot?)?) {
        nativeProvider = provider
    }

    func setMountedProvider(token: UUID, _ provider: @escaping @MainActor () async -> NoteLiveSnapshot?) {
        mountedToken = token
        mountedProvider = provider
    }

    func clearMountedProvider(token: UUID) {
        guard mountedToken == token else { return }
        mountedToken = nil
        mountedProvider = nil
    }

    var hasNativeProvider: Bool { nativeProvider != nil }
    var hasMountedProvider: Bool { mountedProvider != nil }

    struct Provider {
        let capture: @MainActor () async -> NoteLiveSnapshot?
        /// False for the mounted-view capture, which reports its own failures.
        let isNative: Bool
    }

    /// The native provider, or the mounted capture while the surface is visible.
    func preferredProvider(allowsMountedView: Bool) -> Provider? {
        if let nativeProvider { return Provider(capture: nativeProvider, isNative: true) }
        if allowsMountedView, let mountedProvider { return Provider(capture: mountedProvider, isNative: false) }
        return nil
    }
}
