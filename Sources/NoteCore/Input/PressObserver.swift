#if os(iOS)
import UIKit

/// Observes the first press without claiming it from the surface. An indirect
/// pointer can open an app hold. The existing long press owns direct touches.
final class PressObserver: UIGestureRecognizer {
    var onBegan: ((UITouch, UIEvent?) -> Void)?
    var holds = NoteHostHolds()
    static let menuSlop: CGFloat = 10

    private enum Pointer {
        case waiting(UITouch, CGPoint, Task<Void, Never>)
        case held(UITouch)
    }

    private var pointer: Pointer?

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard let touch = touches.first, (event.allTouches?.count ?? touches.count) == 1 else {
            finishPointer(cancelled: true)
            return
        }
        guard touch.type == .indirectPointer, holds.isOffered() else {
            onBegan?(touch, event)
            return
        }
        let point = touch.location(in: view)
        if event.buttonMask == .secondary {
            if holds.begin(point, false) { pointer = .held(touch) }
            return
        }
        onBegan?(touch, event)
        guard event.buttonMask == .primary, touch.tapCount == 1,
              event.modifierFlags.intersection([.shift, .command]).isEmpty else { return }
        let wait = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(NoteHold.duration))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.recognizePrimary()
        }
        pointer = .waiting(touch, point, wait)
    }

    /// Consult the live surface only after the primary button has stayed still.
    private func recognizePrimary() {
        guard case .waiting(let touch, let point, _) = pointer else { return }
        pointer = holds.begin(point, true) ? .held(touch) : nil
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        switch pointer {
        case .waiting(let touch, let start, _) where touches.contains(touch):
            let point = touch.location(in: view)
            if hypot(point.x - start.x, point.y - start.y) > Self.menuSlop {
                finishPointer(cancelled: true)
            }
        case .held(let touch) where touches.contains(touch):
            holds.update(.moved, touch.location(in: view))
        default:
            break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        finishPointer(cancelled: false)
        finishIfIdle(event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        finishPointer(cancelled: true)
        finishIfIdle(event)
    }

    override func reset() {
        finishPointer(cancelled: true)
        super.reset()
    }

    private func finishPointer(cancelled: Bool) {
        let current = pointer
        pointer = nil
        switch current {
        case .waiting(_, _, let wait): wait.cancel()
        case .held(let touch): holds.update(cancelled ? .cancelled : .ended, touch.location(in: view))
        case nil: break
        }
    }

    private func finishIfIdle(_ event: UIEvent) {
        let active = event.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled } ?? []
        if active.isEmpty { state = .failed }
    }
}
#endif
