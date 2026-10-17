import Foundation

public struct ColorPoints: Equatable, Sendable {
    public var daytime: Double
    public var sunset: Double
    public var bedtime: Double

    public init(daytime: Double, sunset: Double, bedtime: Double) {
        self.daytime = daytime
        self.sunset = sunset
        self.bedtime = bedtime
    }

    public static let minimumKelvin = 1900.0
    public static let maximumKelvin = 6500.0
    public static let recommended = ColorPoints(daytime: 6500, sunset: 3400, bedtime: 2300)

    public static let presets: [(name: String, points: ColorPoints)] = [
        ("Recommended", .recommended),
        ("Halogen", ColorPoints(daytime: 6500, sunset: 4000, bedtime: 2700)),
        ("Candlelight", ColorPoints(daytime: 6500, sunset: 2300, bedtime: 1900)),
        ("Ember", ColorPoints(daytime: 5500, sunset: 1900, bedtime: 1900)),
    ]

    /// Slider values land on a 50 K step inside the usable range. 1200 K is sodium-lamp yellow.
    public static func clampedKelvin(_ value: Double) -> Double {
        let stepped = (min(maximumKelvin, max(minimumKelvin, value)) / 50).rounded() * 50
        return min(maximumKelvin, max(minimumKelvin, stepped))
    }

    public var presetName: String {
        for preset in Self.presets where preset.points == self {
            return preset.name
        }
        return "Custom colors"
    }
}

public struct UpcomingChange: Equatable, Sendable {
    public var date: Date
    public var label: String
}

public struct DayCycle: Equatable, Sendable {
    public var start: Date
    public var end: Date
    public var daylight: TimeInterval
    public var sunUp: [ClosedRange<TimeInterval>]

    public func fraction(_ date: Date) -> Double {
        let span = end.timeIntervalSince(start)
        guard span > 0 else { return 0 }
        return min(1, max(0, date.timeIntervalSince(start) / span))
    }
}

public struct Schedule: Sendable {
    public var points: ColorPoints
    public var wakeMinutes: Int
    public var latitude: Double
    public var longitude: Double
    public var timeZone: TimeZone
    /// Evening color waits until this clock time when the sun sets earlier.
    /// A late sunset still follows the sun. Midnight leaves the curve solar.
    public var warmNotBeforeMinutes: Int

    public init(
        points: ColorPoints,
        wakeMinutes: Int,
        latitude: Double,
        longitude: Double,
        timeZone: TimeZone = .current,
        warmNotBeforeMinutes: Int = 17 * 60
    ) {
        self.points = points
        self.wakeMinutes = min(23 * 60 + 59, max(0, wakeMinutes))
        self.latitude = latitude
        self.longitude = longitude
        self.timeZone = timeZone
        self.warmNotBeforeMinutes = min(23 * 60 + 59, max(0, warmNotBeforeMinutes))
    }

    /// Color temperature at `date`. Daytime holds after wake, eases to the sunset
    /// color across the hour around sunset, then to bedtime over the next 90 minutes.
    /// The morning ease back to daytime finishes at wake.
    public func kelvin(at date: Date) -> Double {
        let today = moment(on: date)
        if today.alwaysUp { return points.daytime }
        if today.alwaysDown { return points.bedtime }

        let wakeToday = wake(on: date)
        let sunset = colorSunset(on: date)

        if let sunset, date >= sunset {
            return night(date, sunset: sunset, nextWake: wakeToday.addingTimeInterval(86_400))
        }
        if let sunrise = today.sunrise, date < sunrise {
            let yesterday = date.addingTimeInterval(-86_400)
            if let sunset = colorSunset(on: yesterday) {
                return night(date, sunset: sunset, nextWake: wakeToday)
            }
            return points.bedtime
        }
        if date < wakeToday {
            return morning(date, wake: wakeToday)
        }
        if let sunset {
            let rampStart = sunset.addingTimeInterval(-30 * 60)
            if date < rampStart { return points.daytime }
            let t = date.timeIntervalSince(rampStart) / (60 * 60)
            return lerp(points.daytime, points.sunset, t)
        }
        return points.daytime
    }

    /// True while the color is moving between daytime, sunset, and bedtime.
    public func isRamping(at date: Date) -> Bool {
        let today = moment(on: date)
        if today.alwaysUp || today.alwaysDown { return false }
        if inEveningRamp(date, sunset: colorSunset(on: date)) { return true }
        if inEveningRamp(date, sunset: colorSunset(on: date.addingTimeInterval(-86_400))) { return true }
        let wakeToday = wake(on: date)
        return date >= wakeToday.addingTimeInterval(-60 * 60) && date < wakeToday
    }

    /// Next sunrise strictly after `date`. Polar night has none.
    public func nextSunrise(after date: Date) -> Date? {
        for offset in 0...2 {
            let day = date.addingTimeInterval(Double(offset) * 86_400)
            if let sunrise = moment(on: day).sunrise, sunrise > date { return sunrise }
        }
        return nil
    }

    /// Next wake strictly after `date`.
    public func nextWake(after date: Date) -> Date {
        let today = wake(on: date)
        if today > date { return today }
        return today.addingTimeInterval(86_400)
    }

    /// Soonest color milestone after `date`: sunset color, bedtime color, or daytime at wake.
    public func upcomingChange(after date: Date) -> UpcomingChange? {
        var best: UpcomingChange?
        for offset in -1...1 {
            let day = date.addingTimeInterval(Double(offset) * 86_400)
            let solar = moment(on: day)
            if solar.alwaysUp || solar.alwaysDown { continue }
            if let sunset = colorSunset(on: day) {
                consider(sunset.addingTimeInterval(30 * 60), "sunset", after: date, best: &best)
                consider(sunset.addingTimeInterval(120 * 60), "bedtime", after: date, best: &best)
            }
            consider(wake(on: day), "daytime", after: date, best: &best)
        }
        return best
    }

    /// Soonest icon or color boundary after `date`, so a sleeping timer still wakes for the phase mark.
    public func nextEvent(after date: Date) -> Date {
        var best: Date?
        func consider(_ candidate: Date?) {
            guard let candidate, candidate > date else { return }
            if best == nil || candidate < best! { best = candidate }
        }
        for offset in -1...1 {
            let day = date.addingTimeInterval(Double(offset) * 86_400)
            let solar = moment(on: day)
            consider(solar.sunrise)
            consider(solar.sunset)
            if let sunrise = solar.sunrise {
                consider(sunrise.addingTimeInterval(-45 * 60))
                consider(sunrise.addingTimeInterval(30 * 60))
            }
            if let sunset = solar.sunset {
                consider(sunset.addingTimeInterval(-60 * 60))
            }
            if let color = colorSunset(on: day) {
                consider(color.addingTimeInterval(-30 * 60))
                consider(color.addingTimeInterval(30 * 60))
                consider(color.addingTimeInterval(120 * 60))
            }
            let wake = wake(on: day)
            consider(wake)
            consider(wake.addingTimeInterval(-60 * 60))
        }
        return best ?? date.addingTimeInterval(15 * 60)
    }

    public func cycle(containing date: Date) -> DayCycle {
        let start = mostRecentWake(onOrBefore: date)
        let end = start.addingTimeInterval(86_400)
        let sun = moment(on: start)
        var intervals: [ClosedRange<TimeInterval>] = []
        if sun.alwaysUp {
            intervals = [0...1]
        } else {
            for offset in [-1, 0, 1] {
                let day = start.addingTimeInterval(Double(offset) * 86_400)
                let sample = moment(on: day)
                guard let rise = sample.sunrise, let set = sample.sunset else { continue }
                let lower = max(rise, start)
                let upper = min(set, end)
                if upper > lower {
                    let span = end.timeIntervalSince(start)
                    intervals.append((lower.timeIntervalSince(start) / span)...(upper.timeIntervalSince(start) / span))
                }
            }
        }
        return DayCycle(start: start, end: end, daylight: sun.daylight, sunUp: intervals)
    }

    public func samples(containing date: Date, count: Int) -> [Double] {
        let cycle = cycle(containing: date)
        let span = cycle.end.timeIntervalSince(cycle.start)
        guard count > 1, span > 0 else { return [kelvin(at: date)] }
        return (0..<count).map { index in
            let t = Double(index) / Double(count - 1)
            return kelvin(at: cycle.start.addingTimeInterval(span * t))
        }
    }

    /// Sunset used by the color curve. The icon still uses the real sunset.
    /// The ramp starts 30 minutes before this instant, so the floor is that start.
    private func colorSunset(on date: Date) -> Date? {
        guard let sunset = moment(on: date).sunset else { return nil }
        let earliestStart = clock(on: sunset, minutes: warmNotBeforeMinutes)
        let earliestSunset = earliestStart.addingTimeInterval(30 * 60)
        return sunset >= earliestSunset ? sunset : earliestSunset
    }

    private func inEveningRamp(_ date: Date, sunset: Date?) -> Bool {
        guard let sunset else { return false }
        let start = sunset.addingTimeInterval(-30 * 60)
        let end = sunset.addingTimeInterval(120 * 60)
        return date >= start && date < end
    }

    private func consider(_ when: Date, _ label: String, after date: Date, best: inout UpcomingChange?) {
        guard when > date else { return }
        if best == nil || when < best!.date {
            best = UpcomingChange(date: when, label: label)
        }
    }

    private func clock(on date: Date, minutes: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var parts = calendar.dateComponents([.year, .month, .day], from: date)
        parts.hour = minutes / 60
        parts.minute = minutes % 60
        parts.second = 0
        return calendar.date(from: parts) ?? date
    }

    private func night(_ date: Date, sunset: Date, nextWake: Date) -> Double {
        let toSunset = sunset.addingTimeInterval(30 * 60)
        let toBed = sunset.addingTimeInterval(30 * 60 + 90 * 60)
        let morningStart = nextWake.addingTimeInterval(-60 * 60)

        if date < toSunset {
            let start = sunset.addingTimeInterval(-30 * 60)
            let t = date.timeIntervalSince(start) / toSunset.timeIntervalSince(start)
            return lerp(points.daytime, points.sunset, t)
        }
        if date < toBed {
            let t = date.timeIntervalSince(toSunset) / toBed.timeIntervalSince(toSunset)
            return lerp(points.sunset, points.bedtime, t)
        }
        if date < morningStart || morningStart <= toBed {
            return points.bedtime
        }
        if date < nextWake {
            let t = date.timeIntervalSince(morningStart) / nextWake.timeIntervalSince(morningStart)
            return lerp(points.bedtime, points.daytime, t)
        }
        return points.daytime
    }

    private func morning(_ date: Date, wake: Date) -> Double {
        let start = wake.addingTimeInterval(-60 * 60)
        if date < start { return points.bedtime }
        let t = date.timeIntervalSince(start) / wake.timeIntervalSince(start)
        return lerp(points.bedtime, points.daytime, t)
    }

    private func mostRecentWake(onOrBefore date: Date) -> Date {
        let today = wake(on: date)
        if date >= today { return today }
        return today.addingTimeInterval(-86_400)
    }

    private func wake(on date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var parts = calendar.dateComponents([.year, .month, .day], from: date)
        parts.hour = wakeMinutes / 60
        parts.minute = wakeMinutes % 60
        parts.second = 0
        return calendar.date(from: parts) ?? date
    }

    private func moment(on date: Date) -> SolarMoment {
        Solar.moment(latitude: latitude, longitude: longitude, on: date, timeZone: timeZone)
    }

    private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        let clamped = min(1, max(0, t))
        return a + (b - a) * clamped
    }
}

public enum SkyPhase: Sendable {
    case night, rising, day, setting

    public var title: String {
        switch self {
        case .night: return "The sun is down."
        case .rising: return "The sun is rising."
        case .day: return "The sun is up."
        case .setting: return "The sun is setting."
        }
    }
}

public enum ClockCopy {
    /// Night is a crescent, day is the sun, and the hour around each horizon
    /// crossing gets its own mark. Setting matches the last hour before sunset.
    /// Rising runs from 45 minutes before sunrise until 30 minutes after.
    public static func phase(now: Date, latitude: Double, longitude: Double, timeZone: TimeZone) -> SkyPhase {
        let today = Solar.moment(latitude: latitude, longitude: longitude, on: now, timeZone: timeZone)
        if today.alwaysUp { return .day }
        if today.alwaysDown { return .night }

        let tomorrow = Solar.moment(
            latitude: latitude,
            longitude: longitude,
            on: now.addingTimeInterval(86_400),
            timeZone: timeZone
        )
        let yesterday = Solar.moment(
            latitude: latitude,
            longitude: longitude,
            on: now.addingTimeInterval(-86_400),
            timeZone: timeZone
        )

        if isSetting(now, today.sunset) || isSetting(now, tomorrow.sunset) {
            return .setting
        }
        if isRising(now, yesterday.sunrise) || isRising(now, today.sunrise) || isRising(now, tomorrow.sunrise) {
            return .rising
        }
        if isUp(now, today) { return .day }
        return .night
    }

    public static func title(now: Date, latitude: Double, longitude: Double, timeZone: TimeZone) -> String {
        phase(now: now, latitude: latitude, longitude: longitude, timeZone: timeZone).title
    }

    private static func isSetting(_ now: Date, _ sunset: Date?) -> Bool {
        guard let sunset else { return false }
        return now < sunset && sunset.timeIntervalSince(now) < 60 * 60
    }

    private static func isRising(_ now: Date, _ sunrise: Date?) -> Bool {
        guard let sunrise else { return false }
        let start = sunrise.addingTimeInterval(-45 * 60)
        let end = sunrise.addingTimeInterval(30 * 60)
        return now >= start && now < end
    }

    private static func isUp(_ now: Date, _ moment: SolarMoment) -> Bool {
        guard let sunrise = moment.sunrise, let sunset = moment.sunset else { return false }
        if sunrise <= sunset {
            return now >= sunrise && now < sunset
        }
        return now >= sunrise || now < sunset
    }

    public static func detail(
        now: Date,
        wakeMinutes: Int,
        kelvin: Int,
        latitude: Double,
        longitude: Double,
        timeZone: TimeZone
    ) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var parts = calendar.dateComponents([.year, .month, .day], from: now)
        parts.hour = wakeMinutes / 60
        parts.minute = wakeMinutes % 60
        parts.second = 0
        let wakeToday = calendar.date(from: parts) ?? now
        let wakeText = now >= wakeToday
            ? "Wake: \(spell(now.timeIntervalSince(wakeToday))) ago"
            : "Wake: in \(spell(wakeToday.timeIntervalSince(now)))"

        let moment = Solar.moment(latitude: latitude, longitude: longitude, on: now, timeZone: timeZone)
        let sunText: String
        if let sunset = moment.sunset, now < sunset {
            sunText = "Sunset in \(spell(sunset.timeIntervalSince(now)))"
        } else if let sunrise = moment.sunrise, now < sunrise {
            sunText = "Sunrise in \(spell(sunrise.timeIntervalSince(now)))"
        } else {
            let tomorrow = Solar.moment(
                latitude: latitude,
                longitude: longitude,
                on: now.addingTimeInterval(86_400),
                timeZone: timeZone
            )
            if let sunrise = tomorrow.sunrise {
                sunText = "Sunrise in \(spell(sunrise.timeIntervalSince(now)))"
            } else if moment.alwaysUp {
                sunText = "Sun up all day"
            } else {
                sunText = "Sun down all day"
            }
        }
        return "\(sunText), \(wakeText) (\(kelvin)K)"
    }

    public static func spell(_ interval: TimeInterval) -> String {
        let minutes = Int((abs(interval) / 60).rounded())
        if minutes < 1 { return "less than a minute" }
        if minutes < 60 {
            return minutes == 1 ? "1 minute" : "\(minutes) minutes"
        }
        let hours = minutes / 60
        return hours == 1 ? "1 hour" : "\(hours) hours"
    }
}
