#if os(iOS)
import UIKit

/// Watches presses on the note without taking part in recognition (Stage 3g G-3, G-4):
/// it reports each first touch's tap count and the modifiers held, then fails when the
/// touches end, so no other recognizer waits on it.
final class PressObserver: UIGestureRecognizer {

    var onBegan: ((UITouch, UIEvent?) -> Void)?

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        // The first touch of a press; a second finger is a viewport gesture (N-TWO).
        guard let touch = touches.first, (event.allTouches?.count ?? touches.count) == 1 else { return }
        onBegan?(touch, event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        finishIfIdle(event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        finishIfIdle(event)
    }

    private func finishIfIdle(_ event: UIEvent) {
        let active = event.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled } ?? []
        if active.isEmpty { state = .failed }
    }
}
#endif
