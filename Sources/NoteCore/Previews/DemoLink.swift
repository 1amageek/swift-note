#if DEBUG
import SwiftUI

/// A connector on the demo board; the app owns it like every object.
struct DemoLink: Identifiable, Hashable {
    let id = UUID()
    var connection: NoteConnection<UUID>
    var label: String?
    var route: NoteConnectorStyle.Route = .curved
    var cornerRadius: CGFloat = 0

    var style: NoteConnectorStyle {
        NoteConnectorStyle(route: route, cornerRadius: cornerRadius, color: Color(white: 0.4), lineWidth: 1.5, label: label)
    }
}
#endif
