import Foundation

/// Tool calls put together from every witness: the agent's reporter, the MCP Proxy near the agent and the one on
/// the server's machine. Each call counts once, and each figure comes from the witness closest to it.
extension Tests {
    static func toolCalls() {
        let t0 = 1_800_000_000.0
        func reporter(_ tool: String, _ id: String, _ start: Double, _ end: Double?, agent: String = "claude-code",
                      session: String = "s1", on: String? = nil, ok: Bool = true) -> [SavedReply] {
            var first = SavedReply.event("tool_start", at: t0 + start, agent: agent, session: session, tool: tool, callId: id)
            first.seenOn = on
            guard let end else { return [first] }
            var last = SavedReply.event("tool_end", at: t0 + end, agent: agent, session: session, tool: tool, callId: id, ok: ok)
            last.seenOn = on
            return [first, last]
        }
        func proxy(_ tool: String, _ rpc: String, _ start: Double, _ end: Double, agent: String = "claude-code",
                   session: String = "abc", on: String? = nil, via: String = "mcp-proxy", ok: Bool = true) -> SavedReply {
            var line = SavedReply.event("tool_call", at: t0 + end, agent: agent, session: MCPReports.sessionKey(session), tool: tool, ok: ok)
            line.durationMs = (end - start) * 1000
            line.via = via
            line.rpc = rpc
            line.bytesIn = 120
            line.bytesOut = 4000
            line.seenOn = on
            return line
        }
        func join(_ events: [SavedReply]) -> [ToolCalls.Call] { ToolCalls.join(ToolCalls.sightings(events)) }

        // MARK: The proxy's lines.
        let raw = MCPReports.sessionKey("0f9c2e4b-secret-session")
        equal(raw.count, 14, "an MCP session is kept as a short hash")
        expect(raw.hasPrefix("m:"), "marked as hashed")
        equal(MCPReports.sessionKey(raw), raw, "hashing twice changes nothing")
        equal(MCPReports.sessionKey(""), "", "no session stays none")
        let call = MCPSniffer.Call(tool: "find", start: Date(timeIntervalSince1970: t0), end: Date(timeIntervalSince1970: t0 + 2.5),
                                   ok: true, bytesIn: 80, bytesOut: 900, rpc: "n:7")
        let lines = MCPReports.lines(call, server: "search", client: "Claude Code", session: "0f9c2e4b-secret-session", via: "mcp-proxy")
        let text = String(decoding: lines, as: UTF8.self)
        expect(!text.contains("secret"), "the MCP session itself is not written down")
        let reports = lines.split(separator: 0x0A).compactMap { AgentReport.parse(Data($0), now: Date(timeIntervalSince1970: t0 + 100)) }
        equal(reports.map(\.event.rawValue), ["tool_call"], "one line a call")
        equal(reports.first?.durationMs, 2500, "with how long it took")
        equal(reports.first?.rpc, "n:7", "and its JSON-RPC id")
        let saved = reports.map { SavedReply($0) }
        equal(saved.first?.time, t0 + 2.5, "filed at its end")
        equal(saved.first?.session, raw, "under the hashed session")
        equal(ToolCalls.sightings(saved).first.map { [$0.start, $0.end ?? 0] }, [t0, t0 + 2.5], "read back as its start and end")
        // A line of 0.8.16: a start and an end, with the session as it came.
        var oldStart = SavedReply.event("tool_start", at: t0, agent: "claude-code", session: "0f9c2e4b-secret-session", tool: "mcp__search__find", callId: "p1")
        oldStart.via = "mcp-proxy"
        var oldEnd = SavedReply.event("tool_end", at: t0 + 3, agent: "claude-code", session: "0f9c2e4b-secret-session", tool: "mcp__search__find", callId: "p1", ok: true)
        oldEnd.via = "mcp-proxy"
        let old = ToolCalls.sightings([oldStart, oldEnd])
        equal(old.map { [$0.session, "\($0.seconds ?? 0)", $0.witness.rawValue] }, [[raw, "3.0", "proxy"]], "old lines are read too, their session hashed")

        // MARK: Reporter and proxy on one machine.
        let both = join(reporter("mcp__search__find", "r1", 0, 20) + [proxy("mcp__search__find", "n:1", 1.2, 19.8)])
        equal(both.count, 1, "seen twice, one call")
        equal(both.first.map { [$0.reporterConfirmed, $0.proxyObserved] }, [true, true], "reporter-confirmed and proxy-observed")
        equal(both.first?.waited, 20, "the agent waited the reporter's time")
        equal(both.first.flatMap(\.beforeServer).map { ($0 * 10).rounded() / 10 }, 1.4, "of which the proxy didn't see 1.4 s")
        equal(both.first?.inServer, nil, "with one proxy the server's own time isn't known")
        equal(both.first?.bytesOut, 4000, "the proxy's bytes")
        equal(both.first?.session, "s1", "in the agent's session")

        // Another tool, another agent, or a proxy call outside the reporter's are other calls.
        equal(join(reporter("mcp__search__find", "r1", 0, 20) + [proxy("mcp__files__read", "n:1", 1, 2)]).count, 2, "another tool is another call")
        equal(join(reporter("mcp__search__find", "r1", 0, 20) + [proxy("mcp__search__find", "n:1", 1, 2, agent: "codex")]).count, 2, "another agent's call is its own")
        equal(join(reporter("mcp__search__find", "r1", 0, 20) + [proxy("mcp__search__find", "n:1", 25, 30)]).count, 2, "a call after the reporter's isn't it")
        equal(join(reporter("mcp__Search__find", "r1", 0, 20) + [proxy("mcp__search__find", "n:1", 1, 2)]).count, 1, "names are compared folded")
        equal(join(reporter("mcp__search__find", "r1", 0, 20) + [proxy("mcp__search__find", "n:1", 1, 2, agent: "mcp-client")]).count, 1, "a client that never said its name can be any agent")

        // Two calls of one tool at once: each proxy call goes to the reporter's call it sits in.
        let parallel = join(reporter("mcp__search__find", "a", 0, 10) + reporter("mcp__search__find", "b", 0.3, 4)
                            + [proxy("mcp__search__find", "n:1", 0.1, 9.9), proxy("mcp__search__find", "n:2", 0.4, 3.8)])
        equal(parallel.count, 2, "two at once are two")
        equal(parallel.map { $0.near?.rpc ?? "" }, ["n:1", "n:2"], "each paired with its own")

        // A call still running.
        let running = join(reporter("mcp__search__find", "r1", 0, nil) + [proxy("mcp__search__find", "n:1", 0.2, 5)])
        equal(running.count, 1, "a proxy call inside a call still waited on is it")
        equal(running.first?.end, nil, "still running for the agent")

        // MARK: Session binding.
        let bound = join(reporter("mcp__search__find", "r1", 0, 5) + reporter("mcp__search__find", "r2", 10, 15)
                         + [proxy("mcp__search__find", "n:1", 0.1, 4.9), proxy("mcp__search__find", "n:2", 10.1, 14.9),
                            proxy("mcp__search__find", "n:3", 30, 33)])
        equal(bound.count, 3, "three calls")
        equal(bound.last.map { [$0.session ?? "", "\($0.bound)", "\($0.reporterConfirmed)"] }, ["s1", "true", "false"], "the proxy's own call joins the session it is bound to")
        let once = join(reporter("mcp__search__find", "r1", 0, 5) + [proxy("mcp__search__find", "n:1", 0.1, 4.9), proxy("mcp__search__find", "n:3", 30, 33)])
        equal(once.last?.session, nil, "one match doesn't bind a session")
        let torn = join(reporter("mcp__search__find", "r1", 0, 5) + reporter("mcp__search__find", "r2", 10, 15, session: "s2")
                        + reporter("mcp__search__find", "r3", 20, 25)
                        + [proxy("mcp__search__find", "n:1", 0.1, 4.9), proxy("mcp__search__find", "n:2", 10.1, 14.9),
                           proxy("mcp__search__find", "n:4", 20.1, 24.9), proxy("mcp__search__find", "n:3", 30, 33)])
        equal(torn.last?.session, nil, "an MCP session that matched two agent sessions binds to neither")

        // MARK: Two proxies in a row: exact, whatever the other machine's clock says.
        let pair = join(reporter("mcp__search__find", "r1", 0, 10)
                        + [proxy("mcp__search__find", "n:5", 1, 9.5), proxy("mcp__search__find", "n:5", 301.5, 309, on: "studio")])
        equal(pair.count, 1, "the same call through two proxies is one call")
        equal(pair.first.map { [$0.near?.seenOn ?? "?", $0.far?.seenOn ?? "?"] }, ["", "studio"], "the longer is the near one")
        equal(pair.first?.inServer, 7.5, "the far proxy's time is the server's")
        equal(pair.first?.onTheWay, 1, "the rest of the near proxy's is on the way")
        equal(pair.first?.beforeServer, 1.5, "the rest of the agent's wait came before")
        let other = join([proxy("mcp__search__find", "n:5", 1, 9.5), proxy("mcp__search__find", "n:5", 1, 9.5, session: "xyz", on: "studio")])
        equal(other.count, 2, "the same id in another session is another call")
        let later = join([proxy("mcp__search__find", "n:5", 1, 9.5), proxy("mcp__search__find", "n:5", 5000, 5001, on: "studio")])
        equal(later.count, 2, "the same id an hour later is another call")

        // MARK: The reporter here, the only proxy on the server's machine, its clock 4 s behind.
        var far: [SavedReply] = []
        for index in 0..<5 {
            let start = Double(index) * 20
            far += reporter("mcp__search__find", "c\(index)", start, start + 6)
            far.append(proxy("mcp__search__find", "n:\(index)", start + 0.5 - 4, start + 5.8 - 4, on: "studio"))
        }
        let across = join(far)
        equal(across.count, 5, "each call matched across machines")
        equal(across.allSatisfy { $0.far?.seenOn == "studio" && $0.near == nil }, true, "a lone proxy on the server's machine is the far one")
        equal(across.first?.inServer.map { ($0 * 10).rounded() / 10 }, 5.3, "its time is the server's")
        equal(across.first?.start, t0, "on the reporter's clock")
        let unsure = join(reporter("mcp__search__find", "r1", 0, 6) + [proxy("mcp__search__find", "n:1", 30, 31, on: "studio")])
        equal(unsure.count, 2, "with no clock to go by, a call far off in time stays its own")

        // MARK: Only a proxy saw it: no reporter at all.
        let alone = join([proxy("mcp__files__read", "n:1", 0, 2, agent: "opencode"), proxy("mcp__files__read", "n:2", 5, 6, agent: "opencode", via: "mcp-wrap")])
        equal(alone.map(\.agent), ["opencode", "opencode"], "under the client's name")
        equal(alone.map { $0.near?.witness.rawValue ?? "" }, ["proxy", "wrap"], "with how it was seen")
        equal(alone.first?.waited, nil, "how long the agent waited isn't known")
        equal(alone.first?.seconds, 2, "the proxy's time is the call's")

        // MARK: The Machine Room counts each call once.
        let room = MCPTools.calls(reporter("mcp__search__find", "r1", 0, 20) + [proxy("mcp__search__find", "n:1", 0.2, 19.8),
                                                                              proxy("mcp__search__find", "n:2", 60, 70)]) { _ in ("search", "here", "here") }
        equal(room.count, 2, "the call both saw is one; the proxy's own counts too")
        equal(room.first.flatMap { call in call.end.map { $0 - call.start } }, 20, "the agent's time for the one both saw")
        equal(room.map(\.seenPassing), [false, true], "the proxy's own is marked as seen passing")
    }
}

/// J's one-minute test: a slow task, and where its wait went (the model, a tool, or nothing watching), with the
/// evidence. A model that takes 20 s and 8 s, a tool of 30 s behind two MCP Proxies with 2.5 s before the call
/// reached the first, and 10 s nobody saw.
extension Tests {
    static func waitBreakdown() {
        let t0 = 1_800_000_000.0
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
        let lines = [event("task_start", 0), reply(20, 20, stop: "toolUse"), event("tool_start", 20, tool: "mcp__search__find", id: "c1"),
                     proxy(22.5, 49.5, on: nil), proxy(323, 348, on: "studio"), event("tool_end", 50, tool: "mcp__search__find", id: "c1"),
                     reply(58, 8, stop: "stop"), event("task_end", 68)].sorted { $0.time < $1.time }
        let groups = XRay.groups(replies: lines, rows: [], since: Date(timeIntervalSince1970: t0 - 60))
        equal(groups.map(\.source), ["agent"], "one session, the agent's; the proxy's lines make no session of their own")
        guard let group = groups.first else { return }
        equal(group.tools.count, 1, "the tool call, once")
        let story = XRay.story(group)
        guard let task = story.tasks.first, let wait = task.breakdown else { expect(false, "no breakdown"); return }
        equal(Int(wait.seconds.rounded()), 68, "the whole task")
        equal(wait.parts.map(\.key), ["model", "server", "way", "before", "unseen"], "model, the tool's three parts, not seen")
        equal(Int(wait.seconds("model").rounded()), 28, "the model's 28 s")
        equal((wait.seconds("server") * 10).rounded() / 10, 25, "25 s in the server")
        equal((wait.seconds("way") * 10).rounded() / 10, 2, "2 s on the way")
        equal((wait.seconds("before") * 10).rounded() / 10, 3, "3 s before it reached the server")
        equal(Int(wait.seconds("unseen").rounded()), 10, "10 s nothing saw")
        equal((wait.parts.map(\.seconds).reduce(0, +) * 1000).rounded() / 1000, 68, "the parts add up to the task exactly")
        equal(wait.sentence, "This task took 1 min 8 s: model 28 s, tools 30 s (25 s in the server on studio, 2.0 s on the way, 3.0 s before it reached the server), not seen 10 s.", "said in one sentence")
        equal(wait.watching, "Seen by oh-my-pi's reporter, the MCP Proxy here and the MCP Proxy on studio.", "with who was watching")
        expect(wait.parts.first { $0.key == "server" }?.evidence.first?.contains("MCP Proxy on studio 25 s (in the server)") == true, "the server's part shows its evidence")
        expect(wait.parts.first { $0.key == "unseen" }?.evidence.first?.contains("no model request and no tool call running") == true, "and so does not seen")
        equal(story.tools.first?.seenBy ?? [], ["reporter-confirmed", "proxy-observed"], "the run says who saw it")
        equal(story.tools.first?.bytesOut, 52_000, "with the proxy's bytes")

        // The reporter alone: the tool's time is the reporter's, and the hint says what would split it.
        let alone = lines.filter { $0.via == nil }
        let plain = XRay.story(XRay.groups(replies: alone, rows: [], since: Date(timeIntervalSince1970: t0 - 60))[0]).tasks.first?.breakdown
        equal(plain?.parts.map(\.key) ?? [], ["model", "reporter", "unseen"], "reporter-confirmed only")
        expect(plain?.missing?.contains("Put the MCP Proxy in front of search") == true, "and the proxy that would split it")

        // A format 1 reporter: tool time is inferred from the stop reason.
        let old = [reply(20, 20, stop: "toolUse"), reply(58, 8, stop: "stop")]
        let inferred = XRay.story(XRay.groups(replies: old, rows: [], since: Date(timeIntervalSince1970: t0 - 60))[0]).tasks.first?.breakdown
        equal(inferred?.parts.map(\.key) ?? [], ["model", "inferred"], "a gap after a tool stop is an inferred tool")

        // An agent seen only through the MCP Proxy is a session of its own, its calls one task.
        var only = proxy(10, 14, on: nil)
        only.agent = "opencode"
        let mcp = XRay.groups(replies: [only], rows: [], since: Date(timeIntervalSince1970: t0 - 60))
        equal(mcp.map(\.source), ["mcp"], "a session seen through the proxy")
        let mcpStory = mcp.first.map { XRay.story($0) }
        equal(mcpStory?.tasks.first?.breakdown?.sentence, "This task took 4.0 s: tools 4.0 s (4.0 s proxy-observed).", "its calls told as one task")
        equal(mcpStory?.session.name, "opencode", "under the client's name")
    }
}
