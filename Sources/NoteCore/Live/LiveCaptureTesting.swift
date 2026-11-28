#if os(macOS)
/// Test-only switch for the macOS mounted-view capture.
///
/// ScreenCaptureKit needs the screen-recording permission, which a test process does
/// not have. Tests set a capturer that returns a window image; production leaves it nil
/// and captures through ScreenCaptureKit.
@MainActor
enum LiveCaptureTesting {
    static var capturer: (any LiveWindowCapturing)?
}
#endif
