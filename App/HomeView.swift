import Charts
import SwiftUI
import UniformTypeIdentifiers

/// The live monitor: totals across every server, GPU and throughput over time, one card per server, then the
/// Kapitsa server this app runs in detail (live dashboard, finished requests, prompt cache) and the system.
struct HomeView: View {
    @ObservedObject var store = AppStore.shared
    @ObservedObject var monitor = EngineMonitor.shared
    @ObservedObject private var fleet = FleetStore.shared
    @ObservedObject private var machines = MachineMonitor.shared
    @AppStorage("serverCardOrder", store: Prefs.defaults) private var savedOrder = ""
    @AppStorage(CollapsedCards.key, store: Prefs.defaults) private var collapsedCards = ""
    @State private var dragging: String?
    /// How far back the two charts go, remembered across launches.
    @AppStorage("chartSpan", store: Prefs.defaults) private var span: ChartSpan = .minutes
    /// The server the summary and throughput chart follow (a card's id), or "" for every server together.
    @AppStorage("monitorServer", store: Prefs.defaults) private var pickedServer = ""
    private static let chip = GPUStats.chipName

    var body: some View {
        PageScaffold(title: "Tokenmeter", subtitle: subtitle) {
            let choices = serverChoices
            // A server that has gone reads as all of them.
            let shown = choices.contains { $0.id == pickedServer } ? pickedServer : ""
            InsightsBanner { store.page = .insights }
            SummaryBar(monitor: monitor, totals: totals(shown))
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Picker("Charts", selection: $span) {
                        ForEach(ChartSpan.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer(minLength: 0)
                    if !choices.isEmpty {
                        Picker("Server", selection: Binding(get: { shown }, set: { pickedServer = $0 })) {
                            Text("All Servers").tag("")
                            ForEach(choices) { Text($0.name).tag($0.id) }
                        }
                        .labelsHidden().fixedSize()
                        .help("All Servers adds up every card, this Mac's and the other machines'; pick one to follow only that server.")
                    }
                }
                let samples = span.samples(from: monitor)
                HStack(alignment: .top, spacing: 14) {
                    GPULoadChart(lines: GPULoad.lines(span: span.rawValue), span: span).frame(maxWidth: .infinity).card()
                    ThroughputChart(history: samples, series: monitor.series, span: span, only: chartKeys(shown))
                        .frame(maxWidth: .infinity).card()
                }.fixedSize(horizontal: false, vertical: true)
            }
            // The other machines' servers, after this Mac's: live from each machine's status report.
            let remote = fleet.remoteCards
            if monitor.servers.isEmpty && remote.isEmpty {
                ContentUnavailableView("No Server Running", systemImage: "server.rack",
                                       description: Text("Start one with `kapitsa serve`, `omlx serve`, `mtplx serve`, `splash serve`, `vllm serve`, `llama-server`, `lms server start`, `ollama serve`, `lemonade-server serve` or `strata serve` in Terminal. Servers on this Mac show here on their usual ports, however they were started; add servers on other ports or Macs under Engines."))
                    .frame(maxWidth: .infinity).padding(.vertical, 30).card()
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14, alignment: .top)], spacing: 14) {
                    ForEach(orderedServers) { snapshot in
                        ServerTile(snapshot: snapshot, history: monitor.history, color: ServerPalette.color(for: snapshot.placeKey))
                            .onDrag {
                                dragging = snapshot.placeKey
                                return NSItemProvider(object: snapshot.placeKey as NSString)
                            }
                            .onDrop(of: [.text], delegate: CardDropDelegate(target: snapshot.placeKey, dragging: $dragging,
                                                                            move: moveCard))
                    }
                    ForEach(remote) { card in
                        RemoteServerCard(server: card.server, machine: card.machineName, foldKey: "server:" + card.id)
                    }
                }
                .onDrop(of: [.text], delegate: CardDropDelegate(target: nil, dragging: $dragging, move: { _, _ in }))
                .help("Drag a card to reorder the servers")
            }
            ForEach(orderedServers.filter(EngineDetails.hasDetail)) { server in
                let foldKey = "details:" + server.placeKey
                let folded = CollapsedCards.contains(collapsedCards, foldKey)
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "\(server.engine) Details", detail: "\(server.model)  ·  :\(String(server.port))") {
                        CollapseButton(collapsed: folded) {
                            withAnimation(.snappy) { collapsedCards = CollapsedCards.toggled(collapsedCards, foldKey) }
                        }
                    }
                    if !folded {
                        EngineDetails(snapshot: server)
                        if !server.recentRequests.isEmpty {
                            RequestsTable(requests: Array(server.recentRequests.reversed()))
                        }
                        if let detail = server.processDetail {
                            Text(detail + (server.version.map { "  ·  \(server.engine) \($0)" } ?? "")).font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                }.card()
            }
            // The same for the other machines' servers, from what their status reports carry.
            ForEach(fleet.remoteCards.filter { EngineDetails.hasDetail($0.server) }) { card in
                let foldKey = "details:" + card.id
                let folded = CollapsedCards.contains(collapsedCards, foldKey)
                let server = card.server
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "\(server.engine) Details",
                                  detail: "\(card.machineName)  ·  \(server.model)  ·  :\(String(server.port))") {
                        CollapseButton(collapsed: folded) {
                            withAnimation(.snappy) { collapsedCards = CollapsedCards.toggled(collapsedCards, foldKey) }
                        }
                    }
                    if !folded {
                        EngineDetails(server: server)
                        if let requests = server.requests, !requests.isEmpty {
                            RequestsTable(requests: Array(requests.reversed()))
                        }
                    }
                }.card()
            }
            NamedRequestsCard()
            AgentActivityCard()
            FleetSection()
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: "System")
                HStack(alignment: .top, spacing: 14) {
                    MemoryGauge().frame(maxHeight: .infinity, alignment: .top).card()
                    TodayCard(store: store).frame(maxHeight: .infinity, alignment: .top).card()
                    NetworkCardView().frame(maxHeight: .infinity, alignment: .top).card()
                }.fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var order: [String] { savedOrder.split(separator: "\n").map(String.init) }

    /// The servers in the order they were dragged into; servers not placed yet keep the monitor's order, after the rest.
    private var orderedServers: [ServerSnapshot] {
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        return monitor.servers.enumerated().sorted { a, b in
            let ra = rank[a.element.placeKey] ?? Int.max, rb = rank[b.element.placeKey] ?? Int.max
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    /// Moves the dragged card into the hovered card's place and saves the order. Servers that are not running
    /// now keep their saved places, so a card comes back where it was when its server starts again.
    private func moveCard(_ key: String, to target: String) {
        let saved = order
        var keys = saved + orderedServers.map(\.placeKey).filter { !saved.contains($0) }
        guard key != target, let from = keys.firstIndex(of: key), let to = keys.firstIndex(of: target) else { return }
        keys.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        withAnimation(.snappy) { savedOrder = keys.joined(separator: "\n") }
    }

    /// Every card for the server menu: this Mac's servers, then the other machines'.
    private var serverChoices: [RequestServers.Choice] {
        orderedServers.map { RequestServers.Choice(id: $0.id, name: "\($0.model)  ·  \($0.engine) :\($0.port)") }
            + fleet.remoteCards.map { RequestServers.Choice(id: $0.id, name: "\($0.server.model)  ·  \($0.machineName) :\($0.server.port)") }
    }

    /// The summary bar's totals: every card's, or the picked one's.
    private func totals(_ shown: String) -> MonitorTotals {
        let local = monitor.servers.filter { shown.isEmpty || $0.id == shown }.map(MonitorTotals.Figures.init)
        let remote = fleet.remoteCards.filter { shown.isEmpty || $0.id == shown }.map { MonitorTotals.Figures($0.server) }
        return MonitorTotals(local + remote)
    }

    /// The throughput chart's lines for the picked server: its id in the last five minutes, its place in the
    /// hour and day charts (a remote card's id in both). Nil for every line.
    private func chartKeys(_ shown: String) -> Set<String>? {
        guard !shown.isEmpty else { return nil }
        if let server = monitor.servers.first(where: { $0.id == shown }) { return [server.id, server.placeKey] }
        return [shown]
    }

    private var subtitle: String {
        let count = monitor.servers.count + fleet.remoteCards.count
        return "\(Self.chip)  ·  \(count == 1 ? "1 server" : "\(count) servers")  ·  auto-refresh \(Int(EngineMonitor.interval))s"
    }
}

/// How far back the Monitor's charts go. The last five minutes are every refresh; an hour and a day are one
/// point a minute, each the average of that minute, kept across launches.
enum ChartSpan: String, CaseIterable, Identifiable {
    case minutes, hour, day
    var id: String { rawValue }
    var title: String {
        switch self {
        case .minutes: return "5 Minutes"
        case .hour: return "1 Hour"
        case .day: return "24 Hours"
        }
    }
    /// What the charts say while they have nothing to draw.
    var waiting: String { self == .minutes ? "Collecting…" : "One point a minute: collecting…" }

    @MainActor func samples(from monitor: EngineMonitor) -> [EngineMonitor.Sample] {
        switch self {
        case .minutes: return monitor.history
        case .hour:
            let now = Date()
            return monitor.minutes.filter { now.timeIntervalSince($0.time) <= 3600 }
        case .day: return monitor.minutes
        }
    }

    /// Clock times along the bottom: to the second for five minutes, to the minute beyond.
    var axisFormat: Date.FormatStyle {
        self == .minutes ? .dateTime.hour().minute().second() : .dateTime.hour().minute()
    }
}

/// Reorders server cards live while one is dragged over another.
private struct CardDropDelegate: DropDelegate {
    let target: String?
    @Binding var dragging: String?
    let move: (String, String) -> Void

    func dropEntered(info: DropInfo) {
        if let dragging, let target { move(dragging, target) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

/// One colour per server card, so a card and its chart line match. A card keeps its colour for good: it is
/// saved under the card's `placeKey` the first time the card shows, taking the colour used least so far.
@MainActor
enum ServerPalette {
    static let colors = Tone.series
    private static let key = "serverColors"
    private static var assigned: [String: Int] = (Prefs.defaults.dictionary(forKey: key) as? [String: Int]) ?? [:]

    static func color(for place: String) -> Color {
        if let index = assigned[place], colors.indices.contains(index) { return colors[index] }
        var uses = Array(repeating: 0, count: colors.count)
        for index in assigned.values where colors.indices.contains(index) { uses[index] += 1 }
        let index = uses.indices.min { uses[$0] < uses[$1] } ?? 0
        assigned[place] = index
        Prefs.defaults.set(assigned, forKey: key)
        return colors[index]
    }
}

// MARK: - Summary

private struct SummaryBar: View {
    @ObservedObject var monitor: EngineMonitor
    let totals: MonitorTotals

    var body: some View {
        let slots = totals.slots
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 28) { figures; Spacer(minLength: 0); gauges(slots) }
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 24) { figures }
                HStack(alignment: .top, spacing: 24) { gauges(slots) }
            }
        }.card(padding: 22)
    }

    @ViewBuilder private var figures: some View {
        Figure(title: "Servers Online", value: "\(totals.online)/\(totals.servers)",
               tint: totals.online > 0 ? Tone.green : .secondary)
        // Each total is a dash, never a zero, unless every online server reported its part.
        Figure(title: "Total Throughput", value: totals.known("throughput", totals.throughput).map { String(format: "%.1f", $0) },
               unit: "tok/s", figure: totals.figure("throughput"))
        Figure(title: "Tokens Generated", value: totals.known("tokensGenerated", totals.tokensGenerated).map(compactTokens),
               figure: totals.figure("tokensGenerated"))
        Figure(title: "Prompt Tokens", value: totals.known("promptTokens", totals.promptTokens).map(compactTokens),
               figure: totals.figure("promptTokens"))
        Figure(title: "Active Requests", value: totals.known("activeRequests", totals.activeRequests).map { "\($0)" },
               figure: totals.figure("activeRequests"))
        Figure(title: "Deferred Requests", value: totals.known("deferredRequests", totals.deferredRequests).map { "\($0)" },
               figure: totals.figure("deferredRequests"))
    }

    @ViewBuilder private func gauges(_ slots: (busy: Int, total: Int)) -> some View {
        Meter(title: slots.total > 0 ? "Slots (\(slots.busy)/\(slots.total))" : "Slots (automatic)",
              fraction: slots.total > 0 ? Double(slots.busy) / Double(slots.total) : 0, detail: nil)
        Meter(title: "GPU", fraction: (monitor.gpu.utilization ?? 0) / 100,
              detail: [monitor.gpu.utilization.map { String(format: "%.0f%%", $0) } ?? "—",
                       monitor.gpu.memoryInUseGB.map { String(format: "%.1f GB", $0) }].compactMap { $0 }.joined(separator: " / "))
        if let power = monitor.power {
            // This Mac's draw, against what this Mac's own servers write.
            PowerFigure(power: power, throughput: monitor.totalThroughput)
        }
    }
}

private struct Figure: View {
    let title: String
    let value: String?
    var unit: String?
    var tint: Color = .primary
    var figure: Provenance?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                if let value {
                    FigureMark(name: title, figure: figure, size: 9).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
                    Text(value).font(.system(size: 22, weight: .semibold, design: .monospaced)).foregroundStyle(tint)
                        .contentTransition(.numericText())
                    if let unit { Text(unit).font(.caption.monospaced()).foregroundStyle(.secondary) }
                } else {
                    FigureDash(name: title, figure: figure, font: .system(size: 22, weight: .semibold, design: .monospaced))
                }
            }
        }.fixedSize()
    }
}

private struct Meter: View {
    let title: String
    let fraction: Double
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ProgressView(value: max(0, min(1, fraction))).tint(Tone.violet).frame(width: 96)
                if let detail { Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            }
        }.fixedSize()
    }
}

// MARK: - Charts

/// The sample nearest a moment the pointer is over, for a chart's readout.
private func nearest(_ history: [EngineMonitor.Sample], to moment: Date?) -> EngineMonitor.Sample? {
    guard let moment else { return nil }
    return history.min { abs($0.time.timeIntervalSince(moment)) < abs($1.time.timeIntervalSince(moment)) }
}

/// A chart's title, with the values under the pointer on the right while it is over the chart.
private struct ChartHeader: View {
    let title: String
    let time: Date?
    let readout: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(.headline).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 0)
            if let time {
                Text(time.formatted(date: .omitted, time: .standard) + "  ·  " + readout)
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            }
        }
    }
}

/// Every machine's GPU load, this Mac's first, and this Mac's memory in use; each line has a check box in the
/// legend, and the ones switched off are remembered (`GPULoad.hiddenKey`).
private struct GPULoadChart: View {
    let lines: [GPULoadLine]
    let span: ChartSpan
    @AppStorage(GPULoad.hiddenKey, store: Prefs.defaults) private var hiddenLines = ""
    @State private var hovered: Date?

    /// This Mac orange and memory purple, as before there were other machines; the others in turn.
    private static let others: [Color] = [Tone.blue, Tone.sky, Tone.rose, Tone.lilac, Tone.slate, Tone.indigo]

    private var colors: [String: Color] {
        var colors: [String: Color] = [:], next = 0
        for line in lines {
            if line.memory { colors[line.id] = Tone.pink } else if line.local { colors[line.id] = Tone.violet } else {
                colors[line.id] = Self.others[next % Self.others.count]
                next += 1
            }
        }
        return colors
    }

    private func note(_ line: GPULoadLine) -> String? {
        if line.memory || line.local { return nil }
        return !line.online ? "not answering" : line.points.isEmpty ? "no GPU reading" : nil
    }

    var body: some View {
        let hidden = GPULoad.hidden(hiddenLines)
        let palette = colors
        let drawn = lines.filter { !hidden.contains($0.id) }
        // Each line's point nearest the pointer, within a few samples of it.
        let reach: Double = span == .minutes ? 10 : 150
        let readout = hovered.map { moment in
            drawn.compactMap { line -> String? in
                let at = moment.timeIntervalSince1970
                guard let point = line.points.min(by: { abs($0.t - at) < abs($1.t - at) }), abs(point.t - at) <= reach else { return nil }
                return "\(line.name) \(String(format: "%.0f%%", point.v))"
            }.joined(separator: "  ")
        } ?? ""
        let empty = drawn.allSatisfy(\.points.isEmpty)
        VStack(alignment: .leading, spacing: 12) {
            ChartHeader(title: "GPU Load Over Time", time: hovered, readout: readout)
            Chart {
                if let hovered {
                    RuleMark(x: .value("Time", hovered)).foregroundStyle(Color.secondary.opacity(0.45))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                }
                ForEach(drawn) { line in
                    ForEach(line.points, id: \.t) { point in
                        LineMark(x: .value("Time", Date(timeIntervalSince1970: point.t)), y: .value("Percent", point.v),
                                 series: .value("Line", line.id))
                            .foregroundStyle(palette[line.id] ?? Tone.grey)
                            .interpolationMethod(.monotone)
                    }
                }
            }
            .chartYScale(domain: 0...100)
            .chartYAxis { AxisMarks(values: [0, 25, 50, 75, 100]) { value in
                AxisGridLine(); AxisValueLabel { Text("\(value.as(Int.self) ?? 0)%") }
            } }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) { _ in AxisGridLine(); AxisValueLabel(format: span.axisFormat) } }
            .chartLegend(.hidden)
            .chartXSelection(value: $hovered)
            .frame(height: 180)
            .overlay {
                if empty {
                    Text(!lines.isEmpty && drawn.isEmpty ? "Every line is switched off" : span.waiting).font(.caption).foregroundStyle(.secondary)
                }
            }
            LegendFlow(spacing: 14, lineSpacing: 6) {
                ForEach(lines) { line in
                    Toggle(isOn: Binding(get: { !hidden.contains(line.id) },
                                         set: { hiddenLines = GPULoad.setting(line.id, shown: $0, in: hiddenLines) })) {
                        HStack(spacing: 5) {
                            Circle().fill(palette[line.id] ?? Tone.grey).frame(width: 8, height: 8)
                            Text([line.name, note(line)].compactMap { $0 }.joined(separator: "  ·  "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .help(hidden.contains(line.id) ? "Show \(line.name) in this chart" : "Hide \(line.name) from this chart")
                }
            }
        }
    }
}

private struct ThroughputChart: View {
    let history: [EngineMonitor.Sample]
    let series: [String: EngineMonitor.Series]
    let span: ChartSpan
    /// The lines to draw, by key; nil for all of them.
    var only: Set<String>?
    @State private var hovered: Date?

    private struct Point: Identifiable {
        let id: String
        let time: Date
        let series: String
        let value: Double
    }

    /// Each server's legend name: its model, with the port when two servers run the same model.
    private var labels: [String: String] {
        let shared = Dictionary(grouping: series.values, by: \.model).filter { Set($0.value.map(\.port)).count > 1 }
        return series.mapValues { shared[$0.model] == nil ? $0.model : "\($0.model) :\($0.port)" }
    }

    var body: some View {
        let labels = self.labels
        let points = history.flatMap { sample in
            sample.throughput.filter { only?.contains($0.key) ?? true }.map { Point(id: "\($0.key)-\(sample.time.timeIntervalSince1970)", time: sample.time,
                                          series: labels[$0.key] ?? $0.key, value: $0.value) }
        }
        // Each line in its card's colour.
        var colors: [String: Color] = [:]
        for (id, label) in labels { colors[label] = series[id].map { ServerPalette.color(for: $0.place) } }
        let palette = colors
        let picked = nearest(history, to: hovered)
        let readout = (picked?.throughput ?? [:]).filter { only?.contains($0.key) ?? true }.map { (labels[$0.key] ?? $0.key, $0.value) }.sorted { $0.0 < $1.0 }
            .map { "\($0.0) \(String(format: "%.1f", $0.1))" }.joined(separator: "  ")
        return VStack(alignment: .leading, spacing: 12) {
            ChartHeader(title: "Throughput Over Time (tok/s)", time: picked?.time, readout: readout.isEmpty ? "no server online" : readout)
            Chart {
                if let picked {
                    RuleMark(x: .value("Time", picked.time)).foregroundStyle(Color.secondary.opacity(0.45))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                }
                ForEach(points) { point in
                    LineMark(x: .value("Time", point.time), y: .value("tok/s", point.value), series: .value("Server", point.series))
                        .foregroundStyle(by: .value("Server", point.series))
                        .interpolationMethod(.monotone)
                }
            }
            .chartXSelection(value: $hovered)
            .chartForegroundStyleScale { (name: String) in palette[name] ?? Tone.grey }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) { _ in AxisGridLine(); AxisValueLabel(format: span.axisFormat) } }
            .chartLegend(.hidden)
            .frame(height: 180)
            .overlay { if points.isEmpty { Text(history.isEmpty ? span.waiting : "No server online").font(.caption).foregroundStyle(.secondary) } }
            // Our own legend rather than Swift Charts': that one lays every name on fixed columns and lets a long
            // model name run off the card.
            ChartLegend(entries: Set(points.map(\.series)).sorted().map { ChartLegend.Entry(name: $0, color: palette[$0] ?? Tone.grey) })
        }
    }
}

// MARK: - Server cards

/// One server, whichever engine runs it: the figures every engine can report, then the ones only some do.
private struct ServerTile: View {
    let snapshot: ServerSnapshot
    let history: [EngineMonitor.Sample]
    let color: Color
    @AppStorage(CollapsedCards.key, store: Prefs.defaults) private var collapsedCards = ""

    private var folded: Bool { CollapsedCards.contains(collapsedCards, "server:" + snapshot.placeKey) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            if !folded { details }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(RoomColors.surface))
        .overlay(alignment: .leading) { UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 14).fill(color).frame(width: 3) }
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
    }

    /// Everything under the header, which a folded card hides.
    @ViewBuilder private var details: some View {
        let stats = self.stats
        if !stats.isEmpty {
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 12) {
                ForEach(Array(stride(from: 0, to: stats.count, by: 2)), id: \.self) { index in
                    GridRow {
                        stats[index]
                        if index + 1 < stats.count { stats[index + 1] } else { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                    }
                }
            }
        }
        if snapshot.isUp {
            // How much of this server Tokenmeter can see; clicking lists each figure.
            TelemetryMeter(rows: Confidence.telemetry(kind: Facility.kind(of: snapshot.engine), figures: Confidence.figures(of: snapshot)))
        }
        if snapshot.generationTPS != nil { sparkline }
        if let slots = snapshot.slots { slotDots(slots) }
        if let used = snapshot.memoryUsedGB {
            Bar(title: "Metal Memory", fraction: snapshot.memoryBudgetGB.map { used / max($0, 0.1) } ?? 0, tint: Tone.blue,
                value: snapshot.memoryBudgetGB.map { String(format: "%.1f / %.1f GB", used, $0) } ?? String(format: "%.1f GB", used))
        }
        if let fraction = snapshot.contextUsedFraction {
            Bar(title: "KV Cache (context in use)", fraction: fraction, tint: Tone.indigo,
                value: String(format: "%.1f%%", fraction * 100) + (snapshot.usableContext.map { " of \(shortTokens($0))" } ?? ""))
        }
        if snapshot.cacheHitRate != nil || snapshot.cachedTokens != nil {
            HStack(spacing: 18) {
                Text("Hit rate ").foregroundColor(.secondary) + Text(snapshot.cacheHitRate.map { String(format: "%.1f%%", $0 * 100) } ?? "—")
                Text("Reused ").foregroundColor(.secondary) + Text(snapshot.cachedTokens.map(compactTokens) ?? "—")
                if let context = snapshot.contextTokens {
                    Text("Context ").foregroundColor(.secondary) + Text(shortTokens(context))
                }
            }.font(.caption.monospacedDigit())
        }
        ServerInsights(extras: snapshot.extras, figures: snapshot.isUp ? Confidence.figures(of: snapshot) : [:])
        if let warning = snapshot.warning {
            Label(warning, systemImage: "memorychip").font(.caption).foregroundStyle(Tone.amber).fixedSize(horizontal: false, vertical: true)
        }
        if case .failed(let reason) = snapshot.status {
            Text(reason).font(.caption).foregroundStyle(Tone.red).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The figures every card shows, two to a row, as on the KDE app: each known one with its grade's dot, each
    /// missing one as a dash in the colour of why (never a zero). The extra ones show only when the engine
    /// reports them.
    private var stats: [Stat] {
        let figures = Confidence.figures(of: snapshot)
        let core = [
            Stat("Generation", snapshot.generationTPS.map { String(format: "%.1f", $0) }, unit: "tok/s", figure: figures["generationTPS"]),
            Stat("Prompt", snapshot.promptTPS.map { String(format: "%.1f", $0) }, unit: "tok/s", figure: figures["promptTPS"]),
            Stat("Active Req.", snapshot.activeRequests.map { "\($0)" }, figure: figures["activeRequests"]),
            Stat("Deferred Req.", snapshot.deferredRequests.map { "\($0)" }, figure: figures["deferredRequests"]),
            Stat("Tokens Gen.", snapshot.tokensGenerated.map(compactTokens), figure: figures["tokensGenerated"]),
            Stat("Prompt Tokens", snapshot.promptTokens.map(compactTokens), figure: figures["promptTokens"]),
            Stat("Uptime", snapshot.startedAt.map(Self.uptime)),
            Stat("Requests", snapshot.requestsServed.map { "\($0)" }, figure: figures["requestsServed"]),
        ]
        let extra = [
            Stat("Avg. Generation", snapshot.averageGenerationTPS.map { String(format: "%.1f", $0) }, unit: "tok/s"),
            Stat("Draft Step", snapshot.draftYield.map { String(format: "%.2f", $0) }, unit: snapshot.drafter == nil ? nil : "tok/step"),
        ]
        // A figure with nothing to say (a queue on an engine that never queues) is left out rather than dashed.
        let shown = core.filter { stat in
            if stat.value != nil { return true }
            if case .notApplicable? = stat.figure?.availability { return false }
            return snapshot.isUp
        }
        return shown + extra.filter { $0.value != nil }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(snapshot.model).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text(snapshot.status.label).font(.caption.weight(.semibold))
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(Capsule().fill(statusColor.opacity(0.85))).foregroundStyle(Tone.onTone)
                CollapseButton(collapsed: folded) {
                    withAnimation(.snappy) { collapsedCards = CollapsedCards.toggled(collapsedCards, "server:" + snapshot.placeKey) }
                }
            }
            HStack(spacing: 6) {
                Badge(text: ":\(snapshot.port)")
                Badge(text: snapshot.engine)
                if let version = snapshot.version { Badge(text: "v\(version)") }
            }
        }
    }

    private var statusColor: Color {
        switch snapshot.status {
        case .online: return Tone.green
        case .loading: return Tone.blue
        case .stopping: return Tone.amber
        case .failed: return Tone.red
        case .offline: return Tone.grey
        }
    }

    private var sparkline: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("tok/s").font(.caption).foregroundStyle(.secondary)
            Chart(history) { sample in
                LineMark(x: .value("Time", sample.time), y: .value("tok/s", sample.throughput[snapshot.id] ?? 0))
                    .foregroundStyle(color).interpolationMethod(.monotone)
            }
            .chartXAxis(.hidden).chartYAxis(.hidden)
            .frame(height: 40)
        }
    }

    private func slotDots(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Slots").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 5) {
                ForEach(0..<count, id: \.self) { index in
                    Circle().fill(index < (snapshot.activeRequests ?? 0) ? Tone.violet : Tone.violet.opacity(0.25)).frame(width: 9, height: 9)
                }
            }
        }
    }

    static func uptime(_ since: Date) -> String {
        let minutes = max(0, Int(Date().timeIntervalSince(since))) / 60
        if minutes >= 1440 { return "\(minutes / 1440)d \(minutes % 1440 / 60)h" }
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}

private struct Stat: View {
    let title: String
    let value: String?
    let unit: String?
    /// How the figure is known, or why it is missing; nil where nothing says, which shows neither a dot nor a
    /// coloured dash.
    let figure: Provenance?
    init(_ title: String, _ value: String?, unit: String? = nil, figure: Provenance? = nil) {
        self.title = title; self.value = value; self.unit = unit; self.figure = figure
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if let value {
                    FigureMark(name: title, figure: figure).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                    Text(value).font(.system(.callout, design: .monospaced).weight(.semibold))
                    if let unit { Text(unit).font(.caption2.monospaced()).foregroundStyle(.secondary) }
                } else {
                    FigureDash(name: title, figure: figure)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Bar: View {
    let title: String
    let fraction: Double
    let tint: Color
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                ProgressView(value: max(0, min(1, fraction))).tint(tint)
                Text(value).font(.caption.monospacedDigit()).fixedSize()
            }
        }
    }
}

/// The latest requests whose sender is known, from the proxy or an agent's report: who asked, which model,
/// how many tokens, how long the first one took and how fast the rest came.
private struct NamedRequestsCard: View {
    @ObservedObject var ledger = RequestLedger.shared

    var body: some View {
        if !ledger.recent.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Named Requests", detail: "Requests that came through the proxy or were reported by an agent")
                Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 6) {
                    GridRow {
                        ForEach(["Time", "Client", "Model", "Prompt", "Cache", "First", "Out", "Tok/s"], id: \.self) {
                            Text($0).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(Array(ledger.recent.suffix(8).reversed().enumerated()), id: \.offset) { _, note in
                        GridRow {
                            Text(note.at.formatted(date: .omitted, time: .standard)).gridColumnAlignment(.leading)
                            Text(note.client).lineLimit(1).gridColumnAlignment(.leading)
                            Text(note.model.isEmpty ? "—" : note.model).lineLimit(1).truncationMode(.middle).gridColumnAlignment(.leading)
                            Text(note.prompt > 0 ? note.prompt.formatted() : "—")
                            Text(note.prompt > 0 ? String(format: "%.0f%%", Double(note.cached) / Double(note.prompt) * 100) : "—")
                            Text(note.ttftMs.map { $0 >= 1000 ? String(format: "%.1fs", $0 / 1000) : String(format: "%.0fms", $0) } ?? "—")
                            Text(note.output > 0 ? note.output.formatted() : "—")
                            Text(note.outputSpeed.map { String(format: "%.1f", $0) } ?? "—").fontWeight(.semibold)
                        }
                    }
                }.font(.caption.monospacedDigit())
            }.card()
        }
    }
}

/// This machine's network cards with what they carry now, and the round trip to each machine Tokenmeter called
/// lately: all from traffic already flowing, never from test traffic.
private struct NetworkCardView: View {
    @ObservedObject var monitor = EngineMonitor.shared
    @ObservedObject var fleet = FleetStore.shared

    var body: some View {
        let cards = Array(monitor.network.prefix(3))
        let links = NetworkTimings.shared.links()
        VStack(alignment: .leading, spacing: 8) {
            Label("Network", systemImage: "network").font(.headline)
            if cards.isEmpty {
                Text("Reading the network cards…").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(cards, id: \.name) { card in
                HStack(spacing: 6) {
                    Text(card.name).font(.caption.weight(.medium))
                    if let link = card.linkName { Text(link).font(.caption2).foregroundStyle(.secondary) }
                    Spacer()
                    Text("↓ \(NetworkWords.rate(card.receivedPerSecond))  ↑ \(NetworkWords.rate(card.sentPerSecond))")
                        .font(.caption.monospacedDigit())
                }
                .help("Bytes a second through \(card.name) since the last refresh, from the counters macOS keeps for it.")
            }
            if !links.isEmpty {
                Divider()
                ForEach(links.prefix(4), id: \.host) { link in
                    HStack(spacing: 6) {
                        GradeMark(grade: .timed, size: 6)
                        Text(fleet.machineName(at: link.host) ?? link.host).font(.caption)
                        Spacer()
                        Text("\(NetworkWords.milliseconds(link.roundTripMs))  ·  jitter \(NetworkWords.milliseconds(link.jitterMs))")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .help(NetworkWords.linkMethod)
                }
            }
            if !monitor.helperTraffic.isEmpty {
                Divider()
                ForEach(monitor.helperTraffic.prefix(3), id: \.peer) { flow in
                    HStack(spacing: 6) {
                        Circle().fill(Tone.lime).frame(width: 6, height: 6)
                        Text("Prefill helper → \(fleet.machineName(at: flow.peer) ?? flow.peer)").font(.caption)
                        Spacer()
                        Text("↑ \(NetworkWords.rate(flow.sentPerSecond))").font(.caption.monospacedDigit())
                    }
                    .help(NetworkWords.helperMethod)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Today's tokens at a glance; the full history is on Usage.
private struct TodayCard: View {
    @ObservedObject var store: AppStore
    @ObservedObject var usage = UsageStore.shared

    var body: some View {
        let today = usage.usage(on: Date()) ?? DayUsage()
        VStack(alignment: .leading, spacing: 10) {
            Label("Today", systemImage: "chart.bar.xaxis").font(.headline)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(compactTokens(today.total)).font(.system(size: 28, weight: .bold)).monospacedDigit()
                Text("tokens").foregroundStyle(.secondary)
            }
            Text("\(today.requests) requests  ·  \(usage.currentStreak)-day streak").font(.caption).foregroundStyle(.secondary)
            Button("View Usage") { store.page = .usage }.buttonStyle(.link)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
