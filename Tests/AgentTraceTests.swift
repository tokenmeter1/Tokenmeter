import Foundation

/// A task's agent loop as a tree: steps, the tools each asked for (by call id, or by time when the reporter sent no
/// ids), a subagent's steps under the tool call that started it, and the time nothing was seen as its own rows.
extension Tests {
    static func agentTrace() {
        let t0 = 1_800_000_000.0
        func reply(_ start: Double, _ seconds: Double, prompt: Int, output: Int, stop: String, ids: [String]? = nil,
                   sub: Bool = false) -> SavedReply {
            var line = SavedReply(time: t0 + start + seconds, agent: "oh-my-pi", session: "s1", server: "localhost:8080", model: "qwen3",
                                  prompt: prompt, cached: prompt / 2, output: output, durationMs: seconds * 1000, ttftMs: 800, stop: stop)
            line.toolCalls = ids
            line.subagent = sub ? true : nil
            return line
        }
        func tool(_ name: String, _ id: String, _ start: Double, _ end: Double, bytes: Int? = nil, sub: Bool = false) -> [SavedReply] {
            var begin = SavedReply.event("tool_start", at: t0 + start, agent: "oh-my-pi", session: "s1", tool: name, callId: id)
            var done = SavedReply.event("tool_end", at: t0 + end, agent: "oh-my-pi", session: "s1", tool: name, callId: id, ok: true)
            done.bytesOut = bytes
            if sub { begin.subagent = true; done.subagent = true }
            return [begin, done]
        }
        var subStart = SavedReply.event("task_start", at: t0 + 33.05, agent: "oh-my-pi", session: "s1")
        subStart.subagent = true
        var lines = [SavedReply.event("task_start", at: t0, agent: "oh-my-pi", session: "s1"),
                     reply(0, 6.1, prompt: 12_400, output: 320, stop: "toolUse", ids: ["a", "b"]),
                     reply(23.2, 9.7, prompt: 18_100, output: 410, stop: "toolUse", ids: ["c"]),
                     subStart,
                     reply(33.1, 2.9, prompt: 3_100, output: 120, stop: "toolUse", sub: true),
                     reply(36.5, 4.3, prompt: 3_600, output: 260, stop: "stop", sub: true),
                     reply(43, 5.2, prompt: 19_000, output: 180, stop: "stop"),
                     SavedReply.event("task_end", at: t0 + 48.2, agent: "oh-my-pi", session: "s1", ok: true, stop: "stop")]
        lines += tool("read_file", "a", 6.2, 6.4, bytes: 1_000) + tool("web_search", "b", 6.1, 21.1, bytes: 19_000)
            + tool("Task", "c", 33.0, 40.9) + tool("grep", "g", 36.0, 36.4, sub: true)
        lines.sort { $0.time < $1.time }
        let groups = XRay.groups(replies: lines, rows: [], since: Date(timeIntervalSince1970: t0 - 60))
        guard let group = groups.first else { expect(false, "no session"); return }
        equal(groups.count, 1, "the subagent's lines stay in the agent's session")
        let story = XRay.story(group)
        equal(story.tasks.count, 1, "a subagent's own task start doesn't split the task")
        equal(story.marks.filter { $0.kind == "compaction" }.count, 0, "a subagent's smaller context is no compaction")
        // Without task events, a subagent's final answer doesn't end your task either.
        let untold = XRay.story(XRay.groups(replies: lines.filter { !["task_start", "task_end"].contains($0.kind ?? "") }, rows: [],
                                            since: Date(timeIntervalSince1970: t0 - 60))[0])
        equal(untold.tasks.count, 1, "one task when the replies alone tell it")
        guard let trace = XRay.trace(story, task: 1) else { expect(false, "no trace"); return }
        equal(trace.rows.map(\.label), ["Step 1", "web_search", "read_file", "Not seen", "Step 2", "Task", "Step 1", "grep",
                                        "Step 2", "Not seen", "Step 3"], "the rows in reading order")
        equal(trace.rows.map(\.depth), [0, 1, 1, 0, 0, 1, 2, 3, 2, 0, 0], "tools under their step, the subagent under its Task call")
        let rows = Dictionary(trace.rows.map { ("\($0.label)@\($0.depth)@\(Int($0.start.timeIntervalSince1970 - t0))", $0) }, uniquingKeysWith: { a, _ in a })
        let web = rows["web_search@1@6"], read = rows["read_file@1@6"], grep = rows["grep@3@36"]
        equal(web?.link, "exact", "web_search linked by call id")
        equal(grep?.link, "inferred", "grep, whose step named no ids, linked by time")
        equal(trace.links, "mixed", "both kinds of link")
        equal(read?.alongside, true, "read_file ran inside web_search's time")
        equal(web?.alongside, nil, "web_search is on the critical path")
        // Step 2's prompt grew by 18,100 - 12,400 - 320 = 5,380 tokens, shared 1 KB to 19 KB.
        equal(web?.tokensBack, 5_111, "web_search's share of the tokens by answer size")
        equal(read?.tokensBack, 269, "read_file's share")
        equal(web?.tokensSplit, "bytes", "split by bytes")
        equal(web?.rereads, 2, "sent again by Step 2 and Step 3")
        equal(rows["Step 1@0@0"]?.asked, 2, "Step 1 asked for two tools")
        equal(rows["Step 3@0@43"]?.final, true, "Step 3 was the final answer")
        expect(abs(trace.notSeen - 4.3) < 0.001, "not seen 2.1 + 0.1 + 2.1 s (the 0.1 s without a row), got \(trace.notSeen)")
        let unseen = trace.rows.filter { $0.kind == "unseen" }
        equal(unseen.first?.evidence.first?.hasSuffix("Nothing reported between web_search ending and Step 2 starting"), true,
              "a not seen row says what came before and after it")
        equal(XRay.trace(story, task: 2), nil, "no such task")

        // A reply that names no ids: every tool is placed by time.
        let plain = lines.map { line -> SavedReply in var copy = line; copy.toolCalls = nil; return copy }
        let plainStory = XRay.story(XRay.groups(replies: plain, rows: [], since: Date(timeIntervalSince1970: t0 - 60))[0])
        equal(XRay.trace(plainStory, task: 1)?.links, "inferred", "all linked by time")

        // The report line carries both new fields, and they survive saving.
        let text = #"{"v":2,"event":"reply","agent":"pi","baseUrl":"http://localhost:8080/v1","model":"q","subagent":true,"toolCalls":["x1","x2"]}"#
        let parsed = AgentReport.parse(Data(text.utf8))
        equal(parsed?.toolCalls, ["x1", "x2"], "toolCalls read")
        equal(parsed?.subagent, true, "subagent read")
        if let parsed {
            let saved = SavedReply(parsed)
            let again = try? JSONDecoder().decode(SavedReply.self, from: JSONEncoder().encode(saved))
            equal(again?.toolCalls, ["x1", "x2"], "toolCalls saved")
            equal(again?.subagent, true, "subagent saved")
        }
    }
}
