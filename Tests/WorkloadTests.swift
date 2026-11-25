import Foundation

/// Workload tests: the lab's own requests taken out of what engines count (and only those), a stretch made into
/// a plan, its synthetic text, the runner sending chats turn by turn and a batch on the clock, and two runs compared.
extension Tests {
    static func workload() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

        // MARK: The ledger
        var ledger = LabLedger()
        let one = ledger.begin(server: "localhost:8080", prompt: 1000, output: 100, at: at(0))
        ledger.finish(one, prompt: 1010, cached: 0, output: 100, at: at(5))
        let two = ledger.begin(server: "localhost:8080", prompt: 4000, output: 200, at: at(1))
        ledger.finish(two, prompt: 4000, cached: 1000, output: 200, at: at(8))
        expect(ledger.owes("localhost:8080") && !ledger.owes("localhost:9000"), "notes only the server it sent to")
        // Your own request at the same time, a different size: yours.
        let yours = ledger.take(.log, server: "localhost:8080", requests: 1, prompt: 20_000, cached: 0, output: 900, at: at(6))
        equal(yours?.prompt, 20_000, "a request of yours stays")
        equal(yours?.mixed, false, "and isn't mixed")
        // The lab's request, as the log counts it: dropped, once per store.
        expect(ledger.take(.log, server: "localhost:8080", requests: 1, prompt: 1012, cached: 0, output: 100, at: at(6)) == nil,
               "the lab's own request is dropped from the log")
        expect(ledger.take(.usage, server: "localhost:8080", requests: 1, prompt: 1012, cached: 0, output: 100, at: at(6)) == nil,
               "and from Usage, separately")
        equal(ledger.take(.log, server: "localhost:8080", requests: 1, prompt: 1012, cached: 0, output: 100, at: at(7))?.prompt, 1012,
              "a second request of the same size is yours: the lab's was taken already")
        // Totals: the lab's other request comes out of a reading of three, the rest is yours with its timings mixed.
        let totals = ledger.take(.log, server: "localhost:8080", requests: 3, prompt: 9000, cached: 2000, output: 700, at: at(10))
        equal(totals?.requests, 2, "two of the three were yours")
        equal(totals?.prompt, 5000, "the lab's 4,000 prompt tokens taken out")
        equal(totals?.cached, 1000, "and its cached 1,000")
        equal(totals?.output, 500, "and its 200 written")
        equal(totals?.mixed, true, "a row the lab shared")
        ledger.prune(at(10))
        equal(ledger.sent.count, 1, "a request both stores took is forgotten")
        ledger.prune(at(400))
        equal(ledger.sent.count, 0, "and one that ended long ago")

        // MARK: A plan from a stretch
        func request(_ offset: Double, _ seconds: Double, session: String, prompt: Int, cached: Int, output: Int, gap: Double? = nil) -> Stretch.Request {
            Stretch.Request(offset: offset, seconds: seconds, firstToken: 1, prompt: prompt, cached: cached, output: output, server: "localhost:8080",
                            model: "m", session: session, grade: "timed", gapAfter: gap)
        }
        func lane(_ id: String, kind: String, _ requests: [Stretch.Request]) -> Stretch.Lane {
            Stretch.Lane(id: id, name: String(id.split(separator: "|").last ?? ""), source: "agent", kind: kind, why: "", servers: ["localhost:8080"],
                         models: ["m"], sessions: Set(requests.map(\.session)).count, tasks: 1, count: requests.count,
                         grades: Stretch.Grades(measured: 0, timed: requests.count, inferred: 0), peak: kind == "batch" ? 4 : 1,
                         prompt: requests.map(\.prompt).reduce(0, +), cached: requests.map(\.cached).reduce(0, +),
                         output: requests.map(\.output).reduce(0, +), firstTokenMiddle: 1, firstTokenHigh: 2, breakdown: nil, sentence: "",
                         requests: requests)
        }
        let chatRequests = [request(0, 2, session: "s1", prompt: 9000, cached: 0, output: 100, gap: 3),
                            request(5, 2, session: "s1", prompt: 9500, cached: 9000, output: 100, gap: 3),
                            request(10, 2, session: "s1", prompt: 10_000, cached: 9500, output: 100)]
        let batchRequests = (0..<8).map { request(Double($0 / 4) * 4, 4, session: "b\($0)", prompt: 2000, cached: 1500, output: 300) }
        let window = Stretch.Window(from: at(0), to: at(60), count: 11,
                                    lanes: [lane("agent|chatty", kind: "interactive", chatRequests), lane("engine|nightly", kind: "batch", batchRequests)],
                                    slowest: [], busy: Stretch.Busy(recordedPeak: 5, recordedMiddle: 2, rebuiltPeak: 5, rebuiltMiddle: 2, agrees: true, line: ""),
                                    sentence: "", notes: [])
        let plan = WorkloadPlan.make(window, context: 8192)
        equal(plan.requests, 11, "every request of both lanes")
        equal(plan.lanes.map(\.kind), ["interactive", "batch"], "lanes kept in order")
        equal(plan.lanes.first?.sessions, 1, "one conversation")
        expect(plan.calls.allSatisfy { $0.prompt + $0.output <= 8192 - 64 }, "prompts held inside the context")
        expect(plan.notes.contains { $0.contains("cut to") }, "and that is said")
        expect(plan.cannot.first?.hasPrefix("Cache reuse") == true, "cache reuse comes first when a lane leaned on the cache")
        equal(plan.summary.calls.count, 0, "pages get no request lists")
        equal(plan.calls.filter(\.chat).map(\.turn), [0, 1, 2], "the conversation's turns in order")

        // A stretch longer than half an hour keeps its busiest half hour.
        let spread = (0..<40).map { request(Double($0) * 100, 1, session: "x\($0)", prompt: 500, cached: 0, output: 50) }
            + (0..<30).map { request(3000 + Double($0) * 5, 1, session: "y\($0)", prompt: 500, cached: 0, output: 50) }
        let long = Stretch.Window(from: at(0), to: at(4000), count: 70, lanes: [lane("engine|long", kind: "batch", spread)], slowest: [],
                                  busy: Stretch.Busy(recordedPeak: nil, recordedMiddle: nil, rebuiltPeak: 1, rebuiltMiddle: 1, agrees: nil, line: ""),
                                  sentence: "", notes: [])
        let cut = WorkloadPlan.make(long, context: nil)
        equal(cut.seconds, WorkloadPlan.longest, "half an hour copied")
        expect(cut.requests >= 30 + 17, "the busy minutes are inside it: \(cut.requests)")
        expect(cut.notes.first?.contains("busiest") == true, "and that is said")
        equal(WorkloadPlan.make(window, only: ["engine|nightly"], context: nil).requests, 8, "only the lanes asked for")

        // MARK: The text
        let first = WorkloadText.text(plan.calls.first { $0.chat && $0.turn == 0 }!, run: "r1", laneID: "agent|chatty")
        let second = WorkloadText.text(plan.calls.first { $0.chat && $0.turn == 1 }!, run: "r1", laneID: "agent|chatty")
        let task = "\n\nIgnore the text above."
        let firstBody = String(first[..<first.range(of: task)!.lowerBound])
        expect(second.hasPrefix(firstBody), "a conversation's next turn begins with the one before it")
        let batchCalls = plan.calls.filter { !$0.chat }
        let a = WorkloadText.text(batchCalls[0], run: "r1", laneID: "engine|nightly"), b = WorkloadText.text(batchCalls[1], run: "r1", laneID: "engine|nightly")
        let shared = zip(a, b).prefix { $0 == $1 }.count
        expect(shared > 1000 && a != b, "batch requests share their cached part, then differ: \(shared) characters shared")
        equal(WorkloadText.stable("s1"), WorkloadText.stable("s1"), "the tag of a name is the same every time")

        // MARK: The runner (a hundredth of the clock)
        let calls = plan.calls
        let box = RunBox()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            let result = await WorkloadRunner.run(calls, caps: [1: 2], scale: 0.01, send: { call in
                await box.begin(call)
                try? await Task.sleep(nanoseconds: UInt64((call.seconds ?? 1) * 0.01 * 1_000_000_000))
                await box.end(call)
                return LabSample(start: Date(), firstToken: 0.005, total: (call.seconds ?? 1) * 0.01, prompt: call.prompt,
                                 cached: call.cached, output: call.output)
            }, stop: { nil }, done: { _ in })
            await box.keep(result.outcomes, result.stopped)
            done.signal()
        }
        done.wait()
        let ran = box.snapshot()
        equal(ran.outcomes.count, 11, "every request answered")
        equal(ran.stopped, nil, "not stopped")
        equal(ran.order.filter { $0.hasPrefix("s1") }, ["s1#0", "s1#1", "s1#2"], "the conversation went turn by turn")
        expect(ran.chatOverlap == false, "never two of the conversation's turns at once")
        expect(ran.batchPeak <= 2, "the batch held to two at once by its cap: \(ran.batchPeak)")

        // Stopping: the watch ends a run with its reason.
        let stopBox = RunBox()
        let stopDone = DispatchSemaphore(value: 0)
        let slow = (0..<6).map { WorkloadCall(lane: 0, session: "z\($0)", turn: 0, offset: Double($0) * 10, seconds: 1, gapAfter: nil, prompt: 100,
                                              cached: 0, output: 10, chat: false) }
        Task.detached {
            let result = await WorkloadRunner.run(slow, caps: [:], scale: 0.01, send: { _ in
                LabSample(start: Date(), total: 0.001)
            }, stop: { "Your requests arrived." }, done: { _ in })
            await stopBox.keep(result.outcomes, result.stopped)
            stopDone.signal()
        }
        stopDone.wait()
        let halted = stopBox.snapshot()
        equal(halted.stopped, "Your requests arrived.", "stopped with its reason")
        expect(halted.outcomes.count < 6, "before everything was sent: \(halted.outcomes.count)")

        // MARK: Results and comparing
        let outcomes = ran.outcomes
        let lanes = WorkloadRun.lanes(plan, outcomes: outcomes)
        equal(lanes.map(\.sent), [3, 8], "answers counted by lane")
        expect(lanes[0].sentence.hasPrefix("chatty (chat): 3 of 3 sent; first token"), "lane sentence: \(lanes[0].sentence)")
        expect(lanes[1].sentence.contains("all done in"), "a batch says when it was all done: \(lanes[1].sentence)")
        let fidelity = WorkloadRun.fidelity(plan, lanes: lanes, outcomes: outcomes)
        equal(fidelity.first?.verdict, "close", "every request sent")
        expect(fidelity.contains { $0.label == "chatty: prompt cached" }, "the cached share is held against the stretch")
        func run(_ id: String, chatHigh: Double, batchSpan: Double) -> WorkloadRun {
            var lanes = lanes
            lanes[0].firstHigh = chatHigh
            lanes[1].span = batchSpan
            var run = WorkloadRun(started: at(0), finished: at(60), server: "localhost:8080", engine: "llama.cpp", model: "m", machine: nil,
                                  plan: plan.summary, note: nil, caps: nil, settings: nil, changes: nil, lanes: lanes, fidelity: fidelity,
                                  stopped: nil, energyWh: nil, noisy: [], sentence: "")
            run.id = id
            return run
        }
        let comparison = WorkloadComparison.make(run("a", chatHigh: 8, batchSpan: 100), run("b", chatHigh: 2, batchSpan: 130))
        equal(comparison.rows.first { $0.label == "First token, slowest 5%" }?.verdict, "better", "the chats' slowest first tokens got better")
        equal(comparison.rows.first { $0.label == "All done in" }?.verdict, "worse", "the batch took longer")
        expect(comparison.headline.contains("chatty's first token, slowest 5% went from 8.0 s to 2.0 s"), "headline: \(comparison.headline)")
        expect(comparison.warnings.isEmpty, "same stretch, same server")
        equal(comparison.answer, nil, "no slots answer when neither run capped the batch")

        // MARK: The slots question
        equal(WorkloadPlan.slotCaps(plan, asked: [:]), ["engine|nightly": 2], "the batch at half the most it ran at once")
        equal(WorkloadPlan.slotCaps(plan, asked: ["engine|nightly": 1]), ["engine|nightly": 1], "or the cap asked for")
        equal(WorkloadPlan.slotCaps(WorkloadPlan.make(window, only: ["engine|nightly"], context: nil), asked: [:]), nil, "no chat to protect")
        var capped = run("b", chatHigh: 2, batchSpan: 130)
        capped.caps = ["engine|nightly": 2]
        let answered = WorkloadComparison.make(run("a", chatHigh: 8, batchSpan: 100), capped)
        expect(answered.answer?.hasPrefix("Yes: capping nightly at 2 at once brought the chats' slowest first tokens down (chatty's from 8.0 s to 2.0 s)") == true,
               "answer: \(answered.answer ?? "none")")
        expect(answered.answer?.contains("the batch took 30 s longer") == true, "and what the batch paid: \(answered.answer ?? "none")")
        var cappedSame = run("c", chatHigh: 8.2, batchSpan: 100)
        cappedSame.caps = ["engine|nightly": 2]
        expect(WorkloadComparison.make(run("a", chatHigh: 8, batchSpan: 100), cappedSame).answer?.hasPrefix("No: capping nightly") == true,
               "a cap that didn't help says no")

        // MARK: The Doctor: a batch that slowed the chats
        var chats: [Stretch.Request] = []
        for index in 0..<4 { chats.append(request(Double(index) * 5, 3, session: "c", prompt: 3000, cached: 0, output: 100)) }
        for index in 0..<4 { chats.append(request(100 + Double(index) * 5, 3, session: "c", prompt: 3000, cached: 0, output: 100)) }
        for index in 4..<8 { chats[index].firstToken = 9 }
        let nightly = (0..<6).map { request(95 + Double($0 % 2) * 2, 40, session: "n\($0)", prompt: 2000, cached: 0, output: 300) }
        let slowed = Stretch.Window(from: at(0), to: at(600), count: 14,
                                    lanes: [lane("agent|chatty", kind: "interactive", chats), lane("engine|nightly", kind: "batch", nightly)],
                                    slowest: [], busy: Stretch.Busy(recordedPeak: nil, recordedMiddle: nil, rebuiltPeak: 5, rebuiltMiddle: 1, agrees: nil, line: ""),
                                    sentence: "", notes: [])
        let found = Doctor.batchChats(slowed)
        equal(found.map(\.kind), ["batchChats"], "the chat waited while the batch ran")
        expect(found.first?.evidence.contains("chatty waited 9.0 s for its first token, against 1.0 s when it ran alone") == true,
               "evidence: \(found.first?.evidence ?? "")")
        equal(found.first?.stretch?.from, at(35), "the stretch starts a minute before the batch")
        equal(found.first?.stretch?.to, at(197), "and ends a minute after it")
        for index in 4..<8 { chats[index].firstToken = 1.5 }
        let calm = Stretch.Window(from: at(0), to: at(600), count: 14,
                                  lanes: [lane("agent|chatty", kind: "interactive", chats), lane("engine|nightly", kind: "batch", nightly)],
                                  slowest: [], busy: slowed.busy, sentence: "", notes: [])
        equal(Doctor.batchChats(calm).count, 0, "a chat barely slower during the batch is nothing to report")
        equal(LabAdvice.setting(for: "batchChats"), "slots", "tested by the parallel slots")
    }
}

/// What a runner test saw, from its own tasks.
private final class RunBox: @unchecked Sendable {
    struct Seen {
        var outcomes: [WorkloadRunner.Outcome] = []
        var stopped: String?
        var order: [String] = []
        var chatOverlap = false
        var batchPeak = 0
    }
    private let lock = NSLock()
    private var seen = Seen()
    private var chatRunning = 0
    private var batchRunning = 0

    func begin(_ call: WorkloadCall) async {
        lock.withLock {
            if call.chat {
                chatRunning += 1
                if chatRunning > 1 { seen.chatOverlap = true }
                seen.order.append("\(call.session)#\(call.turn)")
            } else {
                batchRunning += 1
                seen.batchPeak = max(seen.batchPeak, batchRunning)
            }
        }
    }
    func end(_ call: WorkloadCall) async {
        lock.withLock { if call.chat { chatRunning -= 1 } else { batchRunning -= 1 } }
    }
    func keep(_ outcomes: [WorkloadRunner.Outcome], _ stopped: String?) async {
        lock.withLock { seen.outcomes = outcomes; seen.stopped = stopped }
    }
    func snapshot() -> Seen { lock.withLock { seen } }
}
