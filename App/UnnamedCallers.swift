import Foundation

/// Who called an Engine Proxy from another address than this machine's, by address, port and model. Read off
/// requests that were passed on anyway; nothing is sent to find it out.
struct ProxyCaller: Codable, Equatable {
    var address: String
    var listenPort: Int
    /// The server the proxy passed its requests on to, as `UsageStore.serverKey` names it.
    var server: String
    var model: String
    var requests: Int
    var first: Date
    var last: Date
}

/// Notices a container, a VM or another computer that uses a model through an Engine Proxy while no agent there
/// reports to Tokenmeter, so its requests have no name. Insights says so and offers Connect an Agent.
enum UnnamedCallers {
    /// Requests older than this no longer count as "is using".
    static let window: TimeInterval = 3_600
    /// A caller is told of from this many requests on: one or two is somebody trying an address.
    static let enough = 3
    /// Callers are forgotten after a day without a request.
    static let kept: TimeInterval = 86_400

    /// The callers with one more request noted, and those past `kept` dropped.
    static func noted(_ callers: [ProxyCaller], address: String, listenPort: Int, server: String, model: String, at: Date) -> [ProxyCaller] {
        var callers = callers.filter { at.timeIntervalSince($0.last) <= kept }
        let address = plain(address)
        if let index = callers.firstIndex(where: { $0.address == address && $0.listenPort == listenPort && $0.model == model }) {
            callers[index].requests += 1
            callers[index].last = at
            callers[index].server = server
        } else {
            callers.append(ProxyCaller(address: address, listenPort: listenPort, server: server, model: model, requests: 1, first: at, last: at))
        }
        return callers
    }

    /// An address as it is compared: no brackets, no zone, and an IPv4 address written as IPv6 as itself.
    static func plain(_ address: String) -> String {
        var text = address.lowercased()
        if text.hasPrefix("[") { text = String(text.dropFirst().prefix { $0 != "]" }) }
        if let percent = text.firstIndex(of: "%") { text = String(text[..<percent]) }
        if text.hasPrefix("::ffff:"), text.contains(".") { text = String(text.dropFirst(7)) }
        return text
    }

    /// What an address most likely is: Docker and Podman give their containers 172.16 to 172.31 unless told
    /// otherwise; anything else is a VM or another computer. A guess from the address, and told as one.
    static func place(_ address: String) -> (noun: String, place: String) {
        let parts = plain(address).split(separator: ".").compactMap { Int($0) }
        if parts.count == 4, parts[0] == 172, (16...31).contains(parts[1]) { return ("A container", "docker") }
        return ("A VM or another computer", "remote")
    }

    /// "just now", "5 min ago", "2 h ago".
    static func ago(_ seconds: TimeInterval) -> String {
        seconds < 60 ? "just now" : seconds < 3_600 ? "\(Int(seconds / 60)) min ago" : "\(Int(seconds / 3_600)) h ago"
    }

    /// A finding for each address that sent `enough` requests, the last within `window`, and has no reporter: none said
    /// hello from that address, and none that reports without an address (through a shared folder) sent a
    /// named request in that time. `known` says whether an address is this machine or another machine that
    /// runs Tokenmeter, whose agents are named there.
    static func findings(callers: [ProxyCaller], agents: [ElsewhereAgent], known: (String) -> Bool, now: Date) -> [Insight] {
        let recent = callers.filter { now.timeIntervalSince($0.last) <= window && !known($0.address) }
        let named = Set(agents.compactMap { $0.address.map(plain) })
        let folderReporter = agents.contains { $0.address == nil && ($0.lastRequest.map { now.timeIntervalSince($0) <= window } ?? false) }
        var found: [Insight] = []
        for address in Set(recent.map(\.address)).sorted() where !named.contains(address) && !folderReporter {
            let rows = recent.filter { $0.address == address }.sorted { ($0.requests, $1.model) > ($1.requests, $0.model) }
            let requests = rows.reduce(0) { $0 + $1.requests }
            guard requests >= enough, let most = rows.first, let opened = rows.map(\.first).min(), let last = rows.map(\.last).max() else { continue }
            let (noun, place) = Self.place(address)
            let model = most.model.isEmpty ? "a model" : most.model
            let others = rows.count - 1
            var evidence = InsightEvidence(asOf: last)
            evidence.observed = [
                InsightLine(label: "Requests from \(address)", value: "\(requests), the last \(ago(now.timeIntervalSince(last)))", grade: .timed),
                InsightLine(label: "Through the Engine Proxy on port", value: rows.map { String($0.listenPort) }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: ", "), grade: .timed),
                InsightLine(label: "Reporters that said hello from \(address)", value: "none", grade: .timed),
            ]
            if rows.count > 1 {
                evidence.observed.append(InsightLine(label: "Models", value: rows.map { $0.model.isEmpty ? "unnamed" : $0.model }.joined(separator: ", "), grade: .timed))
            }
            evidence.inferred = [InsightLine(label: "What it is", value: place == "docker" ? "a container, from its address (172.16 to 172.31 is what Docker and Podman hand out)"
                                                                                         : "a VM or another computer, from its address", grade: .inferred)]
            evidence.missing = ["Which agent it is, its sessions, tasks and tool calls: only an agent's reporter says those."]
            evidence.alternatives = ["A script or an app that isn't a coding agent, which has no reporter to install",
                                     "An agent whose reporter writes to a folder this machine doesn't read"]
            if place == "remote" { evidence.alternatives.append("A machine that runs Tokenmeter itself but isn't in this one's mesh: its agents are named there") }
            found.append(Insight(id: "unnamed|\(address)", rule: "unnamed|\(address)", kind: "unnamed", state: "open", priority: 1,
                                 title: "\(noun) is using \(model) but isn't named",
                                 summary: "\(requests) request\(requests == 1 ? "" : "s") came from \(address) through the Engine Proxy\(others > 0 ? ", for \(rows.count) models" : ""), and no agent there reports to Tokenmeter. Connect it and its requests get a name, sessions and tasks.",
                                 model: most.model, engine: "", server: most.server, source: "engine",
                                 opened: opened, updated: last, resolved: nil, evidence: evidence, action: "connect-agent:\(place)"))
        }
        return found
    }
}
