import CoreGraphics
import SwiftUI

/// What the note tells a content's `LiveNode`: which content, its size, the pass, and
/// the overlay row's state. Set per content by the Canvas pass and by overlay rows.
struct LiveHost: Equatable {
    let id: AnyHashable
    let size: CGSize
    let phase: NoteRenderPhase
    let coordinator: LiveCoordinator
    /// The overlay row takes input (the content is edited).
    var takesInput = false
    /// The overlay row is visible; the mounted view can be captured only then.
    var isSurfaceVisible = false
    /// Poster writes wait: the content is live for an interaction or the viewport moves.
    var defersWrites = false
    /// Physical display scale for posters (the overlay renders at a zoom-raised scale).
    var posterScale: CGFloat = 1
    /// The least scale a poster may have at the current zoom (L-7); captures with fewer
    /// pixels than the display scale are kept at their own scale down to this.
    var minimumPosterScale: CGFloat = 1
    /// The content's poster is not sharp for the zoom: capture it again (L-7).
    var needsSharperPoster = false

    static func == (lhs: LiveHost, rhs: LiveHost) -> Bool {
        lhs.id == rhs.id && lhs.size == rhs.size && lhs.phase == rhs.phase
            && lhs.coordinator === rhs.coordinator && lhs.takesInput == rhs.takesInput
            && lhs.isSurfaceVisible == rhs.isSurfaceVisible && lhs.defersWrites == rhs.defersWrites
            && lhs.posterScale == rhs.posterScale && lhs.minimumPosterScale == rhs.minimumPosterScale
            && lhs.needsSharperPoster == rhs.needsSharperPoster
    }
}

extension EnvironmentValues {
    @Entry var noteLiveHost: LiveHost? = nil
}
