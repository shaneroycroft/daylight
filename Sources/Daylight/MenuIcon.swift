import AppKit

enum MenuIcon {
    /// Outline of a left half-moon. Template black, so the menu bar tints it.
    static func image() -> NSImage {
        let side = NSStatusBar.system.thickness
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(in: context, rect: rect)
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func draw(in context: CGContext, rect: CGRect) {
        // The flat edge sits right of center so the half-disk's weight lands on the slot.
        let radius = rect.height * 0.28
        let center = CGPoint(x: rect.midX + radius * 0.42, y: rect.midY)
        let path = CGMutablePath()
        path.addArc(
            center: center,
            radius: radius,
            startAngle: .pi / 2,
            endAngle: .pi * 3 / 2,
            clockwise: false
        )
        path.closeSubpath()
        context.setStrokeColor(NSColor.black.cgColor)
        context.setLineWidth(max(1.35, rect.height * 0.068))
        context.setLineJoin(.round)
        context.setLineCap(.round)
        context.addPath(path)
        context.strokePath()
    }
}
