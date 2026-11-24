import Foundation

// Topology: who talks to what, as observed. Clients (coding agents, apps the proxy saw, apps an engine named),
// Tokenmeter's proxies, the engines on this machine and the connected ones, and the models they hold. A line is
// drawn only when something was seen in the last day, or when you declared it (a proxy route), and each line
// says how it is known. Nothing is drawn only because two things share a machine.

/// The Topology page, laid out on a sheet `width` wide and `height` tall, which the views scale to their room.
struct TopologyMap: Codable, Equatable {
    struct Node: Codable, Equatable, Identifiable {
        var id: String
        /// "client", "proxy", "engine" or "model".
        var kind: String
        var title: String
        /// The second line: "port 8080 · 11 of 14 visible", "21.4 GB · 2 findings open", "34 requests".
        var detail: String
        /// The state's colour for an engine ("green", "amber", "red", "grey"); "" for the others.
        var tone = ""
        /// A stopped engine, or one on a machine that isn't answering: drawn dim.
        var dim = false
        var x: Double
        var y: Double
        var width: Double
    }

    struct Edge: Codable, Equatable, Identifiable {
        var from: String
        var to: String
        /// How it is known: "reported" (by an agent or the engine), "timed" (by Tokenmeter's proxy) or
        /// "declared" (a proxy route you set up, with no traffic seen yet).
        var grade: String
        /// The words on the line: "reported by the agent", "named by the engine", "timed", "declared".
        var label: String
        var requests: Int
        var id: String { from + ">" + to }
    }

    /// The outline round a machine's engines and models.
    struct Frame: Codable, Equatable, Identifiable {
        var id: String
        /// "Forge · this PC", "Studio · connected machine", "Rack · not answering".
        var title: String
        var y: Double
        var height: Double
        var dashed: Bool
    }

    var nodes: [Node] = []
    var edges: [Edge] = []
    var frames: [Frame] = []
    var height = 200.0
    /// How far back a relationship counts.
    var window = "the last 24 hours"
    /// When there is no engine to draw at all, why.
    var empty: String?

    // The sheet.
    static let width = 900.0
    static let box = 44.0
    static let pitch = 58.0
    static let clientX = 10.0, clientWidth = 170.0
    static let proxyX = 225.0, proxyWidth = 130.0
    static let frameX = 390.0, frameWidth = 500.0
    static let engineX = 405.0, engineWidth = 200.0
    static let modelX = 675.0, modelWidth = 200.0
    static let footnote = "No line means nothing was observed. Nothing is drawn only because two things share a machine."
}

/// A client the proxy passed requests on for, in this run of Tokenmeter.
struct ProxySighting: Codable, Equatable {
    var listenPort: Int
    var client: String
    /// The server it went to, as `UsageStore.serverKey` names it.
    var server: String
    var requests: Int
    var last: Date
}

enum Topology {
    static let span: TimeInterval = 86_400

    /// One machine as the map reads it.
    struct Machine {
        /// "here", or the address the machine was added by.
        var id: String
        var name: String
        var online = true
        var servers: [StatusReport.Server]
        /// Agent replies and the request log, of the last day or more; older ones are left out here.
        var replies: [SavedReply] = []
        var rows: [LoggedRequest] = []
        /// The machine's proxies (a connected machine shares them with its history) and what they saw (this
        /// machine's only).
        var routes: [ProxyRoute] = []
        var sightings: [ProxySighting] = []
        var open: [Insight] = []
        /// The names and addresses another machine may reach a connected machine's servers by, lowercased
        /// (`FleetStore.hostNames`); none for this machine, whose own are "localhost" in the usage keys.
        var hosts: [String] = []
        var here: Bool { id == "here" }
    }

    /// "localhost:8080" for any way of writing this machine's address, as the usage keys say it.
    static func key(_ address: String) -> String {
        var text = address.trimmingCharacters(in: .whitespaces).lowercased()
        for scheme in ["http://", "https://"] where text.hasPrefix(scheme) { text.removeFirst(scheme.count) }
        if let slash = text.firstIndex(of: "/") { text = String(text[..<slash]) }
        guard let colon = text.lastIndex(of: ":"), let port = Int(text[text.index(after: colon)...]) else { return text }
        let host = String(text[..<colon]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return UsageStore.serverKey(host: host == "::1" ? "localhost" : host, port: port)
    }

    /// The host part of an address, lowercased: "studio.local" for "http://studio.local:8000/v1".
    static func host(_ address: String) -> String {
        var text = address.trimmingCharacters(in: .whitespaces).lowercased()
        for scheme in ["http://", "https://"] where text.hasPrefix(scheme) { text.removeFirst(scheme.count) }
        if let slash = text.firstIndex(of: "/") { text = String(text[..<slash]) }
        if text.hasPrefix("["), let end = text.firstIndex(of: "]") { return String(text[text.index(after: text.startIndex)..<end]) }
        guard let colon = text.lastIndex(of: ":"), text.filter({ $0 == ":" }).count == 1 else { return text }
        return String(text[..<colon])
    }

    static func map(_ machines: [Machine], now: Date) -> TopologyMap {
        typealias Node = TopologyMap.Node
        var map = TopologyMap()
        let since = now.addingTimeInterval(-span)
        var edges: [String: TopologyMap.Edge] = [:]
        // Requests counted by each witness of a line. An agent that sends through the proxy is seen by both, so a
        // line counts the larger of the two rather than their sum.
        var counted: [String: [String: Int]] = [:]
        func link(_ from: String, _ to: String, _ grade: String, _ label: String, _ requests: Int) {
            let id = from + ">" + to
            counted[id, default: [:]][label, default: 0] += requests
            if var edge = edges[id] {
                // What was seen outranks what was only declared.
                if edge.grade == "declared", grade != "declared" { edge.grade = grade; edge.label = label }
                edges[id] = edge
            } else {
                edges[id] = TopologyMap.Edge(from: from, to: to, grade: grade, label: label, requests: requests)
            }
        }

        // Engines and their models, machine by machine. A server with several models is one engine.
        var y = 30.0
        var engineAt: [String: String] = [:]   // "machine|localhost:8080" → engine node id
        var clientsSeen: [String: (name: String, machine: Machine)] = [:]
        for machine in machines {
            var groups: [(key: String, servers: [StatusReport.Server])] = []
            for server in machine.servers {
                let key = UsageStore.serverKey(host: server.host, port: server.port)
                if let index = groups.firstIndex(where: { $0.key == key }) { groups[index].servers.append(server) }
                else { groups.append((key, [server])) }
            }
            guard !groups.isEmpty else { continue }
            let top = y
            y += 26
            for group in groups {
                let first = group.servers.first { $0.isUp } ?? group.servers[0]
                let up = group.servers.contains(where: \.isUp) && machine.online
                let id = "engine|\(machine.id)|\(group.key)"
                engineAt["\(machine.id)|\(group.key)"] = id
                let coverage = TelemetryCoverage(Confidence.telemetry(kind: Facility.kind(of: first.engine), figures: first.figures))
                var detail = "port \(first.port)"
                if up, coverage.applicable > 0 { detail += " · \(coverage.visible) of \(coverage.applicable) visible" }
                else if !up { detail += " · \(machine.online ? first.status : "not answering")" }
                let tone = !machine.online ? "grey" : up ? "green" : first.status == "loading" || first.status == "stopping" ? "amber"
                    : first.status == "failed" ? "red" : "grey"
                map.nodes.append(Node(id: id, kind: "engine", title: first.engine, detail: detail, tone: tone, dim: !up,
                                      x: TopologyMap.engineX, y: y, width: TopologyMap.engineWidth))
                let models = group.servers.filter { up && $0.isUp && !$0.model.isEmpty }
                for (index, server) in models.enumerated() {
                    let modelID = "model|\(machine.id)|\(group.key)|\(server.model)"
                    var parts: [String] = []
                    if let memory = server.memoryUsedGB, memory > 0 { parts.append(String(format: "%.1f GB", memory)) }
                    let findings = machine.open.filter { $0.isOpen && Topology.key($0.server) == group.key
                        && ($0.model.isEmpty || $0.model == server.model) }.count
                    if findings > 0 { parts.append("\(findings) finding\(findings == 1 ? "" : "s") open") }
                    else if coverage.applicable > 0, coverage.visible * 2 < coverage.applicable { parts.append("limited view") }
                    // oMLX's Prefill Accelerator: the machine that reads the first layers of its prompts.
                    if let helper = server.extras?.prefillHelper, !helper.name.isEmpty {
                        parts.append(helper.reading ? "prefill via \(helper.name)" : "helper \(helper.name)")
                    }
                    map.nodes.append(Node(id: modelID, kind: "model", title: server.model,
                                          detail: parts.isEmpty ? "loaded" : parts.joined(separator: " · "),
                                          x: TopologyMap.modelX, y: y + Double(index) * TopologyMap.pitch, width: TopologyMap.modelWidth))
                    link(id, modelID, "reported", "loaded", 0)
                }
                y += Double(max(1, models.count)) * TopologyMap.pitch
            }
            let title = machine.here ? "\(machine.name) · this PC" : machine.online ? "\(machine.name) · connected machine" : "\(machine.name) · not answering"
            map.frames.append(TopologyMap.Frame(id: machine.id, title: title, y: top, height: y - top - (TopologyMap.pitch - TopologyMap.box) + 10,
                                                dashed: !machine.online))
            y += 30
        }
        guard !map.nodes.isEmpty else {
            map.empty = "No engines yet. Add one on the Engines page, or start one Tokenmeter finds by itself."
            return map
        }
        map.height = y

        // The engine a server key of `machine`'s names: its own ("localhost"), this machine's, one it watches
        // over the network, or a connected machine's by any of that machine's names, so an agent on the Mac mini
        // that calls the Studio's oMLX is drawn to the Studio's engine.
        func engine(_ machine: Machine, _ server: String) -> String? {
            let key = Topology.key(server)
            guard let colon = key.lastIndex(of: ":"), let port = Int(key[key.index(after: colon)...]) else { return engineAt["\(machine.id)|\(key)"] }
            let host = Topology.host(server)
            if host == "localhost" || OMLX.isLoopback(host) { return engineAt["\(machine.id)|localhost:\(port)"] }
            if key.hasPrefix("localhost:") { return engineAt["here|\(key)"] }
            if let id = engineAt["\(machine.id)|\(key)"] { return id }
            for other in machines where other.id != machine.id && other.hosts.contains(host) {
                if let id = engineAt["\(other.id)|localhost:\(port)"] { return id }
            }
            return nil
        }

        // Who sent requests, and through what, machine by machine.
        func client(_ machine: Machine, _ name: String) -> String {
            let id = "client|\(machine.id)|\(name)"
            if clientsSeen[id] == nil { clientsSeen[id] = (name, machine) }
            return id
        }
        var proxies: [String: ProxyRoute] = [:]
        for machine in machines {
            // The proxies: what you declared, and what they passed on.
            for route in machine.routes {
                let id = "proxy|\(machine.id)|\(route.listenPort)"
                proxies[id] = route
                if let engine = engine(machine, route.target) {
                    let seen = machine.sightings.filter { $0.listenPort == route.listenPort && $0.last >= since }.reduce(0) { $0 + $1.requests }
                    link(id, engine, seen > 0 ? "timed" : "declared", seen > 0 ? "timed" : "declared", seen)
                }
            }
            for sighting in machine.sightings where sighting.last >= since {
                let proxy = "proxy|\(machine.id)|\(sighting.listenPort)"
                guard proxies[proxy] != nil else { continue }
                link(client(machine, sighting.client), proxy, "timed", "timed", sighting.requests)
            }
            // The agents' own reports: straight to an engine, or to a proxy when that is where they sent them.
            let listening = Dictionary(machine.routes.map { ("localhost:\($0.listenPort)", "proxy|\(machine.id)|\($0.listenPort)") },
                                       uniquingKeysWith: { a, _ in a })
            for reply in machine.replies where reply.kind == nil && reply.time >= since.timeIntervalSince1970 && !reply.agent.isEmpty {
                guard let target = listening[Topology.key(reply.server)] ?? engine(machine, reply.server) else { continue }
                link(client(machine, reply.agent), target, "reported", "reported by the agent", 1)
            }
            // Clients the engines named in their own request lists, where nobody outside timed the request.
            for row in machine.rows where row.time >= since.timeIntervalSince1970 && row.outsideBy == nil {
                guard let name = row.client, !name.isEmpty, name != DayUsage.unidentified,
                      let engine = engineAt["\(machine.id)|\(Topology.key(row.server))"] else { continue }
                link(client(machine, name), engine, "reported", "named by the engine", row.requests)
            }
        }
        for (id, witnesses) in counted { edges[id]?.requests = witnesses.values.max() ?? 0 }
        map.edges = edges.values.sorted { ($0.from, $0.to) < ($1.from, $1.to) }

        // Each column in the order of what it points at, so few lines cross; nothing above where its targets are.
        func middle(_ id: String) -> Double {
            let targets = map.edges.filter { $0.from == id }.compactMap { edge in map.nodes.first { $0.id == edge.to }?.y }
            return targets.isEmpty ? 0 : targets.reduce(0, +) / Double(targets.count)
        }
        func stack(_ ids: [String], kind: String, x: Double, width: Double, title: (String) -> String, detail: (String) -> String) {
            var next = 56.0
            for id in ids.sorted(by: { (middle($0), $0) < (middle($1), $1) }) {
                let at = max(middle(id), next)
                map.nodes.append(Node(id: id, kind: kind, title: title(id), detail: detail(id), x: x, y: at, width: width))
                next = at + TopologyMap.pitch
            }
            map.height = max(map.height, next)
        }
        stack(Array(proxies.keys), kind: "proxy", x: TopologyMap.proxyX, width: TopologyMap.proxyWidth,
              title: { _ in "Tokenmeter proxy" }, detail: { "port \(proxies[$0]?.listenPort ?? 0)" })
        stack(Array(clientsSeen.keys), kind: "client", x: TopologyMap.clientX, width: TopologyMap.clientWidth,
              title: { clientsSeen[$0]?.name ?? $0 },
              detail: { id in
                  guard let entry = clientsSeen[id] else { return "" }
                  let requests = map.edges.filter { $0.from == id }.reduce(0) { $0 + $1.requests }
                  let count = "\(requests) request\(requests == 1 ? "" : "s")"
                  return entry.machine.here ? count : "on \(entry.machine.name) · \(count)"
              })
        return map
    }
}

extension Topology {
    /// This machine and the connected ones, as the Topology page shows them.
    @MainActor static func current(now: Date = Date()) -> TopologyMap {
        let since = now.addingTimeInterval(-span).timeIntervalSince1970
        let here = StatusReport.current(history: false)
        let rows = RequestLogStore.shared.rows
        let recent = Array(rows[((rows.lastIndex { $0.time < since } ?? -1) + 1)...])
        var machines = [Machine(id: "here", name: here.host, servers: here.servers,
                                replies: AgentHistoryStore.shared.replies.filter { $0.time >= since }, rows: recent,
                                routes: ProxyStore.shared.routes, sightings: ProxyStore.shared.sightings,
                                open: InsightStore.shared.current(now: now).filter(\.isOpen))]
        let fleet = Dictionary(FleetStore.shared.fleetInsights.map { ($0.machine, $0.open) }, uniquingKeysWith: { a, _ in a })
        for peer in FleetStore.shared.peers {
            guard let report = peer.report else { continue }
            let history = FleetStore.shared.histories[peer.address]
            machines.append(Machine(id: peer.address, name: report.host, online: peer.isOnline, servers: report.servers,
                                    replies: (history?.agents ?? []).filter { $0.time >= since },
                                    rows: (history?.rows ?? []).filter { $0.time >= since }, routes: history?.proxies ?? [],
                                    open: fleet[peer.address] ?? [],
                                    hosts: FleetStore.hostNames(address: peer.address, name: report.host,
                                                                mesh: MeshStore.shared.member(at: peer.address)?.addresses ?? [])))
        }
        return map(machines, now: now)
    }
}
