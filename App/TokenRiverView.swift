import SwiftUI

/// The Monitor's Token river on the Mac: the throughput card as stacked bands, tokens written a second above the
/// axis and tokens read below it, each band's cached reads hatched in a lighter shade, surges marked in amber.
/// The same as the KDE app's River view and the web dashboard's; see `TokenRiver`.
struct TokenRiverSwitch: View {
    @Binding var shown: Bool
    @Binding var by: String

    var body: some View {
        HStack(spacing: 10) {
            Picker("View", selection: $shown) {
                Text("Lines").tag(false)
                Text("River").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help("Lines: a line per server for the tokens it writes a second. River: stacked bands, written above the line, read below it (cached hatched), with surges marked.")
            if shown {
                Picker("Stack by", selection: $by) {
                    ForEach(TokenRiver.Grouping.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help("Agents are named from requests that came through the Engine Proxy or an agent report; the rest is Not named.")
            }
            Spacer(minLength: 0)
        }
    }
}

struct TokenRiverChart: View {
    let river: TokenRiver.River
    let span: ChartSpan
    @State private var hovered: Int?

    private static let palette: [Color] = [Tone.blue, Tone.violet, Tone.pink, Tone.sky, Tone.indigo, Tone.teal, Tone.lime]

    private func color(_ band: TokenRiver.Band, _ index: Int) -> Color {
        if band.key == TokenRiver.notNamed || band.key == TokenRiver.other { return Tone.grey }
        if river.by == TokenRiver.Grouping.server.rawValue, let place = band.place { return ServerPalette.color(for: place) }
        return Self.palette[index % Self.palette.count]
    }

    private var empty: Bool { river.bands.isEmpty || river.times.count < 2 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Throughput Over Time (tok/s)").font(.sized(.headline)).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 0)
                Text(readout).font(.sized(.caption).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            }
            plot.frame(height: 220)
            ChartLegend(entries: legend)
            if !river.surges.isEmpty {
                Text("Surge: the flow rose to 3× or more its usual level (the median of the 10 minutes before, at least 20 tok/s).")
                    .font(.sized(.caption2)).foregroundStyle(.secondary)
            }
        }
    }

    private var legend: [ChartLegend.Entry] {
        river.bands.enumerated().map { index, band in
            let now = band.output.last ?? 0
            return ChartLegend.Entry(name: band.name + "  " + Self.short(now) + " tok/s", color: color(band, index))
        }
    }

    /// The figures at the hovered time, or the latest ones.
    private var readout: String {
        guard !empty else { return "nothing flowing" }
        let index = hovered ?? (river.times.count - 1)
        var written = 0.0, fresh = 0.0, cached = 0.0
        for band in river.bands {
            written += band.output[index]; fresh += band.input[index]; cached += band.cached[index]
        }
        let time = Date(timeIntervalSince1970: river.times[index]).formatted(date: .omitted, time: .standard)
        var text = "\(time)  ·  \(Self.short(written)) written"
        if river.inputKnown { text += ", \(Self.short(fresh)) new + \(Self.short(cached)) cached read" }
        if let surge = river.surges.first(where: { abs($0.time - river.times[index]) < 1 }) {
            text += String(format: "  ·  surge %.1f×", surge.ratio)
        }
        return text
    }

    static func short(_ value: Double) -> String {
        if value >= 10_000 { return String(format: "%.0fk", value / 1000) }
        if value >= 1000 { return String(format: "%.1fk", value / 1000) }
        return value >= 10 || value == 0 ? String(format: "%.0f", value) : String(format: "%.1f", value)
    }

    static func niceMax(_ value: Double) -> Double {
        guard value > 0 else { return 1 }
        let step = pow(10, floor(log10(value)))
        for factor in [1, 2, 2.5, 5, 10] where factor * step >= value * 1.05 { return factor * step }
        return 10 * step
    }

    private var plot: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                Canvas { context, size in draw(&context, size) }
                    .accessibilityLabel("Token river")
                    .accessibilityValue(empty ? "Nothing flowing." : "Tokens written a second above the line and tokens read below it, for " + river.bands.map(\.name).joined(separator: ", ") + ".")
                if empty {
                    Text(span == .minutes ? "Nothing flowing in the last five minutes" : "Nothing flowed in this span")
                        .font(.sized(.caption)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if let hovered, !empty {
                    let x = Self.left + (geometry.size.width - Self.left) * fraction(hovered)
                    Rectangle().fill(Color.secondary.opacity(0.45)).frame(width: 1, height: geometry.size.height - 18).offset(x: x)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in hover(phase, width: geometry.size.width) }
        }
    }

    private static let left: CGFloat = 46

    private func fraction(_ index: Int) -> CGFloat {
        guard let first = river.times.first, let last = river.times.last, last > first else { return 0 }
        return CGFloat((river.times[index] - first) / (last - first))
    }

    private func hover(_ phase: HoverPhase, width: CGFloat) {
        guard case .active(let point) = phase, river.times.count > 1, width > Self.left else { hovered = nil; return }
        let share = Double(max(0, min(1, (point.x - Self.left) / (width - Self.left))))
        let first = river.times[0], last = river.times[river.times.count - 1]
        let at = first + (last - first) * share
        hovered = river.times.indices.min { abs(river.times[$0] - at) < abs(river.times[$1] - at) }
    }

    // MARK: Drawing

    private func draw(_ context: inout GraphicsContext, _ size: CGSize) {
        let left = Self.left, width = size.width - Self.left
        let plotHeight = size.height - 22
        let axis = 4 + plotHeight * 0.45
        let upHeight = axis - 4, downHeight = 4 + plotHeight - axis
        var line = Path()
        line.move(to: CGPoint(x: left, y: axis)); line.addLine(to: CGPoint(x: size.width, y: axis))
        context.stroke(line, with: .color(.secondary.opacity(0.5)), lineWidth: 1)
        guard !empty else { return }
        let outMax = Self.niceMax(river.peakOutput), inMax = Self.niceMax(river.peakInput)
        drawScales(&context, left: left, width: width, axis: axis, up: upHeight, down: downHeight, outMax: outMax, inMax: inMax, size: size)
        let count = river.times.count
        func x(_ index: Int) -> CGFloat { left + width * fraction(index) }
        var up = [Double](repeating: 0, count: count), down = [Double](repeating: 0, count: count)
        for (index, band) in river.bands.enumerated() {
            let tint = color(band, index)
            let written = layer(&up, band.output, x: x, axis: axis, sign: -1, scale: outMax, height: upHeight)
            context.fill(written, with: .color(tint.opacity(0.85)))
            guard river.inputKnown else { continue }
            let fresh = layer(&down, band.input, x: x, axis: axis, sign: 1, scale: inMax, height: downHeight)
            context.fill(fresh, with: .color(tint.opacity(0.6)))
            let reused = layer(&down, band.cached, x: x, axis: axis, sign: 1, scale: inMax, height: downHeight)
            context.fill(reused, with: .color(tint.opacity(0.22)))
            context.drawLayer { hatch in
                hatch.clip(to: reused)
                var lines = Path()
                var start = left - downHeight
                while start < size.width {
                    lines.move(to: CGPoint(x: start, y: axis + downHeight))
                    lines.addLine(to: CGPoint(x: start + downHeight, y: axis))
                    start += 6
                }
                hatch.stroke(lines, with: .color(tint.opacity(0.7)), lineWidth: 1)
            }
        }
        guard let first = river.times.first, let last = river.times.last, last > first else { return }
        var marks: [(x: Double, ratio: Double)] = []
        for surge in river.surges {
            let sx = left + width * CGFloat((surge.time - first) / (last - first))
            var mark = Path()
            mark.move(to: CGPoint(x: sx, y: 16)); mark.addLine(to: CGPoint(x: sx, y: 4 + plotHeight))
            context.stroke(mark, with: .color(Tone.amber), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            marks.append((x: Double(sx), ratio: surge.ratio))
        }
        // One line of labels that never overlap: surges close together share one ("3 surges, up to 12.5×").
        func label(_ text: String) -> Text { Text(text).font(.system(size: 10)).foregroundColor(Tone.amber) }
        let labels = TokenRiver.surgeLabels(marks, left: Double(left), right: Double(size.width)) { text in
            Double(context.resolve(label(text)).measure(in: CGSize(width: 1000, height: 40)).width)
        }
        for placed in labels {
            context.draw(label(placed.text), at: CGPoint(x: placed.start, y: 10), anchor: .leading)
        }
    }

    /// One band's layer between the running total and the running total plus its values; adds them in.
    private func layer(_ base: inout [Double], _ values: [Double], x: (Int) -> CGFloat, axis: CGFloat, sign: CGFloat,
                       scale: Double, height: CGFloat) -> Path {
        var path = Path()
        let count = base.count
        for index in 0..<count {
            let y = axis + sign * CGFloat(min(1, (base[index] + values[index]) / scale)) * height
            if index == 0 { path.move(to: CGPoint(x: x(index), y: y)) } else { path.addLine(to: CGPoint(x: x(index), y: y)) }
        }
        for index in stride(from: count - 1, through: 0, by: -1) {
            path.addLine(to: CGPoint(x: x(index), y: axis + sign * CGFloat(min(1, base[index] / scale)) * height))
        }
        path.closeSubpath()
        for index in 0..<count { base[index] += values[index] }
        return path
    }

    private func drawScales(_ context: inout GraphicsContext, left: CGFloat, width: CGFloat, axis: CGFloat, up: CGFloat, down: CGFloat,
                            outMax: Double, inMax: Double, size: CGSize) {
        for step in 1...2 {
            let share = CGFloat(step) / 2
            var grid = Path()
            grid.move(to: CGPoint(x: left, y: axis - up * share)); grid.addLine(to: CGPoint(x: size.width, y: axis - up * share))
            grid.move(to: CGPoint(x: left, y: axis + down * share)); grid.addLine(to: CGPoint(x: size.width, y: axis + down * share))
            context.stroke(grid, with: .color(.secondary.opacity(0.15)), lineWidth: 1)
            context.draw(scaleLabel(Self.short(outMax * Double(share))), at: CGPoint(x: left - 6, y: axis - up * share), anchor: .trailing)
            if river.inputKnown {
                context.draw(scaleLabel(Self.short(inMax * Double(share))), at: CGPoint(x: left - 6, y: axis + down * share), anchor: .trailing)
            }
        }
        context.draw(scaleLabel("Written tok/s"), at: CGPoint(x: left + 4, y: 10), anchor: .leading)
        let lower = river.inputKnown ? "Read tok/s (cached hatched)" : "Read tok/s: no server here counts prompt tokens"
        context.draw(scaleLabel(lower), at: CGPoint(x: left + 4, y: axis + down - 6), anchor: .leading)
        guard let first = river.times.first, let last = river.times.last else { return }
        for step in 0...3 {
            let at = Date(timeIntervalSince1970: first + (last - first) * Double(step) / 3)
            let anchor: UnitPoint = step == 0 ? .leading : step == 3 ? .trailing : .center
            context.draw(scaleLabel(at.formatted(span.axisFormat)), at: CGPoint(x: left + width * CGFloat(step) / 3, y: size.height - 6), anchor: anchor)
        }
    }

    private func scaleLabel(_ text: String) -> Text {
        Text(text).font(.system(size: 10).monospacedDigit()).foregroundColor(.secondary)
    }
}
