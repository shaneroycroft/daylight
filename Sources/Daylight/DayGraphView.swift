import SwiftUI

struct DayGraphView: View {
    var samples: [Double]
    var sunUp: [ClosedRange<Double>]
    var nowFraction: Double
    var daylightLabel: String

    var body: some View {
        Canvas { context, size in
            let plot = CGRect(x: 0, y: 8, width: size.width, height: size.height - 14)
            guard samples.count > 2 else { return }

            var sun = Path()
            var echo = Path()
            for index in samples.indices {
                let t = Double(index) / Double(samples.count - 1)
                let x = plot.minX + plot.width * t
                let altitude = sunAltitude(t)
                let y = plot.maxY - plot.height * (0.42 + altitude * 0.48)
                let echoY = plot.maxY - plot.height * (0.58 + sin((t + 0.08) * .pi * 2) * 0.12 + altitude * 0.22)
                if index == 0 {
                    sun.move(to: CGPoint(x: x, y: y))
                    echo.move(to: CGPoint(x: x, y: echoY))
                } else {
                    sun.addLine(to: CGPoint(x: x, y: y))
                    echo.addLine(to: CGPoint(x: x, y: echoY))
                }
            }
            context.stroke(echo, with: .color(.white.opacity(0.85)), lineWidth: 1.4)
            context.stroke(sun, with: .color(.white.opacity(0.95)), lineWidth: 1.6)

            var fill = Path()
            fill.move(to: CGPoint(x: plot.minX, y: plot.maxY))
            for index in samples.indices {
                let t = Double(index) / Double(samples.count - 1)
                let x = plot.minX + plot.width * t
                let y = plot.maxY - plot.height * height(for: samples[index])
                fill.addLine(to: CGPoint(x: x, y: y))
            }
            fill.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
            fill.closeSubpath()
            context.fill(
                fill,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 0.93, green: 0.84, blue: 0.70).opacity(0.55),
                        Color(red: 0.86, green: 0.72, blue: 0.52).opacity(0.85),
                    ]),
                    startPoint: CGPoint(x: 0, y: plot.minY),
                    endPoint: CGPoint(x: 0, y: plot.maxY)
                )
            )

            let nowX = plot.minX + plot.width * nowFraction
            let nowY = plot.maxY - plot.height * height(for: samples[min(samples.count - 1, Int((nowFraction * Double(samples.count - 1)).rounded()))])
            let dot = CGRect(x: nowX - 7, y: nowY - 7, width: 14, height: 14)
            context.fill(Path(ellipseIn: dot.insetBy(dx: -3, dy: -3)), with: .color(Color(red: 0.93, green: 0.62, blue: 0.32).opacity(0.25)))
            context.fill(Path(ellipseIn: dot), with: .color(Color(red: 0.93, green: 0.58, blue: 0.28)))

            let baselineY = size.height - 1
            for span in sunUp {
                var bar = Path()
                bar.move(to: CGPoint(x: size.width * span.lowerBound, y: baselineY))
                bar.addLine(to: CGPoint(x: size.width * span.upperBound, y: baselineY))
                context.stroke(bar, with: .color(Color(red: 0.36, green: 0.55, blue: 0.86)), lineWidth: 2)
            }
            var night = Path()
            var cursor = 0.0
            for span in sunUp.sorted(by: { $0.lowerBound < $1.lowerBound }) {
                if span.lowerBound > cursor {
                    night.move(to: CGPoint(x: size.width * cursor, y: baselineY))
                    night.addLine(to: CGPoint(x: size.width * span.lowerBound, y: baselineY))
                }
                cursor = max(cursor, span.upperBound)
            }
            if cursor < 1 {
                night.move(to: CGPoint(x: size.width * cursor, y: baselineY))
                night.addLine(to: CGPoint(x: size.width, y: baselineY))
            }
            context.stroke(night, with: .color(Color(red: 0.86, green: 0.35, blue: 0.32)), lineWidth: 1.5)

            if let first = sunUp.first, !daylightLabel.isEmpty {
                let labelX = size.width * first.lowerBound + 8
                context.draw(
                    Text(daylightLabel)
                        .font(.system(size: 11))
                        .foregroundColor(Color.black.opacity(0.35)),
                    at: CGPoint(x: labelX, y: plot.maxY - 14),
                    anchor: .leading
                )
            }
        }
        .frame(height: 112)
        .background(Color.white.opacity(0.35))
    }

    private func height(for kelvin: Double) -> Double {
        let scaled = (min(7000, max(1000, kelvin)) - 1000) / 6000
        return 0.16 + scaled * 0.42
    }

    private func sunAltitude(_ fraction: Double) -> Double {
        var best = 0.0
        for span in sunUp where fraction >= span.lowerBound && fraction <= span.upperBound {
            let width = span.upperBound - span.lowerBound
            guard width > 0 else { continue }
            let local = (fraction - span.lowerBound) / width
            best = max(best, sin(local * .pi))
        }
        return best
    }
}
