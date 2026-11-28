import CoreGraphics
import SwiftUI
import Testing
@testable import NoteCore

/// Auto-resize decisions of `SurfaceState.reportFit` (F-1, F-2 and the rules of
/// Stage 2d).
@Suite("Fit")
@MainActor
struct FitTests {

    static func makeState(frames: [String: CGRect]) -> (SurfaceState<String>, () -> [NoteEdit<String>]) {
        let state = SurfaceState<String>()
        var edits: [NoteEdit<String>] = []
        state.frameOf = { frames[$0] }
        state.editHandler = { edits.append($0) }
        return (state, { edits })
    }

    @Test("A different size emits one auto-resize keeping the origin", .timeLimit(.minutes(1)))
    func emits() {
        let (state, edits) = Self.makeState(frames: ["t": CGRect(x: 10, y: 20, width: 100, height: 20)])
        state.reportFit(id: "t", size: CGSize(width: 100, height: 64))
        #expect(edits() == [.autoResize(NoteFrameChange(
            id: "t", before: CGRect(x: 10, y: 20, width: 100, height: 20), after: CGRect(x: 10, y: 20, width: 100, height: 64)
        ))])
    }

    @Test("The current size, within tolerance, emits nothing (F-2)", .timeLimit(.minutes(1)))
    func unchanged() {
        let (state, edits) = Self.makeState(frames: ["t": CGRect(x: 0, y: 0, width: 100, height: 20)])
        state.reportFit(id: "t", size: CGSize(width: 100.3, height: 19.8))
        #expect(edits().isEmpty)
    }

    @Test("A dimension within tolerance keeps the frame's value while the other changes", .timeLimit(.minutes(1)))
    func perDimensionTolerance() {
        // The editor of a zoomed note measures its width with layout rounding (280.28 for
        // 280); growing the height must not carry that error into the frame.
        let (state, edits) = Self.makeState(frames: ["t": CGRect(x: 0, y: 0, width: 280, height: 20)])
        state.reportFit(id: "t", size: CGSize(width: 280.28, height: 40))
        #expect(edits() == [.autoResize(NoteFrameChange(
            id: "t", before: CGRect(x: 0, y: 0, width: 280, height: 20), after: CGRect(x: 0, y: 0, width: 280, height: 40)
        ))])
    }

    @Test("After an applied request, a frame the app changes elsewhere is asked back", .timeLimit(.minutes(1)))
    func askedBackAfterAppChange() {
        var frames = ["t": CGRect(x: 0, y: 0, width: 10, height: 10)]
        let state = SurfaceState<String>()
        var edits: [NoteEdit<String>] = []
        state.frameOf = { frames[$0] }
        state.editHandler = { edits.append($0) }
        state.reportFit(id: "t", size: CGSize(width: 270, height: 78))
        frames["t"] = CGRect(x: 0, y: 0, width: 270, height: 78)   // applied
        frames["t"] = CGRect(x: 0, y: 0, width: 330, height: 118)  // a resize applied to the frame only
        state.reportFit(id: "t", size: CGSize(width: 270, height: 78))
        #expect(edits.count == 2)
        #expect(edits.last == .autoResize(NoteFrameChange(
            id: "t", before: CGRect(x: 0, y: 0, width: 330, height: 118), after: CGRect(x: 0, y: 0, width: 270, height: 78)
        )))
    }

    @Test("A declined request is not repeated until something changes", .timeLimit(.minutes(1)))
    func dedupe() {
        var frames = ["t": CGRect(x: 0, y: 0, width: 100, height: 20)]
        let state = SurfaceState<String>()
        var edits: [NoteEdit<String>] = []
        state.frameOf = { frames[$0] }
        state.editHandler = { edits.append($0) }
        state.reportFit(id: "t", size: CGSize(width: 100, height: 40))
        state.reportFit(id: "t", size: CGSize(width: 100, height: 40))
        #expect(edits.count == 1)
        // The app moved the content: the same need is asked again for the new frame.
        frames["t"] = CGRect(x: 50, y: 0, width: 100, height: 20)
        state.reportFit(id: "t", size: CGSize(width: 100, height: 40))
        #expect(edits.count == 2)
    }

    @Test("Absent contents and invalid sizes emit nothing", .timeLimit(.minutes(1)))
    func invalid() {
        let (state, edits) = Self.makeState(frames: ["t": CGRect(x: 0, y: 0, width: 100, height: 20)])
        state.reportFit(id: "missing", size: CGSize(width: 10, height: 10))
        state.reportFit(id: "t", size: CGSize(width: 0, height: 10))
        state.reportFit(id: "t", size: CGSize(width: CGFloat.nan, height: 10))
        #expect(edits().isEmpty)
    }

    @Test("No auto-resize for a content being dragged (F-1)", .timeLimit(.minutes(1)))
    func notDuringDrag() {
        let frame = CGRect(x: 0, y: 0, width: 100, height: 20)
        let (state, edits) = Self.makeState(frames: ["t": frame])
        state.pressContent("t", additive: false, at: .zero) { ids in ids.contains("t") ? [("t", frame)] : [] }
        state.reportFit(id: "t", size: CGSize(width: 100, height: 60))
        #expect(edits().isEmpty)
        state.releasePointer(isPresent: { _ in true })
        state.reportFit(id: "t", size: CGSize(width: 100, height: 60))
        #expect(edits().count == 1)
    }

    @Test("A fitting box's font scale is the width ratio inside the insets, the same scale its preview draws at (T-R4)", .timeLimit(.minutes(1)))
    func fontScaleWithInsets() {
        let insets = EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14)
        // Text 100 × 20 in a box of 128 × 48, dragged to 256 × 96.
        let factor = NoteTextBox.fontScale(resizing: CGSize(width: 128, height: 48), to: CGSize(width: 256, height: 96), insets: insets)
        #expect(abs(factor - 2.28) < 1e-9)
        let style = NoteTextStyle(font: .body, color: nil, alignment: .leading, insets: insets, prompt: "", sizing: .fitSize)
        #expect(abs(style.previewScale(used: CGSize(width: 100, height: 20), boxWidth: 256) - factor) < 1e-9, "the preview shows what the commit gives")
        // After the commit the text is 228 wide: the box fits it at the dragged width.
        #expect(style.fitSize(used: CGSize(width: 100 * factor, height: 20 * factor), boxWidth: 256).map { abs($0.width - 256) < 1e-9 } == true)
        #expect(NoteTextBox.fontScale(resizing: CGSize(width: 200, height: 40), to: CGSize(width: 300, height: 60)) == 1.5)
        #expect(NoteTextBox.fontScale(resizing: CGSize(width: 20, height: 40), to: CGSize(width: 300, height: 60), insets: insets) == 1, "no room inside the insets")
        #expect(style.previewScale(used: CGSize(width: 100, height: 20), boxWidth: 128.3) == 1, "within rounding the text is drawn as laid out")
    }
}
