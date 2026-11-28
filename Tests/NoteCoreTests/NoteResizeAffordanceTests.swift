import CoreGraphics
import SwiftUI
import Testing
@testable import NoteCore

/// Stage 3h RH-4: edge handles and the point across the frame.
@Suite("Resize affordances")
struct NoteResizeAffordanceTests {

    static let start = CGRect(x: 100, y: 100, width: 80, height: 40)

    @Test("An edge changes one dimension and keeps the opposite edge; a corner changes both (RH-4)")
    func edges() {
        let move = CGSize(width: 20, height: 10)
        #expect(NoteResizeHandle.trailing.resized(Self.start, by: move, rule: NoteResizeRule()) == CGRect(x: 100, y: 100, width: 100, height: 40))
        #expect(NoteResizeHandle.leading.resized(Self.start, by: move, rule: NoteResizeRule()) == CGRect(x: 120, y: 100, width: 60, height: 40))
        #expect(NoteResizeHandle.bottom.resized(Self.start, by: move, rule: NoteResizeRule()) == CGRect(x: 100, y: 100, width: 80, height: 50))
        #expect(NoteResizeHandle.top.resized(Self.start, by: move, rule: NoteResizeRule()) == CGRect(x: 100, y: 110, width: 80, height: 30))
        #expect(NoteResizeHandle.bottomTrailing.resized(Self.start, by: move, rule: NoteResizeRule()) == CGRect(x: 100, y: 100, width: 100, height: 50))
    }

    @Test("With a kept aspect ratio an edge scales the other dimension about the opposite edge's middle; it can shrink (RH-4)")
    func aspectEdges() {
        let rule = NoteResizeRule(minimumSize: CGSize(width: 10, height: 5), keepsAspectRatio: true)
        // Width 80 → 120 (×1.5): height 40 → 60, centered on y 120.
        #expect(NoteResizeHandle.trailing.resized(Self.start, by: CGSize(width: 40, height: 0), rule: rule) == CGRect(x: 100, y: 90, width: 120, height: 60))
        // Height 40 → 20 (×0.5) from the top: width 80 → 40 about x 140, bottom edge fixed.
        #expect(NoteResizeHandle.top.resized(Self.start, by: CGSize(width: 0, height: 20), rule: rule) == CGRect(x: 120, y: 120, width: 40, height: 20))
    }

    @Test("An edge snaps only the coordinate it moves (SN-1, RH-4)")
    func snapEdges() {
        let frame = NoteResizeHandle.trailing.resized(Self.start, by: CGSize(width: 13, height: 7), rule: NoteResizeRule(), angle: 0, grid: 10)
        #expect(frame == CGRect(x: 100, y: 100, width: 90, height: 40))
    }
}
