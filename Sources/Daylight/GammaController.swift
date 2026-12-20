import CoreGraphics
import Darwin
import DaylightCore
import Foundation

/// Writes a white-point shift into each display's gamma table, composed on top of
/// the table macOS had loaded (so a color profile's gamma is preserved).
final class GammaController {
    private struct SavedTable {
        var red: [CGGammaValue]
        var green: [CGGammaValue]
        var blue: [CGGammaValue]
    }

    /// First table captured for a display UUID, with a cloned white-point scale
    /// divided back out. Screen changes compose against this instead of reading
    /// back a table Daylight already wrote. A profile change made while Daylight
    /// is running is picked up on the next launch.
    private var originals: [String: SavedTable] = [:]
    private var keyCache: [CGDirectDisplayID: String] = [:]
    private var scratchRed: [CGGammaValue] = []
    private var scratchGreen: [CGGammaValue] = []
    private var scratchBlue: [CGGammaValue] = []
    private var readRed = [CGGammaValue](repeating: 0, count: 256)
    private var readGreen = [CGGammaValue](repeating: 0, count: 256)
    private var readBlue = [CGGammaValue](repeating: 0, count: 256)
    private var appliedGains: RGBGains?
    private var appliedIDs: [CGDirectDisplayID] = []
    private var ignoreDisplayChangesUntil = Date.distantPast
    private(set) var lastError: String?

    var isShifting: Bool { appliedGains != nil }

    /// A table write can post a screen-parameter notification. That echo is not a new display change.
    var recentlyWroteTable: Bool { Date() < ignoreDisplayChangesUntil }

    /// True when a display was added, removed, or given a new ID since the last successful write.
    var displaySetChanged: Bool {
        guard isShifting else { return false }
        return Self.onlineDisplays() != appliedIDs
    }

    func apply(kelvin: Double, force: Bool = false) {
        let gains = WhitePoint.gains(kelvin: kelvin)
        let ids = Self.onlineDisplays()
        if !force, lastError == nil, gains == appliedGains, ids == appliedIDs { return }
        if ids != appliedIDs { keyCache.removeAll(keepingCapacity: true) }
        markWrote()

        var failed = false
        for id in ids {
            let original = originalTable(for: id)
            let count = original.red.count
            if scratchRed.count != count {
                scratchRed = [CGGammaValue](repeating: 0, count: count)
                scratchGreen = [CGGammaValue](repeating: 0, count: count)
                scratchBlue = [CGGammaValue](repeating: 0, count: count)
            }
            for index in 0..<count {
                scratchRed[index] = compose(original.red[index], gain: gains.red)
                scratchGreen[index] = compose(original.green[index], gain: gains.green)
                scratchBlue[index] = compose(original.blue[index], gain: gains.blue)
            }
            if !write(red: scratchRed, green: scratchGreen, blue: scratchBlue, to: id) { failed = true }
        }
        if failed {
            lastError = "This display ignored the color change."
            appliedGains = nil
            appliedIDs = []
        } else {
            lastError = nil
            appliedGains = gains
            appliedIDs = ids
        }
    }

    func restore() {
        markWrote()
        keyCache.removeAll(keepingCapacity: true)
        for id in Self.onlineDisplays() {
            guard let table = originals[key(for: id)] else { continue }
            _ = write(red: table.red, green: table.green, blue: table.blue, to: id)
        }
        appliedGains = nil
        appliedIDs = []
    }

    /// The tint is still what we wrote. A cleared or replaced table returns false.
    func liveTableMatches(kelvin: Double) -> Bool {
        guard lastError == nil, let appliedGains else { return false }
        let gains = WhitePoint.gains(kelvin: kelvin)
        let ids = Self.onlineDisplays()
        guard gains == appliedGains, ids == appliedIDs else { return false }
        for id in ids {
            guard let original = originals[key(for: id)],
                  let count = readLiveSamples(for: id),
                  count == original.red.count,
                  count > 1 else { return false }
            let mid = count / 2
            let last = count - 1
            for index in [mid, last] {
                if !close(readRed[index], compose(original.red[index], gain: gains.red)) { return false }
                if !close(readGreen[index], compose(original.green[index], gain: gains.green)) { return false }
                if !close(readBlue[index], compose(original.blue[index], gain: gains.blue)) { return false }
            }
        }
        return true
    }

    private func markWrote() {
        ignoreDisplayChangesUntil = Date().addingTimeInterval(0.35)
    }

    private func close(_ live: CGGammaValue, _ expected: CGGammaValue) -> Bool {
        abs(Double(live) - Double(expected)) < 0.02
    }

    private func originalTable(for id: CGDirectDisplayID) -> SavedTable {
        let displayKey = key(for: id)
        if let saved = originals[displayKey] { return saved }
        let table: SavedTable
        if let live = readTable(for: id) {
            table = withoutClonedTint(live)
        } else {
            let capacity = 256
            let identity = (0..<capacity).map { CGGammaValue(Double($0) / Double(capacity - 1)) }
            table = SavedTable(red: identity, green: identity, blue: identity)
        }
        originals[displayKey] = table
        return table
    }

    /// A second display often appears already wearing the tint of the screen
    /// Daylight was driving. That inherited ramp is not its original table.
    private func withoutClonedTint(_ live: SavedTable) -> SavedTable {
        let recovered = GammaRamp(
            red: live.red.map(Double.init),
            green: live.green.map(Double.init),
            blue: live.blue.map(Double.init)
        ).withoutClonedTint(applied: appliedGains)
        return SavedTable(
            red: recovered.red.map { CGGammaValue($0) },
            green: recovered.green.map { CGGammaValue($0) },
            blue: recovered.blue.map { CGGammaValue($0) }
        )
    }

    private func readLiveSamples(for id: CGDirectDisplayID) -> Int? {
        let capacity = readRed.count
        var count: UInt32 = 0
        let error = readRed.withUnsafeMutableBufferPointer { redPointer in
            readGreen.withUnsafeMutableBufferPointer { greenPointer in
                readBlue.withUnsafeMutableBufferPointer { bluePointer in
                    CGGetDisplayTransferByTable(
                        id,
                        UInt32(capacity),
                        redPointer.baseAddress,
                        greenPointer.baseAddress,
                        bluePointer.baseAddress,
                        &count
                    )
                }
            }
        }
        guard error == .success, count > 1 else { return nil }
        return Int(count)
    }

    private func readTable(for id: CGDirectDisplayID) -> SavedTable? {
        guard let count = readLiveSamples(for: id) else { return nil }
        return SavedTable(
            red: Array(readRed.prefix(count)),
            green: Array(readGreen.prefix(count)),
            blue: Array(readBlue.prefix(count))
        )
    }

    private func write(red: [CGGammaValue], green: [CGGammaValue], blue: [CGGammaValue], to id: CGDirectDisplayID) -> Bool {
        let error = red.withUnsafeBufferPointer { redPointer in
            green.withUnsafeBufferPointer { greenPointer in
                blue.withUnsafeBufferPointer { bluePointer in
                    CGSetDisplayTransferByTable(
                        id,
                        UInt32(red.count),
                        redPointer.baseAddress,
                        greenPointer.baseAddress,
                        bluePointer.baseAddress
                    )
                }
            }
        }
        return error == .success
    }

    private func compose(_ sample: CGGammaValue, gain: Double) -> CGGammaValue {
        CGGammaValue(min(1, max(0, Double(sample) * gain)))
    }

    /// The Command Line Tools SDK does not declare CGDisplayCreateUUIDFromDisplayID.
    /// The symbol is on macOS 10.15 and later, and it stays stable when a display's
    /// ID changes after wake. Vendor, model, serial, and unit are the fallback.
    private func key(for id: CGDirectDisplayID) -> String {
        if let cached = keyCache[id] { return cached }
        let resolved: String
        if let uuid = Self.displayUUID?(id)?.takeRetainedValue() {
            resolved = CFUUIDCreateString(nil, uuid) as String
        } else {
            resolved = "\(CGDisplayVendorNumber(id)).\(CGDisplayModelNumber(id)).\(CGDisplaySerialNumber(id)).\(CGDisplayUnitNumber(id))"
        }
        keyCache[id] = resolved
        return resolved
    }

    private static let displayUUID: (@convention(c) (UInt32) -> Unmanaged<CFUUID>?)? = {
        // The symbol lives outside the CoreGraphics image the SDK stubs, so the
        // framework handle does not see it. RTLD_DEFAULT searches the process.
        let defaultSearch = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let symbol = dlsym(defaultSearch, "CGDisplayCreateUUIDFromDisplayID") else { return nil }
        return unsafeBitCast(symbol, to: (@convention(c) (UInt32) -> Unmanaged<CFUUID>?).self)
    }()

    private static func onlineDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).filter { CGDisplayMirrorsDisplay($0) == 0 }
    }
}
