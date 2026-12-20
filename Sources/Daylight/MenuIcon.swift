import AppKit
import DaylightCore

enum MenuIcon {
    private static var cache: [SkyPhase: NSImage] = [:]

    /// One template image per phase. SF Symbols are already in the process,
    /// and the cache is four small bitmaps, so this does not move the panel's footprint.
    static func image(for phase: SkyPhase) -> NSImage {
        if let cached = cache[phase] { return cached }
        let side = NSStatusBar.system.thickness
        let symbol = fittedSymbol(named: symbolName(for: phase), targetHeight: inkHeight, maxWidth: side - 2)
        let canvas = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            draw(symbol, in: rect)
            return true
        }
        canvas.isTemplate = true
        canvas.accessibilityDescription = phase.title
        cache[phase] = canvas
        return canvas
    }

    /// Wi-Fi, Spotlight, and Control Center are about 13 pt of ink in the menu bar.
    /// Match that height and rest every phase on the same bottom edge.
    private static let inkHeight: CGFloat = 13

    private static func symbolName(for phase: SkyPhase) -> String {
        switch phase {
        case .night: return "moon"
        case .rising: return "sunrise"
        case .day: return "sun.max"
        case .setting: return "sunset"
        }
    }

    private static func draw(_ symbol: MeasuredSymbol?, in rect: CGRect) {
        guard let symbol else { return }
        let ink = symbol.ink
        let baseline = (rect.height - inkHeight) / 2
        let origin = NSPoint(
            x: rect.midX - ink.midX,
            y: rect.minY + baseline - ink.minY
        )
        symbol.image.draw(
            in: NSRect(origin: origin, size: symbol.image.size),
            from: .zero,
            operation: .sourceOver,
            fraction: 1
        )
    }

    private struct MeasuredSymbol {
        var image: NSImage
        /// Opaque pixels, in the image's own points. Origin is the bottom left.
        var ink: NSRect
    }

    /// Largest symbol whose ink fits the target height and the status slot.
    private static func fittedSymbol(named name: String, targetHeight: CGFloat, maxWidth: CGFloat) -> MeasuredSymbol? {
        var low: CGFloat = 10
        var high: CGFloat = 26
        var best: MeasuredSymbol?
        for _ in 0..<12 {
            let pointSize = (low + high) / 2
            guard let measured = measure(name, pointSize: pointSize) else { return best }
            if measured.ink.width <= maxWidth, measured.ink.height <= targetHeight + 0.25 {
                best = measured
                low = pointSize
            } else {
                high = pointSize
            }
        }
        return best
    }

    private static func measure(_ name: String, pointSize: CGFloat) -> MeasuredSymbol? {
        autoreleasepool {
            let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
            guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration) else { return nil }
            let size = symbol.size
            let scale: CGFloat = 4
            let pixelsWide = max(1, Int((size.width * scale).rounded(.up)))
            let pixelsHigh = max(1, Int((size.height * scale).rounded(.up)))
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixelsWide,
                pixelsHigh: pixelsHigh,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else { return nil }
            rep.size = size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            symbol.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()

            guard let data = rep.bitmapData else { return nil }
            let bytesPerRow = rep.bytesPerRow
            let bytesPerPixel = max(4, rep.bitsPerPixel / 8)
            let alphaThreshold: UInt8 = 38 // ~0.15 * 255

            var minX = pixelsWide
            var minY = pixelsHigh
            var maxX = -1
            var maxY = -1
            for y in 0..<pixelsHigh {
                let rowOffset = y * bytesPerRow
                for x in 0..<pixelsWide {
                    if data[rowOffset + x * bytesPerPixel + 3] > alphaThreshold {
                        if x < minX { minX = x }
                        if x > maxX { maxX = x }
                        if y < minY { minY = y }
                        if y > maxY { maxY = y }
                    }
                }
            }
            guard maxX >= 0 else { return nil }
            // Bitmap rows run top-down. Convert to AppKit's bottom-left origin.
            let ink = NSRect(
                x: CGFloat(minX) / scale,
                y: size.height - CGFloat(maxY + 1) / scale,
                width: CGFloat(maxX - minX + 1) / scale,
                height: CGFloat(maxY - minY + 1) / scale
            )
            return MeasuredSymbol(image: symbol, ink: ink)
        }
    }
}
