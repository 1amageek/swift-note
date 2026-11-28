/// The two ends of a connector, each attached to a content (optionally at a named
/// port), and the joints its route passes through from source to target.
public struct NoteConnection<ID: Hashable & Sendable>: Sendable, Hashable {
    public var source: NoteEndpoint<ID>
    public var target: NoteEndpoint<ID>
    /// Points the route passes through, in order from source to target (J-1).
    public var joints: [NoteJoint]

    public init(source: NoteEndpoint<ID>, target: NoteEndpoint<ID>, joints: [NoteJoint] = []) {
        self.source = source
        self.target = target
        self.joints = joints
    }

    /// The same connection read from the other end.
    public var reversed: NoteConnection {
        NoteConnection(source: target, target: source, joints: joints.reversed().map(\.reversed))
    }
}

extension NoteConnection: Codable where ID: Codable {
    private enum CodingKeys: String, CodingKey {
        case source, target, joints
    }

    /// Decodes the current shape and the shape without `joints`, written before joints
    /// existed (Stage 3f D-1).
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let source = try container.decode(NoteEndpoint<ID>.self, forKey: .source)
        let target = try container.decode(NoteEndpoint<ID>.self, forKey: .target)
        let joints = try container.decodeIfPresent([NoteJoint].self, forKey: .joints) ?? []
        self.init(source: source, target: target, joints: joints)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(source, forKey: .source)
        try container.encode(target, forKey: .target)
        try container.encode(joints, forKey: .joints)
    }
}
