import Observation
import SwiftUI

/// Where each content's drag region is, in the content's own coordinates (Stage 3d T-5).
@MainActor
@Observable
final class DragRegionRegistry<ID: Hashable & Sendable> {
    private(set) var regions: [ID: CGRect] = [:]

    func report(_ id: ID, _ rect: CGRect?) {
        if regions[id] != rect { regions[id] = rect }
    }

    func prune(keeping isPresent: (ID) -> Bool) {
        let gone = regions.keys.filter { !isPresent($0) }
        for id in gone { regions[id] = nil }
    }
}

/// The coordinate space of a content's own view.
enum NoteContentSpace {
    static let name = "NoteContentSpace"
}

/// The coordinate space of the note's surface (screen points).
enum NoteSurfaceSpace {
    static let name = "NoteSurfaceSpace"
}

extension EnvironmentValues {
    /// Reports the frame of the content's drag region (T-5).
    @Entry var noteDragRegionReport: (@MainActor (CGRect?) -> Void)? = nil
}

extension View {
    /// Marks this part of a content's view (for example its header) as the region that
    /// moves the content when dragged while its view takes input: it is edited, or under
    /// the app's input condition (`liveInput`) (Stage 3d T-5). The drag ends editing and moves the content like a press on
    /// it.
    public func noteDragRegion() -> some View {
        modifier(DragRegionModifier())
    }
}

private struct DragRegionModifier: ViewModifier {
    @Environment(\.noteDragRegionReport) private var report

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named(NoteContentSpace.name))
            } action: { rect in
                report?(rect)
            }
            .onDisappear { report?(nil) }
    }
}
