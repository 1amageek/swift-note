import Observation
import SwiftUI

/// Where each content's drag region is, in the content's own coordinates (Stage 3d T-5).
@MainActor
@Observable
final class DragRegionRegistry<ID: Hashable & Sendable> {
    private(set) var regions: [ID: CGRect] = [:]
    /// How many taps each content's drag region has had (Stage 3p TP-2): the content runs its
    /// tap action when its count changes.
    private(set) var taps: [ID: Int] = [:]

    func report(_ id: ID, _ rect: CGRect?) {
        if regions[id] != rect { regions[id] = rect }
    }

    func tap(_ id: ID) {
        taps[id, default: 0] += 1
    }

    func prune(keeping isPresent: (ID) -> Bool) {
        let gone = regions.keys.filter { !isPresent($0) }
        for id in gone { regions[id] = nil }
        let goneTaps = taps.keys.filter { !isPresent($0) }
        for id in goneTaps { taps[id] = nil }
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
    /// How many taps the content's drag region has had (Stage 3p TP-2).
    @Entry var noteDragRegionTaps: Int = 0
}

extension View {
    /// Marks this part of a content's view (for example its header) as the region that
    /// moves the content when dragged while its view takes input: it is edited, or under
    /// the app's input condition (`liveInput`) (Stage 3d T-5). The drag ends editing and moves the content like a press on
    /// it.
    ///
    /// - Parameter onTap: runs when a press on the region ends without moving (Stage 3p TP-2).
    public func noteDragRegion(onTap: (@MainActor () -> Void)? = nil) -> some View {
        modifier(DragRegionModifier(onTap: onTap))
    }
}

private struct DragRegionModifier: ViewModifier {
    let onTap: (@MainActor () -> Void)?
    @Environment(\.noteDragRegionReport) private var report
    @Environment(\.noteDragRegionTaps) private var taps

    func body(content: Content) -> some View {
        content
            .onChange(of: taps) { onTap?() }
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named(NoteContentSpace.name))
            } action: { rect in
                report?(rect)
            }
            .onDisappear { report?(nil) }
    }
}
