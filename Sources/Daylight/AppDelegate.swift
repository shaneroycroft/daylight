import AppKit
import DaylightCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let model = AppModel()
    private var statusItem: NSStatusItem!
    private var popover: NSPopover?
    private var wheel: CGFloat = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installMenus()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = MenuIcon.image(for: .night)
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
            button.action = #selector(handleClick(_:))
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp, .scrollWheel])
        }

        model.onUpdate = { [weak self] in
            self?.updateIcon()
            (self?.popover?.contentViewController as? PreferencesController)?.reload()
        }
        model.start()

        if ProcessInfo.processInfo.environment["DAYLIGHT_OPEN"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.showPopover()
            }
        }
    }

    func popoverDidClose(_ notification: Notification) {
        popover?.contentViewController = nil
        popover = nil
        model.endPreview()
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
        } else if let popover, popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    private func nudge(with event: NSEvent) {
        guard event.momentumPhase.isEmpty else { return }
        if event.phase == .ended || event.phase == .cancelled {
            wheel = 0
            return
        }
        wheel += event.scrollingDeltaY
        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 12 : 1
        guard abs(wheel) >= threshold else { return }
        let steps = wheel > 0 ? 1 : -1
        wheel = 0
        model.nudge(steps: steps)
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }
        let panel: NSPopover
        if let existing = popover {
            panel = existing
        } else {
            let created = NSPopover()
            created.behavior = .transient
            created.animates = true
            created.delegate = self
            created.contentSize = NSSize(width: 460, height: 520)
            popover = created
            panel = created
        }
        if panel.contentViewController == nil {
            panel.contentViewController = PreferencesController(model: model) { [weak self] in
                self?.popover?.performClose(nil)
            }
        }
        model.setPanelOpen(true)
        NSApp.activate(ignoringOtherApps: true)
        panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        panel.contentViewController?.view.window?.makeFirstResponder(nil)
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
        if model.nudgeOffset != 0 {
            menu.addItem(withTitle: "Reset nudge", action: #selector(resetNudge), keyEquivalent: "")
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
    @objc private func resetNudge() { model.resetNudge() }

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

    private func installMenus() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Daylight", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        NSApp.mainMenu = main
    }
}
