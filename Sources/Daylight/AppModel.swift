import AppKit
import CoreLocation
import DaylightCore
import Foundation
import ServiceManagement

final class AppModel {
    var daytimeK: Double
    var sunsetK: Double
    var bedtimeK: Double
    var wakeMinutes: Int
    var warmNotBeforeMinutes: Int
    var band: Band = .daytime
    var latitude: Double?
    var longitude: Double?
    var placeName: String
    var locationQuery: String
    var launchAtLogin: Bool
    var loginNote: String = ""
    var notice: String = ""
    var isSearching = false

    var phase: SkyPhase = .night
    var title = "Set your location."
    var detail = "Search for a city, or use the arrow for where you are."
    var appliedKelvin = 6500
    var samples: [Double] = []
    var sunUp: [ClosedRange<Double>] = []
    var axisLabels: [(fraction: Double, text: String)] = []
    var daylightLabel = ""
    var nowFraction: Double = 0
    var pausedUntil: Date?
    var skippedBundleIDs: [String]
    var nudgeOffset: Double = 0

    let gamma = GammaController()
    var onUpdate: (() -> Void)?
    private(set) var followsDevice: Bool
    private(set) var lastOtherBundleID: String?
    private(set) var lastOtherName: String?
    private(set) var hold: ScreenHoldKind = .none
    private(set) var panelOpen = false
    private(set) var previewKelvin: Double?
    private var nudgeUntil: Date?

    private var locationService: LocationService?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var appObservers: [NSObjectProtocol] = []
    private var timer: Timer?
    private var screenWatch: Task<Void, Never>?
    private var spaceFollowUp: Task<Void, Never>?
    private var lastScreenWatch = Date.distantPast
    private var lastSpaceRewrite = Date.distantPast
    /// Corrective gamma writes in the current video burst. A write that does not stick must not repeat.
    private var gammaCorrections = 0
    private let defaults = UserDefaults.standard
    private let clock = DateFormatter()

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

    enum ScreenHoldKind: Equatable {
        case none
        case app(String)
    }

    init() {
        daytimeK = ColorPoints.clampedKelvin(defaults.object(forKey: Key.day) as? Double ?? 6500)
        sunsetK = ColorPoints.clampedKelvin(defaults.object(forKey: Key.sunset) as? Double ?? 3400)
        bedtimeK = ColorPoints.clampedKelvin(defaults.object(forKey: Key.bed) as? Double ?? ColorPoints.recommended.bedtime)
        wakeMinutes = defaults.object(forKey: Key.wake) as? Int ?? 8 * 60
        warmNotBeforeMinutes = defaults.object(forKey: Key.warm) as? Int ?? 17 * 60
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
        followsDevice = defaults.bool(forKey: Key.follows)
        skippedBundleIDs = defaults.stringArray(forKey: Key.skipped) ?? []
        clock.timeStyle = .short
        clock.dateStyle = .none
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
        // Recommended bedtime moved from 1900 K to 2300 K. Lift a saved copy of
        // that preset once. A bedtime chosen by hand, including 1900 K, stays.
        if !defaults.bool(forKey: Key.bedtimeLift) {
            if daytimeK == 6500, sunsetK == 3400, bedtimeK == 1900 {
                bedtimeK = ColorPoints.recommended.bedtime
                defaults.set(bedtimeK, forKey: Key.bed)
            }
            defaults.set(true, forKey: Key.bedtimeLift)
        }
        syncLoginStatus()
    }

    deinit {
        removeObservers()
    }

    var points: ColorPoints {
        ColorPoints(daytime: daytimeK, sunset: sunsetK, bedtime: bedtimeK)
    }

    var presetName: String { points.presetName }

    var isPaused: Bool {
        if let pausedUntil, pausedUntil > Date() { return true }
        return false
    }

    var sliderKelvin: Double {
        get {
            switch band {
            case .daytime: return daytimeK
            case .sunset: return sunsetK
            case .bedtime: return bedtimeK
            }
        }
        set {
            setBandKelvin(newValue)
            persist()
            refresh()
        }
    }

    func previewSlider(_ value: Double) {
        let stepped = setBandKelvin(value)
        previewKelvin = stepped
        refresh()
    }

    func commitSlider(_ value: Double) {
        _ = setBandKelvin(value)
        previewKelvin = nil
        persist()
        refresh()
    }

    func endPreview() {
        guard previewKelvin != nil else { return }
        previewKelvin = nil
        persist()
        refresh()
    }

    func start() {
        removeObservers()
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.gamma.restore()
                if self.followsDevice { self.ensureLocation().refreshIfAuthorized() }
                self.rememberOtherApp()
                self.hold = self.makeHold()
                self.refresh()
            },
            workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                self?.noteFrontmostApp()
            },
            workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.noteSpaceChange()
            },
        ]
        appObservers = [
            NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.noteScreenParameters()
            }
        ]
        rememberOtherApp()
        hold = makeHold()
        refresh()
    }

    func shutdown() {
        removeObservers()
        timer?.invalidate()
        timer = nil
        screenWatch?.cancel()
        spaceFollowUp?.cancel()
        previewKelvin = nil
        locationService = nil
        gamma.restore()
    }

    func setPanelOpen(_ open: Bool) {
        guard panelOpen != open else { return }
        panelOpen = open
        if !open {
            if previewKelvin != nil {
                previewKelvin = nil
                persist()
            }
            samples = []
            sunUp = []
            axisLabels = []
            daylightLabel = ""
        }
        refresh()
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
        if nudgeOffset != 0 {
            nudgeUntil = nextWakeDate(after: Date())
        }
        persist()
        refresh()
    }

    func shiftWarmNotBefore(by minutes: Int) {
        warmNotBeforeMinutes = (warmNotBeforeMinutes + minutes + 24 * 60) % (24 * 60)
        persist()
        refresh()
    }

    func searchLocation() {
        notice = ""
        isSearching = true
        onUpdate?()
        ensureLocation().search(locationQuery)
    }

    func useCurrentLocation() {
        notice = ""
        isSearching = true
        onUpdate?()
        ensureLocation().requestCurrent()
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
        beginPause(until: Date().addingTimeInterval(60 * 60))
    }

    func pauseUntilSunrise() {
        guard let schedule = makeSchedule(), let sunrise = schedule.nextSunrise(after: Date()) else { return }
        beginPause(until: sunrise)
    }

    func pauseUntilWake() {
        beginPause(until: nextWakeDate(after: Date()))
    }

    var sunrisePauseAvailable: Bool {
        makeSchedule()?.nextSunrise(after: Date()) != nil
    }

    func resume() {
        pausedUntil = nil
        refresh()
    }

    /// Scroll up (positive steps) warms the screen. The offset clears at the next wake.
    func nudge(steps: Int) {
        guard steps != 0, !isPaused else { return }
        let now = Date()
        let base = makeSchedule()?.kelvin(at: now) ?? ColorPoints.maximumKelvin
        let target = clamped(base + nudgeOffset - Double(steps) * 50)
        let nextOffset = min(2_000, max(-2_000, target - base))
        nudgeOffset = abs(nextOffset) < 1 ? 0 : nextOffset
        nudgeUntil = nudgeOffset == 0 ? nil : nextWakeDate(after: now)
        refresh()
    }

    func resetNudge() {
        guard nudgeOffset != 0 else { return }
        nudgeOffset = 0
        nudgeUntil = nil
        refresh()
    }

    func addFrontmostApp() {
        guard let id = lastOtherBundleID, id != Bundle.main.bundleIdentifier else {
            notice = "Switch to an app, then add it."
            onUpdate?()
            return
        }
        if skippedBundleIDs.contains(id) {
            notice = "\(lastOtherName ?? "That app") is already skipped."
            onUpdate?()
            return
        }
        skippedBundleIDs.append(id)
        notice = ""
        persist()
        hold = makeHold()
        refresh()
    }

    func removeSkipped(_ bundleID: String) {
        skippedBundleIDs.removeAll { $0 == bundleID }
        persist()
        hold = makeHold()
        refresh()
    }

    func appName(for bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return bundleID
        }
        return FileManager.default.displayName(atPath: url.path)
    }

    func menuTitle() -> String {
        if isPaused, let pausedUntil {
            return "Paused until \(clock.string(from: pausedUntil))"
        }
        if case .app(let name) = hold {
            return "Holding for \(name)"
        }
        guard latitude != nil else { return "Set your location" }
        let kelvin = "Now \(appliedKelvin) K"
        let nudged = nudgeOffset == 0 ? kelvin : "\(kelvin), nudged"
        guard let schedule = makeSchedule(), let change = schedule.upcomingChange(after: Date()) else {
            return nudged
        }
        return "\(nudged) · \(change.label) at \(clock.string(from: change.date))"
    }

    func refresh(forceGamma: Bool = false) {
        defer {
            onUpdate?()
            armTimer()
        }
        let now = Date()
        if let pausedUntil, pausedUntil <= now {
            self.pausedUntil = nil
        }
        clearNudgeIfExpired(at: now)
        guard let schedule = makeSchedule() else {
            phase = .night
            title = "Set your location."
            detail = "Search for a city, or use the arrow for where you are."
            samples = []
            sunUp = []
            axisLabels = []
            if let previewKelvin, !isPaused, hold == .none {
                gamma.apply(kelvin: previewKelvin, force: forceGamma)
            } else if gamma.isShifting {
                gamma.restore()
            }
            return
        }
        let scheduledKelvin = clamped(schedule.kelvin(at: now) + nudgeOffset)
        let activeKelvin = previewKelvin ?? scheduledKelvin
        appliedKelvin = Int(scheduledKelvin.rounded())
        phase = ClockCopy.phase(
            now: now,
            latitude: schedule.latitude,
            longitude: schedule.longitude,
            timeZone: .current
        )
        title = phase.title
        if isPaused, let pausedUntil {
            detail = "Paused until \(clock.string(from: pausedUntil))"
            if gamma.isShifting { gamma.restore() }
        } else if hold != .none {
            detail = holdDetail()
            if gamma.isShifting { gamma.restore() }
        } else if let previewKelvin {
            detail = "Previewing \(band.label.lowercased()): \(Int(previewKelvin.rounded()))K"
            gamma.apply(kelvin: activeKelvin, force: forceGamma)
            if let warning = gamma.lastError {
                notice = warning
            }
        } else {
            detail = ClockCopy.detail(
                now: now,
                wakeMinutes: wakeMinutes,
                kelvin: appliedKelvin,
                latitude: schedule.latitude,
                longitude: schedule.longitude,
                timeZone: .current
            )
            if nudgeOffset != 0 { detail += " · nudged" }
            gamma.apply(kelvin: activeKelvin, force: forceGamma)
            if let warning = gamma.lastError {
                notice = warning
            }
        }
        guard panelOpen else { return }
        let cycle = schedule.cycle(containing: now)
        samples = schedule.samples(containing: now, count: 97)
        sunUp = cycle.sunUp.map { $0.lowerBound...$0.upperBound }
        nowFraction = cycle.fraction(now)
        let midDate = cycle.start.addingTimeInterval(cycle.end.timeIntervalSince(cycle.start) / 2)
        axisLabels = [
            (0.0, clock.string(from: cycle.start)),
            (0.5, clock.string(from: midDate)),
        ]
        let hours = cycle.daylight / 3600
        if abs(hours - hours.rounded()) < 0.15 {
            daylightLabel = "\(Int(hours.rounded())) sunlight hours"
        } else {
            daylightLabel = String(format: "%.1f sunlight hours", hours)
        }
    }

    var wakeLabel: String { clockLabel(wakeMinutes) }
    var warmLabel: String { clockLabel(warmNotBeforeMinutes) }

    @discardableResult
    private func setBandKelvin(_ value: Double) -> Double {
        let stepped = ColorPoints.clampedKelvin(value)
        switch band {
        case .daytime: daytimeK = stepped
        case .sunset: sunsetK = stepped
        case .bedtime: bedtimeK = stepped
        }
        return stepped
    }

    private func ensureLocation() -> LocationService {
        if let locationService { return locationService }
        let service = LocationService()
        service.onPlace = { [weak self] name, place, follows in
            self?.applyPlace(name, place.coordinate.latitude, place.coordinate.longitude, followsDevice: follows)
        }
        service.onFailure = { [weak self] message in
            guard let self else { return }
            self.isSearching = false
            self.notice = message
            if !self.followsDevice { self.locationService = nil }
            self.onUpdate?()
        }
        locationService = service
        return service
    }

    private func removeObservers() {
        let workspace = NSWorkspace.shared.notificationCenter
        for token in workspaceObservers { workspace.removeObserver(token) }
        workspaceObservers.removeAll()
        for token in appObservers { NotificationCenter.default.removeObserver(token) }
        appObservers.removeAll()
    }

    private func beginPause(until date: Date) {
        pausedUntil = date
        previewKelvin = nil
        gamma.restore()
        refresh()
    }

    private func makeSchedule() -> Schedule? {
        guard let latitude, let longitude else { return nil }
        return Schedule(
            points: points,
            wakeMinutes: wakeMinutes,
            latitude: latitude,
            longitude: longitude,
            warmNotBeforeMinutes: warmNotBeforeMinutes
        )
    }

    private func noteFrontmostApp() {
        let previous = hold
        rememberOtherApp()
        hold = makeHold()
        if hold != previous { refresh() }
    }

    /// YouTube on an XDR display posts screen-parameter changes for the whole time
    /// a video plays, because the EDR headroom moves. Restoring and rewriting gamma
    /// on each one flashes the tint off and on. Read occasionally, and write only
    /// if macOS actually cleared the table.
    private func noteScreenParameters() {
        guard !gamma.recentlyWroteTable else { return }
        rememberOtherApp()
        let previous = hold
        hold = makeHold()
        if hold != previous || gamma.displaySetChanged {
            gammaCorrections = 0
            refresh()
            return
        }
        let now = Date()
        guard now.timeIntervalSince(lastScreenWatch) > 2 else { return }
        lastScreenWatch = now
        screenWatch?.cancel()
        screenWatch = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            self.correctClearedTint()
        }
    }

    /// A fullscreen video often changes spaces, and macOS can clear the gamma
    /// table when that happens. Write the current tint back once. A burst of
    /// space events must not rewrite on every one — each rewrite flashes the panel.
    private func noteSpaceChange() {
        rememberOtherApp()
        let previous = hold
        hold = makeHold()
        gammaCorrections = 0
        let now = Date()
        if hold != previous || now.timeIntervalSince(lastSpaceRewrite) > 1.5 {
            lastSpaceRewrite = now
            refresh(forceGamma: true)
        }
        spaceFollowUp?.cancel()
        spaceFollowUp = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            self.correctClearedTint()
        }
    }

    private func correctClearedTint() {
        if isPaused || hold != .none {
            if gamma.isShifting { gamma.restore() }
            return
        }
        guard let schedule = makeSchedule() else {
            if gamma.isShifting { gamma.restore() }
            return
        }
        let kelvin = previewKelvin ?? clamped(schedule.kelvin(at: Date()) + nudgeOffset)
        if gamma.liveTableMatches(kelvin: kelvin) {
            gammaCorrections = 0
            return
        }
        guard gammaCorrections < 1 else { return }
        gammaCorrections += 1
        gamma.apply(kelvin: kelvin, force: true)
    }

    private func rememberOtherApp() {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let id = app.bundleIdentifier,
              id != Bundle.main.bundleIdentifier else { return }
        lastOtherBundleID = id
        lastOtherName = app.localizedName ?? id
    }

    private func makeHold() -> ScreenHoldKind {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let id = app.bundleIdentifier,
              id != Bundle.main.bundleIdentifier,
              skippedBundleIDs.contains(id) else { return .none }
        return .app(app.localizedName ?? appName(for: id))
    }

    private func holdDetail() -> String {
        switch hold {
        case .app(let name):
            return "Holding the original color for \(name)."
        case .none:
            return detail
        }
    }

    private func clearNudgeIfExpired(at date: Date) {
        guard let nudgeUntil, date >= nudgeUntil else { return }
        nudgeOffset = 0
        self.nudgeUntil = nil
    }

    private func nextWakeDate(after date: Date) -> Date {
        let calendar = Calendar(identifier: .gregorian)
        let today = wakeInstant(on: date, calendar: calendar)
        if today > date { return today }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: date) ?? date.addingTimeInterval(86_400)
        return wakeInstant(on: tomorrow, calendar: calendar)
    }

    private func wakeInstant(on date: Date, calendar: Calendar) -> Date {
        var parts = calendar.dateComponents([.year, .month, .day], from: date)
        parts.hour = wakeMinutes / 60
        parts.minute = wakeMinutes % 60
        parts.second = 0
        return calendar.date(from: parts) ?? date
    }

    private func armTimer() {
        timer?.invalidate()
        let interval = nextTickInterval()
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            self?.refresh()
        }
        timer.tolerance = panelOpen || interval <= 30 ? 1 : min(30, interval / 10)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func nextTickInterval() -> TimeInterval {
        let now = Date()
        guard let schedule = makeSchedule() else { return 60 }
        let untilEvent = max(schedule.nextEvent(after: now).timeIntervalSince(now) + 0.4, 1)
        if let pausedUntil, pausedUntil > now {
            let untilPause = max(pausedUntil.timeIntervalSince(now) + 0.4, 1)
            if panelOpen { return min(30, untilPause) }
            return min(untilPause, 6 * 3600)
        }
        if panelOpen || schedule.isRamping(at: now) {
            return min(30, untilEvent)
        }
        return min(untilEvent, 6 * 3600)
    }

    private func clamped(_ value: Double) -> Double {
        min(ColorPoints.maximumKelvin, max(ColorPoints.minimumKelvin, value))
    }

    private func clockLabel(_ minutes: Int) -> String {
        let calendar = Calendar(identifier: .gregorian)
        var parts = calendar.dateComponents([.year, .month, .day], from: Date())
        parts.hour = minutes / 60
        parts.minute = minutes % 60
        parts.second = 0
        let date = calendar.date(from: parts) ?? Date()
        return clock.string(from: date)
    }

    private func applyPlace(_ name: String, _ latitude: Double, _ longitude: Double, followsDevice: Bool) {
        isSearching = false
        notice = ""
        placeName = name
        locationQuery = name
        self.latitude = latitude
        self.longitude = longitude
        self.followsDevice = followsDevice
        if !followsDevice { locationService = nil }
        persist()
        refresh()
    }

    private func persist() {
        defaults.set(daytimeK, forKey: Key.day)
        defaults.set(sunsetK, forKey: Key.sunset)
        defaults.set(bedtimeK, forKey: Key.bed)
        defaults.set(wakeMinutes, forKey: Key.wake)
        defaults.set(warmNotBeforeMinutes, forKey: Key.warm)
        defaults.set(placeName, forKey: Key.place)
        defaults.set(followsDevice, forKey: Key.follows)
        defaults.set(skippedBundleIDs, forKey: Key.skipped)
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
        static let warm = "warmNotBeforeMinutes"
        static let place = "placeName"
        static let lat = "latitude"
        static let lon = "longitude"
        static let login = "launchAtLogin"
        static let follows = "followsDevice"
        static let skipped = "skippedBundleIDs"
        static let bedtimeLift = "bedtimeLiftedFrom1900"
    }
}
