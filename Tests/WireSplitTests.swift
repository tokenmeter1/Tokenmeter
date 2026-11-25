import Foundation

/// Slow tool or large answer: the MCP Proxy noting when an answer began, answers too large to parse still
/// ending their call with their size, the split and verdict of a call, and the parts of a task's wait.
extension Tests {
    static func wireSplit() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }
        func json(_ text: String) -> Data { Data(text.utf8) }
        let ask = json(#"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"search"}}"#)

        // MARK: When the answer began.
        var sniffer = MCPSniffer()
        sniffer.read(request: ask, at: at(0))
        sniffer.read(response: json(#"{"jsonrpc":"2.0","id":7,"#), eventStream: false, at: at(1.5))
        sniffer.read(response: json(#""result":{"content":[]}}"#), eventStream: false, at: at(4))
        sniffer.endResponse(at: at(4))
        let first = sniffer.take().first
        equal(first?.firstMs, 1500, "the answer's first byte came 1.5 s after the call")
        equal(first?.backMs, 2500, "and the rest 2.5 s later")

        // An event stream: progress first, then the answer over two pieces; only the answer counts as coming back.
        sniffer.read(request: ask, at: at(10))
        sniffer.read(response: json("data: {\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{}}\n\n"), eventStream: true, at: at(11))
        sniffer.read(response: json("data: {\"jsonrpc\":\"2.0\",\"id\":7,\"res"), eventStream: true, at: at(13))
        sniffer.read(response: json("ult\":{}}\n\n"), eventStream: true, at: at(14))
        let streamed = sniffer.take().first
        equal([streamed?.firstMs, streamed?.backMs], [3000, 1000], "progress is the server's time; the answer's own line is what came back")

        // A pipe (`mcp-wrap`): the line's first byte.
        sniffer.read(toServer: ask + json("\n"), at: at(20))
        sniffer.read(fromServer: json(#"{"jsonrpc":"2.0","id":7,"#), at: at(20.2))
        sniffer.read(fromServer: json(#""result":{}}"# + "\r\n"), at: at(21))
        let piped = sniffer.take().first
        equal([piped?.firstMs, piped?.backMs], [200, 800], "a pipe's line, from its first byte")
        equal(piped?.bytesOut, 36, "its size leaves out the line's end")

        // MARK: An answer too large to parse still ends its call, with its size.
        let filler = String(repeating: "x", count: 600_000)
        var big = MCPSniffer()
        big.read(request: ask, at: at(0))
        big.read(response: json(#"{"result":{"content":[{"type":"text","text":""#), eventStream: false, at: at(1))
        for _ in 0..<15 { big.read(response: json(filler), eventStream: false, at: at(2)) }
        big.read(response: json(#""}]},"jsonrpc":"2.0","id":7}"#), eventStream: false, at: at(3))
        big.endResponse(at: at(3))
        let large = big.take().first
        equal(large?.ok, true, "a 9 MB answer is a finished call, not a failed one")
        expect((large?.bytesOut ?? 0) > 9_000_000, "with its whole size: \(large?.bytesOut ?? 0)")
        equal(large?.rpc, "n:7", "its id found at its end, as the TypeScript SDK writes it")
        equal([large?.firstMs, large?.backMs], [1000, 2000], "and its timing")
        big.read(request: json(#"{"jsonrpc":"2.0","id":"q","method":"tools/call","params":{"name":"read"}}"#) + json("\n"), at: at(10))
        big.read(response: json("data: {\"jsonrpc\":\"2.0\",\"id\":\"q\",\"result\":{\"isError\":false,\"text\":\""), eventStream: true, at: at(11))
        for _ in 0..<15 { big.read(response: json(filler), eventStream: true, at: at(12)) }
        big.read(response: json("\"}}\n\n"), eventStream: true, at: at(13))
        equal(big.take().map(\.rpc), ["s:q"], "a streamed line too large to parse ends its call by the id at its start")
        equal(MCPSniffer.id(in: #"{"jsonrpc":"2.0","id": 42,"result":{"id":"inner"}}"#, last: false), "n:42", "the first id near the start")

        // MARK: The report line carries the timing and the round trip.
        let call = MCPSniffer.Call(tool: "search", start: at(0), end: at(4), ok: true, bytesIn: 300, bytesOut: 38_000_000, rpc: "n:7",
                                   firstMs: 1500, backMs: 2500)
        let line = MCPReports.lines(call, server: "files", client: "claude-code", session: "abc", via: "mcp-proxy", roundTripMs: 0.42)
        let report = AgentReport.parse(line, now: at(5))
        equal([report?.firstMs, report?.backMs, report?.rttMs], [1500, 2500, 0.4], "the line's timing, read back")
        let saved = report.map { SavedReply($0) }
        let decoded = saved.flatMap { try? JSONEncoder().encode($0) }.flatMap { try? JSONDecoder().decode(SavedReply.self, from: $0) }
        equal([decoded?.firstMs, decoded?.backMs, decoded?.rttMs], [1500, 2500, 0.4], "and kept")

        // MARK: Split and verdict.
        func seen(_ first: Double?, _ back: Double?, rtt: Double?, bytes: Int?, witness: ToolCalls.Sighting.Witness = .proxy) -> ToolCalls.Sighting {
            ToolCalls.Sighting(witness: witness, seenOn: "", agent: "claude-code", session: "", tool: "mcp__files__search", rpc: "", start: 0,
                               end: ((first ?? 0) + (back ?? 0)) / 1000, ok: true, bytesIn: 300, bytesOut: bytes, machine: "",
                               firstMs: first, backMs: back, rttMs: rtt)
        }
        let transfer = WireSplit.of(seen(400, 2500, rtt: 0.4, bytes: 38_000_000))
        equal(transfer.map { WireSplit.verdict($0, bytes: 38_000_000) }, .transfer, "38 MB taking 2.5 s of 2.9 s is a large transfer")
        equal(transfer.map { ($0.way * 10000).rounded() / 10000 }, 0.0004, "the round trip is the way there and back")
        equal(WireSplit.of(seen(5000, 100, rtt: 0.4, bytes: 2000)).map { WireSplit.verdict($0, bytes: 2000) }, .tool, "5 s before the first byte is the tool")
        equal(WireSplit.of(seen(600, 100, rtt: 400, bytes: 2000)).map { WireSplit.verdict($0, bytes: 2000) }, .way, "a 400 ms round trip of 0.7 s is the way")
        equal(WireSplit.of(seen(600, 900, rtt: 0.4, bytes: 2000)).map { WireSplit.verdict($0, bytes: 2000) }, .mixed, "a small answer is never a large transfer")
        equal(WireSplit.of(seen(nil, nil, rtt: 0.4, bytes: 2000)), nil, "nothing to split without the first byte")
        equal(WireSplit.of(seen(3000, 100, rtt: nil, bytes: 2000))?.tripKnown, false, "an unknown round trip stays inside the wait")
        equal(WireSplit.line(seen(400, 2500, rtt: 0.4, bytes: 38_000_000)),
              "first byte after 400 ms (0.4 ms round trip), answer 38.0 MB in 2.5 s: mostly a large transfer", "said in a line")
        equal(WireSplit.line(seen(200, 800, rtt: 0, bytes: 37, witness: .wrap)),
              "first byte after 200 ms (local pipe, no network), answer 37 B in 800 ms: no part stands out", "a pipe says no network")

        // MARK: A task's wait: the answer coming back is its own part.
        let s0 = 1_800_000_000.0
        func reply(_ end: Double, _ seconds: Double, stop: String) -> SavedReply {
            SavedReply(time: s0 + end, agent: "claude-code", session: "s1", server: "localhost:8080", model: "qwen3",
                       prompt: 4000, output: 300, durationMs: seconds * 1000, stop: stop)
        }
        func event(_ kind: String, _ at: Double, tool: String? = nil, id: String? = nil) -> SavedReply {
            SavedReply.event(kind, at: s0 + at, agent: "claude-code", session: "s1", tool: tool, callId: id, ok: kind == "tool_end" ? true : nil)
        }
        var proxy = SavedReply.event("tool_call", at: s0 + 30, agent: "claude-code", session: MCPReports.sessionKey("abc"), tool: "mcp__files__search", ok: true)
        proxy.durationMs = 9_000
        proxy.via = "mcp-proxy"
        proxy.rpc = "n:7"
        proxy.bytesIn = 300
        proxy.bytesOut = 38_000_000
        proxy.firstMs = 1_000
        proxy.backMs = 8_000
        proxy.rttMs = 0.5
        let lines = [event("task_start", 0), reply(20, 20, stop: "toolUse"), event("tool_start", 20.5, tool: "mcp__files__search", id: "c1"),
                     proxy, event("tool_end", 30.5, tool: "mcp__files__search", id: "c1"), reply(40, 9.5, stop: "stop"), event("task_end", 40)]
        let groups = XRay.groups(replies: lines.sorted { $0.time < $1.time }, rows: [], since: Date(timeIntervalSince1970: s0 - 60))
        guard let wait = groups.first.flatMap({ XRay.story($0).tasks.first?.breakdown }) else { expect(false, "no breakdown"); return }
        equal(wait.parts.map(\.key), ["model", "server", "transfer", "before", "unseen"], "the tool's time: in the server, coming back, before (a 0.5 ms way is too small to show)")
        equal((wait.seconds("transfer") * 10).rounded() / 10, 8, "8 s answer coming back")
        equal((wait.seconds("server") * 10).rounded() / 10, 1, "1 s in the server")
        equal((wait.parts.map(\.seconds).reduce(0, +) * 1000).rounded() / 1000, 40, "still adding up to the task")
        expect(wait.sentence.contains("8.0 s answer coming back"), "the sentence names it: \(wait.sentence)")
        expect(wait.parts.first { $0.key == "transfer" }?.evidence.first?.contains("answer 38.0 MB in 8.0 s: mostly a large transfer") == true,
               "with the call's verdict as evidence: \(wait.parts.first { $0.key == "transfer" }?.evidence ?? [])")
    }
}
