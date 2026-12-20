import DaylightCore
import Foundation

var failures: [String] = []

func expect(_ condition: Bool, _ message: String) {
    if !condition { failures.append(message) }
}

func near(_ value: Double, _ target: Double, _ tolerance: Double, _ message: String) {
    if abs(value - target) > tolerance { failures.append("\(message): \(value) vs \(target)") }
}

let toronto = TimeZone(identifier: "America/Toronto")!
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = toronto
func date(_ hour: Int, _ minute: Int, day: Int = 26) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 9, day: day, hour: hour, minute: minute))!
}

let moment = Solar.moment(latitude: 43.65, longitude: -79.38, on: date(12, 0), timeZone: toronto)
let rise = calendar.dateComponents([.hour, .minute], from: moment.sunrise!)
let set = calendar.dateComponents([.hour, .minute], from: moment.sunset!)
near(Double(rise.hour! * 60 + rise.minute!), Double(7 * 60 + 8), 4, "sunrise")
near(Double(set.hour! * 60 + set.minute!), Double(19 * 60 + 9), 4, "sunset")
near(moment.daylight / 3600, 12, 0.15, "daylight")

let schedule = Schedule(
    points: .recommended,
    wakeMinutes: 8 * 60,
    latitude: 43.65,
    longitude: -79.38,
    timeZone: toronto
)
near(schedule.kelvin(at: date(14, 0)), 6500, 1, "afternoon")
near(schedule.kelvin(at: date(8, 0)), 6500, 1, "wake")
let sunset = moment.sunset!
let during = schedule.kelvin(at: sunset)
expect(during > 3400 && during < 6500, "sunset ramp \(during)")
near(schedule.kelvin(at: date(23, 30)), 2300, 1, "late")
let beforeWake = schedule.kelvin(at: date(7, 30))
expect(beforeWake > 2300 && beforeWake < 6500, "morning ramp \(beforeWake)")

let neutral = WhitePoint.gains(kelvin: 6500)
near(neutral.red, 1, 0.001, "red")
near(neutral.green, 1, 0.001, "green")
near(neutral.blue, 1, 0.001, "blue")
let warm = WhitePoint.gains(kelvin: 1900)
expect(warm.red > warm.green && warm.green > warm.blue, "warm order")

let custom = Schedule(
    points: ColorPoints(daytime: 3500, sunset: 2700, bedtime: 1900),
    wakeMinutes: 8 * 60,
    latitude: 43.65,
    longitude: -79.38,
    timeZone: toronto
)
let now = date(14, 0)
let cycle = custom.cycle(containing: now)
near(cycle.fraction(now), 6.0 / 24.0, 0.02, "now fraction")
let samples = custom.samples(containing: now, count: 97)
near(samples[10], 3500, 30, "morning plateau")
expect(samples[70] < 2500, "late sample \(samples[70])")
expect(samples[96] > samples[90], "morning rise")
expect(!cycle.sunUp.isEmpty, "sun bar")

let sunriseDate = moment.sunrise!
let sunsetDate = moment.sunset!
func sky(_ when: Date) -> SkyPhase {
    ClockCopy.phase(now: when, latitude: 43.65, longitude: -79.38, timeZone: toronto)
}
expect(sky(sunriseDate.addingTimeInterval(-50 * 60)) == .night, "before rising")
expect(sky(sunriseDate.addingTimeInterval(-40 * 60)) == .rising, "pre-dawn")
expect(sky(sunriseDate.addingTimeInterval(10 * 60)) == .rising, "just risen")
expect(sky(sunriseDate.addingTimeInterval(40 * 60)) == .day, "morning")
expect(sky(sunsetDate.addingTimeInterval(-70 * 60)) == .day, "late afternoon")
expect(sky(sunsetDate.addingTimeInterval(-30 * 60)) == .setting, "setting")
expect(sky(sunsetDate.addingTimeInterval(20 * 60)) == .night, "after sunset")
expect(
    ClockCopy.title(now: sunriseDate, latitude: 43.65, longitude: -79.38, timeZone: toronto) == "The sun is rising.",
    "rising title"
)
expect(
    ClockCopy.title(now: sunsetDate.addingTimeInterval(-30 * 60), latitude: 43.65, longitude: -79.38, timeZone: toronto) == "The sun is setting.",
    "setting title"
)

let utc = TimeZone(identifier: "UTC")!
let june = calendar.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 12))!
let december = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 12))!
expect(
    Solar.moment(latitude: 78.22, longitude: 15.65, on: june, timeZone: utc).alwaysUp,
    "polar day"
)
expect(
    ClockCopy.phase(now: june, latitude: 78.22, longitude: 15.65, timeZone: utc) == .day,
    "polar day phase"
)
expect(
    Solar.moment(latitude: 78.22, longitude: 15.65, on: december, timeZone: utc).alwaysDown,
    "polar night"
)
expect(
    ClockCopy.phase(now: december, latitude: 78.22, longitude: 15.65, timeZone: utc) == .night,
    "polar night phase"
)

expect(!schedule.isRamping(at: date(14, 0)), "afternoon hold")
expect(schedule.isRamping(at: sunset), "sunset ramp")
expect(schedule.isRamping(at: date(7, 30)), "morning ramp")
if let change = schedule.upcomingChange(after: date(14, 0)) {
    expect(change.label == "sunset", "afternoon change \(change.label)")
    expect(change.date > date(14, 0), "change is ahead")
} else {
    failures.append("missing afternoon change")
}
if let late = schedule.upcomingChange(after: date(23, 30)) {
    expect(late.label == "daytime", "night change \(late.label)")
} else {
    failures.append("missing night change")
}
let event = schedule.nextEvent(after: date(14, 0))
expect(event > date(14, 0) && event.timeIntervalSince(date(14, 0)) < 6 * 3600, "next event \(event)")
near(schedule.nextWake(after: date(14, 0)).timeIntervalSince(date(14, 0)) / 3600, 18, 0.1, "next wake")
near(schedule.nextWake(after: date(7, 0)).timeIntervalSince(date(7, 0)) / 3600, 1, 0.1, "wake this morning")
if let nextRise = schedule.nextSunrise(after: date(14, 0)) {
    let hours = nextRise.timeIntervalSince(date(14, 0)) / 3600
    expect(hours > 12 && hours < 22, "next sunrise \(hours)")
} else {
    failures.append("missing next sunrise")
}

let winterDay = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 12))!
let winterSun = Solar.moment(latitude: 43.65, longitude: -79.38, on: winterDay, timeZone: toronto)
let floor = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 17))!
if let winterSunset = winterSun.sunset {
    expect(winterSunset < floor, "December sunset is before 17:00")
    let duringNaturalRamp = winterSunset.addingTimeInterval(-20 * 60)
    let held = Schedule(
        points: .recommended,
        wakeMinutes: 8 * 60,
        latitude: 43.65,
        longitude: -79.38,
        timeZone: toronto,
        warmNotBeforeMinutes: 17 * 60
    )
    let open = Schedule(
        points: .recommended,
        wakeMinutes: 8 * 60,
        latitude: 43.65,
        longitude: -79.38,
        timeZone: toronto,
        warmNotBeforeMinutes: 0
    )
    near(held.kelvin(at: duringNaturalRamp), 6500, 1, "winter floor")
    expect(open.kelvin(at: duringNaturalRamp) < 6400, "winter ramp without floor \(open.kelvin(at: duringNaturalRamp))")
    expect(!held.isRamping(at: duringNaturalRamp), "floor is a hold")
    expect(held.isRamping(at: floor.addingTimeInterval(10 * 60)), "ramp starts at the floor")
} else {
    failures.append("missing winter sunset")
}

func identityRamp(_ count: Int) -> [Double] {
    (0..<count).map { Double($0) / Double(count - 1) }
}

func scaled(_ samples: [Double], by gain: Double) -> [Double] {
    samples.map { $0 * gain }
}

let steps = 32
let neutralRamp = GammaRamp(red: identityRamp(steps), green: identityRamp(steps), blue: identityRamp(steps))
let bedtime = WhitePoint.gains(kelvin: 2300)
let clonedBedtime = GammaRamp(
    red: scaled(neutralRamp.red, by: bedtime.red),
    green: scaled(neutralRamp.green, by: bedtime.green),
    blue: scaled(neutralRamp.blue, by: bedtime.blue)
)
let recoveredFromApplied = clonedBedtime.withoutClonedTint(applied: bedtime)
near(recoveredFromApplied.blue[steps - 1], 1, 0.001, "cloned bedtime unscaled")
near(recoveredFromApplied.green[steps / 2], 0.5, 0.02, "cloned bedtime mid")
let recoveredCold = clonedBedtime.withoutClonedTint(applied: nil)
near(recoveredCold.blue[steps - 1], 1, 0.001, "cold bedtime unscaled")
let untouched = neutralRamp.withoutClonedTint(applied: bedtime)
near(untouched.blue[steps - 1], 1, 0.001, "real neutral kept")
near(untouched.green[steps / 2], 0.5, 0.02, "real neutral mid")
let curve = identityRamp(steps).map { pow($0, 1 / 2.2) }
let profile = GammaRamp(red: curve, green: curve, blue: curve)
let keptProfile = profile.withoutClonedTint(applied: nil)
near(keptProfile.blue[steps / 2], curve[steps / 2], 0.001, "profile kept")
let clonedCurve = GammaRamp(
    red: scaled(curve, by: bedtime.red),
    green: scaled(curve, by: bedtime.green),
    blue: scaled(curve, by: bedtime.blue)
)
let recoveredCurve = clonedCurve.withoutClonedTint(applied: nil)
near(recoveredCurve.blue[steps / 2], curve[steps / 2], 0.02, "cloned curve unscaled")

// Pre-dawn copy must report upcoming sunrise, not sunset.
let preDawnDetail = ClockCopy.detail(
    now: date(3, 0),
    wakeMinutes: 8 * 60,
    kelvin: 2300,
    latitude: 43.65,
    longitude: -79.38,
    timeZone: toronto
)
expect(preDawnDetail.hasPrefix("Sunrise in "), "pre-dawn copy \(preDawnDetail)")

// Cached samples(containing:count:) must match kelvin(at:) across the cycle.
let span = cycle.end.timeIntervalSince(cycle.start)
for index in samples.indices {
    let t = Double(index) / Double(samples.count - 1)
    let sampleDate = cycle.start.addingTimeInterval(span * t)
    near(samples[index], custom.kelvin(at: sampleDate), 0.001, "cached sample \(index)")
}

// DST spring-forward in America/Toronto (2026-03-08): nextWake must stay at 8:00 local time.
let beforeDST = calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 22, minute: 0))!
let dstWake = schedule.nextWake(after: beforeDST)
let dstWakeParts = calendar.dateComponents([.day, .hour, .minute], from: dstWake)
expect(dstWakeParts.day == 8 && dstWakeParts.hour == 8 && dstWakeParts.minute == 0, "DST nextWake \(dstWakeParts)")

if failures.isEmpty {
    print("ok sunrise \(rise.hour!):\(String(format: "%02d", rise.minute!)) sunset \(set.hour!):\(String(format: "%02d", set.minute!))")
    exit(0)
}
for failure in failures { print("FAIL \(failure)") }
exit(1)
