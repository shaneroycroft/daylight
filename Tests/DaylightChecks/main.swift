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
near(schedule.kelvin(at: date(23, 30)), 1900, 1, "late")
let beforeWake = schedule.kelvin(at: date(7, 30))
expect(beforeWake > 1900 && beforeWake < 6500, "morning ramp \(beforeWake)")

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

if failures.isEmpty {
    print("ok sunrise \(rise.hour!):\(String(format: "%02d", rise.minute!)) sunset \(set.hour!):\(String(format: "%02d", set.minute!))")
    exit(0)
}
for failure in failures { print("FAIL \(failure)") }
exit(1)
