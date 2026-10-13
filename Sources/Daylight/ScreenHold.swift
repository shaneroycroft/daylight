import AppKit
import CoreGraphics

enum ScreenHold {
    /// True when an on-screen window covers a display. Called on activation and
    /// space changes, not on the color timer. Window-list results are transient.
    static func isFullscreen() -> Bool {
        guard let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return false }

        let sizes = NSScreen.screens.flatMap { screen -> [CGSize] in
            let points = screen.frame.size
            let scale = screen.backingScaleFactor
            return [
                points,
                CGSize(width: points.width * scale, height: points.height * scale),
            ]
        }

        for window in windows {
            let layer = window[kCGWindowLayer as String] as? Int ?? 0
            if layer != 0 { continue }
            let owner = window[kCGWindowOwnerName as String] as? String ?? ""
            if owner == "Window Server" || owner == "Dock" || owner == "Control Center" { continue }
            guard let dictionary = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary) else { continue }
            let matches = sizes.contains { size in
                abs(size.width - bounds.width) < 3 && abs(size.height - bounds.height) < 3
            }
            if matches { return true }
        }
        return false
    }
}
