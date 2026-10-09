import AppKit
import DaylightCore

enum MenuIcon {
    private static var cache: [SkyPhase: NSImage] = [:]

    /// One template image per phase. SF Symbols are already in the process,
    /// and the cache is four small bitmaps, so this does not move the panel's footprint.
    static func image(for phase: SkyPhase) -> NSImage {
        if let cached = cache[phase] { return cached }
        let side = NSStatusBar.system.thickness
        let canvas = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            draw(phase, in: rect)
            return true
        }
        canvas.isTemplate = true
        canvas.accessibilityDescription = phase.title
        cache[phase] = canvas
        return canvas
    }

    private static func draw(_ phase: SkyPhase, in rect: CGRect) {
        let name: String
        switch phase {
        case .night: name = "moon"
        case .rising: name = "sunrise"
        case .day: name = "sun.max"
        case .setting: name = "sunset"
        }
        let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: phase.title)?
            .withSymbolConfiguration(configuration) else { return }
        let symbolSize = symbol.size
        let origin = NSPoint(
            x: rect.midX - symbolSize.width / 2,
            y: rect.midY - symbolSize.height / 2
        )
        symbol.draw(
            in: NSRect(origin: origin, size: symbolSize),
            from: .zero,
            operation: .sourceOver,
            fraction: 1
        )
    }
}
