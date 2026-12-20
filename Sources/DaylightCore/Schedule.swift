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
        let calendar = makeCalendar()
        var cache = DayCache()
        return kelvin(at: date, calendar: calendar, cache: &cache)
    }

    /// True while the color is moving between daytime, sunset, and bedtime.
    public func isRamping(at date: Date) -> Bool {
        let calendar = makeCalendar()
        var cache = DayCache()
        let today = dayInfo(for: date, calendar: calendar, cache: &cache)
        if today.moment.alwaysUp || today.moment.alwaysDown { return false }
        if inEveningRamp(date, sunset: today.colorSunset) { return true }
        let yesterday = dayByAdding(-1, to: date, calendar: calendar)
        if inEveningRamp(date, sunset: dayInfo(for: yesterday, calendar: calendar, cache: &cache).colorSunset) {
            return true
        }
        return date >= today.wake.addingTimeInterval(-60 * 60) && date < today.wake
    }

    /// Next sunrise strictly after `date`. Polar night has none.
    public func nextSunrise(after date: Date) -> Date? {
        let calendar = makeCalendar()
        for offset in 0...2 {
            let day = dayByAdding(offset, to: date, calendar: calendar)
            if let sunrise = moment(on: day).sunrise, sunrise > date { return sunrise }
        }
        return nil
    }

    /// Next wake strictly after `date`.
    public func nextWake(after date: Date) -> Date {
        let calendar = makeCalendar()
        let today = wake(on: date, calendar: calendar)
        if today > date { return today }
        return wake(on: dayByAdding(1, to: date, calendar: calendar), calendar: calendar)
    }

    /// Soonest color milestone after `date`: sunset color, bedtime color, or daytime at wake.
    public func upcomingChange(after date: Date) -> UpcomingChange? {
        let calendar = makeCalendar()
        var cache = DayCache()
        var best: UpcomingChange?
        for offset in -1...1 {
            let day = dayByAdding(offset, to: date, calendar: calendar)
            let info = dayInfo(for: day, calendar: calendar, cache: &cache)
            if info.moment.alwaysUp || info.moment.alwaysDown { continue }
            if let sunset = info.colorSunset {
                consider(sunset.addingTimeInterval(30 * 60), "sunset", after: date, best: &best)
                consider(sunset.addingTimeInterval(120 * 60), "bedtime", after: date, best: &best)
            }
            consider(info.wake, "daytime", after: date, best: &best)
        }
        return best
    }

    /// Soonest icon or color boundary after `date`, so a sleeping timer still wakes for the phase mark.
    public func nextEvent(after date: Date) -> Date {
        let calendar = makeCalendar()
        var cache = DayCache()
        var best: Date?
        func consider(_ candidate: Date?) {
            guard let candidate, candidate > date else { return }
            if best == nil || candidate < best! { best = candidate }
        }
        for offset in -1...1 {
            let day = dayByAdding(offset, to: date, calendar: calendar)
            let info = dayInfo(for: day, calendar: calendar, cache: &cache)
            let solar = info.moment
            consider(solar.sunrise)
            consider(solar.sunset)
            if let sunrise = solar.sunrise {
                consider(sunrise.addingTimeInterval(-45 * 60))
                consider(sunrise.addingTimeInterval(30 * 60))
            }
            if let sunset = solar.sunset {
                consider(sunset.addingTimeInterval(-60 * 60))
            }
            if let color = info.colorSunset {
                consider(color.addingTimeInterval(-30 * 60))
                consider(color.addingTimeInterval(30 * 60))
                consider(color.addingTimeInterval(120 * 60))
            }
            consider(info.wake)
            consider(info.wake.addingTimeInterval(-60 * 60))
        }
        return best ?? date.addingTimeInterval(15 * 60)
    }

    public func cycle(containing date: Date) -> DayCycle {
        let calendar = makeCalendar()
        var cache = DayCache()
        return cycle(containing: date, calendar: calendar, cache: &cache)
    }

    public func samples(containing date: Date, count: Int) -> [Double] {
        let calendar = makeCalendar()
        var cache = DayCache()
        let cycle = cycle(containing: date, calendar: calendar, cache: &cache)
        let span = cycle.end.timeIntervalSince(cycle.start)
        guard count > 1, span > 0 else { return [kelvin(at: date, calendar: calendar, cache: &cache)] }
        return (0..<count).map { index in
            let t = Double(index) / Double(count - 1)
            return kelvin(at: cycle.start.addingTimeInterval(span * t), calendar: calendar, cache: &cache)
        }
    }

    private struct DayKey: Hashable {
        var year: Int
        var month: Int
        var day: Int
    }

    private struct DayInfo {
        var moment: SolarMoment
        var wake: Date
        var colorSunset: Date?
    }

    private struct DayCache {
        var entries: [DayKey: DayInfo] = [:]
    }

    private func makeCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    private func dayByAdding(_ days: Int, to date: Date, calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date.addingTimeInterval(Double(days) * 86_400)
    }

    private func dayInfo(for date: Date, calendar: Calendar, cache: inout DayCache) -> DayInfo {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let key = DayKey(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0)
        if let existing = cache.entries[key] {
            return existing
        }
        let solar = moment(on: date)
        let wakeDate = wake(on: date, calendar: calendar)
        let colorSet: Date?
        if let sunset = solar.sunset {
            let earliestStart = clock(on: sunset, minutes: warmNotBeforeMinutes, calendar: calendar)
            let earliestSunset = earliestStart.addingTimeInterval(30 * 60)
            colorSet = sunset >= earliestSunset ? sunset : earliestSunset
        } else {
            colorSet = nil
        }
        let info = DayInfo(moment: solar, wake: wakeDate, colorSunset: colorSet)
        cache.entries[key] = info
        return info
    }

    private func kelvin(at date: Date, calendar: Calendar, cache: inout DayCache) -> Double {
        let today = dayInfo(for: date, calendar: calendar, cache: &cache)
        if today.moment.alwaysUp { return points.daytime }
        if today.moment.alwaysDown { return points.bedtime }

        let wakeToday = today.wake
        let sunset = today.colorSunset

        if let sunset, date >= sunset {
            let tomorrow = dayByAdding(1, to: date, calendar: calendar)
            let nextWake = dayInfo(for: tomorrow, calendar: calendar, cache: &cache).wake
            return night(date, sunset: sunset, nextWake: nextWake)
        }
        if let sunrise = today.moment.sunrise, date < sunrise {
            let yesterday = dayByAdding(-1, to: date, calendar: calendar)
            if let sunset = dayInfo(for: yesterday, calendar: calendar, cache: &cache).colorSunset {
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

    private func cycle(containing date: Date, calendar: Calendar, cache: inout DayCache) -> DayCycle {
        let start = mostRecentWake(onOrBefore: date, calendar: calendar)
        let end = wake(on: dayByAdding(1, to: start, calendar: calendar), calendar: calendar)
        let sun = dayInfo(for: start, calendar: calendar, cache: &cache).moment
        var intervals: [ClosedRange<TimeInterval>] = []
        if sun.alwaysUp {
            intervals = [0...1]
        } else {
            let span = end.timeIntervalSince(start)
            for offset in [-1, 0, 1] {
                let day = dayByAdding(offset, to: start, calendar: calendar)
                let sample = dayInfo(for: day, calendar: calendar, cache: &cache).moment
                guard let rise = sample.sunrise, let set = sample.sunset else { continue }
                let lower = max(rise, start)
                let upper = min(set, end)
                if upper > lower, span > 0 {
                    intervals.append((lower.timeIntervalSince(start) / span)...(upper.timeIntervalSince(start) / span))
                }
            }
        }
        return DayCycle(start: start, end: end, daylight: sun.daylight, sunUp: intervals)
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

    private func clock(on date: Date, minutes: Int, calendar: Calendar) -> Date {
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

    private func mostRecentWake(onOrBefore date: Date, calendar: Calendar) -> Date {
        let today = wake(on: date, calendar: calendar)
        if date >= today { return today }
        return wake(on: dayByAdding(-1, to: date, calendar: calendar), calendar: calendar)
    }

    private func wake(on date: Date, calendar: Calendar) -> Date {
        clock(on: date, minutes: wakeMinutes, calendar: calendar)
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
        if let sunrise = moment.sunrise, now < sunrise {
            sunText = "Sunrise in \(spell(sunrise.timeIntervalSince(now)))"
        } else if let sunset = moment.sunset, now < sunset {
            sunText = "Sunset in \(spell(sunset.timeIntervalSince(now)))"
        } else {
            let tomorrowDate = calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86_400)
            let tomorrow = Solar.moment(
                latitude: latitude,
                longitude: longitude,
                on: tomorrowDate,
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
