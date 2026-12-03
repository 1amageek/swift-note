import SwiftUI

/// Platform event host for a note surface. It hosts the surface content and turns
/// native viewport input into screen-space pan deltas and anchored zoom factors.
///
/// The hosted root view is replaced only when the host itself is updated, which
/// happens when the app's inputs to `Note` change. Per-frame viewport changes are
/// observed inside the hosted content and never pass through `update`.
#if os(macOS)
import AppKit

struct SurfaceInputHost<Content: View>: NSViewRepresentable {

    let onPan: @MainActor (CGSize) -> Void
    let onZoom: @MainActor (CGFloat, CGPoint) -> Void
    /// Delete or Forward Delete pressed while the surface has keyboard focus; returns
    /// true when handled.
    let onDelete: @MainActor () -> Bool
    /// AppKit's click count of each press on the surface and its point in the surface's
    /// local space. AppKit does not order it against SwiftUI's gesture handling of the
    /// same press.
    /// A press: its click count, point and whether Shift or Command was held.
    let onPress: @MainActor (Int, CGPoint, Bool) -> Void
    /// Escape while the surface has keyboard focus; returns true when handled.
    let onEscape: @MainActor () -> Bool
    /// True while a content is edited; when it turns false the host resigns keyboard focus
    /// held inside it, so typing cannot reach an editor SwiftUI has not removed yet.
    let isEditing: Bool
    /// Input extensions to install on the host (N-INPUT-1).
    let inputExtensions: [any NoteInputExtension]
    /// The live viewport, read by input extensions at event time.
    let viewport: @MainActor () -> Viewport
    /// The topmost content at a world point (N-HIT-1).
    let hitTest: @MainActor (CGPoint) -> NoteHit?
    /// An input extension claimed (true) or released (false) the input (N-INPUT-2).
    let claimChanged: @MainActor (Bool) -> Void
    /// A two-finger pan or zoom began (true) or ended (false) (Stage 2l N-TWO-4); iOS.
    let viewportGestureChanged: @MainActor (Bool) -> Void
    let content: Content

    @MainActor
    final class Coordinator {
        var installer: InputExtensionInstaller?
        var pendingContent: Content?
        var isRootViewUpdateScheduled = false
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SurfaceHostingView<Content> {
        let view = SurfaceHostingView(rootView: content)
        view.onPan = onPan
        view.onZoom = onZoom
        view.onDelete = onDelete
        view.onPress = onPress
        view.onEscape = onEscape
        let host = NoteInputHost(
            view: view, overlayView: view.overlayView, viewport: viewport, hitTest: hitTest, claimChanged: claimChanged
        )
        let installer = InputExtensionInstaller(host: host)
        context.coordinator.installer = installer
        installer.update(inputExtensions)
        return view
    }

    func updateNSView(_ nsView: SurfaceHostingView<Content>, context: Context) {
        nsView.onPan = onPan
        nsView.onZoom = onZoom
        nsView.onDelete = onDelete
        nsView.onPress = onPress
        nsView.onEscape = onEscape
        // Deferring `rootView` replacement avoids re-entering AppKit's display cycle
        // (`_postWindowNeedsUpdateConstraints` inside `NSDisplayCycleFlush`).
        let coordinator = context.coordinator
        coordinator.pendingContent = content
        if !coordinator.isRootViewUpdateScheduled {
            coordinator.isRootViewUpdateScheduled = true
            DispatchQueue.main.async { [weak nsView, weak coordinator] in
                guard let coordinator else { return }
                coordinator.isRootViewUpdateScheduled = false
                if let nsView, let latest = coordinator.pendingContent {
                    coordinator.pendingContent = nil
                    nsView.rootView = latest
                }
            }
        }
        nsView.setEditing(isEditing)
        context.coordinator.installer?.update(inputExtensions)
    }

    static func dismantleNSView(_ nsView: SurfaceHostingView<Content>, coordinator: Coordinator) {
        coordinator.installer?.uninstallAll()
    }
}

#endif

#if os(iOS)
import UIKit

/// iOS input: two fingers pan and zoom at once (Stage 2l); presses, keys and the
/// arbitration with contents that handle gestures themselves (Stage 3g). Checked on an
/// iPad (2026-11-29).
struct SurfaceInputHost<Content: View>: UIViewRepresentable {

    let onPan: @MainActor (CGSize) -> Void
    let onZoom: @MainActor (CGFloat, CGPoint) -> Void
    /// The Delete key of a hardware keyboard (Stage 3g G-1).
    let onDelete: @MainActor () -> Bool
    /// A press: its tap count, point and whether Shift or Command was held (G-3, G-4).
    let onPress: @MainActor (Int, CGPoint, Bool) -> Void
    /// The Escape key outside text input (G-2).
    let onEscape: @MainActor () -> Bool
    /// True while a content is edited; when it turns false the host ends text editing
    /// inside it.
    let isEditing: Bool
    /// Input extensions to install on the host (N-INPUT-1).
    let inputExtensions: [any NoteInputExtension]
    /// The live viewport, read by input extensions at event time.
    let viewport: @MainActor () -> Viewport
    /// The topmost content at a world point (N-HIT-1).
    let hitTest: @MainActor (CGPoint) -> NoteHit?
    /// An input extension claimed (true) or released (false) the input (N-INPUT-2).
    let claimChanged: @MainActor (Bool) -> Void
    /// A two-finger pan or zoom began (true) or ended (false) (Stage 2l N-TWO-4); iOS.
    let viewportGestureChanged: @MainActor (Bool) -> Void
    let content: Content

    @MainActor
    final class Coordinator {
        var installer: InputExtensionInstaller?
        var pendingContent: Content?
        var isRootViewUpdateScheduled = false
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SurfaceHostView<Content> {
        let view = SurfaceHostView(rootView: content)
        view.onPan = onPan
        view.onZoom = onZoom
        view.onViewportGesture = viewportGestureChanged
        view.onPress = onPress
        view.onDelete = onDelete
        view.onEscape = onEscape
        let host = NoteInputHost(
            view: view, overlayView: view.overlayView, viewport: viewport, hitTest: hitTest, claimChanged: claimChanged
        )
        let installer = InputExtensionInstaller(host: host)
        context.coordinator.installer = installer
        installer.update(inputExtensions)
        return view
    }

    func updateUIView(_ uiView: SurfaceHostView<Content>, context: Context) {
        uiView.onPan = onPan
        uiView.onZoom = onZoom
        uiView.onViewportGesture = viewportGestureChanged
        uiView.onPress = onPress
        uiView.onDelete = onDelete
        uiView.onEscape = onEscape
        uiView.hosting.rootView = content
        uiView.setEditing(isEditing)
        context.coordinator.installer?.update(inputExtensions)
    }

    static func dismantleUIView(_ uiView: SurfaceHostView<Content>, coordinator: Coordinator) {
        coordinator.installer?.uninstallAll()
    }
}

#endif
