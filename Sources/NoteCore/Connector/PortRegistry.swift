import CoreGraphics
import Observation

/// Ports declared by content views, kept per content after its view leaves residency.
@MainActor
@Observable
final class PortRegistry<ID: Hashable & Sendable> {

    private struct Declaration: Equatable {
        let ports: [String: NotePort]
        let order: [String]
        let size: CGSize
    }

    /// Increments when a declaration changes; the surface reads it to redraw.
    private(set) var revision = 0
    @ObservationIgnored private var declarations: [ID: Declaration] = [:]

    func declare(_ id: ID, ports: [NotePort], size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        var byName: [String: NotePort] = [:]
        var order: [String] = []
        for port in ports where byName[port.name] == nil {
            byName[port.name] = port
            order.append(port.name)
        }
        let declaration = Declaration(ports: byName, order: order, size: size)
        guard declarations[id] != declaration else { return }
        declarations[id] = declaration
        revision &+= 1
    }

    /// Drops the declarations of contents that are no longer present, so a new content
    /// that reuses an ID never inherits another view's ports.
    func prune(keeping isPresent: (ID) -> Bool) {
        // Removed contents are not drawn, so nothing redraws (and this runs while the
        // note's body is evaluated, where observed state must not change).
        for id in declarations.keys where !isPresent(id) {
            declarations[id] = nil
        }
    }

    /// World position and direction of a named port of a content at `frame`; nil for an
    /// unknown name.
    /// - Parameter angle: the content's rotation (Stage 3b RT-7); the port turns with it.
    func resolve(_ id: ID, port name: String, frame: CGRect, angle: CGFloat = 0) -> (point: CGPoint, direction: CGVector?)? {
        // Through the code of the public geometry (Stage 3e CN-1).
        let end: ConnectorGeometry.End
        if let declaration = declarations[id], let port = declaration.ports[name] {
            let placed = Self.place(port.position, from: declaration.size, in: frame)
            end = ConnectorGeometry.portEnd(
                position: CGPoint(x: placed.x - frame.minX, y: placed.y - frame.minY),
                direction: port.direction, frame: frame, angle: angle
            )
        } else if let standard = NotePort.standard(size: frame.size).first(where: { $0.name == name }) {
            end = ConnectorGeometry.portEnd(position: standard.position, direction: standard.direction, frame: frame, angle: angle)
        } else {
            return nil
        }
        return (end.point, end.direction)
    }

    /// Every port of a content at `frame` in world space: the standard ones, then the
    /// declared ones in declaration order; `isDeclared` tells them apart.
    func ports(of id: ID, frame: CGRect, angle: CGFloat = 0) -> [(name: String, point: CGPoint, isDeclared: Bool)] {
        let placement = RotatedFrame(frame, angle: angle)
        guard placement.isRotated else { return unrotatedPorts(of: id, frame: frame) }
        return unrotatedPorts(of: id, frame: frame).map { ($0.name, placement.toWorld($0.point), $0.isDeclared) }
    }

    private func unrotatedPorts(of id: ID, frame: CGRect) -> [(name: String, point: CGPoint, isDeclared: Bool)] {
        var result = NotePort.standard(size: frame.size)
            .filter { $0.direction != nil }
            .map { ($0.name, CGPoint(x: frame.minX + $0.position.x, y: frame.minY + $0.position.y), false) }
        if let declaration = declarations[id] {
            for name in declaration.order {
                guard let port = declaration.ports[name] else { continue }
                result.append((name, Self.place(port.position, from: declaration.size, in: frame), true))
            }
        }
        return result
    }

    /// The ports a content declared as visible handles, in world space, in declaration
    /// order.
    func handles(of id: ID, frame: CGRect, angle: CGFloat = 0) -> [(name: String, point: CGPoint)] {
        guard let declaration = declarations[id] else { return [] }
        let placement = RotatedFrame(frame, angle: angle)
        return declaration.order.compactMap { name in
            guard let port = declaration.ports[name], port.isHandle else { return nil }
            return (name, placement.toWorld(Self.place(port.position, from: declaration.size, in: frame)))
        }
    }

    private static func place(_ position: CGPoint, from size: CGSize, in frame: CGRect) -> CGPoint {
        CGPoint(
            x: frame.minX + position.x * frame.width / size.width,
            y: frame.minY + position.y * frame.height / size.height
        )
    }
}
