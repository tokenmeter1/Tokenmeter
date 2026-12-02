import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What coding agents are doing now, as it happens: the tool calls and model requests running this moment, and
/// the latest ones that ended, a tool call shown from the moment its agent's reporter (or the MCP Proxy in front
/// of its server) saw it asked, not only once it is filed. Kept in memory only, from the reports as they come in;
/// Sessions keeps the history. `GET /agents/live` serves it to the Agents Live card on the Monitor.
enum AgentLive {
    /// One tool call, model request or task, running or ended.
    struct Item: Codable, Equatable {
        /// "tool", "step" (a model request) or "task".
        var kind: String
        var agent: String
        var session: String
        /// The folder the agent works in, by its last part.
        var project: String? = nil
        /// The tool's name (its own name at its MCP server), the model, or "Task".
        var name: String
        /// A tool's MCP server, or a request's server ("localhost:8080").
        var server: String? = nil
        var start: Date
        var end: Date? = nil
        /// While running: seconds so far; ended: how long it took.
        var seconds: Double = 0
        var ok: Bool? = nil
        /// Who saw it: "reporter" (the agent's own) or "mcp-proxy".
        var via: String = "reporter"
        var subagent: Bool? = nil
        /// Running longer than this tool usually takes: its p90 with 10 calls or more this week, else 30 s.
        var late: Bool? = nil
        /// The time `late` is measured against, and what it is ("p90 of 24 calls" or "30 s"); the tool's median.
        var lateAfter: Double? = nil
        var lateBasis: String? = nil
        var usual: Double? = nil
        /// A model request: how many tool calls it asked for, and its wait for the first token.
        var asked: Int? = nil
        var firstToken: Double? = nil
        /// Its task on the Sessions page, where its trace opens: the session by its key, and the time of the call
        /// (the task number is the one holding it, 0 here).
        var link: DoctorFinding.TaskLink? = nil
        /// What joins a call's start to its end: the agent, session and call id, or the proxy's route and JSON-RPC id.
        var key: String = ""
        /// Where the agent runs: the container, VM or computer its reports came from, or the member of the mesh
        /// whose Tokenmeter saw it. nil for an agent on this machine.
        var machine: String? = nil
        /// The member of the mesh whose Tokenmeter saw it, by the address this machine knows it under; nil for
        /// this machine's own. Set where the members' answers are merged.
        var member: String? = nil
    }

    /// `GET /agents/live`.
    struct Answer: Codable, Equatable {
        var now: Date
        /// Running now, the longest first.
        var running: [Item]
        /// Ended lately, the newest first.
        var recent: [Item]
    }

    /// Without a week of a tool's calls, a call this long is late.
    static let lateDefault: TimeInterval = 30
    static let lateCalls = 10
}

/// The live ring: the last 200 items that ended and the ones still running. Fed by `AgentReportStore.ingest` and
/// by the MCP Proxy as calls are asked (`MCPProxyStore.asked`).
@MainActor
final class AgentLiveStore {
    static let shared = AgentLiveStore()
    static let kept = 200
    /// A call running this long with no end is taken as lost.
    static let openLimit: TimeInterval = 3600

    private(set) var running: [String: AgentLive.Item] = [:]
    private(set) var recent: [AgentLive.Item] = []

    func started(_ item: AgentLive.Item) {
        guard !item.key.isEmpty else { return }
        // A proxy's start and the reporter's start of one call: keep the one seen first.
        running[item.key] = running[item.key] ?? item
        if running.count > 500, let oldest = running.min(by: { $0.value.start < $1.value.start }) { running[oldest.key] = nil }
    }

    /// An item that ended: its start (if seen) leaves the running set and it joins the ring.
    func ended(_ item: AgentLive.Item, closing keys: [String] = []) {
        var item = item
        for key in [item.key] + keys where !key.isEmpty {
            if let begun = running.removeValue(forKey: key), item.via != begun.via, begun.start < item.start { item.start = begun.start }
        }
        if let end = item.end { item.seconds = max(0, end.timeIntervalSince(item.start)) }
        // The reporter and the MCP Proxy both saw this call: shown once, on the agent's clock (the reporter's), with
        // the proxy's server. The proxy sees less of it (not the agent's own time before and after), so its call
        // sits inside the reporter's; an end whose start went unseen is matched by its end alone.
        if item.kind == "tool", let twin = recent.lastIndex(where: { other in
            guard other.kind == "tool", other.via != item.via, other.name == item.name else { return false }
            let (outer, inner) = other.via == "reporter" ? (other, item) : (item, other)
            let innerEnd = inner.end ?? inner.start, outerEnd = outer.end ?? outer.start
            if outer.start == outerEnd { return abs(innerEnd.timeIntervalSince(outerEnd)) < 2 }
            return inner.start >= outer.start.addingTimeInterval(-1) && innerEnd <= outerEnd.addingTimeInterval(1) && outerEnd.timeIntervalSince(innerEnd) < 10
        }) {
            let other = recent.remove(at: twin)
            var (reporter, proxy) = other.via == "reporter" ? (other, item) : (item, other)
            // A reporter's end without its start: the proxy's start is the nearest known.
            if reporter.start == reporter.end, proxy.start < reporter.start { reporter.start = proxy.start }
            if let end = reporter.end { reporter.seconds = max(0, end.timeIntervalSince(reporter.start)) }
            reporter.server = reporter.server ?? proxy.server
            reporter.via = "reporter+" + proxy.via
            item = reporter
        }
        recent.append(item)
        if recent.count > Self.kept { recent.removeFirst(recent.count - Self.kept) }
    }

    /// One report, as `AgentReportStore` takes it in.
    func note(_ report: AgentReport, now: Date = Date()) {
        let before = (running.count, recent.count, recent.last?.key)
        take(report, now: now)
        // What only the report knows: the project, and of a reply its tools asked for and its first token.
        func fill(_ item: inout AgentLive.Item) {
            if item.project == nil, !report.projectName.isEmpty { item.project = report.projectName }
            if item.machine == nil, !report.machine.isEmpty { item.machine = report.machine }
            if report.event == .reply {
                item.asked = report.toolCalls.isEmpty ? nil : report.toolCalls.count
                item.firstToken = report.ttftMs.map { $0 / 1000 }
            }
        }
        if recent.count != before.1 || recent.last?.key != before.2, var last = recent.popLast() {
            fill(&last)
            recent.append(last)
        }
        if running.count != before.0 {
            for key in running.keys where (running[key]?.project == nil || running[key]?.machine == nil)
                && running[key]?.agent == report.agent && running[key]?.session == report.session {
                fill(&running[key]!)
            }
        }
    }

    private func take(_ report: AgentReport, now: Date) {
        guard now.timeIntervalSince(report.time) < Self.openLimit else { return }
        // The agent's own list of MCP servers, so "mcp__kagi_search_web" splits as kagi_search + web, not kagi.
        let servers = report.tool.isEmpty ? [] : ToolServerStore.shared.lists.filter { $0.agent == report.agent }.flatMap { $0.servers.map(\.name) }
        let session = report.session
        let sub: Bool? = report.subagent ? true : nil
        switch report.event {
        case .toolStart:
            started(AgentLive.Item(kind: "tool", agent: report.agent, session: session, name: Self.toolName(report.tool, servers: servers).name,
                                   server: Self.toolName(report.tool, servers: servers).server, start: report.time, via: "reporter", subagent: sub,
                                   key: Self.callKey(report)))
        case .toolEnd:
            let begun = running[Self.callKey(report)]
            var item = AgentLive.Item(kind: "tool", agent: report.agent, session: session, name: Self.toolName(report.tool, servers: servers).name,
                                      server: Self.toolName(report.tool, servers: servers).server, start: begun?.start ?? report.time, end: report.time,
                                      ok: report.ok ?? true, via: "reporter", subagent: sub, key: Self.callKey(report))
            if begun == nil { item.start = report.time }
            ended(item)
        case .toolCall:
            // The proxy files a call at its end, with how long it took.
            let name = Self.toolName(report.tool, servers: servers)
            let start = report.time.addingTimeInterval(-(report.durationMs ?? 0) / 1000)
            // The agent's reporter, if it has one, ends its own view of the call when its answer reaches the agent.
            let proxyKey = "proxy|\(name.server ?? "")|\(report.rpc)"
            ended(AgentLive.Item(kind: "tool", agent: report.agent, session: session, name: name.name, server: name.server, start: start,
                                 end: report.time, ok: report.ok ?? true, via: report.via, key: proxyKey))
        case .start:
            started(AgentLive.Item(kind: "step", agent: report.agent, session: session, name: report.model, server: report.server,
                                   start: report.time, via: "reporter", subagent: sub, key: Self.stepKey(report)))
        case .reply:
            let start = report.time.addingTimeInterval(-(report.durationMs ?? 0) / 1000)
            ended(AgentLive.Item(kind: "step", agent: report.agent, session: session, name: report.model, server: report.server,
                                 start: running[Self.stepKey(report)]?.start ?? start, end: report.time,
                                 ok: report.error.isEmpty, via: "reporter", subagent: sub, key: Self.stepKey(report)))
        case .taskStart where !report.subagent:
            started(AgentLive.Item(kind: "task", agent: report.agent, session: session, name: "Task", start: report.time,
                                   key: "task|\(report.agent)|\(session)"))
        case .taskEnd where !report.subagent:
            let key = "task|\(report.agent)|\(session)"
            ended(AgentLive.Item(kind: "task", agent: report.agent, session: session, name: "Task", start: running[key]?.start ?? report.time,
                                 end: report.time, ok: report.ok ?? true, key: key))
        default:
            break
        }
    }

    /// What is running and what ended, with each running tool call marked late past its usual time.
    func answer(now: Date = Date(), usual: [String: (p90: Double, median: Double, calls: Int)] = [:]) -> AgentLive.Answer {
        running = running.filter { now.timeIntervalSince($0.value.start) < Self.openLimit }
        // A call the agent's reporter and the MCP Proxy both saw start: shown once, from the reporter's start.
        let reporterTools = running.values.filter { $0.kind == "tool" && $0.via == "reporter" }
        let shown = running.values.filter { item in
            item.kind != "tool" || item.via == "reporter"
                || !reporterTools.contains { $0.name == item.name && item.start >= $0.start.addingTimeInterval(-1) && item.start.timeIntervalSince($0.start) < 5 }
        }
        let live = shown.map { item -> AgentLive.Item in
            var item = item
            item.seconds = max(0, now.timeIntervalSince(item.start))
            if item.kind == "tool" {
                if let known = usual[item.name + "|" + (item.server ?? "")] ?? usual[item.name + "|"], known.calls >= AgentLive.lateCalls, known.p90 > 0 {
                    item.usual = known.median
                    item.lateAfter = known.p90
                    item.lateBasis = "p90 of \(known.calls) calls this week"
                } else {
                    item.lateAfter = AgentLive.lateDefault
                    item.lateBasis = "\(Int(AgentLive.lateDefault)) s"
                }
                item.late = item.seconds > (item.lateAfter ?? .infinity) ? true : nil
            }
            return item
        }
        return AgentLive.Answer(now: now, running: live.map(Self.linked).sorted { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.name < $1.name },
                                recent: recent.reversed().map(Self.linked))
    }

    /// An item of an agent's own session (its reporter's) links to its task on the Sessions page.
    static func linked(_ item: AgentLive.Item) -> AgentLive.Item {
        guard item.via.hasPrefix("reporter"), !item.session.isEmpty else { return item }
        var item = item
        item.link = DoctorFinding.TaskLink(session: "agent|\(item.agent)|\(item.session)", start: item.start, end: item.end ?? item.start, number: 0)
        return item
    }

    /// The tool's own name and its MCP server, from the agent's name for it ("mcp__search__find").
    static func toolName(_ tool: String, servers: [String] = []) -> (name: String, server: String?) {
        if let split = MCPTools.split(tool: tool, servers: servers) { return (split.tool, split.server) }
        return (tool, nil)
    }

    static func callKey(_ report: AgentReport) -> String {
        "call|\(report.agent)|\(report.session)|" + (report.callId.isEmpty ? report.tool : report.callId)
    }

    static func stepKey(_ report: AgentReport) -> String {
        "step|\(report.agent)|\(report.session)|\(report.server)|\(report.model)"
    }
}

/// The live answer with each tool's usual time from this week's tool stats (worked out every ten minutes).
@MainActor
enum AgentLiveSource {
    /// This machine's agents, and with `everywhere` those the other members of the mesh see (`AgentLiveMesh`).
    static func answer(now: Date = Date(), everywhere: Bool = true) -> AgentLive.Answer {
        var usual: [String: (p90: Double, median: Double, calls: Int)] = [:]
        for tool in ToolStatsSource.lately(now: now).tools {
            usual[tool.name + "|" + (tool.server ?? "")] = (tool.p90, tool.median, tool.calls - tool.running)
        }
        let own = AgentLiveStore.shared.answer(now: now, usual: usual)
        return everywhere ? AgentLiveMesh.merged(own, now: now) : own
    }
}

/// The other members' Agents Live, asked for while someone looks at the card here: each answering machine's own
/// items (`GET /agents/live?own=1`, so no machine passes on what it was given), at most every 1.5 seconds and
/// never two asks at once. An answer older than 10 seconds is dropped, so a machine that stops answering leaves
/// the card. Each item is marked with the machine it came from.
@MainActor
enum AgentLiveMesh {
    private static var answers: [String: (host: String, answer: AgentLive.Answer, at: Date)] = [:]
    private static var asked = Date.distantPast
    private static var asking = false

    static func merged(_ own: AgentLive.Answer, now: Date) -> AgentLive.Answer {
        ask(now: now)
        answers = answers.filter { now.timeIntervalSince($0.value.at) < 10 }
        guard !answers.isEmpty else { return own }
        var running = own.running, recent = own.recent
        for (address, peer) in answers.sorted(by: { $0.key < $1.key }) {
            // Its running items have run on since it answered.
            let since = max(0, now.timeIntervalSince(peer.at))
            running += peer.answer.running.map { item in
                var item = item
                item.machine = item.machine ?? peer.host
                item.member = address
                item.seconds += since
                if let after = item.lateAfter, item.kind == "tool" { item.late = item.seconds > after ? true : nil }
                return item
            }
            recent += peer.answer.recent.map { item in
                var item = item
                item.machine = item.machine ?? peer.host
                item.member = address
                return item
            }
        }
        running.sort { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.name < $1.name }
        recent.sort { ($0.end ?? $0.start) > ($1.end ?? $1.start) }
        return AgentLive.Answer(now: own.now, running: running, recent: Array(recent.prefix(AgentLiveStore.kept)))
    }

    private static func ask(now: Date) {
        guard !asking, now.timeIntervalSince(asked) >= 1.5 else { return }
        let peers = FleetStore.shared.peers.filter(\.isOnline).map { (address: $0.address, host: $0.report?.host ?? $0.hostOnly) }
        guard !peers.isEmpty else { answers = [:]; return }
        asking = true
        asked = now
        Task {
            let found = await withTaskGroup(of: (String, String, AgentLive.Answer?).self) { group in
                for peer in peers { group.addTask { (peer.address, peer.host, await fetch(peer.address)) } }
                var found: [(String, String, AgentLive.Answer?)] = []
                for await answer in group { found.append(answer) }
                return found
            }
            let at = Date()
            for (address, host, answer) in found {
                if let answer { answers[address] = (host, answer, at) }
            }
            let listed = Set(peers.map(\.address))
            answers = answers.filter { listed.contains($0.key) }
            asking = false
        }
    }

    private nonisolated static func fetch(_ address: String) async -> AgentLive.Answer? {
        guard let status = FleetStore.url(for: address), var parts = URLComponents(url: status, resolvingAgainstBaseURL: false) else { return nil }
        parts.path = "/agents/live"
        parts.query = "own=1"
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 3
        guard let (data, response) = try? await MeshFetch.data(for: request, peer: address),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? StatusReport.decoder.decode(AgentLive.Answer.self, from: data)
    }
}
