import Charts
import SwiftUI

/// The sidebar's Servers section: this Mac first, then every machine added under Other Machines, each with a dot
/// that says whether it answers.
struct ServersSection: View {
    @ObservedObject var fleet = FleetStore.shared

    var body: some View {
        Section("Servers") {
            // The tag must stay the outermost modifier, or the row can't be selected (see MainWindow.row).
            ServerRow(title: "This Mac", online: true, help: StatusReport.machineName)
                .tag(SidebarItem.server("here"))
            ForEach(fleet.peers) { peer in
                ServerRow(title: peer.report?.host ?? peer.address, online: peer.isOnline,
                          help: peer.address + (peer.isOnline ? "" : " · not answering"))
                    .tag(SidebarItem.server(peer.address))
            }
        }
    }
}

private struct ServerRow: View {
    let title: String
    let online: Bool
    let help: String

    var body: some View {
        HStack(spacing: 2) {
            Label(title, systemImage: "server.rack").lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            Circle().fill(online ? Tone.green : Color.secondary.opacity(0.5)).frame(width: 7, height: 7)
                .accessibilityLabel(online ? "Online" : "Not answering")
        }
        .contentShape(Rectangle())
        .help(help)
    }
}

/// One machine of the Servers section: this Mac, or another machine's Tokenmeter as it reports itself. Power,
/// processor, graphics, memory, thermals, disk and network, with charts over the Monitor's spans, the inference
/// servers running on it, and what the machine is.
struct ServerView: View {
    /// "here", or the address the machine was added by.
    let machine: String
    @ObservedObject var local = MachineMonitor.shared
    @ObservedObject var fleet = FleetStore.shared
    @ObservedObject var monitor = EngineMonitor.shared
    @AppStorage("chartSpan", store: Prefs.defaults) private var span: ChartSpan = .minutes
    @AppStorage(ElectricityRate.key, store: Prefs.defaults) private var rate: Double = 0
    @AppStorage(ElectricityRate.currencyKey, store: Prefs.defaults) private var currency: String = "$"
    @AppStorage("costModel") private var costModel = "sonnet"
    @ObservedObject private var prices = CloudPrices.shared

    private var isLocal: Bool { machine == "here" }
    private var peer: FleetStore.Peer? { fleet.peers.first { $0.address == machine } }
    private var online: Bool { isLocal || peer?.isOnline == true }
    private var stats: MachineStats? { isLocal ? local.current : peer?.report?.machine }
    private var samples: [MachineSample] {
        (isLocal ? local.history : fleet.machineHistories[machine] ?? MachineHistory()).samples(span.rawValue)
    }
    private var servers: [StatusReport.Server] {
        isLocal ? monitor.servers.map(StatusReport.server) : peer?.report?.servers ?? []
    }
    private var name: String { isLocal ? "This Mac" : peer?.report?.host ?? machine }
    /// What the Doctor found on the machine; nil when its Tokenmeter is from before the Doctor.
    private var findings: [DoctorFinding]? { isLocal ? DoctorStore.shared.findings : peer?.report?.doctor }
    /// Tokens written today on the machine.
    private var todayOutput: Int { isLocal ? UsageStore.shared.usage(on: Date())?.output ?? 0 : peer?.report?.today.output ?? 0 }

    var body: some View {
        PageScaffold(title: name, subtitle: subtitle) {
            if let stats, online {
                HStack {
                    Picker("Charts", selection: $span) {
                        ForEach(ChartSpan.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer()
                    if let booted = stats.info.bootedAt {
                        Text("Up \(uptime(since: booted))").font(.sized(.caption)).foregroundStyle(.secondary)
                    }
                }
                tiles(stats)
                if let findings { DoctorCard(findings: findings, foldKey: "doctor:" + machine, machine: machine, name: name, stats: stats) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 400), spacing: 14, alignment: .top)], spacing: 14) {
                    PowerCard(power: stats.power, samples: samples, span: span, rate: $rate, currency: $currency)
                    CPUCard(cpu: stats.cpu, info: stats.info, samples: samples, span: span)
                    GPUCard(gpu: stats.gpu, info: stats.info, memoryTotalGB: stats.memory.totalGB, thermalsGPU: stats.thermals.gpu,
                            cards: stats.cardFacts, samples: samples, span: span)
                    MemoryCard(memory: stats.memory, samples: samples, span: span)
                    ThermalsCard(thermals: stats.thermals, samples: samples, span: span)
                    DiskCard(disk: stats.disk, samples: samples, span: span)
                }
                NetworkPanel(network: stats.network, system: isLocal ? StatusReport.current(history: false).system : peer?.report?.system,
                             servers: servers, samples: samples, span: span)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 400), spacing: 14, alignment: .top)], spacing: 14) {
                    TokensPerWattCard(power: stats.power, servers: servers, todayOutput: todayOutput, rate: rate, currency: currency,
                                      cloud: prices.model(costModel))
                    HeadroomCard(headroom: stats.headroom, gpu: stats.gpu)
                }
                TimelineCard(samples: samples, span: span)
                DetailsCard(groups: stats.detailFacts)
                EnginesCard(shares: EngineShare.shares(servers, memoryTotalGB: stats.memory.totalGB, watts: stats.power?.watts),
                            processes: stats.processes ?? [])
                InfoCard(info: stats.info, name: isLocal ? StatusReport.machineName : name, address: isLocal ? nil : machine)
            } else {
                notice
            }
        }
    }

    private var subtitle: String {
        let info = stats?.info
        return [isLocal ? StatusReport.machineName : nil, info?.chip, info?.os, isLocal ? nil : machine]
            .compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder private var notice: some View {
        VStack(alignment: .leading, spacing: 4) {
            if isLocal {
                Text("Collecting").font(.sized(.headline))
                Text("The first reading comes a couple of seconds after Tokenmeter starts.").font(.sized(.callout)).foregroundStyle(.secondary)
            } else if let peer, !peer.isOnline {
                Text("No Answer").font(.sized(.headline))
                Text(peer.seen.map { "No answer from \(machine) since \($0.formatted(date: .omitted, time: .shortened))." }
                     ?? "Nothing from \(machine) yet. On that machine, switch off \"Keep This Machine to Itself\" in Tokenmeter's settings.")
                    .font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if peer != nil {
                Text("No Machine Figures").font(.sized(.headline))
                Text("\(name)’s Tokenmeter doesn't report its machine figures yet. Update it there to see them here.")
                    .font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Not Listed").font(.sized(.headline))
                Text("\(machine) is no longer in the list of machines.").font(.sized(.callout)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func tiles(_ stats: MachineStats) -> some View {
        let today = stats.power?.days[MachineMonitor.dayFormat.string(from: Date())] ?? 0
        let pressure = pressureName(stats.memory.pressure).lowercased()
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 14)], spacing: 14) {
            Tile("Power", stats.power.map { wattsText($0.watts) }, stats.power == nil ? "not measured here" : "\(energyText(today)) today").card()
            Tile("CPU", percentText(stats.cpu.percent), stats.cpu.load.map { String(format: "load %.2f", $0[0]) } ?? "\(stats.cpu.cores.count) cores").card()
            Tile("GPU", stats.gpu?.percent.map(percentText), stats.gpu?.memoryUsedGB.map { "\(gbText($0)) in use" } ?? "no GPU figures").card()
            Tile("Memory", gbText(stats.memory.usedGB), "of \(gbText(stats.memory.totalGB)) · \(pressure)").card()
            Tile("Temperature", stats.thermals.cpu.map(degreesText),
                 stats.thermals.throttling == true ? "throttling" : stats.thermals.state ?? "processor").card()
            Tile("Disk Free", stats.disk.map { gbText($0.freeGB) }, stats.disk.map { "of \(gbText($0.totalGB))" } ?? "").card()
        }
    }
}

// MARK: - Formats

private func gbText(_ value: Double) -> String { String(format: value >= 100 ? "%.0f GB" : "%.1f GB", value) }
private func percentText(_ value: Double) -> String { String(format: "%.0f%%", value) }
private func degreesText(_ value: Double) -> String { String(format: "%.0f °C", value) }
private func wattsText(_ value: Double) -> String { String(format: value >= 100 ? "%.0f W" : "%.1f W", value) }
private func energyText(_ wattHours: Double) -> String {
    wattHours >= 1000 ? String(format: "%.2f kWh", wattHours / 1000) : String(format: wattHours >= 100 ? "%.0f Wh" : "%.1f Wh", wattHours)
}
private func rateText(_ megabytes: Double?) -> String {
    guard let megabytes else { return "—" }
    return megabytes >= 1 ? String(format: megabytes >= 100 ? "%.0f MB/s" : "%.1f MB/s", megabytes) : String(format: "%.0f KB/s", megabytes * 1000)
}
private func pressureName(_ level: Int) -> String { level >= 4 ? "Critical" : level >= 2 ? "Elevated" : level >= 1 ? "Normal" : "Unknown" }
private func uptime(since date: Date) -> String {
    let seconds = max(0, Int(Date().timeIntervalSince(date)))
    let days = seconds / 86_400, hours = seconds % 86_400 / 3600, minutes = seconds % 3600 / 60
    return days > 0 ? "\(days)d \(hours)h" : "\(hours)h \(minutes)m"
}

// MARK: - Pieces

/// A caption over a monospaced figure.
private struct Figure: View {
    let title: String
    let value: String
    var large = false
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.sized(.caption)).foregroundStyle(.secondary)
            Text(value).font(.sized(large ? .title3 : .callout, design: .monospaced).weight(.semibold))
        }
    }
}

private struct CardTitle: View {
    let title: String
    var body: some View { Text(title).font(.sized(.headline)).lineLimit(1) }
}

/// A bar split into coloured parts by size.
private struct StackedBar: View {
    struct Part: Identifiable {
        let name: String
        let value: Double
        let color: Color
        var id: String { name }
    }
    let parts: [Part]

    var body: some View {
        let shown = parts.filter { $0.value > 0 }
        let total = shown.reduce(0) { $0 + $1.value }
        GeometryReader { geometry in
            HStack(spacing: 2) {
                ForEach(shown) { part in
                    RoundedRectangle(cornerRadius: 3).fill(part.color)
                        .frame(width: total > 0 ? max(2, (geometry.size.width - CGFloat(shown.count - 1) * 2) * part.value / total) : 0)
                        .help("\(part.name): \(String(format: "%.1f", part.value))")
                }
            }
        }
        .frame(height: 12)
    }
}

private struct Legend: View {
    struct Entry {
        let name: String
        let color: Color
    }
    let entries: [Entry]
    var body: some View {
        HStack(spacing: 14) {
            ForEach(entries, id: \.name) { entry in
                HStack(spacing: 5) {
                    Circle().fill(entry.color).frame(width: 8, height: 8)
                    Text(entry.name).font(.sized(.caption)).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Lines over the chosen span, one per figure.
private struct MachineChart: View {
    struct Line {
        let name: String
        let color: Color
        let value: (MachineSample) -> Double?
    }
    private struct Point: Identifiable {
        let id: Int
        let series: String
        let time: Date
        let value: Double
    }

    let samples: [MachineSample]
    let lines: [Line]
    let span: ChartSpan
    /// The top of the scale; nil scales to the data.
    var maximum: Double? = nil
    var unit = ""

    var body: some View {
        var points: [Point] = []
        for line in lines {
            for sample in samples {
                if let value = line.value(sample), value.isFinite {
                    points.append(Point(id: points.count, series: line.name, time: sample.time, value: value))
                }
            }
        }
        let top = maximum ?? max(1, (points.map(\.value).max() ?? 0) * 1.1)
        return Chart(points) { point in
            LineMark(x: .value("Time", point.time), y: .value(unit, point.value), series: .value("Figure", point.series))
                .foregroundStyle(by: .value("Figure", point.series))
                .interpolationMethod(.monotone)
        }
        .chartForegroundStyleScale(domain: lines.map(\.name), range: lines.map(\.color))
        .chartYScale(domain: 0...top)
        .chartYAxis { AxisMarks(position: .leading) { value in
            AxisGridLine()
            AxisValueLabel { if let number = value.as(Double.self) { Text(String(format: number >= 10 || number == 0 ? "%.0f" : "%.1f", number) + unit) } }
        } }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisGridLine(); AxisValueLabel(format: span.axisFormat) } }
        .chartLegend(lines.count > 1 ? .visible : .hidden)
        .frame(height: 130)
        .overlay { if points.isEmpty { Text(span.waiting).font(.sized(.caption)).foregroundStyle(.secondary) } }
    }
}

// MARK: - Cards

private struct PowerCard: View {
    let power: MachineStats.Power?
    let samples: [MachineSample]
    let span: ChartSpan
    @Binding var rate: Double
    @Binding var currency: String

    private struct Day: Identifiable {
        let id: String
        let label: String
        let wattHours: Double
    }

    private var week: [Day] {
        let format = MachineMonitor.dayFormat
        return (0..<7).reversed().map { back in
            let date = Calendar.current.date(byAdding: .day, value: -back, to: Date()) ?? Date()
            let key = format.string(from: date)
            return Day(id: key, label: back == 0 ? "Today" : date.formatted(.dateTime.weekday(.abbreviated)), wattHours: power?.days[key] ?? 0)
        }
    }

    private func cost(_ wattHours: Double) -> String? {
        rate > 0 ? currency + String(format: "%.2f", wattHours / 1000 * rate) : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "Power")
            if let power {
                let today = power.days[MachineMonitor.dayFormat.string(from: Date())] ?? 0
                HStack(spacing: 20) {
                    Figure(title: "Now", value: wattsText(power.watts), large: true)
                    Figure(title: "Today", value: energyText(today))
                    if let cost = cost(today) { Figure(title: "Cost Today", value: cost) }
                }
                StackedBar(parts: [.init(name: "CPU", value: power.cpu ?? 0, color: Tone.blue),
                                   .init(name: "GPU", value: power.gpu ?? 0, color: Tone.violet),
                                   .init(name: "Neural Engine", value: power.neuralEngine ?? 0, color: Tone.lilac)])
                Legend(entries: [power.cpu.map { Legend.Entry(name: "CPU \(wattsText($0))", color: Tone.blue) },
                                 power.gpu.map { Legend.Entry(name: "GPU \(wattsText($0))", color: Tone.violet) },
                                 power.neuralEngine.map { Legend.Entry(name: "Neural Engine \(wattsText($0))", color: Tone.lilac) }].compactMap { $0 })
                MachineChart(samples: samples, lines: [.init(name: "Total", color: Tone.slate) { $0.watts },
                                                       .init(name: "CPU", color: Tone.blue) { $0.cpuWatts },
                                                       .init(name: "GPU", color: Tone.violet) { $0.gpuWatts }],
                             span: span, unit: " W")
                Text("Energy by Day").font(.sized(.caption)).foregroundStyle(.secondary)
                Chart(week) { day in
                    BarMark(x: .value("Day", day.label), y: .value("Wh", day.wattHours)).foregroundStyle(Tone.indigo.opacity(0.8))
                }
                .chartXScale(domain: week.map(\.label))
                .frame(height: 100)
                .help(week.map { "\($0.label): \(energyText($0.wattHours))" + (cost($0.wattHours).map { " · \($0)" } ?? "") }.joined(separator: "\n"))
            } else {
                Text("This machine doesn't say what it draws (an Intel Mac, or a Linux machine whose energy counters only root can read).")
                    .font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                Text("Electricity price").font(.sized(.caption)).foregroundStyle(.secondary)
                TextField("$", text: $currency).frame(width: 36)
                TextField("0.30", value: $rate, format: .number).frame(width: 64)
                Text("per kWh").font(.sized(.caption)).foregroundStyle(.secondary)
            }
            .textFieldStyle(.roundedBorder).controlSize(.small)
            .help("What a kilowatt-hour costs you, to put a price on each machine's energy.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct CPUCard: View {
    let cpu: MachineStats.CPU
    let info: MachineStats.Info
    let samples: [MachineSample]
    let span: ChartSpan

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "CPU")
            HStack(spacing: 20) {
                Figure(title: "Usage", value: percentText(cpu.percent), large: true)
                if let load = cpu.load { Figure(title: "Load (1, 5, 15 min)", value: load.map { String(format: "%.2f", $0) }.joined(separator: "  ")) }
                if let mhz = cpu.mhz { Figure(title: "Clock", value: String(format: "%.2f GHz", mhz / 1000)) }
            }
            MachineChart(samples: samples, lines: [.init(name: "CPU", color: Tone.blue) { $0.cpu }], span: span, maximum: 100, unit: "%")
            Text("\(cpu.cores.count) cores" + (info.performanceCores.map { p in " · \(p) performance, \(info.efficiencyCores ?? 0) efficiency" } ?? ""))
                .font(.sized(.caption)).foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(cpu.cores.enumerated()), id: \.offset) { index, load in
                    let efficiency = cpu.kinds?[safe: index] == "E"
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.15))
                        RoundedRectangle(cornerRadius: 2).fill(efficiency ? Tone.blue.opacity(0.45) : Tone.blue)
                            .frame(height: 56 * max(0, min(1, load / 100)))
                    }
                    .frame(maxWidth: .infinity).frame(height: 56)
                    .help("\(efficiency ? "Efficiency" : cpu.kinds == nil ? "" : "Performance") core \(index + 1): \(percentText(load))")
                }
            }
            .animation(.easeOut(duration: 0.25), value: cpu.cores)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

private struct GPUCard: View {
    let gpu: MachineStats.GPU?
    let info: MachineStats.Info
    let memoryTotalGB: Double
    let thermalsGPU: Double?
    /// Each card's own figures in words (`MachineStats.cardFacts`).
    let cards: [GPUCardFacts]
    let samples: [MachineSample]
    let span: ChartSpan

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "GPU" + (info.gpuName.map { " · \($0)" } ?? ""))
            if let gpu {
                HStack(spacing: 20) {
                    Figure(title: "Usage", value: gpu.percent.map(percentText) ?? "—", large: true)
                    if let temperature = gpu.temperature ?? thermalsGPU { Figure(title: "Temperature", value: degreesText(temperature)) }
                    if let mhz = gpu.mhz { Figure(title: "Clock", value: String(format: "%.0f MHz", mhz)) }
                    if let fan = gpu.fanPercent { Figure(title: "Fan", value: percentText(fan)) }
                }
                if let used = gpu.memoryUsedGB {
                    let total = gpu.memoryTotalGB ?? memoryTotalGB
                    VStack(alignment: .leading, spacing: 5) {
                        Text(gpu.memoryTotalGB == nil ? "Memory in Use by the GPU (shared)" : "Graphics Memory").font(.sized(.caption)).foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            ProgressView(value: total > 0 ? max(0, min(1, used / total)) : 0).tint(Tone.violet)
                            Text("\(gbText(used)) of \(gbText(total))").font(.sized(.caption).monospacedDigit()).fixedSize()
                        }
                    }
                }
                MachineChart(samples: samples, lines: [.init(name: "GPU", color: Tone.violet) { $0.gpu }], span: span, maximum: 100, unit: "%")
                ForEach(cards) { card in
                    CardFactsBlock(card: card, named: cards.count > 1)
                }
                if let cores = info.gpuCores, cores > 0 {
                    Text("\(cores) cores" + (info.gpuCoreKind.map { " (\($0)s)" } ?? "") + " · the GPU doesn't report each core's load, simulated")
                        .font(.sized(.caption)).foregroundStyle(.secondary)
                    GPUCoreBars(count: min(cores, 80), load: gpu.percent ?? 0)
                        .help("All \(cores) GPU cores share one load figure: \(gpu.percent.map(percentText) ?? "not reported").")
                }
            } else {
                Text("This machine reports no GPU figures.").font(.sized(.callout)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// One graphics card's own figures: what holds it back, its power limit, its slot, its memory errors.
private struct CardFactsBlock: View {
    let card: GPUCardFacts
    /// Whether to say which card, on a machine with several.
    let named: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack(spacing: 8) {
                Text(named ? card.name : "This Card").font(.sized(.callout).weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
                if let status = card.status { FactPill(fact: status) }
            }
            FactGrid(facts: card.figures)
        }
    }
}

/// The rest of what the machine says, a group at a time: clock policy, paging, each disk, fans, error counts.
/// Nothing is drawn for a machine that reports none of it.
private struct DetailsCard: View {
    let groups: [MachineFactGroup]

    var body: some View {
        if !groups.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(title: "More From This Machine")
                ForEach(groups) { group in
                    DetailsGroup(group: group, first: group.id == groups.first?.id)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
    }
}

private struct DetailsGroup: View {
    let group: MachineFactGroup
    let first: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !first { Divider() }
            Text(group.title).font(.sized(.callout).weight(.semibold))
            FactGrid(facts: group.figures, minimum: group.id == "disks" ? 220 : 110)
        }
    }
}

/// A fact's colour: red, amber, green, or the text's own.
func factColor(_ tone: String) -> Color {
    switch tone {
    case "bad": return Tone.red
    case "warn": return Tone.amber
    case "good": return Tone.green
    default: return .primary
    }
}

/// A fact as a small rounded label, coloured by how it reads.
struct FactPill: View {
    let fact: MachineFact

    var body: some View {
        let plain = fact.tone.isEmpty
        Text(fact.value)
            .font(.sized(.caption2).weight(.semibold))
            .foregroundStyle(plain ? Color.primary : Color.white)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Capsule().fill(plain ? Color.secondary.opacity(0.18) : factColor(fact.tone)))
            .help(fact.help ?? "")
    }
}

/// Facts in columns, as many as fit: a caption over each value.
struct FactGrid: View {
    let facts: [MachineFact]
    /// The narrowest a column gets.
    var minimum: CGFloat = 110

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum), spacing: 16, alignment: .topLeading)], alignment: .leading, spacing: 10) {
            ForEach(facts) { fact in
                VStack(alignment: .leading, spacing: 3) {
                    Text(fact.title).font(.sized(.caption)).foregroundStyle(.secondary)
                    Text(fact.value).font(.sized(.callout, design: .monospaced).weight(.semibold)).foregroundStyle(factColor(fact.tone))
                }
                .help(fact.help ?? "")
            }
        }
    }
}

/// A bar per GPU core, at most 80 (an RTX 5090's 170 then share them). No driver reports each core's own load, so each bar is the GPU's one load figure give or
/// take up to 5 points, drawn afresh with every reading; an idle GPU stays flat. Drawn as one canvas so a card with a
/// hundred or more cores stays cheap, the gaps closing up as the bars get thin.
private struct GPUCoreBars: View {
    let count: Int
    let load: Double
    /// Each bar's offset from the load, -5 to +5, new with every reading.
    @State private var offsets: [Double] = []

    var body: some View {
        Canvas { context, size in
            guard count > 0 else { return }
            let slot = size.width / CGFloat(count)
            let gap: CGFloat = slot >= 6 ? 2 : slot >= 2 ? 1 : 0
            let corner: CGFloat = slot >= 6 ? 2 : 0
            for index in 0..<count {
                let x = CGFloat(index) * slot + gap / 2
                let width = max(1, slot - gap)
                context.fill(Path(roundedRect: CGRect(x: x, y: 0, width: width, height: size.height), cornerRadius: corner),
                             with: .color(Color.secondary.opacity(0.15)))
                let shown = load > 0 ? max(0, min(100, load + (index < offsets.count ? offsets[index] : 0))) : 0
                let filled = size.height * CGFloat(shown / 100)
                if filled > 0 {
                    context.fill(Path(roundedRect: CGRect(x: x, y: size.height - filled, width: width, height: filled), cornerRadius: corner),
                                 with: .color(Tone.violet))
                }
            }
        }
        .frame(height: 56)
        .onAppear(perform: shuffle)
        .onChange(of: load) { shuffle() }
        .onChange(of: count) { shuffle() }
    }

    private func shuffle() {
        offsets = (0..<count).map { _ in Double.random(in: -5...5) }
    }
}

private struct MemoryCard: View {
    let memory: MachineStats.Memory
    let samples: [MachineSample]
    let span: ChartSpan

    var body: some View {
        let parts: [StackedBar.Part] = [
            memory.appGB.map { .init(name: "Apps", value: $0, color: Tone.pink) },
            memory.wiredGB.map { .init(name: "Wired", value: $0, color: Tone.blue) },
            memory.compressedGB.map { .init(name: "Compressed", value: $0, color: Tone.indigo) },
            memory.cachedGB.map { .init(name: "Cached Files", value: $0, color: Tone.slate) }
        ].compactMap { $0 }.filter { $0.value > 0.05 }
        let listed = parts.reduce(0) { $0 + $1.value }
        let tint: Color = memory.pressure >= 4 ? Tone.red : memory.pressure >= 2 ? Tone.amber : Tone.green
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                CardTitle(title: "Memory")
                Spacer()
                Text("\(pressureName(memory.pressure)) pressure").font(.sized(.caption).weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Capsule().fill(tint.opacity(0.85))).foregroundStyle(Tone.onTone)
            }
            HStack(spacing: 20) {
                Figure(title: "In Use", value: gbText(memory.usedGB), large: true)
                Figure(title: "Free", value: gbText(max(0, memory.totalGB - memory.usedGB)))
                Figure(title: "Total", value: gbText(memory.totalGB))
            }
            StackedBar(parts: parts + [.init(name: "Free", value: max(0, memory.totalGB - listed), color: Color.secondary.opacity(0.2))])
            Legend(entries: parts.map { Legend.Entry(name: "\($0.name) \(gbText($0.value))", color: $0.color) })
            if (memory.swapTotalGB ?? 0) > 0 || memory.swapUsedGB > 0 {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Swap").font(.sized(.caption)).foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        ProgressView(value: (memory.swapTotalGB ?? 0) > 0 ? min(1, memory.swapUsedGB / memory.swapTotalGB!) : 0)
                            .tint(memory.swapUsedGB > 1 ? Tone.amber : Tone.grey)
                        Text(gbText(memory.swapUsedGB) + (memory.swapTotalGB.map { " of \(gbText($0))" } ?? ""))
                            .font(.sized(.caption).monospacedDigit()).fixedSize()
                    }
                }
            }
            MachineChart(samples: samples, lines: [.init(name: "Memory", color: Tone.pink) { $0.memory }], span: span, maximum: 100, unit: "%")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct ThermalsCard: View {
    let thermals: MachineStats.Thermals
    let samples: [MachineSample]
    let span: ChartSpan

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                CardTitle(title: "Thermals")
                Spacer()
                if let throttling = thermals.throttling {
                    Text(throttling ? "Throttling" : "Not throttling").font(.sized(.caption).weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Capsule().fill((throttling ? Tone.red : Tone.green).opacity(0.85))).foregroundStyle(Tone.onTone)
                }
            }
            HStack(spacing: 20) {
                Figure(title: "CPU", value: thermals.cpu.map(degreesText) ?? "—", large: true)
                Figure(title: "GPU", value: thermals.gpu.map(degreesText) ?? "—", large: true)
                if let state = thermals.state { Figure(title: "State", value: state.capitalized) }
            }
            if thermals.cpu == nil && thermals.gpu == nil {
                Text("No temperature sensors can be read on this machine.").font(.sized(.callout)).foregroundStyle(.secondary)
            } else {
                MachineChart(samples: samples, lines: [.init(name: "CPU", color: Tone.blue) { $0.cpuTemp }, .init(name: "GPU", color: Tone.violet) { $0.gpuTemp }],
                             span: span, unit: "°")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct DiskCard: View {
    let disk: MachineStats.Disk?
    let samples: [MachineSample]
    let span: ChartSpan

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "Disk")
            if let disk {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Free space where your home folder is").font(.sized(.caption)).foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        ProgressView(value: disk.totalGB > 0 ? max(0, min(1, 1 - disk.freeGB / disk.totalGB)) : 0)
                            .tint(disk.freeGB < disk.totalGB * 0.1 ? Tone.red : Tone.blue)
                        Text("\(gbText(disk.freeGB)) free").font(.sized(.caption).monospacedDigit()).fixedSize()
                    }
                }
            }
            HStack(spacing: 20) {
                Figure(title: "Read", value: rateText(disk?.readMBs))
                Figure(title: "Write", value: rateText(disk?.writeMBs))
            }
            MachineChart(samples: samples, lines: [.init(name: "Read", color: Tone.blue) { $0.read }, .init(name: "Write", color: Tone.pink) { $0.write }],
                         span: span, unit: " MB/s")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// The machine's network across the page's width: each card against its link speed, the machines it called with
/// round trip and jitter, and oMLX's prefill offload. All from traffic already flowing; nothing is sent to measure.
private struct NetworkPanel: View {
    let network: MachineStats.Network?
    let system: StatusReport.System?
    let servers: [StatusReport.Server]
    let samples: [MachineSample]
    let span: ChartSpan
    @ObservedObject var fleet = FleetStore.shared

    private func name(_ host: String) -> String { fleet.machineName(at: host) ?? host }
    private var helped: [HelpedModel] { HelpedModel.of(servers) }

    var body: some View {
        let cards = system?.network ?? [], links = system?.links ?? [], sending = system?.helperTraffic ?? []
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                CardTitle(title: "Network")
                Spacer()
                Text("From traffic already flowing; nothing is sent only to measure").font(.sized(.caption)).foregroundStyle(.secondary)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 28) { interfaces(cards).frame(minWidth: 340); others(links, sending).frame(minWidth: 340) }
                VStack(alignment: .leading, spacing: 14) { interfaces(cards); others(links, sending) }
            }
            MachineChart(samples: samples, lines: [.init(name: "Received", color: Tone.indigo) { $0.received }, .init(name: "Sent", color: Tone.lilac) { $0.sent }],
                         span: span, unit: " MB/s")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func interfaces(_ cards: [NetworkCard]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 20) {
                Figure(title: "Received", value: rateText(network?.receivedMBs))
                Figure(title: "Sent", value: rateText(network?.sentMBs))
            }
            if !cards.isEmpty { Text("Interfaces").font(.sized(.caption).weight(.semibold)).foregroundStyle(.secondary) }
            ForEach(cards, id: \.name) { card in
                let link = Double(card.speedMbps ?? 0) * 125_000
                let busiest = max(card.receivedPerSecond, card.sentPerSecond)
                VStack(alignment: .leading, spacing: 5) {
                    Text([card.name, card.linkName, link > 0 ? "\(Int((busiest / link * 100).rounded()))% of the link" : nil]
                            .compactMap { $0 }.joined(separator: "  ·  "))
                        .font(.sized(.caption)).foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        ProgressView(value: link > 0 ? max(0, min(1, busiest / link)) : 0).tint(link > 0 && busiest / link > 0.8 ? Tone.amber : Tone.indigo)
                        Text("↓ \(NetworkWords.rate(card.receivedPerSecond))   ↑ \(NetworkWords.rate(card.sentPerSecond))")
                            .font(.sized(.caption).monospacedDigit()).fixedSize()
                    }
                }
                .help("Bytes a second through \(card.name) since the last refresh, from the counters the system keeps for it. The bar is the busier direction against the link speed"
                      + (link > 0 ? "." : ", which this card doesn't report."))
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func others(_ links: [NetworkTimings.Link], _ sending: [HelperFlow]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("To other machines").font(.sized(.caption).weight(.semibold)).foregroundStyle(.secondary)
            if links.isEmpty {
                Text("No calls to other machines in the last minute.").font(.sized(.caption)).foregroundStyle(.secondary)
            } else {
                Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 5) {
                    GridRow {
                        Text("Machine").gridColumnAlignment(.leading)
                        Text("Round trip"); Text("Jitter"); Text("Calls")
                    }.font(.sized(.caption2)).foregroundStyle(.secondary)
                    ForEach(links, id: \.host) { link in
                        GridRow {
                            Text(name(link.host) == link.host ? link.host : "\(name(link.host))  (\(link.host))").lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(NetworkWords.milliseconds(link.roundTripMs)).monospacedDigit()
                            Text(NetworkWords.milliseconds(link.jitterMs)).monospacedDigit()
                                .foregroundStyle(link.jitterMs > link.roundTripMs ? Tone.amber : Color.primary)
                            Text("\(link.calls)").monospacedDigit()
                        }
                        .font(.sized(.callout))
                        .help(NetworkWords.linkMethod)
                    }
                }
            }
            if !helped.isEmpty || !sending.isEmpty {
                Text("Prefill offload").font(.sized(.caption).weight(.semibold)).foregroundStyle(.secondary).padding(.top, 6)
            }
            ForEach(helped) { entry in
                HStack(spacing: 8) {
                    Circle().fill(entry.helper.reading ? Tone.lime : Tone.grey).frame(width: 8, height: 8)
                    Text((entry.helper.reading ? "Reading prompts via " : "Helper ") + name(entry.helper.name) + "  ·  " + entry.model)
                        .font(.sized(.callout)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    Text(entry.helper.reading && entry.helper.held != nil
                         ? (entry.helper.used.map { "\($0)/" } ?? "") + "\(entry.helper.held!) layers"
                         : entry.helper.stateWords.lowercased())
                        .font(.sized(.callout).monospacedDigit()).foregroundStyle(entry.helper.reading ? Tone.lime : Color.secondary)
                }
                .help(entry.helper.line + (entry.helper.lastLine.map { "\n" + $0 } ?? ""))
            }
            ForEach(sending, id: \.peer) { flow in
                HStack(spacing: 8) {
                    Circle().fill(Tone.lime).frame(width: 8, height: 8)
                    Text("Helping \(name(flow.peer)) read its prompts").font(.sized(.callout)).lineLimit(1)
                    Spacer(minLength: 6)
                    Text("↑ \(NetworkWords.rate(flow.sentPerSecond))  ↓ \(NetworkWords.rate(flow.receivedPerSecond))")
                        .font(.sized(.callout).monospacedDigit()).foregroundStyle(Tone.lime)
                }
                .help(NetworkWords.helperMethod)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct EnginesCard: View {
    let shares: [EngineShare]
    let processes: [MachineStats.Process]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "Engines on This Server")
            if shares.isEmpty {
                Text("No inference server found on this machine.").font(.sized(.callout)).foregroundStyle(.secondary)
            }
            ForEach(shares, id: \.server.id) { share in
                let server = share.server
                HStack(spacing: 12) {
                    Circle().fill(server.isUp ? Tone.green : Color.secondary.opacity(0.5)).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(server.model.isEmpty ? "No model loaded" : server.model).font(.sized(.callout).weight(.medium)).lineLimit(1).truncationMode(.middle)
                        Text("\(server.engine) · :\(String(server.port))").font(.sized(.caption)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Text(server.isUp ? (server.generationTPS.map { String(format: "%.1f tok/s", $0) } ?? "idle") : server.status.capitalized)
                        .font(.sized(.caption).monospacedDigit()).frame(width: 90, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Share of memory").font(.sized(.caption2)).foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            ProgressView(value: share.memory ?? 0).tint(Tone.pink).frame(width: 90)
                            Text(share.memory.map { String(format: "%@ · %.0f%%", gbText(server.memoryUsedGB ?? 0), $0 * 100) } ?? "—")
                                .font(.sized(.caption).monospacedDigit()).fixedSize()
                        }
                    }
                    Figure(title: "Power", value: server.isUp ? share.watts.map(wattsText) ?? "—" : "—").frame(width: 80, alignment: .leading)
                }
            }
            if !processes.isEmpty {
                Text("Processes").font(.sized(.caption)).foregroundStyle(.secondary).padding(.top, 4)
                Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 5) {
                    GridRow {
                        Text("Process").gridColumnAlignment(.leading)
                        Text("PID"); Text("Port"); Text("CPU"); Text("Memory"); Text("GPU"); Text("GPU Memory"); Text("In Swap"); Text("Disk Read")
                    }
                    .font(.sized(.caption)).foregroundStyle(.secondary)
                    ForEach(processes, id: \.pid) { process in
                        GridRow {
                            Text(process.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                            Text(String(process.pid)); Text(String(process.port)); Text(percentText(process.cpu))
                            Text(gbText(process.memoryGB)); Text(process.gpuPercent.map(percentText) ?? "—")
                            Text(process.gpuMemoryGB.map(gbText) ?? "—")
                            Text(process.swapGB.map(gbText) ?? "—"); Text(process.readMBs.map(MachineFact.rate) ?? "—")
                        }
                        .font(.sized(.caption).monospacedDigit())
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// How many tokens each watt-hour buys, now and over today, and what a million tokens costs in electricity
/// next to the cloud model picked on the Usage page.
private struct TokensPerWattCard: View {
    let power: MachineStats.Power?
    let servers: [StatusReport.Server]
    let todayOutput: Int
    let rate: Double
    let currency: String
    let cloud: CloudModel

    private var tps: Double { servers.filter(\.isUp).compactMap(\.generationTPS).reduce(0, +) }
    private var todayWh: Double { power?.days[MachineMonitor.dayFormat.string(from: Date())] ?? 0 }
    private var now: Double? { TokenEnergy.perWattHour(tps: tps, watts: power?.watts) }
    private var today: Double? { todayWh > 0.5 && todayOutput > 0 ? Double(todayOutput) / todayWh : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "Tokens per Watt")
            if let power {
                HStack(spacing: 20) {
                    Figure(title: "Now", value: now.map { "\(Int($0.rounded()).formatted()) tok/Wh" } ?? "—", large: true)
                    Figure(title: "Today", value: today.map { "\(Int($0.rounded()).formatted()) tok/Wh" } ?? "—", large: true)
                }
                Text(now == nil ? "Now counts while a model is writing. Today is the tokens written today over the energy the machine drew today, idle time included."
                     : String(format: "Writing %.1f tok/s on %@.", tps, wattsText(power.watts)))
                    .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 20) {
                    let perMillion = (today ?? now).flatMap { TokenEnergy.costPerMillion(tokensPerWattHour: $0, rate: rate) }
                    Figure(title: "Electricity per 1M Tokens", value: rate > 0 ? perMillion.map { currency + String(format: "%.2f", $0) } ?? "—" : "set a price")
                    Figure(title: "\(cloud.name) per 1M Output", value: String(format: "$%.2f", cloud.output))
                }
                Text("Electricity only, at the price under Power; the cloud model is the one picked on the Usage page.")
                    .font(.sized(.caption2)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Needs this machine's power reading.").font(.sized(.callout)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// The Doctor: what is slowing the machine's servers down, with the figures that show it and what to try.
private struct DoctorCard: View {
    let findings: [DoctorFinding]
    /// Names the card among the folded ones, per machine.
    let foldKey: String
    /// The machine the findings are about ("here" or its address), its name and figures, for an explanation.
    let machine: String
    let name: String
    let stats: MachineStats
    @ObservedObject private var narrator = DoctorNarrator.shared
    @AppStorage(DoctorNarrator.serverKey, store: Prefs.defaults) private var narratorServer = ""
    @AppStorage(CollapsedCards.key, store: Prefs.defaults) private var collapsedCards = ""
    private var folded: Bool { CollapsedCards.contains(collapsedCards, foldKey) }
    @State private var digging = false
    @AppStorage("historyMachine") private var historyMachine = "all"

    private func tint(_ severity: Int) -> Color { severity >= 3 ? Tone.red : severity >= 2 ? Tone.amber : .secondary }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                CardTitle(title: "Why Is It Slow?")
                Spacer()
                Button("Dig Deeper") { digging = true }
                    .help("Pick a slow request and see where its time went")
                if !findings.isEmpty { ShareButton(kind: "doctor", params: ["machine": machine]) }
                Text(findings.isEmpty ? "Nothing found" : findings.count == 1 ? "1 finding" : "\(findings.count) findings")
                    .font(.sized(.caption)).foregroundStyle(.secondary)
                CollapseButton(collapsed: folded) {
                    withAnimation(.snappy) { collapsedCards = CollapsedCards.toggled(collapsedCards, foldKey) }
                }
            }
            if findings.isEmpty, !folded {
                Text("Nothing here is slowing inference down right now. Checked: \(Doctor.checks).")
                    .font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(folded ? [] : findings) { finding in
                HStack(alignment: .top, spacing: 10) {
                    Circle().fill(tint(finding.severity)).frame(width: 8, height: 8).padding(.top, 5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(finding.title + (finding.subject.map { finding.title.contains($0) ? "" : " · \($0)" } ?? ""))
                            .font(.sized(.callout).weight(.semibold))
                        Text(finding.evidence).font(.sized(.callout))
                        Text(finding.advice).font(.sized(.callout)).foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if let link = finding.task {
                        Button("Open the Task") {
                            // The task's machine must be in what Sessions shows.
                            if historyMachine != "all" && historyMachine != machine { historyMachine = machine == "here" ? "here" : "all" }
                            AppStore.shared.taskAsked = link
                            AppStore.shared.page = .sessions
                        }
                        .controlSize(.small)
                        .help("The task on the Sessions page: where its wait went, part by part, and each call it made.")
                    }
                    if let stretch = finding.stretch {
                        Button("Test a Workload Like This") {
                            AppStore.shared.workloadAsked = stretch.from...max(stretch.from, stretch.to)
                            AppStore.shared.page = .lab
                        }
                        .controlSize(.small)
                        .help("Send the stretch again in the Tuning Lab with synthetic text, as it is and with the batch capped, and see whether the chats get faster.")
                    } else if finding.lab != nil {
                        Button("Test in Tuning Lab") {
                            TuningLab.shared.asked = finding
                            AppStore.shared.page = .lab
                        }
                        .controlSize(.small)
                        .help("Measure the server as it is, change the setting, and measure again.")
                    }
                }
            }
            if !folded, !findings.isEmpty { explainer }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .sheet(isPresented: $digging) { DigDeeperView(machine: machine, name: name).roomPage() }
    }

    /// A model you already run can put the findings into plain words. Nothing is asked until Explain is pressed.
    @ViewBuilder private var explainer: some View {
        let choices = narrator.choices
        let explanation = narrator.explanations[machine]
        let picked = choices.first { $0.placeKey == narratorServer } ?? choices.first
        if let picked {
            HStack(spacing: 8) {
                Text("In plain words, by").font(.sized(.callout)).foregroundStyle(.secondary)
                Picker("Model", selection: Binding(get: { picked.placeKey }, set: { narratorServer = $0 })) {
                    ForEach(choices) { Text("\($0.model) · \($0.engine)").tag($0.placeKey) }
                }
                .labelsHidden().fixedSize()
                Button(explanation?.status == "working" ? "Asking…" : "Explain") {
                    narrator.explain(machine: machine, name: name, findings: findings, stats: stats, server: picked.placeKey)
                }
                .disabled(explanation?.status == "working")
            }
        }
        if let explanation, explanation.status != "working" {
            VStack(alignment: .leading, spacing: 6) {
                Text(explanation.text).font(.sized(.callout))
                    .foregroundStyle(explanation.status == "failed" ? Tone.red : Color.primary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if explanation.status == "done" {
                    Text("Written by \(explanation.model) on \(explanation.engine). The findings above are what was measured; this is the model's reading of them and can be wrong."
                         + (explanation.findings != findings.map(\.id) ? " The findings have changed since." : ""))
                        .font(.sized(.caption2)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
        }
    }
}

/// How much more memory a model could take on the machine.
private struct HeadroomCard: View {
    let headroom: MachineStats.Headroom?
    let gpu: MachineStats.GPU?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "Headroom")
            if let headroom {
                Text("About \(gbText(headroom.memoryGB)) more could be loaded" + (headroom.gpuFreeGB.map { ", \(gbText($0)) of it on the graphics card" } ?? "") + ".")
                    .font(.sized(.title3).weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                if let limit = headroom.gpuLimitGB, limit > 0 {
                    let used = max(0, limit - headroom.memoryGB)
                    meter("GPU wired-memory limit", fraction: used / limit, value: "\(gbText(used)) of \(gbText(limit))")
                }
                if let free = headroom.gpuFreeGB, let total = gpu?.memoryTotalGB, total > 0 {
                    meter("Graphics memory free", fraction: free / total, value: "\(gbText(free)) free")
                }
                Text("What the system can hand out without swapping, less 2 GB for everything else" + (headroom.gpuLimitGB != nil ? ", and no more than the GPU may still wire." : ".")
                     + " A model needs about its file size, plus its context's KV cache.")
                    .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("This machine's Tokenmeter doesn't report its headroom yet.").font(.sized(.callout)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func meter(_ title: String, fraction: Double, value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.sized(.caption)).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                ProgressView(value: max(0, min(1, fraction))).tint(Tone.violet)
                Text(value).font(.sized(.caption).monospacedDigit()).fixedSize()
            }
        }
    }
}

/// Speed and requests over power and GPU use, on one time axis, to see what a load costs.
private struct TimelineCard: View {
    let samples: [MachineSample]
    let span: ChartSpan

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(title: "Timeline")
            Text("Throughput and requests").font(.sized(.caption)).foregroundStyle(.secondary)
            MachineChart(samples: samples, lines: [.init(name: "tok/s", color: Tone.violet) { $0.tps }, .init(name: "Requests", color: Tone.blue) { $0.requests }], span: span)
            Text("Power").font(.sized(.caption)).foregroundStyle(.secondary)
            MachineChart(samples: samples, lines: [.init(name: "Watts", color: Tone.indigo) { $0.watts }], span: span, unit: " W")
            Text("GPU").font(.sized(.caption)).foregroundStyle(.secondary)
            MachineChart(samples: samples, lines: [.init(name: "GPU", color: Tone.violet) { $0.gpu }], span: span, maximum: 100, unit: "%")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct InfoRow {
    let title: String
    let value: String?
}

private struct InfoCard: View {
    let info: MachineStats.Info
    let name: String
    let address: String?

    var body: some View {
        let rows: [InfoRow] = [
            InfoRow(title: "Name", value: name),
            InfoRow(title: "Model", value: info.model),
            InfoRow(title: "Processor", value: info.chip),
            InfoRow(title: "Cores", value: info.cores > 0 ? "\(info.cores)" + (info.performanceCores.map { " (\($0)P + \(info.efficiencyCores ?? 0)E)" } ?? "") : nil),
            InfoRow(title: "Memory", value: info.memoryTotalGB > 0 ? gbText(info.memoryTotalGB) : nil),
            InfoRow(title: "Graphics", value: info.gpuName.map { $0 + (info.gpuMemoryTotalGB.map { " · \(gbText($0))" } ?? "") + (info.gpuCores.map { " · \($0) cores" } ?? "") }),
            InfoRow(title: "System", value: info.os),
            InfoRow(title: "Up Since", value: info.bootedAt?.formatted(date: .abbreviated, time: .shortened)),
            InfoRow(title: "Battery", value: info.battery.map { String(format: "%.0f%%", $0.percent) + ($0.charging ? ", charging" : $0.pluggedIn ? ", plugged in" : ", on battery") }),
            InfoRow(title: "Address", value: address)
        ]
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "Machine")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 20, alignment: .leading)], alignment: .leading, spacing: 10) {
                ForEach(rows.filter { $0.value != nil }, id: \.title) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title).font(.sized(.caption)).foregroundStyle(.secondary)
                        Text(row.value ?? "").font(.sized(.callout)).lineLimit(1).truncationMode(.tail).textSelection(.enabled)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}
