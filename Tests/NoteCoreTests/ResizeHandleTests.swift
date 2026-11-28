import CoreGraphics
import Testing
@testable import NoteCore

@Suite("ResizeHandle")
struct ResizeHandleTests {

    let start = CGRect(x: 10, y: 20, width: 100, height: 50)
    let rule = NoteResizeRule(minimumSize: CGSize(width: 20, height: 10), maximumSize: CGSize(width: 300, height: 200))

    @Test("Each handle keeps the opposite corner fixed", .timeLimit(.minutes(1)))
    func oppositeCornerFixed() {
        let translation = CGSize(width: 15, height: -8)
        #expect(ResizeHandle.bottomTrailing.resized(start, by: translation, rule: rule) == CGRect(x: 10, y: 20, width: 115, height: 42))
        #expect(ResizeHandle.topLeading.resized(start, by: translation, rule: rule) == CGRect(x: 25, y: 12, width: 85, height: 58))
        let topTrailing = ResizeHandle.topTrailing.resized(start, by: translation, rule: rule)
        #expect(topTrailing.minX == start.minX && topTrailing.maxY == start.maxY)
        let bottomLeading = ResizeHandle.bottomLeading.resized(start, by: translation, rule: rule)
        #expect(bottomLeading.maxX == start.maxX && bottomLeading.minY == start.minY)
    }

    @Test("Sizes are clamped to the rule; the fixed corner stays fixed when clamped", .timeLimit(.minutes(1)))
    func clamped() {
        let shrunk = ResizeHandle.topLeading.resized(start, by: CGSize(width: 500, height: 500), rule: rule)
        #expect(shrunk == CGRect(x: 90, y: 60, width: 20, height: 10))
        let grown = ResizeHandle.bottomTrailing.resized(start, by: CGSize(width: 1_000, height: 1_000), rule: rule)
        #expect(grown == CGRect(x: 10, y: 20, width: 300, height: 200))
    }

    @Test("A rule keeping the aspect ratio scales both sides by the larger change, within limits", .timeLimit(.minutes(1)))
    func aspectRatio() {
        let locked = NoteResizeRule(minimumSize: CGSize(width: 20, height: 10), maximumSize: CGSize(width: 300, height: 200), keepsAspectRatio: true)
        let grown = ResizeHandle.bottomTrailing.resized(start, by: CGSize(width: 50, height: 5), rule: locked)
        #expect(grown == CGRect(x: 10, y: 20, width: 150, height: 75))
        let shrunk = ResizeHandle.topLeading.resized(start, by: CGSize(width: 90, height: 45), rule: locked)
        #expect(shrunk.size == CGSize(width: 20, height: 10))
        #expect(shrunk.maxX == start.maxX && shrunk.maxY == start.maxY)
        let capped = ResizeHandle.bottomTrailing.resized(start, by: CGSize(width: 1_000, height: 0), rule: locked)
        #expect(capped.size == CGSize(width: 300, height: 150))
    }

    @Test("A rule's maximum is never below its minimum", .timeLimit(.minutes(1)))
    func ruleNormalizes() {
        let normalized = NoteResizeRule(minimumSize: CGSize(width: 50, height: 50), maximumSize: CGSize(width: 10, height: 10))
        #expect(normalized.maximumSize == CGSize(width: 50, height: 50))
    }
}
