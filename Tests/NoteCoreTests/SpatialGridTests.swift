import CoreGraphics
import Testing
@testable import NoteCore

@Suite("SpatialGrid")
struct SpatialGridTests {

    /// Deterministic generator so failures reproduce.
    struct SplitMix64: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    static func linearScan(_ frames: [CGRect], _ rect: CGRect) -> [Int] {
        frames.indices.filter { frames[$0].intersects(rect) }
    }

    @Test("Queries equal a linear scan for random frames and queries (I-7)", .timeLimit(.minutes(1)))
    func differential() {
        var rng = SplitMix64(state: 42)
        var frames: [CGRect] = []
        for index in 0..<4_000 {
            let x = CGFloat.random(in: -20_000...20_000, using: &rng)
            let y = CGFloat.random(in: -20_000...20_000, using: &rng)
            // Mostly small frames, some spanning many cells, a few huge ones.
            let size: CGFloat = index % 97 == 0 ? 30_000 : (index % 13 == 0 ? 2_000 : CGFloat.random(in: 1...300, using: &rng))
            frames.append(CGRect(x: x, y: y, width: size, height: size * 0.6))
        }
        var grid = SpatialGrid(cellSize: 512)
        grid.rebuild(frames: frames)

        for _ in 0..<300 {
            let width = CGFloat.random(in: 1...60_000, using: &rng)
            let rect = CGRect(
                x: CGFloat.random(in: -40_000...40_000, using: &rng),
                y: CGFloat.random(in: -40_000...40_000, using: &rng),
                width: width,
                height: width * 0.7
            )
            #expect(grid.query(rect, frames: frames) == Self.linearScan(frames, rect))
        }
    }

    @Test("Each match appears once even when it spans many cells", .timeLimit(.minutes(1)))
    func noDuplicates() {
        let frames = [CGRect(x: -1_000, y: -1_000, width: 2_000, height: 2_000)]
        var grid = SpatialGrid(cellSize: 100)
        grid.rebuild(frames: frames)
        #expect(grid.query(CGRect(x: -500, y: -500, width: 1_000, height: 1_000), frames: frames) == [0])
    }

    @Test("Empty, null and nonfinite queries return nothing", .timeLimit(.minutes(1)))
    func degenerateQueries() {
        let frames = [CGRect(x: 0, y: 0, width: 10, height: 10)]
        var grid = SpatialGrid(cellSize: 64)
        grid.rebuild(frames: frames)
        #expect(grid.query(.null, frames: frames).isEmpty)
        #expect(grid.query(CGRect(x: 0, y: 0, width: 0, height: 5), frames: frames).isEmpty)
        #expect(grid.query(CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 5), frames: frames).isEmpty)
    }

    @Test("Rebuilding replaces previous contents", .timeLimit(.minutes(1)))
    func rebuildReplaces() {
        var grid = SpatialGrid(cellSize: 64)
        let first = [CGRect(x: 0, y: 0, width: 10, height: 10)]
        grid.rebuild(frames: first)
        let second = [CGRect(x: 1_000, y: 1_000, width: 10, height: 10)]
        grid.rebuild(frames: second)
        #expect(grid.query(CGRect(x: -5, y: -5, width: 30, height: 30), frames: second).isEmpty)
        #expect(grid.query(CGRect(x: 995, y: 995, width: 30, height: 30), frames: second) == [0])
    }
}
