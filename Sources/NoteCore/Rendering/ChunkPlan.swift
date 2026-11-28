import CoreGraphics

/// Groups ready contents into chunk symbols by data order.
///
/// A content at offset `o` of collection `c` belongs to chunk `(c, o / contentsPerChunk)`. Chunks are
/// drawn in ascending key order and contents inside a chunk in ascending position, so
/// the drawing order equals data order (back to front) across and within chunks.
/// Changing one content, or admitting one, changes only its own chunk.
struct ChunkPlan: Equatable {

    struct Chunk: Equatable {
        /// The collection and `offset / contentsPerChunk`; also the chunk symbol's tag.
        let key: Int
        /// Ready positions in this chunk, ascending.
        let positions: [Int]
        /// Union of the chunk's content frames, in world space.
        let bounds: CGRect
    }

    let chunks: [Chunk]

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
    init(positions: [Int], frames: [CGRect], sourceIndices: [Int]?, dataOffsets: [Int]?, contentsPerChunk: Int) {
        precondition(contentsPerChunk > 0, "contentsPerChunk must be positive")
        func key(_ position: Int) -> Int {
            let source = sourceIndices?[position] ?? 0
            let offset = dataOffsets?[position] ?? position
            return source << 40 | (offset / contentsPerChunk)
        }
        let sorted = positions.sorted()
        var chunks: [Chunk] = []
        var start = sorted.startIndex
        while start < sorted.endIndex {
            let chunkKey = key(sorted[start])
            var end = start
            var bounds = CGRect.null
            while end < sorted.endIndex, key(sorted[end]) == chunkKey {
                bounds = bounds.union(frames[sorted[end]])
                end += 1
            }
            chunks.append(Chunk(key: chunkKey, positions: Array(sorted[start..<end]), bounds: bounds))
            start = end
        }
        self.chunks = chunks
    }
}
