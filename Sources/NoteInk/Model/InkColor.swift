import CoreGraphics
import SwiftUI

/// An ink color in sRGB. An adaptive color is drawn as given in light appearance and
/// with its lightness inverted in dark appearance (near-black ink reads as near-white).
public struct InkColor: Codable, Sendable, Hashable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double
    public var isAdaptive: Bool

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1, isAdaptive: Bool = false) {
        self.red = Self.unit(red)
        self.green = Self.unit(green)
        self.blue = Self.unit(blue)
        self.alpha = Self.unit(alpha)
        self.isAdaptive = isAdaptive
    }

    public static let black = InkColor(red: 0, green: 0, blue: 0, isAdaptive: true)

    /// The components to draw with in an appearance.
    func resolved(in scheme: ColorScheme) -> (red: Double, green: Double, blue: Double, alpha: Double) {
        guard isAdaptive, scheme == .dark else { return (red, green, blue, alpha) }
        return (1 - red, 1 - green, 1 - blue, alpha)
    }

    func cgColor(in scheme: ColorScheme) -> CGColor {
        let c = resolved(in: scheme)
        return CGColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
    }

    func color(in scheme: ColorScheme) -> Color {
        let c = resolved(in: scheme)
        return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha)
    }

    private static func unit(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0), 1) : 0
    }
}
