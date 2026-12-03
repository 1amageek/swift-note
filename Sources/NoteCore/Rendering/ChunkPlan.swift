import CoreGraphics

/// Groups ready contents into chunk symbols by data order.
///
/// A content at offset `o` of collection `c` belongs to chunk `(c, o / contentsPerChunk)`. Chunks are
/// drawn in the order of `chunks` and contents inside a chunk in ascending position, so
/// the drawing order equals data order (back to front) across and within chunks. Contents
/// behind the connectors (Stage 2b Z-1) have chunks of their own, before the others.
/// Changing one content, or admitting one, changes only its own chunk.
struct ChunkPlan: Equatable {

    struct Chunk: Equatable {
        /// The collection and `offset / contentsPerChunk` (and whether the chunk is behind
        /// the connectors); also the chunk symbol's tag.
        let key: Int
        /// Drawn behind the connectors.
        let isBehindConnectors: Bool
        /// Ready positions in this chunk, ascending.
        let positions: [Int]
        /// Union of the chunk's content frames, in world space.
        let bounds: CGRect
    }

    let chunks: [Chunk]

    /// Set in the keys of chunks behind the connectors, above any collection's bits, so a
    /// key is never shared with the same offsets in front and stays non-negative.
    private static let behindBit = 1 << 61

    /// One collection whose data offsets are the positions (tests, single collection).
    init(positions: [Int], frames: [CGRect], contentsPerChunk: Int) {
        self.init(positions: positions, frames: frames, sourceIndices: nil, dataOffsets: nil, contentsPerChunk: contentsPerChunk)
    }

    /// - Parameters:
    ///   - positions: ready positions, in any order, without duplicates.
    ///   - frames: frames indexed by position.
    ///   - sourceIndices, dataOffsets: each position's declared collection and offset
    ///     there (Stage 3a). A chunk holds contents of one collection only, keyed by the
    ///     collection and `offset / contentsPerChunk`, so a key orders chunks in data
    ///     order and stays the same when another collection changes.
    ///   - isBehindConnectors: whether a position is drawn behind the connectors.
    init(
        positions: [Int], frames: [CGRect], sourceIndices: [Int]?, dataOffsets: [Int]?, contentsPerChunk: Int,
        isBehindConnectors: (Int) -> Bool = { _ in false }
    ) {
        precondition(contentsPerChunk > 0, "contentsPerChunk must be positive")
        func key(_ position: Int) -> Int {
            let source = sourceIndices?[position] ?? 0
            let offset = dataOffsets?[position] ?? position
            return source << 40 | (offset / contentsPerChunk)
        }
        let sorted = positions.sorted()
        let behind = sorted.filter(isBehindConnectors)
        let tiers = behind.isEmpty ? [(sorted, false)] : [(behind, true), (sorted.filter { !isBehindConnectors($0) }, false)]
        var chunks: [Chunk] = []
        for (tier, isBehind) in tiers {
            var start = tier.startIndex
            while start < tier.endIndex {
                let chunkKey = key(tier[start])
                var end = start
                var bounds = CGRect.null
                while end < tier.endIndex, key(tier[end]) == chunkKey {
                    bounds = bounds.union(frames[tier[end]])
                    end += 1
                }
                chunks.append(Chunk(
                    key: isBehind ? chunkKey | Self.behindBit : chunkKey, isBehindConnectors: isBehind,
                    positions: Array(tier[start..<end]), bounds: bounds
                ))
                start = end
            }
        }
        self.chunks = chunks
    }
}
