import Foundation

/// The Doctor with joined tool calls: the slowest task lately named by its biggest part with a link to it, a
/// server not blamed for time before its calls reached it or on the way to it, and a slow way to the host.
extension Tests {
    static func doctorTasks() {
        let t0 = 1_800_000_000.0
        let now = Date(timeIntervalSince1970: t0 + 600)
        func reply(_ end: Double, _ seconds: Double, stop: String) -> SavedReply {
            SavedReply(time: t0 + end, agent: "oh-my-pi", session: "s1", server: "localhost:8080", model: "qwen3",
                       prompt: 4000, output: 300, durationMs: seconds * 1000, stop: stop)
        }
        func event(_ kind: String, _ at: Double, tool: String? = nil, id: String? = nil) -> SavedReply {
            SavedReply.event(kind, at: t0 + at, agent: "oh-my-pi", session: "s1", tool: tool, callId: id, ok: kind == "tool_end" ? true : nil)
        }
        func proxy(_ start: Double, _ end: Double, on: String?) -> SavedReply {
            var line = SavedReply.event("tool_call", at: t0 + end, agent: "oh-my-pi", session: MCPReports.sessionKey("abc"), tool: "mcp__search__find", ok: true)
            line.durationMs = (end - start) * 1000
            line.via = "mcp-proxy"
            line.rpc = "n:3"
            line.bytesIn = 300
            line.bytesOut = 52_000
            line.seenOn = on
            return line
        }
        // A 5 min task: the model 30 s, a call of 4 min 20 s that spent 1 min 40 s in the server on studio and
        // 2 min 30 s on the way, 10 s before it reached the proxy here; 10 s nothing saw.
        let lines = [event("task_start", 0), reply(20, 20, stop: "toolUse"), event("tool_start", 20, tool: "mcp__search__find", id: "c1"),
                     proxy(30, 280, on: nil), proxy(475, 575, on: "studio"), event("tool_end", 280, tool: "mcp__search__find", id: "c1"),
                     reply(290, 10, stop: "stop"), event("task_end", 300)].sorted { $0.time < $1.time }
        let studio = MCPTools.Place(kind: "member", machine: "studio", member: "m1")
        let places = XRay.ToolPlaces(locate: { tool in
            guard let split = MCPTools.split(tool: tool, servers: ["search"]) else { return nil }
            return MCPTools.Located(server: split.server, tool: split.tool, place: studio)
        }, agent: MCPTools.Place(kind: "here", machine: "forge"))
        let groups = XRay.groups(replies: lines, rows: [], since: Date(timeIntervalSince1970: t0 - 60))
        guard let group = groups.first else { expect(false, "no session"); return }
        let story = XRay.story(group, places: places)
        guard let slow = Doctor.SlowTask.slowest(story, source: group.source, key: group.key, now: now) else { expect(false, "no slow task"); return }
        equal(slow.agent, "oh-my-pi", "the agent")
        equal(slow.server, "search", "the server that took the most of its tool time")
        equal(slow.serverMachine, "studio", "and where it runs")
        equal(Int(slow.breakdown.seconds.rounded()), 300, "the whole task")
        let finding = Doctor.slowTask(slow).first
        equal(finding?.kind, "slowTask", "its kind")
        equal(finding?.severity, 1, "worth knowing")
        equal(finding?.title, "A slow task waited mostly on the way to search", "named by its biggest part: \(slow.breakdown.parts.map { "\($0.key) \($0.seconds)" })")
        expect(finding?.evidence.hasPrefix(slow.breakdown.sentence) == true, "the same sentence as Sessions: \(finding?.evidence ?? "")")
        expect(finding?.evidence.contains("Task 1 of oh-my-pi's session") == true, "which task")
        expect(finding?.advice.contains("network between this machine and studio") == true, "what to look at: \(finding?.advice ?? "")")
        equal(finding?.task?.number, 1, "a link to the task")

        // The link finds the session whatever its id's start, as long as the task overlaps it.
        let session = story.session
        equal(finding?.task?.session(in: [session]), session.id, "the session that holds it")
        var later = session
        later.id = "agent|oh-my-pi|s1|\(Int(t0 + 9000))"
        later.start = Date(timeIntervalSince1970: t0 + 9000)
        later.end = Date(timeIntervalSince1970: t0 + 9900)
        equal(finding?.task?.session(in: [later]), nil, "not a later sitting of the same session")
        var other = session
        other.id = "agent|codex|s1|\(Int(t0))"
        equal(finding?.task?.session(in: [other]), nil, "nor another agent's")
        let coded = try? JSONDecoder().decode(DoctorFinding.self, from: JSONEncoder().encode(finding))
        equal(coded?.task, finding?.task, "the link goes with the finding to other machines")
        let older = try? JSONDecoder().decode(DoctorFinding.self, from: Data(#"{"id":"x","kind":"busy","severity":1,"title":"t","evidence":"e","advice":"a"}"#.utf8))
        expect(older != nil && older?.task == nil, "a finding from before links has none")

        // Too old, or too short, is not said.
        equal(Doctor.SlowTask.slowest(story, source: group.source, key: group.key, now: now.addingTimeInterval(3600)) == nil, true, "a task that ended over an hour ago")
        let short = lines.filter { $0.time <= t0 + 100 }
        let shortStory = XRay.story(XRay.groups(replies: short, rows: [], since: Date(timeIntervalSince1970: t0 - 60))[0])
        equal(Doctor.SlowTask.slowest(shortStory, source: "agent", key: "oh-my-pi|s1", now: now) == nil, true, "a short task")

        // Without the proxies: the tool's time is the reporter's.
        let alone = XRay.story(XRay.groups(replies: lines.filter { $0.via == nil }, rows: [], since: Date(timeIntervalSince1970: t0 - 60))[0], places: places)
        let plain = Doctor.SlowTask.slowest(alone, source: "agent", key: "oh-my-pi|s1", now: now).flatMap { Doctor.slowTask($0).first }
        equal(plain?.title, "A slow task waited mostly on search", "reporter-confirmed time is the tool's")
        // Mostly the model.
        let thinking = [event("task_start", 0), reply(200, 200, stop: "stop"), event("task_end", 210)]
        let model = XRay.story(XRay.groups(replies: thinking, rows: [], since: Date(timeIntervalSince1970: t0 - 60))[0])
        equal(Doctor.SlowTask.slowest(model, source: "agent", key: "oh-my-pi|s1", now: now).flatMap { Doctor.slowTask($0).first }?.title,
              "A slow task waited mostly on the model", "the model")
        equal(Doctor.slowTask(nil).count, 0, "no slow task, no finding")
        equal(Doctor.diagnose(Doctor.Input(slowTask: slow, now: now)).first?.kind, "slowTask", "the Doctor says it")

        // Waits on the server: the time before its calls reached the proxy and on the way isn't the server's.
        let wait = MCPTools.waits([MCPTools.Work(agent: "oh-my-pi", calls: story.calls.map { ($0.start, $0.end) }, tools: story.tools)], now: now) { _ in nil }
        equal(wait.count, 1, "one wait, on search")
        guard let search = wait.first else { return }
        equal((search.seconds * 10).rounded() / 10, 100, "1 min 40 s in the server")
        equal((search.way * 10).rounded() / 10, 150, "2 min 30 s on the way")
        equal((search.before * 10).rounded() / 10, 10, "10 s before it reached the proxy")
        equal((search.whole * 10).rounded() / 10, 260, "the agent's whole wait")
        let ways = Doctor.toolWays(wait)
        equal(ways.map(\.kind), ["toolWay"], "the way to the tool host is slow")
        equal(ways.first?.title, "The way to the tool host is slow", "its title")
        expect(ways.first?.evidence.contains("58% of the time the agents waited on search") == true && ways.first?.evidence.contains("the MCP Proxy on studio") == true,
               "the figures: \(ways.first?.evidence ?? "")")
        expect(ways.first?.evidence.contains("The server itself took 1 min 40 s") == true, "and the server's own time")
        var quick = search
        quick.way = 50
        equal(Doctor.toolWays([quick]).count, 0, "under a minute on the way isn't said")
        quick.way = 120
        quick.seconds = 400
        equal(Doctor.toolWays([quick]).count, 0, "nor is a small share")
        // An agent with no reporter: its calls count on the way, but not in a share of working time it never told.
        let unreported = MCPTools.waits([MCPTools.Work(agent: "opencode", calls: [], tools: story.tools, reported: false)], now: now) { _ in nil }
        equal(unreported.first.map { [$0.runs, $0.unreportedRuns] }, [0, 1], "its call counts apart")
        equal(unreported.first.map { ($0.unreported * 10).rounded() / 10 }, 100, "with the server's time")
        equal(unreported.first?.share, 0, "and no share of working time")
        equal(Doctor.toolHosts(unreported).map(\.kind), ["toolWay"], "the way is still said; the host isn't blamed")
        var host = search
        host.seconds = 700
        host.working = 900
        host.hostCPU = 97
        expect(Doctor.toolHosts([host]).first?.evidence.contains("Left out: 10 s before the calls reached the MCP Proxy here and 2 min 30 s on the way there and back.") == true,
               "the host's finding says what it left out: \(Doctor.toolHosts([host]).first?.evidence ?? "")")
    }
}

/// Two MCP Proxies in a row, call by call: the middle call and the slowest, split into the server and the way.
extension Tests {
    static func pairedSplit() {
        let t0 = 1_800_000_000.0
        func proxy(_ id: Int, _ start: Double, _ end: Double, on: String?, tool: String = "mcp__search__find") -> SavedReply {
            var line = SavedReply.event("tool_call", at: t0 + end, agent: "claude", session: MCPReports.sessionKey("abc"), tool: tool, ok: true)
            line.durationMs = (end - start) * 1000
            line.via = "mcp-proxy"
            line.rpc = "n:\(id)"
            line.seenOn = on
            return line
        }
        // Three calls through both proxies (the far side's clock 300 s off), one only here, one of another server.
        let lines = [proxy(1, 0, 4, on: nil), proxy(1, 300.5, 302.5, on: "studio"),
                     proxy(2, 10, 12, on: nil), proxy(2, 310.2, 311.8, on: "studio"),
                     proxy(3, 20, 40, on: nil), proxy(3, 321, 324, on: "studio"),
                     proxy(4, 50, 51, on: nil),
                     proxy(5, 60, 70, on: nil, tool: "mcp__files__read")].sorted { $0.time < $1.time }
        let paired = MCPTools.paired(ToolCalls.join(ToolCalls.sightings(lines)))
        equal(paired.keys.sorted(), ["search"], "only calls both proxies timed, by server")
        equal(paired["search"]?.count, 3, "three of them")
        guard let split = MCPTools.PairSplit(paired["search"] ?? [], hours: 24) else { expect(false, "no split"); return }
        equal(split.calls, 3, "counted")
        equal(split.middle.seconds, 4, "the middle call by its whole time")
        equal(split.middle.inServer, 2, "its time in the server")
        equal(split.middle.onTheWay, 2, "and on the way")
        equal(split.slowest.seconds, 20, "the slowest")
        equal(split.slowest.onTheWay, 17, "mostly on the way")
        let line = split.line(machine: "studio")
        expect(line.hasPrefix("Over the last day, 3 calls timed by both MCP Proxies: the middle one took 4.0 s, 2.0 s in the server on studio and 2.0 s on the way there and back. The slowest took 20 s, at "),
               "said as the middle and the slowest: \(line)")
        expect(line.hasSuffix(", 17 s of it on the way."), "with the slowest's way")
        equal(MCPTools.PairSplit([], hours: 24) == nil, true, "no calls, no split")
        let one = MCPTools.PairSplit([MCPTools.PairedCall(whole: 27, inside: 24, end: t0)], hours: 24)?.line(machine: "bo")
        equal(one, "Over the last day, 1 call timed by both MCP Proxies: it took 27 s, 24 s in the server on bo and 3.0 s on the way there and back.", "one call")
        let inside = MCPTools.PairSplit([MCPTools.PairedCall(whole: 2, inside: 2.5, end: t0)], hours: 1)
        equal(inside?.middle.onTheWay, 0, "a far side a little longer than the near one (two clocks) is no negative way")
    }
}
