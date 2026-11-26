import Foundation

/// The targets set on this machine (`serviceTargets`), the uptime runs of its servers (targets-uptime.json), and
/// each target's standing, judged once a minute by the service. A target that burns its budget sends an alert
/// (Critical when fast, Warning when steady or used up), and the all clear once it is back within budget.
@MainActor
final class TargetStore {
    static let shared = TargetStore()
    nonisolated static let key = "serviceTargets"
    nonisolated static let mostTargets = 50
    /// How often the targets are judged, and the uptime noted.
    static let judgeEvery: TimeInterval = 60
    static let noteEvery: TimeInterval = 15

    private(set) var statuses: [String: TargetStatus] = [:]
    private(set) var uptime: [String: UptimeRuns] = [:]
    /// The severity said for each target that is burning, so it is said once and cleared once.
    private var said: [String: AlertSeverity] = [:]
    private var judged = Date.distantPast
    private var noted = Date.distantPast
    private var savedUptime = Date()

    private static var uptimeURL: URL { AppPaths.support.appendingPathComponent("targets-uptime.json") }

    private init() {
        if let data = try? Data(contentsOf: Self.uptimeURL), let saved = try? JSONDecoder().decode([String: UptimeRuns].self, from: data) {
            uptime = saved
        }
    }

    var targets: [ServiceTarget] {
        guard let data = Prefs.defaults.data(forKey: Self.key) else { return [] }
        return (try? JSONDecoder().decode([ServiceTarget].self, from: data)) ?? []
    }

    private func save(_ list: [ServiceTarget]) {
        Prefs.defaults.set(try? JSONEncoder().encode(list), forKey: Self.key)
        Prefs.defaults.synchronize()
    }

    /// Adds a target; its id, or what is wrong.
    func add(_ input: ServiceTarget.Input) -> Result<String, TargetProblem> {
        var list = targets
        guard list.count < Self.mostTargets else { return .failure(.init("At most \(Self.mostTargets) targets.")) }
        switch ServiceTarget.make(input, id: String(MeshCrypto.random().prefix(10)), now: Date()) {
        case .failure(let problem): return .failure(problem)
        case .success(let target):
            guard !list.contains(where: { $0.server == target.server && $0.model == target.model && $0.figure == target.figure }) else {
                return .failure(.init("\(target.scope) already has a \(target.figure.title.lowercased()) target. Change or remove that one."))
            }
            list.append(target)
            save(list)
            judge(now: Date())
            return .success(target.id)
        }
    }

    /// Changes a target's threshold, share, window or alerting.
    func update(_ id: String, threshold: Double?, percent: Double?, days: Double?, alert: Bool?) -> String? {
        var list = targets
        guard let index = list.firstIndex(where: { $0.id == id }) else { return "No target has the id \(id)." }
        let old = list[index]
        let input = ServiceTarget.Input(server: old.server, model: old.model, figure: old.figure.rawValue, threshold: threshold ?? old.threshold,
                                        percent: percent ?? old.percent, days: days ?? old.days, alert: alert ?? old.alert)
        switch ServiceTarget.make(input, id: old.id, now: Date(timeIntervalSince1970: old.created)) {
        case .failure(let problem): return problem.text
        case .success(let target):
            list[index] = target
            save(list)
            judge(now: Date())
            return nil
        }
    }

    func remove(_ id: String) -> String? {
        var list = targets
        guard let index = list.firstIndex(where: { $0.id == id }) else { return "No target has the id \(id)." }
        list.remove(at: index)
        save(list)
        statuses[id] = nil
        if let severity = said.removeValue(forKey: id) {
            // Taking a burning target away closes its alert too.
            AlertCenter.shared.deliver(MonitorAlert(id: "target:\(id)", title: "Target removed", body: "", severity: severity, resolved: true,
                                                    machine: StatusReport.machineName))
        }
        return nil
    }

    /// Called every few seconds by the alerts' loop: notes which servers answer, and judges the targets once a minute.
    func tick(now: Date = Date()) {
        if now.timeIntervalSince(noted) >= Self.noteEvery {
            noted = now
            noteUptime(now: now)
        }
        if now.timeIntervalSince(judged) >= Self.judgeEvery {
            judge(now: now)
        }
    }

    /// Notes each of this machine's servers as answering or not (the servers a target watches only).
    private func noteUptime(now: Date) {
        let watched = Set(targets.filter { $0.figure == .up }.map(\.server))
        guard !watched.isEmpty else { return }
        var seen: [String: Bool] = [:]
        for server in EngineMonitor.shared.servers where server.machine == nil {
            let key = UsageStore.serverKey(host: server.host, port: server.port)
            guard watched.contains(key) else { continue }
            seen[key] = (seen[key] ?? false) || server.status == .online
        }
        for (key, up) in seen { uptime[key, default: UptimeRuns()].note(up: up, now: now) }
        // Servers no longer watched are forgotten.
        for key in uptime.keys where !watched.contains(key) { uptime[key] = nil }
        if now.timeIntervalSince(savedUptime) >= 300 {
            savedUptime = now
            saveUptime()
        }
    }

    private func saveUptime() {
        guard !ServiceLink.isClient, let data = try? JSONEncoder().encode(uptime) else { return }
        try? data.write(to: Self.uptimeURL, options: .atomic)
    }

    /// Judges every target now, and alerts on the ones whose state calls for it.
    func judge(now: Date) {
        judged = now
        let list = targets
        let rows = RequestLogStore.shared.rows
        let machine = StatusReport.machineName
        var fresh: [String: TargetStatus] = [:]
        for target in list {
            let status = TargetJudge.judge(target, rows: rows, uptime: uptime[target.server], now: now)
            fresh[target.id] = status
            guard target.alert else {
                said[target.id] = nil
                continue
            }
            if let alert = TargetJudge.alert(target, status, machine: machine) {
                // Said once per severity: louder is said again, quieter waits for the all clear.
                if said[target.id].map({ alert.severity > $0 }) ?? true {
                    said[target.id] = alert.severity
                    AlertCenter.shared.deliver(alert)
                }
            } else if let severity = said[target.id], status.state == .ok {
                said[target.id] = nil
                AlertCenter.shared.deliver(MonitorAlert(id: "target:\(target.id)", title: "Target back within budget: \(target.model ?? target.server)",
                                                        body: target.sentence + ". " + status.text(target), severity: severity, resolved: true, machine: machine))
            }
        }
        statuses = fresh
    }

    /// Prometheus lines for Grafana: the budget left and the burn rates of each target.
    func prometheus() -> String {
        let list = targets
        guard !list.isEmpty else { return "" }
        func labels(_ target: ServiceTarget) -> String {
            func clean(_ text: String) -> String { text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
            return "target=\"\(target.id)\",server=\"\(clean(target.server))\",model=\"\(clean(target.model ?? ""))\",figure=\"\(target.figure.rawValue)\""
        }
        var lines = ["# HELP tokenmeter_target_budget_remaining Share of the target's error budget left over its window (1 untouched, 0 spent).",
                     "# TYPE tokenmeter_target_budget_remaining gauge"]
        for target in list {
            if let left = statuses[target.id]?.budgetLeft { lines.append("tokenmeter_target_budget_remaining{\(labels(target))} \(left)") }
        }
        lines += ["# HELP tokenmeter_target_burn_rate How fast the target spends its budget: 1 spends it exactly by the window's end.",
                  "# TYPE tokenmeter_target_burn_rate gauge"]
        for target in list {
            guard let status = statuses[target.id] else { continue }
            for (window, value) in [("5m", status.burn5m), ("30m", status.burn30m), ("1h", status.burn1h), ("6h", status.burn6h)] {
                if let value { lines.append("tokenmeter_target_burn_rate{\(labels(target)),window=\"\(window)\"} \(value)") }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
