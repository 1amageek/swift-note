/// Which way connections may run through a port.
public enum FlowPortKind: Sendable, Hashable, Codable {
    /// Connections end here.
    case input
    /// Connections start here.
    case output
    /// Connections may start or end here.
    case both

    var canStart: Bool { self != .input }
    var canEnd: Bool { self != .output }
}
