import SwiftUI

/// Dig Deeper, opened from the Why Is It Slow? card: a machine's slowest requests lately, and the one picked laid
/// out as a timeline beside what the machine was doing, with where its extra seconds went. The same as the KDE
/// app's Dig Deeper page (`DigPage.qml`).
struct DigDeeperView: View {
    /// "here" or a machine's address.
    let machine: String
    let name: String
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var log = RequestLogStore.shared
    @ObservedObject private var fleet = FleetStore.shared
    /// The days picked last here, and the range picked last on any history page (`SharedRange`), which wins when
    /// this page offers it.
    @AppStorage("digDays") private var ownDays = 1.0
    @AppStorage(SharedRange.key) private var sharedRange = ""
    private var days: Double { SharedRange.days(sharedRange, offered: Self.ranges.map { $0.days }) ?? ownDays }
    private var daysPicked: Binding<Double> {
        Binding(get: { days }, set: { ownDays = $0; sharedRange = SharedRange.name(days: $0) })
    }
    @State private var picked: String?
    /// What the list is searched by: a model, a server or a date.
    @State private var search = ""
    /// The column the list is sorted by (nil keeps the slowest first), and which way.
    @State private var sortColumn: DigDeeper.SortColumn?
    @State private var ascending = false

    private static let ranges: [(days: Double, title: String)] = [(1.0 / 24, "Last Hour"), (1, "Today"), (3, "3 Days"), (7, "7 Days")]

    var body: some View {
        let found = DigDeeperSource.slowest(machine: machine, days: days, matching: search.trimmingCharacters(in: .whitespaces))
        let list = sortColumn.map { DigDeeper.sorted(found, by: $0, ascending: ascending) } ?? found
        let chosen = picked ?? list.first?.id
        let report = chosen.flatMap { DigDeeperSource.report(machine: machine, id: $0) }
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Dig Deeper").font(.sized(.title2).weight(.bold))
                    Text("\(name): the slowest requests lately, against what the same model usually takes on the same server.")
                        .font(.sized(.callout)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    requestList(list, chosen: chosen).card()
                    if let report { DigReportView(report: report).card() }
                }
                .padding(20)
            }
        }
        .frame(minWidth: 760, idealWidth: 920, minHeight: 560, idealHeight: 820)
    }

    private func requestList(_ list: [DigDeeper.Slow], chosen: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Slowest Requests").font(.sized(.headline))
                Spacer()
                TextField("Search model or date", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                    .help("A model, a server, or a date such as 16 Nov, 2026-11-16, Monday, yesterday or 21:50. Every word must match.")
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary).help("Clear the search")
                }
                Picker("Time Range", selection: daysPicked) {
                    ForEach(Self.ranges, id: \.days) { Text($0.title).tag($0.days) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if list.isEmpty && !search.trimmingCharacters(in: .whitespaces).isEmpty {
                Text("No request in this time matches \u{201C}\(search.trimmingCharacters(in: .whitespaces))\u{201D}. Search by model, server or date, such as 16 Nov, 2026-11-16, Monday or 21:50.")
                    .font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if list.isEmpty {
                EmptyPageView(page: .dig, systemImage: "magnifyingglass").frame(maxWidth: .infinity).padding(.vertical, 12)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 12) {
                        Color.clear.frame(width: 8, height: 8)
                        header(.finished, "Finished").frame(width: 150, alignment: .leading)
                        header(.model, "Model").frame(maxWidth: .infinity, alignment: .leading)
                        header(.size, "Prompt → Reply").frame(width: 110, alignment: .trailing)
                        header(.took, "Took").frame(width: 70, alignment: .trailing)
                        header(.over, "Over Usual").frame(width: 90, alignment: .trailing)
                            .help("Seconds over what this model's usual speeds give for a request of this size")
                        header(.timings, "Timings").frame(width: 70, alignment: .leading)
                    }
                    .font(.sized(.caption)).foregroundStyle(.secondary)
                    ForEach(list) { row in
                        HStack(spacing: 12) {
                            Circle().fill(row.slow ? Tone.amber : Color.clear)
                                .overlay(Circle().strokeBorder(row.slow ? Color.clear : Color.secondary.opacity(0.4)))
                                .frame(width: 8, height: 8)
                            Text(row.time, format: .dateTime.month(.abbreviated).day().hour().minute().second())
                                .frame(width: 150, alignment: .leading)
                            Text(row.model).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(compact(row.prompt)) → \(compact(row.output))").foregroundStyle(.secondary)
                                .frame(width: 110, alignment: .trailing)
                            Text(DigDeeper.duration(row.total)).monospacedDigit().frame(width: 70, alignment: .trailing)
                            Text(row.extra.map { $0 > 0 ? "+" + DigDeeper.duration($0) : "" } ?? "")
                                .monospacedDigit().foregroundStyle(row.slow ? Tone.amber : Color.secondary)
                                .frame(width: 90, alignment: .trailing)
                            Text(row.evidence.label).foregroundStyle(EvidenceColor.of(row.evidence))
                                .frame(width: 70, alignment: .leading)
                        }
                        .font(.sized(.callout))
                        .padding(.vertical, 3).padding(.horizontal, 4)
                        .background(RoundedRectangle(cornerRadius: 5).fill(row.id == chosen ? Color.accentColor.opacity(0.15) : Color.clear))
                        .contentShape(Rectangle())
                        .onTapGesture { picked = row.id }
                    }
                }
            }
        }
    }

    /// A column header: click to sort by it, again to turn the order round; an arrow marks the sorted one.
    private func header(_ column: DigDeeper.SortColumn, _ title: String) -> some View {
        let current = sortColumn == column
        return Button {
            if current { ascending.toggle() } else { sortColumn = column; ascending = column.startsAscending }
        } label: {
            HStack(spacing: 3) {
                Text(title)
                if current { Image(systemName: ascending ? "chevron.up" : "chevron.down").font(.sized(.caption2).weight(.bold)) }
            }
            .fontWeight(current ? .semibold : .regular)
            .foregroundStyle(current ? Color.primary : Color.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
        .help(current ? "Sorted \(ascending ? "ascending" : "descending"); click to turn round" : "Sort by \(title)")
    }

    private func compact(_ tokens: Int) -> String {
        tokens >= 1000 ? String(format: "%.0fK", Double(tokens) / 1000) : String(tokens)
    }
}

/// A grade's word colour, the same on every page (`GradeStyle`).
enum EvidenceColor {
    static func of(_ evidence: Evidence) -> Color { GradeStyle.word(evidence) }
}

/// One request: its timeline, the machine at the time, and where its extra seconds went.
struct DigReportView: View {
    let report: DigDeeper.Report

    private static let phases: [(key: String, label: String, color: Color)] = [
        ("queue", "Queue", Tone.grey), ("load", "Loading", Tone.blueSoft), ("prefill", "Prompt", Tone.blue), ("decode", "Reply", Tone.violet),
    ]

    private static let legend: [(key: String, label: String, color: Color?)] = phases.map { ($0.key, $0.label, Optional($0.color)) }
        + [("firstToken", "First token", nil), ("total", "Whole request", nil)]

    private struct LaneRow {
        let title: String
        let color: Color
        let maximum: Double
        let path: KeyPath<DigDeeper.Lane, Double?>
    }

    private static let laneRows = [
        LaneRow(title: "Memory pressure", color: Tone.pink, maximum: 4, path: \.pressure),
        LaneRow(title: "Swap (GB)", color: Tone.rose, maximum: 0, path: \.swap),
        LaneRow(title: "Throttling", color: Tone.red, maximum: 1, path: \.throttled),
        LaneRow(title: "CPU °C", color: Tone.blue, maximum: 110, path: \.cpuTemp),
        LaneRow(title: "Other programs' CPU %", color: Tone.sky, maximum: 100, path: \.otherCPU),
        LaneRow(title: "Watts", color: Tone.indigo, maximum: 0, path: \.watts),
    ]

    private func part(_ key: String) -> Graded {
        switch key {
        case "queue": return report.trace.queue
        case "load": return report.trace.load
        case "prefill": return report.trace.prefill
        case "decode": return report.trace.decode
        case "firstToken": return report.trace.firstToken
        default: return report.trace.total
        }
    }

    /// The longest of the request and its usual time, so both bars share a scale.
    private var span: Double {
        let phases = Self.phases.compactMap { part($0.key).seconds }.reduce(0, +)
        return max(report.trace.total.seconds ?? 0, phases, report.expectedTotal ?? 0, 0.001)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(report.model) · \(report.engine) · \(report.server)").font(.sized(.headline)).lineLimit(1)
                Text(summary).font(.sized(.caption)).foregroundStyle(.secondary)
            }
            Text(report.headline).font(.sized(.title3)).fixedSize(horizontal: false, vertical: true)
            if let note = report.streamNote {
                Text(note).font(.sized(.callout)).fixedSize(horizontal: false, vertical: true)
            }
            timeline
            if report.lanes.count >= 2 { machineLanes }
            causes
            HStack(alignment: .top, spacing: 24) {
                notes("Ruled out", report.ruledOut)
                notes("Can't tell", report.cantTell)
            }
            Text("Measured: the engine reported it for this request. Timed: Tokenmeter's Engine Proxy or a coding agent clocked it. Averaged: the engine's totals, shared over the requests that finished together. Inferred: worked out from other figures, such as what was going on at the time. Causes rank by seconds, with inferred ones weighed lower.")
                .font(.sized(.caption2)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var summary: String {
        var text = report.time.formatted(date: .abbreviated, time: .standard)
        text += " · \(DigDeeper.tokens(report.prompt)) prompt tokens (\(DigDeeper.tokens(report.cached)) cached), \(DigDeeper.tokens(report.output)) written"
        if let client = report.client { text += " · " + client }
        if let machine = report.machine { text += " · on " + machine }
        return text
    }

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("This request").font(.sized(.caption)).foregroundStyle(.secondary)
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    ForEach(Self.phases, id: \.key) { phase in
                        let graded = part(phase.key)
                        if let seconds = graded.seconds, graded.isKnown, seconds > 0 {
                            let solid = graded.evidence == .measured || graded.evidence == .timed
                            Rectangle()
                                .fill(phase.color.opacity(solid ? 0.85 : 0.35))
                                .overlay(Rectangle().strokeBorder(phase.color, lineWidth: solid ? 0 : 1))
                                .frame(width: proxy.size.width * seconds / span)
                                .help("\(phase.label): \(DigDeeper.duration(seconds)) (\(graded.evidence.label))")
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 24)
            if let expected = report.expectedTotal, expected > 0 {
                Text("At this model's usual speeds").font(.sized(.caption)).foregroundStyle(.secondary)
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        Rectangle().fill(Tone.grey.opacity(0.4)).frame(width: proxy.size.width * (report.typical.queue ?? 0) / span)
                        Rectangle().fill(Tone.blue.opacity(0.4)).frame(width: proxy.size.width * (report.expectedPrefill ?? 0) / span)
                        Rectangle().fill(Tone.violet.opacity(0.4)).frame(width: proxy.size.width * (report.expectedDecode ?? 0) / span)
                        Spacer(minLength: 0)
                    }
                }
                .frame(height: 10)
            }
            HStack(spacing: 16) {
                ForEach(Self.legend, id: \.key) { item in
                    let graded = part(item.key)
                    if item.key != "load" || graded.seconds != nil {
                        HStack(spacing: 5) {
                            if let color = item.color { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10) }
                            Text("\(item.label) \(graded.seconds.map(DigDeeper.duration) ?? "—")")
                            Text(graded.evidence.label).font(.sized(.caption)).foregroundStyle(EvidenceColor.of(graded.evidence))
                        }
                        .font(.sized(.callout))
                    }
                }
            }
        }
    }

    private var machineLanes: some View {
        let lanes = report.lanes
        let end = report.time
        let start = report.trace.start ?? end.addingTimeInterval(-span)
        return VStack(alignment: .leading, spacing: 6) {
            Text("The machine at the time" + (report.machine.map { " (\($0))" } ?? "")).font(.sized(.headline))
            ForEach(Self.laneRows, id: \.title) { row in
                let title = row.title, color = row.color, maximum = row.maximum
                let points: [(Date, Double)] = lanes.compactMap { lane in lane[keyPath: row.path].map { (lane.time, $0) } }
                if points.count >= 2, let first = points.first?.0, let last = points.last?.0 {
                    HStack(spacing: 10) {
                        Text(title).font(.sized(.caption)).foregroundStyle(.secondary).frame(width: 150, alignment: .leading)
                        GeometryReader { proxy in
                            let width = proxy.size.width, height = proxy.size.height
                            let range = max(1, last.timeIntervalSince(first))
                            let peak = maximum > 0 ? maximum : max(0.001, (points.map(\.1).max() ?? 1) * 1.1)
                            ZStack(alignment: .topLeading) {
                                Rectangle().fill(Color.accentColor.opacity(0.12))
                                    .frame(width: max(2, width * min(1, end.timeIntervalSince(max(start, first)) / range)))
                                    .offset(x: width * max(0, start.timeIntervalSince(first) / range))
                                Path { path in
                                    for (index, point) in points.enumerated() {
                                        let x = width * point.0.timeIntervalSince(first) / range
                                        let y = height - height * min(1, max(0, point.1 / peak))
                                        if index == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                                    }
                                }
                                .stroke(color, lineWidth: 1.5)
                            }
                        }
                        .frame(height: 30)
                        Text(peakText(title, points.map(\.1).max() ?? 0)).font(.sized(.caption)).monospacedDigit().frame(width: 60, alignment: .trailing)
                    }
                }
            }
            let same = report.neighbours.filter(\.sameServer).count
            Text(report.neighbours.isEmpty ? "No other logged request ran at the same time."
                 : "\(same) other request\(same == 1 ? "" : "s") on the same server and \(report.neighbours.count - same) on other servers of this machine ran at the same time.")
                .font(.sized(.caption)).foregroundStyle(.secondary)
        }
    }

    private func peakText(_ title: String, _ peak: Double) -> String {
        if title == "Throttling" { return String(format: "%.0f%%", peak * 100) }
        if title == "Memory pressure" { return peak >= 4 ? "critical" : peak >= 2 ? "elevated" : "normal" }
        return peak >= 100 ? String(format: "%.0f", peak) : String(format: "%.1f", peak)
    }

    private var causes: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Where the extra time went").font(.sized(.headline))
            if report.causes.isEmpty {
                Text((report.extra ?? 1) < 0.5 ? "It took about as long as a typical request of this model." : "No cause Tokenmeter can check accounts for it.")
                    .font(.sized(.callout)).foregroundStyle(.secondary)
            }
            ForEach(Array(report.causes.enumerated()), id: \.element.id) { index, cause in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(index + 1).").font(.sized(.callout).weight(.bold))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(cause.title).font(.sized(.callout).weight(.semibold))
                            Text(DigDeeper.duration(cause.seconds)).font(.sized(.callout)).monospacedDigit()
                            Text(cause.evidence.label).font(.sized(.caption2))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(EvidenceColor.of(cause.evidence).opacity(0.15)))
                                .foregroundStyle(EvidenceColor.of(cause.evidence))
                        }
                        Text(cause.detail).font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let unexplained = report.unexplained, unexplained >= 0.3 {
                Text("Unexplained: \(DigDeeper.duration(unexplained)). Nothing Tokenmeter checked accounts for this part.").font(.sized(.callout))
            }
        }
    }

    @ViewBuilder private func notes(_ title: String, _ notes: [DigDeeper.Note]) -> some View {
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.sized(.headline))
                ForEach(notes) { note in
                    (Text(note.title + ". ").bold() + Text(note.detail)).font(.sized(.callout)).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}
