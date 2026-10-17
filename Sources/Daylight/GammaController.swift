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

    /// First table captured for a display UUID. Screen changes compose against
    /// this instead of reading back a table Daylight already wrote. A profile
    /// change made while Daylight is running is picked up on the next launch.
    private var originals: [String: SavedTable] = [:]
    private var appliedGains: RGBGains?
    private var appliedIDs: [CGDirectDisplayID] = []
    private(set) var lastError: String?

    var isShifting: Bool { appliedGains != nil }

    func apply(kelvin: Double, force: Bool = false) {
        let gains = WhitePoint.gains(kelvin: kelvin)
        let ids = Self.onlineDisplays()
        if !force, lastError == nil, gains == appliedGains, ids == appliedIDs { return }

        var failed = false
        for id in ids {
            let original = originalTable(for: id)
            var red = [CGGammaValue](repeating: 0, count: original.red.count)
            var green = [CGGammaValue](repeating: 0, count: original.green.count)
            var blue = [CGGammaValue](repeating: 0, count: original.blue.count)
            for index in original.red.indices {
                red[index] = compose(original.red[index], gain: gains.red)
                green[index] = compose(original.green[index], gain: gains.green)
                blue[index] = compose(original.blue[index], gain: gains.blue)
            }
            if !write(red: red, green: green, blue: blue, to: id) { failed = true }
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
        for id in Self.onlineDisplays() {
            guard let table = originals[key(for: id)] else { continue }
            _ = write(red: table.red, green: table.green, blue: table.blue, to: id)
        }
        appliedGains = nil
        appliedIDs = []
    }

    private func originalTable(for id: CGDirectDisplayID) -> SavedTable {
        let displayKey = key(for: id)
        if let saved = originals[displayKey] { return saved }
        let capacity = 256
        var red = [CGGammaValue](repeating: 0, count: capacity)
        var green = [CGGammaValue](repeating: 0, count: capacity)
        var blue = [CGGammaValue](repeating: 0, count: capacity)
        var count: UInt32 = 0
        let error = red.withUnsafeMutableBufferPointer { redPointer in
            green.withUnsafeMutableBufferPointer { greenPointer in
                blue.withUnsafeMutableBufferPointer { bluePointer in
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
        let table: SavedTable
        if error == .success, count > 1 {
            table = SavedTable(
                red: Array(red.prefix(Int(count))),
                green: Array(green.prefix(Int(count))),
                blue: Array(blue.prefix(Int(count)))
            )
        } else {
            let identity = (0..<capacity).map { CGGammaValue(Double($0) / Double(capacity - 1)) }
            table = SavedTable(red: identity, green: identity, blue: identity)
        }
        originals[displayKey] = table
        return table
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
        if let uuid = Self.displayUUID?(id)?.takeRetainedValue() {
            return CFUUIDCreateString(nil, uuid) as String
        }
        return "\(CGDisplayVendorNumber(id)).\(CGDisplayModelNumber(id)).\(CGDisplaySerialNumber(id)).\(CGDisplayUnitNumber(id))"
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
