import CoreGraphics
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// A module's input on a note's surface (N-INPUT-1, N-INPUT-2): it attaches platform
/// gesture recognizers and drawing to the surface host and can claim input while it
/// owns it (for example Apple Pencil drawing).
///
/// The surface host installs extensions on iOS and macOS.
@MainActor
public protocol NoteInputExtension: AnyObject {
    /// Called once when the surface host appears with this extension.
    func install(in host: NoteInputHost)
    /// Called when the extension is no longer given to the note, or the host goes away.
    func uninstall(from host: NoteInputHost)
}

/// A content under a world point (N-HIT-1).
public struct NoteHit {
    /// The content's ID.
    public let id: AnyHashable
    /// The content takes Pencil input itself (`noteTakesPencil`), or it is the edited
    /// content, whose live view gets input.
    public let takesPencil: Bool

    public init(id: AnyHashable, takesPencil: Bool) {
        self.id = id
        self.takesPencil = takesPencil
    }
}

/// What a note's surface offers its input extensions.
@MainActor
public final class NoteInputHost {

    #if os(iOS)
    /// The surface host: attach gesture recognizers here.
    public let view: UIView
    /// A screen-space view above the surface's contents for drawing that must not wait
    /// for SwiftUI (it takes no touches).
    public let overlayView: UIView
    #elseif os(macOS)
    /// The surface host: attach gesture recognizers here. Flipped (top-left origin).
    public let view: NSView
    /// A flipped screen-space view above the surface's contents for drawing that must not
    /// wait for SwiftUI (it takes no clicks).
    public let overlayView: NSView
    #endif

    // Replaced on every update of the surface (`refresh`): each reads the note's contents as
    // they are declared now, so an extension holding the host never reads a past declaration.
    private var viewportProvider: @MainActor () -> Viewport
    private var hitTest: @MainActor (CGPoint) -> NoteHit?
    private var claimChanged: @MainActor (Bool) -> Void
    private var claims = 0

    #if os(iOS)
    init(
        view: UIView,
        overlayView: UIView,
        viewport: @escaping @MainActor () -> Viewport,
        hitTest: @escaping @MainActor (CGPoint) -> NoteHit?,
        claimChanged: @escaping @MainActor (Bool) -> Void
    ) {
        self.view = view
        self.overlayView = overlayView
        self.viewportProvider = viewport
        self.hitTest = hitTest
        self.claimChanged = claimChanged
    }
    #elseif os(macOS)
    init(
        view: NSView,
        overlayView: NSView,
        viewport: @escaping @MainActor () -> Viewport,
        hitTest: @escaping @MainActor (CGPoint) -> NoteHit?,
        claimChanged: @escaping @MainActor (Bool) -> Void
    ) {
        self.view = view
        self.overlayView = overlayView
        self.viewportProvider = viewport
        self.hitTest = hitTest
        self.claimChanged = claimChanged
    }
    #endif

    /// Takes the surface's current readers. The hit test reads the contents through the
    /// declaration it was made with, while the content index it reads positions from always
    /// holds the latest: a reader kept from an earlier declaration reads another element's
    /// predicate, or past the end of its data, once the app's data changes (N-HIT-1).
    func refresh(
        viewport: @escaping @MainActor () -> Viewport,
        hitTest: @escaping @MainActor (CGPoint) -> NoteHit?,
        claimChanged: @escaping @MainActor (Bool) -> Void
    ) {
        self.viewportProvider = viewport
        self.hitTest = hitTest
        self.claimChanged = claimChanged
    }

    /// The live viewport now (world ↔ screen), also during a pan or zoom.
    public var viewport: Viewport { viewportProvider() }

    /// The topmost content at a world point, if any.
    public func content(at worldPoint: CGPoint) -> NoteHit? {
        hitTest(worldPoint)
    }

    /// Claims the surface's input (N-INPUT-2): the note cancels its running interaction
    /// without an edit, starts none, and keeps the viewport still until every claim is
    /// released. Claims nest.
    public func claimInput() {
        claims += 1
        if claims == 1 { claimChanged(true) }
    }

    /// Releases one claim.
    public func releaseInput() {
        guard claims > 0 else { return }
        claims -= 1
        if claims == 0 { claimChanged(false) }
    }

    /// True while some extension holds a claim.
    public var isClaimed: Bool { claims > 0 }

    /// Drops every claim (the host is going away).
    func releaseAll() {
        guard claims > 0 else { return }
        claims = 0
        claimChanged(false)
    }
}
