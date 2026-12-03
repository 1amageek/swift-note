import CoreGraphics
import Testing
@testable import NoteCore

@Suite("ChunkPlan")
struct ChunkPlanTests {

    static let frames = (0..<10).map { CGRect(x: CGFloat($0) * 10, y: 0, width: 5, height: 5) }

    @Test("Chunks group positions by data order and draw back to front", .timeLimit(.minutes(1)))
    func grouping() {
        let plan = ChunkPlan(positions: [7, 1, 3, 2, 9], frames: Self.frames, contentsPerChunk: 4)
        #expect(plan.chunks.map(\.key) == [0, 1, 2])
        #expect(plan.chunks.map(\.positions) == [[1, 2, 3], [7], [9]])
        // Flattened drawing order equals ascending data order.
        #expect(plan.chunks.flatMap(\.positions) == [1, 2, 3, 7, 9])
    }

    @Test("Chunk bounds are the union of their content frames", .timeLimit(.minutes(1)))
    func bounds() {
        let plan = ChunkPlan(positions: [1, 3], frames: Self.frames, contentsPerChunk: 4)
        #expect(plan.chunks.count == 1)
        #expect(plan.chunks[0].bounds == CGRect(x: 10, y: 0, width: 25, height: 5))
    }

    @Test("Admitting one content changes only its own chunk", .timeLimit(.minutes(1)))
    func locality() {
        let before = ChunkPlan(positions: [0, 1, 4, 5, 8], frames: Self.frames, contentsPerChunk: 4)
        let after = ChunkPlan(positions: [0, 1, 4, 5, 6, 8], frames: Self.frames, contentsPerChunk: 4)
        #expect(before.chunks[0] == after.chunks[0])
        #expect(before.chunks[2] == after.chunks[2])
        #expect(before.chunks[1] != after.chunks[1])
    }

    @Test("Contents behind the connectors have chunks of their own, first, each kind in data order (Z-1)", .timeLimit(.minutes(1)))
    func behindConnectors() {
        let behind: Set<Int> = [2, 7, 9]
        let plan = ChunkPlan(
            positions: [7, 1, 3, 2, 9], frames: Self.frames, sourceIndices: nil, dataOffsets: nil, contentsPerChunk: 4,
            isBehindConnectors: behind.contains
        )
        #expect(plan.chunks.map(\.positions) == [[2], [7], [9], [1, 3]])
        #expect(plan.chunks.map(\.isBehindConnectors) == [true, true, true, false])
        #expect(Set(plan.chunks.map(\.key)).count == 4, "the two chunks of offsets 0..<4 are told apart")
        #expect(plan.chunks.allSatisfy { $0.key >= 0 }, "never an interaction tag")
        // Declaring one content changes no other chunk's key.
        let undeclared = ChunkPlan(positions: [1, 3, 5], frames: Self.frames, contentsPerChunk: 4)
        #expect(plan.chunks.last?.key == undeclared.chunks.first?.key)
        // None declared: the plan without the rule.
        let none = ChunkPlan(
            positions: [1, 3, 5], frames: Self.frames, sourceIndices: nil, dataOffsets: nil, contentsPerChunk: 4,
            isBehindConnectors: { _ in false }
        )
        #expect(none == undeclared)
    }

    @Test("No positions produce no chunks", .timeLimit(.minutes(1)))
    func empty() {
        #expect(ChunkPlan(positions: [], frames: Self.frames, contentsPerChunk: 4).chunks.isEmpty)
    }
}
