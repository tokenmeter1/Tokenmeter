import Foundation

/// Where a task's tokens went: inputs, reads, outputs and waste, each adding up to the task's own totals, with the
/// cache lost between turns found and costed, and every band saying how it is known.
extension Tests {
    static func tokenFlows() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func call(_ start: Double, prompt: Int, cached: Int, output: Int, stop: String?, first: Double?, witness: String,
                  reasoning: Int? = nil, stream: StreamBeat? = nil) -> XRay.Call {
            XRay.Call(start: t0.addingTimeInterval(start), end: t0.addingTimeInterval(start + 8), model: "qwen3", server: "localhost:8000",
                      prompt: prompt, cached: cached, output: output, firstToken: first, stop: stop, error: nil, evidence: .timed,
                      stream: stream, reasoning: reasoning, witness: witness)
        }
        func beat(_ end: String, chunks: Int, thinking: Int, tool: Int) -> StreamBeat {
            StreamBeat(end: end, finish: nil, streamed: true, headMs: 5, firstContentMs: 100, firstAnswerMs: 100, lastContentMs: 900,
                       chunks: chunks, longestGapMs: nil, gapAtMs: nil, gapPhase: nil, stalls: 0, stalledMs: 0, top: [],
                       medianGapMs: 20, sendLagMs: nil, thinkingChunks: thinking, toolChunks: tool)
        }
        // Call 1 reads the task's start and your ask, thinks a little and asks for a tool. Call 2 finds call 1 in the
        // cache and reads the tool's answer new. Call 3 finds nothing cached (the cache was lost), and the client
        // cancels it. Call 4 is the same prompt again, cached, and answers.
        let calls = [
            call(0, prompt: 4000, cached: 0, output: 300, stop: "toolUse", first: 4.0, witness: "reporter", reasoning: 100),
            call(10, prompt: 6000, cached: 4300, output: 200, stop: "toolUse", first: 1.7, witness: "reporter",
                 stream: beat("done", chunks: 20, thinking: 0, tool: 10)),
            call(20, prompt: 6400, cached: 0, output: 50, stop: nil, first: 6.0, witness: "proxy",
                 stream: beat("cancelled", chunks: 50, thinking: 0, tool: 0)),
            call(30, prompt: 6400, cached: 6000, output: 400, stop: "stop", first: 0.4, witness: "proxy", reasoning: 150),
        ]
        guard let flow = XRay.tokenFlow(start: t0, end: t0.addingTimeInterval(38), calls: calls, ask: 400) else {
            expect(false, "the task has a token flow")
            return
        }
        func tokens(_ key: String) -> Int? { flow.band(key)?.tokens }
        equal(flow.read, 22_800, "every prompt token read")
        equal(flow.written, 950, "every token written")
        equal(flow.inputs.map(\.key), ["start", "ask", "turns", "tools"], "what went in")
        equal(flow.inputs.map(\.tokens), [3900, 100, 16_900, 1900], "in tokens: the ask at 4 characters a token")
        equal(flow.inputs.map(\.tokens).reduce(0, +), flow.read, "the inputs add up to what was read")
        equal(flow.reads.map(\.key), ["hit", "new", "lost"], "how it was read")
        equal(flow.reads.map(\.tokens), [10_300, 6500, 6000], "hits, new and lost")
        equal(flow.reads.map(\.tokens).reduce(0, +), flow.read, "the reads add up to what was read")
        equal(flow.outputs.map(\.key), ["thinking", "answer", "tool"], "what came out")
        equal(flow.outputs.map(\.tokens), [250, 350, 300], "thinking counted, answer and tool calls split by pieces or stop")
        equal(flow.waste.map(\.key), ["cancelled"], "the cancelled reply is waste")
        equal(tokens("cancelled"), 50, "its tokens")
        equal(flow.outputs.map(\.tokens).reduce(0, +) + flow.waste.map(\.tokens).reduce(0, +), flow.written, "outputs and waste add up to what was written")
        equal(flow.links.map { "\($0.from)>\($0.to) \($0.tokens)" },
              ["start>new 3900", "ask>new 100", "turns>hit 10300", "turns>new 600", "turns>lost 6000", "tools>new 1900"], "which input went to which read")
        equal(flow.band("lost")?.seconds, 5.6, "the loss cost its share of call 3's wait for the first token")
        equal(flow.band("lost")?.estimated, true, "a loss is inferred")
        equal(flow.band("hit")?.estimated, false, "hits are counted")
        equal(flow.band("tools")?.estimated, true, "tool answers are inferred from prompt growth")
        equal(flow.band("thinking")?.estimated, false, "thinking counted by the replies")
        equal(flow.band("lost")?.witness, "proxy-observed", "the lost call went through the Engine Proxy")
        equal(flow.band("turns")?.witness, "reporter-confirmed + proxy-observed", "earlier turns told by both")
        equal(flow.band("cancelled")?.calls, 1, "one reply cancelled")
        expect(flow.band("lost")?.evidence.first?.contains("though call 2 had sent 6.0k of it: 6.0k read again") == true, "the loss's evidence")
        equal(flow.sentence, "Read 22.8k tokens, wrote 950; 45% came from the cache. 6.0k were read again because the cache was lost before call 3, about 5.6 s of reading. 1 reply cancelled, throwing away 50 written.", "the sentence")
        equal(flow.notes, [], "nothing it can't tell")

        // Its drawing: inputs and reads on one scale, so their columns are as tall; ribbons fill each band exactly.
        let drawn = flow.layout(height: 300, gap: 8)
        let inputBottom = drawn.nodes.filter { $0.column == 0 }.map { $0.y + $0.height }.max() ?? 0
        let readBottom = drawn.nodes.filter { $0.column == 1 }.map { $0.y + $0.height }.max() ?? 0
        expect(abs(inputBottom - 300) < 1 && abs(readBottom - (300 - 8)) < 1, "inputs fill the height, reads (one band fewer) one gap less")
        let lost = drawn.ribbons.first { $0.to == "lost" }
        equal(lost.map { abs($0.y1 - (drawn.node("lost")?.y ?? -1)) < 0.01 }, true, "the lost ribbon lands on the lost band")
        let intoNew = drawn.ribbons.filter { $0.to == "new" }.map(\.height).reduce(0, +)
        expect(abs(intoNew - (drawn.node("new")?.height ?? 0)) < 0.01, "ribbons into a band fill it")
        equal(drawn.outScale, 8, "what was written drawn larger")

        // The flow rides on the task, and survives a trip through JSON as the web viewer gets it.
        let encoded = try? JSONEncoder().encode(flow)
        equal(encoded.flatMap { try? JSONDecoder().decode(XRay.TokenFlow.self, from: $0) }, flow, "the flow survives JSON")

        // An engine that never says what it cached: no hits or losses, one band of reads, and a note saying why.
        let blind = [call(0, prompt: 2000, cached: 0, output: 100, stop: "toolUse", first: 2.0, witness: "engine"),
                     call(10, prompt: 3200, cached: 0, output: 80, stop: "stop", first: nil, witness: "engine")]
        let unknown = XRay.tokenFlow(start: t0, end: t0.addingTimeInterval(18), calls: blind)
        equal(unknown?.reads.map(\.key), ["read"], "the cache not reported")
        equal(unknown?.outputs.map(\.key), ["written"], "nothing split the output")
        equal(unknown?.band("read")?.witness, "engine-reported", "engine-reported")
        equal(unknown?.sentence, "Read 5.2k tokens, wrote 180. Tool answers added about 1.1k to the context, read again on every turn after.", "the sentence without a cache")
        expect(unknown?.notes.contains { $0.hasPrefix("No call said how many prompt tokens came from the cache") } == true, "says why")

        // Drafts: the acceptance is told, the rejected drafts not guessed. A call with no counts is named.
        var drafted = call(0, prompt: 1000, cached: 900, output: 100, stop: "stop", first: 0.2, witness: "engine")
        drafted.acceptance = 0.6
        let empty = call(9, prompt: 0, cached: 0, output: 0, stop: "stop", first: nil, witness: "engine")
        let drafts = XRay.tokenFlow(start: t0, end: t0.addingTimeInterval(18), calls: [drafted, empty])
        equal(drafts?.uncounted, 1, "one call gave no counts")
        expect(drafts?.notes.contains { $0.contains("60% of its guesses accepted") && $0.contains("rejected ones aren't shown") } == true, "drafts told, not guessed")
        equal(XRay.tokenFlow(start: t0, end: t0.addingTimeInterval(18), calls: [empty]), nil, "no counts, no flow")

        // A smaller prompt after compaction is all earlier turns, and no loss.
        let compacted = [call(0, prompt: 9000, cached: 0, output: 100, stop: "toolUse", first: 1, witness: "reporter"),
                         call(10, prompt: 3000, cached: 100, output: 100, stop: "stop", first: 1, witness: "reporter")]
        let small = XRay.tokenFlow(start: t0, end: t0.addingTimeInterval(18), calls: compacted)
        equal(small?.band("lost"), nil, "a compaction isn't a lost cache")
        expect(small?.band("turns")?.evidence.first?.hasSuffix("compacted") == true, "named a compaction")

        // Usage blocks: the reasoning tokens and the tokens written into the cache are read.
        var openai = ProxySniffer()
        openai.read(response: Data(#"data: {"choices":[],"usage":{"prompt_tokens":50,"completion_tokens":40,"completion_tokens_details":{"reasoning_tokens":30}}}"#.utf8 + Data("\n\n".utf8)))
        openai.finish()
        equal(openai.reasoning, 30, "OpenAI reasoning tokens")
        var anthropic = ProxySniffer()
        anthropic.read(response: Data(#"data: {"type":"message_start","message":{"usage":{"input_tokens":10,"cache_read_input_tokens":500,"cache_creation_input_tokens":200}}}"#.utf8 + Data("\n\n".utf8)))
        anthropic.finish()
        equal(anthropic.cacheWritten, 200, "Anthropic cache writes")
        equal(anthropic.prompt, 710, "the prompt counts them")

        // The agent's reporter: reasoningTokens and cacheWriteTokens are kept, within the totals.
        let line = #"{"v":2,"event":"reply","agent":"pi","baseUrl":"http://127.0.0.1:8080/v1","model":"m","promptTokens":900,"cachedTokens":500,"cacheWriteTokens":300,"outputTokens":80,"reasoningTokens":120}"#
        let report = AgentReport.parse(Data(line.utf8))
        equal(report?.reasoning, 80, "reasoning no more than the output")
        equal(report?.cacheWritten, 300, "cache writes")
        let saved = report.map(SavedReply.init)
        equal(saved?.reasoning, 80, "kept on the saved reply")
        equal(saved.map(XRay.call)?.witness, "reporter", "a reply is the reporter's")
    }
}
