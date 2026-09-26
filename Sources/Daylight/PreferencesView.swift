import DaylightCore
import SwiftUI

struct PreferencesView: View {
    @ObservedObject var model: AppModel
    var onDone: () -> Void

    private let ink = Color(red: 0.16, green: 0.16, blue: 0.17)
    private let steel = Color(red: 0.42, green: 0.52, blue: 0.64)
    private let hairline = Color.black.opacity(0.08)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.bottom, 18)
            KelvinSlider(value: sliderBinding)
                .padding(.bottom, 16)
            bandPicker
                .frame(maxWidth: .infinity)
                .padding(.bottom, 14)
            Text(model.detail)
                .font(.system(size: 15))
                .foregroundStyle(steel)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .padding(.bottom, 16)
            DayGraphView(
                samples: model.samples,
                sunUp: model.sunUp,
                nowFraction: model.nowFraction,
                daylightLabel: model.daylightLabel
            )
            .padding(.bottom, 14)
            wakeRow
                .padding(.bottom, 16)
            Divider().overlay(hairline)
                .padding(.bottom, 14)
            locationRow
            if !model.notice.isEmpty {
                Text(model.notice)
                    .font(.system(size: 12))
                    .foregroundStyle(Color(red: 0.70, green: 0.28, blue: 0.24))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)
            } else if model.latitude != nil {
                Text(coordinateLabel)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.black.opacity(0.38))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)
            }
            Divider().overlay(hairline)
                .padding(.vertical, 14)
            footer
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .padding(.bottom, 16)
        .frame(width: 460)
        .background(Color(red: 0.91, green: 0.91, blue: 0.92))
        .onAppear {
            DispatchQueue.main.async {
                NSApp.keyWindow?.makeFirstResponder(nil)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            SkyBadge(kind: badgeKind)
            Text(model.title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(ink)
            Spacer()
            presetMenu
        }
    }

    private var badgeKind: SkyBadge.Kind {
        if model.title.contains("setting") { return .setting }
        if model.title.contains("down") { return .night }
        return .day
    }

    private var presetMenu: some View {
        Menu {
            ForEach(ColorPoints.presets, id: \.name) { preset in
                Button(preset.name) { model.applyPreset(named: preset.name) }
            }
        } label: {
            HStack(spacing: 8) {
                Text(model.presetName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ink)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color(red: 0.18, green: 0.45, blue: 0.95))
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color(red: 0.18, green: 0.45, blue: 0.95).opacity(0.12)))
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.white)
                    .shadow(color: .black.opacity(0.08), radius: 1.5, y: 1)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private var sliderBinding: Binding<Double> {
        Binding(get: { model.sliderKelvin }, set: { model.sliderKelvin = $0 })
    }

    private var bandPicker: some View {
        HStack(spacing: 0) {
            bandButton(.daytime)
            bandButton(.sunset)
            Rectangle().fill(Color.black.opacity(0.12)).frame(width: 1, height: 16)
            bandButton(.bedtime)
        }
        .padding(3)
        .background(Capsule().fill(Color.black.opacity(0.06)))
    }

    private func bandButton(_ band: AppModel.Band) -> some View {
        let selected = model.band == band
        return Button {
            model.band = band
        } label: {
            Text(band.label)
                .font(.system(size: 14, weight: selected ? .semibold : .regular))
                .foregroundStyle(ink)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background {
                    if selected {
                        Capsule().fill(.white).shadow(color: .black.opacity(0.08), radius: 1.5, y: 1)
                    }
                }
        }
        .buttonStyle(.plain)
    }

    private var wakeRow: some View {
        HStack(spacing: 8) {
            Spacer()
            Text(model.wakeLabel)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(steel)
                .monospacedDigit()
            VStack(spacing: 2) {
                Button { model.shiftWake(by: 15) } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 8, weight: .bold))
                        .frame(width: 16, height: 10)
                }
                Button { model.shiftWake(by: -15) } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .frame(width: 16, height: 10)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(steel)
            Text("is when I wake up.")
                .font(.system(size: 16))
                .foregroundStyle(steel)
            Spacer()
        }
    }

    private var locationRow: some View {
        HStack(spacing: 8) {
            Text("Location:")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(ink)
            Button(action: model.useCurrentLocation) {
                Image(systemName: "location.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.black.opacity(0.55))
                    .frame(width: 28, height: 26)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.7)))
            }
            .buttonStyle(.plain)
            .help("Use where you are")
            TextField("City", text: $model.locationQuery)
                .textFieldStyle(.roundedBorder)
                .onSubmit(model.searchLocation)
            Button(action: model.searchLocation) {
                Text(model.isSearching ? "…" : "Search")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ink)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.75)))
            }
            .buttonStyle(.plain)
            .disabled(model.isSearching)
        }
    }

    private var coordinateLabel: String {
        guard let latitude = model.latitude, let longitude = model.longitude else { return "" }
        return String(format: "Latitude %.1f, Longitude %.1f", latitude, longitude)
    }

    private var footer: some View {
        HStack {
            Toggle("Start Daylight at login", isOn: Binding(
                get: { model.launchAtLogin },
                set: { model.setLaunchAtLogin($0) }
            ))
            .toggleStyle(.checkbox)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(ink)
            Spacer()
            Button("Done", action: onDone)
                .buttonStyle(.bordered)
                .controlSize(.large)
        }
        .overlay(alignment: .bottomLeading) {
            if !model.loginNote.isEmpty {
                Text(model.loginNote)
                    .font(.system(size: 11))
                    .foregroundStyle(steel)
                    .offset(y: 18)
            }
        }
    }
}

private struct KelvinSlider: View {
    @Binding var value: Double

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            GeometryReader { geo in
                let fraction = (value - 1200) / (6500 - 1200)
                let x = min(geo.size.width - 8, max(8, geo.size.width * fraction))
                ZStack(alignment: .leading) {
                    LinearGradient(
                        colors: [Color(red: 1, green: 0.84, blue: 0.5).opacity(0.55), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: max(0, x), height: 14)
                    .blur(radius: 6)
                    Canvas { context, size in
                        let ticks = 36
                        for index in 0..<ticks {
                            let px = size.width * CGFloat(index) / CGFloat(ticks - 1)
                            var mark = Path()
                            mark.move(to: CGPoint(x: px, y: size.height / 2 - 6))
                            mark.addLine(to: CGPoint(x: px, y: size.height / 2 + 6))
                            context.stroke(mark, with: .color(.black.opacity(0.28)), lineWidth: 1.2)
                        }
                    }
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.white)
                        .frame(width: 16, height: 26)
                        .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
                        .position(x: x, y: geo.size.height / 2)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { gesture in
                        let t = min(1, max(0, gesture.location.x / geo.size.width))
                        value = 1200 + t * (6500 - 1200)
                    }
                )
            }
            .frame(height: 32)
            Text("\(Int(value))K")
                .font(.system(size: 13))
                .foregroundStyle(Color.black.opacity(0.42))
                .padding(.trailing, 2)
        }
    }
}

struct SkyBadge: View {
    enum Kind { case day, setting, night }
    var kind: Kind

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: sky,
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            if kind == .night {
                Circle()
                    .fill(.white)
                    .frame(width: 16, height: 16)
                    .offset(x: -1, y: 1)
                Circle()
                    .fill(sky.last ?? .blue)
                    .frame(width: 13, height: 13)
                    .offset(x: 3, y: -1)
            } else {
                Circle()
                    .fill(Color(red: 0.98, green: 0.72, blue: 0.28))
                    .frame(width: 16, height: 16)
                    .offset(x: 7, y: kind == .setting ? 1 : -5)
                cloud
            }
        }
        .frame(width: 36, height: 36)
        .shadow(color: .black.opacity(0.06), radius: 1, y: 1)
    }

    private var sky: [Color] {
        switch kind {
        case .day:
            return [Color(red: 0.62, green: 0.78, blue: 0.90), Color(red: 0.78, green: 0.86, blue: 0.93)]
        case .setting:
            return [Color(red: 0.95, green: 0.72, blue: 0.48), Color(red: 0.98, green: 0.84, blue: 0.62)]
        case .night:
            return [Color(red: 0.25, green: 0.34, blue: 0.52), Color(red: 0.40, green: 0.50, blue: 0.68)]
        }
    }

    private var cloud: some View {
        ZStack {
            Circle().frame(width: 14, height: 14).offset(x: -6, y: 4)
            Circle().frame(width: 12, height: 12).offset(x: 2, y: 2)
            Circle().frame(width: 16, height: 12).offset(x: 8, y: 6)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.08), radius: 0.5, y: 0.5)
    }
}
