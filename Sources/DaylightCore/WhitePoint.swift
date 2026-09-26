import Foundation

public struct RGBGains: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public static let identity = RGBGains(red: 1, green: 1, blue: 1)
}

public enum WhitePoint {
    /// Channel gains relative to 6500 K, so a 6500 K target leaves the display untouched.
    /// The curve is the Tanner Helland black-body approximation used by redshift.
    public static func gains(kelvin: Double) -> RGBGains {
        let raw = helland(kelvin)
        let reference = helland(6500)
        return RGBGains(
            red: clamp(raw.red / reference.red),
            green: clamp(raw.green / reference.green),
            blue: clamp(raw.blue / reference.blue)
        )
    }

    private static func helland(_ kelvin: Double) -> RGBGains {
        let temperature = min(40_000, max(1_000, kelvin)) / 100
        let red: Double
        let green: Double
        let blue: Double
        if temperature <= 66 {
            red = 1
            green = 0.3900815787690196 * log(temperature) - 0.6318414437883094
            if temperature <= 19 {
                blue = 0
            } else {
                blue = 0.5432067891101961 * log(temperature - 10) - 1.19625408914
            }
        } else {
            red = 1.2929361860627451 * pow(temperature - 60, -0.1332047592)
            green = 1.1298908608952941 * pow(temperature - 60, -0.0755148492)
            blue = 1
        }
        return RGBGains(red: clamp(red), green: clamp(green), blue: clamp(blue))
    }

    private static func clamp(_ value: Double) -> Double {
        min(1, max(0, value))
    }
}
