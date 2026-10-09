import AppKit
import CoreLocation
import DaylightCore
import Foundation
import ServiceManagement

final class AppModel: ObservableObject {
    @Published var daytimeK: Double
    @Published var sunsetK: Double
    @Published var bedtimeK: Double
    @Published var wakeMinutes: Int
    @Published var band: Band = .daytime
    @Published var latitude: Double?
    @Published var longitude: Double?
    @Published var placeName: String
    @Published var locationQuery: String
    @Published var launchAtLogin: Bool
    @Published var loginNote: String = ""
    @Published var notice: String = ""
    @Published var isSearching = false

    @Published var phase: SkyPhase = .night
    @Published var title = "Set your location."
    @Published var detail = "Search for a city, or use the arrow for where you are."
    @Published var appliedKelvin = 6500
    @Published var samples: [Double] = []
    @Published var sunUp: [ClosedRange<Double>] = []
    @Published var daylightLabel = ""
    @Published var nowFraction: Double = 0
    @Published var pausedUntil: Date?

    let gamma = GammaController()
    var onUpdate: (() -> Void)?
    private let location = LocationService()
    private var timer: Timer?
    private let defaults = UserDefaults.standard

    enum Band: String, CaseIterable, Identifiable {
        case daytime, sunset, bedtime
        var id: String { rawValue }
        var label: String {
            switch self {
            case .daytime: return "Daytime"
            case .sunset: return "Sunset"
            case .bedtime: return "Bedtime"
            }
        }
    }

    init() {
        daytimeK = ColorPoints.clampedKelvin(defaults.object(forKey: Key.day) as? Double ?? 6500)
        sunsetK = ColorPoints.clampedKelvin(defaults.object(forKey: Key.sunset) as? Double ?? 3400)
        bedtimeK = ColorPoints.clampedKelvin(defaults.object(forKey: Key.bed) as? Double ?? 1900)
        wakeMinutes = defaults.object(forKey: Key.wake) as? Int ?? 8 * 60
        let storedPlace = defaults.string(forKey: Key.place) ?? ""
        placeName = storedPlace
        locationQuery = storedPlace
        if defaults.object(forKey: Key.lat) != nil {
            latitude = defaults.double(forKey: Key.lat)
            longitude = defaults.double(forKey: Key.lon)
        }
        if defaults.object(forKey: Key.login) == nil {
            launchAtLogin = false
        } else {
            launchAtLogin = defaults.bool(forKey: Key.login)
        }
        // Keep a saved temperature that was below the floor from coming back as 1200 K.
        if let stored = defaults.object(forKey: Key.day) as? Double, stored != daytimeK {
            defaults.set(daytimeK, forKey: Key.day)
        }
        if let stored = defaults.object(forKey: Key.sunset) as? Double, stored != sunsetK {
            defaults.set(sunsetK, forKey: Key.sunset)
        }
        if let stored = defaults.object(forKey: Key.bed) as? Double, stored != bedtimeK {
            defaults.set(bedtimeK, forKey: Key.bed)
        }
        syncLoginStatus()

        location.onPlace = { [weak self] name, place in
            Task { @MainActor in
                self?.applyPlace(name, place.coordinate.latitude, place.coordinate.longitude)
            }
        }
        location.onFailure = { [weak self] message in
            Task { @MainActor in
                self?.isSearching = false
                self?.notice = message
            }
        }
    }

    var points: ColorPoints {
        ColorPoints(daytime: daytimeK, sunset: sunsetK, bedtime: bedtimeK)
    }

    var presetName: String { points.presetName }

    var sliderKelvin: Double {
        get {
            switch band {
            case .daytime: return daytimeK
            case .sunset: return sunsetK
            case .bedtime: return bedtimeK
            }
        }
        set {
            let stepped = ColorPoints.clampedKelvin(newValue)
            switch band {
            case .daytime: daytimeK = stepped
            case .sunset: sunsetK = stepped
            case .bedtime: bedtimeK = stepped
            }
            persist()
            refresh()
        }
    }

    func start() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.gamma.restore()
                self?.refresh()
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.gamma.restore()
                self?.refresh()
            }
        }
    }

    func shutdown() {
        timer?.invalidate()
        gamma.restore()
    }

    func applyPreset(named name: String) {
        guard let preset = ColorPoints.presets.first(where: { $0.name == name }) else { return }
        daytimeK = preset.points.daytime
        sunsetK = preset.points.sunset
        bedtimeK = preset.points.bedtime
        persist()
        refresh()
    }

    func shiftWake(by minutes: Int) {
        wakeMinutes = (wakeMinutes + minutes + 24 * 60) % (24 * 60)
        persist()
        refresh()
    }

    func searchLocation() {
        notice = ""
        isSearching = true
        location.search(locationQuery)
    }

    func useCurrentLocation() {
        notice = ""
        isSearching = true
        location.requestCurrent()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else if SMAppService.mainApp.status != .notRegistered {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = enabled
            defaults.set(enabled, forKey: Key.login)
            syncLoginStatus()
        } catch {
            syncLoginStatus()
            loginNote = error.localizedDescription
        }
    }

    func pauseForAnHour() {
        pausedUntil = Date().addingTimeInterval(60 * 60)
        gamma.restore()
        refresh()
    }

    func resume() {
        pausedUntil = nil
        refresh()
    }

    var isPaused: Bool {
        if let pausedUntil, pausedUntil > Date() { return true }
        return false
    }

    func refresh() {
        defer { onUpdate?() }
        if let pausedUntil, pausedUntil <= Date() {
            self.pausedUntil = nil
        }
        guard let latitude, let longitude else {
            phase = .night
            title = "Set your location."
            detail = "Search for a city, or use the arrow for where you are."
            samples = []
            gamma.restore()
            return
        }
        let now = Date()
        let schedule = Schedule(
            points: points,
            wakeMinutes: wakeMinutes,
            latitude: latitude,
            longitude: longitude
        )
        let kelvin = schedule.kelvin(at: now)
        appliedKelvin = Int(kelvin.rounded())
        phase = ClockCopy.phase(now: now, latitude: latitude, longitude: longitude, timeZone: .current)
        title = phase.title
        if isPaused, let pausedUntil {
            let formatter = DateFormatter()
            formatter.timeStyle = .short
            detail = "Paused until \(formatter.string(from: pausedUntil))"
            gamma.restore()
        } else {
            detail = ClockCopy.detail(
                now: now,
                wakeMinutes: wakeMinutes,
                kelvin: appliedKelvin,
                latitude: latitude,
                longitude: longitude,
                timeZone: .current
            )
            gamma.apply(kelvin: kelvin)
            if let warning = gamma.lastError {
                notice = warning
            }
        }
        let cycle = schedule.cycle(containing: now)
        samples = schedule.samples(containing: now, count: 97)
        sunUp = cycle.sunUp.map { $0.lowerBound...$0.upperBound }
        nowFraction = cycle.fraction(now)
        let hours = cycle.daylight / 3600
        if abs(hours - hours.rounded()) < 0.15 {
            daylightLabel = "\(Int(hours.rounded())) sunlight hours"
        } else {
            daylightLabel = String(format: "%.1f sunlight hours", hours)
        }
    }

    var wakeLabel: String {
        let calendar = Calendar(identifier: .gregorian)
        var parts = calendar.dateComponents([.year, .month, .day], from: Date())
        parts.hour = wakeMinutes / 60
        parts.minute = wakeMinutes % 60
        let date = calendar.date(from: parts) ?? Date()
        let formatter = DateFormatter()
        formatter.dateFormat = "H:mm"
        return formatter.string(from: date)
    }

    private func applyPlace(_ name: String, _ latitude: Double, _ longitude: Double) {
        isSearching = false
        notice = ""
        placeName = name
        locationQuery = name
        self.latitude = latitude
        self.longitude = longitude
        persist()
        refresh()
    }

    private func persist() {
        defaults.set(daytimeK, forKey: Key.day)
        defaults.set(sunsetK, forKey: Key.sunset)
        defaults.set(bedtimeK, forKey: Key.bed)
        defaults.set(wakeMinutes, forKey: Key.wake)
        defaults.set(placeName, forKey: Key.place)
        if let latitude, let longitude {
            defaults.set(latitude, forKey: Key.lat)
            defaults.set(longitude, forKey: Key.lon)
        }
    }

    private func syncLoginStatus() {
        switch SMAppService.mainApp.status {
        case .requiresApproval:
            launchAtLogin = true
            loginNote = "Allow Daylight in System Settings → General → Login Items."
        case .enabled:
            launchAtLogin = true
            loginNote = ""
        case .notRegistered, .notFound:
            if defaults.object(forKey: Key.login) == nil {
                launchAtLogin = false
            }
            loginNote = ""
        @unknown default:
            loginNote = ""
        }
    }

    private enum Key {
        static let day = "daytimeK"
        static let sunset = "sunsetK"
        static let bed = "bedtimeK"
        static let wake = "wakeMinutes"
        static let place = "placeName"
        static let lat = "latitude"
        static let lon = "longitude"
        static let login = "launchAtLogin"
    }
}
