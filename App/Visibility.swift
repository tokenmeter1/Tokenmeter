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

/// A step the person can take to see more. Tokenmeter never takes it for them.
struct VisibilityUnlock: Codable, Equatable, Identifiable {
    var step: String
    var gain: String
    /// "Unlocks 4 figures", "Enables fleet findings".
    var enables: String
    /// How many figures it unlocks, for the order; fleet steps come last.
    var weight: Int
    var id: String { step }
}

/// What the Visibility tab shows.
struct VisibilityReport: Codable, Equatable {
    var engines: Int
    var machines: Int
    var rows: [VisibilityRow]
    var unlocks: [VisibilityUnlock]
    /// "Ollama exposes no queue." Nothing changes that; findings that need it stay off for that engine.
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
                return VisibilityCell(group: group, state: "timed", label: "Timed", detail: "Timed from outside the engine, by Tokenmeter's proxy or a coding agent.")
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

    /// The table, the steps that would show more, and what no setting changes.
    static func report(_ machines: [Machine], refused: [String] = []) -> VisibilityReport {
        var rows: [VisibilityRow] = []
        var hints: [String: (figures: Set<String>, where: [String])] = [:]
        var blind: [String: Set<String>] = [:]
        var proxyFor: [String: Int] = [:]
        for machine in machines {
            for server in machine.servers where server.isUp {
                let kind = Facility.kind(of: server.engine)
                let telemetry = Confidence.telemetry(kind: kind, figures: server.figures)
                let byName = Dictionary(telemetry.map { ($0.figure, $0.provenance) }, uniquingKeysWith: { a, _ in a })
                var cells = groups.map { group in cell(group.name, group.figures.compactMap { byName[$0.rawValue] }) }
                cells.append(hardwareCell(machine))
                let coverage = TelemetryCoverage(telemetry)
                let place = [machine.name, server.model].filter { !$0.isEmpty }.joined(separator: " · ")
                rows.append(VisibilityRow(id: "\(machine.id)|\(server.id)", engine: server.engine, place: place, cells: cells,
                                          visible: coverage.visible, applicable: coverage.applicable))
                for row in telemetry {
                    if case .notEnabled(let hint) = row.provenance.availability {
                        var entry = hints[hint] ?? ([], [])
                        entry.figures.insert(row.label.lowercased())
                        let label = server.model.isEmpty ? "\(server.engine) on \(machine.name)" : "\(server.model) on \(machine.name)"
                        if !entry.where.contains(label) { entry.where.append(label) }
                        hints[hint] = entry
                    }
                }
                for (index, group) in groups.enumerated() where cells[index].state == "none" {
                    if group.figures.allSatisfy({ byName[$0.rawValue]?.availability == .notSupported }) { blind[server.engine, default: []].insert(group.name.lowercased()) }
                }
                // An engine that shows nothing of its requests could be timed from outside, through the proxy.
                let unseen = [0, 1, 2].filter { cells[$0].state == "none" }
                if unseen.count == 3 {
                    let figures = groups[0].figures.count + groups[1].figures.count + groups[2].figures.count
                    let key = "\(server.engine)'s requests on \(machine.name)"
                    proxyFor[key] = max(proxyFor[key] ?? 0, figures)
                }
            }
        }
        var unlocks = hints.map { hint, entry in
            VisibilityUnlock(step: hint, gain: "Makes \(ForecastStore.list(entry.figures.sorted())) visible for \(ForecastStore.list(entry.where)).",
                             enables: "Unlocks \(entry.figures.count) figure\(entry.figures.count == 1 ? "" : "s")", weight: entry.figures.count)
        }
        unlocks += proxyFor.map { place, figures in
            VisibilityUnlock(step: "Send \(place) through Tokenmeter's proxy",
                             gain: "Makes request activity, speed and latency visible, timed from outside the engine.",
                             enables: "Unlocks up to \(figures) figures", weight: figures)
        }
        unlocks.sort { ($0.weight, $1.step) > ($1.weight, $0.step) }
        unlocks += refused.sorted().map { name in
            VisibilityUnlock(step: "Switch on Share Usage History on \(name)",
                             gain: "Lets this machine show \(name)'s findings and forecasts beside its own.",
                             enables: "Enables fleet findings", weight: 0)
        }
        let never = blind.keys.sorted().map { engine in "\(engine) exposes no \(ForecastStore.list(blind[engine]!.sorted()))" }
        return VisibilityReport(engines: rows.count, machines: Set(machines.filter { !$0.servers.filter(\.isUp).isEmpty }.map(\.id)).count,
                                rows: rows, unlocks: unlocks, never: never)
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
/// history: its open findings and the forecasts waiting.
struct SharedInsights: Codable, Equatable {
    static let path = "/shared/insights"
    var host: String
    var open: [Insight]
    var forecasts: [Forecast]
}

/// A connected machine's findings as this machine shows them.
struct FleetInsights: Codable, Equatable, Identifiable {
    /// The address it was added by, and its own name.
    var machine: String
    var name: String
    var open: [Insight]
    var forecasts: [Forecast]
    var id: String { machine }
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
