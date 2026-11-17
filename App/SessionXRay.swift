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
    }

    struct Story: Codable, Equatable {
        var session: Session
        var calls: [Call]
        var gaps: [Gap]
        var tasks: [Task]
        var marks: [Mark]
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
    }

    // MARK: Finding sessions

    /// A run of calls that belong together, before it is told as a story.
    struct Group {
        var source: String
        var name: String
        var project: String?
        var key: String
        var calls: [Call]

        var id: String {
            "\(source)|\(key)|\(Int((calls.first?.start ?? .distantPast).timeIntervalSince1970))"
        }
    }

    /// A gap this long inside one agent or engine session starts a new sitting.
    static let sittingBreak: TimeInterval = 3 * 3600

    static func call(_ reply: SavedReply) -> Call {
        let end = Date(timeIntervalSince1970: reply.time)
        let seconds = reply.durationMs.map { $0 / 1000 }
        return Call(start: end.addingTimeInterval(-(seconds ?? 0)), end: end, model: reply.model, server: reply.server,
                    prompt: reply.prompt, cached: reply.cached, output: reply.output, firstToken: reply.ttftMs.map { $0 / 1000 },
                    stop: reply.stop, error: reply.error, evidence: seconds == nil ? .unknown : .timed)
    }

    static func call(_ row: LoggedRequest) -> Call {
        let trace = row.trace
        let seconds = trace.total.seconds
        return Call(start: row.date.addingTimeInterval(-(seconds ?? 0)), end: row.date, model: row.model, server: row.server,
                    prompt: row.prompt, cached: row.cached, output: row.output, firstToken: row.firstToken,
                    stop: row.finish, error: nil, evidence: seconds == nil ? .unknown : trace.total.evidence)
    }

    /// The sessions in `replies` and `rows` that were active after `since`. Engine rows that an agent also
    /// reported are told once, from the agent's side.
    static func groups(replies: [SavedReply], rows: [LoggedRequest], since: Date) -> [Group] {
        let start = since.timeIntervalSince1970
        // Look back a little before `since`, so a session that began earlier is told whole.
        let lookback = start - sittingBreak
        let replies = replies.filter { $0.time >= lookback }
        let rows = rows.filter { $0.time >= lookback }
        var groups: [Group] = []

        // 1. The agents' own sessions.
        var byAgent: [String: [SavedReply]] = [:]
        for reply in replies {
            let key = reply.agent + "|" + (reply.session ?? ("project:" + (reply.project ?? "")))
            byAgent[key, default: []].append(reply)
        }
        for (key, list) in byAgent {
            let calls = list.map(call).sorted { $0.start < $1.start }
            let hasSession = list.first?.session != nil
            for part in split(calls, after: hasSession ? sittingBreak : quietBreak(calls)) {
                groups.append(Group(source: "agent", name: list[0].agent, project: list.last?.projectName, key: key, calls: part))
            }
        }

        // Engine rows the agents reported: within a few seconds of a reply on the same server, same output.
        var replyTimes: [String: [Double]] = [:]
        for reply in replies { replyTimes[reply.server, default: []].append(reply.time) }
        for key in replyTimes.keys { replyTimes[key]?.sort() }
        let agentSessions = Set(replies.compactMap { $0.session.map { String($0.prefix(40)) } })
        func reported(_ row: LoggedRequest) -> Bool {
            if let session = row.session, agentSessions.contains(session) { return true }
            guard let times = replyTimes[row.server] else { return false }
            var low = 0, high = times.count
            while low < high {
                let middle = (low + high) / 2
                if times[middle] < row.time - 5 { low = middle + 1 } else { high = middle }
            }
            return low < times.count && times[low] <= row.time + 5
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
        return groups.filter { ($0.calls.last?.end.timeIntervalSince1970 ?? 0) >= start }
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
        var minutes: [MachineSample]
        var idle: Double

        init?(_ history: MachineHistory?) {
            let minutes = (history?.minutes ?? []).filter { $0.watts != nil }
            guard minutes.count >= 10, let idle = Stats.percentile(minutes.compactMap(\.watts), 0.1) else { return nil }
            self.minutes = minutes
            self.idle = idle
        }

        /// Watt-hours above idle from `start` to `end`, from the minutes around it.
        func energy(from start: Date, to end: Date) -> Double? {
            let seconds = end.timeIntervalSince(start)
            guard seconds > 0 else { return nil }
            let near = minutes.filter { $0.time >= start.addingTimeInterval(-60) && $0.time <= end.addingTimeInterval(60) }
            let watts = near.compactMap(\.watts)
            guard !watts.isEmpty else { return nil }
            let mean = watts.reduce(0, +) / Double(watts.count)
            return max(0, mean - idle) * seconds / 3600
        }
    }

    static func story(_ group: Group, power: Power? = nil, machine: String? = nil) -> Story {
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
                // The time since the last request ended, said by why that one stopped.
                if current.start > furthest.addingTimeInterval(0.5) {
                    let kind = isTool(previous.stop) ? "tool" : final(previous) ? "idle" : "unknown"
                    gaps.append(Gap(start: furthest, end: current.start, kind: kind))
                }
                if previous.model != current.model {
                    switches += 1
                    marks.append(Mark(time: current.start, kind: "switch", detail: "Switched from \(previous.model) to \(current.model)"))
                }
                if previous.prompt >= 8000, Double(current.prompt) < Double(previous.prompt) * 0.6 {
                    compactions += 1
                    marks.append(Mark(time: current.start, kind: "compaction",
                                      detail: "Context compacted: \(tokens(previous.prompt)) to \(tokens(current.prompt)) tokens"))
                }
                if failed(previous), abs(current.prompt - previous.prompt) <= max(64, previous.prompt / 10) {
                    retries += 1
                    task?.retries += 1
                    marks.append(Mark(time: current.start, kind: "retry", detail: "Retried after \(previous.error ?? previous.stop ?? "a failed reply")"))
                }
                // A new task after a reply that ended the turn, or, when replies don't say, after a quiet minute.
                if final(previous) || (previous.stop == nil && current.start.timeIntervalSince(furthest) > 60) { closeTask() }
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
        // Each gap counts once, by what it was: a tool, you, or no telling.
        func total(_ kind: String) -> Double { gaps.filter { $0.kind == kind }.map(\.seconds).reduce(0, +) }
        let toolSeconds = total("tool"), idleSeconds = total("idle"), otherSeconds = total("unknown")

        var models: [String] = []
        for call in calls where !models.contains(call.model) { models.append(call.model) }
        var servers: [String] = []
        for call in calls where !servers.contains(call.server) { servers.append(call.server) }
        let energies = calls.compactMap(\.energyWh)
        let session = Session(
            id: group.id, source: group.source, name: group.name, project: group.project, servers: servers, models: models,
            start: calls.first?.start ?? .distantPast, end: calls.map(\.end).max() ?? .distantPast, calls: calls.count,
            tasks: tasks.count, finishedTasks: tasks.filter { $0.finished == true }.count,
            knowsStops: calls.contains { $0.stop != nil },
            modelSeconds: tasks.map(\.modelSeconds).reduce(0, +), toolSeconds: toolSeconds, idleSeconds: idleSeconds,
            otherSeconds: otherSeconds, prompt: calls.map(\.prompt).reduce(0, +), cached: calls.map(\.cached).reduce(0, +),
            output: calls.map(\.output).reduce(0, +), peakContext: calls.map(\.prompt).max() ?? 0, compactions: compactions,
            retries: retries, errors: calls.filter(failed).count, switches: switches,
            energyWh: energies.isEmpty ? nil : energies.reduce(0, +), evidence: calls.map(\.evidence).max() ?? .unknown)
        return Story(session: session, calls: calls, gaps: gaps, tasks: tasks, marks: marks, machine: power == nil ? nil : machine,
                     idleWatts: power?.idle, notes: notes(group, calls: calls, power: power))
    }

    private static func notes(_ group: Group, calls: [Call], power: Power?) -> [String] {
        var notes: [String] = []
        switch group.source {
        case "agent": notes.append("Found by \(group.name)'s own session id. Model time is each request as \(group.name) clocked it (Timed).")
        case "engine": notes.append("Found by the engine's conversation id. Model time is as the engine reports it.")
        default: notes.append("Guessed from quiet time: a new session starts after a stretch with no requests several times the usual gap.")
        }
        if calls.contains(where: { $0.stop != nil }) {
            notes.append("Tool time is the gap after a reply that stopped to call a tool; waiting for you is the gap after a reply that ended the turn. Both are inferred from the stop reason.")
        } else {
            notes.append("These requests don't say why they stopped, so the gaps between them can't be told apart as tool time or waiting for you.")
        }
        if calls.contains(where: { $0.evidence == .unknown }) {
            notes.append("Some requests have no timing, only when they ended; they are drawn as an instant.")
        }
        if let power {
            notes.append(String(format: "Energy is the whole machine's draw above its idle %.0f W while the model ran, not this program's alone. Tool time isn't counted.", power.idle))
        } else {
            notes.append("No energy: that machine's power history isn't here.")
        }
        return notes
    }

    private static func tokens(_ count: Int) -> String {
        count >= 1000 ? String(format: "%.0fk", Double(count) / 1000) : "\(count)"
    }

    /// The sessions active in the last `days`, newest first.
    static func list(replies: [SavedReply], rows: [LoggedRequest], days: Double, now: Date = Date(),
                     power: (String) -> (Power?, String?) = { _ in (nil, nil) }) -> List {
        let groups = groups(replies: replies, rows: rows, since: now.addingTimeInterval(-days * 86_400))
        let sessions = groups.map { group -> Session in
            let (machinePower, name) = power(group.calls.first?.server ?? "")
            return story(group, power: machinePower, machine: name).session
        }
        .sorted { $0.end > $1.end }
        var hint: String?
        if !sessions.contains(where: { $0.source == "agent" }) {
            hint = "Sessions here are guessed from the engine or from quiet time. Install a coding agent's reporter under Settings → Coding Agents to see tool time, waiting time and tasks as the agent saw them."
        }
        return List(days: days, sessions: Array(sessions.prefix(150)), hint: hint)
    }
}

/// Where the X-ray finds a page's requests, agent replies and the machine's power.
@MainActor
enum XRaySource {
    static func power(_ scope: MachineScope) -> (String) -> (XRay.Power?, String?) {
        var cache: [String: (XRay.Power?, String?)] = [:]
        return { server in
            if let known = cache[server] { return known }
            let machine = PhaseHistorySource.machine(scope, server: server.isEmpty ? nil : server)
            let found = (XRay.Power(machine.history), machine.name)
            cache[server] = found
            return found
        }
    }

    static func list(_ scope: MachineScope, days: Double) -> XRay.List {
        let days = min(max(days, 0.25), Double(AgentHistoryStore.keepDays))
        return XRay.list(replies: FleetStore.shared.agentReplies(scope), rows: FleetStore.shared.requests(scope), days: days,
                         power: power(scope))
    }

    static func story(_ scope: MachineScope, id: String) -> XRay.Story? {
        let groups = XRay.groups(replies: FleetStore.shared.agentReplies(scope), rows: FleetStore.shared.requests(scope),
                                 since: Date().addingTimeInterval(-Double(AgentHistoryStore.keepDays) * 86_400))
        guard let group = groups.first(where: { $0.id == id }) else { return nil }
        let (power, machine) = power(scope)(group.calls.first?.server ?? "")
        return XRay.story(group, power: power, machine: machine)
    }
}
