import CoreGraphics
import SwiftUI

/// A resize handle of a content (Stage 3h RH-2): a corner or the middle of an edge. The
/// point of the frame it names is dragged; the point across the frame stays in place.
public enum NoteResizeHandle: CaseIterable, Sendable, Hashable {
    case topLeading, top, topTrailing, leading, trailing, bottomLeading, bottom, bottomTrailing

    /// The four corners, the default.
    public static let corners: [NoteResizeHandle] = [.topLeading, .topTrailing, .bottomLeading, .bottomTrailing]
    /// The four edge middles.
    public static let edges: [NoteResizeHandle] = [.top, .leading, .trailing, .bottom]

    /// The handle's point in the frame's unit coordinates.
    public var anchor: UnitPoint {
        switch self {
        case .topLeading: .topLeading
        case .top: .top
        case .topTrailing: .topTrailing
        case .leading: .leading
        case .trailing: .trailing
        case .bottomLeading: .bottomLeading
        case .bottom: .bottom
        case .bottomTrailing: .bottomTrailing
        }
    }
}

/// The handles' geometry, used by the interaction machine.
typealias ResizeHandle = NoteResizeHandle

extension NoteResizeHandle {

    /// -1 when the handle moves the minimum side of an axis, 1 the maximum, 0 neither.
    private var horizontal: CGFloat { anchor.x < 0.5 ? -1 : anchor.x > 0.5 ? 1 : 0 }
    private var vertical: CGFloat { anchor.y < 0.5 ? -1 : anchor.y > 0.5 ? 1 : 0 }

    func point(of frame: CGRect) -> CGPoint {
        CGPoint(x: frame.minX + anchor.x * frame.width, y: frame.minY + anchor.y * frame.height)
    }

    /// The point across the frame, which stays in place.
    func fixedPoint(of frame: CGRect) -> CGPoint {
        CGPoint(x: frame.minX + (1 - anchor.x) * frame.width, y: frame.minY + (1 - anchor.y) * frame.height)
    }

    /// Resizing a content rotated by `angle` (Stage 3b RT-6): the drag works in the
    /// content's own axes and the point across the frame stays where it is in the world.
    /// An unrotated content's moving coordinates land on `grid` (SN-1, RH-4).
    func resized(_ start: CGRect, by translation: CGSize, rule: NoteResizeRule, angle: CGFloat, grid: CGFloat?) -> CGRect {
        let placement = RotatedFrame(start, angle: angle)
        guard placement.isRotated else {
            var frame = resized(start, by: translation, rule: rule)
            if let grid, grid > 0 {
                let moving = point(of: frame)
                let snapped = InteractionSnap.point(moving, grid: grid)
                frame = resized(start, by: CGSize(
                    width: translation.width + (horizontal == 0 ? 0 : snapped.x - moving.x),
                    height: translation.height + (vertical == 0 ? 0 : snapped.y - moving.y)
                ), rule: rule)
            }
            return frame
        }
        let local = RotatedFrame(.zero, angle: -angle).rotate(CGVector(dx: translation.width, dy: translation.height))
        let frame = resized(start, by: CGSize(width: local.dx, height: local.dy), rule: rule)
        let fixed = placement.toWorld(fixedPoint(of: start))
        let moved = RotatedFrame(frame, angle: angle).toWorld(fixedPoint(of: frame))
        return frame.offsetBy(dx: fixed.x - moved.x, dy: fixed.y - moved.y)
    }

    /// The frame produced by dragging this handle of `start` by `translation`, with the
    /// size clamped by `rule` and the point across the frame fixed (RH-4).
    func resized(_ start: CGRect, by translation: CGSize, rule: NoteResizeRule) -> CGRect {
        let proposed = CGSize(
            width: start.width + horizontal * translation.width,
            height: start.height + vertical * translation.height
        )
        let size = rule.keepsAspectRatio ? proportional(start.size, proposed: proposed, rule: rule) : rule.clamp(CGSize(
            width: horizontal == 0 ? start.width : proposed.width,
            height: vertical == 0 ? start.height : proposed.height
        ))
        let fixed = fixedPoint(of: start)
        return CGRect(
            x: fixed.x - (1 - anchor.x) * size.width,
            y: fixed.y - (1 - anchor.y) * size.height,
            width: size.width, height: size.height
        )
    }

    /// `start` scaled by the larger relative change of the dimensions the handle moves,
    /// with the scale limited so both dimensions stay inside the rule.
    private func proportional(_ start: CGSize, proposed: CGSize, rule: NoteResizeRule) -> CGSize {
        guard start.width > 0, start.height > 0 else { return rule.clamp(proposed) }
        var ratios: [CGFloat] = []
        if horizontal != 0 { ratios.append(proposed.width / start.width) }
        if vertical != 0 { ratios.append(proposed.height / start.height) }
        let wanted = ratios.max() ?? 1
        let lower = max(rule.minimumSize.width / start.width, rule.minimumSize.height / start.height)
        let upper = min(rule.maximumSize.width / start.width, rule.maximumSize.height / start.height)
        let scale = min(max(wanted, lower), max(lower, upper))
        return CGSize(width: start.width * scale, height: start.height * scale)
    }
}

/// Grid rounding shared by drags and resizes (SN-1).
enum InteractionSnap {
    static func point(_ point: CGPoint, grid: CGFloat) -> CGPoint {
        CGPoint(x: (point.x / grid).rounded() * grid, y: (point.y / grid).rounded() * grid)
    }
}
