import CoreGraphics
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

    private var originals: [CGDirectDisplayID: SavedTable] = [:]
    private(set) var lastError: String?

    func apply(kelvin: Double) {
        let gains = WhitePoint.gains(kelvin: kelvin)
        var failed = false
        for id in Self.onlineDisplays() {
            let original = originalTable(for: id)
            var red = [CGGammaValue](repeating: 0, count: original.red.count)
            var green = [CGGammaValue](repeating: 0, count: original.green.count)
            var blue = [CGGammaValue](repeating: 0, count: original.blue.count)
            for index in original.red.indices {
                red[index] = compose(original.red[index], gain: gains.red)
                green[index] = compose(original.green[index], gain: gains.green)
                blue[index] = compose(original.blue[index], gain: gains.blue)
            }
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
            if error != .success { failed = true }
        }
        lastError = failed ? "This display ignored the color change." : nil
    }

    func restore() {
        for (id, table) in originals {
            _ = table.red.withUnsafeBufferPointer { red in
                table.green.withUnsafeBufferPointer { green in
                    table.blue.withUnsafeBufferPointer { blue in
                        CGSetDisplayTransferByTable(
                            id,
                            UInt32(table.red.count),
                            red.baseAddress,
                            green.baseAddress,
                            blue.baseAddress
                        )
                    }
                }
            }
        }
        originals.removeAll()
    }

    private func originalTable(for id: CGDirectDisplayID) -> SavedTable {
        if let saved = originals[id] { return saved }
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
        originals[id] = table
        return table
    }

    private func compose(_ sample: CGGammaValue, gain: Double) -> CGGammaValue {
        CGGammaValue(min(1, max(0, Double(sample) * gain)))
    }

    private static func onlineDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).filter { CGDisplayMirrorsDisplay($0) == 0 }
    }
}
