import Foundation

// Visibility: how much of each engine Tokenmeter can actually see, across this machine and the connected
// ones, and what would let it see more. Fleet findings: the findings of the connected machines that share their
// usage history. Outlets: which findings and forecasts deserve a notification.

/// One group of figures in one engine's row: how much of it is visible.
struct VisibilityCell: Codable, Equatable {
    var group: String
    /// "good", "partial", "timed", "switchable", "none" or "notApplicable".
    var state: String
    /// "Good", "Partial", "Timed", "Can switch on", "Not visible", "Not applicable".
    var label: String
    /// Why, in a sentence, for a tooltip.
    var detail: String
}

struct VisibilityRow: Codable, Equatable, Identifiable {
    var id: String
    var engine: String
    /// "studio · Qwen3-Coder-30B".
    var place: String
    var cells: [VisibilityCell]
    var visible: Int
    var applicable: Int
    /// "11 of 14".
    var count: String { "\(visible) of \(applicable)" }
}

/// A step the person can take to see more of one engine in the table, or of the fleet. Tokenmeter never takes
/// it for them. Every row of the table has one, even if only to say there is nothing to switch on.
struct VisibilityUnlock: Codable, Equatable, Identifiable {
    var step: String
    var gain: String
    /// "Unlocks 4 figures", "Enables fleet findings", "Nothing more to unlock".
    var enables: String
    /// How many figures it unlocks, for the order; fleet steps come last.
    var weight: Int
    /// The table row it is for, its engine and "studio · Qwen3-Coder-30B"; empty for a fleet step.
    var row: String = ""
    var engine: String = ""
    var place: String = ""
    var id: String { row.isEmpty ? step : row }
}

/// What the Visibility tab shows.
struct VisibilityReport: Codable, Equatable {
    var engines: Int
    var machines: Int
    var rows: [VisibilityRow]
    var unlocks: [VisibilityUnlock]
    /// "Ollama exposes no queue for gemma3 on spark", one for each row that has such a gap. Nothing changes
    /// that; findings that need it stay off for that engine.
    var never: [String]
}

enum Visibility {
    /// The table's columns and the figures each one covers; Hardware is the machine's own readings.
    static let groups: [(name: String, figures: [ServerFigure])] = [
        ("Request activity", [.activeRequests, .requestsServed]),
        ("Throughput", [.generationTPS, .promptTPS, .tokensGenerated, .promptTokens]),
        ("Latency", [.firstToken, .requestLatency]),
        ("Queue", [.deferredRequests, .slots, .queueWait]),
        ("Memory", [.memoryUsedGB, .contextUsedFraction]),
        ("Cache", [.cacheHitRate]),
    ]
    static let hardware = "Hardware"
    static var columns: [String] { groups.map(\.name) + [hardware] }

    /// A machine as the table reads it: its name, its servers with their figures, and its own readings.
    struct Machine {
        var name: String
        var servers: [StatusReport.Server]
        var system: StatusReport.System?
        var stats: MachineStats?
        /// "here", or the address it was added by.
        var id = "here"
    }

    static func cell(_ group: String, _ rows: [Provenance]) -> VisibilityCell {
        let applicable = rows.filter { $0.availability != .notApplicable }
        guard !applicable.isEmpty else { return VisibilityCell(group: group, state: "notApplicable", label: "Not applicable", detail: "Nothing to report for this engine.") }
        let known = applicable.filter(\.known)
        if known.count == applicable.count {
            if known.contains(where: { $0.grade == .timed }) {
                return VisibilityCell(group: group, state: "timed", label: "Timed", detail: "Timed from outside the engine, by Tokenmeter's Engine Proxy or a coding agent.")
            }
            if known.contains(where: { [.averaged, .inferred, .calculated].contains($0.grade) }) {
                return VisibilityCell(group: group, state: "partial", label: "Partial", detail: "Every figure is there, some averaged or worked out rather than reported per request.")
            }
            return VisibilityCell(group: group, state: "good", label: "Good", detail: "Every figure in the group is reported.")
        }
        if !known.isEmpty {
            return VisibilityCell(group: group, state: "partial", label: "Partial", detail: "\(known.count) of \(applicable.count) figures are reported.")
        }
        if let hint = applicable.lazy.compactMap({ row -> String? in if case .notEnabled(let hint) = row.availability { return hint } else { return nil } }).first {
            return VisibilityCell(group: group, state: "switchable", label: "Can switch on", detail: hint)
        }
        let never = applicable.allSatisfy { $0.availability == .notSupported }
        return VisibilityCell(group: group, state: "none", label: "Not visible", detail: never ? "The engine can't report it." : "The engine didn't report it this time.")
    }

    static func hardwareCell(_ machine: Machine) -> VisibilityCell {
        let readings = [machine.system?.gpuPercent != nil, machine.system?.powerWatts != nil || machine.stats?.power != nil,
                        machine.stats?.thermals.cpu != nil || machine.stats?.thermals.gpu != nil]
        let seen = readings.filter { $0 }.count
        if seen == readings.count { return VisibilityCell(group: hardware, state: "good", label: "Good", detail: "Graphics use, power and temperatures are read.") }
        if seen > 0 { return VisibilityCell(group: hardware, state: "partial", label: "Partial", detail: "\(seen) of 3: graphics use, power, temperatures.") }
        return VisibilityCell(group: hardware, state: "none", label: "Not visible", detail: "Neither graphics use, power nor temperatures can be read on this machine.")
    }

    /// The table, the steps that would show more, and what no setting changes: a step for every row, and a
    /// line for every row that has something no setting shows, on whichever machine it runs.
    static func report(_ machines: [Machine], refused: [String] = []) -> VisibilityReport {
        var rows: [VisibilityRow] = []
        var unlocks: [(unlock: VisibilityUnlock, order: Int)] = []
        var never: [String] = []
        for machine in machines {
            for server in machine.servers where server.isUp {
                let kind = Facility.kind(of: server.engine)
                let telemetry = Confidence.telemetry(kind: kind, figures: server.figures)
                let byName = Dictionary(telemetry.map { ($0.figure, $0.provenance) }, uniquingKeysWith: { a, _ in a })
                var cells = groups.map { group in cell(group.name, group.figures.compactMap { byName[$0.rawValue] }) }
                cells.append(hardwareCell(machine))
                let coverage = TelemetryCoverage(telemetry)
                let place = [machine.name, server.model].filter { !$0.isEmpty }.joined(separator: " · ")
                let row = VisibilityRow(id: "\(machine.id)|\(server.id)", engine: server.engine, place: place, cells: cells,
                                        visible: coverage.visible, applicable: coverage.applicable)
                rows.append(row)
                // "Qwen3-Coder-30B on studio", or "llama.cpp on studio" when it names no model.
                let which = "\(server.model.isEmpty ? server.engine : server.model) on \(machine.name)"
                var hints: [(hint: String, figures: [String])] = []
                for line in telemetry {
                    guard case .notEnabled(let hint) = line.provenance.availability else { continue }
                    if let index = hints.firstIndex(where: { $0.hint == hint }) { hints[index].figures.append(line.label.lowercased()) }
                    else { hints.append((hint, [line.label.lowercased()])) }
                }
                // What the engine can never show; request activity, speed and latency could still be timed from
                // outside, through the proxy on its machine.
                let blind = groups.indices.filter { index in
                    cells[index].state == "none" && groups[index].figures.allSatisfy { byName[$0.rawValue]?.availability == .notSupported }
                }
                let timeable = blind.filter { $0 < 3 }
                // Whole groups it can't show by their name, and single figures of the other groups by theirs.
                let missing = blind.map { groups[$0].name.lowercased() } + groups.indices.filter { !blind.contains($0) }.flatMap { index in
                    groups[index].figures.filter { byName[$0.rawValue]?.availability == .notSupported }.map { $0.label.lowercased() }
                }
                if !missing.isEmpty {
                    never.append("\(server.engine) exposes no \(ForecastStore.list(missing)) for \(which)")
                }
                var steps = hints.map(\.hint)
                var gains = hints.map { "Makes \(ForecastStore.list($0.figures)) visible." }
                var figures = Set(hints.flatMap(\.figures)).count
                if !timeable.isEmpty {
                    steps.append("Send its requests through Tokenmeter's Engine Proxy on \(machine.name).")
                    gains.append("Times \(ForecastStore.list(timeable.map { groups[$0].name.lowercased() })) from outside the engine.")
                    figures += timeable.reduce(0) { $0 + groups[$1].figures.count }
                }
                let unlock: VisibilityUnlock
                if steps.isEmpty {
                    let whole = coverage.visible == coverage.applicable
                    unlock = VisibilityUnlock(step: "Nothing to switch on for \(which)",
                                              gain: whole ? "Every figure it can report is visible."
                                                  : missing.isEmpty ? "What is missing now, it usually reports; it didn't answer this time."
                                                  : "What it doesn't show, no setting changes: see Never Visible.",
                                              enables: "Nothing more to unlock", weight: 0)
                } else {
                    unlock = VisibilityUnlock(step: steps.joined(separator: " "), gain: gains.joined(separator: " "),
                                              enables: timeable.isEmpty ? "Unlocks \(figures) figure\(figures == 1 ? "" : "s")" : "Unlocks up to \(figures) figures",
                                              weight: figures)
                }
                var placed = unlock
                placed.row = row.id
                placed.engine = server.engine
                placed.place = place
                unlocks.append((placed, unlocks.count))
            }
        }
        // The most first; rows that show as much either way keep the table's order.
        var steps = unlocks.sorted { ($0.unlock.weight, -$0.order) > ($1.unlock.weight, -$1.order) }.map(\.unlock)
        steps += refused.sorted().map { name in
            VisibilityUnlock(step: "Put \(name) in this machine's mesh",
                             gain: "Lets this machine show \(name)'s findings and forecasts beside its own.",
                             enables: "Enables fleet findings", weight: 0)
        }
        return VisibilityReport(engines: rows.count, machines: Set(machines.filter { !$0.servers.filter(\.isUp).isEmpty }.map(\.id)).count,
                                rows: rows, unlocks: steps, never: never)
    }
}

extension Visibility {
    /// This machine and the connected ones that answer, as the Visibility tab shows them.
    @MainActor static func current() -> VisibilityReport {
        let here = StatusReport.current(history: false)
        var machines = [Machine(name: here.host, servers: here.servers, system: here.system, stats: here.machine)]
        for peer in FleetStore.shared.peers where peer.isOnline {
            guard let report = peer.report else { continue }
            machines.append(Machine(name: report.host, servers: report.servers, system: report.system, stats: report.machine, id: peer.address))
        }
        return report(machines, refused: FleetStore.shared.notSharing)
    }
}

// MARK: - Fleet findings

/// What a connected machine shares of its Insights (`GET /shared/insights`), only while it shares its usage
/// history: its own findings, what it is still learning, its forecasts with their track record and Capacity
/// outlook, and its History. Never what it has from other machines, so two machines don't echo each other.
/// Everything after `forecasts` is left out by versions before it.
struct SharedInsights: Codable, Equatable {
    static let path = "/shared/insights"
    /// The newest History events it shares; older ones stay on the machine.
    static let historyLimit = 400
    var host: String
    var open: [Insight]
    var forecasts: [Forecast]
    var recent: [Insight]?
    var learning: [InsightLearning]?
    var record: [ForecastRecord]?
    var outlook: CapacityOutlook?
    var notForecast: [String]?
    var history: [HistoryEvent]?
}

/// A connected machine's findings as this machine shows them.
struct FleetInsights: Codable, Equatable, Identifiable {
    /// The address it was added by, and its own name.
    var machine: String
    var name: String
    var open: [Insight]
    var forecasts: [Forecast]
    var recent: [Insight] = []
    var learning: [InsightLearning] = []
    var record: [ForecastRecord] = []
    var outlook: CapacityOutlook? = nil
    var notForecast: [String] = []
    var history: [HistoryEvent] = []
    var id: String { machine }

    init(machine: String, shared: SharedInsights) {
        self.machine = machine
        name = shared.host
        open = shared.open
        forecasts = shared.forecasts
        recent = shared.recent ?? []
        learning = shared.learning ?? []
        record = shared.record ?? []
        outlook = shared.outlook
        notForecast = shared.notForecast ?? []
        history = shared.history ?? []
    }
}

/// The fleet put together: this machine's findings, forecasts and History with every connected machine's that
/// shares them, each of those marked with its machine. Only what a machine found itself comes from it.
enum FleetMerge {
    /// "· on spark" after a subject that doesn't already name the machine.
    static func subject(_ subject: String, on name: String) -> String {
        subject.contains(name) ? subject : [subject, "on \(name)"].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    static func insight(_ insight: Insight, _ machine: FleetInsights) -> Insight {
        var insight = insight
        insight.id = "\(machine.machine)/\(insight.id)"
        insight.machine = machine.name
        return insight
    }

    static func forecast(_ forecast: Forecast, _ machine: FleetInsights) -> Forecast {
        var forecast = forecast
        forecast.id = "\(machine.machine)/\(forecast.id)"
        forecast.machine = machine.name
        forecast.subject = subject(forecast.subject, on: machine.name)
        return forecast
    }

    /// Findings, still learning, forecasts, record and outlooks across the fleet; the headline counts them all.
    static func report(_ local: InsightsReport, fleet: [FleetInsights]) -> InsightsReport {
        var report = local
        report.fleet = fleet
        report.open = (local.open + fleet.flatMap { m in m.open.filter(\.isOpen).map { insight($0, m) } })
            .sorted { ($0.priority, $0.updated) > ($1.priority, $1.updated) }
        report.recent = (local.recent + fleet.flatMap { m in m.recent.map { insight($0, m) } })
            .sorted { ($0.resolved ?? $0.updated) > ($1.resolved ?? $1.updated) }
        report.learning = local.learning + fleet.flatMap { m in m.learning.map { var row = $0; row.machine = m.name; return row } }
        var forecasts = local.forecasts ?? ForecastsReport(forecasts: [], record: [], outlook: nil, notForecast: [])
        let remote = fleet.flatMap { m in m.forecasts.map { forecast($0, m) } }
        // Deadlines first, newest first, then the slow trends, as on one machine.
        forecasts.forecasts = (forecasts.forecasts + remote).filter(\.isDeadline).sorted { $0.made > $1.made }
            + (forecasts.forecasts + remote).filter { !$0.isDeadline }
        forecasts.record += fleet.flatMap { m in m.record.map { var row = $0; row.machine = m.name; return row } }
        forecasts.notForecast += fleet.flatMap { m in m.notForecast.map { "\($0) on \(m.name)" } }
        let outlooks = fleet.compactMap { m in m.outlook.map { outlook -> CapacityOutlook in
            var outlook = outlook
            outlook.machine = m.name
            outlook.forecast = outlook.forecast.map { "\(m.machine)/\($0)" }
            return outlook
        } }
        forecasts.outlooks = outlooks.isEmpty ? nil : outlooks
        report.forecasts = local.forecasts == nil && remote.isEmpty && outlooks.isEmpty ? nil : forecasts
        report.headline = InsightOutlet.headline(report.open)
        return report
    }

    /// The History across the fleet, newest first. A machine's view of whether other machines answered is left
    /// out: this machine keeps its own.
    static func history(_ local: InsightsHistory, fleet: [FleetInsights]) -> InsightsHistory {
        var history = local
        let since = Date().addingTimeInterval(-Double(local.days) * 86_400)
        let remote = fleet.flatMap { m in
            m.history.filter { $0.time >= since && !["Unreachable", "Reachable"].contains($0.tag) }.map { event -> HistoryEvent in
                var event = event
                event.id = "\(m.machine)/\(event.id)"
                event.machine = m.name
                event.subject = subject(event.subject, on: m.name)
                return event
            }
        }
        history.events = (local.events + remote).sorted { ($0.time, $0.id) > ($1.time, $1.id) }
        return history
    }
}

extension InsightsHistory {
    /// This machine's History with the connected machines' that share theirs.
    @MainActor static func current() -> InsightsHistory {
        FleetMerge.history(InsightStore.shared.history(), fleet: FleetStore.shared.fleetInsights)
    }
}

// MARK: - Outlets

/// Which findings and forecasts deserve a notification, said once each.
enum InsightOutlet {
    /// The notifications due now: a finding newly open that is high priority (or worth knowing, at Aggressive),
    /// and a deadline forecast newly made whose kind has a track record trusted enough to notify.
    static func due(insights: [Insight], forecasts: [Forecast], record: [ForecastRecord], sensitivity: InsightSensitivity,
                    notified: Set<String>, findings: Bool, predictions: Bool) -> [MonitorAlert] {
        var alerts: [MonitorAlert] = []
        if findings {
            for insight in insights where insight.isOpen && !notified.contains(insight.id)
                && (insight.priority >= 2 || sensitivity.notifiesWorthKnowing) {
                alerts.append(MonitorAlert(id: insight.id, title: insight.title,
                                           body: "\(insight.summary) \(insight.subject)."))
            }
        }
        if predictions {
            let trusted = Set(record.filter(\.trusted).map(\.kind))
            for forecast in forecasts where forecast.isDeadline && forecast.outcome == nil && trusted.contains(forecast.kind) && !notified.contains(forecast.id) {
                alerts.append(MonitorAlert(id: forecast.id, title: forecast.title, body: forecast.summary + " A prediction, not a fact."))
            }
        }
        return alerts
    }

    /// The Monitor's line: "3 need attention · Requests are queuing · Qwen3-Coder (localhost:8080)"; nil when none.
    static func headline(_ open: [Insight]) -> String? {
        guard let first = open.sorted(by: { ($0.priority, $0.updated) > ($1.priority, $1.updated) }).first else { return nil }
        let subject = first.model.isEmpty ? first.server : "\(first.model) (\(first.server))"
        return "\(open.count) need\(open.count == 1 ? "s" : "") attention · \(first.title) · \(subject)"
    }
}
