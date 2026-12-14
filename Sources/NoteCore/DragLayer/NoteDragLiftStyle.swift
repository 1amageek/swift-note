import SwiftUI

/// How a drag layer shows the contents it lifts (Stage 3s DL-7), chosen by the app as a button
/// style is: the note draws the contents and moves them with the drag; the style decides how
/// they look while they move (smaller over a bar, faded, with a shadow).
///
/// The style's body is placed where the contents are, centred on them, and the note moves it
/// with the drag outside the body, so an animation in the body animates only what the body
/// changes. The body is evaluated again when the style's value or the configuration changes,
/// and on each frame of the move; the drawing in `configuration.content` is not drawn again.
@MainActor
public protocol NoteDragLiftStyle {
    associatedtype Body: View
    typealias Configuration = NoteDragLiftConfiguration

    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}

/// What a drag lift style is given (Stage 3s DL-7).
public struct NoteDragLiftConfiguration {
    /// The lifted contents as the note draws them, at the note's zoom.
    public struct Content: View {
        let view: AnyView

        public var body: some View { view }
    }

    /// The lifted contents.
    public let content: Content
    /// Their size on screen, at the note's zoom, without scaling.
    public let size: CGSize
    /// Where the contents were pressed, in `content`'s frame: the point to scale about to keep
    /// them under the pointer.
    public let anchor: UnitPoint
}

/// The contents as the note draws them.
struct PlainNoteDragLiftStyle: NoteDragLiftStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.content
    }
}

/// A drag lift style without its type, given to each note's lift view.
@MainActor
struct AnyNoteDragLiftStyle {
    let makeBody: @MainActor (NoteDragLiftConfiguration) -> AnyView

    init<Style: NoteDragLiftStyle>(_ style: Style) {
        makeBody = { AnyView(style.makeBody(configuration: $0)) }
    }
}
