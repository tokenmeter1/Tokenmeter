#if os(Linux) || TOKENMETER_SERVICE
import Foundation

/// `GET /share/card`: a share card (App/Share.swift) made from the answers the pages already read, asked of this
/// same server so a card shows exactly what the page beside it does. Read-only, nothing kept: the apps draw it,
/// then copy or save the picture. A paired viewer may ask too, with machine names, own client names and request
/// counts locked off.
///
/// Query: `kind` (a `ShareKind`), `off` / `on` (field ids), `range` (a Usage range id, for Speed, Usage and Cloud), `size` (wide, square, tall),
/// and per kind `machine` (an address, or "here"; for Usage and Cloud also "all"), `server` (a server id), `model`, `at` (a replayed moment).
extension TokenmeterService {
    static let sharePath = "/share/card"

    @MainActor static func registerShareRoutes() {
        StatusEndpoint.shared.route("GET", sharePath) { request in shareCard(request) }
        // This machine's stretches on battery, newest first; empty on a machine without one.
        StatusEndpoint.shared.route("GET", "/battery") { _ in
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .secondsSince1970
            struct Answer: Encodable { var sessions: [BatterySession]; var open: Bool }
            let log = BatteryLog.shared
            let all = log.all()
            let body = (try? encoder.encode(Answer(sessions: all, open: log.open != nil))) ?? Data("{}".utf8)
            return LocalResponse(body: body)
        }
    }

    /// One of this server's own GET answers as JSON, asked as this machine.
    @MainActor static func ownAnswer(_ path: String, query: String = "") -> [String: Any]? {
        let asked = LocalRequest(method: "GET", path: path, query: query, headers: [LocalServer.peerHeader: "local"], body: Data())
        let response = StatusEndpoint.shared.respond(to: asked)
        guard response.code == 200 else { return nil }
        return (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any]
    }

    @MainActor static func shareCard(_ request: LocalRequest) -> LocalResponse {
        guard let kind = request.value("kind").flatMap(ShareKind.init(rawValue:)) else {
            return .text("Send kind: \(ShareKind.allCases.map(\.rawValue).joined(separator: ", ")).\n", code: 400)
        }
        let viewer = request.headers[LocalServer.peerHeader] == "viewer"
        let options = ShareOptions(query: request.value, viewer: viewer)
        let status = ownAnswer("/status") ?? [:]
        let machines = ownAnswer("/machines")
        let topology = ownAnswer("/topology")
        let atQuery = request.value("at").map { "at=\($0)" } ?? ""
        let campus = kind == .room || kind == .performance ? ownAnswer("/room/campus", query: atQuery) : nil
        var names = SharePrivacy.privateNames(status: status, machines: machines, campus: campus ?? ownAnswer("/room/campus"),
                                              topology: topology, extra: ownNames())
        let now = Date()

        let card: ShareCard
        var scene: [String: Any]?
        var figure: [String: Any]?
        switch kind {
        case .machine:
            let address = request.value("machine") ?? "here"
            var report = status
            var shown: String? = status["host"] as? String
            if address != "here" {
                let entry = (machines?["machines"] as? [[String: Any]] ?? []).first { ($0["address"] as? String) == address }
                guard let found = entry?["report"] as? [String: Any] else { return .text("No report from that machine yet.\n", code: 404) }
                report = found
                shown = (entry?["name"] as? String) ?? (found["host"] as? String)
            }
            if options.shows("machineNames"), let shown { names.removeAll { $0.caseInsensitiveCompare(shown) == .orderedSame } }
            card = ShareCards.machine(report: report, name: shown, options: options, now: now, names: names)
        case .server:
            let servers = status["servers"] as? [[String: Any]] ?? []
            guard let server = servers.first(where: { ($0["id"] as? String) == request.value("server") }) ?? servers.first(where: {
                ($0["status"] as? String) == "online" }) else { return .text("No such server.\n", code: 404) }
            card = ShareCards.server(server, report: status, options: options, now: now, names: names)
        case .speed:
            let range = options.range.isEmpty ? "last30Days" : options.range
            let performance = ownAnswer("/performance", query: "range=\(range)") ?? [:]
            card = ShareCards.speed(performance: performance, model: request.value("model"), report: status, options: options, now: now, names: names)
        case .room:
            let campus = campus ?? [:]
            if options.shows("machineNames") {
                let shown = Set(((campus["campus"] as? [String: Any])?["plots"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String })
                names.removeAll { shown.contains($0) }
            }
            let made = RoomScrub.scene(campus, options: options,
                                       replacements: RoomScrub.replacements(campus: campus, options: options, names: names))
            scene = made
            card = ShareCards.room(campus: campus, options: options, now: now, names: names, scene: made)
        case .usage, .cloud:
            // Whose counts: "here", "all" (the default: this machine and every one sharing its history) or an address.
            let range = options.range.isEmpty ? "last30Days" : options.range
            let scope = request.value("machine") ?? "all"
            let others = (machines?["machines"] as? [[String: Any]] ?? []).filter { ($0["sharesHistory"] as? Bool) == true }
            let report: [String: Any]? = scope == "here" || (scope == "all" && others.isEmpty) ? status
                : scope == "all" ? nil
                : (machines?["machines"] as? [[String: Any]] ?? []).first { ($0["address"] as? String) == scope }?["report"] as? [String: Any]
            let machine = "machine=" + (scope.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "all")
            card = kind == .usage
                ? ShareCards.usage(ownAnswer("/usage", query: machine) ?? [:], range: range, report: report, options: options, now: now, names: names)
                : ShareCards.cloud(ownAnswer("/costs", query: "range=\(range)&\(machine)") ?? [:], range: range, report: report,
                                   options: options, now: now, names: names)
        case .doctor:
            // The machine's findings: "here" (the default) or a connected machine's address; one by id, else the
            // most serious.
            let address = request.value("machine") ?? "here"
            var report = status
            var shown: String? = status["host"] as? String
            if address != "here" {
                let entry = (machines?["machines"] as? [[String: Any]] ?? []).first { ($0["address"] as? String) == address }
                guard let found = entry?["report"] as? [String: Any] else { return .text("No report from that machine yet.\n", code: 404) }
                report = found
                shown = (entry?["name"] as? String) ?? (found["host"] as? String)
            }
            let findings = report["doctor"] as? [[String: Any]] ?? []
            guard let finding = findings.first(where: { ($0["id"] as? String) == request.value("finding") })
                    ?? findings.max(by: { ($0["severity"] as? Int ?? 0) < ($1["severity"] as? Int ?? 0) }) else {
                return .text("The Doctor found nothing on that machine.\n", code: 404)
            }
            if options.shows("machineNames"), let shown { names.removeAll { $0.caseInsensitiveCompare(shown) == .orderedSame } }
            card = ShareCards.doctor(finding, report: report, machineName: shown, options: options, now: now, names: names)
        case .cup:
            guard let battle = (ownAnswer("/gizmo") ?? [:])["battle"] as? [String: Any] else {
                return .text("There is no Machine Cup on this machine.\n", code: 404)
            }
            var hardware: [String: String] = [:]
            if let host = status["host"] as? String, let chip = status["chip"] as? String { hardware[host] = chip }
            for entry in machines?["machines"] as? [[String: Any]] ?? [] {
                guard let report = entry["report"] as? [String: Any], let chip = report["chip"] as? String else { continue }
                if let name = entry["name"] as? String { hardware[name] = chip }
                if let host = report["host"] as? String { hardware[host] = chip }
            }
            if options.shows("machineNames") {
                let shown = Set((battle["machines"] as? [String] ?? []).map { $0.lowercased() })
                names.removeAll { shown.contains($0.lowercased()) }
            }
            card = ShareCards.cup(battle, hardware: hardware, options: options, now: now, names: names)
        case .battery:
            // A stretch by id, else the one going on now, else the latest.
            let log = BatteryLog.shared
            let all = log.all()
            guard let session = all.first(where: { $0.id == request.value("session") }) ?? all.first else {
                return .text("No time on battery yet. The card is made after this machine has run unplugged.\n", code: 404)
            }
            let shown = status["host"] as? String
            if options.shows("machineNames"), let shown { names.removeAll { $0.caseInsensitiveCompare(shown) == .orderedSame } }
            card = ShareCards.battery(session, live: session.id == log.open?.id, hardware: status["chip"] as? String, machineName: shown,
                                      options: options, names: names)
        case .standard:
            // A run of this machine's own made as Standard Run v1: by id, else the latest.
            let runs = TuningLab.shared.runs.filter { $0.machine == nil && LabRecipe.of($0) != nil }
            guard let run = runs.first(where: { $0.id == request.value("run") }) ?? runs.last else {
                return .text("No Standard Run v1 on this machine yet. Run it in the Tuning Lab first.\n", code: 404)
            }
            let shown = status["host"] as? String
            if options.shows("machineNames"), let shown { names.removeAll { $0.caseInsensitiveCompare(shown) == .orderedSame } }
            card = ShareCards.standard(run, hardware: status["chip"] as? String, machineName: shown, options: options, names: names)
        case .topology:
            let map = topology ?? [:]
            if options.shows("clientNames") {
                let shown = Set((map["nodes"] as? [[String: Any]] ?? []).filter { ($0["kind"] as? String) == "client" }
                    .compactMap { ($0["title"] as? String)?.lowercased() })
                names.removeAll { shown.contains($0.lowercased()) }
            }
            if options.shows("machineNames") {
                let shown = Set((map["frames"] as? [[String: Any]] ?? []).compactMap {
                    ($0["title"] as? String)?.components(separatedBy: " · ").first?.lowercased() })
                names.removeAll { shown.contains($0.lowercased()) }
            }
            card = ShareCards.topology(map, options: options, now: now, names: names)
        case .performance:
            let campus = campus ?? [:]
            if options.shows("machineNames") {
                let shown = Set(((campus["campus"] as? [String: Any])?["plots"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String })
                names.removeAll { shown.contains($0) }
            }
            card = ShareCards.performance(campus: campus, options: options, now: now, names: names)
        case .gizmo:
            let answer = ownAnswer("/gizmo") ?? [:]
            card = ShareCards.gizmo(answer, options: options, now: now, names: names)
            figure = ShareCards.gizmoFigure(answer)
        }
        var answer: [String: Any] = [:]
        if let encoded = try? JSONEncoder().encode(card), let object = try? JSONSerialization.jsonObject(with: encoded) {
            answer["card"] = object
        }
        if let scene { answer["scene"] = scene }
        if let figure { answer["gizmo"] = figure }
        let body = (try? JSONSerialization.data(withJSONObject: answer, options: [.sortedKeys])) ?? Data("{}".utf8)
        return LocalResponse(body: body)
    }

    /// This machine's own names: its host name and the user's login and home folder.
    static func ownNames() -> [String] {
        var names = [ProcessInfo.processInfo.hostName]
        let environment = ProcessInfo.processInfo.environment
        if let user = environment["USER"] ?? environment["USERNAME"] { names.append(user) }
        if let home = environment["HOME"] { names.append(home) }
        return names.filter { !["root", "localhost", "user"].contains($0.lowercased()) }
    }
}
#endif
