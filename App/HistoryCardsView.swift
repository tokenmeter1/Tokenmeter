import Charts
import SwiftUI

/// The Performance page's history: how a server's requests moved over days, phase by phase, beside what the
/// machine was doing and the changes you noted; and two spans of time compared, saying "no real difference" when
/// a gap is within the requests' own spread. The same cards as the KDE app's.
struct HistoryCards: View {
    let scope: MachineScope
    /// The page's server, or nil for every server.
    let server: String?
    @ObservedObject private var markers = MarkerStore.shared
    @ObservedObject private var fleet = FleetStore.shared
    @ObservedObject private var log = RequestLogStore.shared
    @AppStorage("historyDays") private var days = 7
    @AppStorage("historyOverlay") private var overlay = HistoryOverlay.pressure.rawValue
    @State private var model = ""
    @State private var preset = "week"
    @State private var note = ""

    var body: some View {
        let chart = PhaseHistorySource.chart(scope, server: server, model: model.isEmpty ? nil : model, days: Double(days))
        let compare = PhaseHistorySource.compare(scope, server: server, model: model.isEmpty ? nil : model, preset: preset)
        VStack(alignment: .leading, spacing: 14) {
            SpeedOverTime(chart: chart, days: $days, model: $model, overlay: Binding(get: { HistoryOverlay(rawValue: overlay) ?? .pressure },
                                                                                      set: { overlay = $0.rawValue }))
                .card()
            compareCard(compare, chart: chart).card()
        }
        .onChange(of: server) { model = ""; preset = "week" }
    }

    private func compareCard(_ answer: PhaseHistory.CompareAnswer, chart: PhaseHistory.Chart) -> some View {
        let comparison = answer.comparison
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Compare Before and After").font(.sized(.headline))
                Spacer()
                Picker("Compare", selection: Binding(get: { answer.preset }, set: { preset = $0 })) {
                    ForEach(answer.presets) { Text($0.label).tag($0.id) }
                }
                .labelsHidden().frame(maxWidth: 340)
            }
            Text(comparison.summary).font(.sized(.body).weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    Text("").gridColumnAlignment(.leading)
                    Text("Before (\(stamp(comparison.aFrom)), \(comparison.aRequests))")
                    Text("After (\(stamp(comparison.bFrom)), \(comparison.bRequests))")
                    Text("Change")
                    Text("Verdict")
                }
                .font(.sized(.caption)).foregroundStyle(.secondary)
                ForEach(comparison.figures) { figure in
                    GridRow {
                        Text(figure.label)
                        Text(Self.figureText(figure.a, unit: figure.unit))
                        Text(Self.figureText(figure.b, unit: figure.unit))
                        Text(figure.change.map { String(format: "%@%.0f%@", $0 > 0 ? "+" : "", $0 * 100, figure.unit == "%" ? " pts" : "%") } ?? "—")
                        verdict(figure.verdict)
                    }
                    .monospacedDigit()
                }
            }
            if !comparison.markers.isEmpty {
                Text("Changes noted within these spans").font(.sized(.caption)).foregroundStyle(.secondary)
                ForEach(comparison.markers) { marker in
                    Text("\(stamp(marker.time)): \(marker.note)\(marker.machine.map { " (\($0))" } ?? "")")
                        .font(.sized(.caption)).foregroundStyle(SpeedOverTime.markerColor)
                }
            }
            Text("Each figure is the middle request of each span. Better or Worse only when the gap is more than twice what the requests' own spread could give by chance, and at least 3%; five requests a side are needed. The cache share is shown but not judged.")
                .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField(server.map { "Note a change to \($0), such as \"context 32k\"" } ?? "Note a change to this Mac, such as \"closed the browser\"", text: $note)
                    .onSubmit(addMarker)
                Button("Add Marker", action: addMarker).disabled(note.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text("A marker is a dated note of something you changed. It shows on the chart and can be compared since. Machines you share history with see yours.")
                .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(chart.markers.filter { $0.machine == nil }) { marker in
                HStack {
                    Text("\(stamp(marker.time))  \(marker.note)\(marker.server.map { "  (\($0))" } ?? "")").font(.sized(.caption)).lineLimit(1)
                    Spacer()
                    Button("Remove") { markers.remove(marker.id) }.buttonStyle(.borderless).font(.sized(.caption))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func addMarker() {
        if markers.add(note, server: server) != nil { note = "" }
    }

    @ViewBuilder private func verdict(_ verdict: String) -> some View {
        switch verdict {
        case "better": Text("Better").foregroundStyle(Tone.green)
        case "worse": Text("Worse").foregroundStyle(Tone.red)
        case "same": Text("No real difference").foregroundStyle(.secondary)
        case "few": Text("Too few requests").foregroundStyle(.secondary)
        default: Text("Not judged").foregroundStyle(.secondary)
        }
    }

    static func figureText(_ value: Double?, unit: String) -> String {
        guard let value else { return "—" }
        switch unit {
        case "s": return shortDuration(value)
        case "%": return String(format: "%.0f%%", value)
        default: return value >= 100 ? String(format: "%.0f %@", value, unit) : String(format: "%.1f %@", value, unit)
        }
    }

    private func stamp(_ date: Date) -> String { SpeedOverTime.stamp(date, hours: true) }
}

/// What the line beside the bars shows.
enum HistoryOverlay: String, CaseIterable, Identifiable {
    case pressure, throttled, cpuTemp, otherCPU, watts, none
    var id: String { rawValue }

    var label: String {
        switch self {
        case .pressure: return "Memory pressure"
        case .throttled: return "Time throttled"
        case .cpuTemp: return "CPU heat"
        case .otherCPU: return "Other programs' CPU"
        case .watts: return "Power"
        case .none: return "Nothing"
        }
    }

    func value(_ bucket: PhaseHistory.Bucket) -> Double? {
        switch self {
        case .pressure: return bucket.pressure
        case .throttled: return bucket.throttled
        case .cpuTemp: return bucket.cpuTemp
        case .otherCPU: return bucket.otherCPU
        case .watts: return bucket.watts
        case .none: return nil
        }
    }

    /// The top of its scale, or nil to fit the highest value.
    var top: Double? {
        switch self {
        case .pressure: return 3
        case .throttled: return 1
        case .cpuTemp: return 110
        case .otherCPU: return 100
        case .watts, .none: return nil
        }
    }

    func text(_ value: Double) -> String {
        switch self {
        case .pressure: return ["", "normal", "warning", "critical"][min(3, max(0, Int(value.rounded())))]
        case .throttled: return String(format: "%.0f%%", value * 100)
        case .cpuTemp: return String(format: "%.0f°C", value)
        case .otherCPU: return String(format: "%.0f%%", value)
        case .watts: return String(format: "%.1f W", value)
        case .none: return ""
        }
    }
}

/// Bars of the middle request's phases per stretch of time, a slow request's time as a tick, the machine as a
/// line on its own scale, and the markers as dashed rules.
struct SpeedOverTime: View {
    let chart: PhaseHistory.Chart
    @Binding var days: Int
    @Binding var model: String
    @Binding var overlay: HistoryOverlay

    static let markerColor = Tone.pink
    /// What the Mac was doing is drawn over the bars, so it takes the ink colour and no state's.
    static let overlayColor = Color.primary.opacity(0.85)
    static let phases: [(String, String, Color, KeyPath<PhaseHistory.Bucket, Double?>)] = [
        ("queue", "Waiting in line", Tone.grey, \.queue),
        ("prefill", "Reading the prompt", Tone.blue, \.prefill),
        ("decode", "Writing the reply", Tone.violet, \.decode),
    ]

    static func stamp(_ date: Date, hours: Bool) -> String {
        date.formatted(hours ? .dateTime.day().month(.abbreviated).hour().minute() : .dateTime.day().month(.abbreviated))
    }

    private struct Segment: Identifiable {
        let id: String
        let start: Date
        let end: Date
        let phase: String
        let seconds: Double
    }

    private var segments: [Segment] {
        chart.buckets.flatMap { bucket in
            Self.phases.compactMap { phase -> Segment? in
                guard let seconds = bucket[keyPath: phase.3], seconds > 0 else { return nil }
                let inset = (bucket.end.timeIntervalSince(bucket.start)) * 0.15
                return Segment(id: "\(bucket.start.timeIntervalSince1970)-\(phase.0)", start: bucket.start.addingTimeInterval(inset),
                               end: bucket.end.addingTimeInterval(-inset), phase: phase.1, seconds: seconds)
            }
        }
    }

    /// The bars' top, which the machine's line is scaled to.
    private var peak: Double {
        // Typed step by step: as one expression the compiler can run out of time checking it.
        let tops: [Double] = chart.buckets.map { bucket -> Double in
            let queue: Double = bucket.queue ?? 0
            let prefill: Double = bucket.prefill ?? 0
            let decode: Double = bucket.decode ?? 0
            let slow: Double = bucket.slowTotal ?? 0
            return max(queue + prefill + decode, slow)
        }
        let top: Double = tops.max() ?? 0
        return top > 0 ? top * 1.1 : 1
    }

    private var overlayTop: Double {
        overlay.top ?? max(1e-9, (chart.buckets.compactMap { overlay.value($0) }.max() ?? 0) * 1.1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Speed Over Time").font(.sized(.headline))
            HStack {
                Picker("Days", selection: $days) {
                    ForEach([1, 3, 7, 14, 30], id: \.self) { Text($0 == 1 ? "1 day" : "\($0) days").tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                Picker("Model", selection: $model) {
                    Text("Every model").tag("")
                    ForEach(chart.models, id: \.self) { Text($0).tag($0) }
                }
                // As wide as the longest model name; on a narrow window only this
                // menu gives up width, so the day buttons stay whole.
                .labelsHidden().frame(minWidth: 120)
                .help(model.isEmpty ? "Every model" : model)
                Picker("Beside", selection: $overlay) {
                    ForEach(HistoryOverlay.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
            Chart {
                ForEach(segments) { segment in
                    BarMark(xStart: .value("From", segment.start), xEnd: .value("To", segment.end), y: .value("Seconds", segment.seconds))
                        .foregroundStyle(by: .value("Phase", segment.phase))
                }
                ForEach(chart.buckets, id: \.start) { bucket in
                    if let slow = bucket.slowTotal {
                        RuleMark(xStart: .value("From", bucket.start.addingTimeInterval(bucket.end.timeIntervalSince(bucket.start) * 0.1)),
                                 xEnd: .value("To", bucket.end.addingTimeInterval(-bucket.end.timeIntervalSince(bucket.start) * 0.1)),
                                 y: .value("Slow", slow))
                            .foregroundStyle(.secondary)
                    }
                }
                if overlay != .none {
                    ForEach(chart.buckets, id: \.start) { bucket in
                        if let value = overlay.value(bucket) {
                            LineMark(x: .value("Time", bucket.start.addingTimeInterval(bucket.end.timeIntervalSince(bucket.start) / 2)),
                                     y: .value("Machine", min(1, value / overlayTop) * peak), series: .value("Line", "machine"))
                                .foregroundStyle(Self.overlayColor)
                                .lineStyle(StrokeStyle(lineWidth: 2))
                        }
                    }
                }
                ForEach(Array(chart.markers.enumerated()), id: \.element.id) { index, marker in
                    RuleMark(x: .value("Marker", marker.time))
                        .foregroundStyle(Self.markerColor)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .annotation(position: .top, alignment: .leading) {
                            Text("\(index + 1)").font(.sized(.caption2)).foregroundStyle(Self.markerColor)
                        }
                }
            }
            .chartForegroundStyleScale(domain: Self.phases.map(\.1), range: Self.phases.map(\.2))
            .chartYScale(domain: 0...peak)
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine()
                    AxisValueLabel { if let seconds = value.as(Double.self) { Text(shortDuration(seconds)) } }
                }
                AxisMarks(position: .trailing, values: overlay == .none ? [] : [0, peak]) { value in
                    AxisValueLabel {
                        if let y = value.as(Double.self) { Text(overlay.text(y / peak * overlayTop)).foregroundStyle(Self.overlayColor) }
                    }
                }
            }
            .frame(height: 240)
            .overlay {
                if chart.counted == 0 {
                    Text("No requests with their own timings in these days").font(.sized(.caption)).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 14) {
                Label("A slow request (1 in 10)", systemImage: "minus").font(.sized(.caption))
                if overlay != .none {
                    Label(overlay.label + (chart.machine.map { " (\($0))" } ?? ""), systemImage: "line.diagonal")
                        .font(.sized(.caption)).foregroundStyle(Self.overlayColor)
                }
            }
            ForEach(Array(chart.markers.enumerated()), id: \.element.id) { index, marker in
                Text("\(index + 1). \(Self.stamp(marker.time, hours: true))  \(marker.note)\(marker.machine.map { "  (\($0))" } ?? "")")
                    .font(.sized(.caption)).foregroundStyle(Self.markerColor)
            }
            Text(footnote).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footnote: String {
        let hours = chart.bucketSeconds / 3600
        let bar = hours >= 24 ? "a day" : hours == 1 ? "an hour" : "\(Int(hours)) hours"
        var text = "Each bar is the middle request of \(bar), split into its phases. Only requests with their own timings count (\(chart.counted.formatted()))"
        if chart.leftOut > 0 { text += "; \(chart.leftOut.formatted()) with only averaged figures are left out" }
        text += "."
        if overlay != .none && chart.machine == nil {
            text += " This server's machine doesn't share its history here, so there is nothing to show beside it."
        }
        return text
    }
}
