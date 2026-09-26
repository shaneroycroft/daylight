import AppKit

enum MenuIcon {
    /// Drawn in the rect AppKit asks for, so the status item gets the whole sun rather than a corner of it.
    static func image(kelvin: Double, sunUp: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(in: context, rect: rect, kelvin: kelvin, sunUp: sunUp)
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func draw(in context: CGContext, rect: CGRect, kelvin: Double, sunUp: Bool) {
        let warmth = min(1, max(0, (6500 - kelvin) / (6500 - 1200)))
        let sky = NSColor(
            calibratedRed: 0.45 + 0.28 * warmth,
            green: 0.72 - 0.22 * warmth,
            blue: 0.90 - 0.42 * warmth,
            alpha: 1
        ).cgColor
        let sun = NSColor(
            calibratedRed: 0.98,
            green: 0.78 - 0.36 * warmth,
            blue: 0.22 - 0.08 * warmth,
            alpha: 1
        ).cgColor

        context.saveGState()
        context.setFillColor(sky)
        context.fillEllipse(in: rect.insetBy(dx: rect.width * 0.04, dy: rect.height * 0.04))

        if sunUp {
            context.setFillColor(sun)
            let diameter = rect.width * 0.42
            context.fillEllipse(in: CGRect(
                x: rect.midX - diameter * 0.15,
                y: rect.midY - diameter * 0.05,
                width: diameter,
                height: diameter
            ))
            context.setFillColor(NSColor.white.withAlphaComponent(0.96).cgColor)
            let clouds: [CGRect] = [
                CGRect(x: rect.minX + rect.width * 0.14, y: rect.minY + rect.height * 0.22, width: rect.width * 0.36, height: rect.height * 0.30),
                CGRect(x: rect.minX + rect.width * 0.32, y: rect.minY + rect.height * 0.30, width: rect.width * 0.32, height: rect.height * 0.28),
                CGRect(x: rect.minX + rect.width * 0.48, y: rect.minY + rect.height * 0.20, width: rect.width * 0.36, height: rect.height * 0.30),
            ]
            for cloud in clouds {
                context.fillEllipse(in: cloud)
            }
        } else {
            context.setFillColor(NSColor.white.cgColor)
            let moon = rect.insetBy(dx: rect.width * 0.26, dy: rect.height * 0.26)
            context.fillEllipse(in: moon)
            context.setFillColor(sky)
            context.fillEllipse(in: moon.offsetBy(dx: rect.width * 0.14, dy: rect.height * 0.06))
        }
        context.restoreGState()
    }
}
