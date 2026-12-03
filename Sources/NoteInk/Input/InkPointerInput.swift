#if os(macOS)
import AppKit
import NoteCore
import QuartzCore
import SwiftUI

/// The AppKit side of an `InkLayer` on one surface host (O-INK-8): while the app turns on
/// `allowsPointerDrawing`, the mouse or trackpad (or a tablet pen) draws and erases.
@MainActor
final class InkPlatformInput {
    let host: NoteInputHost
    let capture: InkPointerCaptureView
    let live: InkLiveLayer

    init(layer: InkLayer, host: NoteInputHost) {
        self.host = host
        capture = InkPointerCaptureView(layer: layer, host: host)
        capture.frame = host.view.bounds
        capture.autoresizingMask = [.width, .height]
        host.view.addSubview(capture)
        let overlay = host.overlayView
        overlay.wantsLayer = true
        live = InkLiveLayer(
            in: overlay.layer, layer: layer, dimColor: NSColor.windowBackgroundColor.withAlphaComponent(0.7).cgColor,
            colorScheme: { [weak overlay] in
                overlay?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
            }
        )
    }

    func remove() {
        capture.removeFromSuperview()
        live.removeFromSuperlayer()
    }
}

extension InkLayer {
    func installPlatformInput(in host: NoteInputHost) {
        // The old surface may go away after the new one comes: its input leaves now.
        platform?.remove()
        let input = InkPlatformInput(layer: self, host: host)
        platform = input
        liveRenderer = input.live
    }

    func uninstallPlatformInput(from host: NoteInputHost) {
        // Another surface has the layer already.
        guard platform?.host === host else { return }
        platform?.remove()
        platform = nil
        liveRenderer = nil
    }
}

/// Takes presses on the surface while pointer drawing is on. The window sends a press, its
/// drags and its release to the view its hit test finds: this view answers the hit test
/// only for presses ink takes (drawing on, input set, not on a content that takes Pencil),
/// so the surface's SwiftUI gestures never see them, and every other press goes through.
final class InkPointerCaptureView: NSView {
    private weak var layer_: InkLayer?
    private weak var host: NoteInputHost?
    private var start: TimeInterval = 0
    private var drawing = false

    init(layer: InkLayer, host: NoteInputHost) {
        self.layer_ = layer
        self.host = host
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("InkPointerCaptureView is created in code only")
    }

    override var isFlipped: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let layer = layer_, layer.allowsPointerDrawing, layer.input != .none, let host,
              let superview else { return nil }
        // Scroll and magnify events that land here go up the responder chain to the surface
        // host, which pans and zooms.
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if drawing { return self }
        let world = host.viewport.screenToWorld(local)
        return host.content(at: world)?.takesPencil == true ? nil : self
    }

    override func mouseDown(with event: NSEvent) {
        guard let layer = layer_ else { return }
        start = event.timestamp
        drawing = layer.began(sample(event))
    }

    override func mouseDragged(with event: NSEvent) {
        guard drawing, let layer = layer_ else { return }
        layer.moved([sample(event)], predicted: [])
    }

    override func mouseUp(with event: NSEvent) {
        guard drawing, let layer = layer_ else { return }
        drawing = false
        layer.moved([sample(event)], predicted: [])
        layer.ended()
    }

    /// An event as a sample in the surface's points (top-left origin). Pressure and roll
    /// only from a tablet pen; a mouse has neither (I-D-2).
    private func sample(_ event: NSEvent) -> InkCapturedSample {
        let point = convert(event.locationInWindow, from: nil)
        let isTablet = event.subtype == .tabletPoint
        let sample = InkSample(
            location: point,
            timeOffset: event.timestamp - start,
            force: isTablet ? Double(event.pressure) : nil,
            roll: isTablet ? Double(event.rotation) * .pi / 180 : nil
        )
        return InkCapturedSample(sample: sample, updateIndex: nil)
    }
}
#endif
