import Foundation

/// The session X-ray: replies grouped into sessions, the gaps told apart by why the reply before stopped, tasks
/// from your prompt to the final answer, and the engine's own rows told once.
extension Tests {
    static func xRay() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func reply(_ start: Double, _ seconds: Double, prompt: Int, stop: String?, error: String? = nil, model: String = "qwen3",
                   session: String? = "s1") -> SavedReply {
            SavedReply(time: t0.addingTimeInterval(start + seconds).timeIntervalSince1970, agent: "oh-my-pi", session: session,
                       project: "/home/j/tokenmeter", server: "localhost:8000", model: model, prompt: prompt, cached: prompt / 2,
                       output: 300, durationMs: seconds * 1000, ttftMs: 1500, stop: stop, error: error)
        }
        let replies = [
            // Task 1: two tool calls, then the answer.
            reply(0, 10, prompt: 10_000, stop: "toolUse"),
            reply(15, 10, prompt: 12_000, stop: "toolUse"),
            reply(28, 12, prompt: 14_000, stop: "stop"),
            // Two minutes of you reading, then task 2: an error, its retry, a compaction onto a bigger model.
            reply(160, 10, prompt: 15_000, stop: "error", error: "rate limited"),
            reply(172, 10, prompt: 15_100, stop: "toolUse"),
            reply(190, 10, prompt: 5_000, stop: "stop", model: "qwen3-big"),
        ]
        // The engine's row for the third reply (same server, same moment): told once, from the agent's side.
        var engineRow = LoggedRequest(server: "localhost:8000", engine: "oMLX", model: "qwen3", requests: 1, prompt: 14_000, cached: 7000,
                                      output: 300, at: t0.addingTimeInterval(41))
        engineRow.perRequest = true
        // Another server with no agent and no session: two bursts two hours apart, so two sessions by quiet time.
        func row(_ at: Double, server: String = "localhost:8080", session: String? = nil) -> LoggedRequest {
            var row = LoggedRequest(server: server, engine: "llama.cpp", model: "gemma", requests: 1, prompt: 800, cached: 0, output: 100,
                                    at: t0.addingTimeInterval(at))
            row.perRequest = true
            row.totalMs = 3000
            row.session = session
            row.finish = "stop"
            return row
        }
        let rows = [engineRow, row(0), row(30), row(60), row(7200), row(7260),
                    row(100, server: "localhost:8090", session: "abc"), row(400, server: "localhost:8090", session: "abc")]

        let groups = XRay.groups(replies: replies, rows: rows, since: t0.addingTimeInterval(-60))
        equal(groups.filter { $0.source == "agent" }.count, 1, "one agent session")
        equal(groups.filter { $0.source == "quiet" }.count, 2, "two quiet sessions two hours apart")
        equal(groups.filter { $0.source == "engine" }.count, 1, "one engine conversation")
        equal(groups.first { $0.source == "agent" }?.calls.count, 6, "the engine's row for a reply isn't a seventh call")
        expect(!groups.contains { $0.source != "agent" && $0.key.hasPrefix("localhost:8000") }, "the reported engine row joins no other session")

        // The machine: 20 W idle most of the hour, 50 W in the minutes around the session.
        let minutes = (0..<60).map { minute -> MachineSample in
            let time = t0.addingTimeInterval(Double(minute - 30) * 60)
            return MachineSample(time: time, watts: time >= t0.addingTimeInterval(-120) && time <= t0.addingTimeInterval(300) ? 50 : 20)
        }
        let power = XRay.Power(MachineHistory(recent: [], minutes: minutes))
        equal(power?.idle, 20, "idle draw is the low end of the hour")

        let story = XRay.story(groups.first { $0.source == "agent" }!, power: power, machine: "studio")
        let session = story.session
        equal(session.tasks, 2, "two prompts to a final answer")
        equal(session.finishedTasks, 2, "both finished")
        equal(session.knowsStops, true, "the agent says why each reply stopped")
        equal(story.tasks.first?.calls, 3, "task 1 took three requests")
        expect(abs((story.tasks.first?.modelSeconds ?? 0) - 32) < 0.01, "task 1: 32 s of model time, got \(story.tasks.first?.modelSeconds ?? -1)")
        expect(abs((story.tasks.first?.toolSeconds ?? 0) - 8) < 0.01, "task 1: 8 s of tools, got \(story.tasks.first?.toolSeconds ?? -1)")
        expect(abs(session.idleSeconds - 120) < 0.01, "two minutes waiting for you, got \(session.idleSeconds)")
        equal(story.gaps.map(\.kind), ["tool", "tool", "idle", "unknown", "tool"], "gaps told by the stop before them")
        equal(story.tasks.last?.retries, 1, "the error was retried")
        equal(session.retries, 1, "one retry")
        equal(session.errors, 1, "one error")
        equal(session.compactions, 1, "15k to 5k is a compaction")
        equal(session.switches, 1, "one model switch")
        equal(session.models, ["qwen3", "qwen3-big"], "models in order")
        equal(session.peakContext, 15_100, "the context peaked at 15,100")
        equal(session.evidence, .timed, "the agent clocked every request")
        equal(story.marks.map(\.kind), ["error", "retry", "switch", "compaction"], "what happened, in order")
        // 62 s of model time at 30 W above idle: about 0.52 Wh.
        expect(abs((session.energyWh ?? 0) - 62 * 30 / 3600) < 0.01, "energy above idle while the model ran, got \(session.energyWh ?? -1)")
        expect(story.notes.first?.contains("oh-my-pi's own session id") == true, "says how it was found")
        equal(story.machine, "studio", "whose watts")

        // Quiet-time sessions, with stop reasons from the engine.
        let quiet = XRay.story(groups.first { $0.source == "quiet" && $0.calls.count == 3 }!)
        equal(quiet.session.tasks, 3, "each reply ended a turn")
        expect(abs(quiet.session.idleSeconds - 54) < 0.01, "two gaps of 27 s waiting, got \(quiet.session.idleSeconds)")
        equal(quiet.session.energyWh, nil, "no power history, no energy")
        expect(quiet.notes.first?.hasPrefix("Guessed from quiet time") == true, "says it was guessed")

        // The list: newest first, with no hint when an agent reports.
        let list = XRay.list(replies: replies, rows: rows, days: 1, now: t0.addingTimeInterval(7300))
        equal(list.sessions.count, 4, "every session in the day")
        equal(list.sessions.first?.source, "quiet", "the latest burst first")
        equal(list.hint, nil, "no hint when an agent reports")
        // The first column says when each started, and the rows are in that order: one that began a day ago and
        // ran until now stays below the ones of today.
        if var long = list.sessions.first, var early = list.sessions.first, var late = list.sessions.first {
            long.id = "long"; long.start = t0.addingTimeInterval(-86_400); long.end = t0.addingTimeInterval(7200)
            early.id = "early"; early.start = t0; early.end = t0.addingTimeInterval(600)
            late.id = "late"; late.start = t0.addingTimeInterval(3600); late.end = t0.addingTimeInterval(4000)
            equal(XRay.list(sessions: [early, long, late], days: 2).sessions.map(\.id), ["late", "early", "long"],
                  "the list is by when a session started, not by when it was last busy")
            var twin = early
            twin.id = "a twin"
            equal(XRay.list(sessions: [early, twin], days: 2).sessions.map(\.id), XRay.list(sessions: [twin, early], days: 2).sessions.map(\.id),
                  "two that started together keep their places")
        }
        let quietOnly = XRay.list(replies: [], rows: rows, days: 1, now: t0.addingTimeInterval(7300))
        expect(quietOnly.hint?.contains("Agents page") == true, "suggests an agent reporter")
        equal(XRay.quietBreak([]), 300, "at least five minutes of quiet")

        // Format 2: the agent reports its tasks, tools, retries and compactions.
        let line = #"{"v":2,"event":"tool_end","agent":"oh-my-pi","session":"s1","time":1800000014000,"tool":"bash","callId":"c1","ok":false}"#
        let parsed = AgentReport.parse(Data(line.utf8), now: t0.addingTimeInterval(60))
        equal(parsed?.event, .toolEnd, "a tool's end, with no server or model")
        equal(parsed?.tool, "bash", "its name")
        equal(parsed?.ok, false, "it failed")
        equal(AgentReport.parse(Data(#"{"v":2,"event":"reply","agent":"x","time":1}"#.utf8)) == nil, true, "a reply still needs its server and model")
        equal(AgentReport.parse(Data(#"{"v":3,"event":"task_start","agent":"x"}"#.utf8)) == nil, true, "a later format is skipped")
        let saved = SavedReply(parsed!)
        equal(saved.kind, "tool_end", "kept as an event")
        equal(saved.isReply, false, "not a reply")

        func at(_ seconds: Double) -> Double { t0.addingTimeInterval(seconds).timeIntervalSince1970 }
        let events: [SavedReply] = [
            .event("task_start", at: at(-2), session: "s1"),
            .event("tool_start", at: at(10.5), session: "s1", tool: "read", callId: "a"),
            .event("tool_end", at: at(12), session: "s1", tool: "read", callId: "a", ok: true),
            .event("tool_start", at: at(25.5), session: "s1", tool: "bash", callId: "b"),
            .event("tool_end", at: at(27.5), session: "s1", tool: "bash", callId: "b", ok: false),
            .event("task_end", at: at(41), session: "s1", ok: true, stop: "stop"),
            .event("task_start", at: at(159), session: "s1"),
            .event("retry", at: at(170), session: "s1", error: "rate limited", attempt: 1),
            .event("compaction", at: at(185), session: "s1", stop: "context-full", tokensBefore: 15_100, tokensAfter: 5_000),
            .event("tool_start", at: at(183), session: "s1", tool: "bash", callId: "c"),
            .event("tool_end", at: at(189), session: "s1", tool: "bash", callId: "c", ok: true),
            // The second task never ended: the session stopped while it ran.
        ]
        let reportedGroups = XRay.groups(replies: replies + events, rows: [], since: t0.addingTimeInterval(-60))
        equal(reportedGroups.count, 1, "events join their session, not a session of their own")
        equal(reportedGroups.first?.events.count, events.count, "every event in it")
        let reported = XRay.story(reportedGroups[0])
        equal(reported.session.toolsMeasured, true, "tool time measured")
        equal(reported.session.tasksReported, true, "tasks as reported")
        expect(abs(reported.session.toolSeconds - 9.5) < 0.01, "tool time is the runs: 1.5 + 2 + 6 s, got \(reported.session.toolSeconds)")
        equal(reported.session.tasks, 2, "two reported tasks")
        equal(reported.tasks.first?.finished, true, "the first ended with its answer")
        equal(reported.tasks.last?.finished, nil, "the second's end wasn't reported")
        expect(abs((reported.tasks.first?.toolSeconds ?? 0) - 3.5) < 0.01, "task 1 ran tools for 3.5 s, got \(reported.tasks.first?.toolSeconds ?? -1)")
        expect(abs((reported.tasks.first?.modelSeconds ?? 0) - 32) < 0.01, "task 1's model time")
        equal(reported.session.retries, 1, "the reported retry, not an inferred one too")
        equal(reported.marks.filter { $0.kind == "retry" }.map(\.detail), ["Retry 1 after rate limited"], "as the agent said")
        equal(reported.marks.filter { $0.kind == "compaction" }.map(\.detail), ["Context compacted: 15k to 5k tokens (context-full)"],
              "the reported compaction replaces the guess")
        equal(reported.toolTotals.map(\.name), ["bash", "read"], "tools by time")
        equal(reported.toolTotals.first?.failed, 1, "one bash run failed")
        expect(abs(reported.session.idleSeconds - 120) < 0.01, "between the tasks is you: the 120 s between their requests, got \(reported.session.idleSeconds)")
        expect(reported.notes.contains { $0.contains("as oh-my-pi reported it") }, "says tool time is reported")
        equal(XRay.union([(t0, t0.addingTimeInterval(10)), (t0.addingTimeInterval(5), t0.addingTimeInterval(12))], within: nil), 12,
              "overlapping runs count once")
        remoteAgentXRay()
    }

    /// The agent on the Mac mini, oMLX on the Mac Studio: each agent call is told once, whether the agent named
    /// the Studio the way this machine does, by another of its names, or sent it through a proxy.
    static func remoteAgentXRay() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        // Names and proxies first.
        equal(FleetStore.hostNames(address: "studio.local:7733", name: "Mac-Studio", mesh: ["192.168.1.20:7733", "[fd00::5]:7733", "studio.local:7733"]),
              ["studio.local", "mac-studio", "mac-studio.local", "192.168.1.20", "fd00::5"], "every name and address, once, lowercased")
        equal(FleetStore.hostNames(address: "10.0.0.4", name: "fedora.local", mesh: []), ["10.0.0.4", "fedora.local"], "no .local.local")
        let routes = [ProxyRoute(listenPort: 9099, host: "Studio.local", port: 8000), ProxyRoute(listenPort: 9100, host: "127.0.0.1", port: 8080)]
        equal(FleetStore.throughProxy("localhost:9099", routes: routes), "studio.local:8000", "an Engine Proxy port is the server behind it")
        equal(FleetStore.throughProxy("localhost:9100", routes: routes), "localhost:8080", "behind a proxy on the same machine")
        equal(FleetStore.throughProxy("localhost:8000", routes: routes), "localhost:8000", "any other port stays")
        equal(FleetStore.throughProxy("studio.local:9099", routes: routes), "studio.local:9099", "another machine's port stays")

        // The Studio's rows, renamed the way this machine knows the Studio; the agent named it otherwise.
        func row(_ end: Double, output: Int) -> LoggedRequest {
            var row = LoggedRequest(server: "192.168.1.20:8000", engine: "oMLX", model: "Qwen3-30B-A3B-4bit", requests: 1, prompt: 9000,
                                    cached: 8000, output: output, at: t0.addingTimeInterval(end + 0.4))
            row.perRequest = true
            row.totalMs = 8000
            return row
        }
        func reply(_ end: Double, output: Int) -> SavedReply {
            SavedReply(time: t0.addingTimeInterval(end).timeIntervalSince1970, agent: "oh-my-pi", session: "s9", project: "/Users/j/app",
                       server: "studio.lan:8000", model: "qwen3-30b", prompt: 9000, cached: 8000, output: output, durationMs: 8000,
                       ttftMs: 900, stop: "toolUse")
        }
        let replies = [reply(10, output: 212), reply(30, output: 87), reply(50, output: 431)]
        // One more request at the same time by someone else, with other tokens written: its own session.
        let rows = [row(10, output: 212), row(30, output: 87), row(50, output: 431), row(51, output: 64)]
        let groups = XRay.groups(replies: replies, rows: rows, since: t0.addingTimeInterval(-60))
        equal(groups.filter { $0.source == "agent" }.first?.calls.count, 3, "three agent calls")
        let others = groups.filter { $0.source != "agent" }
        equal(others.count, 1, "the engine's rows of the agent's calls join no other session")
        equal(others.first?.calls.count, 1, "the other client's request is still shown")
        // Batched totals (several requests in a row) are never taken for one agent call by their tokens.
        var batch = row(10, output: 212)
        batch.requests = 3
        let withBatch = XRay.groups(replies: replies, rows: [batch], since: t0.addingTimeInterval(-60))
        equal(withBatch.filter { $0.source != "agent" }.count, 1, "a batch row stays its own")
    }
}

extension Tests {
    /// The Sessions list asks the machine's power for every call it tells: the answer is the same as a pass over
    /// every minute, and two weeks of minutes with thousands of replies are told in well under a second
    /// (the Mac app's main thread spent all its time here, and the KDE page waited on it).
    static func xRayPowerSpeed() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var minutes: [MachineSample] = []
        for minute in 0..<(14 * 1440) {
            let watts: Double = 20 + Double((minute * 7919) % 97)
            minutes.append(MachineSample(time: t0.addingTimeInterval(Double(minute) * 60), watts: watts))
        }
        guard let power = XRay.Power(MachineHistory(recent: [], minutes: minutes)) else { return expect(false, "power from two weeks of minutes") }
        func slow(_ start: Date, _ end: Date) -> Double? {
            let low = start.addingTimeInterval(-60), high = end.addingTimeInterval(60)
            var watts: [Double] = []
            for sample in minutes where sample.time >= low && sample.time <= high { if let value = sample.watts { watts.append(value) } }
            guard end > start, !watts.isEmpty else { return nil }
            let mean: Double = watts.reduce(0, +) / Double(watts.count)
            return max(0, mean - power.idle) * end.timeIntervalSince(start) / 3600
        }
        var same = true
        for index in 0..<400 {
            let start = t0.addingTimeInterval(Double((index * 104_729) % (14 * 86_400)) - 3600)
            let end = start.addingTimeInterval(Double((index * 31) % 900) + (index % 3 == 0 ? 0.5 : 60))
            let a = power.energy(from: start, to: end), b = slow(start, end)
            if (a == nil) != (b == nil) || abs((a ?? 0) - (b ?? 0)) > 1e-9 { same = false }
        }
        expect(same, "energy from the running sums is the pass over the minutes")
        expect(power.energy(from: t0.addingTimeInterval(-86_400), to: t0.addingTimeInterval(-80_000)) == nil, "nothing before the first minute")

        // 4,000 replies in 40 sessions over the last day, every call given its energy.
        let now = t0.addingTimeInterval(14 * 86_400)
        let replies = (0..<4000).map { index -> SavedReply in
            let start = now.addingTimeInterval(-86_000 + Double(index) * 20)
            return SavedReply(time: start.addingTimeInterval(8).timeIntervalSince1970, agent: "pi", session: "s\(index / 100)",
                              project: "/p", server: "localhost:8000", model: "qwen3", prompt: 10_000 + index, cached: 5000,
                              output: 300, durationMs: 8000, ttftMs: 900, stop: index % 5 == 4 ? "stop" : "toolUse")
        }
        let began = Date()
        let list = XRay.list(replies: replies, rows: [], days: 1, now: now, power: { _ in (power, "studio") })
        let took = Date().timeIntervalSince(began)
        equal(list.sessions.count, 40, "forty sessions told")
        expect(list.sessions.allSatisfy { $0.energyWh != nil }, "each with its energy")
        expect(took < 2, "the list of 4,000 replies takes \(String(format: "%.2f", took)) s")
        print("xRayPowerSpeed: list of 4,000 replies in \(String(format: "%.3f", took)) s")

        // Told again: the sessions that ended are kept, only the last (still going) is told anew.
        let again = Date()
        let second = XRay.list(replies: replies, rows: [], days: 1, now: now, power: { _ in (power, "studio") })
        let tookAgain = Date().timeIntervalSince(again)
        equal(second.sessions.map(\.energyWh), list.sessions.map(\.energyWh), "the kept stories tell the same")
        expect(tookAgain < took / 3, "told again from the kept stories in \(String(format: "%.3f", tookAgain)) s")
        print("xRayPowerSpeed: told again in \(String(format: "%.3f", tookAgain)) s")
        // A session that gained a reply is told anew.
        var more = replies
        more.insert(SavedReply(time: now.addingTimeInterval(-86_000 + 30).timeIntervalSince1970, agent: "pi", session: "s0", project: "/p",
                               server: "localhost:8000", model: "qwen3", prompt: 50_000, cached: 0, output: 300, durationMs: 4000,
                               ttftMs: 900, stop: "toolUse"), at: 2)
        let changed = XRay.list(replies: more, rows: [], days: 1, now: now, power: { _ in (power, "studio") })
        expect(changed.sessions.map(\.calls).contains(101), "a session with a new reply is told again")
    }
}
