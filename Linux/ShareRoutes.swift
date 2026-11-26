#if os(Linux) || TOKENMETER_SERVICE
import Foundation

/// `GET /share/card`: a share card (App/Share.swift) made from the answers the pages already read, asked of this
/// same server so a card shows exactly what the page beside it does. Read-only, nothing kept: the apps draw it,
/// then copy or save the picture. A paired viewer may ask too, with machine names, own client names and request
/// counts locked off.
///
/// Query: `kind` (a `ShareKind`), `off` / `on` (field ids), `range` (a Usage range id), `size` (wide, square, tall),
/// and per kind `machine` (an address, or "here"), `server` (a server id), `model`, `at` (a replayed moment).
extension TokenmeterService {
    static let sharePath = "/share/card"

    @MainActor static func registerShareRoutes() {
        StatusEndpoint.shared.route("GET", sharePath) { request in shareCard(request) }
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
        let campus = kind == .room ? ownAnswer("/room/campus", query: atQuery) : nil
        var names = SharePrivacy.privateNames(status: status, machines: machines, campus: campus ?? ownAnswer("/room/campus"),
                                              topology: topology, extra: ownNames())
        let now = Date()

        let card: ShareCard
        var scene: [String: Any]?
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
        default:
            return .text("That card comes in a later version.\n", code: 404)
        }
        var answer: [String: Any] = [:]
        if let encoded = try? JSONEncoder().encode(card), let object = try? JSONSerialization.jsonObject(with: encoded) {
            answer["card"] = object
        }
        if let scene { answer["scene"] = scene }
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
