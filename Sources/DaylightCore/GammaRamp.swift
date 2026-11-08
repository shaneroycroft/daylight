import Foundation

/// One display's gamma table. Channel samples run from black to white.
public struct GammaRamp: Equatable, Sendable {
    public var red: [Double]
    public var green: [Double]
    public var blue: [Double]

    public init(red: [Double], green: [Double], blue: [Double]) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// The curve under a white-point scale.
    ///
    /// A display that comes online while Daylight is tinting often inherits the
    /// scaled table from the screen that was already warm. Reading that table
    /// back and calling it the original freezes the tint in place, so a later
    /// 6500 K target writes the warm ramp again. Dividing the scale back out
    /// leaves the curve macOS had loaded.
    ///
    /// `applied` is the gain triple last written. A fresh launch has none, and
    /// then the table is recognized only when its white point is one Daylight
    /// already writes. A normal profile, whose channels are not that scale,
    /// is left alone.
    public func withoutClonedTint(applied: RGBGains?) -> GammaRamp {
        if let applied, applied != .identity, let recovered = divided(by: applied), plausible(recovered) {
            return recovered
        }
        if let inferred = inferredTint(), let recovered = divided(by: inferred), plausible(recovered) {
            return recovered
        }
        return self
    }

    private func divided(by gains: RGBGains) -> GammaRamp? {
        let scales = [gains.red, gains.green, gains.blue]
        let channels = [red, green, blue]
        guard let reference = scales.indices.max(by: { scales[$0] < scales[$1] }), scales[reference] > 0.2 else {
            return nil
        }
        var divided = [[Double]](repeating: [], count: 3)
        for index in scales.indices {
            let scale = scales[index]
            if scale < 0.05 { continue }
            divided[index] = channels[index].map { $0 / scale }
        }
        guard !divided[reference].isEmpty else { return nil }
        for index in scales.indices where scales[index] < 0.05 {
            divided[index] = divided[reference]
        }
        return GammaRamp(red: divided[0], green: divided[1], blue: divided[2])
    }

    /// White point of a table Daylight wrote onto a neutral ramp, or onto a
    /// curve that itself ends at full scale.
    private func inferredTint() -> RGBGains? {
        guard let redEnd = red.last, let greenEnd = green.last, let blueEnd = blue.last else { return nil }
        if redEnd > 0.97, greenEnd > 0.97, blueEnd > 0.97 { return nil }
        let ends = RGBGains(red: redEnd, green: greenEnd, blue: blueEnd)
        var best: (error: Double, gains: RGBGains)?
        var kelvin = 1_500.0
        while kelvin < 6_450 {
            let candidate = WhitePoint.gains(kelvin: kelvin)
            let error = max(
                abs(candidate.red - ends.red),
                abs(candidate.green - ends.green),
                abs(candidate.blue - ends.blue)
            )
            if best == nil || error < best!.error {
                best = (error, candidate)
            }
            kelvin += 5
        }
        guard let best, best.error < 0.03 else { return nil }
        return best.gains
    }

    private func plausible(_ ramp: GammaRamp) -> Bool {
        for samples in [ramp.red, ramp.green, ramp.blue] {
            guard samples.count > 1, let end = samples.last, end > 0.9, end < 1.05 else { return false }
            for index in samples.indices {
                let sample = samples[index]
                if sample < -0.001 || sample > 1.05 { return false }
                if index > 0, sample + 0.02 < samples[index - 1] { return false }
            }
        }
        return true
    }
}
