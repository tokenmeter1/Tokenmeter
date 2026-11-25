import Foundation

/// A Tuning Lab workload test: a stretch picked on the Machine Room's replay (`Stretch.Window`) sent again to a
/// server with synthetic text, keeping what made it what it was: when each request came, how big it was and how
/// much of it the engine had cached, and how many ran at once. A conversation's turns go turn by turn (the next
/// one waits for the reply and the pause that followed it, as an agent would); a batch goes on its clock. Nothing
/// it sends is real: no text of yours, no tool calls, no tools. What it can't copy is listed with every run.
///
/// It answers questions like "would fewer parallel slots protect my chats during the nightly batch?": run it,
/// change one thing (or cap the batch, which needs no restart), run it again, compare.

/// One request of a workload, as it will be sent.
struct WorkloadCall: Codable, Equatable, Sendable {
    /// Its lane (index into the plan's lanes) and session; `turn` counts the session's requests from 0.
    var lane: Int
    var session: String
    var turn: Int
    /// Seconds after the start that it was sent in the stretch.
    var offset: Double
    /// How long it took then, where it was timed, and the pause after it before the session's next request.
    var seconds: Double?
    var gapAfter: Double?
    var prompt: Int
    var cached: Int
    var output: Int
    /// Sent turn by turn (a conversation) rather than on the clock.
    var chat: Bool
}

struct WorkloadPlan: Codable, Equatable {
    struct Lane: Codable, Equatable {
        var id: String
        var name: String
        var kind: String
        var requests: Int
        var sessions: Int
        var grades: Stretch.Grades
        /// How it went in the stretch: the wait for the first token (middle and slowest 5%), the share of the
        /// prompt the engine had cached, and the most of its requests at once.
        var firstMiddle: Double?
        var firstHigh: Double?
        var cachedShare: Double?
        var peak: Int
    }

    /// The stretch copied (no longer than `longest`), and the one picked.
    var from: Date
    var to: Date
    var pickedFrom: Date
    var pickedTo: Date
    var lanes: [Lane]
    var requests: Int
    var prompt: Int
    var output: Int
    /// The most requests the room counted at once in the stretch, and as its requests overlap.
    var recordedPeak: Int?
    var rebuiltPeak: Int
    /// Said when the stretch was cut to its busiest part, or prompts cut to fit the context.
    var notes: [String]
    /// What the test can't reproduce, the most telling first.
    var cannot: [String]
    /// The requests in order of their time in the stretch; left out of the answers pages read.
    var calls: [WorkloadCall]

    var seconds: Double { to.timeIntervalSince(from) }
    var summary: WorkloadPlan {
        var copy = self
        copy.calls = []
        return copy
    }

    /// The longest stretch copied at real speed, and the most requests.
    static let longest: TimeInterval = 1800
    static let most = 2000

    /// The plan for `window` (with its requests): the lanes in `only` (all when nil), cut to its busiest
    /// `longest` seconds, prompts held inside `context`.
    static func make(_ window: Stretch.Window, only: Set<String>? = nil, context: Int?) -> WorkloadPlan {
        var notes: [String] = []
        let lanes = window.lanes.filter { only?.contains($0.id) ?? true }
        let all = lanes.flatMap(\.requests).map(\.offset).sorted()
        var start = 0.0, span = window.to.timeIntervalSince(window.from)
        if span > longest, !all.isEmpty {
            // The busiest `longest` seconds: the start that holds the most requests.
            var best = (start: all[0], count: 0)
            var tail = 0
            for (head, offset) in all.enumerated() {
                while all[tail] < offset - longest { tail += 1 }
                let count = head - tail + 1
                if count > best.count { best = (max(0, offset - longest), count) }
            }
            start = min(best.start, max(0, span - longest))
            span = longest
            notes.append("The stretch was longer than \(Int(longest / 60)) minutes, so its busiest \(Int(longest / 60)) minutes are copied: "
                + "\(Stretch.clock(window.from.addingTimeInterval(start))) to \(Stretch.clock(window.from.addingTimeInterval(start + span))).")
        }
        let cap = promptCap(context)
        var trimmed = 0
        var calls: [WorkloadCall] = []
        var planLanes: [Lane] = []
        for (index, lane) in lanes.enumerated() {
            let chat = lane.kind == "interactive"
            var turns: [String: Int] = [:]
            var kept = 0
            for request in lane.requests where request.offset >= start - (request.seconds ?? 0) && request.offset < start + span {
                guard calls.count < most else { break }
                let output = min(max(request.output, 16), 4096)
                var prompt = max(request.prompt, 32)
                if prompt + output > cap { prompt = max(32, cap - output); trimmed += 1 }
                let turn = turns[request.session, default: 0]
                turns[request.session] = turn + 1
                calls.append(WorkloadCall(lane: index, session: request.session, turn: turn, offset: max(0, request.offset - start),
                                          seconds: request.seconds, gapAfter: request.gapAfter, prompt: prompt,
                                          cached: min(request.cached, prompt), output: output, chat: chat))
                kept += 1
            }
            let prompts = lane.requests.map(\.prompt).reduce(0, +)
            planLanes.append(Lane(id: lane.id, name: lane.name, kind: lane.kind, requests: kept, sessions: turns.count, grades: lane.grades,
                                  firstMiddle: lane.firstTokenMiddle, firstHigh: lane.firstTokenHigh,
                                  cachedShare: prompts > 0 ? Double(lane.requests.map(\.cached).reduce(0, +)) / Double(prompts) : nil,
                                  peak: lane.peak))
        }
        calls.sort { $0.offset < $1.offset }
        if calls.count >= most { notes.append("Only the first \(most.formatted()) requests are sent.") }
        if trimmed > 0 {
            notes.append("\(trimmed.formatted()) prompt\(trimmed == 1 ? " was" : "s were") cut to \(cap.formatted()) tokens to fit the server's context.")
        }
        return WorkloadPlan(from: window.from.addingTimeInterval(start), to: window.from.addingTimeInterval(start + span),
                            pickedFrom: window.from, pickedTo: window.to, lanes: planLanes, requests: calls.count,
                            prompt: calls.map(\.prompt).reduce(0, +), output: calls.map(\.output).reduce(0, +),
                            recordedPeak: window.busy.recordedPeak, rebuiltPeak: window.busy.rebuiltPeak, notes: notes,
                            cannot: cannot(window, lanes: planLanes), calls: calls)
    }

    /// The caps for the slots question: the batch lanes `asked` names, or each batch lane at half the most it ran at
    /// once. nil when the plan has no chat to protect or no batch that ran more than one at a time.
    static func slotCaps(_ plan: WorkloadPlan, asked: [String: Int]) -> [String: Int]? {
        let batches = plan.lanes.filter { $0.kind == "batch" && $0.requests > 0 }
        guard plan.lanes.contains(where: { $0.kind != "batch" && $0.requests > 0 }), !batches.isEmpty else { return nil }
        var caps: [String: Int] = [:]
        for lane in batches {
            if let most = asked[lane.id], most > 0 { caps[lane.id] = most } else if lane.peak > 1 { caps[lane.id] = max(1, lane.peak / 2) }
        }
        return caps.isEmpty ? nil : caps
    }

    /// The longest prompt with its answer that fits the context; 32k where the context isn't known.
    static func promptCap(_ context: Int?) -> Int {
        guard let context, context > 0 else { return 32_000 }
        return max(256, context - 64)
    }

    /// What a workload test can't reproduce, the most telling for this stretch first.
    static func cannot(_ window: Stretch.Window, lanes: [Lane]) -> [String] {
        var first: [String] = [], rest: [String] = []
        let cached = lanes.contains { ($0.cachedShare ?? 0) >= 0.3 }
        let cache = "Cache reuse: the engine's cache then held your real prefixes, and what it kept or dropped can't be copied. Each conversation here grows a synthetic prefix of the sizes recorded, so the engine can reuse it; the result says how much it did against the stretch."
        if cached { first.append(cache) } else { rest.append(cache) }
        let inferred = lanes.filter { $0.grades.inferred > 0 }.map(\.name)
        if !inferred.isEmpty {
            first.append("When \(inferred.joined(separator: ", "))'s requests were sent: they had no timing of their own, so they are spread across each reading.")
        }
        rest.append("The cache at the start: whatever was cached before the stretch is gone, so the first minute is colder than it was.")
        rest.append("The text: prompts were code, tool answers and talk; here they are filler words of the same token counts.")
        rest.append("The answers: their length is kept, but the model is asked to count, which a draft model guesses far better than real text, so speculative decoding looks better than it was.")
        rest.append("Thinking: an answer's thinking and its text are counted together.")
        rest.append("Tool calls: never sent again. The time a tool took is only a pause before the next turn, so no tool host is loaded.")
        rest.append("Everything else on the machine then: builds, browsers, other apps.")
        rest.append("Models loaded or swapped during the stretch: the test runs against the model loaded now.")
        rest.append("Where requests came from: they all go from this machine, so requests that came from other machines lose their trip over the network.")
        rest.append("Cancelled requests: every request is read to its end.")
        return first + rest
    }
}

/// What a workload test started now would send (`GET /lab/workload/preview`): the plan without its requests, what
/// could make the figures unreliable, and the server's settings with what changed since its last run.
struct WorkloadPreview: Encodable {
    var plan: WorkloadPlan
    var checks: [String]
    var settings: LabPreview
}

// MARK: - Text

/// The text of a workload request: the same filler words as the batch test, cut to size. A conversation's turns
/// all start with that conversation's own tag and words, so each turn begins with the one before it, as a real
/// conversation does, and the engine can reuse it from its cache. A batch's requests share a prefix as long as its
/// usual cached part, then go their own way.
enum WorkloadText {
    static func text(_ call: WorkloadCall, run: String, laneID: String) -> String {
        let task = "\n\nIgnore the text above. Count upward from 1, one number per line, and keep going until you are stopped."
        if call.chat {
            return "Lab workload \(run)-\(stable(call.session)).\n\n" + LabPrompt.filler(tokens: max(0, call.prompt - 40)) + task
        }
        let shared = min(call.cached, max(0, call.prompt - 60))
        return "Lab workload \(run)-\(stable(laneID)).\n\n" + LabPrompt.filler(tokens: shared)
            + "\n\nPart \(run)-\(stable(call.session))-\(call.turn)-\(Int(call.offset * 1000)).\n\n"
            + LabPrompt.filler(tokens: max(0, call.prompt - shared - 60)) + task
    }

    /// A short number for a name, the same in every run (Swift's own hashes change from one launch to the next).
    static func stable(_ name: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in name.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return hash % 100_000
    }
}

// MARK: - Running

/// Lets at most `limit` requests through at once; `open` lets everyone through (a run stopping).
actor WorkloadGate {
    private var limit: Int
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ limit: Int) { self.limit = max(1, limit) }

    func enter() async {
        if running < limit { running += 1; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func leave() {
        if !waiting.isEmpty { waiting.removeFirst().resume() } else { running = max(0, running - 1) }
    }

    func open() {
        limit = Int.max
        let all = waiting
        waiting = []
        running += all.count
        all.forEach { $0.resume() }
    }
}

/// What came back, and whether the run was stopped and why.
actor WorkloadTally {
    private(set) var outcomes: [WorkloadRunner.Outcome] = []
    private(set) var stopped: String?
    private(set) var chainsDone = 0

    func add(_ outcome: WorkloadRunner.Outcome) -> Int {
        outcomes.append(outcome)
        return outcomes.count
    }
    func stop(_ reason: String) { if stopped == nil { stopped = reason } }
    func chainDone() { chainsDone += 1 }
}

enum WorkloadRunner {
    struct Outcome: Sendable, Equatable {
        /// Index into the plan's calls, and seconds after the start that it was sent.
        var call: Int
        var sent: Double
        var sample: LabSample
    }

    /// Sends `calls`: each conversation's turns one after another (the next after the reply and its recorded
    /// pause), everything else at its time. `caps` holds lanes to at most so many at once; `most` holds the whole
    /// run. `scale` stretches the clock (1 is real time; tests run faster). `stop` is asked every two seconds
    /// and ends the run with its reason.
    static func run(_ calls: [WorkloadCall], caps: [Int: Int], most: Int = LabMath.mostAtOnce, scale: Double = 1,
                    send: @escaping @Sendable (WorkloadCall) async -> LabSample,
                    stop: @escaping @Sendable () async -> String?,
                    done: @escaping @Sendable (Int) async -> Void) async -> (outcomes: [Outcome], stopped: String?) {
        // Chains: a conversation's turns in order, every other request alone.
        var chains: [[Int]] = []
        var bySession: [String: Int] = [:]
        for (index, call) in calls.enumerated() {
            if call.chat {
                let key = "\(call.lane)|\(call.session)"
                if let chain = bySession[key] { chains[chain].append(index); continue }
                bySession[key] = chains.count
            }
            chains.append([index])
        }
        let everyone = WorkloadGate(most)
        var laneGates: [Int: WorkloadGate] = [:]
        for (lane, cap) in caps where cap > 0 { laneGates[lane] = WorkloadGate(cap) }
        let gates = laneGates
        let tally = WorkloadTally()
        let start = Date()
        let count = chains.count
        func now() -> Double { Date().timeIntervalSince(start) / scale }
        func wait(until due: Double) async {
            let left = (due - now()) * scale
            if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)) }
        }
        func halt(_ reason: String) async {
            await tally.stop(reason)
            await everyone.open()
            for gate in gates.values { await gate.open() }
        }

        await withTaskGroup(of: Void.self) { group in
            for chain in chains {
                group.addTask {
                    var ended: Double?
                    for (position, index) in chain.enumerated() {
                        let call = calls[index]
                        var due = call.offset
                        if position > 0, let ended {
                            // Turn by turn: the pause that followed the last reply, after this reply ended.
                            let before = calls[chain[position - 1]]
                            let pause = before.gapAfter ?? max(0, call.offset - before.offset - (before.seconds ?? 0))
                            due = ended + pause
                        }
                        await wait(until: due)
                        let halted = (await tally.stopped) != nil
                        if Task.isCancelled || halted { break }
                        if let gate = gates[call.lane] { await gate.enter() }
                        await everyone.enter()
                        let sent = now()
                        let stoppedNow = (await tally.stopped) != nil
                        let sample: LabSample
                        if !stoppedNow && !Task.isCancelled { sample = await send(call) } else { sample = LabSample(start: Date(), total: 0, error: "Stopped.") }
                        await everyone.leave()
                        if let gate = gates[call.lane] { await gate.leave() }
                        if sample.error == "Stopped." { break }
                        ended = now()
                        let total = await tally.add(Outcome(call: index, sent: sent, sample: sample))
                        await done(total)
                    }
                    await tally.chainDone()
                }
            }
            // The watch: asks `stop` every two seconds (of the stretch's clock) until every chain is done.
            group.addTask {
                while await tally.chainsDone < count {
                    if Task.isCancelled { await halt("Stopped."); return }
                    if let reason = await stop() { await halt(reason); return }
                    try? await Task.sleep(nanoseconds: UInt64(max(0.02, 2 * scale) * 1_000_000_000))
                }
            }
        }
        return (await tally.outcomes.sorted { $0.call < $1.call }, await tally.stopped)
    }
}

// MARK: - Results

struct WorkloadRun: Codable, Equatable, Identifiable {
    struct LaneResult: Codable, Equatable {
        var id: String
        var name: String
        var kind: String
        var planned: Int
        var sent: Int
        var failed: Int
        /// The wait for the first token and the whole request: middle and slowest 5%, in seconds.
        var firstMiddle: Double?
        var firstHigh: Double?
        var totalMiddle: Double?
        var totalHigh: Double?
        /// From the first request sent to the last answer, in seconds.
        var span: Double?
        /// The share of the prompt the engine had cached, and as it was in the stretch.
        var cachedShare: Double?
        var recordedCachedShare: Double?
        var recordedFirstMiddle: Double?
        var recordedFirstHigh: Double?
        /// The most of its requests running at once.
        var peak: Int
        var sentence: String
    }

    /// One way the test compares with the stretch it copied.
    struct Fidelity: Codable, Equatable {
        var label: String
        var stretch: String
        var test: String
        /// "close", "off" or "unknown".
        var verdict: String
    }

    var id = UUID().uuidString
    var started: Date
    var finished: Date
    var server: String
    var engine: String
    var model: String
    /// The connected machine the server runs on, by name; nil for this machine's.
    var machine: String?
    var plan: WorkloadPlan
    var note: String?
    /// Lanes held to at most so many requests at once by the lab ("batch cap"), by lane id.
    var caps: [String: Int]?
    /// The server's settings when it ran, for comparing runs (`LabSettings`), and what changed since the last.
    var settings: [LabSetting]?
    var changes: [LabChange]?
    var lanes: [LaneResult]
    var fidelity: [Fidelity]
    var stopped: String?
    var energyWh: Double?
    var noisy: [String]
    var sentence: String
    /// Runs of one slots question share `pair`; `role` is "as is" or "capped".
    var pair: String? = nil
    var role: String? = nil

    var seconds: Double { finished.timeIntervalSince(started) }

    /// The figures of a run: each lane's waits and spans against the stretch, and how faithful the copy was.
    static func lanes(_ plan: WorkloadPlan, outcomes: [WorkloadRunner.Outcome]) -> [LaneResult] {
        plan.lanes.enumerated().map { index, lane in
            let mine = outcomes.filter { plan.calls.indices.contains($0.call) && plan.calls[$0.call].lane == index }
            let good = mine.filter { !$0.sample.failed }
            let firsts = good.compactMap(\.sample.firstToken)
            let totals = good.map(\.sample.total)
            let prompt = good.map(\.sample.prompt).reduce(0, +)
            let span: Double? = mine.isEmpty ? nil : (mine.map { $0.sent + $0.sample.total }.max() ?? 0) - (mine.map(\.sent).min() ?? 0)
            let peak = Stretch.overlap(mine.map {
                Stretch.Request(offset: $0.sent, seconds: $0.sample.total, firstToken: nil, prompt: 0, cached: 0, output: 0, server: "",
                                model: "", session: "", grade: "timed", gapAfter: nil)
            }).peak
            var result = LaneResult(id: lane.id, name: lane.name, kind: lane.kind, planned: lane.requests, sent: mine.count,
                                    failed: mine.count - good.count,
                                    firstMiddle: Stats.percentile(firsts, 0.5), firstHigh: Stats.percentile(firsts, 0.95),
                                    totalMiddle: Stats.percentile(totals, 0.5), totalHigh: Stats.percentile(totals, 0.95), span: span,
                                    cachedShare: prompt > 0 ? Double(good.map(\.sample.cached).reduce(0, +)) / Double(prompt) : nil,
                                    recordedCachedShare: lane.cachedShare, recordedFirstMiddle: lane.firstMiddle,
                                    recordedFirstHigh: lane.firstHigh, peak: peak, sentence: "")
            result.sentence = sentence(result)
            return result
        }
    }

    static func sentence(_ lane: LaneResult) -> String {
        var text = "\(lane.name) (\(lane.kind == "batch" ? "batch" : "chat")): \(lane.sent.formatted()) of \(lane.planned.formatted()) sent"
        if lane.failed > 0 { text += ", \(lane.failed.formatted()) failed" }
        if let middle = lane.firstMiddle, let high = lane.firstHigh {
            text += "; first token \(DigDeeper.duration(middle)) middle, \(DigDeeper.duration(high)) slowest 5%"
            if let then = lane.recordedFirstMiddle, let thenHigh = lane.recordedFirstHigh {
                text += " (in the stretch \(DigDeeper.duration(then)) and \(DigDeeper.duration(thenHigh)))"
            }
        }
        if lane.kind == "batch", let span = lane.span { text += "; all done in \(DigDeeper.duration(span))" }
        return text + "."
    }

    static func fidelity(_ plan: WorkloadPlan, lanes: [LaneResult], outcomes: [WorkloadRunner.Outcome]) -> [Fidelity] {
        var rows: [Fidelity] = []
        let sent = outcomes.count
        rows.append(Fidelity(label: "Requests", stretch: plan.requests.formatted(), test: sent.formatted(),
                             verdict: sent == plan.requests ? "close" : "off"))
        let peak = Stretch.overlap(outcomes.map {
            Stretch.Request(offset: $0.sent, seconds: $0.sample.total, firstToken: nil, prompt: 0, cached: 0, output: 0, server: "", model: "",
                            session: "", grade: "timed", gapAfter: nil)
        }).peak
        // The room's count where it saw any; servers it doesn't count (or a stretch it didn't record) are rebuilt
        // from the requests' times.
        let counted = plan.recordedPeak.flatMap { $0 > 0 ? $0 : nil }
        let recorded = counted ?? plan.rebuiltPeak
        rows.append(Fidelity(label: "Most at once", stretch: "\(recorded)" + (counted == nil ? " (rebuilt)" : " (Machine Room)"),
                             test: "\(peak)", verdict: abs(Double(peak - recorded)) <= max(1, Double(recorded) * 0.25) ? "close" : "off"))
        for lane in lanes {
            guard let then = lane.recordedCachedShare else { continue }
            let now = lane.cachedShare
            rows.append(Fidelity(label: "\(lane.name): prompt cached", stretch: percent(then), test: now.map(percent) ?? "not reported",
                                 verdict: now.map { abs($0 - then) <= 0.15 ? "close" : "off" } ?? "unknown"))
        }
        let prompt = outcomes.map(\.sample.prompt).reduce(0, +)
        rows.append(Fidelity(label: "Prompt tokens", stretch: plan.prompt.formatted(), test: prompt > 0 ? prompt.formatted() : "not reported",
                             verdict: prompt == 0 ? "unknown" : abs(Double(prompt - plan.prompt)) <= Double(plan.prompt) * 0.15 ? "close" : "off"))
        return rows
    }

    private static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }

    static func headline(_ lanes: [LaneResult], stopped: String?) -> String {
        let told = lanes.filter { $0.sent > 0 }.map(\.sentence).joined(separator: " ")
        return (stopped.map { "Stopped: \($0) " } ?? "") + (told.isEmpty ? "Nothing was sent." : told)
    }
}

/// The figures that matter for the question "did the batch slow the chats": the chats' slowest first tokens and
/// the batch's span, run against run. `a` is the earlier.
/// GET /lab/workloads: the workload tests, for viewers that may read them but not the rest of the lab.
struct WorkloadList: Codable, Equatable {
    var workloads: [WorkloadRun]
}

struct WorkloadComparison: Codable, Equatable {
    struct Row: Codable, Equatable {
        var lane: String
        var label: String
        var a: Double
        var b: Double
        /// "better", "worse" or "same".
        var verdict: String
    }
    var a: String
    var b: String
    var rows: [Row]
    var headline: String
    var warnings: [String]
    /// The slots question answered, when B capped a batch that A didn't.
    var answer: String?

    static func make(_ a: WorkloadRun, _ b: WorkloadRun) -> WorkloadComparison {
        var rows: [Row] = []
        var warnings: [String] = []
        if a.plan.from != b.plan.from || a.plan.requests != b.plan.requests { warnings.append("The two runs copied different stretches.") }
        if a.server != b.server { warnings.append("The two runs went to different servers.") }
        for lane in a.lanes {
            guard let other = b.lanes.first(where: { $0.id == lane.id }) else { continue }
            func add(_ label: String, _ x: Double?, _ y: Double?) {
                guard let x, let y, x > 0 else { return }
                // Lower is better for every figure here; a gap under a tenth is no change worth naming.
                let change = (y - x) / x
                rows.append(Row(lane: lane.name, label: label, a: x, b: y, verdict: abs(change) < 0.1 ? "same" : change < 0 ? "better" : "worse"))
            }
            if lane.kind == "batch" {
                add("All done in", lane.span, other.span)
            } else {
                add("First token, slowest 5%", lane.firstHigh, other.firstHigh)
                add("First token, middle", lane.firstMiddle, other.firstMiddle)
            }
        }
        var parts: [String] = []
        for row in rows where row.verdict != "same" {
            parts.append("\(row.lane)'s \(row.label.lowercased()) went from \(DigDeeper.duration(row.a)) to \(DigDeeper.duration(row.b))")
        }
        let headline = parts.isEmpty ? "No figure moved by a tenth or more." : parts.joined(separator: "; ") + "."
        return WorkloadComparison(a: a.id, b: b.id, rows: rows, headline: headline, warnings: warnings, answer: answer(a, b, rows: rows))
    }

    /// The slots question answered, when `b` capped a batch that `a` didn't: whether the chats' slowest first tokens
    /// came down, and what the batch paid for it.
    static func answer(_ a: WorkloadRun, _ b: WorkloadRun, rows: [Row]) -> String? {
        guard (a.caps ?? [:]).isEmpty, let caps = b.caps, !caps.isEmpty else { return nil }
        let capped = caps.sorted { $0.key < $1.key }.map { id, most in (b.lanes.first { $0.id == id }?.name ?? id) + " at \(most) at once" }
            .joined(separator: " and ")
        let chats = rows.filter { $0.label == "First token, slowest 5%" }
        let batches = rows.filter { $0.label == "All done in" }
        guard !chats.isEmpty else { return nil }
        let helped = chats.filter { $0.verdict == "better" }
        func change(_ row: Row) -> String { "\(row.lane)'s from \(DigDeeper.duration(row.a)) to \(DigDeeper.duration(row.b))" }
        var text: String
        if helped.count == chats.count {
            text = "Yes: capping \(capped) brought the chats' slowest first tokens down (" + helped.map(change).joined(separator: "; ") + ")"
        } else if helped.isEmpty {
            let worse = chats.filter { $0.verdict == "worse" }
            text = "No: capping \(capped) didn't bring the chats' slowest first tokens down"
                + (worse.isEmpty ? "" : " (" + worse.map(change).joined(separator: "; ") + ")")
        } else {
            text = "Partly: capping \(capped) helped " + helped.map(change).joined(separator: "; ") + " but not the other chats"
        }
        if let batch = batches.first {
            let longer = batch.b - batch.a
            text += abs(longer) < max(1, batch.a * 0.1) ? ", and the batch finished in about the same time."
                : longer > 0 ? ", and the batch took \(DigDeeper.duration(longer)) longer (\(DigDeeper.duration(batch.a)) to \(DigDeeper.duration(batch.b)))."
                : ", and the batch even finished \(DigDeeper.duration(-longer)) sooner."
        } else {
            text += "."
        }
        return text + " Fewer parallel slots on the server itself would do much the same for every client, not only the lab's."
    }
}
