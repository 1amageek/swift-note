import CoreGraphics
import Testing
@testable import NoteCore

@Suite("Residency")
@MainActor
struct ResidencyTests {

    /// A row of 10x10 contents every 20 points along x, IDs equal to positions.
    static func row(_ count: Int) -> (ids: [Int], frames: [CGRect]) {
        let frames = (0..<count).map { CGRect(x: CGFloat($0) * 20, y: 0, width: 10, height: 10) }
        return (Array(0..<count), frames)
    }

    static func band(_ frames: [CGRect], _ rect: CGRect) -> [Int] {
        frames.indices.filter { frames[$0].intersects(rect) }
    }

    /// Runs one pass with visible, enter and leave rectangles derived from `visible`.
    static func pass(
        _ residency: Residency<Int>,
        _ row: (ids: [Int], frames: [CGRect]),
        visible: CGRect,
        enter: CGFloat = 40,
        leave: CGFloat = 100,
        admissions: Int
    ) -> [Int] {
        let enterRect = visible.insetBy(dx: -enter, dy: -enter)
        let leaveRect = visible.insetBy(dx: -leave, dy: -leave)
        return residency.update(
            ids: row.ids,
            frames: row.frames,
            leaveBand: band(row.frames, leaveRect),
            enterRect: enterRect,
            visibleRect: visible,
            admissions: admissions
        )
    }

    @Test("Admission is bounded per pass and visible contents come first, nearest first (I-3)", .timeLimit(.minutes(1)))
    func boundedAdmission() {
        let row = Self.row(100)
        let residency = Residency<Int>()
        let visible = CGRect(x: 200, y: -5, width: 100, height: 20)  // contents 10...14
        let visiblePositions = Self.pass(residency, row, visible: visible, admissions: 3)
        #expect(visiblePositions == [10, 11, 12, 13, 14])
        #expect(residency.ready.count == 3)
        // Nearest to the visible center (x = 250) first: 12 (center 245), 13 (265), 11 (225).
        #expect(Set(residency.ready) == [12, 13, 11])
        #expect(residency.pendingCount == residency.resident.count - 3)
    }

    @Test("Pending admissions drain to zero and then stop (I-4)", .timeLimit(.minutes(1)))
    func drains() {
        let row = Self.row(100)
        let residency = Residency<Int>()
        let visible = CGRect(x: 200, y: -5, width: 100, height: 20)
        var passes = 0
        repeat {
            _ = Self.pass(residency, row, visible: visible, admissions: 4)
            passes += 1
        } while residency.pendingCount > 0 && passes < 100
        #expect(residency.pendingCount == 0)
        #expect(residency.readySet == residency.resident)
        let generation = residency.generation
        _ = Self.pass(residency, row, visible: visible, admissions: 4)
        #expect(residency.pendingCount == 0)
        #expect(residency.ready.count == residency.resident.count)
        #expect(residency.generation == generation + 1)
    }

    @Test("Hysteresis: contents stay resident until they leave the leave band (I-2)", .timeLimit(.minutes(1)))
    func hysteresis() {
        let row = Self.row(100)
        let residency = Residency<Int>()
        _ = Self.pass(residency, row, visible: CGRect(x: 200, y: -5, width: 100, height: 20), admissions: 100)
        // Enter band covers x 160..340: contents 8...16 resident.
        #expect(residency.resident == Set(8...16))

        // Move right by 60: contents 8...10 are outside the new enter band but inside the leave band.
        _ = Self.pass(residency, row, visible: CGRect(x: 260, y: -5, width: 100, height: 20), admissions: 100)
        #expect(residency.resident.isSuperset(of: [8, 9, 10]))

        // Move far right: earlier contents leave and their symbols are dropped.
        _ = Self.pass(residency, row, visible: CGRect(x: 1_200, y: -5, width: 100, height: 20), admissions: 100)
        #expect(residency.resident.isDisjoint(with: Set(8...16)))
        #expect(residency.readySet.isSubset(of: residency.resident))
        #expect(Set(residency.ready) == residency.readySet)
    }

    @Test("Ready order is stable across passes", .timeLimit(.minutes(1)))
    func stableOrder() {
        let row = Self.row(100)
        let residency = Residency<Int>()
        let visible = CGRect(x: 200, y: -5, width: 100, height: 20)
        _ = Self.pass(residency, row, visible: visible, admissions: 2)
        let first = residency.ready
        _ = Self.pass(residency, row, visible: visible, admissions: 2)
        #expect(Array(residency.ready.prefix(first.count)) == first)
    }

    @Test("Contents removed from the data leave the ready list", .timeLimit(.minutes(1)))
    func removal() {
        var row = Self.row(30)
        let residency = Residency<Int>()
        let visible = CGRect(x: 0, y: -5, width: 400, height: 20)
        _ = Self.pass(residency, row, visible: visible, admissions: 100)
        #expect(residency.readySet.contains(5))
        row.ids.remove(at: 5)
        row.frames.remove(at: 5)
        _ = Self.pass(residency, row, visible: visible, admissions: 100)
        #expect(!residency.readySet.contains(5))
        #expect(!residency.ready.contains(5))
    }
}
