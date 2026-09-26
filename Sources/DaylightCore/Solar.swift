import Foundation

public struct SolarMoment: Equatable, Sendable {
    public var sunrise: Date?
    public var sunset: Date?
    public var alwaysUp: Bool
    public var alwaysDown: Bool

    public var daylight: TimeInterval {
        guard let sunrise, let sunset else {
            if alwaysUp { return 24 * 3600 }
            return 0
        }
        return sunset.timeIntervalSince(sunrise)
    }
}

public enum Solar {
    /// Sunrise and sunset for the calendar day of `day` in `timeZone`.
    /// Accurate to a couple of minutes at mid-latitudes. Official zenith is 90.833°.
    public static func moment(
        latitude: Double,
        longitude: Double,
        on day: Date,
        timeZone: TimeZone
    ) -> SolarMoment {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        let year = parts.year ?? 2026
        let month = parts.month ?? 1
        let dayOfMonth = parts.day ?? 1

        let dayOfYear = dayNumber(year: year, month: month, day: dayOfMonth)
        let lngHour = longitude / 15

        let rising = event(dayOfYear: dayOfYear, lngHour: lngHour, latitude: latitude, rising: true)
        let setting = event(dayOfYear: dayOfYear, lngHour: lngHour, latitude: latitude, rising: false)

        switch (rising, setting) {
        case (.alwaysUp, _), (_, .alwaysUp):
            return SolarMoment(sunrise: nil, sunset: nil, alwaysUp: true, alwaysDown: false)
        case (.alwaysDown, _), (_, .alwaysDown):
            return SolarMoment(sunrise: nil, sunset: nil, alwaysUp: false, alwaysDown: true)
        case let (.hours(rise), .hours(set)):
            return SolarMoment(
                sunrise: date(year: year, month: month, day: dayOfMonth, universalHours: rise, timeZone: timeZone),
                sunset: date(year: year, month: month, day: dayOfMonth, universalHours: set, timeZone: timeZone),
                alwaysUp: false,
                alwaysDown: false
            )
        default:
            return SolarMoment(sunrise: nil, sunset: nil, alwaysUp: false, alwaysDown: false)
        }
    }

    private enum Event {
        case hours(Double)
        case alwaysUp
        case alwaysDown
    }

    private static func event(dayOfYear: Double, lngHour: Double, latitude: Double, rising: Bool) -> Event {
        let approximate = rising
            ? dayOfYear + ((6 - lngHour) / 24)
            : dayOfYear + ((18 - lngHour) / 24)
        let anomaly = (0.9856 * approximate) - 3.289
        var longitude = anomaly
            + (1.916 * sin(degrees: anomaly))
            + (0.020 * sin(degrees: 2 * anomaly))
            + 282.634
        longitude = wrap(longitude, 360)

        var rightAscension = atan(0.91764 * tan(degrees: longitude)) * 180 / .pi
        rightAscension = wrap(rightAscension, 360)
        let longitudeQuadrant = floor(longitude / 90) * 90
        let ascensionQuadrant = floor(rightAscension / 90) * 90
        rightAscension = (rightAscension + (longitudeQuadrant - ascensionQuadrant)) / 15

        let sinDeclination = 0.39782 * sin(degrees: longitude)
        let cosDeclination = Darwin.cos(asin(sinDeclination))
        let cosHour = (cos(degrees: 90.833) - (sinDeclination * sin(degrees: latitude)))
            / (cosDeclination * cos(degrees: latitude))
        if cosHour > 1 { return .alwaysDown }
        if cosHour < -1 { return .alwaysUp }

        var hourAngle = acos(cosHour) * 180 / .pi
        if rising { hourAngle = 360 - hourAngle }
        hourAngle /= 15

        var universal = hourAngle + rightAscension - (0.06571 * approximate) - 6.622
        universal -= lngHour
        return .hours(universal)
    }

    private static func dayNumber(year: Int, month: Int, day: Int) -> Double {
        let n1 = floor(275.0 * Double(month) / 9)
        let n2 = floor(Double(month + 9) / 12)
        let n3 = 1 + floor((Double(year) - 4 * floor(Double(year) / 4) + 2) / 3)
        return n1 - (n2 * n3) + Double(day) - 30
    }

    /// The algorithm's universal hour is a clock time, not an absolute instant.
    /// Add the civil offset, then let that local clock land on this calendar day.
    private static func date(
        year: Int,
        month: Int,
        day: Int,
        universalHours: Double,
        timeZone: TimeZone
    ) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let noon = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? Date()
        let offset = Double(timeZone.secondsFromGMT(for: noon)) / 3600
        var local = wrap(universalHours, 24) + offset
        var shift = 0
        while local < 0 {
            local += 24
            shift -= 1
        }
        while local >= 24 {
            local -= 24
            shift += 1
        }
        let midnight = calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? noon
        return midnight.addingTimeInterval((Double(shift) * 24 + local) * 3600)
    }

    private static func wrap(_ value: Double, _ modulus: Double) -> Double {
        let remainder = value.truncatingRemainder(dividingBy: modulus)
        return remainder < 0 ? remainder + modulus : remainder
    }

    private static func sin(degrees: Double) -> Double {
        Darwin.sin(degrees * .pi / 180)
    }

    private static func cos(degrees: Double) -> Double {
        Darwin.cos(degrees * .pi / 180)
    }

    private static func tan(degrees: Double) -> Double {
        Darwin.tan(degrees * .pi / 180)
    }
}
