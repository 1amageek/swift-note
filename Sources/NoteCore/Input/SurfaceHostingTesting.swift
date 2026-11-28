#if os(macOS)
/// Test-only switches for the macOS surface host.
///
/// Synthesized clicks in a test process go to a window that is not key, and AppKit
/// consumes the first click on such a window unless the view accepts first mouse.
/// Production keeps AppKit's default: the first click on an inactive window only
/// activates it.
@MainActor
enum SurfaceHostingTesting {
    static var acceptsFirstMouse = false
}
#endif
