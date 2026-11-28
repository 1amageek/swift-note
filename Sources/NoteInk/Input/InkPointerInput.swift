#if os(macOS)
import AppKit
import NoteCore
import QuartzCore
import SwiftUI

/// The AppKit side of an `InkLayer` on one surface host (O-INK-8): while the app turns on
/// `allowsPointerDrawing`, the mouse or trackpad (or a tablet pen) draws and erases.
@MainActor
final class InkPlatformInput {
    let capture: InkPointerCaptureView
    let live: InkLiveLayer

    init(layer: InkLayer, host: NoteInputHost) {
        capture = InkPointerCaptureView(layer: layer, host: host)
        capture.frame = host.view.bounds
        capture.autoresizingMask = [.width, .height]
        host.view.addSubview(capture)
        live = InkLiveLayer(view: host.overlayView)
    }

    func remove(from host: NoteInputHost) {
        capture.removeFromSuperview()
        live.removeFromSuperlayer()
    }
}

extension InkLayer {
    func installPlatformInput(in host: NoteInputHost) {
        let input = InkPlatformInput(layer: self, host: host)
        platform = input
        liveRenderer = input.live
    }

    func uninstallPlatformInput(from host: NoteInputHost) {
        platform?.remove(from: host)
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

/// The live layer (I-R-4) on macOS: Core Animation shape layers in the surface's overlay.
@MainActor
final class InkLiveLayer: InkLiveRendering {
    private let container = CALayer()
    private var shapes: [UUID: CAShapeLayer] = [:]
    private let dimmed = CAShapeLayer()
    private weak var view: NSView?

    init(view: NSView) {
        self.view = view
        view.wantsLayer = true
        container.frame = view.bounds
        container.isGeometryFlipped = false
        view.layer?.addSublayer(container)
        dimmed.fillColor = NSColor.windowBackgroundColor.withAlphaComponent(0.7).cgColor
        container.addSublayer(dimmed)
    }

    func removeFromSuperlayer() {
        container.removeFromSuperlayer()
    }

    /// Strokes the live layer draws now (for tests).
    var shownIDs: Set<UUID> { Set(shapes.keys) }

    func render(
        live: [(id: UUID, samples: [InkSample], kind: InkKind, color: InkColor, width: Double)],
        dimmed marked: [Path],
        viewport: Viewport
    ) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.frame = view?.bounds ?? container.frame
        var transform = CGAffineTransform(translationX: viewport.offset.x, y: viewport.offset.y)
        transform = transform.scaledBy(x: viewport.zoom, y: viewport.zoom)
        let scheme: ColorScheme = view?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
        var keep = Set<UUID>()
        for stroke in live {
            keep.insert(stroke.id)
            let shape = shapes[stroke.id] ?? {
                let layer = CAShapeLayer()
                container.insertSublayer(layer, below: dimmed)
                shapes[stroke.id] = layer
                return layer
            }()
            shape.path = InkOutline.path(samples: stroke.samples, kind: stroke.kind, width: stroke.width).applying(transform).cgPath
            shape.fillColor = stroke.color.cgColor(in: scheme)
            shape.fillRule = .nonZero
        }
        for (id, shape) in shapes where !keep.contains(id) {
            shape.removeFromSuperlayer()
            shapes[id] = nil
        }
        var dimPath = Path()
        for path in marked { dimPath.addPath(path) }
        dimmed.path = dimPath.applying(transform).cgPath
        CATransaction.commit()
    }
}
#endif
