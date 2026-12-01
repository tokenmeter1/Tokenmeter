import Foundation

// Setup: how this machine's coding agents reach their models and their tools, as Tokenmeter sees it right now,
// and what would let it see more. And Welcome's tour, where Gizmo builds the same picture in three steps: the
// agent's reporter, the Engine Proxy on the line to the model, the MCP Proxy on the line to a tool server.
//
// Both say why Tokenmeter is put where it is: it takes the numbers and the names (model, tokens, timings, a
// tool's name, how long it took), never what is said. A request and its reply pass through a proxy unchanged.
//
// The picture is laid out here, once, on a sheet of fixed size (`SetupSheet`): boxes, lines with their port
// tags, and words. The Mac and KDE windows only draw it, scaled to their room. The service answers it as
// `GET /setup/map` (Linux/Endpoints.swift); `POST /setup/fix` does a fix's button.

/// A picture of boxes and lines, laid out for the windows to draw.
struct SetupSheet: Codable, Equatable {
    struct Node: Codable, Equatable, Identifiable {
        var id: String
        /// "agent", "app" (a client named by a proxy, with no reporter), "service", "engineProxy", "server",
        /// "mcpProxy" or "tool". The windows pick the icon by it.
        var kind: String
        var title: String
        var detail: String
        /// The port tag at the bottom left: "in :8081", ":7733"; "" for none.
        var port = ""
        /// The pill at the bottom right: "reporting", "not proxied"; "" for none.
        var badge = ""
        /// The pill's colour: "green", "amber", "blue" or "grey".
        var badgeTone = ""
        /// The icon's colour: "ink", "blue", "violet", "teal" or "amber".
        var tone: String
        /// "on"; "new" (lit with a ring: the tour step's new piece); "dim" (there, but not the point now);
        /// "ghost" (not there yet: a dashed outline, faint).
        var state = "on"
        var x: Double
        var y: Double
        var width: Double
        var height: Double
    }

    struct Edge: Codable, Equatable, Identifiable {
        var id: String
        /// "pipe": a request and its reply, passed on unchanged (solid, with packets on it). "trace": numbers and
        /// names only (dotted). "direct": called without a proxy, so Tokenmeter doesn't see it (dashed). "idle":
        /// the line there will be, nothing on it yet (faint).
        var kind: String
        /// "violet", "blue", "green", "amber", "teal" or "grey".
        var tone: String
        /// The line through these points: x0, y0, x1, y1, … with an arrow at the end.
        var points: [Double]
        var label = ""
        var labelX = 0.0
        var labelY = 0.0
        /// "middle" or "start".
        var labelAnchor = "middle"
        /// A port on the line: "→ 127.0.0.1:8081", centred on tagX, tagY.
        var tag = ""
        var tagX = 0.0
        var tagY = 0.0
        /// Drawn faint: an earlier step's line.
        var dim = false
    }

    var nodes: [Node] = []
    var edges: [Edge] = []
    var width = 900.0
    var height = 400.0

    /// The words under every sheet, saying what the two kinds of line are.
    static let legendPipe = "your request and its reply, passed on unchanged"
    static let legendTrace = "trace only: numbers and names, never contents"
}

/// Welcome's tour: three steps, each a picture, Gizmo's line, why it is done this way, the ports, and what is
/// kept and never kept.
struct SetupTour: Codable, Equatable {
    struct Port: Codable, Equatable {
        /// "Agent", "Engine Proxy".
        var what: String
        /// "in", "out" or "".
        var direction: String
        /// The address or port, shown in a fixed-width font: "127.0.0.1:8081"; "" for none.
        var value: String
        /// Plain words after it.
        var note: String
    }

    struct Step: Codable, Equatable, Identifiable {
        /// "reporter", "engine" or "mcp".
        var id: String
        var number: Int
        /// On the step's tab: "Agent reporter".
        var name: String
        var bubble: String
        var why: String
        var ports: [Port]
        var keep: [String]
        var never: [String]
        /// The button that does the step here, and its action (as the command palette's); "" for none.
        var button: String
        var action: String
        /// A line beside the buttons.
        var note: String
        var done: Bool
        var mood: String
        var sheet: SetupSheet
    }

    var steps: [Step]
}

/// The Setup page as it stands.
struct SetupAnswer: Codable, Equatable {
    struct Choice: Codable, Equatable {
        /// "here", or a mesh member's id.
        var id: String
        var name: String
    }

    /// One of the cards under the picture: a part, how it stands, and its button.
    struct Card: Codable, Equatable, Identifiable {
        var id: String
        /// "Reporter", "Engine Proxy", "MCP Proxy".
        var title: String
        /// "green" (seen working), "amber" (could be better), "grey" (nothing to say yet).
        var tone: String
        var detail: String
        /// Ports, fixed width: "in :8081 · out :8080".
        var ports: String
        var button: String
        var action: String
    }

    /// The machine shown, and the ones the picker offers.
    var machineID = "here"
    var machine: String
    var machines: [Choice] = []
    var sheet: SetupSheet
    /// Lines seen working, all the lines, and things to improve.
    var seen: Int
    var lines: Int
    var improve: Int
    var gizmo: String
    var mood: String
    var cards: [Card]
    /// Why the picture is empty, when there is no agent to draw.
    var empty: String?
    /// Another machine's answer, read through the mesh: its buttons are left out, since they would change
    /// this machine.
    var remote = false
    var tour: SetupTour?
    /// When it was worked out, in seconds since 1970.
    var at: Double
}

enum SetupMap {
    static let span: TimeInterval = 86_400

    /// What the picture is worked out from, gathered by `inputs` from the stores (or written out by a test).
    struct Inputs {
        struct Reporter {
            /// "claude-code".
            var id: String
            var title: String
            /// "installed", "outdated", "notInstalled" or "agentMissing".
            var state: String
        }
        /// A model request an agent reported, in the last day.
        struct Call {
            var agent: String
            /// The machine the agent runs on, for one elsewhere; "" for this one.
            var machine: String
            /// The address it called, as `UsageStore.serverKey` writes it: "localhost:8081".
            var server: String
            var time: Double
        }
        struct Server {
            /// "localhost:8080".
            var key: String
            var engine: String
            var model: String
            var up: Bool
        }
        struct EngineRoute {
            var listenPort: Int
            var host: String
            var port: Int
        }
        struct Sighting {
            var listenPort: Int
            var client: String
            var requests: Int
            var last: Double
        }
        /// An MCP server in an agent's settings file here.
        struct Tool {
            var agent: String
            var file: String
            var name: String
            /// "url" or "command".
            var kind: String
            var shown: String
            var proxied: Bool
            var proxyPort: Int?
        }
        struct ToolRoute {
            var listenPort: Int
            var name: String
            /// The MCP server it passes on to.
            var host = ""
            var port: Int
            var calls: Int
            var last: Double?
        }

        var machine = "this computer"
        var servicePort = 7733
        var reporters: [Reporter] = []
        var calls: [Call] = []
        /// The latest event of any kind each agent reported, by agent key (see `key`).
        var lastEvent: [String: Double] = [:]
        var servers: [Server] = []
        var engineRoutes: [EngineRoute] = []
        var sightings: [Sighting] = []
        var tools: [Tool] = []
        var toolRoutes: [ToolRoute] = []
        /// Ports something already listens on, so a new proxy doesn't take one.
        var taken: Set<Int> = []
        var now: Double = Date().timeIntervalSince1970
    }

    /// An agent's key: its name, and where it runs when that isn't here ("codex@vm1").
    static func key(agent: String, machine: String) -> String { machine.isEmpty ? agent : agent + "@" + machine }

    /// "localhost:8080" → ("localhost", 8080).
    static func split(_ key: String) -> (host: String, port: Int)? {
        guard let colon = key.lastIndex(of: ":"), let port = Int(key[key.index(after: colon)...]) else { return nil }
        return (String(key[..<colon]), port)
    }

    /// The next free port after `port` for a new Engine Proxy (as Connect an Agent picks one).
    static func freeEnginePort(after port: Int, _ inputs: Inputs) -> Int {
        let taken = inputs.taken.union(inputs.engineRoutes.map(\.listenPort)).union(inputs.toolRoutes.map(\.listenPort))
        return (port + 1...port + 200).first { (1024...65535).contains($0) && !taken.contains($0) } ?? port + 1
    }

    /// The port a new MCP Proxy takes (as `MCPProxyStore.freePort`): the first free one from 9100.
    static func freeToolPort(_ inputs: Inputs) -> Int {
        let taken = inputs.taken.union(inputs.engineRoutes.map(\.listenPort)).union(inputs.toolRoutes.map(\.listenPort))
        return (9100...9199).first { !taken.contains($0) } ?? 9100
    }

    static func ago(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return s < 60 ? "\(s) s ago" : s < 3600 ? "\(s / 60) min ago" : "\(s / 3600) h ago"
    }
}

// MARK: - The live picture

extension SetupMap {
    /// One agent and its lines, before layout.
    struct Lane {
        var id: String
        var kind: String
        var title: String
        var detail: String
        var badge: String
        var badgeTone: String
        /// Whether its reporter sends anything, for the dotted line to the service: "green", "blue" or "".
        var trace: String
        var links: [Link] = []
    }

    struct Link {
        /// "engine" or "tool".
        var kind: String
        /// "seen", "ready" (a proxy is there with nothing through it yet), "direct" (no proxy) or "pointed"
        /// (a proxy waits for this server but the agent still calls it directly).
        var state: String
        var proxyTitle: String
        var proxyDetail: String
        var proxyPort: String
        var proxyBadge: String
        var proxyBadgeTone: String
        var serverTitle: String
        var serverDetail: String
        var serverPort: String
        var serverBadge = ""
        var serverBadgeTone = ""
        /// The port tags on the agent's line and on the proxy's.
        var inTag: String
        var outTag: String
        var directLabel = ""
    }

    static func answer(_ inputs: Inputs) -> SetupAnswer {
        var lanes: [Lane] = []
        var cards: [String: [SetupAnswer.Card]] = [:]
        let now = inputs.now
        let since = now - span
        let titles = Dictionary(inputs.reporters.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        let calls = inputs.calls.filter { $0.time >= since }
        func title(_ agent: String) -> String { titles[agent] ?? agent }
        var fixes: [(sentence: String, card: SetupAnswer.Card)] = []

        // The agents: with a reporter here, reporting from elsewhere, or here without one.
        var order: [(key: String, agent: String, machine: String)] = []
        for reporter in inputs.reporters where reporter.state == "installed" || reporter.state == "outdated" {
            order.append((reporter.id, reporter.id, ""))
        }
        for call in calls {
            let key = key(agent: call.agent, machine: call.machine)
            if !order.contains(where: { $0.key == key }) { order.append((key, call.agent, call.machine)) }
        }
        for (key, _) in inputs.lastEvent.sorted(by: { $0.key < $1.key }) where !order.contains(where: { $0.key == key }) {
            let parts = key.split(separator: "@", maxSplits: 1).map(String.init)
            order.append((key, parts[0], parts.count > 1 ? parts[1] : ""))
        }
        for tool in inputs.tools where !order.contains(where: { $0.key == tool.agent }) {
            order.append((tool.agent, tool.agent, ""))
        }
        for reporter in inputs.reporters where reporter.state == "notInstalled" && !order.contains(where: { $0.key == reporter.id }) {
            order.append((reporter.id, reporter.id, ""))
        }

        let routeByListen = Dictionary(inputs.engineRoutes.map { ($0.listenPort, $0) }, uniquingKeysWith: { first, _ in first })
        func server(_ key: String) -> Inputs.Server? { inputs.servers.first { $0.key == key } }
        func serverTitle(_ key: String) -> (title: String, detail: String) {
            if let found = server(key) {
                return (found.engine, found.up ? (ServerSnapshot.hasModel(found.model) ? found.model : "no model loaded") : "not running")
            }
            let host = split(key)?.host ?? key
            return (host == "localhost" ? "Model server" : host, host == "localhost" ? "on this computer" : "on another machine")
        }
        func requests(_ listenPort: Int) -> Int {
            inputs.sightings.filter { $0.listenPort == listenPort && $0.last >= since }.reduce(0) { $0 + $1.requests }
        }

        for entry in order.prefix(8) {
            let reporter = inputs.reporters.first { $0.id == entry.agent && entry.machine.isEmpty }
            let last = inputs.lastEvent[entry.key]
            var lane = Lane(id: entry.key, kind: "agent", title: title(entry.agent) + (entry.machine.isEmpty ? "" : " in \(entry.machine)"),
                            detail: "", badge: "", badgeTone: "", trace: "")
            if let last, last >= since {
                lane.badge = "reporting"; lane.badgeTone = "green"; lane.trace = "green"
                lane.detail = "last report " + ago(now - last)
            } else if reporter?.state == "installed" || reporter?.state == "outdated" || !entry.machine.isEmpty {
                lane.badge = "reporter in"; lane.badgeTone = "blue"; lane.trace = "blue"
                lane.detail = "nothing reported today"
            } else {
                lane.badge = "no reporter"; lane.badgeTone = "amber"
                lane.detail = "sessions and tools unseen"
            }
            if reporter?.state == "outdated" {
                lane.badge = "update reporter"; lane.badgeTone = "amber"
                fixes.append(("\(lane.title)'s reporter is out of date. Update it and I'll hear everything it can say.",
                              .init(id: "reporter|" + entry.key, title: "Reporter", tone: "amber", detail: "\(lane.title)'s reporter is out of date.",
                                    ports: "~/.tokenmeter/reports", button: "Update the Reporter", action: "connect-agent")))
            } else if lane.badge == "no reporter" {
                fixes.append(("\(lane.title) has no reporter yet, so I can't see its sessions or tools. It takes a minute to add.",
                              .init(id: "reporter|" + entry.key, title: "Reporter", tone: "amber", detail: "\(lane.title) has no reporter: its sessions and tool calls are unseen.",
                                    ports: "~/.tokenmeter/reports", button: "Install the Reporter", action: "connect-agent")))
            } else {
                let where_ = entry.machine.isEmpty ? "~/.tokenmeter/reports" : "out :\(inputs.servicePort)"
                cards["reporter", default: []].append(.init(id: "reporter|" + entry.key, title: "Reporter", tone: lane.trace == "green" ? "green" : "grey",
                                                            detail: lane.title + (lane.trace == "green" ? " reports in. Last event " + lane.detail.replacingOccurrences(of: "last report ", with: "") + "."
                                                                                                         : ": reporter installed, nothing reported today."),
                                                            ports: where_, button: "", action: ""))
            }

            // Its models: every address it called today.
            var servers: [String] = []
            for call in calls where key(agent: call.agent, machine: call.machine) == entry.key && !servers.contains(call.server) {
                servers.append(call.server)
            }
            for address in servers.prefix(3) {
                guard let (host, port) = split(address) else { continue }
                if host == "localhost", let route = routeByListen[port] {
                    let target = UsageStore.serverKey(host: route.host, port: route.port)
                    let named = serverTitle(target)
                    let count = requests(port)
                    lane.links.append(Link(kind: "engine", state: "seen", proxyTitle: "Engine Proxy",
                                           proxyDetail: count > 0 ? "\(count) request\(count == 1 ? "" : "s") today" : "times every request",
                                           proxyPort: "in :\(port)", proxyBadge: "live", proxyBadgeTone: "green",
                                           serverTitle: named.title, serverDetail: named.detail, serverPort: "in :\(route.port)",
                                           inTag: "→ :\(port)", outTag: "→ :\(route.port)"))
                    cards["engine", default: []].append(.init(id: "engine|" + entry.key + "|" + address, title: "Engine Proxy", tone: "green",
                                                              detail: "\(lane.title) → :\(port) → \(named.title) :\(route.port)" + (count > 0 ? ", \(count) today." : "."),
                                                              ports: "in :\(port) · out :\(route.port)", button: "", action: ""))
                    continue
                }
                let named = serverTitle(address)
                if let waiting = inputs.engineRoutes.first(where: { UsageStore.serverKey(host: $0.host, port: $0.port) == address }) {
                    // A proxy is there for this server, but the agent still calls the server itself.
                    let url = "http://127.0.0.1:\(waiting.listenPort)/v1"
                    lane.links.append(Link(kind: "engine", state: "pointed", proxyTitle: "Engine Proxy", proxyDetail: "ready, not used yet",
                                           proxyPort: "in :\(waiting.listenPort)", proxyBadge: "waiting", proxyBadgeTone: "amber",
                                           serverTitle: named.title, serverDetail: named.detail, serverPort: "in :\(port)",
                                           inTag: "→ :\(port)", outTag: "", directLabel: "still called directly"))
                    fixes.append(("The Engine Proxy for \(named.title) is ready on :\(waiting.listenPort). Point \(lane.title) at \(url) and restart it.",
                                  .init(id: "engine|" + entry.key + "|" + address, title: "Engine Proxy", tone: "amber",
                                        detail: "\(lane.title) still calls \(named.title) on :\(port). Point it at \(url).",
                                        ports: "in :\(waiting.listenPort) · out :\(port)", button: "Copy Address", action: "copy:" + url)))
                    continue
                }
                let free = freeEnginePort(after: port, inputs)
                lane.links.append(Link(kind: "engine", state: "direct", proxyTitle: "Engine Proxy", proxyDetail: "would listen on :\(free)",
                                       proxyPort: "", proxyBadge: "", proxyBadgeTone: "",
                                       serverTitle: named.title, serverDetail: named.detail, serverPort: "in :\(port)",
                                       inTag: "→ :\(port)", outTag: "", directLabel: "called directly: timed by the agent only"))
                fixes.append(("\(lane.title) calls \(named.title) directly. An Engine Proxy on :\(free) would time each request as it passes and name the caller.",
                              .init(id: "engine|" + entry.key + "|" + address, title: "Engine Proxy", tone: "amber",
                                    detail: "\(lane.title) calls \(named.title) on :\(port) directly. Put an Engine Proxy on :\(free) in the middle?",
                                    ports: "in :\(free) · out :\(port)", button: "Make the Engine Proxy", action: "setup-fix:engine|\(host)|\(port)")))
            }

            // Its tools: the MCP servers in its settings here.
            for tool in inputs.tools where entry.machine.isEmpty && tool.agent == entry.agent {
                let serverPort = tool.kind == "url" ? split(tool.shown.components(separatedBy: "://").last?.components(separatedBy: "/").first ?? "").map { "in :\($0.port)" } ?? "" : ""
                if tool.proxied {
                    let route = tool.proxyPort.flatMap { port in inputs.toolRoutes.first { $0.listenPort == port } }
                    let recent = (route?.last ?? 0) >= since
                    let wrap = tool.kind == "command"
                    lane.links.append(Link(kind: "tool", state: recent ? "seen" : "ready", proxyTitle: wrap ? "mcp-wrap" : "MCP Proxy",
                                           proxyDetail: recent ? "\(route?.calls ?? 0) call\(route?.calls == 1 ? "" : "s") timed" : wrap ? "stdio, no port" : "no calls yet",
                                           proxyPort: wrap ? "" : tool.proxyPort.map { "in :\($0)" } ?? "",
                                           proxyBadge: recent ? "live" : "ready", proxyBadgeTone: recent ? "green" : "grey",
                                           serverTitle: tool.name, serverDetail: "MCP server · " + (route.map { $0.host.isEmpty ? tool.shown : "\($0.host):\($0.port)" } ?? tool.shown),
                                           serverPort: route.map { "in :\($0.port)" } ?? serverPort,
                                           inTag: wrap ? "" : tool.proxyPort.map { "→ :\($0)" } ?? "", outTag: route.map { "→ :\($0.port)" } ?? ""))
                    cards["mcp", default: []].append(.init(id: "mcp|" + tool.file + "|" + tool.name, title: "MCP Proxy", tone: recent ? "green" : "grey",
                                                           detail: "\(tool.name) goes through \(wrap ? "mcp-wrap" : "the MCP Proxy")" + (recent ? "." : ", no calls yet today."),
                                                           ports: wrap ? "stdio" : (tool.proxyPort.map { "in :\($0)" } ?? "") + (route.map { " · out :\($0.port)" } ?? ""),
                                                           button: "", action: ""))
                } else {
                    let wrap = tool.kind == "command"
                    let free = freeToolPort(inputs)
                    lane.links.append(Link(kind: "tool", state: "direct", proxyTitle: wrap ? "mcp-wrap" : "MCP Proxy",
                                           proxyDetail: wrap ? "would wrap its command" : "would listen on :\(free)",
                                           proxyPort: "", proxyBadge: "", proxyBadgeTone: "",
                                           serverTitle: tool.name, serverDetail: "MCP server · " + tool.shown, serverPort: serverPort,
                                           serverBadge: "not proxied", serverBadgeTone: "amber",
                                           inTag: "", outTag: "", directLabel: "called directly: tool time unseen"))
                    fixes.append(("Your \(tool.name) MCP server is called directly, so its wait shows up as model time. One click fixes that.",
                                  .init(id: "mcp|" + tool.file + "|" + tool.name, title: "MCP Proxy", tone: "amber",
                                        detail: wrap ? "\(tool.name) runs as a command for \(lane.title). Wrap it so each call is timed?"
                                                     : "\(tool.name) is called directly by \(lane.title). Route it through :\(free)?",
                                        ports: wrap ? "stdio" : "in :\(free)\(serverPort.isEmpty ? "" : " · out " + serverPort.replacingOccurrences(of: "in ", with: ""))",
                                        button: wrap ? "Wrap the Command" : "Route Through the MCP Proxy",
                                        action: "setup-fix:mcp|\(tool.file)|\(tool.name)")))
                }
            }
            lanes.append(lane)
        }

        // Apps a proxy named that no agent of the list reports for.
        var apps: [String: [Inputs.Sighting]] = [:]
        for sighting in inputs.sightings where sighting.last >= since && !sighting.client.isEmpty {
            let client = sighting.client.lowercased()
            let known = lanes.contains { $0.id.lowercased() == client || $0.title.lowercased() == client }
            if !known { apps[sighting.client, default: []].append(sighting) }
        }
        for (client, seen) in apps.sorted(by: { $0.key < $1.key }).prefix(max(0, 8 - lanes.count)) {
            var lane = Lane(id: "app|" + client, kind: "app", title: client, detail: "named by the Engine Proxy", badge: "no reporter", badgeTone: "grey", trace: "")
            for port in Array(Set(seen.map(\.listenPort))).sorted() {
                guard let route = routeByListen[port] else { continue }
                let named = serverTitle(UsageStore.serverKey(host: route.host, port: route.port))
                let count = seen.filter { $0.listenPort == port }.reduce(0) { $0 + $1.requests }
                cards["engine", default: []].append(.init(id: "engine|" + lane.id + "|\(port)", title: "Engine Proxy", tone: "green",
                                                          detail: "\(client) → :\(port) → \(named.title) :\(route.port), \(count) today.",
                                                          ports: "in :\(port) · out :\(route.port)", button: "", action: ""))
                lane.links.append(Link(kind: "engine", state: "seen", proxyTitle: "Engine Proxy", proxyDetail: "\(count) request\(count == 1 ? "" : "s") today",
                                       proxyPort: "in :\(port)", proxyBadge: "live", proxyBadgeTone: "green",
                                       serverTitle: named.title, serverDetail: named.detail, serverPort: "in :\(route.port)",
                                       inTag: "→ :\(port)", outTag: "→ :\(route.port)"))
            }
            lanes.append(lane)
        }

        // Reporters first (they see the most), then the lines to the models, then the tools.
        let parts = ["reporter", "engine", "mcp"]
        fixes = fixes.enumerated().sorted { a, b in
            let pa = parts.firstIndex { a.element.card.id.hasPrefix($0 + "|") } ?? 3, pb = parts.firstIndex { b.element.card.id.hasPrefix($0 + "|") } ?? 3
            return pa != pb ? pa < pb : a.offset < b.offset
        }.map(\.element)
        let lines = lanes.reduce(0) { $0 + $1.links.count + ($1.kind == "agent" ? 1 : 0) }
        let seen = lanes.reduce(0) { $0 + $1.links.filter { $0.state == "seen" }.count + ($1.trace == "green" ? 1 : 0) }
        var answer = SetupAnswer(machine: inputs.machine, sheet: layout(lanes, inputs), seen: seen, lines: lines, improve: fixes.count,
                                 gizmo: "", mood: fixes.isEmpty ? "content" : "concerned", cards: [], at: now)
        // The cards: what to improve first, then what works, one card per part where nothing needs doing.
        var shown = fixes.map(\.card)
        for part in ["reporter", "engine", "mcp"] {
            let ok = cards[part] ?? []
            if shown.contains(where: { $0.id.hasPrefix(part + "|") }) { continue }
            if let first = ok.first {
                var card = first
                if ok.count > 1 { card.detail += " And \(ok.count - 1) more." }
                shown.append(card)
            } else {
                shown.append(emptyCard(part, inputs))
            }
        }
        answer.cards = shown
        if lanes.isEmpty {
            answer.empty = "No coding agent seen on \(inputs.machine) yet. Install a reporter, or send requests through an Engine Proxy, and it shows up here."
            answer.gizmo = "I don't see any agents here yet. Connect one and I'll draw how it reaches its models and tools."
            answer.mood = "bored"
        } else if let first = fixes.first {
            answer.gizmo = first.sentence
        } else {
            answer.gizmo = "Everything I can see goes through me the right way: the numbers come in, the conversations stay with you."
        }
        return answer
    }

    /// The card for a part nothing on the picture uses yet.
    static func emptyCard(_ part: String, _ inputs: Inputs) -> SetupAnswer.Card {
        switch part {
        case "reporter":
            return .init(id: "reporter|none", title: "Reporter", tone: "grey", detail: "No agent reports yet. A reporter tells Tokenmeter about sessions and tools, never their contents.",
                         ports: "~/.tokenmeter/reports", button: "Connect an Agent", action: "connect-agent")
        case "engine":
            let local = inputs.servers.first { $0.up && split($0.key)?.host == "localhost" }
            if let local, let port = split(local.key)?.port, !inputs.engineRoutes.contains(where: { UsageStore.serverKey(host: $0.host, port: $0.port) == local.key }) {
                let free = freeEnginePort(after: port, inputs)
                return .init(id: "engine|none", title: "Engine Proxy", tone: "grey", detail: "No agent request seen today. An Engine Proxy for \(local.engine) would sit on :\(free).",
                             ports: "in :\(free) · out :\(port)", button: "Make the Engine Proxy", action: "setup-fix:engine|localhost|\(port)")
            }
            if let route = inputs.engineRoutes.first {
                return .init(id: "engine|none", title: "Engine Proxy", tone: "grey", detail: "Ready on :\(route.listenPort), no requests through it today.",
                             ports: "in :\(route.listenPort) · out :\(route.port)", button: "", action: "")
            }
            return .init(id: "engine|none", title: "Engine Proxy", tone: "grey", detail: "No model server running here to put a proxy in front of.",
                         ports: "", button: "Add a Server", action: "add-engine")
        default:
            return .init(id: "mcp|none", title: "MCP Proxy", tone: "grey", detail: "None of the agents here names an MCP server in its settings.",
                         ports: "in :9100–9199", button: "", action: "")
        }
    }

    // The live sheet's columns.
    static let agentX = 40.0, agentWidth = 215.0
    static let proxyX = 335.0, proxyWidth = 215.0
    static let serverX = 640.0, serverWidth = 230.0
    static let box = 76.0, gap = 20.0, detour = 26.0

    static func layout(_ lanes: [Lane], _ inputs: Inputs) -> SetupSheet {
        var sheet = SetupSheet()
        typealias Node = SetupSheet.Node
        typealias Edge = SetupSheet.Edge
        sheet.nodes.append(Node(id: "service", kind: "service", title: "Tokenmeter service", detail: inputs.machine, port: ":\(inputs.servicePort)",
                                tone: "blue", x: agentX, y: 10, width: agentWidth, height: 70))
        var y = 112.0
        for lane in lanes {
            // A row is a box high, and a little more where a line goes round a proxy that isn't there.
            let heights = lane.links.map { $0.state == "direct" || $0.state == "pointed" ? box + gap + detour : box + gap }
            let height = max(box, heights.reduce(0, +) - gap)
            sheet.nodes.append(Node(id: "lane|" + lane.id, kind: lane.kind, title: lane.title, detail: lane.detail, badge: lane.badge, badgeTone: lane.badgeTone,
                                    tone: lane.kind == "app" ? "grey" : "ink", x: agentX, y: y, width: agentWidth, height: height))
            if !lane.trace.isEmpty {
                // The reporter's dotted line, along the left edge up to the service.
                sheet.edges.append(Edge(id: "trace|" + lane.id, kind: "trace", tone: lane.trace,
                                        points: [agentX, y + 24, 18, y + 24, 18, 45, agentX, 45]))
            }
            var top = y
            for (index, link) in lane.links.enumerated() {
                let mid = top + box / 2
                let id = lane.id + "|" + String(index)
                let tone = link.kind == "tool" ? "teal" : "blue"
                let direct = link.state == "direct" || link.state == "pointed"
                sheet.nodes.append(Node(id: "proxy|" + id, kind: link.kind == "tool" ? "mcpProxy" : "engineProxy", title: link.proxyTitle, detail: link.proxyDetail,
                                        port: link.proxyPort, badge: link.proxyBadge, badgeTone: link.proxyBadgeTone,
                                        tone: link.state == "direct" ? "amber" : tone, state: link.state == "direct" ? "ghost" : "on",
                                        x: proxyX, y: top, width: proxyWidth, height: box))
                sheet.nodes.append(Node(id: "server|" + id, kind: link.kind == "tool" ? "tool" : "server", title: link.serverTitle, detail: link.serverDetail,
                                        port: link.serverPort, badge: link.serverBadge, badgeTone: link.serverBadgeTone,
                                        tone: link.kind == "tool" ? "teal" : "violet", x: serverX, y: top, width: serverWidth, height: box))
                if direct {
                    // Round the proxy, under it: Tokenmeter isn't on this line.
                    let low = top + box + 10
                    sheet.edges.append(Edge(id: "direct|" + id, kind: "direct", tone: "amber",
                                            points: [agentX + agentWidth, mid, proxyX - 18, low, proxyX + proxyWidth + 18, low, serverX, mid],
                                            label: link.directLabel, labelX: proxyX + proxyWidth / 2, labelY: low + 17))
                } else {
                    sheet.edges.append(Edge(id: "in|" + id, kind: "pipe", tone: "violet", points: [agentX + agentWidth, mid, proxyX, mid],
                                            tag: link.inTag, tagX: (agentX + agentWidth + proxyX) / 2, tagY: mid - 14))
                    sheet.edges.append(Edge(id: "out|" + id, kind: "pipe", tone: "violet", points: [proxyX + proxyWidth, mid, serverX, mid],
                                            tag: link.outTag, tagX: (proxyX + proxyWidth + serverX) / 2, tagY: mid - 14))
                }
                top += heights[index]
            }
            y += height + gap + 14
        }
        sheet.width = 900
        sheet.height = y
        return sheet
    }
}

// MARK: - The tour

extension SetupMap {
    // The tour's sheet: the agent on the left, the service in the middle, the line to the model above it and
    // the line to the tool server below.
    static func tour(_ inputs: Inputs) -> SetupTour {
        let local = inputs.servers.first { $0.up && split($0.key)?.host == "localhost" }
        let serverPort = local.flatMap { split($0.key)?.port } ?? 8080
        let route = inputs.engineRoutes.first { $0.port == serverPort && LocalHost.isThisMac($0.host) } ?? inputs.engineRoutes.first
        let enginePort = route?.listenPort ?? freeEnginePort(after: serverPort, inputs)
        let shownServerPort = route?.port ?? serverPort
        let engine = local?.engine ?? "llama.cpp, Ollama, oMLX…"
        let urlTools = inputs.tools.filter { $0.kind == "url" }
        let proxiedTool = inputs.tools.first { $0.proxied && $0.proxyPort != nil }
        let toolRoute = proxiedTool.flatMap { tool in inputs.toolRoutes.first { $0.listenPort == tool.proxyPort } } ?? inputs.toolRoutes.first
        let toolPort = toolRoute?.listenPort ?? freeToolPort(inputs)
        let toolTarget = toolRoute?.port ?? urlTools.compactMap { tool -> Int? in
            split(tool.shown.components(separatedBy: "://").last?.components(separatedBy: "/").first ?? "")?.port
        }.first ?? 3000
        let toolName = toolRoute?.name ?? urlTools.first?.name ?? inputs.tools.first?.name ?? "search, browser, git…"
        let service = inputs.servicePort

        let reporterDone = inputs.reporters.contains { $0.state == "installed" || $0.state == "outdated" }
            || inputs.lastEvent.keys.contains { $0.contains("@") }
        let engineDone = !inputs.engineRoutes.isEmpty
        let mcpDone = inputs.tools.contains(where: \.proxied) || !inputs.toolRoutes.isEmpty

        // Step 2's button: a proxy for the first server here that has none.
        let unproxied = inputs.servers.first { server in
            server.up && split(server.key)?.host == "localhost"
                && !inputs.engineRoutes.contains { UsageStore.serverKey(host: $0.host, port: $0.port) == server.key }
        }
        let engineButton: (String, String)
        if let unproxied, let port = split(unproxied.key)?.port {
            engineButton = ("Make the Engine Proxy", "setup-fix:engine|localhost|\(port)")
        } else if inputs.servers.isEmpty {
            engineButton = ("Add a Server", "add-engine")
        } else {
            engineButton = ("", "")
        }
        // Step 3's: the first MCP server that goes straight to its server.
        let direct = inputs.tools.first { !$0.proxied }
        let mcpButton = direct.map { ("Route \($0.name) Through the MCP Proxy", "setup-fix:mcp|\($0.file)|\($0.name)") } ?? ("", "")

        func sheet(_ step: Int) -> SetupSheet {
            typealias Node = SetupSheet.Node
            typealias Edge = SetupSheet.Edge
            var sheet = SetupSheet()
            let agent = (x: 20.0, y: 150.0, w: 215.0, h: 92.0)
            let svc = (x: 345.0, y: 157.0, w: 220.0, h: 82.0)
            let eproxy = (x: 345.0, y: 30.0, w: 220.0, h: 82.0)
            let server = (x: 660.0, y: 30.0, w: 220.0, h: 82.0)
            let mproxy = (x: 345.0, y: 278.0, w: 220.0, h: 82.0)
            let tool = (x: 660.0, y: 278.0, w: 220.0, h: 82.0)
            func state(_ n: Int) -> String { n == step ? "new" : n < step ? "on" : "ghost" }

            // The reporter's dotted line to the service.
            sheet.edges.append(Edge(id: "report", kind: "trace", tone: "blue", points: [agent.x + agent.w, agent.y + 52, svc.x, svc.y + 41],
                                    label: "events file", labelX: agent.x + agent.w + 12, labelY: agent.y + 74, labelAnchor: "start", dim: step > 1))
            if step >= 2 {
                sheet.edges.append(Edge(id: "agent-proxy", kind: "pipe", tone: "violet", points: [agent.x + agent.w, agent.y + 18, eproxy.x, eproxy.y + 50],
                                        tag: "→ 127.0.0.1:\(enginePort)", tagX: (agent.x + agent.w + eproxy.x) / 2, tagY: (agent.y + 18 + eproxy.y + 50) / 2 - 14, dim: step > 2))
                sheet.edges.append(Edge(id: "proxy-server", kind: "pipe", tone: "violet", points: [eproxy.x + eproxy.w, eproxy.y + 41, server.x, server.y + 41],
                                        tag: "→ :\(shownServerPort)", tagX: (eproxy.x + eproxy.w + server.x) / 2, tagY: eproxy.y + 63, dim: step > 2))
                sheet.edges.append(Edge(id: "proxy-trace", kind: "trace", tone: "blue", points: [eproxy.x + 110, eproxy.y + eproxy.h, eproxy.x + 110, svc.y],
                                        label: "model · tokens · timings", labelX: eproxy.x + 118, labelY: (eproxy.y + eproxy.h + svc.y) / 2 + 4,
                                        labelAnchor: "start", dim: step > 2))
            } else {
                sheet.edges.append(Edge(id: "agent-server", kind: "idle", tone: "grey", points: [agent.x + agent.w, agent.y + 18, server.x, server.y + 41]))
            }
            if step >= 3 {
                sheet.edges.append(Edge(id: "agent-mcp", kind: "pipe", tone: "violet", points: [agent.x + agent.w, agent.y + agent.h - 16, mproxy.x, mproxy.y + 32],
                                        tag: "→ 127.0.0.1:\(toolPort)", tagX: (agent.x + agent.w + mproxy.x) / 2, tagY: (agent.y + agent.h - 16 + mproxy.y + 32) / 2 + 22))
                sheet.edges.append(Edge(id: "mcp-tool", kind: "pipe", tone: "violet", points: [mproxy.x + mproxy.w, mproxy.y + 41, tool.x, tool.y + 41],
                                        tag: "→ :\(toolTarget)", tagX: (mproxy.x + mproxy.w + tool.x) / 2, tagY: mproxy.y + 63))
                sheet.edges.append(Edge(id: "mcp-trace", kind: "trace", tone: "blue", points: [mproxy.x + 110, mproxy.y, mproxy.x + 110, svc.y + svc.h],
                                        label: "tool · time · bytes", labelX: mproxy.x + 118, labelY: (mproxy.y + svc.y + svc.h) / 2 + 4, labelAnchor: "start"))
            }
            sheet.nodes.append(Node(id: "agent", kind: "agent", title: "Coding agent", detail: "Claude Code, Codex, oh-my-pi…",
                                    badge: step >= 1 ? "reporter in" : "", badgeTone: "green", tone: "ink", state: step == 1 ? "new" : "on",
                                    x: agent.x, y: agent.y, width: agent.w, height: agent.h))
            sheet.nodes.append(Node(id: "service", kind: "service", title: "Tokenmeter service", detail: "keeps the traces", port: ":\(service)",
                                    tone: "blue", x: svc.x, y: svc.y, width: svc.w, height: svc.h))
            if step >= 2 {
                sheet.nodes.append(Node(id: "engineProxy", kind: "engineProxy", title: "Engine Proxy", detail: "times every request", port: "in :\(enginePort)",
                                        tone: "blue", state: state(2), x: eproxy.x, y: eproxy.y, width: eproxy.w, height: eproxy.h))
                sheet.nodes.append(Node(id: "server", kind: "server", title: local?.engine ?? "Inference server", detail: local.map { _ in "your model server" } ?? engine,
                                        port: "in :\(shownServerPort)", tone: "violet", state: state(2), x: server.x, y: server.y, width: server.w, height: server.h))
            } else {
                sheet.nodes.append(Node(id: "server", kind: "server", title: local?.engine ?? "Inference server", detail: local.map { _ in "your model server" } ?? engine,
                                        port: ":\(shownServerPort)", tone: "violet", state: "dim", x: server.x, y: server.y, width: server.w, height: server.h))
            }
            if step >= 3 {
                sheet.nodes.append(Node(id: "mcpProxy", kind: "mcpProxy", title: "MCP Proxy", detail: "times every tool call", port: "in :\(toolPort)",
                                        tone: "teal", state: state(3), x: mproxy.x, y: mproxy.y, width: mproxy.w, height: mproxy.h))
                sheet.nodes.append(Node(id: "tool", kind: "tool", title: "MCP server", detail: toolName, port: "in :\(toolTarget)",
                                        tone: "teal", state: state(3), x: tool.x, y: tool.y, width: tool.w, height: tool.h))
            } else {
                sheet.nodes.append(Node(id: "mcpProxy", kind: "mcpProxy", title: "MCP Proxy", detail: "step 3", tone: "teal", state: "ghost",
                                        x: mproxy.x, y: mproxy.y, width: mproxy.w, height: mproxy.h))
            }
            if step == 2 {
                sheet.edges.append(Edge(id: "keeps", kind: "note", tone: "grey", points: [], label: "your server keeps its own port",
                                        labelX: server.x + server.w / 2, labelY: server.y + server.h + 22))
            }
            sheet.width = 900
            sheet.height = 380
            return sheet
        }

        let steps = [
            SetupTour.Step(
                id: "reporter", number: 1, name: "Agent reporter",
                bubble: "First, your agent gets a reporter. It's a small hook that writes down what happened: which model, how many tokens, which tools ran and for how long. Your prompts and replies never leave the agent.",
                why: "The agent is the only one who knows a task's whole story: when it started, every model call and every tool in it. A hook inside the agent can tell that story without anyone reading the conversation. It writes events to a file, so there's no port to open on your machine.",
                ports: [.init(what: "Agent → reporter", direction: "", value: "~/.tokenmeter/reports/<agent>.jsonl", note: "a file, no port"),
                        .init(what: "Agent in Docker or a VM", direction: "out", value: ":\(service)", note: "to this machine"),
                        .init(what: "Service", direction: "in", value: ":\(service)", note: "mesh and viewers")],
                keep: ["model", "token counts", "tool names", "start and end times", "session id"],
                never: ["prompts", "replies", "tool arguments", "tool output"],
                button: reporterDone ? "" : "Install the Reporter", action: reporterDone ? "" : "connect-agent",
                note: reporterDone ? "Done: an agent here already reports." : "Already has one? This step ticks itself off.",
                done: reporterDone, mood: "content", sheet: sheet(1)),
            SetupTour.Step(
                id: "engine", number: 2, name: "Engine Proxy",
                bubble: "Now the line to your model server. Point the agent at the Engine Proxy, one port up. It hands every request straight through and reads only the receipt at the bottom: the model, the tokens, how long it took.",
                why: "The server's own figures can't say who asked or how long the agent really waited. In the middle of the line, Tokenmeter times each request as the agent sees it (first token, tokens a second) and names the caller. The bytes go through untouched, and only the usage numbers are read off the reply.",
                ports: [.init(what: "Agent", direction: "out", value: "127.0.0.1:\(enginePort)", note: ""),
                        .init(what: "Engine Proxy", direction: "in", value: ":\(enginePort)", note: "then out to :\(shownServerPort)"),
                        .init(what: "Server", direction: "in", value: ":\(shownServerPort)", note: "keeps its own port"),
                        .init(what: "Docker and VMs", direction: "", value: "", note: "closed until you open it, private addresses only")],
                keep: ["model", "prompt and output tokens", "first token time", "tokens a second", "who called"],
                never: ["prompt text", "reply text", "API keys"],
                button: engineButton.0, action: engineButton.1,
                note: engineDone ? "Done: an Engine Proxy is set up." : "It takes the next free port after your server's.",
                done: engineDone, mood: "content", sheet: sheet(2)),
            SetupTour.Step(
                id: "mcp", number: 3, name: "MCP Proxy",
                bubble: "One step further: your agent's tools. An MCP server gets its own MCP Proxy, the same way. I note which tool ran and how long it took, so I can tell you when the wait was the tool and not the model.",
                why: "A slow task is often a slow tool, not a slow model. With the MCP Proxy between the agent and the tool server, Tokenmeter sees each call's name, wait and size, even from agents with no reporter, and the Doctor can say \u{201C}waiting on the search server\u{201D}. Arguments and results pass through and are never kept.",
                ports: [.init(what: "Agent", direction: "out", value: "127.0.0.1:\(toolPort)", note: ""),
                        .init(what: "MCP Proxy", direction: "in", value: ":9100–9199", note: "then out to the server's address"),
                        .init(what: "MCP server", direction: "in", value: ":\(toolTarget)", note: "its own port"),
                        .init(what: "Local stdio tools", direction: "", value: "tokenmeter mcp-wrap", note: "no port")],
                keep: ["tool name", "wait time", "bytes each way", "failed or not", "client name"],
                never: ["tool arguments", "tool results", "headers", "auth tokens"],
                button: mcpButton.0, action: mcpButton.1,
                note: mcpDone ? "Done: a tool goes through the MCP Proxy." : direct == nil ? "None of your agents names an MCP server yet." : "Your agent's settings are changed for you, with Undo on the Agents page.",
                done: mcpDone, mood: "busy", sheet: sheet(3)),
        ]
        return SetupTour(steps: steps)
    }
}

// MARK: - From the running service or app

extension SetupMap {
    @MainActor static func inputs(machine: String, servicePort: Int, now: Date = Date()) -> Inputs {
        var inputs = Inputs(machine: machine, servicePort: servicePort, now: now.timeIntervalSince1970)
        inputs.reporters = AgentReporter.all.map { reporter in
            let state: String
            switch reporter.state {
            case .installed: state = "installed"
            case .outdated: state = "outdated"
            case .notInstalled: state = "notInstalled"
            case .agentMissing: state = "agentMissing"
            }
            return Inputs.Reporter(id: reporter.id, title: reporter.title, state: state)
        }
        let since = now.timeIntervalSince1970 - span
        for reply in AgentHistoryStore.shared.replies(since: since) where reply.via == nil {
            let key = key(agent: reply.agent, machine: reply.machine ?? "")
            inputs.lastEvent[key] = max(inputs.lastEvent[key] ?? 0, reply.time)
            if reply.kind == nil, !reply.server.isEmpty {
                inputs.calls.append(.init(agent: reply.agent, machine: reply.machine ?? "", server: reply.server, time: reply.time))
            }
        }
        inputs.servers = EngineMonitor.shared.servers.map {
            .init(key: UsageStore.serverKey(host: $0.host, port: $0.port), engine: $0.engine, model: $0.model, up: $0.status == .online)
        }
        let proxies = ProxyStore.shared
        inputs.engineRoutes = proxies.routes.map { .init(listenPort: $0.listenPort, host: $0.host, port: $0.port) }
        inputs.sightings = proxies.sightings.map { .init(listenPort: $0.listenPort, client: $0.client, requests: $0.requests, last: $0.last.timeIntervalSince1970) }
        let tools = MCPProxyStore.shared
        inputs.tools = tools.wired().map { .init(agent: $0.agent, file: $0.file, name: $0.name, kind: $0.kind, shown: $0.shown, proxied: $0.proxied, proxyPort: $0.proxyPort) }
        inputs.toolRoutes = tools.routes.map { route in
            let seen = tools.seen[route.id]
            return .init(listenPort: route.listenPort, name: route.name, host: route.host, port: route.port, calls: seen?.calls ?? 0, last: seen?.last?.timeIntervalSince1970)
        }
        inputs.taken = SystemProcess.listeningPorts() ?? []
        return inputs
    }

    /// The Setup page for this machine, with the tour.
    @MainActor static func current(machine: String, servicePort: Int) -> SetupAnswer {
        let inputs = inputs(machine: machine, servicePort: servicePort)
        var answer = answer(inputs)
        answer.tour = tour(inputs)
        return answer
    }

    /// Does a fix's button: "engine|<host>|<port>" puts an Engine Proxy in front of that server on the next
    /// free port; "mcp|<file>|<server>" puts an MCP server of an agent's settings file behind the MCP Proxy.
    /// Returns what went wrong, or nil.
    @MainActor static func fix(_ id: String) -> String? {
        let parts = id.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3 else { return "That isn't a fix Tokenmeter knows." }
        switch parts[0] {
        case "engine":
            guard let port = Int(parts[2]), (1...65535).contains(port), !parts[1].isEmpty else { return "Which server?" }
            let store = ProxyStore.shared
            let host = parts[1] == "localhost" ? "127.0.0.1" : parts[1]
            if store.routes.contains(where: { UsageStore.serverKey(host: $0.host, port: $0.port) == UsageStore.serverKey(host: host, port: port) }) { return nil }
            let taken = Set(store.routes.map(\.listenPort)).union(MCPProxyStore.shared.routes.map(\.listenPort)).union(SystemProcess.listeningPorts() ?? [])
            guard let free = (port + 1...port + 200).first(where: { (1024...65535).contains($0) && !taken.contains($0) }) else {
                return "No free port was found for an Engine Proxy."
            }
            return store.add(listenPort: free, target: "\(host):\(port)")
        case "mcp":
            return MCPProxyStore.shared.rewire(path: parts[1], server: parts[2], on: true)
        default:
            return "That isn't a fix Tokenmeter knows."
        }
    }
}
