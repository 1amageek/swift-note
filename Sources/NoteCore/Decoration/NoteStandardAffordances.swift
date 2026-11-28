import SwiftUI

/// The parts of the standard affordances, so an app can replace some and keep others.
public struct NoteAffordanceParts: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let resize = NoteAffordanceParts(rawValue: 1)
    public static let joints = NoteAffordanceParts(rawValue: 2)
    public static let ports = NoteAffordanceParts(rawValue: 4)
    public static let all: NoteAffordanceParts = [.resize, .joints, .ports]
}

/// The note's default affordances (Stage 3i UI-1), built only on `NoteAffordanceContext`:
/// square resize handles at the four corners of the only selected resizable content,
/// square joint handles and round insert handles of the only selected connector (a double
/// click on a joint removes it), and round ports of the only selected connectable content.
/// Each is hit-tested over twice the handle size.
public struct NoteStandardAffordances<ID: Hashable & Sendable>: View {

    let context: NoteAffordanceContext<ID>
    let parts: NoteAffordanceParts

    public init(_ context: NoteAffordanceContext<ID>, parts: NoteAffordanceParts = .all) {
        self.context = context
        self.parts = parts
    }

    public var body: some View {
        let size = context.handleSize
        let color = context.color
        let phase = context.selection.phase
        ZStack(alignment: .topLeading) {
            // Read-only, or content interaction suspended: no affordance (UI-3).
            if context.isEnabled {
                handles(size: size, color: color, phase: phase)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func handles(size: CGFloat, color: Color, phase: NoteSelectionContext<ID>.Phase) -> some View {
            if parts.contains(.resize), let content = context.resizable, !content.isEdited, phase == .idle || phase == .resizing {
                ForEach(NoteResizeHandle.corners, id: \.self) { handle in
                    Self.square(size: size, color: color)
                        .rotationEffect(content.rotation)
                        .position(content.point(of: handle))
                        .noteAffordanceDrag { point in
                            context.resize.begin(content.id, handle: handle, at: point)
                        } update: { context.resize.update(to: $0) } end: { context.resize.end() } cancel: { context.resize.cancel() }
                }
            }
            if parts.contains(.joints), let connector = context.connector, phase == .idle || phase == .movingJoint {
                ForEach(connector.inserts.indices, id: \.self) { index in
                    Self.dot(diameter: 7, color: color, fill: color.opacity(0.25))
                        .frame(width: size * 2, height: size * 2)
                        .contentShape(Rectangle())
                        // Kept, invisible, while its joint moves: the drag stays with it.
                        .opacity(phase == .idle ? 1 : 0)
                        .position(connector.inserts[index])
                        .noteAffordanceDrag { point in
                            context.joint.begin(connector.id, index: index, insert: true, at: point)
                        } update: { context.joint.update(to: $0) } end: { context.joint.end() } cancel: { context.joint.cancel() }
                }
                ForEach(connector.joints.indices, id: \.self) { index in
                    Self.square(size: size, color: color)
                        .position(connector.joints[index])
                        .noteAffordanceDrag { point in
                            context.joint.begin(connector.id, index: index, at: point)
                        } update: { context.joint.update(to: $0) } end: { context.joint.end() } cancel: { context.joint.cancel() }
                        .simultaneousGesture(TapGesture(count: 2).onEnded { context.joint.remove(connector.id, index: index) })
                }
            }
            if parts.contains(.ports), phase == .idle || phase == .connecting {
                ForEach(context.ports.indices, id: \.self) { index in
                    let port = context.ports[index]
                    Self.dot(diameter: 8, color: color, fill: .white)
                        .frame(width: size * 2, height: size * 2)
                        .contentShape(Rectangle())
                        .position(port.point)
                        .noteAffordanceDrag { point in
                            context.connect.begin(from: port.endpoint, at: point)
                        } update: { context.connect.update(to: $0) } end: { context.connect.end() } cancel: { context.connect.cancel() }
                }
            }
    }

    private static func square(size: CGFloat, color: Color) -> some View {
        Rectangle()
            .fill(Color.white)
            .overlay { Rectangle().strokeBorder(color, lineWidth: 1) }
            .frame(width: size, height: size)
            .frame(width: size * 2, height: size * 2)
            .contentShape(Rectangle())
    }

    private static func dot(diameter: CGFloat, color: Color, fill: Color) -> some View {
        Circle()
            .fill(fill)
            .overlay { Circle().strokeBorder(color, lineWidth: 1) }
            .frame(width: diameter, height: diameter)
    }
}
