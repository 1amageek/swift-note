import SwiftUI

/// Helpers for the app's grouping (Stage 3b G-7, R-GROUP-4): grouping and ungrouping are
/// changes of the app's data (a container content and members' parents); this gives the
/// container's frame.
public enum NoteGroup {
    /// The frame a container needs around `frames` (world space), with `padding` on each
    /// side and `header` extra space above. Nil without frames.
    public static func frame(enclosing frames: [CGRect], padding: EdgeInsets = EdgeInsets(), header: CGFloat = 0) -> CGRect? {
        guard let first = frames.first else { return nil }
        let union = frames.dropFirst().reduce(first) { $0.union($1) }
        return CGRect(
            x: union.minX - padding.leading,
            y: union.minY - padding.top - header,
            width: union.width + padding.leading + padding.trailing,
            height: union.height + padding.top + padding.bottom + header
        )
    }

    /// The frame enclosing rotated contents: their rotated bounds.
    public static func frame(enclosing placements: [(frame: CGRect, rotation: Angle)], padding: EdgeInsets = EdgeInsets(), header: CGFloat = 0) -> CGRect? {
        frame(enclosing: placements.map { RotatedFrame($0.frame, angle: CGFloat($0.rotation.radians)).bounds }, padding: padding, header: header)
    }
}
