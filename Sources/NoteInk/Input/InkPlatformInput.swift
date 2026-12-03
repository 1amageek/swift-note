#if os(iOS)
import NoteCore
import QuartzCore
import SwiftUI
import UIKit

// The iOS Pencil adapter (recognizer, live layer, Pencil interaction, hover) was checked
// on an iPad with Apple Pencil (2026-11-28/29, by the user): drawing, widths, erasers,
// two fingers alongside Ink, palm rejection, Pencil-taking contents, estimated updates,
// double tap / squeeze and hover (Ink SPEC AC-I-1, AC-I-2, AC-I-4).

/// The UIKit side of an `InkLayer` on one surface host.
@MainActor
final class InkPlatformInput {
    let host: NoteInputHost
    let recognizer: InkPencilGestureRecognizer
    let live: InkLiveLayer
    let pencilInteraction: UIPencilInteraction
    let hover: UIHoverGestureRecognizer
    let pencilDelegate: InkPencilInteractionDelegate

    init(layer: InkLayer, host: NoteInputHost) {
        self.host = host
        recognizer = InkPencilGestureRecognizer(layer: layer)
        let overlay = host.overlayView
        live = InkLiveLayer(
            in: overlay.layer, layer: layer, dimColor: UIColor.systemBackground.withAlphaComponent(0.7).cgColor,
            colorScheme: { [weak overlay] in overlay?.traitCollection.userInterfaceStyle == .dark ? .dark : .light }
        )
        pencilDelegate = InkPencilInteractionDelegate(layer: layer, host: host)
        pencilInteraction = UIPencilInteraction(delegate: pencilDelegate)
        hover = UIHoverGestureRecognizer(target: pencilDelegate, action: #selector(InkPencilInteractionDelegate.hovered(_:)))
        hover.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        host.view.addGestureRecognizer(recognizer)
        host.view.addGestureRecognizer(hover)
        host.view.addInteraction(pencilInteraction)
    }

    func remove() {
        host.view.removeGestureRecognizer(recognizer)
        host.view.removeGestureRecognizer(hover)
        host.view.removeInteraction(pencilInteraction)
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

/// Takes Pencil touches (and finger touches when the layer allows finger drawing) on the
/// surface host (I-IN-1). It begins at once, so the touch never reaches the surface's
/// SwiftUI gestures (`delaysTouchesBegan`), or fails at once when ink does not take it
/// (a content takes Pencil), and the delayed touch then goes to the surface.
final class InkPencilGestureRecognizer: UIGestureRecognizer {
    private weak var layer: InkLayer?
    private var touch: UITouch?
    /// The stroke's touch ended or was cancelled and the layer was told.
    private var finished = false
    private var start: TimeInterval = 0

    init(layer: InkLayer) {
        self.layer = layer
        super.init(target: nil, action: nil)
        delaysTouchesBegan = true
        cancelsTouchesInView = true
        requiresExclusiveTouchType = true
        // The layer may allow finger drawing before it is installed.
        updateAllowedTouchTypes()
    }

    func updateAllowedTouchTypes() {
        var types = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        if layer?.allowsFingerDrawing == true { types.append(NSNumber(value: UITouch.TouchType.direct.rawValue)) }
        allowedTouchTypes = types
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let layer, let view, touch == nil, let first = touches.first, touches.count == 1 else {
            // A second finger while finger drawing: it is a pan or a pinch.
            if touch != nil, touch?.type == .direct {
                layer?.cancelled()
                finished = true
                state = .cancelled
            } else if touch == nil {
                state = .failed
            }
            return
        }
        start = first.timestamp
        guard layer.began(sample(first, in: view)) else {
            state = .failed
            return
        }
        touch = first
        finished = false
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let layer, let view, let touch, touches.contains(touch) else { return }
        // Coalesced touches carry every sample since the last event (I-IN-2); read now,
        // they are not kept after the event.
        let coalesced = event.coalescedTouches(for: touch) ?? [touch]
        let predicted = event.predictedTouches(for: touch) ?? []
        layer.moved(coalesced.map { sample($0, in: view) }, predicted: predicted.map { sample($0, in: view, predicted: true) })
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let layer, let view, let touch, touches.contains(touch) else { return }
        let coalesced = event.coalescedTouches(for: touch) ?? [touch]
        layer.moved(coalesced.map { sample($0, in: view) }, predicted: [])
        layer.ended()
        finished = true
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch, touches.contains(touch) else { return }
        layer?.cancelled()
        finished = true
        state = .cancelled
    }

    override func touchesEstimatedPropertiesUpdated(_ touches: Set<UITouch>) {
        guard let layer, let view else { return }
        for updated in touches {
            guard let index = updated.estimationUpdateIndex?.intValue else { continue }
            let final = updated.estimatedPropertiesExpectingUpdates.isEmpty
            layer.updated(index, with: sample(updated, in: view), final: final)
        }
    }

    /// The surface's SwiftUI gestures (the hosting view's recognizers) wait for this one,
    /// which decides at its first touch: otherwise SwiftUI's responder recognizer, which
    /// begins as the touch begins, prevents it and the stroke ends after its first sample.
    override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool {
        guard let view, let otherView = other.view, other !== self else { return false }
        return otherView !== view && otherView.isDescendant(of: view)
    }

    override func reset() {
        // Reset without the touch ending (UIKit failed or cancelled the recognizer): the
        // stroke is cancelled, so the surface's input claim is released (N-INPUT-2).
        if touch != nil, !finished { layer?.cancelled() }
        touch = nil
        finished = false
        updateAllowedTouchTypes()
    }

    /// A touch as a sample in the surface's screen points (I-D-2): force normalized by
    /// the maximum, angles only for Pencil, roll only where the Pencil reports it.
    private func sample(_ touch: UITouch, in view: UIView, predicted: Bool = false) -> InkCapturedSample {
        let isPencil = touch.type == .pencil
        let force: Double? = touch.maximumPossibleForce > 0 ? Double(touch.force / touch.maximumPossibleForce) : nil
        let roll: Double? = isPencil && touch.rollAngle != 0 ? Double(touch.rollAngle) : nil
        let sample = InkSample(
            location: touch.preciseLocation(in: view),
            timeOffset: touch.timestamp - start,
            force: force,
            altitude: isPencil ? Double(touch.altitudeAngle) : nil,
            azimuth: isPencil ? touch.azimuthUnitVector(in: view) : nil,
            roll: roll
        )
        let expects = !predicted && !touch.estimatedPropertiesExpectingUpdates.isEmpty
        return InkCapturedSample(sample: sample, updateIndex: expects ? touch.estimationUpdateIndex?.intValue : nil)
    }
}

/// Pencil double tap, squeeze and hover (I-IN-10), reported to the app.
@MainActor
final class InkPencilInteractionDelegate: NSObject, UIPencilInteractionDelegate {
    private weak var layer: InkLayer?
    private weak var host: NoteInputHost?

    init(layer: InkLayer, host: NoteInputHost) {
        self.layer = layer
        self.host = host
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        report(.tap, preference: UIPencilInteraction.preferredTapAction, hover: tap.hoverPose?.location)
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        guard squeeze.phase == .ended else { return }
        report(.squeeze, preference: UIPencilInteraction.preferredSqueezeAction, hover: squeeze.hoverPose?.location)
    }

    private func report(_ gesture: InkPencilAction.Gesture, preference: UIPencilPreferredAction, hover: CGPoint?) {
        guard let layer, let host else { return }
        let world = hover.map { host.viewport.screenToWorld($0) }
        layer.onPencilAction?(InkPencilAction(gesture: gesture, preference: Self.preference(preference), hoverLocation: world))
    }

    @objc func hovered(_ recognizer: UIHoverGestureRecognizer) {
        guard let layer, let host else { return }
        switch recognizer.state {
        case .began, .changed:
            let location = host.viewport.screenToWorld(recognizer.location(in: recognizer.view))
            layer.onHover?(InkHover(location: location, zOffset: Double(recognizer.zOffset)))
        default:
            layer.onHover?(nil)
        }
    }

    private static func preference(_ action: UIPencilPreferredAction) -> InkPencilAction.Preference {
        switch action {
        case .ignore: .ignore
        case .switchEraser: .switchEraser
        case .switchPrevious: .switchPrevious
        case .showColorPalette: .showColorPalette
        case .showInkAttributes: .showInkAttributes
        case .showContextualPalette: .showContextualPalette
        case .runSystemShortcut: .runSystemShortcut
        @unknown default: .other
        }
    }
}
#endif
