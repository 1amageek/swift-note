import CoreGraphics
import Foundation
import SwiftUI

/// An invisible view laid over a live view that registers the mounted-view capture with
/// its `LiveNode`: on macOS the window region through ScreenCaptureKit, on iOS
/// `drawHierarchy` of the ancestor that draws the content, cropped to its region.
@MainActor
struct LiveMountedViewSnapshotHost: View {
    let failure: @MainActor (NoteLiveFailure) -> Void
    let size: CGSize
    let scale: CGFloat
    let isSurfaceVisible: Bool
    let registry: LiveSnapshotRegistry
    let snapshotProviderReady: () -> Void

    var body: some View {
        PlatformMountedViewSnapshotHost(
            failure: failure,
            size: size,
            scale: scale,
            isSurfaceVisible: isSurfaceVisible,
            registry: registry,
            snapshotProviderReady: snapshotProviderReady
        )
        .frame(width: size.width, height: size.height)
    }
}

#if os(macOS)
import AppKit

@MainActor
private struct PlatformMountedViewSnapshotHost: NSViewRepresentable {
    let failure: @MainActor (NoteLiveFailure) -> Void
    let size: CGSize
    let scale: CGFloat
    let isSurfaceVisible: Bool
    let registry: LiveSnapshotRegistry
    let snapshotProviderReady: () -> Void

    func makeNSView(context: Context) -> MountedViewSnapshotNSView {
        MountedViewSnapshotNSView(
            capturer: LiveCaptureTesting.capturer ?? ScreenCaptureKitLiveWindowCapturer()
        )
    }

    func updateNSView(_ nsView: MountedViewSnapshotNSView, context: Context) {
        nsView.update(
            failure: failure,
            size: size,
            scale: scale,
            isSurfaceVisible: isSurfaceVisible,
            registry: registry,
            snapshotProviderReady: snapshotProviderReady
        )
    }

    static func dismantleNSView(_ nsView: MountedViewSnapshotNSView, coordinator: ()) {
        nsView.unregisterSnapshotProvider()
    }
}

@MainActor
private final class MountedViewSnapshotNSView: NSView {
    private let token = UUID()
    private let capturer: any LiveWindowCapturing
    private weak var registry: LiveSnapshotRegistry?
    private var failure: (@MainActor (NoteLiveFailure) -> Void)?
    private var snapshotSize: CGSize = .zero
    private var snapshotScale: CGFloat = 1
    private var isSurfaceVisible = false
    private var snapshotProviderReady: (() -> Void)?
    private var didNotifySnapshotProviderReady = false

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    init(capturer: any LiveWindowCapturing) {
        self.capturer = capturer
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    func update(
        failure: @escaping @MainActor (NoteLiveFailure) -> Void,
        size: CGSize,
        scale: CGFloat,
        isSurfaceVisible: Bool,
        registry: LiveSnapshotRegistry,
        snapshotProviderReady: @escaping () -> Void
    ) {
        self.failure = failure
        snapshotSize = size
        snapshotScale = scale
        self.isSurfaceVisible = isSurfaceVisible
        self.snapshotProviderReady = snapshotProviderReady
        self.registry = registry
        registry.setMountedProvider(token: token) { [weak self] in
            guard let self else { return nil }
            do {
                return try await self.snapshotMountedNode()
            } catch {
                self.traceFailure(error)
                return nil
            }
        }
        notifySnapshotProviderReadyIfPossible()
    }

    func unregisterSnapshotProvider() {
        registry?.clearMountedProvider(token: token)
        registry = nil
        didNotifySnapshotProviderReady = false
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        notifySnapshotProviderReadyIfPossible()
    }

    override func layout() {
        super.layout()
        notifySnapshotProviderReadyIfPossible()
    }

    private func snapshotMountedNode() async throws -> NoteLiveSnapshot {
        guard isSurfaceVisible else {
            throw LiveSnapshotCaptureError.surfaceNotVisible
        }
        guard let window else {
            throw LiveSnapshotCaptureError.windowUnavailable
        }
        guard bounds.width > 1, bounds.height > 1 else {
            throw LiveSnapshotCaptureError.invalidLogicalSize(bounds.size)
        }

        window.contentView?.layoutSubtreeIfNeeded()
        let windowRect = convert(bounds, to: nil)
        let contentScreenRect = window.convertToScreen(windowRect)
        let windowScreenFrame = window.frame
        return try await LiveMountedWindowSnapshotter(capturer: capturer).snapshot(
            windowID: CGWindowID(window.windowNumber),
            contentScreenRect: contentScreenRect,
            windowScreenFrame: windowScreenFrame,
            logicalSize: snapshotSize,
            scale: snapshotScale
        )
    }

    private func notifySnapshotProviderReadyIfPossible() {
        guard window != nil else { return }
        guard bounds.width > 1, bounds.height > 1 else { return }
        guard !didNotifySnapshotProviderReady else { return }
        didNotifySnapshotProviderReady = true
        Task { @MainActor [weak self] in
            self?.snapshotProviderReady?()
        }
    }

    private func traceFailure(_ error: Error) {
        failure?(NoteLiveFailure(stage: .mountedWindowCapture, reason: String(describing: error)))
    }
}

#elseif os(iOS)
import UIKit

@MainActor
private struct PlatformMountedViewSnapshotHost: UIViewRepresentable {
    let failure: @MainActor (NoteLiveFailure) -> Void
    let size: CGSize
    let scale: CGFloat
    let isSurfaceVisible: Bool
    let registry: LiveSnapshotRegistry
    let snapshotProviderReady: () -> Void

    func makeUIView(context: Context) -> MountedViewSnapshotUIView {
        MountedViewSnapshotUIView()
    }

    func updateUIView(_ uiView: MountedViewSnapshotUIView, context: Context) {
        uiView.update(
            failure: failure,
            size: size,
            scale: scale,
            isSurfaceVisible: isSurfaceVisible,
            registry: registry,
            snapshotProviderReady: snapshotProviderReady
        )
    }

    static func dismantleUIView(_ uiView: MountedViewSnapshotUIView, coordinator: ()) {
        uiView.unregisterSnapshotProvider()
    }
}

@MainActor
private final class MountedViewSnapshotUIView: UIView {
    private let token = UUID()
    private weak var registry: LiveSnapshotRegistry?
    private var failure: (@MainActor (NoteLiveFailure) -> Void)?
    private var snapshotSize: CGSize = .zero
    private var snapshotScale: CGFloat = 1
    private var isSurfaceVisible = false
    private var snapshotProviderReady: (() -> Void)?
    private var didNotifySnapshotProviderReady = false

    init() {
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(
        failure: @escaping @MainActor (NoteLiveFailure) -> Void,
        size: CGSize,
        scale: CGFloat,
        isSurfaceVisible: Bool,
        registry: LiveSnapshotRegistry,
        snapshotProviderReady: @escaping () -> Void
    ) {
        self.failure = failure
        snapshotSize = size
        snapshotScale = scale
        self.isSurfaceVisible = isSurfaceVisible
        self.snapshotProviderReady = snapshotProviderReady
        self.registry = registry
        registry.setMountedProvider(token: token) { [weak self] in
            guard let self else { return nil }
            do {
                return try self.snapshotMountedNode()
            } catch {
                self.traceFailure(error)
                return nil
            }
        }
        notifySnapshotProviderReadyIfPossible()
    }

    func unregisterSnapshotProvider() {
        registry?.clearMountedProvider(token: token)
        registry = nil
        didNotifySnapshotProviderReady = false
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        notifySnapshotProviderReadyIfPossible()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        notifySnapshotProviderReadyIfPossible()
    }

    private func snapshotMountedNode() throws -> NoteLiveSnapshot {
        guard isSurfaceVisible else {
            throw LiveSnapshotCaptureError.surfaceNotVisible
        }
        guard let targetView = snapshotTargetView() else {
            throw LiveSnapshotCaptureError.windowUnavailable
        }
        let captureBounds = convert(bounds, to: targetView)
        guard captureBounds.width > 1, captureBounds.height > 1 else {
            throw LiveSnapshotCaptureError.invalidLogicalSize(captureBounds.size)
        }

        targetView.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = snapshotScale
        format.opaque = targetView.isOpaque

        var didDraw = false
        let renderer = UIGraphicsImageRenderer(size: captureBounds.size, format: format)
        let image = renderer.image { context in
            context.cgContext.translateBy(x: -captureBounds.minX, y: -captureBounds.minY)
            didDraw = targetView.drawHierarchy(
                in: targetView.bounds,
                afterScreenUpdates: true
            )
        }
        guard didDraw, let cgImage = image.cgImage else {
            throw LiveSnapshotCaptureError.renderingFailed
        }
        let snapshot = NoteLiveSnapshot(cgImage: cgImage, scale: snapshotScale)
        try LiveSnapshotQuality.validate(
            snapshot,
            logicalSize: snapshotSize,
            requiredScale: snapshotScale
        )
        return snapshot
    }

    /// The view to draw the node's region from: the nearest content-sized ancestor that
    /// also holds the node's content (a sibling of the branch holding this view), or else
    /// the nearest larger ancestor, whose region around the node is drawn. A content-sized
    /// ancestor holding only this (empty) view draws nothing: SwiftUI renders the live
    /// view's content in the hosting view's layers, not in a sibling view (observed on
    /// iOS 27: such an ancestor gave an opaque black poster).
    private func snapshotTargetView() -> UIView? {
        var child: UIView = self
        var current = superview

        while let view = current {
            let captureBounds = convert(bounds, to: view)
            guard view.bounds.intersects(captureBounds) else {
                child = view
                current = view.superview
                continue
            }

            guard isNodeSizedTarget(view, captureBounds: captureBounds) else {
                return view
            }
            if hasVisibleContentSibling(in: view, excluding: child, captureBounds: captureBounds) {
                return view
            }

            child = view
            current = view.superview
        }

        return nil
    }

    private func isNodeSizedTarget(_ view: UIView, captureBounds: CGRect) -> Bool {
        let tolerance: CGFloat = 2
        let widthAllowance = max(16, captureBounds.width * 0.25)
        let heightAllowance = max(16, captureBounds.height * 0.25)
        return view.bounds.width <= captureBounds.width + widthAllowance
            && view.bounds.height <= captureBounds.height + heightAllowance
            && captureBounds.minX >= view.bounds.minX - tolerance
            && captureBounds.minY >= view.bounds.minY - tolerance
            && captureBounds.maxX <= view.bounds.maxX + tolerance
            && captureBounds.maxY <= view.bounds.maxY + tolerance
    }

    private func hasVisibleContentSibling(
        in view: UIView,
        excluding child: UIView,
        captureBounds: CGRect
    ) -> Bool {
        view.subviews.contains { sibling in
            sibling !== child
                && !sibling.isHidden
                && sibling.alpha > 0.001
                && sibling.frame.intersects(captureBounds)
        }
    }

    private func notifySnapshotProviderReadyIfPossible() {
        guard window != nil else { return }
        guard bounds.width > 1, bounds.height > 1 else { return }
        guard !didNotifySnapshotProviderReady else { return }
        didNotifySnapshotProviderReady = true
        Task { @MainActor [weak self] in
            self?.snapshotProviderReady?()
        }
    }

    private func traceFailure(_ error: Error) {
        failure?(NoteLiveFailure(stage: .mountedViewCapture, reason: String(describing: error)))
    }
}
#endif
