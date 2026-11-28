#if os(macOS)
import CoreGraphics

@MainActor
protocol LiveWindowCapturing: AnyObject {
    func capture(windowID: CGWindowID) async throws -> CGImage
}
#endif
