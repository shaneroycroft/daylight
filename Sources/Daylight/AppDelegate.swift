import AppKit
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var iconCancellable: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installQuitMenu()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = MenuIcon.image(kelvin: 6500, sunUp: true)
            button.action = #selector(handleClick(_:))
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.contentSize = NSSize(width: 460, height: 520)

        model.start()
        iconCancellable = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateIcon() }
        }
        updateIcon()

        if ProcessInfo.processInfo.environment["DAYLIGHT_OPEN"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.showPopover()
                if ProcessInfo.processInfo.environment["DAYLIGHT_SNAPSHOT"] == "1" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        guard let view = self?.popover.contentViewController?.view else { return }
                        self?.writeSnapshot(of: view)
                    }
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.shutdown()
    }

    @objc private func handleClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            showPopover()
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

    private func showPopover() {
        guard let button = statusItem.button else { return }
        if popover.contentViewController == nil {
            let host = NSHostingController(rootView: PreferencesView(model: model, onDone: { [weak self] in
                self?.popover.performClose(nil)
            }))
            host.sizingOptions = .preferredContentSize
            popover.contentViewController = host
        }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeFirstResponder(nil)
        updateIcon()
    }

    private func showMenu() {
        let menu = NSMenu()
        if model.isPaused {
            menu.addItem(withTitle: "Resume", action: #selector(resume), keyEquivalent: "")
        } else {
            menu.addItem(withTitle: "Pause for an hour", action: #selector(pause), keyEquivalent: "")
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
    @objc private func resume() { model.resume() }

    private func updateIcon() {
        let sunUp = !model.title.contains("down")
        statusItem.button?.image = MenuIcon.image(kelvin: Double(model.appliedKelvin), sunUp: sunUp)
        statusItem.button?.toolTip = "Daylight — \(model.appliedKelvin)K"
    }

    private func writeSnapshot(of view: NSView) {
        view.layoutSubtreeIfNeeded()
        let size = view.fittingSize
        let bounds = NSRect(origin: .zero, size: size == .zero ? view.bounds.size : size)
        view.frame = bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        view.cacheDisplay(in: bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: "/tmp/daylight-ui.png"))
        }
        if let icon = statusItem.button?.image,
           let tiff = icon.tiffRepresentation,
           let iconRep = NSBitmapImageRep(data: tiff),
           let iconPNG = iconRep.representation(using: .png, properties: [:]) {
            try? iconPNG.write(to: URL(fileURLWithPath: "/tmp/daylight-icon.png"))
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
