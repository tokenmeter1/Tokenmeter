import Foundation

/// The session X-ray: a run of model requests told as a story. Where the wall-clock time went (the model, tools,
/// waiting for you), how the context grew, where it was compacted, retried or switched model, and what each task
/// (one prompt to the agent's final answer) took in time and energy.
///
/// Sessions are found from the best source there is: a coding agent's own session id (its replies, saved by
/// `AgentHistoryStore`), else the engine's conversation id, else quiet time: a new session starts after a stretch
/// with no requests a few times longer than the usual gap. Every lane says how it is known.
enum XRay {
    /// Stop reasons that mean the model asked for a tool and the agent will call it before asking again.
    static let toolStops: Set<String> = ["tooluse", "tool_use", "tool_calls", "toolcalls", "tool", "function_call"]
    /// Stop reasons that mean the request failed or was cut off.
    static let failedStops: Set<String> = ["error", "aborted", "abort", "cancelled", "canceled"]

    static func isTool(_ stop: String?) -> Bool { stop.map { toolStops.contains($0.lowercased()) } ?? false }
    static func failed(_ call: Call) -> Bool {
        call.error != nil || (call.stop.map { failedStops.contains($0.lowercased()) } ?? false)
    }
    /// A reply that ended the agent's turn: it stopped by itself, not for a tool or an error.
    static func final(_ call: Call) -> Bool { call.stop != nil && !isTool(call.stop) && !failed(call) }

    /// One model request in a session.
    struct Call: Codable, Equatable {
        var start: Date
        var end: Date
        var model: String
        var server: String
        var prompt: Int
        var cached: Int
        var output: Int
        var firstToken: Double?
        var stop: String?
        var error: String?
        /// How its start and end are known: Timed by an agent or the proxy, Measured or Averaged by the engine,
        /// Unknown when only its end is (it is then drawn as an instant).
        var evidence: Evidence
        /// Watt-hours the machine drew above idle while it ran, when that machine's history is here.
        var energyWh: Double?
        /// How its answer streamed, when it went through an Engine Proxy (proxy-observed).
        var stream: StreamBeat?
        /// The longest quiet stretch the agent itself saw between pieces, and when it began, in ms (reporter-confirmed).
        var clientGapMs: Double?
        var clientGapAtMs: Double?
        /// Of the output, the tokens spent thinking, and prompt tokens written into the cache, where said.
        var reasoning: Int? = nil
        var cacheWritten: Int? = nil
        /// Share of drafted tokens the model accepted (speculative decoding), where the engine says.
        var acceptance: Double? = nil
        /// Who told us of it: "reporter" (the agent), "proxy" (the Engine Proxy) or "engine" (the engine's own log).
        var witness: String? = nil
        /// The tool calls it asked for, by the agent's call id, when its reporter said; and whether a subagent sent it.
        var toolCalls: [String]? = nil
        var subagent: Bool? = nil

        var seconds: Double { max(0, end.timeIntervalSince(start)) }
    }

    /// Time between two requests: a tool running ("tool"), you reading or typing ("idle"), or no telling which
    /// ("unknown", when the reply before it didn't say why it stopped).
    struct Gap: Codable, Equatable {
        var start: Date
        var end: Date
        var kind: String
        var seconds: Double { max(0, end.timeIntervalSince(start)) }
    }

    /// Something that happened: "compaction", "retry", "switch" or "error".
    struct Mark: Codable, Equatable {
        var time: Date
        var kind: String
        var detail: String
    }

    /// One prompt to the agent's final answer.
    struct Task: Codable, Equatable, Identifiable {
        var id: Int
        var start: Date
        var end: Date
        var calls: Int
        var modelSeconds: Double
        var toolSeconds: Double
        /// Gaps inside the task whose cause no reply said.
        var otherSeconds: Double
        var prompt: Int
        var output: Int
        var energyWh: Double?
        /// Whether its last reply ended the turn (rather than an error, a tool call or the session's end); nil when
        /// the replies don't say why they stopped.
        var finished: Bool?
        var retries: Int
        /// Where its time went: the sentence, the strip and the evidence (see WaitBreakdown.swift).
        var breakdown: Breakdown? = nil
        /// Turns, retries, tokens, bytes and energy, each with its evidence (see TaskReceipt.swift).
        var receipt: Receipt? = nil
        /// Where its tokens went (see TokenFlow.swift).
        var tokens: TokenFlow? = nil
        /// How long your prompt was, in characters, when the agent's reporter said (never the text).
        var askChars: Int? = nil
        var seconds: Double { max(0, end.timeIntervalSince(start)) }
    }

    struct Session: Codable, Equatable, Identifiable {
        var id: String
        /// "agent" (the agent's own session id), "engine" (the engine's conversation id) or "quiet" (guessed
        /// from quiet time).
        var source: String
        /// The agent, or the client the proxy named, or the engine.
        var name: String
        var project: String?
        var servers: [String]
        var models: [String]
        var start: Date
        var end: Date
        var calls: Int
        var tasks: Int
        var finishedTasks: Int
        /// Whether the replies say why they stopped, which tasks, tool time and finishing are told from.
        var knowsStops: Bool
        var modelSeconds: Double
        var toolSeconds: Double
        var idleSeconds: Double
        var otherSeconds: Double
        var prompt: Int
        var cached: Int
        var output: Int
        /// The largest prompt sent, in tokens: how big the context got.
        var peakContext: Int
        var compactions: Int
        var retries: Int
        var errors: Int
        var switches: Int
        var energyWh: Double?
        /// How the calls' times are known, the weakest among them.
        var evidence: Evidence
        /// Whether the agent reported its tools running (tool time is then measured, not inferred from gaps), and
        /// its tasks starting and ending (format 2 reports).
        var toolsMeasured: Bool = false
        var tasksReported: Bool = false
    }

    /// A tool the agent ran, as it reported.
    struct ToolRun: Codable, Equatable {
        var name: String
        var start: Date
        var end: Date
        var ok: Bool
        /// For a tool of an MCP server: the server, the tool's own name there, and where the server runs.
        var server: String?
        var serverTool: String?
        var place: MCPTools.Place?
        /// Who saw it ("reporter-confirmed", "proxy-observed"), its bytes, and how its time split when proxies
        /// timed it (`ToolCalls`).
        var seenBy: [String]? = nil
        var bytesIn: Int? = nil
        var bytesOut: Int? = nil
        var inServer: Double? = nil
        var onTheWay: Double? = nil
        var beforeServer: Double? = nil
        /// The agent's id for the call and whether a subagent ran it (reporter only): what links it to its step.
        var callId: String? = nil
        var subagent: Bool? = nil
        /// The answer's size the agent's reporter gave, for a call no proxy saw.
        var reportedBytes: Int? = nil
        /// A call that hadn't ended yet (its end is then its start).
        var running: Bool? = nil
        var seconds: Double { max(0, end.timeIntervalSince(start)) }

        /// A joined call as a run: on the agent's clock, the agent's wait when its reporter saw it.
        init(_ call: ToolCalls.Call) {
            name = call.tool
            start = Date(timeIntervalSince1970: call.start)
            end = Date(timeIntervalSince1970: call.end ?? call.start)
            ok = call.ok
            var seen: [String] = []
            if call.reporterConfirmed { seen.append("reporter-confirmed") }
            if call.proxyObserved { seen.append("proxy-observed") }
            seenBy = seen
            bytesIn = call.bytesIn
            bytesOut = call.bytesOut
            inServer = call.inServer
            onTheWay = call.onTheWay
            beforeServer = call.beforeServer
            callId = call.callId
            subagent = call.subagent ? true : nil
            reportedBytes = call.reportedBytes
            running = call.end == nil ? true : nil
        }

        init(name: String, start: Date, end: Date, ok: Bool, server: String? = nil, serverTool: String? = nil, place: MCPTools.Place? = nil) {
            self.name = name
            self.start = start
            self.end = end
            self.ok = ok
            self.server = server
            self.serverTool = serverTool
            self.place = place
        }
    }

    /// What tells a session's tool runs their MCP servers: the lists its agent sent (`ToolServerStore`).
    struct ToolPlaces {
        /// A tool's name to its server and place; nil for a tool of the agent's own.
        var locate: (String) -> MCPTools.Located?
        /// Where the agent's own tools run.
        var agent: MCPTools.Place
    }

    /// One tool's runs in a session, added up.
    struct ToolTotal: Codable, Equatable {
        var name: String
        var runs: Int
        var seconds: Double
        var failed: Int
    }

    struct Story: Codable, Equatable {
        var session: Session
        var calls: [Call]
        var gaps: [Gap]
        var tasks: [Task]
        var marks: [Mark]
        /// The tools the agent reported running, and each tool's total, longest first.
        var tools: [ToolRun] = []
        var toolTotals: [ToolTotal] = []
        /// Tool time by MCP server and the machine it runs on, the longest first, with the agent's own tools as
        /// one row; empty when no tool of an MCP server ran.
        var toolServers: [MCPTools.ServerTotal] = []
        /// Whose watts the energy comes from, or nil when that machine's history isn't here.
        var machine: String?
        /// The machine's idle draw the energy is counted above.
        var idleWatts: Double?
        /// How each lane is known, in words.
        var notes: [String]
    }

    struct List: Codable, Equatable {
        var days: Double
        var sessions: [Session]
        /// What would make the sessions richer, when nothing better than quiet time found them.
        var hint: String?
        /// True while the service is still reading its saved history (just after it started, or while it moves the
        /// history files of an earlier version into its database): the list may be short of sessions meanwhile.
        var reading: Bool?
    }

    // MARK: Finding sessions

    /// A run of calls that belong together, before it is told as a story.
    struct Group {
        var source: String
        var name: String
        var project: String?
        var key: String
        var calls: [Call]
        /// What the agent reported around those calls (format 2): tasks, tools, retries, compactions.
        var events: [SavedReply] = []
        /// Its tool calls, each once, from every witness (`ToolCalls`): the agent's reporter and the MCP Proxy.
        var tools: [ToolCalls.Call] = []

        var id: String {
            "\(source)|\(key)|\(Int(calls.first?.start.timeIntervalSince1970 ?? tools.first?.start ?? Date.distantPast.timeIntervalSince1970))"
        }
        /// When it was last busy: its last request's or tool call's end.
        var lastActive: Double {
            max(calls.map(\.end.timeIntervalSince1970).max() ?? 0, tools.map { $0.end ?? $0.start }.max() ?? 0)
        }
    }

    /// A gap this long inside one agent or engine session starts a new sitting.
    static let sittingBreak: TimeInterval = 3 * 3600

    static func call(_ reply: SavedReply) -> Call {
        let end = Date(timeIntervalSince1970: reply.time)
        let seconds = reply.durationMs.map { $0 / 1000 }
        return Call(start: end.addingTimeInterval(-(seconds ?? 0)), end: end, model: reply.model, server: reply.server,
                    prompt: reply.prompt, cached: reply.cached, output: reply.output, firstToken: reply.ttftMs.map { $0 / 1000 },
                    stop: reply.stop, error: reply.error, evidence: seconds == nil ? .unknown : .timed,
                    clientGapMs: reply.longestGapMs, clientGapAtMs: reply.gapAtMs, reasoning: reply.reasoning,
                    cacheWritten: reply.cacheWritten, witness: "reporter", toolCalls: reply.toolCalls,
                    subagent: reply.subagent)
    }

    static func call(_ row: LoggedRequest) -> Call {
        let trace = row.trace
        let seconds = trace.total.seconds
        return Call(start: row.date.addingTimeInterval(-(seconds ?? 0)), end: row.date, model: row.model, server: row.server,
                    prompt: row.prompt, cached: row.cached, output: row.output, firstToken: row.firstToken,
                    stop: row.finish ?? row.stream?.finish, error: nil, evidence: seconds == nil ? .unknown : trace.total.evidence,
                    stream: row.stream, reasoning: row.reasoning, cacheWritten: row.cacheWritten, acceptance: row.acceptance,
                    witness: row.outsideBy == "proxy" || row.stream != nil ? "proxy" : "engine")
    }

    /// The agent's replies with the Engine Proxy's heartbeat of the same request: the proxy's row that finished
    /// within 5 s of the reply, on the same server, or with the same tokens written, or the same prompt. Each
    /// row goes to one reply at most.
    static func withStreams(_ calls: [Call], rows: [LoggedRequest]) -> [Call] {
        let beats = rows.filter { $0.stream != nil && $0.requests == 1 }.sorted { $0.time < $1.time }
        guard !beats.isEmpty else { return calls }
        var used = Set<Int>()
        var result = calls
        for index in result.indices where result[index].stream == nil {
            let call = result[index], end = call.end.timeIntervalSince1970
            func score(_ row: LoggedRequest) -> Int? {
                guard abs(row.time - end) <= 5 else { return nil }
                if row.server == call.server { return 3 }
                if call.output > 0, row.output == call.output { return 2 }
                if call.prompt > 0, row.prompt > 0,
                   abs(Double(call.prompt - row.prompt)) <= max(16, Double(max(call.prompt, row.prompt)) * 0.05) { return 1 }
                return nil
            }
            var best: (index: Int, score: Int, distance: Double)?
            for (rowIndex, row) in beats.enumerated() where !used.contains(rowIndex) {
                guard let value = score(row) else { continue }
                let distance = abs(row.time - end)
                if best == nil || value > best!.score || (value == best!.score && distance < best!.distance) {
                    best = (rowIndex, value, distance)
                }
            }
            if let best {
                used.insert(best.index)
                result[index].stream = beats[best.index].stream
                if result[index].reasoning == nil { result[index].reasoning = beats[best.index].reasoning }
                if result[index].acceptance == nil { result[index].acceptance = beats[best.index].acceptance }
            }
        }
        return result
    }

    /// The sessions in `replies` and `rows` that were active after `since`. Engine rows that an agent also
    /// reported are told once, from the agent's side.
    ///
    /// With `whole`, what is given was gathered for this already (`XRaySource.span`: a little before `since`, and
    /// every session in it from its sitting's start) and all of it is used.
    static func groups(replies: [SavedReply], rows: [LoggedRequest], since: Date, whole: Bool = false) -> [Group] {
        let start = since.timeIntervalSince1970
        // Look back a little before `since`, so a session that began earlier is told whole.
        let lookback = whole ? -Double.infinity : start - sittingBreak
        let recent = whole ? replies : replies.filter { $0.time >= lookback }
        let rows = whole ? rows : rows.filter { $0.time >= lookback }
        var groups: [Group] = []

        // 1. The agents' own sessions, with what they reported around their requests, and their tool calls put
        // together from every witness. The MCP Proxy's lines are told only through those calls.
        let toolKinds: Set<String> = ["tool_start", "tool_end", "tool_call"]
        let joined = ToolCalls.join(ToolCalls.sightings(recent.filter { toolKinds.contains($0.kind ?? "") }))
        let events = recent.filter { !$0.isReply && $0.via == nil }
        let replies = recent.filter(\.isReply)
        func agentKey(_ reply: SavedReply) -> String {
            reply.agent + "|" + (reply.session ?? ("project:" + (reply.project ?? "")))
        }
        var toolsByAgent: [String: [ToolCalls.Call]] = [:]
        var loose: [String: [ToolCalls.Call]] = [:]
        for call in joined {
            if let session = call.session {
                toolsByAgent[call.agent + "|" + session, default: []].append(call)
            } else if call.reporter == nil {
                loose[call.agent + "|" + (call.mcpSession ?? ""), default: []].append(call)
            }
        }
        var byAgent: [String: [SavedReply]] = [:]
        for reply in replies { byAgent[agentKey(reply), default: []].append(reply) }
        var eventsByAgent: [String: [SavedReply]] = [:]
        for event in events { eventsByAgent[agentKey(event), default: []].append(event) }
        for (key, list) in byAgent {
            let calls = withStreams(list.map(call), rows: rows).sorted { $0.start < $1.start }
            let hasSession = list.first?.session != nil
            let parts = split(calls, after: hasSession ? sittingBreak : quietBreak(calls))
            for (index, part) in parts.enumerated() {
                // An event belongs to the sitting it falls in: from a little before its first request to the next one.
                let from = (part.first?.start.timeIntervalSince1970 ?? 0) - 300
                let to = index + 1 < parts.count ? (parts[index + 1].first?.start.timeIntervalSince1970 ?? .infinity) - 300 : .infinity
                let own = (eventsByAgent[key] ?? []).filter { $0.time >= from && $0.time < to }
                let tools = (toolsByAgent[key] ?? []).filter { $0.start >= from && $0.start < to }
                groups.append(Group(source: "agent", name: list[0].agent, project: list.last?.projectName, key: key, calls: part,
                                    events: own, tools: tools))
            }
        }

        // Engine rows the agents reported: within a few seconds of a reply on the same server. A row of its own
        // request with the same tokens written is the agent's too, whatever its server is called there: the
        // agent may name another machine's server by an address this machine doesn't know it by.
        var replyTimes: [String: [Double]] = [:]
        var outputTimes: [Int: [Double]] = [:]
        for reply in replies {
            replyTimes[reply.server, default: []].append(reply.time)
            if reply.output > 0 { outputTimes[reply.output, default: []].append(reply.time) }
        }
        for key in replyTimes.keys { replyTimes[key]?.sort() }
        for key in outputTimes.keys { outputTimes[key]?.sort() }
        let agentSessions = Set(replies.compactMap { $0.session.map { String($0.prefix(40)) } })
        func near(_ times: [Double]?, _ time: Double, within: Double) -> Bool {
            guard let times else { return false }
            var low = 0, high = times.count
            while low < high {
                let middle = (low + high) / 2
                if times[middle] < time - within { low = middle + 1 } else { high = middle }
            }
            return low < times.count && times[low] <= time + within
        }
        func reported(_ row: LoggedRequest) -> Bool {
            if let session = row.session, agentSessions.contains(session) { return true }
            if near(replyTimes[row.server], row.time, within: 5) { return true }
            return row.requests <= 1 && row.output > 0 && near(outputTimes[row.output], row.time, within: 5)
        }
        let left = rows.filter { !reported($0) }

        // 2. The engine's conversations, 3. quiet time.
        var byEngineSession: [String: [LoggedRequest]] = [:]
        var byQuiet: [String: [LoggedRequest]] = [:]
        for row in left {
            if let session = row.session {
                byEngineSession[row.server + "|" + session, default: []].append(row)
            } else {
                byQuiet[row.server + "|" + (row.client ?? ""), default: []].append(row)
            }
        }
        for (key, list) in byEngineSession {
            let calls = list.map(call).sorted { $0.start < $1.start }
            for part in split(calls, after: sittingBreak) {
                groups.append(Group(source: "engine", name: list[0].client ?? list[0].engine, project: nil, key: key, calls: part))
            }
        }
        for (key, list) in byQuiet {
            let calls = list.map(call).sorted { $0.start < $1.start }
            for part in split(calls, after: quietBreak(calls)) {
                groups.append(Group(source: "quiet", name: list[0].client ?? list[0].engine, project: nil, key: key, calls: part))
            }
        }
        // 4. Tasks an agent reported without reporting its requests (Tokenmeter's MCP tool `report_task`): each
        // event joins the engine or quiet-time session running then (or starting or ending within five minutes),
        // which is then told as that agent's.
        let silent = eventsByAgent.filter { byAgent[$0.key] == nil }
        for key in silent.keys.sorted() {
            for event in silent[key] ?? [] {
                func distance(_ group: Group) -> Double {
                    let from = group.calls.first?.start.timeIntervalSince1970 ?? 0
                    let to = group.calls.map(\.end.timeIntervalSince1970).max() ?? from
                    return event.time < from ? from - event.time : max(0, event.time - to)
                }
                let candidates = groups.indices.filter { groups[$0].source != "agent" && distance(groups[$0]) <= 300 }
                guard let index = candidates.min(by: { distance(groups[$0]) < distance(groups[$1]) }) else { continue }
                groups[index].events.append(event)
                groups[index].name = event.agent
                if let project = event.projectName { groups[index].project = project }
            }
        }
        // 5. Agents seen only through the MCP Proxy, with no reporter: their calls are a session of their own.
        for key in loose.keys.sorted() {
            let calls = (loose[key] ?? []).sorted { $0.start < $1.start }
            var part: [ToolCalls.Call] = []
            func close() {
                guard let first = part.first else { return }
                groups.append(Group(source: "mcp", name: first.agent, project: nil, key: "mcp|" + key, calls: [], tools: part))
                part = []
            }
            for call in calls {
                if let last = part.last, call.start - (last.end ?? last.start) > sittingBreak { close() }
                part.append(call)
            }
            close()
        }
        return groups.filter { $0.lastActive >= start }
    }

    /// How long a quiet stretch must be to start a new session: four times the usual gap between requests, but
    /// at least five minutes and at most half an hour.
    static func quietBreak(_ calls: [Call]) -> TimeInterval {
        var gaps: [Double] = []
        for index in calls.indices.dropFirst() {
            gaps.append(max(0, calls[index].start.timeIntervalSince(calls[index - 1].end)))
        }
        let usual = Stats.percentile(gaps, 0.5) ?? 0
        return min(1800, max(300, usual * 4))
    }

    static func split(_ calls: [Call], after quiet: TimeInterval) -> [[Call]] {
        var parts: [[Call]] = []
        var current: [Call] = []
        var lastEnd: Date?
        for call in calls {
            if let lastEnd, call.start.timeIntervalSince(lastEnd) > quiet, !current.isEmpty {
                parts.append(current)
                current = []
            }
            current.append(call)
            lastEnd = max(lastEnd ?? call.end, call.end)
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    // MARK: Telling the story

    /// The machine's watts while the session ran, for energy; and its idle draw (the tenth percentile).
    struct Power {
        private(set) var minutes: [MachineSample]
        var idle: Double
        /// What the machine's meter covers (`MachineSample.meter`), "" when it didn't say.
        var meter: String = ""

        /// The minutes' times (seconds since 1970) in order, and the running sum of their watts: the minutes near
        /// a span are found by halving and their mean read from two sums, so a call's energy costs a few steps
        /// rather than a pass over every minute kept (the Sessions page asks for thousands of them).
        private var times: [Double] = []
        private var sums: [Double] = [0]

        init?(_ history: MachineHistory?) {
            let minutes = (history?.minutes ?? []).filter { $0.watts != nil }
            guard minutes.count >= 10, let idle = Stats.percentile(minutes.compactMap(\.watts), 0.1) else { return nil }
            self.init(minutes: minutes, idle: idle)
            var meters: [String: Int] = [:]
            for meter in minutes.suffix(60).compactMap(\.meter) { meters[meter, default: 0] += 1 }
            meter = meters.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key ?? ""
        }

        init(minutes: [MachineSample], idle: Double, meter: String = "") {
            self.idle = idle
            self.meter = meter
            let ordered = minutes.filter { $0.watts != nil }
            self.minutes = zip(ordered, ordered.dropFirst()).allSatisfy { $0.time <= $1.time } ? ordered : ordered.sorted { $0.time < $1.time }
            times = self.minutes.map(\.time.timeIntervalSince1970)
            sums.reserveCapacity(times.count + 1)
            for sample in self.minutes { sums.append(sums[sums.count - 1] + (sample.watts ?? 0)) }
        }

        /// The first index whose time is at least `time` (or past it, with `after`).
        private func index(_ time: Double, after: Bool = false) -> Int {
            var low = 0, high = times.count
            while low < high {
                let middle = (low + high) / 2
                if after ? times[middle] <= time : times[middle] < time { low = middle + 1 } else { high = middle }
            }
            return low
        }

        /// The machine's ten-second energy buckets (`EnergyTicks`), where they are kept: this machine's.
        var ticks: ((Date, Date) -> [EnergyTicks.Tick])? = nil

        /// Watt-hours above idle over several spans, each second once; nil when none could be told.
        func energy(spans: [(Date, Date)]) -> Double? {
            let values = XRay.merged(spans).compactMap { energy(from: $0.0, to: $0.1) }
            return values.isEmpty ? nil : values.reduce(0, +)
        }

        /// Whether `start` to `end` is told from ten-second buckets rather than minute averages.
        func fine(from start: Date, to end: Date) -> Bool {
            guard let ticks else { return false }
            return EnergyTicks.energy(ticks(start, end), from: start, to: end, idle: idle) != nil
        }

        /// Watt-hours above idle from `start` to `end`, from the minutes around it.
        func energy(from start: Date, to end: Date) -> Double? {
            let seconds = end.timeIntervalSince(start)
            guard seconds > 0 else { return nil }
            if let ticks, let joules = EnergyTicks.energy(ticks(start, end), from: start, to: end, idle: idle) { return joules / 3600 }
            // The minutes from a minute before to a minute after.
            let first = index(start.timeIntervalSince1970 - 60), past = index(end.timeIntervalSince1970 + 60, after: true)
            guard past > first else { return nil }
            let mean = (sums[past] - sums[first]) / Double(past - first)
            return max(0, mean - idle) * seconds / 3600
        }
    }

    static func story(_ group: Group, power: Power? = nil, machine: String? = nil, places: ToolPlaces? = nil,
                      others: [Receipt.Activity] = [], now: Date = Date()) -> Story {
        // A session quiet for a while is told the same every time: kept, so the Sessions list, the Tools view and the
        // Doctor tell only the sessions still going.
        guard now.timeIntervalSince1970 - group.lastActive > Told.quiet else {
            return tell(group, power: power, machine: machine, places: places, others: others)
        }
        let print = Told.Print(group, power: power, machine: machine, places: places, others: others)
        if let kept = Told.find(print) { return kept }
        let story = tell(group, power: power, machine: machine, places: places, others: others)
        Told.keep(print, story)
        return story
    }

    /// Stories of sessions that ended, by what they were told from.
    enum Told {
        /// How long a session is quiet before its story is kept.
        static let quiet: TimeInterval = 120
        /// Stories kept at most; past it the oldest asked are let go.
        static let most = 3000

        struct Print: Hashable {
            var id: String, calls: Int, events: Int, tools: Int, lastActive: Double, lastEvent: Double
            var machine: String?, placed: Bool, agentPlace: String
            var idle: Int, meter: String, minutes: Int, fine: Bool
            var others: Int, othersEnd: Double

            init(_ group: Group, power: Power?, machine: String?, places: ToolPlaces?, others: [Receipt.Activity]) {
                id = group.id
                calls = group.calls.count
                events = group.events.count
                tools = group.tools.count
                lastActive = group.lastActive
                lastEvent = group.events.last?.time ?? 0
                self.machine = machine
                placed = places != nil
                agentPlace = places.map { "\($0.agent)" } ?? ""
                // The idle draw moves a little as minutes come in; to the watt is close enough to tell it again.
                idle = power.map { Int($0.idle.rounded()) } ?? -1
                meter = power?.meter ?? ""
                // Minutes that reach the session (energy is told from them) are known once the next one is in.
                minutes = power.map { $0.minutes.last.map { $0.time.timeIntervalSince1970 >= group.lastActive + 60 } == true ? 1 : 0 } ?? -1
                fine = power?.ticks != nil
                self.others = others.count
                othersEnd = others.map(\.end.timeIntervalSince1970).max() ?? 0
            }
        }

        private static let lock = NSLock()
        nonisolated(unsafe) private static var kept: [Print: (story: Story, asked: Int)] = [:]
        nonisolated(unsafe) private static var asked = 0

        static func find(_ print: Print) -> Story? {
            lock.lock(); defer { lock.unlock() }
            guard let found = kept[print] else { return nil }
            asked += 1
            kept[print]?.asked = asked
            return found.story
        }

        static func keep(_ print: Print, _ story: Story) {
            lock.lock(); defer { lock.unlock() }
            asked += 1
            kept[print] = (story, asked)
            if kept.count > most {
                let cut = kept.values.map(\.asked).sorted()[kept.count - most * 3 / 4]
                kept = kept.filter { $0.value.asked >= cut }
            }
        }

        /// For the checks: forgets every story kept.
        static func forget() {
            lock.lock(); defer { lock.unlock() }
            kept = [:]
        }
    }

    private static func tell(_ group: Group, power: Power?, machine: String?, places: ToolPlaces?,
                             others: [Receipt.Activity]) -> Story {
        var calls = group.calls.sorted { $0.start < $1.start }
        if let power {
            for index in calls.indices where calls[index].evidence != .unknown {
                calls[index].energyWh = power.energy(from: calls[index].start, to: calls[index].end)
            }
        }
        var gaps: [Gap] = []
        var marks: [Mark] = []
        var tasks: [Task] = []
        var retries = 0, compactions = 0, switches = 0
        var furthest = calls.first?.end ?? .distantPast
        var task: Task?

        func closeTask() {
            guard var done = task else { return }
            if let last = calls.last(where: { $0.end <= done.end && $0.start >= done.start }) {
                done.finished = last.stop == nil && last.error == nil ? nil : final(last)
            }
            tasks.append(done)
            task = nil
        }

        for (index, current) in calls.enumerated() {
            if index > 0 {
                let previous = calls[index - 1]
                // A subagent's requests carry their own, smaller context: they are compared with each other, and the
                // agent's own with the agent's own, so one starting is no compaction or retry.
                let peer = calls[..<index].last { ($0.subagent == true) == (current.subagent == true) }
                // The time since the last request ended, said by why that one stopped.
                if current.start > furthest.addingTimeInterval(0.5) {
                    let kind = isTool(previous.stop) ? "tool" : final(previous) && previous.subagent != true ? "idle" : "unknown"
                    gaps.append(Gap(start: furthest, end: current.start, kind: kind))
                }
                if let peer, peer.model != current.model {
                    switches += 1
                    marks.append(Mark(time: current.start, kind: "switch", detail: "Switched from \(peer.model) to \(current.model)"))
                }
                if let peer, peer.prompt >= 8000, Double(current.prompt) < Double(peer.prompt) * 0.6 {
                    compactions += 1
                    marks.append(Mark(time: current.start, kind: "compaction",
                                      detail: "Context compacted: \(tokens(peer.prompt)) to \(tokens(current.prompt)) tokens"))
                }
                if let peer, failed(peer), abs(current.prompt - peer.prompt) <= max(64, peer.prompt / 10) {
                    retries += 1
                    task?.retries += 1
                    marks.append(Mark(time: current.start, kind: "retry", detail: "Retried after \(peer.error ?? peer.stop ?? "a failed reply")"))
                }
                // A new task after a reply that ended the turn, or, when replies don't say, after a quiet minute.
                // A subagent's final answer ends its own work, not your task.
                if (final(previous) && previous.subagent != true) || (previous.stop == nil && current.start.timeIntervalSince(furthest) > 60) { closeTask() }
            }
            if failed(current) {
                marks.append(Mark(time: current.end, kind: "error", detail: current.error ?? "Stopped: \(current.stop ?? "error")"))
            }
            if task == nil {
                task = Task(id: tasks.count + 1, start: current.start, end: current.end, calls: 0, modelSeconds: 0, toolSeconds: 0,
                            otherSeconds: 0, prompt: 0, output: 0, energyWh: nil, finished: nil, retries: 0)
            }
            if var open = task {
                if let gap = gaps.last, gap.end == current.start, gap.start >= open.start {
                    if gap.kind == "tool" { open.toolSeconds += gap.seconds } else { open.otherSeconds += gap.seconds }
                }
                // Requests that overlap (an agent's helpers at once) count their shared time once.
                let from = open.calls > 0 ? max(current.start, open.end) : current.start
                open.modelSeconds += max(0, current.end.timeIntervalSince(from))
                open.calls += 1
                open.end = max(open.end, current.end)
                open.prompt += current.prompt
                open.output += current.output
                if let energy = current.energyWh { open.energyWh = (open.energyWh ?? 0) + energy }
                task = open
            }
            furthest = max(furthest, current.end)
        }
        closeTask()

        // What the agent reported around its requests (format 2) replaces what was inferred. Tool runs are the
        // joined calls when there are any (the reporter's and the MCP Proxy's, each once), else what was reported.
        let reported = Reported(group.events)
        let toolRuns = group.tools.isEmpty ? reported.runs : group.tools.map { ToolRun($0) }
        if !reported.retries.isEmpty {
            marks.removeAll { $0.kind == "retry" }
            marks += reported.retries
            retries = reported.retries.count
        }
        if !reported.compactions.isEmpty {
            marks.removeAll { $0.kind == "compaction" }
            marks += reported.compactions
            compactions = reported.compactions.count
        }
        marks.sort { $0.time < $1.time }
        if !reported.tasks.isEmpty {
            tasks = reported.tasks.enumerated().map { index, span in
                reportedTask(index + 1, span, calls: calls, gaps: gaps, runs: toolRuns, marks: marks)
            }
            // A gap outside every task is you; inside one, it is a tool or no telling.
            for index in gaps.indices {
                let inside = tasks.contains { gaps[index].start >= $0.start.addingTimeInterval(-1) && gaps[index].end <= $0.end.addingTimeInterval(1) }
                if !inside { gaps[index].kind = "idle" } else if gaps[index].kind == "idle" { gaps[index].kind = "unknown" }
            }
        }
        if !toolRuns.isEmpty {
            // A gap mostly spent running tools is tool time, whatever the reply before it said.
            for index in gaps.indices where gaps[index].kind != "idle" {
                let covered = union(toolRuns.map { ($0.start, $0.end) }, within: (gaps[index].start, gaps[index].end))
                if covered >= gaps[index].seconds / 2 { gaps[index].kind = "tool" }
            }
            if reported.tasks.isEmpty {
                for index in tasks.indices {
                    tasks[index].toolSeconds = union(toolRuns.map { ($0.start, $0.end) }, within: (tasks[index].start, tasks[index].end))
                }
            }
        }

        // An agent seen only through the MCP Proxy: its calls are one task.
        if calls.isEmpty, let first = toolRuns.map(\.start).min(), let last = toolRuns.map(\.end).max() {
            tasks = [Task(id: 1, start: first, end: last, calls: 0, modelSeconds: 0,
                          toolSeconds: union(toolRuns.map { ($0.start, $0.end) }, within: nil), otherSeconds: 0, prompt: 0, output: 0,
                          energyWh: nil, finished: nil, retries: 0)]
        }
        // Where each task's time went.
        let joinedTools = group.tools.isEmpty ? reported.runs.map(reporterCall) : group.tools
        let toolsReported = group.events.contains { ["tool_start", "tool_end"].contains($0.kind ?? "") } || !group.tools.isEmpty
        for index in tasks.indices {
            let task = tasks[index]
            let inside = joinedTools.filter { $0.start >= task.start.timeIntervalSince1970 - 1 && $0.start <= task.end.timeIntervalSince1970 + 1 }
            tasks[index].breakdown = breakdown(start: task.start, end: task.end, calls: calls, tools: inside, gaps: gaps,
                                               agent: group.name, source: group.source, reported: toolsReported)
            let receipt = receipt(start: task.start, end: task.end, calls: calls, tools: inside, marks: marks, power: power, machine: machine,
                                  others: others, ask: task.askChars)
            tasks[index].receipt = receipt
            tasks[index].tokens = tokenFlow(start: task.start, end: task.end, calls: calls, ask: task.askChars)
            // Helpers that ran at once share the machine's watts: the task's energy counts each second once.
            if power != nil { tasks[index].energyWh = receipt.energy.first?.wattHours }
        }

        // Each gap counts once, by what it was: a tool, you, or no telling. Reported tool runs are the tool time.
        func total(_ kind: String) -> Double { gaps.filter { $0.kind == kind }.map(\.seconds).reduce(0, +) }
        let toolSeconds = toolRuns.isEmpty ? total("tool") : union(toolRuns.map { ($0.start, $0.end) }, within: nil)
        let idleSeconds = total("idle"), otherSeconds = total("unknown")

        var models: [String] = []
        for call in calls where !models.contains(call.model) { models.append(call.model) }
        var servers: [String] = []
        for call in calls where !servers.contains(call.server) { servers.append(call.server) }
        // The session's own energy: seconds another session's requests shared are left out (see `ledger`).
        let timedSpans = calls.filter { $0.evidence != .unknown && $0.end > $0.start }.map { ($0.start, $0.end) }
        let sessionEnergy = power.flatMap { ledger(spans: timedSpans, others: others, power: $0)?.own }
        let session = Session(
            id: group.id, source: group.source, name: group.name, project: group.project, servers: servers, models: models,
            start: ([calls.first?.start] + [toolRuns.map(\.start).min()]).compactMap { $0 }.min() ?? .distantPast,
            end: (calls.map(\.end) + toolRuns.map(\.end)).max() ?? .distantPast, calls: calls.count,
            tasks: tasks.count, finishedTasks: tasks.filter { $0.finished == true }.count,
            knowsStops: calls.contains { $0.stop != nil },
            modelSeconds: tasks.map(\.modelSeconds).reduce(0, +), toolSeconds: toolSeconds, idleSeconds: idleSeconds,
            otherSeconds: otherSeconds, prompt: calls.map(\.prompt).reduce(0, +), cached: calls.map(\.cached).reduce(0, +),
            output: calls.map(\.output).reduce(0, +), peakContext: calls.map(\.prompt).max() ?? 0, compactions: compactions,
            retries: retries, errors: calls.filter(failed).count, switches: switches,
            energyWh: sessionEnergy, evidence: calls.map(\.evidence).max() ?? .unknown,
            toolsMeasured: !toolRuns.isEmpty, tasksReported: !reported.tasks.isEmpty)
        var runs = toolRuns
        var toolServers: [MCPTools.ServerTotal] = []
        if let places {
            var located: [MCPTools.Located?] = []
            for index in runs.indices {
                let found = places.locate(runs[index].name)
                located.append(found)
                runs[index].server = found?.server
                runs[index].serverTool = found.map { $0.tool.isEmpty ? runs[index].name : $0.tool }
                runs[index].place = found?.place
            }
            toolServers = MCPTools.totals(zip(runs, located).map { (name: $0.name, seconds: $0.seconds, ok: $0.ok, located: $1) }, agentPlace: places.agent)
        }
        var totals: [String: ToolTotal] = [:]
        for run in toolRuns {
            var total = totals[run.name] ?? ToolTotal(name: run.name, runs: 0, seconds: 0, failed: 0)
            total.runs += 1
            total.seconds += run.seconds
            if !run.ok { total.failed += 1 }
            totals[run.name] = total
        }
        return Story(session: session, calls: calls, gaps: gaps, tasks: tasks, marks: marks, tools: runs,
                     toolTotals: totals.values.sorted { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.name < $1.name },
                     toolServers: toolServers,
                     machine: power == nil ? nil : machine, idleWatts: power?.idle,
                     notes: notes(group, calls: calls, power: power, reported: reported, runs: toolRuns))
    }

    /// What a format 2 reporter said around the requests: its tasks, tool runs, retries and compactions.
    struct Reported {
        struct Span {
            var start: Date
            var end: Date?
            var stop: String?
            var error: String?
            var ok: Bool?
            /// How long your prompt was, in characters, when the reporter said.
            var ask: Int?
        }

        var tasks: [Span] = []
        var runs: [ToolRun] = []
        var retries: [Mark] = []
        var compactions: [Mark] = []

        init(_ events: [SavedReply]) {
            var openTask: Span?
            var openTools: [String: SavedReply] = [:]
            for event in events.sorted(by: { $0.time < $1.time }) {
                let time = Date(timeIntervalSince1970: event.time)
                // A subagent's own prompt and answer happen inside a tool call of the task that started it.
                if event.subagent == true, ["task_start", "task_end"].contains(event.kind ?? "") { continue }
                switch event.kind {
                case "task_start":
                    // A start with no end before it: that task's end isn't known.
                    if let open = openTask { tasks.append(open) }
                    openTask = Span(start: time, ask: event.askChars)
                case "task_end":
                    if var open = openTask {
                        open.end = time
                        open.stop = event.stop
                        open.error = event.error
                        open.ok = event.ok
                        tasks.append(open)
                        openTask = nil
                    }
                case "tool_call":
                    let seconds = (event.durationMs ?? 0) / 1000
                    runs.append(ToolRun(name: event.tool ?? "tool", start: time.addingTimeInterval(-seconds), end: time, ok: event.ok != false))
                case "tool_start":
                    openTools[event.callId ?? "\(event.tool ?? "")@\(event.time)"] = event
                case "tool_end":
                    let key = event.callId ?? openTools.first { $0.value.tool == event.tool }?.key ?? ""
                    if let started = openTools.removeValue(forKey: key) {
                        var run = ToolRun(name: event.tool ?? started.tool ?? "tool", start: Date(timeIntervalSince1970: started.time),
                                          end: time, ok: event.ok != false)
                        run.callId = started.callId
                        run.subagent = started.subagent
                        run.reportedBytes = event.bytesOut
                        runs.append(run)
                    }
                case "retry":
                    let number = event.attempt.map { "Retry \($0)" } ?? "Retried"
                    retries.append(Mark(time: time, kind: "retry", detail: number + (event.error.map { " after \($0)" } ?? "")))
                case "compaction":
                    var detail = "Context compacted"
                    if let before = event.tokensBefore {
                        detail += ": \(XRay.tokens(before))" + (event.tokensAfter.map { " to \(XRay.tokens($0))" } ?? "") + " tokens"
                    }
                    if let reason = event.stop { detail += " (\(reason))" }
                    compactions.append(Mark(time: time, kind: "compaction", detail: detail))
                default: break
                }
            }
            if let open = openTask { tasks.append(open) }
        }
    }

    /// One reported task, its calls and gaps added up.
    private static func reportedTask(_ id: Int, _ span: Reported.Span, calls: [Call], gaps: [Gap], runs: [ToolRun], marks: [Mark]) -> Task {
        let end = span.end ?? calls.filter { $0.start >= span.start }.map(\.end).max() ?? span.start
        let inside = calls.filter { $0.end >= span.start.addingTimeInterval(-1) && $0.start <= end.addingTimeInterval(1) }
        let innerGaps = gaps.filter { $0.start >= span.start.addingTimeInterval(-1) && $0.end <= end.addingTimeInterval(1) }
        let energies = inside.compactMap(\.energyWh)
        var finished: Bool?
        if span.end != nil {
            finished = !(span.ok == false || span.error != nil || span.stop.map { failedStops.contains($0.lowercased()) } == true)
        }
        return Task(id: id, start: span.start, end: end, calls: inside.count,
                    modelSeconds: union(inside.map { ($0.start, $0.end) }, within: (span.start, end)),
                    toolSeconds: runs.isEmpty ? innerGaps.filter { $0.kind == "tool" }.map(\.seconds).reduce(0, +)
                        : union(runs.map { ($0.start, $0.end) }, within: (span.start, end)),
                    otherSeconds: runs.isEmpty ? innerGaps.filter { $0.kind == "unknown" }.map(\.seconds).reduce(0, +) : 0,
                    prompt: inside.map(\.prompt).reduce(0, +), output: inside.map(\.output).reduce(0, +),
                    energyWh: energies.isEmpty ? nil : energies.reduce(0, +), finished: finished,
                    retries: marks.filter { $0.kind == "retry" && $0.time >= span.start && $0.time <= end }.count,
                    askChars: span.ask)
    }

    /// Seconds covered by any of `spans`, counting overlaps once, inside `window` when given.
    static func union(_ spans: [(Date, Date)], within window: (Date, Date)?) -> Double {
        let clipped = spans.compactMap { span -> (Date, Date)? in
            let start = window.map { max(span.0, $0.0) } ?? span.0
            let end = window.map { min(span.1, $0.1) } ?? span.1
            return end > start ? (start, end) : nil
        }.sorted { $0.0 < $1.0 }
        var total = 0.0
        var current: (Date, Date)?
        for span in clipped {
            if let open = current, span.0 <= open.1 {
                current = (open.0, max(open.1, span.1))
            } else {
                if let open = current { total += open.1.timeIntervalSince(open.0) }
                current = span
            }
        }
        if let open = current { total += open.1.timeIntervalSince(open.0) }
        return total
    }

    /// A tool run its agent reported, as a call no proxy saw.
    static func reporterCall(_ run: ToolRun) -> ToolCalls.Call {
        var seen = ToolCalls.Sighting(witness: .reporter, seenOn: "", agent: "", session: "", tool: run.name, rpc: "",
                                      start: run.start.timeIntervalSince1970, end: run.end.timeIntervalSince1970, ok: run.ok,
                                      bytesIn: nil, bytesOut: run.reportedBytes, machine: "")
        seen.callId = run.callId ?? ""
        seen.subagent = run.subagent == true
        return ToolCalls.Call(agent: "", session: nil, mcpSession: nil, tool: run.name, start: seen.start, end: seen.end, ok: run.ok,
                              reporter: seen, near: nil, far: nil, clock: "", machine: "")
    }

    private static func notes(_ group: Group, calls: [Call], power: Power?, reported: Reported, runs: [ToolRun]) -> [String] {
        var notes: [String] = []
        switch group.source {
        case "agent": notes.append("Found by \(group.name)'s own session id. Model time is each request as \(group.name) clocked it (Timed).")
        case "engine": notes.append("Found by the engine's conversation id. Model time is as the engine reports it.")
        case "mcp": notes.append("Seen only through the MCP Proxy: \(group.name) has no reporter here, so its model requests and tasks aren't known. Each tool call is timed by the proxy.")
        default: notes.append("Guessed from quiet time: a new session starts after a stretch with no requests several times the usual gap.")
        }
        if group.tools.contains(where: \.proxyObserved) {
            notes.append("Tool calls the MCP Proxy saw are joined with what \(group.name) reported: one call however many saw it. A call is reporter-confirmed when the agent's reporter sent it and proxy-observed when an MCP Proxy timed it; with a proxy on the server's machine too, its time splits into the server and the way there and back.")
        }
        if !runs.isEmpty || !reported.tasks.isEmpty {
            var parts: [String] = []
            if !runs.isEmpty { parts.append("tool time is each tool's run as \(group.name) reported it (Timed)") }
            if !reported.tasks.isEmpty { parts.append("tasks start and end where \(group.name) said") }
            notes.append(parts.joined(separator: ", and ").capitalizedFirstLetter + ". Waiting for you is the time between tasks.")
        } else if calls.contains(where: { $0.stop != nil }) {
            notes.append("Tool time is the gap after a reply that stopped to call a tool; waiting for you is the gap after a reply that ended the turn. Both are inferred from the stop reason.")
        } else {
            notes.append("These requests don't say why they stopped, so the gaps between them can't be told apart as tool time or waiting for you.")
        }
        if calls.contains(where: { $0.evidence == .unknown }) {
            notes.append("Some requests have no timing, only when they ended; they are drawn as an instant.")
        }
        if let power {
            notes.append(String(format: "Energy is what the machine's meter (%@) drew above its idle %.0f W while the model ran, each second once, not this program's alone and not the whole machine. Seconds when another session's requests ran on that machine too are shared: shown on the task, counted for neither. Tool time isn't counted.", meterLabel(power.meter), power.idle))
        } else {
            notes.append("No energy: that machine's power history isn't here.")
        }
        return notes
    }

    static func tokens(_ count: Int) -> String {
        count >= 1000 ? String(format: "%.0fk", Double(count) / 1000) : "\(count)"
    }

    /// Every session's timed requests by the machine they ran on (named as `power` names it), for telling which
    /// seconds a machine's energy was shared.
    static func activities(_ groups: [Group], power: (String) -> (Power?, String?)) -> [String: [(group: String, activity: Receipt.Activity)]] {
        var found: [String: [(group: String, activity: Receipt.Activity)]] = [:]
        for group in groups {
            let who = group.source == "agent" ? "\(group.name)'s other session" : group.source == "mcp" ? group.name : "\(group.name) requests"
            for call in group.calls where call.evidence != .unknown && call.end > call.start {
                guard let machine = power(call.server).1 else { continue }
                found[machine, default: []].append((group.id, Receipt.Activity(start: call.start, end: call.end, who: who)))
            }
        }
        return found
    }

    /// What else ran on `machine` while `group` did.
    static func others(_ group: Group, _ machine: String?, _ running: [String: [(group: String, activity: Receipt.Activity)]]) -> [Receipt.Activity] {
        guard let machine, let first = group.calls.map(\.start).min(), let last = group.calls.map(\.end).max() else { return [] }
        // The id is put together each time it is read: once here, and the times compared first.
        let id = group.id
        return (running[machine] ?? []).filter { $0.activity.end > first && $0.activity.start < last && $0.group != id }.map(\.activity)
    }

    /// Every session active in the last `days`, told as a story (tool places left out).
    static func stories(replies: [SavedReply], rows: [LoggedRequest], days: Double, now: Date = Date(),
                        power: (String) -> (Power?, String?) = { _ in (nil, nil) }) -> [Story] {
        let groups = groups(replies: replies, rows: rows, since: now.addingTimeInterval(-days * 86_400))
        let running = activities(groups, power: power)
        return groups.map { group in
            let (machinePower, name) = power(group.calls.first?.server ?? "")
            return story(group, power: machinePower, machine: name, others: others(group, name, running), now: now)
        }
    }

    /// The sessions active in the last `days`, newest first.
    static func list(replies: [SavedReply], rows: [LoggedRequest], days: Double, now: Date = Date(),
                     power: (String) -> (Power?, String?) = { _ in (nil, nil) }) -> List {
        list(stories(replies: replies, rows: rows, days: days, now: now, power: power), days: days)
    }

    /// The sessions of `stories`, the latest started first.
    static func list(_ stories: [Story], days: Double) -> List { list(sessions: stories.map(\.session), days: days) }

    static func list(sessions: [Session], days: Double) -> List {
        // By when each started, as the list's first column says: a session that began yesterday and is still
        // going stays below today's, not between them. Ties by the latest end, then the id, so rows never swap.
        let sessions = sessions.sorted {
            $0.start != $1.start ? $0.start > $1.start : $0.end != $1.end ? $0.end > $1.end : $0.id < $1.id
        }
        var hint: String?
        if !sessions.contains(where: { $0.source == "agent" }) {
            hint = "Sessions here are guessed from the engine or from quiet time. Connect a coding agent on the Agents page to see tool time, waiting time and tasks as the agent saw them."
        }
        return List(days: days, sessions: Array(sessions.prefix(150)), hint: hint)
    }
}

/// Where the X-ray finds a page's requests, agent replies and the machine's power.
///
/// Each answer has two forms. The one that takes `Inputs` can be worked out on any line, and the service works it
/// out on the history line (`HistoryWork`), so telling a month of sessions doesn't hold up its main line. The one
/// that takes a scope gathers the inputs and works the answer out where it is asked, on the main line: the Mac
/// app's own pages, the MCP tools and the checks use it.
enum XRaySource {
    /// What an answer is worked out from, gathered on the main line: the agents' replies and the logged requests
    /// of the machines in `scope` from `since` on, as they were at that moment.
    struct Inputs: @unchecked Sendable {
        var scope: MachineScope
        var since: Double
        /// Where they end, for inputs gathered around one session; else the distant future.
        var until = Double.infinity
        var replies: [SavedReply]
        var rows: [LoggedRequest]
    }

    /// How far back sessions active in the last `days` are gathered from: a sitting's break more, as `XRay.groups`
    /// looks back to tell a session that began earlier whole.
    static func since(days: Double, now: Date = Date()) -> Double {
        now.timeIntervalSince1970 - min(max(days, 0.25), Double(AgentHistoryStore.keepDays)) * 86_400 - XRay.sittingBreak - 600
    }

    @MainActor static func inputs(_ scope: MachineScope, since: Double) -> Inputs {
        Inputs(scope: scope, since: since, replies: FleetStore.shared.agentReplies(scope, since: since),
               rows: FleetStore.shared.requests(scope, since: since))
    }

    /// The inputs for the sessions of the last `days`, from the history line or the main line. On the history line
    /// what the stores no longer hold in memory is read from the database there, before the main line is asked.
    static func gather(_ scope: MachineScope, days: Double, now: Date = Date()) -> Inputs {
        let since = since(days: days, now: now)
        return HistoryReach.lending(requests: since, replies: since) { inputs(scope, since: since) }
    }

    /// The inputs one session is told from: from a sitting's break before it began (its id ends in that moment) to
    /// three days after, far longer than a sitting lasts.
    static func gather(_ scope: MachineScope, session id: String) -> Inputs? {
        guard let began = id.split(separator: "|").last.flatMap({ Double($0) }), began > 0 else { return nil }
        let since = began - XRay.sittingBreak - 600, until = began + 3 * 86_400
        return HistoryReach.lending(requests: since, replies: since) {
            var inputs = inputs(scope, since: since)
            inputs.until = until
            inputs.replies.removeAll { $0.time > until }
            inputs.rows.removeAll { $0.time > until }
            return inputs
        }
    }

    static func power(_ scope: MachineScope) -> (String) -> (XRay.Power?, String?) {
        var cache: [String: (XRay.Power?, String?)] = [:]
        return { server in
            if let known = cache[server] { return known }
            // The machines' minutes are the main line's; a few servers at most are asked about.
            let machine = HistoryWork.onMain { PhaseHistorySource.machine(scope, server: server.isEmpty ? nil : server) }
            var power = XRay.Power(machine.history)
            // This machine keeps its energy in ten-second buckets too.
            if machine.name == HistoryWork.onMain({ StatusReport.machineName }) {
                power?.ticks = { EnergyTicks.shared.ticks(from: $0, to: $1) }
            }
            let found = (power, machine.name)
            cache[server] = found
            return found
        }
    }

    /// What the sessions last busy from `from` on (until `until`) are told from: the replies and requests from a
    /// little before, and for every session in that stretch all it sent since its sitting began, however long
    /// ago, so a session is the same session (and has the same id) whichever stretch finds it.
    static func span(_ scope: MachineScope, from: Double, until: Double = .infinity) -> Inputs {
        let since = from - XRay.sittingBreak - 600
        // A gap between two replies this long is a sitting's break for certain (a break is between one's end and
        // the next one's start, and no request takes hours).
        let pause = XRay.sittingBreak + 2 * 3600
        return HistoryReach.lending(requests: since, replies: since, until: until) {
            let fleet = FleetStore.shared
            var replies = fleet.agentReplies(scope, since: since, until: until, whole: true)
            // Of what came from before the stretch, only each session's present sitting is kept.
            var start = since
            if let first = replies.first, first.time < since {
                // Newest first: each session's earliest reply kept so far, until a pause closes its sitting.
                var edge: [String: Double] = [:]
                var closed: Set<String> = []
                for reply in replies.reversed() {
                    guard let session = reply.session else { continue }
                    if reply.time >= since {
                        edge[session] = reply.time
                    } else if !closed.contains(session), let next = edge[session] {
                        if next - reply.time <= pause { edge[session] = reply.time } else { closed.insert(session) }
                    }
                }
                replies.removeAll { reply in
                    guard reply.time < since else { return false }
                    guard let session = reply.session, let began = edge[session] else { return true }
                    return reply.time < began
                }
                start = min(since, replies.first?.time ?? since) - 120
            }
            // The requests of that same time, and the earlier ones of the engine's conversations found in the stretch.
            var rows = fleet.requests(scope, since: start, until: until)
            let conversations = Set(rows.lazy.filter { $0.time >= since }.compactMap(\.session))
            if !conversations.isEmpty {
                // (Only theirs: a stretch that begins and ends at `start` holds next to nothing else.)
                var earlier = fleet.requests(scope, since: start, until: start, sessions: conversations).filter { $0.time < start }
                var last: [String: Double] = [:]
                var kept: [LoggedRequest] = []
                for row in earlier.reversed() {
                    guard let session = row.session else { continue }
                    let next = last[session] ?? start
                    guard next.isFinite, next - row.time <= pause else { last[session] = -.infinity; continue }
                    last[session] = row.time
                    kept.append(row)
                }
                earlier = kept.reversed()
                rows = earlier + rows
            }
            return Inputs(scope: scope, since: since, replies: replies, rows: rows)
        }
    }

    // From the history line (the service's routes) or the main line (the Mac app's views, the MCP tools).
    static func list(_ scope: MachineScope, days: Double) -> XRay.List {
        let days = min(max(days, 0.25), Double(AgentHistoryStore.keepDays))
        let stamp = HistoryWork.onMain { Stamp(AgentHistoryStore.shared.replies, RequestLogStore.shared.rows) }
        return remembered("list|\(scope)|\(days)", stamp) {
            XRay.list(sessions: sessions(scope, days: days), days: days)
        }
    }

    /// The sessions active in the last `days`, digested: all of them where none are kept (`shelf` nil), else only
    /// those of the last hours, the earlier ones being on the shelf from `start` on (none if `start` is nil).
    private static func recent(_ scope: MachineScope, days: Double, now: Date, agentsOnly: Bool) -> (found: [Digest], shelf: String?, start: Double?) {
        let days = min(max(days, 0.25), Double(AgentHistoryStore.keepDays))
        guard let shelf = HistoryWork.onMain({ SessionShelf.name(scope) }) else {
            return (digests(gather(scope, days: days, now: now), days: days, now: now, agentsOnly: agentsOnly), nil, nil)
        }
        let start = now.timeIntervalSince1970 - days * 86_400
        // One go of telling at most while someone waits; the rest is caught up with in the background (`catchUp`).
        let told = seal(scope, shelf: shelf, now: now, goes: 1)
        let from = max(start, told)
        let inputs = span(scope, from: from)
        let groups = XRay.groups(replies: inputs.replies, rows: inputs.rows, since: Date(timeIntervalSince1970: from), whole: true)
        let namer = power(scope)
        let running = XRay.activities(groups, power: namer)
        let found = groups.filter { !agentsOnly || $0.source == "agent" }.map { digest($0, scope: scope, namer: namer, running: running) }
        return (found, shelf, start < told ? start : nil)
    }

    // Each page's part of the sessions of the last `days`. A session told again just now stands in place of its
    // kept self.

    static func sessions(_ scope: MachineScope, days: Double, now: Date = Date(), agentsOnly: Bool = false) -> [XRay.Session] {
        let recent = recent(scope, days: days, now: now, agentsOnly: agentsOnly)
        guard let shelf = recent.shelf, let start = recent.start else { return recent.found.map(\.session) }
        let live = Set(recent.found.map(\.session.id))
        return SessionShelf.sessions(on: shelf, since: start, agentsOnly: agentsOnly).filter { !live.contains($0.id) } + recent.found.map(\.session)
    }

    static func summaries(_ scope: MachineScope, days: Double, now: Date = Date()) -> [TaskCompare.Summary] {
        let recent = recent(scope, days: days, now: now, agentsOnly: true)
        guard let shelf = recent.shelf, let start = recent.start else { return recent.found.flatMap(\.summaries) }
        let live = Set(recent.found.map(\.session.id))
        return SessionShelf.summaries(on: shelf, since: start).filter { !live.contains($0.id) }.flatMap(\.summaries) + recent.found.flatMap(\.summaries)
    }

    static func tools(_ scope: MachineScope, days: Double, now: Date = Date()) -> [ToolStats.SessionTools] {
        let recent = recent(scope, days: days, now: now, agentsOnly: true)
        guard let shelf = recent.shelf, let start = recent.start else { return recent.found.compactMap(\.tools) }
        let live = Set(recent.found.map(\.session.id))
        return SessionShelf.tools(on: shelf, since: start).filter { !live.contains($0.id) }.map(\.tools) + recent.found.compactMap(\.tools)
    }

    /// Tells the sessions that have ended since the shelf was last told, `goes` chunks at most, and answers the
    /// moment the shelf is told up to now. On the history line, or the main line where there is no other.
    @discardableResult
    static func seal(_ scope: MachineScope, shelf: String, now: Date = Date(), goes: Int) -> Double {
        let target = HistoryWork.onMain { SessionShelf.target(shelf, now: now) }
        let earliest = now.timeIntervalSince1970 - Double(AgentHistoryStore.keepDays) * 86_400
        var told = max(SessionShelf.told(to: shelf) ?? earliest, earliest)
        var left = goes
        while left > 0, target - told >= SessionShelf.step {
            left -= 1
            let through = min(told + SessionShelf.chunk, target)
            // A session last busy before `through` has ended if nothing follows within a sitting's break.
            let inputs = span(scope, from: told, until: through + XRay.sittingBreak + 900)
            let groups = XRay.groups(replies: inputs.replies, rows: inputs.rows, since: Date(timeIntervalSince1970: told), whole: true)
            let namer = power(scope)
            let running = XRay.activities(groups, power: namer)
            let ended = groups.filter { $0.lastActive < through }.map { group -> Digest in
                let story = story(group, scope: scope, namer: namer, running: running)
                return Digest(session: story.session, summaries: story.session.source == "agent" ? TaskCompare.summaries(story) : [],
                              tools: ToolStats.tools(story))
            }
            SessionShelf.keep(ended, on: shelf, through: through)
            told = through
        }
        return told
    }

    /// One session's story: told from the days around it, and only if that doesn't find it (a session the list
    /// cut at the edge of its days) from everything kept.
    static func story(_ scope: MachineScope, id: String) -> XRay.Story? {
        if let near = gather(scope, session: id), let story = story(near, id: id),
           // (One still busy where those days end may go on past them.)
           story.session.end.timeIntervalSince1970 < near.until - XRay.sittingBreak { return story }
        return story(gather(scope, days: Double(AgentHistoryStore.keepDays)), id: id)
    }

    private static let catching = Locked(false)

    /// Tells what has ended and isn't on a shelf yet, a chunk at a time on the history line, so the first Sessions
    /// page after an update (or after days switched off) finds it told. Asked at start and every hour.
    static func catchUp() {
        guard Database.shared != nil, !HistoryMove.reading else { return }
        let already = catching.with { was -> Bool in
            defer { was = true }
            return was
        }
        if !already { catchUp(shelf: 0) }
    }

    private static func catchUp(shelf index: Int) {
        HistoryWork.queue.async {
            let shelves: [(MachineScope, String)] = HistoryWork.onMain {
                [(.here, "here")] + (SessionShelf.name(.all) == "all" ? [(MachineScope.all, "all")] : [])
            }
            guard index < shelves.count else {
                SessionShelf.prune()
                return catching.with { $0 = false }
            }
            let (scope, shelf) = shelves[index]
            let before = SessionShelf.told(to: shelf) ?? 0
            let told = seal(scope, shelf: shelf, goes: 1)
            HistoryWork.tidy()
            // The same shelf again while it moved on; then the next one. Each go is its own turn on the line, so a
            // page's question is answered in between.
            catchUp(shelf: told > before ? index : index + 1)
        }
    }

    static func list(_ inputs: Inputs, days: Double) -> XRay.List {
        let days = min(max(days, 0.25), Double(AgentHistoryStore.keepDays))
        let scope = inputs.scope
        return remembered("list|\(scope)|\(days)|given", Stamp(inputs.replies, inputs.rows)) {
            XRay.list(sessions: digests(inputs, days: days, agentsOnly: false).map(\.session), days: days)
        }
    }

    static func story(_ inputs: Inputs, id: String) -> XRay.Story? {
        let scope = inputs.scope, replies = inputs.replies, rows = inputs.rows
        return remembered("story|\(scope)|\(id)|\(inputs.since)", Stamp(replies, rows)) { () -> XRay.Story? in
            let groups = XRay.groups(replies: replies, rows: rows,
                                     since: Date().addingTimeInterval(-Double(AgentHistoryStore.keepDays) * 86_400))
            guard let group = groups.first(where: { $0.id == id }) else { return nil }
            let namer = power(scope)
            return story(group, scope: scope, namer: namer, running: XRay.activities(groups, power: namer))
        }
    }

    /// Answers worked out lately, by what was asked: the Sessions page asks for its list and its story each time
    /// it is drawn (every feed answer, every two seconds), and telling every session is far too much work to do
    /// that often. An answer stands while the replies and requests are the same, for `keep` seconds at most,
    /// so a running session's energy and times still move along.
    private static let memo = Locked<[String: (stamp: Stamp, at: Date, value: Any)]>([:])
    private static let keep: TimeInterval = 10

    private struct Stamp: Equatable {
        var replies: Int, lastReply: Double, rows: Int, lastRow: Double, firstRow: Double
        init(_ replies: [SavedReply], _ rows: [LoggedRequest]) {
            self.replies = replies.count
            lastReply = replies.last?.time ?? 0
            self.rows = rows.count
            lastRow = rows.last?.time ?? 0
            firstRow = rows.first?.time ?? 0
        }
    }

    private static func remembered<Value>(_ key: String, _ stamp: Stamp, now: Date = Date(), _ make: () -> Value) -> Value {
        if let kept = memo.with({ $0[key] }), kept.stamp == stamp, now.timeIntervalSince(kept.at) >= 0,
           now.timeIntervalSince(kept.at) < keep, let value = kept.value as? Value {
            return value
        }
        // Worked out with the lock let go: telling takes seconds, and asks the main line for a thing or two.
        let value = make()
        memo.with { memo in
            if memo.count > 32 { memo.removeAll() }
            memo[key] = (stamp, now, value)
        }
        return value
    }

    /// What the session list, the task comparison and the tool stats need of one session, kept from its story.
    struct Digest: Codable {
        var session: XRay.Session
        var summaries: [TaskCompare.Summary]
        /// Its tasks' tool calls; nil for a session that isn't an agent's or ran no tools.
        var tools: ToolStats.SessionTools?
    }

    /// The sessions active in the last `days` (only the agents' with `agentsOnly`), each told with its tools' MCP
    /// servers and digested. Sessions told before and not changed since are not told again (see `told`).
    static func digests(_ inputs: Inputs, days: Double, now: Date = Date(), agentsOnly: Bool = true) -> [Digest] {
        let scope = inputs.scope
        let groups = XRay.groups(replies: inputs.replies, rows: inputs.rows, since: now.addingTimeInterval(-days * 86_400))
        let namer = power(scope)
        let running = XRay.activities(groups, power: namer)
        return groups.filter { !agentsOnly || $0.source == "agent" }.map { digest($0, scope: scope, namer: namer, running: running) }
    }

    // MARK: Sessions told before

    /// What a story was told from: when any of it changes, the session is told again.
    private struct Fingerprint: Equatable {
        var calls: Int
        var events: Int
        var tools: Int
        var streams: Int
        var lastActive: Double
        var machine: String?
        var others: [XRay.Receipt.Activity]
    }

    /// Digests of sessions told lately, by machine and session id. Telling a week of sessions takes seconds (every
    /// task's receipt, wait breakdown, token flow and trace), and the Sessions page, the task comparison, the tool
    /// stats and the Doctor (every minute while an agent reports) each ask for them; a session that ended a while
    /// ago doesn't change. Only the digest is kept, not the story, which is many times its size. A session active
    /// in the last `settled` seconds when it was told is told again (its machine's minutes and tool lists may
    /// still come in), and every one at least once an `hour` (the machine's idle watts move a little with every
    /// minute kept, so they aren't in the fingerprint: they would tell every session again).
    private static let told = Locked<(kept: [String: (fingerprint: Fingerprint, digest: Digest, at: Date)], prunedAt: Date)>(([:], .distantPast))
    private static let settled: TimeInterval = 900
    private static let hour: TimeInterval = 3600

    private static func digest(_ group: XRay.Group, scope: MachineScope, namer: (String) -> (XRay.Power?, String?),
                               running: [String: [(group: String, activity: XRay.Receipt.Activity)]]) -> Digest {
        let (_, machine) = namer(group.calls.first?.server ?? "")
        let others = XRay.others(group, machine, running)
        let now = Date()
        // This machine's sessions are told the same in .here and .all (what differs, the fingerprint holds).
        var key = "local|" + group.id
        if case .machine(let place) = scope { key = place + "|" + group.id }
        let print = Fingerprint(calls: group.calls.count, events: group.events.count, tools: group.tools.count,
                                streams: group.calls.reduce(0) { $0 + ($1.stream == nil ? 0 : 1) }, lastActive: group.lastActive,
                                machine: machine, others: others)
        if let kept = told.with({ $0.kept[key] }), kept.fingerprint == print, now.timeIntervalSince(kept.at) < hour, now >= kept.at,
           kept.at.timeIntervalSince1970 - print.lastActive > settled {
            return kept.digest
        }
        let story = story(group, scope: scope, namer: namer, running: running)
        let digest = Digest(session: story.session, summaries: story.session.source == "agent" ? TaskCompare.summaries(story) : [],
                            tools: ToolStats.tools(story))
        told.with { told in
            if now.timeIntervalSince(told.prunedAt) > 300 {
                told.prunedAt = now
                told.kept = told.kept.filter { now.timeIntervalSince($0.value.at) < hour }
            }
            told.kept[key] = (print, digest, now)
        }
        return digest
    }

    private static func story(_ group: XRay.Group, scope: MachineScope, namer: (String) -> (XRay.Power?, String?),
                              running: [String: [(group: String, activity: XRay.Receipt.Activity)]]) -> XRay.Story {
        let (power, machine) = namer(group.calls.first?.server ?? "")
        let others = XRay.others(group, machine, running)
        // The agent's machine, where it runs somewhere else, is on the events it sent.
        let agentMachine = group.events.compactMap(\.machine).last ?? ""
        var address: String?
        if case .machine(let place) = scope { address = place }
        // Where the agent's tools run is the main line's to say; what it hands back is its own copy.
        let agent = group.name
        let places = HistoryWork.onMain { ToolServerStore.shared.places(agent: agent, agentMachine: agentMachine, address: address) }
        return XRay.story(group, power: power, machine: machine, places: places, others: others)
    }
}

private extension String {
    var capitalizedFirstLetter: String { prefix(1).uppercased() + dropFirst() }
}
