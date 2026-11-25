import Foundation

/// Each tool's calls across sessions: success, median and p90, the critical path, retries, tokens back and the
/// window before, from the tasks' traces.
extension Tests {
    static func toolStats() {
        let t0 = 1_800_000_000.0
        func reply(_ session: String, _ start: Double, _ seconds: Double, prompt: Int, output: Int, stop: String, ids: [String]? = nil) -> SavedReply {
            var line = SavedReply(time: t0 + start + seconds, agent: "oh-my-pi", session: session, server: "localhost:8080", model: "qwen3",
                                  prompt: prompt, cached: prompt / 2, output: output, durationMs: seconds * 1000, ttftMs: 800, stop: stop)
            line.toolCalls = ids
            return line
        }
        func tool(_ session: String, _ name: String, _ id: String, _ start: Double, _ end: Double, ok: Bool = true, bytes: Int? = nil) -> [SavedReply] {
            let begin = SavedReply.event("tool_start", at: t0 + start, agent: "oh-my-pi", session: session, tool: name, callId: id)
            var done = SavedReply.event("tool_end", at: t0 + end, agent: "oh-my-pi", session: session, tool: name, callId: id, ok: ok)
            done.bytesOut = bytes
            return [begin, done]
        }
        // Today: step 1 asks for web_search and read_file side by side; step 2 for grep, which fails and is run again.
        var lines = [SavedReply.event("task_start", at: t0, agent: "oh-my-pi", session: "now"),
                     reply("now", 0, 6, prompt: 12_400, output: 320, stop: "toolUse", ids: ["a", "b"]),
                     reply("now", 22, 3, prompt: 18_100, output: 200, stop: "toolUse", ids: ["c", "d"]),
                     reply("now", 30, 4, prompt: 18_600, output: 150, stop: "stop"),
                     SavedReply.event("task_end", at: t0 + 34.5, agent: "oh-my-pi", session: "now", ok: true, stop: "stop")]
        lines += tool("now", "read_file", "a", 6.2, 6.4, bytes: 1_000) + tool("now", "web_search", "b", 6.1, 21.1, bytes: 19_000)
            + tool("now", "grep", "c", 25.1, 25.3, ok: false) + tool("now", "grep", "d", 25.4, 29.4)
        // A day and a half before: web_search was quick.
        let old = -1.5 * 86_400.0
        lines += [SavedReply.event("task_start", at: t0 + old, agent: "oh-my-pi", session: "then"),
                  reply("then", old, 2, prompt: 5_000, output: 100, stop: "toolUse", ids: ["x"]),
                  reply("then", old + 5, 2, prompt: 6_000, output: 100, stop: "stop"),
                  SavedReply.event("task_end", at: t0 + old + 7.5, agent: "oh-my-pi", session: "then", ok: true, stop: "stop")]
        lines += tool("then", "web_search", "x", old + 2.1, old + 4.6, bytes: 2_000)
        lines.sort { $0.time < $1.time }
        let stories = XRay.groups(replies: lines, rows: [], since: Date(timeIntervalSince1970: t0 - 3 * 86_400)).map { XRay.story($0) }
        equal(stories.count, 2, "two sessions")
        let answer = ToolStats.answer(stories, days: 1, now: Date(timeIntervalSince1970: t0 + 3_600))
        equal(answer.calls, 4, "today's four calls only")
        equal(answer.tasks, 1, "in one task")
        equal(answer.links, "exact", "linked by call id")
        equal(answer.tools.map(\.name), ["web_search", "grep", "read_file"], "the most time first")
        let byName = Dictionary(answer.tools.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let web = byName["web_search"], grep = byName["grep"], read = byName["read_file"]
        equal(web?.calls, 1, "web_search once today")
        expect(abs((web?.median ?? 0) - 15) < 0.001, "web_search took 15 s, got \(web?.median ?? 0)")
        equal(web?.tokensBack, 5_111, "its share of what step 2's prompt grew by, by bytes")
        equal(web?.rereadTokens, 10_222, "carried by step 2 and step 3")
        equal(web?.before?.calls, 1, "the day before had one call")
        expect(abs((web?.before?.median ?? 0) - 2.5) < 0.001, "and it took 2.5 s")
        equal(read?.critical, 0, "read_file ran inside web_search's time: none of it on the critical path")
        expect(abs((read?.seconds ?? 0) - 0.2) < 0.001, "but its own time counts")
        equal(grep?.calls, 2, "grep twice")
        equal(grep?.failed, 1, "once failed")
        equal(grep?.retries, 1, "run again after failing")
        expect(abs((grep?.success ?? 0) - 0.5) < 0.001, "half worked")
        equal(grep?.slowest.session, stories.first { $0.session.name == "oh-my-pi" && $0.tasks.first?.start ?? .distantPast > Date(timeIntervalSince1970: t0 - 60) }?.session.id,
              "the slowest call opens today's trace")
        equal(grep?.slowest.task, 1, "task 1")
        equal(grep?.examples.map(\.ok), [true, false], "its slowest call, then the failed one")
        equal(web?.rereads, 2, "two prompts carried web_search's answer")
        expect(abs(answer.taskSeconds - 34.5) < 0.001, "the task's time, which the critical path is a share of: \(answer.taskSeconds)")
        equal(answer.agents, ["oh-my-pi"], "the agents to narrow to")
        equal(ToolStats.answer(stories, days: 1, agent: "codex", now: Date(timeIntervalSince1970: t0 + 3_600)).calls, 0, "narrowed to another agent")
        equal(web?.days.count, 1, "one day, one point")
        equal(ToolStats.answer(stories, days: 1, now: Date(timeIntervalSince1970: t0 + 5 * 86_400)).tools.count, 0, "nothing in a quiet window")

        // The Doctor: a tool that got slower, one that fails often, one whose answers fill the context.
        var busy = answer
        busy.tools = busy.tools.map { tool in
            var tool = tool
            switch tool.name {
            case "web_search":
                tool.calls = 25; tool.p90 = 10; tool.median = 4; tool.tokensBack = 900
                tool.before = ToolStats.Before(calls: 30, failed: 0, median: 2, p90: 3)
                tool.split = ToolStats.Split(calls: 20, beforeServer: 1, onTheWay: 2, inServer: 90)
            case "grep":
                tool.calls = 30; tool.failed = 12; tool.success = 0.6; tool.retries = 9
            default:
                tool.calls = 12; tool.tokensBack = 6_800; tool.rereads = 8.7
            }
            return tool
        }
        let found = Doctor.tools(busy)
        equal(found.map(\.kind), ["toolSlower", "toolFails", "toolContext"], "one finding each")
        equal(found.first?.title, "web_search got slower", "named")
        expect(found.first?.evidence.contains("from 3.0 s to 10.0 s") == true || found.first?.evidence.contains("from 3") == true, "with the p90s: \(found.first?.evidence ?? "")")
        expect(found.first?.evidence.contains("Most of its time is in the server") == true, "and where its time went")
        equal(found.first?.task?.number, 1, "a link to the slowest call's task")
        equal(found.first?.task?.session.hasSuffix("|"), false, "by the session's key, without its start")
        equal(found[1].title, "grep fails 40% of the time", "how often")
        equal(found[1].task?.start, grep?.examples.first { $0.ok == false }?.start, "a link to a failed call")
        expect(found[2].evidence.contains("8.7 prompts carried it"), "how many prompts carried it: \(found[2].evidence)")
        equal(Doctor.tools(answer).count, 0, "too few calls for any")

        let text = MCP.toolStatsText(answer, tool: "grep")
        expect(text.contains("grep: 2×, 50% worked"), "the MCP tool names the tool and how often it worked: \(text)")
        expect(text.contains("1 retried after failing"), "and its retries")
        equal(MCP.toolStatsText(answer, tool: "nothing"), "No calls of a tool like nothing in the last day.", "no such tool")
    }
}
