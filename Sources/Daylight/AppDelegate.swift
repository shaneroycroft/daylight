import AppKit
import DaylightCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let model = AppModel()
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var wheel: CGFloat = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installQuitMenu()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = MenuIcon.image(for: .night)
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
            button.action = #selector(handleClick(_:))
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp, .scrollWheel])
        }

        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentSize = NSSize(width: 460, height: 520)

        model.onUpdate = { [weak self] in
            self?.updateIcon()
            (self?.popover.contentViewController as? PreferencesController)?.reload()
        }
        model.start()

        if ProcessInfo.processInfo.environment["DAYLIGHT_OPEN"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.showPopover()
            }
        }
    }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
        model.setPanelOpen(false)
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.shutdown()
    }

    @objc private func handleClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            showPopover()
            return
        }
        if event.type == .scrollWheel {
            nudge(with: event)
            return
        }
        if event.type == .rightMouseUp {
            showMenu()
        } else if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    private func nudge(with event: NSEvent) {
        guard event.momentumPhase.isEmpty else { return }
        wheel += event.scrollingDeltaY
        guard abs(wheel) >= 1 else { return }
        let steps = wheel > 0 ? 1 : -1
        wheel = 0
        model.nudge(steps: steps)
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }
        if popover.contentViewController == nil {
            popover.contentViewController = PreferencesController(model: model) { [weak self] in
                self?.popover.performClose(nil)
            }
        }
        model.setPanelOpen(true)
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeFirstResponder(nil)
        updateIcon()
    }

    private func showMenu() {
        let menu = NSMenu()
        let status = menu.addItem(withTitle: model.menuTitle(), action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(.separator())
        if model.isPaused {
            menu.addItem(withTitle: "Resume", action: #selector(resume), keyEquivalent: "")
        } else {
            menu.addItem(withTitle: "Pause for an hour", action: #selector(pause), keyEquivalent: "")
            let sunrise = menu.addItem(withTitle: "Pause until sunrise", action: #selector(pauseUntilSunrise), keyEquivalent: "")
            sunrise.isEnabled = model.sunrisePauseAvailable
            menu.addItem(withTitle: "Pause until wake", action: #selector(pauseUntilWake), keyEquivalent: "")
        }
        menu.addItem(.separator())
        let quit = menu.addItem(
            withTitle: "Quit Daylight",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quit.target = NSApp
        menu.items.filter { $0.action != #selector(NSApplication.terminate(_:)) }.forEach { $0.target = self }
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func pause() { model.pauseForAnHour() }
    @objc private func pauseUntilSunrise() { model.pauseUntilSunrise() }
    @objc private func pauseUntilWake() { model.pauseUntilWake() }
    @objc private func resume() { model.resume() }

    private func updateIcon() {
        let phase = model.latitude == nil ? SkyPhase.night : model.phase
        if statusItem.button?.image?.accessibilityDescription != phase.title {
            statusItem.button?.image = MenuIcon.image(for: phase)
        }
        if model.isPaused {
            statusItem.button?.toolTip = "Daylight — Paused"
        } else if model.hold != .none {
            statusItem.button?.toolTip = "Daylight — \(model.menuTitle())"
        } else if model.latitude == nil {
            statusItem.button?.toolTip = "Daylight"
        } else if model.nudgeOffset != 0 {
            statusItem.button?.toolTip = "Daylight — \(model.appliedKelvin)K, nudged"
        } else {
            statusItem.button?.toolTip = "Daylight — \(model.appliedKelvin)K"
        }
    }

    private func installQuitMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Daylight", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        NSApp.mainMenu = main
    }
}
