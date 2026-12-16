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
    /// Whether the paste action is the note's now (SPEC, Paste).
    let canPaste: @MainActor () -> Bool
    /// The paste action reached the surface, with the screen point it was asked at (the
    /// long press's on iOS, else nil); returns true when the app pasted.
    let onPaste: @MainActor (CGPoint?) -> Bool
    /// A press was held (SPEC, Paste and Copy): iOS only, the Mac has no long-press menu.
    let onMenuPress: @MainActor (CGPoint) -> NoteHeldMenu?
    /// Holds on empty space (SPEC, Holding Empty Space).
    let holds: NoteHostHolds
    /// Copy, cut and duplicate (SPEC, Copy).
    let copyActions: NoteHostCopyActions
    /// True while a content is edited; when it turns false the host resigns keyboard focus
    /// held inside it, so typing cannot reach an editor SwiftUI has not removed yet.
    let isEditing: Bool
    /// Raised when the edited content's text input went away while it stays edited (Stage
    /// 3o TT-6): the host takes the keys, so Escape and Delete reach the note.
    let keysRevision: Int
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

    final class Coordinator {
        var installer: InputExtensionInstaller?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SurfaceContainerView<Content> {
        let view = SurfaceContainerView(rootView: content)
        let hosting = view.hosting
        hosting.onPan = onPan
        hosting.onZoom = onZoom
        hosting.onDelete = onDelete
        hosting.onPress = onPress
        hosting.onEscape = onEscape
        hosting.canPaste = canPaste
        hosting.onPaste = onPaste
        hosting.holds = holds
        hosting.copyActions = copyActions
        let host = NoteInputHost(
            view: view, overlayView: view.overlayView, viewport: viewport, hitTest: hitTest, claimChanged: claimChanged
        )
        let installer = InputExtensionInstaller(host: host)
        context.coordinator.installer = installer
        installer.update(inputExtensions)
        return view
    }

    func updateNSView(_ nsView: SurfaceContainerView<Content>, context: Context) {
        let hosting = nsView.hosting
        hosting.onPan = onPan
        hosting.onZoom = onZoom
        hosting.onDelete = onDelete
        hosting.onPress = onPress
        hosting.onEscape = onEscape
        hosting.canPaste = canPaste
        hosting.onPaste = onPaste
        hosting.holds = holds
        hosting.copyActions = copyActions
        hosting.rootView = content
        hosting.setEditing(isEditing)
        hosting.takeKeys(revision: keysRevision)
        context.coordinator.installer?.host.refresh(viewport: viewport, hitTest: hitTest, claimChanged: claimChanged)
        context.coordinator.installer?.update(inputExtensions)
    }

    static func dismantleNSView(_ nsView: SurfaceContainerView<Content>, coordinator: Coordinator) {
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
    /// Whether the paste action is the note's now (SPEC, Paste).
    let canPaste: @MainActor () -> Bool
    /// The paste action reached the surface, with the screen point it was asked at (the
    /// long press's on iOS, else nil); returns true when the app pasted.
    let onPaste: @MainActor (CGPoint?) -> Bool
    /// A press was held (iOS, SPEC, Paste and Copy): the menu it opens on release, if any.
    let onMenuPress: @MainActor (CGPoint) -> NoteHeldMenu?
    /// Holds on empty space (SPEC, Holding Empty Space).
    let holds: NoteHostHolds
    /// Copy, cut and duplicate (SPEC, Copy).
    let copyActions: NoteHostCopyActions
    /// True while a content is edited; when it turns false the host ends text editing
    /// inside it.
    let isEditing: Bool
    /// Raised when the edited content's text input went away while it stays edited (Stage
    /// 3o TT-6): the host takes the keys, so Escape and Delete reach the note.
    let keysRevision: Int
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

    final class Coordinator {
        var installer: InputExtensionInstaller?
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
        view.canPaste = canPaste
        view.onPaste = onPaste
        view.onMenuPress = onMenuPress
        view.holds = holds
        view.copyActions = copyActions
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
        uiView.canPaste = canPaste
        uiView.onPaste = onPaste
        uiView.onMenuPress = onMenuPress
        uiView.holds = holds
        uiView.copyActions = copyActions
        uiView.hosting.rootView = content
        uiView.setEditing(isEditing)
        uiView.takeKeys(revision: keysRevision)
        context.coordinator.installer?.host.refresh(viewport: viewport, hitTest: hitTest, claimChanged: claimChanged)
        context.coordinator.installer?.update(inputExtensions)
    }

    static func dismantleUIView(_ uiView: SurfaceHostView<Content>, coordinator: Coordinator) {
        coordinator.installer?.uninstallAll()
    }
}

#endif
