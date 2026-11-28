import CoreGraphics

/// One measured input sample of a stroke, in world space (I-D-2). Sensor values the
/// input did not provide are nil, never invented.
public struct InkSample: Codable, Sendable, Hashable {
    /// World location.
    public var location: CGPoint
    /// Seconds since the stroke's first sample.
    public var timeOffset: Double
    /// Force normalized to 0…1 (the touch's force over its maximum possible force); nil
    /// for input without force.
    public var force: Double?
    /// Angle between the Pencil and the screen, 0 (flat) … π/2 (upright).
    public var altitude: Double?
    /// Direction the Pencil points along the screen, as a unit vector in world axes.
    public var azimuth: CGVector?
    /// Rotation of the Pencil around its axis (Apple Pencil Pro).
    public var roll: Double?

    public init(
        location: CGPoint, timeOffset: Double = 0, force: Double? = nil,
        altitude: Double? = nil, azimuth: CGVector? = nil, roll: Double? = nil
    ) {
        self.location = location
        self.timeOffset = timeOffset
        self.force = force.map { $0.isFinite ? min(max($0, 0), 1) : 0 }
        self.altitude = altitude
        self.azimuth = azimuth
        self.roll = roll
    }
}
