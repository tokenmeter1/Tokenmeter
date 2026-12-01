import Foundation

/// Tokenmeter as an MCP server: coding agents ask it which server is free, why one is slow, what their last
/// session cost in time and energy, and to run the Tuning Lab, and they can tell it when a task starts and ends.
///
/// It answers on the status endpoint at `POST /mcp` (MCP's Streamable HTTP transport, plain JSON answers, no
/// event stream), to programs on this machine only. Agents that start their MCP servers as commands run
/// `tokenmeter mcp`, which passes each message to that endpoint (`MCPBridge`) and answers what it can by itself
/// when Tokenmeter isn't running.
///
/// Kept small on purpose: eight tools with one-line descriptions, and short plain-text answers, because every
/// tool's description is in each prompt the agent sends.
enum MCP {
    static let path = "/mcp"
    /// The newest version first; an older one a client asks for is answered in kind.
    static let protocolVersions = ["2025-06-18", "2025-03-26", "2024-11-05"]
    static let sessionHeader = "mcp-session-id"

    // MARK: Tools

    /// The tools, as `tools/list` gives them.
    static var tools: [[String: Any]] {
        func tool(_ name: String, _ description: String, _ properties: [String: Any] = [:], required: [String] = [],
                  readOnly: Bool = true) -> [String: Any] {
            var schema: [String: Any] = ["type": "object", "properties": properties]
            if !required.isEmpty { schema["required"] = required }
            return ["name": name, "description": description, "inputSchema": schema,
                    "annotations": ["readOnlyHint": readOnly, "openWorldHint": false]]
        }
        let server: [String: Any] = ["type": "string", "description": "Part of a model, engine or host:port name"]
        return [
            tool("servers", "Local inference servers: which are free or busy, model, speed, memory headroom."),
            tool("why_slow", "Why a server is slow: current problems and the slowest recent request diagnosed.",
                 ["server": server]),
            tool("last_session", "The latest coding agent session: model, tool and idle time, tasks, tokens, energy.",
                 ["agent": ["type": "string", "description": "Part of the agent's name"]]),
            tool("task_receipt", "A task's receipt: where the wait and tokens went, turns, retries, tool bytes, energy, alike tasks.",
                 ["agent": ["type": "string", "description": "Part of the agent's name"],
                  "task": ["type": "integer", "description": "Task number in the session, from 1; the last by default"]]),
            tool("tuning_lab", "Tuning Lab: latest results, or start a batch speed test (loads the server for minutes).",
                 ["action": ["type": "string", "enum": ["status", "start", "cancel"]], "server": server,
                  "quick": ["type": "boolean", "description": "Shorter run"],
                  "note": ["type": "string", "description": "What changed since the last run"]],
                 readOnly: false),
            tool("report_task", "Tell Tokenmeter a task started or ended, when no Tokenmeter reporter is installed.",
                 ["event": ["type": "string", "enum": ["start", "end"]], "ok": ["type": "boolean"],
                  "project": ["type": "string", "description": "Working folder"]],
                 required: ["event"], readOnly: false),
            tool("tool_stats", "Tools this week: success, p90, retries, tokens back.",
                 ["tool": ["type": "string", "description": "Part of a tool's name"]]),
            tool("insights", "What Tokenmeter noticed: drifts from normal, targets, spend, forecasts, changes.",
                 ["server": server]),
        ]
    }

    // MARK: The endpoint

    /// Clients by session id: the name an agent gave when it connected, which its task reports are filed under.
    @MainActor private static var clients: [String: String] = [:]

    @MainActor static func register() {
        let endpoint = StatusEndpoint.shared
        endpoint.route("POST", path) { request in respond(to: request) }
        // No event stream: everything is answered in the reply to the post.
        endpoint.route("GET", path) { _ in .text("This MCP server answers POST only.\n", code: 405) }
        endpoint.route("DELETE", path) { request in
            if let id = request.headers[sessionHeader] { clients[id] = nil }
            return LocalResponse(code: 204, type: "text/plain; charset=utf-8")
        }
    }

    /// A page in a browser can post to a local port too; MCP asks servers to refuse other sites' pages.
    static func allowed(origin: String?) -> Bool {
        guard let origin, !origin.isEmpty, origin != "null" else { return true }
        guard let host = URLComponents(string: origin)?.host?.lowercased() else { return false }
        return ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
    }

    @MainActor static func respond(to request: LocalRequest) -> LocalResponse {
        guard request.isLocal else { return .text("Tokenmeter's MCP server answers programs on this machine only.\n", code: 403) }
        guard allowed(origin: request.headers["origin"]) else { return .text("Pages from other sites can't use this.\n", code: 403) }
        guard let message = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] else {
            return reply(error(nil, -32700, "Send one JSON-RPC message as a JSON object."), code: 400)
        }
        let method = message["method"] as? String ?? ""
        var session = request.headers[sessionHeader]
        var headers: [String: String] = [:]
        if method == "initialize" {
            let id = UUID().uuidString
            session = id
            headers["Mcp-Session-Id"] = id
            let info = (message["params"] as? [String: Any])?["clientInfo"] as? [String: Any]
            clients[id] = agentName(info?["name"] as? String)
            if clients.count > 200 { clients = [id: clients[id] ?? agentName(nil)] }
        }
        let agent = session.flatMap { clients[$0] } ?? agentName(request.headers[MCPBridge.agentHeader])
        guard let answer = handle(message, agent: agent, session: session ?? "") else {
            // A notification or a reply to us: nothing to answer.
            return LocalResponse(code: 202, type: "text/plain; charset=utf-8")
        }
        var response = reply(answer)
        response.headers = headers
        return response
    }

    private static func reply(_ object: [String: Any], code: Int = 200) -> LocalResponse {
        LocalResponse(code: code, body: (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data())
    }

    // MARK: Messages

    /// The answer to one JSON-RPC message; nil for a notification.
    @MainActor static func handle(_ message: [String: Any], agent: String, session: String) -> [String: Any]? {
        common(message) ?? message["id"].map { id in
            guard message["method"] as? String == "tools/call" else { return error(id, -32601, "Unknown method.") }
            let params = message["params"] as? [String: Any] ?? [:]
            let name = params["name"] as? String ?? ""
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            guard let (text, failed) = call(name, arguments, agent: agent, session: session) else {
                return error(id, -32602, "No tool is called \(name).")
            }
            return result(id, ["content": [["type": "text", "text": text]], "isError": failed])
        }
    }

    /// What is answered the same with or without the running app: the handshake, pings and the tool list. nil for
    /// a tool call, and for a message that needs no answer, which `handle` tells apart by its id.
    static func common(_ message: [String: Any]) -> [String: Any]? {
        guard let id = message["id"], message["method"] != nil else { return nil }
        switch message["method"] as? String ?? "" {
        case "initialize":
            let asked = (message["params"] as? [String: Any])?["protocolVersion"] as? String ?? ""
            return result(id, [
                "protocolVersion": protocolVersions.contains(asked) ? asked : protocolVersions[0],
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "tokenmeter", "title": "Tokenmeter", "version": StatusReport.releaseVersion],
                "instructions": "Ask Tokenmeter about the local inference servers before choosing one or when replies are slow.",
            ])
        case "ping": return result(id, [:])
        case "tools/list": return result(id, ["tools": tools])
        case "tools/call": return nil
        default: return error(id, -32601, "Unknown method.")
        }
    }

    static func result(_ id: Any, _ result: [String: Any]) -> [String: Any] { ["jsonrpc": "2.0", "id": id, "result": result] }

    static func error(_ id: Any?, _ code: Int, _ text: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id ?? NSNull(), "error": ["code": code, "message": text]]
    }

    /// The agent name task reports are filed under: the client's own name, cut to letters, digits and dashes.
    static func agentName(_ name: String?) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-_.")
        let cleaned = String((name ?? "").lowercased().map { allowed.contains($0) ? $0 : "-" }.prefix(40))
            .trimmingCharacters(in: CharacterSet(charactersIn: "-_."))
        return cleaned.isEmpty ? "mcp-client" : cleaned
    }

    // MARK: Calls

    /// The answer to a tool, and whether it is a problem rather than an answer; nil for a tool that isn't there.
    @MainActor static func call(_ name: String, _ arguments: [String: Any], agent: String, session: String,
                                now: Date = Date()) -> (String, Bool)? {
        let server = (arguments["server"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        switch name {
        case "servers":
            let others = FleetStore.shared.peers.filter(\.isOnline).compactMap(\.report)
            return (serversText(here: StatusReport.current(history: false), others: others), false)
        case "why_slow":
            let findings = PlacedFinding.all.filter { server.isEmpty || matches(server, $0.finding.subject ?? "") || $0.finding.subject == nil }
            let slow = DigDeeperSource.slowest(machine: "here", days: 1)
                .filter { $0.slow && (server.isEmpty || matches(server, $0.model + " " + $0.server)) }
                .max { ($0.extra ?? 0) < ($1.extra ?? 0) }
            let report = slow.flatMap { DigDeeperSource.report(machine: "here", id: $0.id) }
            return (slowText(findings: findings, report: report, now: now), false)
        case "last_session":
            let wanted = (arguments["agent"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            let list = XRaySource.list(.all, days: 2)
            // The list is by when each started; the last session is the one that was active last.
            guard let session = list.sessions.filter({ wanted.isEmpty || matches(wanted, $0.name) }).max(by: { $0.end < $1.end }),
                  let story = XRaySource.story(.all, id: session.id) else {
                return (wanted.isEmpty ? "No session in the last two days." : "No session of \(wanted) in the last two days.", false)
            }
            return (sessionText(story, now: now), false)
        case "task_receipt":
            let wanted = (arguments["agent"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            let list = XRaySource.list(.all, days: 2)
            // The list is by when each started; the last session is the one that was active last.
            guard let session = list.sessions.filter({ wanted.isEmpty || matches(wanted, $0.name) }).max(by: { $0.end < $1.end }),
                  let story = XRaySource.story(.all, id: session.id), !story.tasks.isEmpty else {
                return (wanted.isEmpty ? "No task in the last two days." : "No task of \(wanted) in the last two days.", false)
            }
            let number = (arguments["task"] as? Int) ?? (arguments["task"] as? Double).map { Int($0) } ?? story.tasks.count
            guard (1...story.tasks.count).contains(number) else {
                return ("That session has tasks 1 to \(story.tasks.count).", true)
            }
            let task = story.tasks[number - 1]
            let similar = TaskCompareSource.similar(.all, session: story.session.id, task: task.id, days: 7)
            return (receiptText(story, task: number, similar: similar, now: now), false)
        case "tuning_lab":
            return lab(action: arguments["action"] as? String ?? "status", server: server, quick: arguments["quick"] as? Bool ?? false,
                       note: arguments["note"] as? String ?? "", now: now)
        case "report_task":
            return reportTask(arguments, agent: agent, session: session, now: now)
        case "tool_stats":
            let wanted = (arguments["tool"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            return (toolStatsText(ToolStatsSource.answer(.all, days: 7, now: now), tool: wanted), false)
        case "insights":
            let report = InsightsReport.current(now: now)
            let changes = InsightStore.shared.changes.filter { now.timeIntervalSince($0.time) <= 86_400 }
            // Targets with their budgets follow, when any are set.
            let targets = TargetStore.shared.targets.isEmpty ? "" : "\n\nTargets:\n" + targetsText(server: server)
            // Then what each key spent and would cost today, when anything was used.
            let spend = SpendAnswer(span: 24, by: "key", now: now)
            let keys = spend.rows.isEmpty || !server.isEmpty ? "" : "\n\nSpend by key, last 24 hours:\n" + spendText(spend)
            return (insightsText(report, changes: changes, server: server, now: now) + targets + keys, false)
        default:
            return nil
        }
    }

    /// The cost ledger's keys for an agent: Spent (reported) and Would Cost (calculated) apart, the top 8.
    static func spendText(_ spend: SpendAnswer) -> String {
        spend.rows.prefix(8).map { row in
            var line = "- \(row.name)\(row.key.map { $0 == row.name ? "" : " (\($0))" } ?? ""): \(row.requests) requests"
            if let spent = row.spent { line += ", spent \(dollars(spent)) (reported)" }
            if let would = row.wouldCost { line += ", would cost \(dollars(would)) in the cloud (calculated)" }
            if !row.with.isEmpty { line += " on " + row.with.prefix(3).joined(separator: ", ") }
            return line
        }.joined(separator: "\n")
    }

    /// The targets here and how each stands, for an agent.
    @MainActor static func targetsText(server: String) -> String {
        let store = TargetStore.shared
        let list = store.targets.filter { server.isEmpty || matches(server, ($0.model ?? "") + " " + $0.server) }
        guard !list.isEmpty else {
            return server.isEmpty ? "No targets are set on this machine. Set one with `tokenmeter targets add` or in Insights › Targets."
                : "No target on this machine matches \(server)."
        }
        return list.map { target in
            let status = store.statuses[target.id]
            var line = "- \(target.sentence) (\(target.scope)): " + (status?.text(target) ?? "not judged yet.")
            if let status, let burn = status.burn1h { line += " Burn 1h \(TargetSpell.burn(burn)), 6h \(TargetSpell.burn(status.burn6h))." }
            return line
        }.joined(separator: "\n")
    }

    /// Writes a task's start or end to the agent reports folder, as a reporter would (format 2). Works without
    /// the app running; it reads the line when it next looks.
    static func reportTask(_ arguments: [String: Any], agent: String, session: String, now: Date = Date(),
                           folder: URL = AgentReportStore.folder) -> (String, Bool) {
        guard let event = arguments["event"] as? String, ["start", "end"].contains(event) else {
            return ("Send event \"start\" or \"end\".", true)
        }
        var line: [String: Any] = ["v": 2, "event": event == "start" ? "task_start" : "task_end", "agent": agent,
                                   "session": session.isEmpty ? "mcp" : session, "time": Int(now.timeIntervalSince1970 * 1000)]
        if let project = arguments["project"] as? String, !project.isEmpty { line["project"] = String(project.prefix(300)) }
        if event == "end", let ok = arguments["ok"] as? Bool { line["ok"] = ok }
        guard var data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys, .withoutEscapingSlashes]) else { return ("Couldn't write the report.", true) }
        data.append(0x0A)
        let file = folder.appendingPathComponent("mcp-\(agent).jsonl")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: file.path) { _ = FileManager.default.createFile(atPath: file.path, contents: nil) }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            _ = try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } catch {
            return ("Couldn't write to \(folder.path): \(error.localizedDescription)", true)
        }
        return (event == "start" ? "Task start noted." : "Task end noted.", false)
    }

    @MainActor private static func lab(action: String, server: String, quick: Bool, note: String, now: Date) -> (String, Bool) {
        let lab = TuningLab.shared
        switch action {
        case "start":
            let choices = lab.choices
            let picked = server.isEmpty ? choices : choices.filter { matches(server, "\($0.model) \($0.engine) \($0.host):\($0.port)") }
            guard picked.count == 1, let choice = picked.first else {
                let names = choices.map { "\($0.model) (\($0.engine), \($0.host):\($0.port))" }
                if names.isEmpty { return ("No server is up to test.", true) }
                return ((picked.isEmpty ? "No server up matches \"\(server)\"." : "Name one server.") + " Up: " + names.joined(separator: "; ") + ".", true)
            }
            if let problem = lab.start(server: choice.placeKey, basis: "synthetic", mode: quick ? "quick" : "full", note: note) {
                return (problem, true)
            }
            let steps = lab.progress?.total ?? 0
            return ("Started a \(quick ? "quick" : "full") run on \(choice.model) (\(choice.engine)): \(steps) requests. It loads the server until it ends; ask tuning_lab status for the results.", false)
        case "cancel":
            guard lab.progress != nil else { return ("No run is going.", false) }
            lab.cancel()
            return ("Run stopped.", false)
        default:
            let runs = lab.runs(.all).filter { server.isEmpty || matches(server, "\($0.model) \($0.engine) \($0.server)") }
            var profiles: [LabProfile] = []
            if let latest = runs.first, latest.machine == nil {
                profiles = LabProfiles.pick(lab.earlier(latest.server), share: LabProfiles.storedShare, now: nil)
            }
            return (labText(progress: lab.progress, problem: lab.problem, runs: runs, profiles: profiles, now: now), false)
        }
    }

    /// Whether every word asked for is somewhere in the name, ignoring case.
    static func matches(_ asked: String, _ name: String) -> Bool {
        let name = name.lowercased()
        return asked.lowercased().split(separator: " ").allSatisfy { name.contains($0) }
    }

    // MARK: Answers in words

    // Not optimized: Swift 6.4.3 for Windows crashes optimizing it (an assertion in SimplifyCFG, "Erasing block
    // argument that has uses!"). It makes one short text for the MCP tool, so speed doesn't matter here.
    @_optimize(none)
    static func serversText(here: StatusReport, others: [StatusReport]) -> String {
        var lines: [String] = []
        var free: [String] = []
        for report in [here] + others {
            let system = report.system
            var machine = "\(report.host): "
            var parts: [String] = []
            if system.memoryTotalGB > 0 {
                parts.append(String(format: "%.0f of %.0f GB memory free", system.memoryAvailableGB, system.memoryTotalGB))
            }
            if system.memoryPressure >= 2 { parts.append(system.memoryPressure >= 4 ? "memory pressure critical" : "memory pressure elevated") }
            if let gpu = system.gpuPercent { parts.append(String(format: "GPU %.0f%%", gpu)) }
            if let watts = system.powerWatts { parts.append(String(format: "%.0f W", watts)) }
            machine += parts.isEmpty ? "no machine figures" : parts.joined(separator: ", ")
            lines.append(machine)
            if report.servers.isEmpty { lines.append("  no servers found") }
            for server in report.servers {
                let name = "\(server.model.isEmpty ? "(no model)" : server.model) · \(server.engine) · \(server.host):\(server.port)"
                var state: String
                var details: [String] = []
                if server.isUp {
                    let active = server.activeRequests ?? 0, waiting = server.deferredRequests ?? 0
                    let busy = active > 0 || waiting > 0 || (server.activeRequests == nil && (server.generationTPS ?? 0) > 0.5)
                    state = busy ? "busy" : "free"
                    if active > 0 { details.append("\(active) running" + (server.slots.map { " of \($0) slots" } ?? "")) }
                    if waiting > 0 { details.append("\(waiting) waiting") }
                    if let speed = server.generationTPS, speed > 0.5 { details.append(String(format: "%.0f tok/s now", speed)) }
                    if let average = server.averageGenerationTPS, average > 0 { details.append(String(format: "usually %.0f tok/s", average)) }
                    if let context = server.usableContext ?? server.contextTokens { details.append("context \(compactTokens(context))") }
                    if let used = server.memoryUsedGB { details.append(String(format: "%.1f GB", used)) }
                    if !busy, !server.model.isEmpty { free.append("\(server.model) at \(server.host):\(server.port)") }
                } else {
                    state = server.status
                    if let failure = server.failure { details.append(failure) }
                }
                if let warning = server.warning { details.append(warning) }
                lines.append("  \(name): \(state)" + (details.isEmpty ? "" : " (" + details.joined(separator: ", ") + ")"))
            }
        }
        lines.append(free.isEmpty ? "Free now: none." : "Free now: " + free.joined(separator: "; ") + ".")
        return lines.joined(separator: "\n")
    }

    /// Open findings with their evidence in one line each, forecasts as ranges, and the last day's changes.
    static func insightsText(_ report: InsightsReport, changes: [Change], server: String, now: Date) -> String {
        func about(_ text: String) -> Bool { server.isEmpty || matches(server, text) }
        var lines: [String] = []
        let open = report.open.filter { about($0.subject) }
        if open.isEmpty {
            lines.append("Nothing needs attention: every model with enough history is within its normal.")
        } else {
            lines.append("Needs attention:")
            for insight in open {
                var line = "- \(insight.title) · \(insight.subject) · since \(ChangeWatch.clock(insight.opened)). \(insight.summary)"
                if let factor = insight.evidence.inferred.first { line += " Likely factor (a judgment): \(factor.value)." }
                lines.append(line)
            }
        }
        let forecasts = (report.forecasts?.forecasts ?? []).filter { about($0.subject) }
        if !forecasts.isEmpty {
            lines.append("Forecasts (predictions, not facts):")
            for forecast in forecasts { lines.append("- \(forecast.title) · \(forecast.subject). \(forecast.summary)") }
        }
        let recent = changes.filter { about($0.subject) }.suffix(8)
        if !recent.isEmpty {
            lines.append("Changes, last day:")
            for change in recent.reversed() { lines.append("- \(ChangeWatch.clock(change.time)) \(change.title) · \(change.subject). \(change.detail)") }
        }
        if !report.learning.isEmpty {
            lines.append("Still learning their normal: " + report.learning.map(\.model).joined(separator: ", ") + ".")
        }
        return lines.joined(separator: "\n")
    }

    static func slowText(findings: [PlacedFinding], report: DigDeeper.Report?, now: Date) -> String {
        var lines: [String] = []
        if findings.isEmpty {
            lines.append("No problems found now.")
        } else {
            lines.append("Now:")
            for placed in findings.prefix(5) {
                let level = ["", "note", "slowing", "serious"][min(3, max(0, placed.finding.severity))]
                lines.append("- [\(level)] \(placed.sentence). \(placed.finding.evidence) Try: \(placed.finding.fix)")
            }
        }
        guard let report else {
            lines.append("No request in the last day took much longer than usual.")
            return lines.joined(separator: "\n")
        }
        lines.append("Slowest request lately (\(ago(report.time, now: now)), \(report.model) on \(report.server)): \(report.headline)")
        for cause in report.causes.prefix(3) {
            lines.append("- \(cause.title): \(DigDeeper.duration(cause.seconds)) [\(cause.evidence.label)]. \(cause.detail)")
        }
        if let unexplained = report.unexplained, unexplained >= 0.1 {
            lines.append("- Unexplained: \(DigDeeper.duration(unexplained)).")
        }
        if !report.ruledOut.isEmpty {
            lines.append("Ruled out: " + report.ruledOut.prefix(4).map(\.title).joined(separator: "; ") + ".")
        }
        return lines.joined(separator: "\n")
    }

    static func sessionText(_ story: XRay.Story, now: Date) -> String {
        let session = story.session
        var head = "\(session.name)" + (session.project.map { " in \($0)" } ?? "")
        head += ", \(ago(session.end, now: now)), \(DigDeeper.duration(session.end.timeIntervalSince(session.start))) long"
        head += ", \(session.models.joined(separator: ", "))"
        var lines = [head]
        let total = session.modelSeconds + session.toolSeconds + session.idleSeconds + session.otherSeconds
        func part(_ title: String, _ seconds: Double) -> String? {
            guard seconds >= 0.5 else { return nil }
            return "\(title) \(DigDeeper.duration(seconds))" + (total > 0 ? String(format: " (%.0f%%)", seconds / total * 100) : "")
        }
        let parts = [part("model", session.modelSeconds), part("tools", session.toolSeconds), part("waiting for you", session.idleSeconds),
                     part("unclear", session.otherSeconds)].compactMap { $0 }
        if !parts.isEmpty { lines.append("Time: " + parts.joined(separator: ", ") + (session.toolsMeasured || session.toolSeconds < 0.5 ? "" : " (tool time inferred)")) }
        func count(_ number: Int, _ word: String) -> String { "\(number) \(word)\(number == 1 ? "" : "s")" }
        var counts = count(session.calls, "request") + ", " + count(session.tasks, "task")
        if session.knowsStops || session.tasksReported { counts += " (\(session.finishedTasks) finished)" }
        counts += ", \(compactTokens(session.prompt)) read (\(compactTokens(session.cached)) cached), \(compactTokens(session.output)) written"
        counts += ", context peaked at \(compactTokens(session.peakContext))"
        lines.append(counts)
        if let energy = session.energyWh {
            lines.append(String(format: "Energy: %.1f Wh above idle", energy) + (story.machine.map { " on \($0)" } ?? ""))
        }
        let events = [(session.compactions, "compaction", "compactions"), (session.retries, "retry", "retries"),
                      (session.errors, "error", "errors"), (session.switches, "model switch", "model switches")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.0 == 1 ? $0.1 : $0.2)" }
        if !events.isEmpty { lines.append(events.joined(separator: ", ")) }
        if !story.toolTotals.isEmpty {
            lines.append("Tools: " + story.toolTotals.prefix(4).map { "\($0.name) \($0.runs)× \(DigDeeper.duration($0.seconds))" }.joined(separator: ", "))
        }
        if let task = story.tasks.last {
            var text = "Last task: \(DigDeeper.duration(task.seconds)), " + count(task.calls, "request") + ", model \(DigDeeper.duration(task.modelSeconds))"
            if task.toolSeconds >= 0.5 { text += ", tools \(DigDeeper.duration(task.toolSeconds))" }
            if let energy = task.energyWh { text += String(format: ", %.2f Wh", energy) }
            if let finished = task.finished { text += finished ? ", finished" : ", not finished" }
            lines.append(text)
        }
        return lines.joined(separator: "\n")
    }

    /// A task's receipt in words: the sentence of where the wait went, the receipt's lines with how each is known, and
    /// how alike tasks went, model by model.
    static func receiptText(_ story: XRay.Story, task number: Int, similar: TaskCompare.Similar?, now: Date) -> String {
        let task = story.tasks[number - 1]
        var head = "\(story.session.name)" + (story.session.project.map { " in \(($0 as NSString).lastPathComponent)" } ?? "")
        head += ", task \(number) of \(story.tasks.count), \(ago(task.end, now: now)), \(DigDeeper.duration(task.seconds))"
        if let finished = task.finished { head += finished ? ", finished" : ", not finished" }
        var lines = [head]
        if let breakdown = task.breakdown { lines.append(breakdown.sentence) }
        for line in task.receipt?.lines ?? [] {
            lines.append("\(line.label): \(line.text)" + (line.evidence.isEmpty ? "" : " [\(line.evidence.joined(separator: ", "))]"))
        }
        if let flow = task.tokens {
            let bands = flow.all.map { "\($0.label.lowercased()) \(XRay.kTokens($0.tokens))" + ($0.estimated ? " (estimated)" : "") }
            lines.append("Where the tokens went: \(flow.sentence) [\(bands.joined(separator: ", "))]")
        }
        if let similar, !similar.tasks.isEmpty {
            let finished = similar.tasks.filter { $0.finished != false }
            var byModel: [(String, [TaskCompare.Summary])] = Dictionary(grouping: finished, by: \.model).map { ($0.key, $0.value) }
            byModel.sort { $0.1.count != $1.1.count ? $0.1.count > $1.1.count : $0.0 < $1.0 }
            let parts = byModel.prefix(3).map { model, tasks -> String in
                let wait = TaskCompare.median(tasks.map(\.seconds)).map(DigDeeper.duration) ?? "?"
                let turns = TaskCompare.median(tasks.map { Double($0.turns) }).map { String(format: "%.0f", $0) } ?? "?"
                return "\(model.isEmpty ? "unknown model" : model): \(tasks.count) took \(wait) and \(turns) turns (medians)"
            }
            var text = "Alike tasks of the last week (\(similar.alike)): "
            text += parts.isEmpty ? "\(similar.tasks.count), none finished" : parts.joined(separator: "; ")
            lines.append(text + ".")
        } else {
            lines.append("No alike task in the last week to compare with.")
        }
        return lines.joined(separator: "\n")
    }

    static func toolStatsText(_ answer: ToolStats.Answer, tool wanted: String) -> String {
        let window = answer.days == 1 ? "the last day" : "the last \(answer.days.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(answer.days)) : String(answer.days)) days"
        let tools = answer.tools.filter { wanted.isEmpty || matches(wanted, $0.name + " " + ($0.server ?? "")) }
        guard !tools.isEmpty else {
            return wanted.isEmpty ? "No tool calls reported in \(window)." : "No calls of a tool like \(wanted) in \(window)."
        }
        var lines = ["\(answer.calls) tool calls in \(answer.tasks) tasks in \(window), the most time first:"]
        for tool in tools.prefix(wanted.isEmpty ? 8 : 3) {
            var line = "\(tool.name)" + (tool.server.map { " (\($0))" } ?? "") + ": \(tool.calls)×, "
            line += "\(Int((tool.success * 100).rounded()))% worked, median \(DigDeeper.duration(tool.median)), p90 \(DigDeeper.duration(tool.p90))"
            line += ", \(DigDeeper.duration(tool.critical)) on the critical path"
            if tool.retries > 0 { line += ", \(tool.retries) retried after failing" }
            if let back = tool.tokensBack { line += ", ~\(back) tokens back a call" }
            if let later = tool.rereadTokens, later > 0 { line += " (~\(later) in later prompts)" }
            if let before = tool.before, before.calls >= 5, before.p90 > 0 {
                let change = tool.p90 / before.p90
                if change >= 1.5 || change <= 0.67 { line += ", p90 was \(DigDeeper.duration(before.p90)) before" }
            }
            lines.append(line + ".")
        }
        if answer.links != "exact" && answer.links != "none" {
            lines.append("Tokens back are shared out by time where the agent's reporter sent no call ids.")
        }
        return lines.joined(separator: "\n")
    }

    static func labText(progress: TuningLab.Progress?, problem: String?, runs: [LabRun], profiles: [LabProfile], now: Date) -> String {
        var lines: [String] = []
        if let progress {
            lines.append("Running: \(progress.mode) run on \(progress.model) (\(progress.engine)), \(progress.step), \(progress.done) of \(progress.total) done.")
        } else if let problem {
            lines.append("Last run stopped: \(problem)")
        }
        guard let run = runs.first else {
            lines.append("No Tuning Lab runs yet.")
            return lines.joined(separator: "\n")
        }
        var head = "Latest run: \(run.model) (\(run.engine)) on \(run.machine ?? run.server), \(ago(run.finished, now: now)), \(run.mode)"
        if let note = run.note, !note.isEmpty { head += ", note: \(note)" }
        lines.append(head)
        if !run.noisy.isEmpty { lines.append("May be off: " + run.noisy.joined(separator: "; ")) }
        for result in run.results {
            let figures = result.figures.filter { $0.key != "watts" }.map { figure -> String in
                let value = figure.unit == "tok/s" || figure.unit == "J" || figure.unit == "%" ? String(format: "%.0f", figure.median) : String(format: "%.2f", figure.median)
                return "\(figure.title.lowercased()) \(value) \(figure.unit)"
            }
            lines.append("- \(result.title): " + (figures.isEmpty ? (result.problem ?? "no figures") : figures.joined(separator: ", ")))
        }
        if let changes = run.changes, !changes.isEmpty { lines.append("Changed since the run before: " + changes.map(\.sentence).joined(separator: "; ")) }
        for profile in profiles {
            var text = "\(profile.title): run of \(ago(profile.started, now: now))"
            if let recipe = profile.recipe, !recipe.isEmpty { text += "; to get back: " + recipe.map(\.sentence).joined(separator: "; ") }
            lines.append(text)
        }
        return lines.joined(separator: "\n")
    }

    /// "4 min ago", "2 h ago", "3 days ago".
    static func ago(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 90 { return "just now" }
        if seconds < 5400 { return "\(Int((seconds / 60).rounded())) min ago" }
        if seconds < 172_800 { return "\(Int((seconds / 3600).rounded())) h ago" }
        return "\(Int((seconds / 86_400).rounded())) days ago"
    }
}

extension LocalRequest {
    /// Set by the local server on every request to "local" or "remote", by where the connection came from; any
    /// value a client sends is replaced.
    static let peerHeader = "x-tokenmeter-peer"

    /// Whether the request came from this machine.
    var isLocal: Bool { headers[Self.peerHeader] == "local" }

    /// Headers a proxy on this machine adds when it passes on another machine's request, such as `tailscale serve`
    /// putting the web dashboard on HTTPS: such a request is answered as the other machine's, not this one's.
    static let forwardedHeaders = ["x-forwarded-for", "forwarded", "x-real-ip", "tailscale-user-login", "tailscale-headers-info"]

    /// The peer header's value for a connection: "local" from this machine unless a proxy passed it on, else "remote".
    /// `headers` are the request's, with lowercased names.
    static func peer(loopback: Bool, headers: [String: String]) -> String {
        loopback && !forwardedHeaders.contains(where: { headers[$0] != nil }) ? "local" : "remote"
    }
}
