import Foundation

/// A stretch of the recording picked on the Machine Room's replay scrubber, told lane by lane: who sent what, how
/// it was timed, how busy the engines were, and where the tasks that ran in it spent their time (the same
/// breakdown as the Sessions page: model, tools, not seen). It is the first answer to "why was this afternoon
/// slow", and later the shape a Tuning Lab workload test copies.
///
/// A lane is one agent or client (its sessions put together). Every request carries how its timing is known:
/// measured by the engine, timed from outside (an agent's reporter or the Engine Proxy), or inferred (the engine
/// gave totals between two readings, so its send time is spread across that reading). Only sizes and times are
/// kept, never text; a tool call is only ever a wait between turns.
enum Stretch {
    /// One request in the stretch.
    struct Request: Codable, Equatable {
        /// Seconds after the stretch starts that it was sent (before it, for one that started earlier and ran on).
        var offset: Double
        /// How long it ran, where something timed it.
        var seconds: Double?
        var firstToken: Double?
        var prompt: Int
        var cached: Int
        var output: Int
        var server: String
        var model: String
        /// The session it belongs to (a sitting of one agent or client).
        var session: String
        /// "measured", "timed" or "inferred".
        var grade: String
        /// For a turn of a conversation: seconds from its end to the session's next request.
        var gapAfter: Double?
    }

    /// How many requests of a lane were timed how.
    struct Grades: Codable, Equatable {
        var measured = 0
        var timed = 0
        var inferred = 0
        var total: Int { measured + timed + inferred }
    }

    /// One task that ran in the stretch, for a link to it on the Sessions page.
    struct SlowTask: Codable, Equatable {
        var lane: String
        var link: DoctorFinding.TaskLink
        var seconds: Double
        /// "Task 4 of oh-my-pi at 14:12:03. This task took 3 min 10 s: model …"
        var title: String
        var breakdown: XRay.Breakdown
    }

    struct Lane: Codable, Equatable, Identifiable {
        /// "source|name".
        var id: String
        var name: String
        /// "agent", "engine", "quiet" or "mcp", as the Sessions page names it.
        var source: String
        /// "interactive" (turns with pauses between them) or "batch" (many requests back to back or at once).
        var kind: String
        /// Why it was called that, in a sentence.
        var why: String
        var servers: [String]
        var models: [String]
        var sessions: Int
        var tasks: Int
        var count: Int
        var grades: Grades
        /// The most of its own requests running at once, from those with a timing.
        var peak: Int
        var prompt: Int
        var cached: Int
        var output: Int
        /// The wait for the first token: the middle and the 95th percentile, where something timed it.
        var firstTokenMiddle: Double?
        var firstTokenHigh: Double?
        /// Its tasks that ran in the stretch, whole, their breakdowns added up; nil when it had none.
        var breakdown: XRay.Breakdown?
        var sentence: String
        /// Left out of the answers pages read (`summary`): the runner reads them.
        var requests: [Request]
    }

    /// How busy the engines were: as the Machine Room counted it (requests running plus waiting, every engine
    /// that reports them) and as the requests rebuilt here overlap.
    struct Busy: Codable, Equatable {
        var recordedPeak: Int?
        var recordedMiddle: Double?
        var rebuiltPeak: Int
        var rebuiltMiddle: Double
        /// nil when the room didn't count; else whether the two peaks are within a quarter of each other.
        var agrees: Bool?
        var line: String
    }

    struct Window: Codable, Equatable {
        var from: Date
        var to: Date
        var count: Int
        var lanes: [Lane]
        /// The slowest tasks that ran in the stretch, slowest first, at most `slowestShown`.
        var slowest: [SlowTask]
        var busy: Busy
        /// "14:02 to 14:32 (30 min): 214 requests in 3 lanes. The slowest task …"
        var sentence: String
        /// What the stretch can't tell, one line each.
        var notes: [String]

        /// Without the request lists, for pages.
        var summary: Window {
            var copy = self
            for index in copy.lanes.indices { copy.lanes[index].requests = [] }
            return copy
        }
    }

    static let slowestShown = 3
    /// The longest stretch that can be picked: the scrubber's day.
    static let longest: TimeInterval = 86_400

    // MARK: Building

    static func grade(_ evidence: Evidence) -> String {
        switch evidence {
        case .measured: return "measured"
        case .timed: return "timed"
        default: return "inferred"
        }
    }

    /// The link session of a story: its id without the start it ends with ("agent|omp|abc").
    static func linkSession(_ id: String) -> String {
        var parts = id.split(separator: "|", omittingEmptySubsequences: false)
        if parts.count > 1 { parts.removeLast() }
        return parts.joined(separator: "|")
    }

    /// One session: what the X-ray found and the story it tells of it.
    typealias Told = (group: XRay.Group, story: XRay.Story)

    /// The stretch from `from` to `to`: `sessions` are the Sessions page's sessions active then, `rows` the
    /// request log (for how many requests a row of totals stood for, and when the reading before it was), and
    /// `frames` the room's recording.
    static func window<Frames: RoomFrameSequence>(from: Date, to: Date, sessions: [Told], rows: [LoggedRequest],
                                                  frames: Frames) -> Window {
        let to = max(to, from.addingTimeInterval(1))
        let start = from.timeIntervalSince1970, end = to.timeIntervalSince1970

        // When each server's readings were, for spreading a row of totals across its reading.
        var readings: [String: [Double]] = [:]
        var counts: [String: Int] = [:]
        for row in rows where row.time >= start - 3600 && row.time <= end + 60 {
            readings[row.server, default: []].append(row.time)
            counts[countKey(row.server, row.model, row.time)] = max(counts[countKey(row.server, row.model, row.time)] ?? 0, row.requests)
        }
        for key in readings.keys { readings[key]?.sort() }

        var order: [String] = []
        var byLane: [String: [Told]] = [:]
        for told in sessions {
            let key = told.story.session.source + "|" + told.story.session.name
            if byLane[key] == nil { order.append(key) }
            byLane[key, default: []].append(told)
        }

        var lanes: [Lane] = []
        var slow: [SlowTask] = []
        for key in order {
            let lane = byLane[key] ?? []
            let group = lane.map(\.story)
            guard let first = group.first else { continue }
            var requests: [Request] = []
            var sessionsSeen = 0
            for story in group {
                let session = linkSession(story.session.id)
                let calls = story.calls.sorted { $0.start < $1.start }
                var added = false
                for (index, call) in calls.enumerated() {
                    let timed = call.evidence != .unknown && call.end > call.start
                    let callEnd = call.end.timeIntervalSince1970, callStart = call.start.timeIntervalSince1970
                    let inside = timed ? callEnd > start && callStart < end : callEnd >= start && callEnd <= end
                    guard inside else { continue }
                    added = true
                    var gap: Double?
                    if timed, index + 1 < calls.count {
                        let next = calls[index + 1].start.timeIntervalSince(call.end)
                        if next >= 0 { gap = next }
                    }
                    if timed {
                        requests.append(Request(offset: callStart - start, seconds: call.seconds, firstToken: call.firstToken,
                                                prompt: call.prompt, cached: call.cached, output: call.output, server: call.server,
                                                model: call.model, session: session, grade: grade(call.evidence), gapAfter: gap))
                        continue
                    }
                    // A row of totals: the requests it stood for, sent across the reading it closed.
                    let many = max(1, counts[countKey(call.server, call.model, callEnd)] ?? 1)
                    let before = readings[call.server]?.last { $0 < callEnd - 0.001 } ?? (callEnd - 10)
                    let opened = max(before, callEnd - 60)
                    let span = max(0.001, callEnd - opened)
                    for piece in 0..<many {
                        let sent = opened + span * (Double(piece) + 0.5) / Double(many)
                        requests.append(Request(offset: sent - start, seconds: nil, firstToken: nil,
                                                prompt: share(call.prompt, piece, many), cached: share(call.cached, piece, many),
                                                output: share(call.output, piece, many), server: call.server, model: call.model,
                                                session: session, grade: "inferred", gapAfter: nil))
                    }
                }
                if added { sessionsSeen += 1 }
            }

            // The tasks that ran in the stretch, whole.
            var tasks: [(story: XRay.Story, task: XRay.Task)] = []
            for story in group {
                for task in story.tasks where task.breakdown != nil
                    && task.end.timeIntervalSince1970 > start && task.start.timeIntervalSince1970 < end {
                    tasks.append((story, task))
                }
            }
            guard !requests.isEmpty || !tasks.isEmpty else { continue }
            requests.sort { $0.offset < $1.offset }

            var grades = Grades()
            for request in requests {
                switch request.grade {
                case "measured": grades.measured += 1
                case "timed": grades.timed += 1
                default: grades.inferred += 1
                }
            }
            let peak = overlap(requests).peak
            let gaps = requests.compactMap(\.gapAfter)
            let middleGap = Stats.percentile(gaps, 0.5)
            let toolTurns = group.contains { story in story.calls.contains { XRay.isTool($0.stop) } }
            let (kind, why) = classify(source: first.session.source, count: requests.count, peak: peak, middleGap: middleGap,
                                       toolTurns: toolTurns)
            let firsts = requests.compactMap(\.firstToken)
            var servers: [String] = [], models: [String] = []
            for request in requests {
                if !servers.contains(request.server) { servers.append(request.server) }
                if !models.contains(request.model) { models.append(request.model) }
            }
            let breakdown = laneBreakdown(lane, tasks: tasks.map(\.task), from: from, to: to)
            let name = first.session.name
            var sentence = "\(name): \(requests.count.formatted()) request\(requests.count == 1 ? "" : "s")"
            if let breakdown {
                let told = XRay.sentence(breakdown.seconds, breakdown.parts, serverMachine: nil, model: breakdown.modelSplit)
                let lead = tasks.count == 1 ? "1 task took" : "\(tasks.count) tasks kept it busy for"
                sentence += ". " + told.replacingOccurrences(of: "This task took", with: lead)
            } else {
                sentence += "."
            }
            lanes.append(Lane(id: key, name: name, source: first.session.source, kind: kind, why: why, servers: servers, models: models,
                              sessions: sessionsSeen, tasks: tasks.count, count: requests.count, grades: grades, peak: peak,
                              prompt: requests.map(\.prompt).reduce(0, +), cached: requests.map(\.cached).reduce(0, +),
                              output: requests.map(\.output).reduce(0, +),
                              firstTokenMiddle: Stats.percentile(firsts, 0.5), firstTokenHigh: Stats.percentile(firsts, 0.95),
                              breakdown: breakdown, sentence: sentence, requests: requests))
            for (story, task) in tasks {
                guard let breakdown = task.breakdown else { continue }
                // A batch's requests are tasks of their own: only a conversation's tasks are worth opening.
                if kind == "batch" { continue }
                let session = linkSession(story.session.id)
                slow.append(SlowTask(lane: name, link: DoctorFinding.TaskLink(session: session, start: task.start, end: task.end, number: task.id),
                                     seconds: breakdown.seconds,
                                     title: "Task \(task.id) of \(name) at \(DigDeeper.clock(task.start)). " + breakdown.sentence,
                                     breakdown: breakdown))
            }
        }
        // The busiest lanes first: the most requests, then the most time in tasks.
        lanes.sort { ($0.count, $0.breakdown?.seconds ?? 0) > ($1.count, $1.breakdown?.seconds ?? 0) }
        slow.sort { $0.seconds > $1.seconds }
        let slowest = Array(slow.prefix(slowestShown))

        let all = lanes.flatMap(\.requests)
        let busy = busyness(all, frames: frames, from: from, to: to)
        var notes: [String] = []
        for lane in lanes where lane.grades.inferred > 0 {
            notes.append("\(lane.name): \(lane.grades.inferred.formatted()) of \(lane.count.formatted()) requests have no timing of their own "
                + "(the engine gave totals between readings), so when each was sent is spread across its reading. "
                + "An agent reporter or the Engine Proxy would time each one.")
        }
        if busy.recordedPeak == nil {
            notes.append("No engine counted its running requests in the Machine Room then, so how busy it was can't be checked against the requests.")
        }
        if lanes.isEmpty {
            notes.append("No request or agent task was recorded in this stretch.")
        }
        notes.append("Only sizes and times are kept, never what was said; tool calls are only ever waits between turns.")

        let minutes = DigDeeper.duration(to.timeIntervalSince(from).rounded())
        var sentence = "\(clock(from)) to \(clock(to)) (\(minutes)): \(all.count.formatted()) request\(all.count == 1 ? "" : "s")"
            + " in \(lanes.count) lane\(lanes.count == 1 ? "" : "s")."
        if let top = slowest.first {
            sentence += " Slowest task: \(top.lane), \(DigDeeper.duration(top.seconds))."
        }
        return Window(from: from, to: to, count: all.count, lanes: lanes, slowest: slowest, busy: busy, sentence: sentence, notes: notes)
    }

    private static func countKey(_ server: String, _ model: String, _ time: Double) -> String {
        "\(server)|\(model)|\(Int((time * 10).rounded()))"
    }

    /// The `piece`th of `count` equal shares of `total`, the remainder spread over the first ones.
    static func share(_ total: Int, _ piece: Int, _ count: Int) -> Int {
        guard count > 1 else { return total }
        return total / count + (piece < total % count ? 1 : 0)
    }

    /// "interactive" or "batch", and why. Many at once with no pause, or a long run back to back from something
    /// that isn't an agent, is a batch; turns with pauses between them (for tools, or for you) are interactive.
    static func classify(source: String, count: Int, peak: Int, middleGap: Double?, toolTurns: Bool) -> (String, String) {
        if peak >= 3, (middleGap ?? 0) < 1.5 {
            return ("batch", "Up to \(peak) of its requests ran at once, with no pause between them.")
        }
        if source != "agent", !toolTurns, count >= 20, let middleGap, middleGap < 1 {
            return ("batch", "\(count) requests back to back, under a second apart.")
        }
        if toolTurns {
            return ("interactive", "Turns with pauses between them, for tools or for you.")
        }
        return ("interactive", peak > 1 ? "Mostly one request at a time, with pauses between them." : "One request at a time, with pauses between them.")
    }

    /// Where a lane's time went while any of its tasks ran: its tasks' spans put together where they overlap (a
    /// batch's requests are tasks of their own, many at once), each told by the same breakdown as a task on the
    /// Sessions page over all the lane's requests and tool calls, and added up. Each second counts once, and the
    /// time between tasks (you reading, nothing asked) isn't in it.
    static func laneBreakdown(_ lane: [Told], tasks: [XRay.Task], from: Date, to: Date) -> XRay.Breakdown? {
        guard let first = lane.first, !tasks.isEmpty else { return nil }
        var spans: [(Date, Date)] = []
        for task in tasks.sorted(by: { $0.start < $1.start }) {
            if let last = spans.last, task.start <= last.1 { spans[spans.count - 1].1 = max(last.1, task.end) } else { spans.append((task.start, task.end)) }
        }
        let calls = lane.flatMap(\.story.calls).sorted { $0.start < $1.start }
        let tools = lane.flatMap { told in told.group.tools.isEmpty ? told.story.tools.map(XRay.reporterCall) : told.group.tools }
        let gaps = lane.flatMap(\.story.gaps)
        let reported = lane.contains { told in
            !told.group.tools.isEmpty || told.group.events.contains { ["tool_start", "tool_end"].contains($0.kind ?? "") }
        }
        let parts = spans.map { span in
            XRay.breakdown(start: span.0, end: span.1, calls: calls,
                           tools: tools.filter { $0.start >= span.0.timeIntervalSince1970 - 1 && $0.start <= span.1.timeIntervalSince1970 + 1 },
                           gaps: gaps, agent: first.story.session.name, source: first.story.session.source, reported: reported)
        }
        return combined(parts)
    }

    /// Breakdowns added up: seconds and parts by key, the evidence of each part one after another.
    static func combined(_ parts: [XRay.Breakdown]) -> XRay.Breakdown? {
        guard !parts.isEmpty else { return nil }
        var seconds: [String: Double] = [:]
        var evidence: [String: [String]] = [:]
        for breakdown in parts {
            for part in breakdown.parts {
                seconds[part.key, default: 0] += part.seconds
                evidence[part.key, default: []] += part.evidence.filter { !$0.hasPrefix("and ") }
            }
        }
        let limit = XRay.Breakdown.evidenceLimit
        let joined = XRay.Breakdown.order.compactMap { key -> XRay.Breakdown.Part? in
            guard let value = seconds[key], value > 0.0005 else { return nil }
            var lines = evidence[key] ?? []
            if lines.count > limit { lines = Array(lines.prefix(limit)) + ["and \(lines.count - limit) more"] }
            return XRay.Breakdown.Part(key: key, label: XRay.Breakdown.labels[key] ?? key, seconds: value, evidence: lines)
        }
        let whole = parts.map(\.seconds).reduce(0, +)
        var split: XRay.Breakdown.ModelSplit?
        for found in parts.compactMap(\.modelSplit) {
            var sum = split ?? XRay.Breakdown.ModelSplit(start: 0, writing: 0, frozen: 0, unsplit: 0, cancelled: 0, failed: 0)
            sum.start += found.start
            sum.writing += found.writing
            sum.frozen += found.frozen
            sum.unsplit += found.unsplit
            sum.cancelled += found.cancelled
            sum.failed += found.failed
            split = sum
        }
        var watching: [String] = []
        for line in parts.map(\.watching) where !watching.contains(line) { watching.append(line) }
        return XRay.Breakdown(seconds: whole, parts: joined, sentence: XRay.sentence(whole, joined, serverMachine: nil, model: split),
                              watching: watching.prefix(3).joined(separator: " "), missing: parts.compactMap(\.missing).first,
                              modelSplit: split)
    }

    /// The most requests running at once and the usual number while any ran, from those with a timing, weighted by
    /// how long each count lasted.
    static func overlap(_ requests: [Request]) -> (peak: Int, middle: Double) {
        var edges: [(Double, Int)] = []
        for request in requests {
            guard let seconds = request.seconds, seconds > 0 else { continue }
            edges.append((request.offset, 1))
            edges.append((request.offset + seconds, -1))
        }
        // Ends before starts at the same moment, so back-to-back requests don't count as overlapping.
        edges.sort { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }
        var running = 0, peak = 0
        var spans: [(Double, Double)] = []
        for (index, edge) in edges.enumerated() {
            running += edge.1
            peak = max(peak, running)
            if index + 1 < edges.count, running > 0 {
                let length = edges[index + 1].0 - edge.0
                if length > 0 { spans.append((Double(running), length)) }
            }
        }
        return (peak, weightedMiddle(spans))
    }

    /// The value that half of the time was spent at or under.
    static func weightedMiddle(_ spans: [(value: Double, length: Double)]) -> Double {
        let total = spans.map(\.length).reduce(0, +)
        guard total > 0 else { return 0 }
        var seen = 0.0
        for span in spans.sorted(by: { $0.value < $1.value }) {
            seen += span.length
            if seen >= total / 2 { return span.value }
        }
        return spans.map(\.value).max() ?? 0
    }

    static func busyness<Frames: RoomFrameSequence>(_ requests: [Request], frames: Frames, from: Date, to: Date) -> Busy {
        let rebuilt = overlap(requests)
        var spans: [(Double, Double)] = []
        var peak: Int?
        var index = frames.lastPosition(atOrBefore: from) ?? frames.startIndex
        while index < frames.endIndex, frames.at(index) < to {
            let frame = frames[index]
            let begins = max(frame.at, from)
            let ends = index + 1 < frames.endIndex ? min(frames.at(index + 1), to) : to
            let counted = frame.facilities.filter { $0.active != nil }
            if !counted.isEmpty, ends > begins {
                let value = counted.map { ($0.active ?? 0) + ($0.waiting ?? 0) }.reduce(0, +)
                peak = max(peak ?? 0, value)
                if value > 0 { spans.append((Double(value), ends.timeIntervalSince(begins))) }
            }
            index += 1
        }
        let middle = peak.map { _ in weightedMiddle(spans) }
        var agrees: Bool?
        if let peak, peak > 0 {
            agrees = abs(Double(rebuilt.peak - peak)) <= max(1, Double(peak) * 0.25)
        } else if let peak, peak == 0 {
            agrees = rebuilt.peak <= 1
        }
        var line: String
        if let peak, let middle {
            line = "The Machine Room counted at most \(peak) request\(peak == 1 ? "" : "s") running or waiting at once"
                + (middle > 0 ? " (\(format(middle)) most of the time while busy)" : "")
                + "; the timed requests here overlap at most \(rebuilt.peak)"
                + (rebuilt.middle > 0 ? " (\(format(rebuilt.middle)) most of the time)." : ".")
            if agrees == false {
                let untimed = requests.filter { $0.seconds == nil }.count
                line += untimed > 0
                    ? " They differ, mostly because \(untimed.formatted()) request\(untimed == 1 ? " has" : "s have") no timing of its own."
                    : " They differ: some requests the engines counted were sent by something no reporter or proxy saw."
            }
        } else {
            line = "The timed requests here overlap at most \(rebuilt.peak)" + (rebuilt.middle > 0 ? " (\(format(rebuilt.middle)) most of the time)." : ".")
        }
        return Busy(recordedPeak: peak, recordedMiddle: middle, rebuiltPeak: rebuilt.peak, rebuiltMiddle: rebuilt.middle, agrees: agrees, line: line)
    }

    private static func format(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    static func clock(_ date: Date) -> String { ChangeWatch.clock(date) }
}

/// Where a picked stretch's sessions, requests and recording come from: every machine this one can see.
@MainActor
enum StretchSource {
    /// `frames: false` leaves out the replay's recording (the busy counts it would check against): for the Doctor,
    /// which asks every two minutes and needs only the lanes.
    static func window(from: Date, to: Date, now: Date = Date(), frames: Bool = true) -> Stretch.Window {
        let to = min(to, now), from = max(min(from, to.addingTimeInterval(-1)), to.addingTimeInterval(-Stretch.longest))
        let start = from.timeIntervalSince1970, end = to.timeIntervalSince1970
        // A session is told from a sitting's break before the stretch (`XRay.groups` looks that far back).
        let reach = start - XRay.sittingBreak - 600
        let replies = FleetStore.shared.agentReplies(.all, since: reach), rows = FleetStore.shared.requests(.all, since: reach)
        let groups = XRay.groups(replies: replies, rows: rows, since: from).filter { group in
            group.calls.contains { $0.end.timeIntervalSince1970 >= start && $0.start.timeIntervalSince1970 <= end }
                || group.tools.contains { ($0.end ?? $0.start) >= start && $0.start <= end }
        }
        let sessions = groups.map { group -> Stretch.Told in
            let agentMachine = group.events.compactMap(\.machine).last ?? ""
            let places = ToolServerStore.shared.places(agent: group.name, agentMachine: agentMachine, address: nil)
            return (group, XRay.story(group, places: places))
        }
        let near = rows.filter { $0.time >= start - 3600 && $0.time <= end + 60 }
        guard frames else { return Stretch.window(from: from, to: to, sessions: sessions, rows: near, frames: [RoomFrame]()) }
        return Stretch.window(from: from, to: to, sessions: sessions, rows: near, frames: RoomReplayStore.shared.frames(now: now))
    }
}
