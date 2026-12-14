#if DEBUG
import Synchronization

/// Test-only counts of the drag layer's work (Stage 3s DL-4): how many times the lift canvas
/// was evaluated and drawn. Debug builds only.
enum DragLayerTesting {
    static let canvasBodies = Atomic<Int>(0)
    static let canvasRenders = Atomic<Int>(0)
}
#endif
