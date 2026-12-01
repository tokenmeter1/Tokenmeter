import Foundation

/// What agents are running now: a tool call shown from its start (the reporter's, or the MCP Proxy's as it is
/// asked), ended once, late past its tool's usual time.
extension Tests {
    @MainActor static func agentLive() {
        let store = AgentLiveStore()
        let now = Date()
        func report(_ text: String) -> AgentReport? { AgentReport.parse(Data(text.utf8), now: now) }
        let ms = Int(now.timeIntervalSince1970 * 1000)
        // The reporter sees web_search start 40 s ago, and read_file start and end.
        for line in [#"{"v":2,"event":"task_start","agent":"pi","session":"s","time":\#(ms - 60_000)}"#,
                     #"{"v":2,"event":"tool_start","agent":"pi","session":"s","tool":"mcp__search__web_search","callId":"a","time":\#(ms - 40_000)}"#,
                     #"{"v":2,"event":"tool_start","agent":"pi","session":"s","tool":"read_file","callId":"b","time":\#(ms - 39_000)}"#,
                     #"{"v":2,"event":"tool_end","agent":"pi","session":"s","tool":"read_file","callId":"b","ok":true,"time":\#(ms - 38_500)}"#] {
            if let parsed = report(line) { store.note(parsed, now: now) }
        }
        var answer = store.answer(now: now, usual: ["web_search|search": (p90: 12, median: 5, calls: 30)])
        equal(answer.running.map(\.name), ["Task", "web_search"], "the task and the search running, longest first")
        let search = answer.running.first { $0.name == "web_search" }
        equal(search?.server, "search", "its MCP server")
        equal(search?.late, true, "40 s is past its p90 of 12 s")
        equal(search?.lateBasis, "p90 of 30 calls this week", "and says against what")
        expect(abs((search?.seconds ?? 0) - 40) < 0.01, "running 40 s")
        equal(search?.usual, 5, "usually 5 s")
        equal(search?.link?.session, "agent|pi|s", "its task on the Sessions page")
        equal(answer.recent.map(\.name), ["read_file"], "read_file ended")
        expect(abs((answer.recent.first?.seconds ?? 0) - 0.5) < 0.01, "in half a second")
        // Without a week of calls, 30 s is late.
        equal(store.answer(now: now).running.first { $0.name == "web_search" }?.lateBasis, "30 s", "the default")

        // The MCP Proxy sees a call asked, then files it at its end; the reporter's end of the same call comes too.
        store.started(AgentLive.Item(kind: "tool", agent: "claude-code", session: "", name: "find", server: "search",
                                     start: now.addingTimeInterval(-5), via: "mcp-proxy", key: "proxy|search|n:7"))
        equal(store.answer(now: now).running.contains { $0.name == "find" }, true, "running from the proxy's start")
        if let filed = report(#"{"v":2,"event":"tool_call","agent":"claude-code","tool":"mcp__search__find","via":"mcp-proxy","rpc":"n:7","durationMs":4800,"ok":true,"time":\#(ms - 200)}"#) {
            store.note(filed, now: now)
        }
        if let end = report(#"{"v":2,"event":"tool_end","agent":"pi","session":"s","tool":"mcp__search__web_search","callId":"a","ok":true,"time":\#(ms - 100)}"#) {
            store.note(end, now: now)
        }
        answer = store.answer(now: now)
        equal(answer.running.map(\.name), ["Task"], "both calls ended")
        equal(answer.recent.map(\.name), ["web_search", "find", "read_file"], "newest first")
        equal(answer.recent.first { $0.name == "find" }?.via, "mcp-proxy", "seen by the proxy")
        expect(abs((answer.recent.first { $0.name == "find" }?.seconds ?? 0) - 4.8) < 0.01, "its time from the proxy")
        expect(abs((answer.recent.first?.seconds ?? 0) - 39.9) < 0.01, "web_search took 39.9 s")

        // The reporter and the proxy both see one call: shown once, on the agent's clock, with both named.
        if let start = report(#"{"v":2,"event":"tool_start","agent":"pi","session":"s","tool":"mcp__search__find","callId":"c","time":\#(ms - 3_000)}"#) {
            store.note(start, now: now)
        }
        store.started(AgentLive.Item(kind: "tool", agent: "pi", session: "", name: "find", server: "search",
                                     start: now.addingTimeInterval(-2.95), via: "mcp-proxy", key: "proxy|search|n:8"))
        equal(store.answer(now: now).running.filter { $0.name == "find" }.map(\.via), ["reporter"], "running once, from the reporter's start")
        if let filed = report(#"{"v":2,"event":"tool_call","agent":"pi","tool":"mcp__search__find","via":"mcp-proxy","rpc":"n:8","durationMs":2900,"ok":true,"time":\#(ms - 50)}"#) {
            store.note(filed, now: now)
        }
        if let end = report(#"{"v":2,"event":"tool_end","agent":"pi","session":"s","tool":"mcp__search__find","callId":"c","ok":true,"time":\#(ms - 40)}"#) {
            store.note(end, now: now)
        }
        answer = store.answer(now: now)
        equal(answer.running.map(\.name), ["Task"], "no call left running")
        equal(answer.recent.filter { $0.name == "find" }.count, 2, "the earlier find and this one, once each")
        equal(answer.recent.first?.via, "reporter+mcp-proxy", "seen by both")
        equal(answer.recent.first?.session, "s", "with the reporter's session")
        expect(abs((answer.recent.first?.seconds ?? 0) - 2.96) < 0.01, "the agent's wait, 3 s less 40 ms: \(answer.recent.first?.seconds ?? 0)")

        // The ring keeps 200.
        for index in 0..<250 {
            store.ended(AgentLive.Item(kind: "step", agent: "pi", session: "s", name: "qwen", start: now, end: now, key: "k\(index)"))
        }
        equal(store.answer(now: now).recent.count, 200, "the last 200")
        // The feed is the Linux service's (Linux/Endpoints.swift); the Mac's checks are built from App/ alone.
        #if os(Linux)
        equal(StatusEndpoint.feedKeep("/agents/live"), 0, "live in the feed")
        #endif
    }
}
