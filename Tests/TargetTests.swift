import Foundation

/// Targets: what a target must be given, how each figure is read from a request, the budget and burn rules,
/// the uptime runs, the alerts, and Start From Normal.
extension Tests {
    static func targets() {
        let now = Date(timeIntervalSince1970: 4_000_000)
        let end = now.timeIntervalSince1970
        func input(_ figure: String, threshold: Double? = 2, percent: Double? = 95, model: String? = "qwen") -> ServiceTarget.Input {
            ServiceTarget.Input(server: "localhost:8080", model: model, figure: figure, threshold: threshold, percent: percent, days: nil, alert: nil)
        }
        func make(_ input: ServiceTarget.Input) -> ServiceTarget? {
            if case .success(let target) = ServiceTarget.make(input, id: "t", now: now) { return target }
            return nil
        }
        func problem(_ input: ServiceTarget.Input) -> String? {
            if case .failure(let problem) = ServiceTarget.make(input, id: "t", now: now) { return problem.text }
            return nil
        }

        // MARK: What a target must be given.
        let firstToken = make(input("firstToken"))
        equal(firstToken?.sentence, "First token under 2 s for 95% of requests", "the sentence")
        equal(firstToken?.scope, "qwen on localhost:8080", "the scope")
        equal(firstToken?.days, 7, "7 days by default")
        expect(problem(input("latency")) != nil, "unknown figure")
        expect(problem(input("firstToken", threshold: nil)) != nil, "a time needs its seconds")
        expect(problem(input("firstToken", percent: 100)) != nil, "100% leaves no budget")
        expect(problem(input("firstToken", percent: 30)) != nil, "under 50% isn't a target")
        expect(problem(input("up", threshold: nil, percent: 99.5)) != nil, "up is about the whole server")
        equal(make(input("up", threshold: nil, percent: 99.5, model: nil))?.sentence, "Server answering 99.5% of the time", "up's sentence")
        equal(make(input("success", threshold: nil, percent: 99))?.threshold, nil, "success has no threshold")
        var badServer = input("firstToken")
        badServer.server = "studio"
        expect(problem(badServer) != nil, "the server is host:port")
        var monthly = input("writeSpeed", threshold: 25, percent: 90)
        monthly.days = 30
        equal(make(monthly)?.sentence, "Writing at 25 tok/s or more for 90% of requests", "speed sentence")
        monthly.days = 14
        expect(problem(monthly) != nil, "1, 7 or 30 days")

        // MARK: Each figure, from a request.
        func row(_ age: TimeInterval, ft: Double? = nil, outside: Double? = nil, tps: Double? = nil, total: Double? = nil, model: String = "qwen",
                 summed: Bool = false, end streamEnd: String? = nil, finish: String? = nil) -> LoggedRequest {
            var row = LoggedRequest(server: "localhost:8080", engine: "llama.cpp", model: model, requests: summed ? 4 : 1, prompt: 100, cached: 0,
                                    output: 50, at: now.addingTimeInterval(-age))
            row.perRequest = summed ? nil : true
            row.firstTokenMs = ft.map { $0 * 1000 }
            row.outsideFirstTokenMs = outside.map { $0 * 1000 }
            row.outsideBy = outside == nil ? nil : "proxy"
            row.tokensPerSecond = tps
            row.totalMs = total.map { $0 * 1000 }
            row.finish = finish
            if let streamEnd { row.stream = StreamBeat(end: streamEnd, finish: nil, streamed: true, chunks: 3, stalls: 0, stalledMs: 0, top: []) }
            return row
        }
        equal(TargetJudge.value(row(0, ft: 1.5, outside: 2.5), .firstToken), 2.5, "the client's wait first")
        equal(TargetJudge.value(row(0, ft: 1.5), .firstToken), 1.5, "else the engine's")
        equal(TargetJudge.value(row(0, tps: 30), .writeSpeed), 30, "speed")
        equal(TargetJudge.value(row(0, total: 12), .wholeRequest), 12, "whole request")
        equal(TargetJudge.value(row(0), .success), 1, "a request that ended is a success")
        equal(TargetJudge.value(row(0, end: "error"), .success), 0, "an error is a failure")
        equal(TargetJudge.value(row(0, end: "cancelled"), .success), nil, "the client going away isn't judged")

        // MARK: Budget and burn.
        guard let target = firstToken else { return expect(false, "target made") }
        equal(TargetJudge.judge(target, rows: [], uptime: nil, now: now).state, .nothing, "nothing to judge")
        // 19 good requests over the last day: too few.
        let few = (0..<19).map { row(Double($0) * 3000, ft: 1) }
        equal(TargetJudge.judge(target, rows: few, uptime: nil, now: now).state, .tooFew, "too few to judge")
        // 100 over the week, 2 missed: 2% of a 5% budget, so 60% left; summed rows and other models left out.
        var week = (0..<100).map { row(Double($0) * 6000, ft: $0 % 50 == 7 ? 3 : 1) }
        week += [row(10, ft: 9, summed: true), row(20, ft: 9, model: "llama")]
        let steady = TargetJudge.judge(target, rows: week, uptime: nil, now: now)
        equal(steady.state, .ok, "within budget")
        equal(steady.judged, 100, "judged on its own requests")
        equal(steady.inScope, 104, "the summed row counted in scope")
        expect(abs((steady.budgetLeft ?? 0) - 0.6) < 0.0001, "60% of the budget left")
        expect(steady.text(target).contains("judged on 100 of 104"), "says what was left out")
        equal(steady.misses.count, 2, "the misses")
        // A bad hour: 30 requests in the last hour, all slow, the last 5 minutes too: burning fast.
        let fast = week + (0..<30).map { row(Double($0) * 100, ft: 4) }
        let burning = TargetJudge.judge(target, rows: fast, uptime: nil, now: now)
        equal(burning.state, .burningFast, "burning fast")
        expect((burning.burn1h ?? 0) >= 14, "burn over the hour")
        equal(TargetJudge.alert(target, burning, machine: "spark")?.severity, .critical, "Critical")
        equal(TargetJudge.alert(target, burning, machine: "spark")?.id, "target:t", "the alert's id")
        // The same hour, but the last 5 minutes are fine again: no longer fast.
        let recovering = week + (0..<30).map { row(400 + Double($0) * 100, ft: 4) } + (0..<5).map { row(Double($0) * 50, ft: 1) }
        expect(TargetJudge.judge(target, rows: recovering, uptime: nil, now: now).state != .burningFast, "the short window clears it")
        // Slow for 6 hours at 4 times the allowed share: burning steadily.
        let sixHours = week + (0..<60).map { row(Double($0) * 350, ft: $0 % 5 == 0 ? 4 : 1) }
        equal(TargetJudge.judge(target, rows: sixHours, uptime: nil, now: now).state, .burningSteadily, "burning steadily")
        // Spent: 10% missed over the week, none lately.
        let spent = (0..<100).map { row(30_000 + Double($0) * 5000, ft: $0 % 10 == 0 ? 4 : 1) }
        let used = TargetJudge.judge(target, rows: spent, uptime: nil, now: now)
        equal(used.state, .usedUp, "budget used up")
        equal(TargetJudge.alert(target, used, machine: "spark")?.severity, .warning, "Warning")
        expect(TargetJudge.alert(target, steady, machine: "spark") == nil, "no alert within budget")

        // MARK: Uptime.
        var runs = UptimeRuns()
        for minute in 0..<120 { runs.note(up: !(60..<70).contains(minute), now: now.addingTimeInterval(Double(minute - 120) * 60)) }
        equal(runs.runs.count, 3, "up, down, up")
        let part = runs.seconds(from: end - 7200, to: end)
        expect(abs(part.watched - 119 * 60) < 1 && abs(part.up - 109 * 60) < 61, "watched and up")
        var gap = UptimeRuns()
        gap.note(up: true, now: now.addingTimeInterval(-1000))
        gap.note(up: true, now: now)
        equal(gap.runs.count, 2, "a gap isn't counted")
        guard let up = make(input("up", threshold: nil, percent: 99, model: nil)) else { return expect(false, "up made") }
        let upStatus = TargetJudge.judge(up, rows: [], uptime: runs, now: now)
        expect((upStatus.share ?? 0) < 0.93 && (upStatus.share ?? 0) > 0.9, "about 92% answering")
        equal(upStatus.state, .usedUp, "10 minutes down of 2 hours spends a 1% budget")
        equal(upStatus.misses.first.map { Int(($0.value ?? 0).rounded()) }, 10, "the outage's minutes")

        // MARK: Start From Normal.
        let normal = (0..<40).map { row(Double($0) * 1000, ft: 1 + Double($0) / 40) }
        equal(TargetJudge.suggestion(.firstToken, server: "localhost:8080", model: "qwen", rows: normal, now: now), 2.4, "p95 plus 25%, rounded")
        let speeds = (0..<40).map { row(Double($0) * 1000, tps: 20 + Double($0)) }
        equal(TargetJudge.suggestion(.writeSpeed, server: "localhost:8080", model: "qwen", rows: speeds, now: now), 16, "p5 less 25% for a speed")
        equal(TargetJudge.suggestion(.firstToken, server: "localhost:8080", model: "qwen", rows: few, now: now), nil, "too few to suggest")
        // MARK: Check Against Last Week.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let day = utc.startOfDay(for: now).timeIntervalSince1970
        // Three days of requests: two fine, one with a bad hour (10 of 30 slow at 14:00 two days ago).
        var history = (0..<30).map { row(end - (day - 86_400 + 3600 + Double($0) * 60), ft: 1) }
        history += (0..<30).map { row(end - (day - 2 * 86_400 + 14 * 3600 + Double($0) * 60), ft: $0 < 10 ? 5 : 1) }
        history += (0..<10).map { row(end - (day + 60 + Double($0) * 10), ft: 1) }
        let replay = TargetJudge.replay(target, rows: history.filter { $0.time <= end }, uptime: nil, now: now, calendar: utc)
        equal(replay.days.count, 7, "a week of days")
        equal(replay.days.compactMap(\.ok), [false, true, true], "one day missed, oldest first")
        equal(replay.worstMissed, 10, "the worst hour's misses")
        expect(replay.sentence.hasPrefix("Would have met it on 2 of 3 days with requests; missed most on "), "the sentence: \(replay.sentence)")
        expect(replay.sentence.contains("14:00 (10 of 30 missed)"), "the worst hour")
        equal(TargetJudge.replay(target, rows: [], uptime: nil, now: now, calendar: utc).sentence, "Nothing in the last 7 days to check it against.", "nothing")

        equal(TargetJudge.round(1234), 1200, "two figures")
        equal(TargetJudge.round(0.0456), 0.046, "small ones too")

        // MARK: Every server, and the fleet.
        var everyServer = input("firstToken", model: nil)
        everyServer.server = "all"
        let all = make(everyServer)
        equal(all?.server, ServiceTarget.allServers, "all is every server")
        equal(all?.scope, "every model on every server", "every server's scope")
        everyServer.server = "*"
        everyServer.figure = "up"
        everyServer.threshold = nil
        equal(make(everyServer)?.sentence, "Every server answering 95% of the time", "every server answering")
        if let all {
            var elsewhere = row(0, ft: 1)
            elsewhere.server = "localhost:9090"
            expect(TargetJudge.inScope(elsewhere, all), "every server takes any server's requests")
            expect(!TargetJudge.inScope(elsewhere, target), "one server takes only its own")
            equal(TargetJudge.alert(all, TargetStatus(state: .burningFast, judged: 30, inScope: 30, met: 0, misses: []), machine: "m")?.title,
                  "Target burning fast: every server", "the alert names every server")
        }
        let local = TargetsAnswer(machine: "mini", targets: [], servers: [.init(server: "localhost:8080", models: ["qwen"])])
        equal(local.choices.map(\.label), ["All Servers", "localhost:8080"], "alone: no machine names")
        let row1 = try? JSONDecoder().decode(TargetsAnswer.Row.self, from: Data(#"{"id":"a1","server":"localhost:1234","figure":"success","percent":99,"days":7,"alert":true,"created":0,"sentence":"99% of requests succeed","scope":"every model on localhost:1234","text":"ok"}"#.utf8))
        expect(row1 != nil, "a row decodes")
        let studio = TargetsAnswer(machine: "studio", targets: row1.map { [$0] } ?? [], servers: [.init(server: "localhost:1234", models: ["gemma", "qwen"])])
        let merged = TargetsAnswer.merged(local, [
            .init(id: "S1", name: "studio", answer: studio, note: nil, canSet: true),
            .init(id: "fleet:spark:7733", name: "spark", answer: nil, note: "Not in this machine's mesh.", canSet: false,
                  servers: [.init(server: "localhost:30000", models: [])]),
        ])
        equal(merged.machines?.map(\.name), ["mini", "spark", "studio"], "this machine first, then by name")
        equal(merged.targets.first?.machine, "studio", "a member's row names its machine")
        equal(merged.targets.first?.id, "S1/a1", "and is told apart by it")
        equal(merged.choices.map(\.label), ["All Servers on Every Machine", "All Servers on mini", "localhost:8080 on mini",
                                              "All Servers on studio", "localhost:1234 on studio"], "every machine that can be set")
        equal(merged.choices.first?.models, ["gemma", "qwen"], "every machine's models")
        equal(merged.choices.first?.machine, "all", "all machines")
        equal(merged.choices.last?.machine, "S1", "a member by its id")
        equal(merged.choices[1].machine, "", "this machine is empty")
        let encoded = (try? JSONEncoder().encode(merged)).flatMap { try? JSONDecoder().decode(TargetsAnswer.self, from: $0) }
        equal(encoded?.targets.first?.machineID, "S1", "the machine survives JSON")
        equal(encoded?.machines?.count, 3, "and the machines")
        let old = try? JSONDecoder().decode(TargetsAnswer.self, from: Data(#"{"machine":"old","targets":[],"servers":[{"server":"localhost:1","models":[]}]}"#.utf8))
        equal(old?.choices.map(\.label), ["All Servers", "localhost:1"], "an answer from before the fleet")
        // The fleet's answer is put together in the service (Linux/TargetRoutes.swift).
        #if os(Linux)
        let loose = TargetFleet.loosest(.firstToken, [("mini", .init(value: 2, why: "")), ("studio", .init(value: 3.5, why: "")), ("spark", .init(value: nil, why: ""))])
        equal(loose.value, 3.5, "the loosest time")
        expect(loose.why.contains("studio") && loose.why.contains("2 machines"), "says where: \(loose.why)")
        equal(TargetFleet.loosest(.writeSpeed, [("mini", .init(value: 20, why: "")), ("studio", .init(value: 12, why: ""))]).value, 12, "the loosest speed")
        equal(TargetFleet.loosest(.firstToken, []).value, nil, "no normal anywhere")
        #endif
    }
}
