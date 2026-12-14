import CoreGraphics
import SwiftUI

/// Reports the frame of a content's drag region, in the content's own coordinates (Stage 3d
/// T-5); nil when the region went away.
///
/// Two actions are equal when they report for the same content to the same registry, so
/// rebuilding the content's view with a new action does not invalidate views that read it.
struct NoteDragRegionReportAction: Sendable, Equatable {

    private let owner: ObjectIdentifier
    private let id: any Hashable & Sendable
    private let action: @MainActor @Sendable (CGRect?) -> Void

    init(owner: ObjectIdentifier, id: any Hashable & Sendable, _ action: @escaping @MainActor @Sendable (CGRect?) -> Void) {
        self.owner = owner
        self.id = id
        self.action = action
    }

    static func == (lhs: NoteDragRegionReportAction, rhs: NoteDragRegionReportAction) -> Bool {
        lhs.owner == rhs.owner && AnyHashable(lhs.id) == AnyHashable(rhs.id)
    }

    @MainActor
    func callAsFunction(_ rect: CGRect?) {
        action(rect)
    }
}
