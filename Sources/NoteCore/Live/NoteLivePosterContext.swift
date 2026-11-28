import SwiftUI

/// The poster channel of the surrounding `LiveNode`, for native views that know better
/// when or how to take their own poster (for example `MKMapSnapshotter`,
/// `WKWebView.takeSnapshot`, `PKDrawing.image`).
///
/// Read it with `@Environment(\.noteLivePosterContext)` inside the live view:
///
/// - `registerPosterProvider(_:)` installs a provider that `LiveNode` calls for the
///   initial poster and when an interaction ends; it takes precedence over capturing
///   the mounted view.
/// - `write(_:)` stores a poster now (ignored while writes are deferred: during an
///   interaction or while the viewport moves).
/// - `requestPosterUpdate()` asks for a poster from the preferred provider now.
///
/// It is nil outside a note.
public struct NoteLivePosterContext: Sendable {

    let writeHandler: @MainActor @Sendable (NoteLiveSnapshot) -> Void
    let register: @MainActor @Sendable (@escaping @MainActor () async -> NoteLiveSnapshot?) -> Void
    let unregister: @MainActor @Sendable () -> Void
    let allowsWrites: @MainActor @Sendable () -> Bool
    let request: @MainActor @Sendable () async -> Void

    /// Whether `write(_:)` and `requestPosterUpdate()` take effect now.
    @MainActor
    public var allowsImmediateSnapshotWrites: Bool { allowsWrites() }

    @MainActor
    public func write(_ snapshot: NoteLiveSnapshot) {
        guard allowsWrites() else { return }
        writeHandler(snapshot)
    }

    @MainActor
    public func registerPosterProvider(_ provider: @escaping @MainActor () async -> NoteLiveSnapshot?) {
        register(provider)
    }

    @MainActor
    public func unregisterPosterProvider() {
        unregister()
    }

    @MainActor
    public func requestPosterUpdate() async {
        guard allowsWrites() else { return }
        await request()
    }
}

extension EnvironmentValues {
    @Entry public var noteLivePosterContext: NoteLivePosterContext? = nil
}
