#if os(macOS)
import AppKit
import Testing

/// Parent of every suite that hosts a `Note` in a window and synthesizes events.
///
/// Swift Testing runs suites in parallel and `.serialized` orders only the tests inside
/// one suite, so all window-hosted suites are nested here to share one exclusion: one
/// window and one stream of synthesized events at a time.
@Suite(.serialized)
@MainActor
struct WindowHostedTests {

    /// Bounding box of dark pixels inside `rect` (top-left origin, points).
    static func inkBounds(of window: NSWindow, in rect: CGRect) -> CGRect? {
        guard let view = window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / view.bounds.width
        var minX = Int.max, minY = Int.max, maxX = Int.min, maxY = Int.min
        for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
            for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.brightnessComponent < 0.5 && color.alphaComponent > 0.5 {
                    minX = min(minX, x); minY = min(minY, y); maxX = max(maxX, x); maxY = max(maxY, y)
                }
            }
        }
        guard minX <= maxX else { return nil }
        return CGRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale,
                      width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
    }

    /// Spins the main run loop until `condition` holds or `timeout` passes.
    static func waitUntil(timeout: TimeInterval = 1, in window: NSWindow, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }
}
#endif
