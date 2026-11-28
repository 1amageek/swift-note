import SwiftUI

/// Which pass is building a content's view.
///
/// `LiveNode` uses it to draw its poster in the Canvas pass and its live view in the
/// overlay. Views hosting Metal-backed native views can read it to apply modifiers that
/// create offscreen compositing groups (`.clipShape`, `.shadow`, `.drawingGroup`) only
/// in the Canvas pass, where the output is rasterized anyway.
public enum NoteRenderPhase: Sendable, Hashable {
    /// The Canvas pass: the view is rasterized into the note's symbols.
    case rasterize
    /// The overlay above the Canvas: the view is real and may receive input.
    case live
}

extension EnvironmentValues {
    @Entry public var noteRenderPhase: NoteRenderPhase = .rasterize
}
