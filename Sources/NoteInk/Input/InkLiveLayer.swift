#if os(iOS) || os(macOS)
import NoteCore
import QuartzCore
import SwiftUI

/// The live layer (I-R-4): Core Animation shape layers in the surface's screen overlay.
/// Samples are drawn at once (`render`); estimated updates mark it (`setNeedsRender`) and
/// are drawn together when the same main-thread turn's transaction commits, in the frame
/// each would have been drawn in. Never through SwiftUI.
@MainActor
final class InkLiveLayer: NSObject, InkLiveRendering, CALayerDelegate {
    /// What a stroke's shape shows, to leave an unchanged stroke alone.
    private struct Drawn: Equatable {
        var samples: [InkSample]
        var kind: InkKind
        var width: Double
        var viewport: Viewport
    }

    private let container = CALayer()
    private var needsRender = false
    private var shapes: [UUID: CAShapeLayer] = [:]
    private var drawn: [UUID: Drawn] = [:]
    private let dimmed = CAShapeLayer()
    private let colorScheme: () -> ColorScheme
    private weak var layer: InkLayer?
    /// How often the layer drew, and how many stroke outlines it built (for tests).
    private(set) var renderCount = 0
    private(set) var outlineCount = 0

    init(in superlayer: CALayer?, layer: InkLayer, dimColor: CGColor, colorScheme: @escaping () -> ColorScheme) {
        self.layer = layer
        self.colorScheme = colorScheme
        super.init()
        container.frame = superlayer?.bounds ?? .zero
        superlayer?.addSublayer(container)
        dimmed.fillColor = dimColor
        container.addSublayer(dimmed)
        container.delegate = self
    }

    func removeFromSuperlayer() {
        container.delegate = nil
        container.removeFromSuperlayer()
    }

    /// Strokes the live layer draws now (for tests).
    var shownIDs: Set<UUID> { Set(shapes.keys) }

    /// The path a stroke is drawn with (for tests).
    func path(of id: UUID) -> CGPath? { shapes[id]?.path }

    func setNeedsRender() {
        guard !needsRender else { return }
        needsRender = true
        container.setNeedsLayout()
        // A layer that is not laid out (its window is not shown) is drawn in the next turn.
        Task { @MainActor [weak self] in self?.renderIfNeeded() }
    }

    private func renderIfNeeded() {
        if needsRender { render() }
    }

    /// Core Animation lays the container out when the main thread's transaction commits.
    nonisolated func layoutSublayers(of layer: CALayer) {
        MainActor.assumeIsolated { renderIfNeeded() }
    }

    func render() {
        needsRender = false
        guard let content = layer?.liveContent else { return }
        renderCount += 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let bounds = container.superlayer?.bounds, container.frame != bounds { container.frame = bounds }
        let viewport = content.viewport
        var transform = CGAffineTransform(translationX: viewport.offset.x, y: viewport.offset.y)
        transform = transform.scaledBy(x: viewport.zoom, y: viewport.zoom)
        let scheme = colorScheme()
        var keep = Set<UUID>()
        for stroke in content.strokes {
            keep.insert(stroke.id)
            let shape = shapes[stroke.id] ?? {
                let layer = CAShapeLayer()
                layer.fillRule = .nonZero
                container.insertSublayer(layer, below: dimmed)
                shapes[stroke.id] = layer
                return layer
            }()
            let next = Drawn(samples: stroke.samples, kind: stroke.kind, width: stroke.width, viewport: viewport)
            if drawn[stroke.id] != next {
                drawn[stroke.id] = next
                outlineCount += 1
                shape.path = InkOutline.path(samples: stroke.samples, kind: stroke.kind, width: stroke.width).applying(transform).cgPath
            }
            shape.fillColor = stroke.color.cgColor(in: scheme)
        }
        for (id, shape) in shapes where !keep.contains(id) {
            shape.removeFromSuperlayer()
            shapes[id] = nil
            drawn[id] = nil
        }
        if content.dimmed.isEmpty {
            if dimmed.path != nil { dimmed.path = nil }
        } else {
            var path = Path()
            for marked in content.dimmed { path.addPath(marked) }
            dimmed.path = path.applying(transform).cgPath
        }
        CATransaction.commit()
    }
}

#endif
