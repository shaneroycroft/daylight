import AppKit
import DaylightCore

final class PreferencesController: NSViewController {
    let model: AppModel
    var onDone: () -> Void

    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let kelvinLabel = NSTextField(labelWithString: "")
    private let wakeLabel = NSTextField(labelWithString: "")
    private let warmLabel = NSTextField(labelWithString: "")
    private let coordinateLabel = NSTextField(labelWithString: "")
    private let noticeLabel = NSTextField(labelWithString: "")
    private let presetPopup = NSPopUpButton()
    private let slider = NSSlider()
    private let bands = NSSegmentedControl()
    private let locationField = NSTextField()
    private let loginCheckbox = NSButton(checkboxWithTitle: "Start Daylight at login", target: nil, action: nil)
    private let searchButton = NSButton()
    private let skipPopup = NSPopUpButton()
    private let skipRemove = NSButton()
    private var shownSkipIDs: [String] = []
    private let badge = SkyBadgeView()
    private let graph = DayGraphView()
    private var reloading = false

    init(model: AppModel, onDone: @escaping () -> Void) {
        self.model = model
        self.onDone = onDone
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = PanelView()
        view = root

        let ink = NSColor.labelColor
        let steel = NSColor.secondaryLabelColor

        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textColor = ink
        detailLabel.font = .systemFont(ofSize: 15)
        detailLabel.textColor = steel
        detailLabel.alignment = .center
        kelvinLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        kelvinLabel.textColor = .secondaryLabelColor
        kelvinLabel.alignment = .right
        wakeLabel.font = .systemFont(ofSize: 22, weight: .medium)
        wakeLabel.textColor = steel
        warmLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium)
        warmLabel.textColor = steel
        coordinateLabel.font = .systemFont(ofSize: 12)
        coordinateLabel.textColor = .tertiaryLabelColor
        coordinateLabel.alignment = .center
        noticeLabel.font = .systemFont(ofSize: 12)
        noticeLabel.textColor = .systemRed
        noticeLabel.alignment = .center

        presetPopup.target = self
        presetPopup.action = #selector(presetChanged)
        presetPopup.controlSize = .regular

        slider.minValue = ColorPoints.minimumKelvin
        slider.maxValue = ColorPoints.maximumKelvin
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(sliderMoved)

        bands.segmentCount = 3
        bands.trackingMode = .selectOne
        bands.segmentDistribution = .fillEqually
        bands.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for (index, band) in AppModel.Band.allCases.enumerated() {
            bands.setLabel(band.label, forSegment: index)
        }
        bands.target = self
        bands.action = #selector(bandChanged)

        locationField.placeholderString = "City"
        locationField.target = self
        locationField.action = #selector(search)
        locationField.font = .systemFont(ofSize: 13)
        locationField.textColor = .controlTextColor
        locationField.backgroundColor = .textBackgroundColor
        locationField.isBezeled = true
        locationField.bezelStyle = .roundedBezel

        let locate = NSButton()
        locate.image = NSImage(systemSymbolName: "location.fill", accessibilityDescription: "Use where you are")
        locate.bezelStyle = .rounded
        locate.controlSize = .small
        locate.target = self
        locate.action = #selector(useCurrentLocation)

        searchButton.title = "Search"
        searchButton.bezelStyle = .rounded
        searchButton.target = self
        searchButton.action = #selector(search)

        let earlier = symbolButton("chevron.down", "Earlier", #selector(wakeEarlier))
        let later = symbolButton("chevron.up", "Later", #selector(wakeLater))
        let warmEarlier = symbolButton("chevron.down", "Earlier evening", #selector(warmEarlier))
        let warmLater = symbolButton("chevron.up", "Later evening", #selector(warmLater))

        loginCheckbox.target = self
        loginCheckbox.action = #selector(loginToggled)
        loginCheckbox.font = .systemFont(ofSize: 13, weight: .medium)

        let done = NSButton(title: "Done", target: self, action: #selector(closePanel))
        done.bezelStyle = .rounded

        let header = NSStackView(views: [badge, titleLabel, NSView(), presetPopup])
        header.orientation = .horizontal
        header.alignment = .centerY

        let sliderRow = NSStackView(views: [slider, kelvinLabel])
        sliderRow.orientation = .horizontal
        sliderRow.alignment = .centerY
        sliderRow.spacing = 10
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        kelvinLabel.setContentHuggingPriority(.required, for: .horizontal)
        kelvinLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let wakeRow = NSStackView(views: [earlier, wakeLabel, later, label("is when I wake up.", size: 16, color: steel)])
        wakeRow.orientation = .horizontal
        wakeRow.alignment = .centerY
        wakeRow.spacing = 6

        let warmRow = NSStackView(views: [
            warmEarlier,
            warmLabel,
            warmLater,
            label("is the earliest the evening starts.", size: 13, color: steel),
        ])
        warmRow.orientation = .horizontal
        warmRow.alignment = .centerY
        warmRow.spacing = 6

        skipPopup.target = self
        skipPopup.action = #selector(skipSelectionChanged)
        skipPopup.controlSize = .small
        skipPopup.font = .systemFont(ofSize: 12)
        let skipAdd = symbolButton("plus", "Add the app in front", #selector(addSkippedApp))
        skipRemove.image = NSImage(systemSymbolName: "minus", accessibilityDescription: "Remove the selected app")
        skipRemove.bezelStyle = .rounded
        skipRemove.controlSize = .small
        skipRemove.target = self
        skipRemove.action = #selector(removeSkippedApp)
        let skipRow = NSStackView(views: [
            label("Skip", size: 13, weight: .semibold, color: ink),
            skipPopup,
            skipAdd,
            skipRemove,
        ])
        skipRow.orientation = .horizontal
        skipRow.alignment = .centerY
        skipPopup.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let locationRow = NSStackView(views: [
            label("Location:", size: 16, weight: .semibold, color: ink),
            locate,
            locationField,
            searchButton,
        ])
        locationRow.orientation = .horizontal
        locationRow.alignment = .centerY
        locationField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let footer = NSStackView(views: [loginCheckbox, NSView(), done])
        footer.orientation = .horizontal
        footer.alignment = .centerY

        let stack = NSStackView(views: [
            header, sliderRow, bands, detailLabel, graph, wakeRow, warmRow,
            hairline(), locationRow, skipRow, coordinateLabel, noticeLabel, hairline(), footer,
        ])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 22, bottom: 16, right: 22)
        stack.setCustomSpacing(6, after: header)
        stack.setCustomSpacing(8, after: sliderRow)
        stack.setCustomSpacing(18, after: bands)
        stack.setCustomSpacing(12, after: detailLabel)
        stack.setCustomSpacing(16, after: graph)
        stack.setCustomSpacing(8, after: wakeRow)
        stack.setCustomSpacing(14, after: warmRow)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for row in [header, sliderRow, locationRow, skipRow, footer] {
            row.translatesAutoresizingMaskIntoConstraints = false
        }
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(equalToConstant: 460),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -44),
            sliderRow.widthAnchor.constraint(equalTo: header.widthAnchor),
            bands.widthAnchor.constraint(equalTo: header.widthAnchor),
            locationRow.widthAnchor.constraint(equalTo: header.widthAnchor),
            skipRow.widthAnchor.constraint(equalTo: header.widthAnchor),
            footer.widthAnchor.constraint(equalTo: header.widthAnchor),
            graph.widthAnchor.constraint(equalTo: header.widthAnchor),
            detailLabel.widthAnchor.constraint(equalTo: header.widthAnchor),
        ])
        reload()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let size = view.fittingSize
        if size.height > 1 {
            preferredContentSize = NSSize(width: 460, height: size.height)
        }
    }

    func reload() {
        reloading = true
        titleLabel.stringValue = model.title
        detailLabel.stringValue = model.detail
        kelvinLabel.stringValue = "\(Int(model.sliderKelvin))K"
        wakeLabel.stringValue = model.wakeLabel
        warmLabel.stringValue = model.warmLabel
        reloadSkipPopup()
        slider.doubleValue = model.sliderKelvin
        bands.selectedSegment = AppModel.Band.allCases.firstIndex(of: model.band) ?? 0
        if locationField.currentEditor() == nil {
            locationField.stringValue = model.locationQuery
        }
        searchButton.title = model.isSearching ? "…" : "Search"
        searchButton.isEnabled = !model.isSearching
        loginCheckbox.state = model.launchAtLogin ? .on : .off
        badge.phase = model.phase
        graph.samples = model.samples
        graph.sunUp = model.sunUp
        graph.nowFraction = model.nowFraction
        graph.daylightLabel = model.daylightLabel
        graph.needsDisplay = true

        presetPopup.removeAllItems()
        presetPopup.addItem(withTitle: "Custom colors")
        for preset in ColorPoints.presets {
            presetPopup.addItem(withTitle: preset.name)
        }
        presetPopup.selectItem(withTitle: model.presetName)

        if !model.notice.isEmpty {
            noticeLabel.stringValue = model.notice
            noticeLabel.isHidden = false
            coordinateLabel.isHidden = true
        } else if let latitude = model.latitude, let longitude = model.longitude {
            coordinateLabel.stringValue = String(format: "Latitude %.1f, Longitude %.1f", latitude, longitude)
            coordinateLabel.isHidden = false
            noticeLabel.isHidden = model.loginNote.isEmpty
            if !model.loginNote.isEmpty { noticeLabel.stringValue = model.loginNote }
        } else {
            coordinateLabel.isHidden = true
            noticeLabel.isHidden = model.loginNote.isEmpty
            noticeLabel.stringValue = model.loginNote
        }
        reloading = false
    }

    @objc private func sliderMoved() {
        guard !reloading else { return }
        model.sliderKelvin = slider.doubleValue
    }

    @objc private func bandChanged() {
        guard !reloading, bands.selectedSegment >= 0 else { return }
        model.band = AppModel.Band.allCases[bands.selectedSegment]
        reload()
    }

    @objc private func presetChanged() {
        guard !reloading, let title = presetPopup.titleOfSelectedItem, title != "Custom colors" else { return }
        model.applyPreset(named: title)
    }

    @objc private func wakeLater() { model.shiftWake(by: 15) }
    @objc private func wakeEarlier() { model.shiftWake(by: -15) }
    @objc private func warmLater() { model.shiftWarmNotBefore(by: 15) }
    @objc private func warmEarlier() { model.shiftWarmNotBefore(by: -15) }

    @objc private func addSkippedApp() { model.addFrontmostApp() }

    @objc private func removeSkippedApp() {
        guard let id = skipPopup.selectedItem?.representedObject as? String else { return }
        model.removeSkipped(id)
    }

    @objc private func skipSelectionChanged() {}

    private func reloadSkipPopup() {
        if shownSkipIDs == model.skippedBundleIDs, skipPopup.numberOfItems > 0 {
            skipRemove.isEnabled = !model.skippedBundleIDs.isEmpty
            return
        }
        shownSkipIDs = model.skippedBundleIDs
        let selected = skipPopup.selectedItem?.representedObject as? String
        skipPopup.removeAllItems()
        if model.skippedBundleIDs.isEmpty {
            skipPopup.addItem(withTitle: "No apps")
        } else {
            for id in model.skippedBundleIDs {
                skipPopup.addItem(withTitle: model.appName(for: id))
                skipPopup.lastItem?.representedObject = id
            }
        }
        if let selected, skipPopup.itemArray.contains(where: { $0.representedObject as? String == selected }) {
            skipPopup.selectItem(at: skipPopup.itemArray.firstIndex { $0.representedObject as? String == selected } ?? 0)
        }
        skipRemove.isEnabled = !model.skippedBundleIDs.isEmpty
    }

    @objc private func search() {
        model.locationQuery = locationField.stringValue
        model.searchLocation()
    }

    @objc private func useCurrentLocation() { model.useCurrentLocation() }

    @objc private func loginToggled() {
        model.setLaunchAtLogin(loginCheckbox.state == .on)
        reload()
    }

    @objc private func closePanel() { onDone() }

    private func symbolButton(_ name: String, _ description: String, _ action: Selector) -> NSButton {
        let button = NSButton()
        button.image = NSImage(systemSymbolName: name, accessibilityDescription: description)
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.contentTintColor = .labelColor
        button.target = self
        button.action = action
        return button
    }

    private func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        return field
    }

    private func hairline() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        return box
    }
}

/// Opaque panel fill that follows light and dark mode. A layer background
/// left the system controls drawing light text on white bezels.
private final class PanelView: NSView {
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }
}

final class DayGraphView: NSView {
    var samples: [Double] = []
    var sunUp: [ClosedRange<Double>] = []
    var nowFraction = 0.0
    var daylightLabel = ""

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 112) }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let card = NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8)
        let ground = dark
            ? NSColor.white.withAlphaComponent(0.06)
            : NSColor.black.withAlphaComponent(0.05)
        ground.setFill()
        card.fill()
        guard samples.count > 2 else { return }

        let plot = NSRect(x: 0, y: 8, width: bounds.width, height: bounds.height - 16)
        let fill = NSBezierPath()
        let curve = NSBezierPath()
        fill.move(to: NSPoint(x: plot.minX, y: plot.maxY))
        for index in samples.indices {
            let t = Double(index) / Double(samples.count - 1)
            let point = NSPoint(
                x: plot.minX + plot.width * t,
                y: plot.minY + plot.height * (1 - height(for: samples[index]))
            )
            fill.line(to: point)
            if index == 0 { curve.move(to: point) } else { curve.line(to: point) }
        }
        fill.line(to: NSPoint(x: plot.maxX, y: plot.maxY))
        fill.close()

        let sand = dark
            ? NSColor(srgbRed: 0.55, green: 0.42, blue: 0.26, alpha: 0.92)
            : NSColor(srgbRed: 0.89, green: 0.76, blue: 0.58, alpha: 0.95)
        let stroke = NSColor.white.withAlphaComponent(dark ? 0.78 : 0.95)
        let caption = dark
            ? NSColor.white.withAlphaComponent(0.78)
            : NSColor.black.withAlphaComponent(0.55)

        NSGraphicsContext.saveGraphicsState()
        card.addClip()
        sand.setFill()
        fill.fill()
        curve.lineWidth = 1.5
        curve.lineJoinStyle = .round
        stroke.setStroke()
        curve.stroke()

        let nowIndex = min(samples.count - 1, Int((nowFraction * Double(samples.count - 1)).rounded()))
        let now = NSPoint(
            x: plot.minX + plot.width * nowFraction,
            y: plot.minY + plot.height * (1 - height(for: samples[nowIndex]))
        )
        NSColor(srgbRed: 0.93, green: 0.58, blue: 0.28, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: now.x - 6, y: now.y - 6, width: 12, height: 12)).fill()

        let baseline = bounds.height - 5
        for span in sunUp {
            let bar = NSBezierPath()
            bar.move(to: NSPoint(x: bounds.width * span.lowerBound, y: baseline))
            bar.line(to: NSPoint(x: bounds.width * span.upperBound, y: baseline))
            bar.lineWidth = 2.5
            NSColor(srgbRed: 0.36, green: 0.55, blue: 0.86, alpha: 1).setStroke()
            bar.stroke()
        }
        var cursor = 0.0
        let night = NSBezierPath()
        for span in sunUp.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if span.lowerBound > cursor {
                night.move(to: NSPoint(x: bounds.width * cursor, y: baseline))
                night.line(to: NSPoint(x: bounds.width * span.lowerBound, y: baseline))
            }
            cursor = max(cursor, span.upperBound)
        }
        if cursor < 1 {
            night.move(to: NSPoint(x: bounds.width * cursor, y: baseline))
            night.line(to: NSPoint(x: bounds.width, y: baseline))
        }
        night.lineWidth = 2.5
        NSColor(srgbRed: 0.86, green: 0.35, blue: 0.32, alpha: 1).setStroke()
        night.stroke()

        if let first = sunUp.first, !daylightLabel.isEmpty {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: caption,
            ]
            (daylightLabel as NSString).draw(
                at: NSPoint(x: bounds.width * first.lowerBound + 8, y: plot.maxY - 24),
                withAttributes: attributes
            )
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func height(for kelvin: Double) -> Double {
        let scaled = (min(7000, max(1000, kelvin)) - 1000) / 6000
        return 0.18 + scaled * 0.46
    }
}

final class SkyBadgeView: NSView {
    var phase: SkyPhase = .night { didSet { needsDisplay = true } }

    override var intrinsicContentSize: NSSize { NSSize(width: 36, height: 36) }

    override func draw(_ dirtyRect: NSRect) {
        let sky: NSColor
        let symbol: String
        let glyph: NSColor
        switch phase {
        case .day:
            sky = NSColor(srgbRed: 0.55, green: 0.74, blue: 0.90, alpha: 1)
            symbol = "sun.max.fill"
            glyph = NSColor(srgbRed: 0.96, green: 0.72, blue: 0.22, alpha: 1)
        case .rising:
            sky = NSColor(srgbRed: 0.96, green: 0.78, blue: 0.52, alpha: 1)
            symbol = "sunrise.fill"
            glyph = NSColor(srgbRed: 0.55, green: 0.28, blue: 0.08, alpha: 1)
        case .setting:
            sky = NSColor(srgbRed: 0.90, green: 0.50, blue: 0.32, alpha: 1)
            symbol = "sunset.fill"
            glyph = NSColor(srgbRed: 0.42, green: 0.16, blue: 0.08, alpha: 1)
        case .night:
            sky = NSColor(srgbRed: 0.22, green: 0.32, blue: 0.52, alpha: 1)
            symbol = "moon.fill"
            glyph = .white
        }
        sky.setFill()
        NSBezierPath(ovalIn: bounds).fill()

        let size = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        let tint = NSImage.SymbolConfiguration(paletteColors: [glyph])
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: phase.title)?
            .withSymbolConfiguration(size.applying(tint)) else { return }
        let side: CGFloat = 18
        image.draw(in: NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side))
    }
}
