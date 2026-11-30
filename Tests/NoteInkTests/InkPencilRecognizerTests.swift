#if os(iOS)
import Testing
import UIKit
@testable import NoteInk
@testable import NoteCore

/// Arbitration of the iOS Pencil recognizer with the surface's gestures (I-IN-1).
@Suite("Ink Pencil recognizer (iOS)")
@MainActor
struct InkPencilRecognizerTests {

    /// A surface host as `SurfaceHostView` builds it: the SwiftUI hosting view inside it.
    static func install(_ ink: InkLayer = InkLayer()) -> (ink: InkLayer, host: UIView, hosting: UIView, recognizer: InkPencilGestureRecognizer) {
        let hostView = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let hosting = UIView(frame: hostView.bounds)
        hostView.addSubview(hosting)
        let overlay = UIView(frame: hostView.bounds)
        hostView.addSubview(overlay)
        let host = NoteInputHost(view: hostView, overlayView: overlay, viewport: { Viewport() }, hitTest: { _ in nil }, claimChanged: { _ in })
        ink.install(in: host)
        guard let recognizer = ink.platform?.recognizer else { preconditionFailure("the layer installed no recognizer") }
        return (ink, hostView, hosting, recognizer)
    }

    @Test("The hosting view's recognizers wait for the Pencil recognizer; the host's own and unrelated ones do not")
    func swiftUIWaits() {
        let (_, host, hosting, recognizer) = Self.install()
        // SwiftUI's responder recognizer sits on the hosting view and begins with the touch;
        // without the failure requirement it prevents the Pencil recognizer.
        let swiftUI = UIGestureRecognizer()
        hosting.addGestureRecognizer(swiftUI)
        #expect(recognizer.shouldBeRequiredToFail(by: swiftUI))

        let pan = UIPanGestureRecognizer()
        host.addGestureRecognizer(pan)
        #expect(!recognizer.shouldBeRequiredToFail(by: pan), "two-finger pan and pinch on the host are not delayed")

        let elsewhere = UIGestureRecognizer()
        UIView().addGestureRecognizer(elsewhere)
        #expect(!recognizer.shouldBeRequiredToFail(by: elsewhere))
        #expect(!recognizer.shouldBeRequiredToFail(by: recognizer))
    }

    @Test("Finger drawing allowed before the layer is installed takes finger touches from the start")
    func fingerDrawingBeforeInstall() {
        let ink = InkLayer()
        ink.allowsFingerDrawing = true
        let (_, _, _, recognizer) = Self.install(ink)
        #expect(recognizer.allowedTouchTypes.contains(NSNumber(value: UITouch.TouchType.direct.rawValue)))
        #expect(recognizer.allowedTouchTypes.contains(NSNumber(value: UITouch.TouchType.pencil.rawValue)))
        #expect(Self.install().recognizer.allowedTouchTypes == [NSNumber(value: UITouch.TouchType.pencil.rawValue)], "Pencil only by default")
    }

    @Test("Turning finger drawing on lets the recognizer see finger touches at once")
    func fingerDrawingApplies() {
        let (ink, _, _, recognizer) = Self.install()
        let direct = NSNumber(value: UITouch.TouchType.direct.rawValue)
        let pencil = NSNumber(value: UITouch.TouchType.pencil.rawValue)
        #expect(recognizer.allowedTouchTypes == [pencil])
        ink.allowsFingerDrawing = true
        #expect(recognizer.allowedTouchTypes.contains(direct), "not only on the next reset, which a recognizer seeing no touches never reaches")
        ink.allowsFingerDrawing = false
        #expect(recognizer.allowedTouchTypes == [pencil])
    }
}
#endif
