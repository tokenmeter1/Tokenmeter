import Foundation

/// The Engine Proxy's stream heartbeat: what the sniffer reads off each piece, the clock's gaps and stalls, how a
/// request ended, and where the figures go.
extension Tests {
    static func streamBeat() {
        // What each piece carries.
        func piece(_ text: String) -> StreamBeatClock.Phase? {
            ProxySniffer.piece((try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:])
        }
        equal(piece(#"{"choices":[{"delta":{"role":"assistant","content":""}}]}"#), nil, "a role piece is not content")
        equal(piece(#"{"choices":[{"delta":{"reasoning_content":"hmm"}}]}"#), .thinking, "reasoning is thinking")
        equal(piece(#"{"choices":[{"delta":{"content":"Hi"}}]}"#), .answer, "content is the answer")
        equal(piece(#"{"choices":[{"delta":{"tool_calls":[{"index":0}]}}]}"#), .tool, "a tool call piece")
        equal(piece(#"{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"so"}}"#), .thinking, "Anthropic thinking")
        equal(piece(#"{"type":"content_block_delta","delta":{"type":"input_json_delta","partial_json":"{\"a"}}"#), .tool, "Anthropic tool input")
        equal(piece(#"{"type":"ping"}"#), nil, "Anthropic ping is not content")
        equal(piece(#"{"type":"response.reasoning_text.delta","delta":"x"}"#), .thinking, "Responses reasoning")
        equal(piece(#"{"message":{"content":"","thinking":"hm"},"done":false}"#), .thinking, "Ollama thinking")

        // How the stream said it finished.
        var openai = ProxySniffer()
        openai.read(response: Data("""
        data: {"choices":[{"delta":{"role":"assistant","content":""}}]}

        data: {"choices":[{"delta":{"reasoning_content":"let me see"}}]}

        data: {"choices":[{"delta":{"content":"Hi"},"finish_reason":null}]}

        data: {"choices":[{"delta":{},"finish_reason":"length"}]}

        data: [DONE]


        """.utf8))
        openai.finish()
        expect(openai.finished, "finish reason and [DONE] end a stream")
        equal(openai.finishReason, "length", "the engine's finish reason")
        equal([openai.thinkingPieces, openai.answerPieces, openai.toolPieces], [1, 1, 0], "pieces by kind")
        equal(openai.pieces, 2, "the role piece isn't counted")

        var unfinished = ProxySniffer()
        unfinished.read(response: Data("data: {\"choices\":[{\"delta\":{\"content\":\"Hi\"}}]}\n\n".utf8))
        unfinished.finish()
        expect(!unfinished.finished, "a stream that stops with no finish marker")

        var anthropic = ProxySniffer()
        anthropic.read(response: Data("""
        data: {"type":"message_delta","delta":{"stop_reason":"tool_use"}}
        data: {"type":"message_stop"}

        """.utf8))
        expect(anthropic.finished, "Anthropic message_stop")
        equal(anthropic.finishReason, "tool_use", "Anthropic stop reason")

        var failing = ProxySniffer()
        failing.read(response: Data("data: {\"error\":{\"message\":\"out of memory\"}}\n\n".utf8))
        equal(failing.streamError, "out of memory", "an error inside the stream")

        var ollama = ProxySniffer()
        ollama.read(response: Data("{\"message\":{\"content\":\"\"},\"done\":true,\"done_reason\":\"stop\"}\n".utf8))
        expect(ollama.finished, "Ollama done")
        equal(ollama.finishReason, "stop", "Ollama done reason")

        // The clock: think 0.5 s in, answer from 1 s every 50 ms, quiet 6 s at 12 s in, then on to the end.
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }
        var clock = StreamBeatClock(started: t0)
        clock.headers(at: at(0.1))
        clock.content(at: at(0.5), thinking: 1, answer: 0, tool: 0)
        var time = 1.0
        while time < 12 { clock.content(at: at(time), thinking: 0, answer: 1, tool: 0); time += 0.05 }
        let lastBefore = time - 0.05
        time = lastBefore + 6
        while time < 20 { clock.content(at: at(time), thinking: 0, answer: 1, tool: 0); time += 0.05 }
        clock.sent(lagMs: 40)
        let beat = clock.beat(end: "done", finish: "stop", streamed: true)
        equal(beat.headMs, 100, "headers")
        equal(beat.firstContentMs, 500, "first content is the thinking")
        equal(beat.firstAnswerMs, 1000, "first answer")
        expect(abs((beat.longestGapMs ?? 0) - 6000) < 1, "longest gap 6 s: \(beat.longestGapMs ?? -1)")
        expect(abs((beat.gapAtMs ?? 0) - lastBefore * 1000) < 1, "the gap starts where it went quiet")
        equal(beat.gapPhase, "answer", "quiet while writing the answer")
        equal(beat.stalls, 1, "one stall")
        expect((beat.medianGapMs ?? 0) > 40 && (beat.medianGapMs ?? 0) < 60, "median near 50 ms: \(beat.medianGapMs ?? -1)")
        equal(beat.top.count, 2, "only gaps of 250 ms or more are kept (the 6 s and the 0.5 s before the answer)")
        equal(beat.sendLagMs, 40, "send lag")
        equal(beat.summary, "Started in 500 ms, quiet 6.0 s at 12 s in (answer)", "summary")

        // A server that sends a piece every 400 ms: a 3 s gap is not a stall (threshold 10 x 400 ms), 5 s is.
        var batched = StreamBeatClock(started: t0)
        for index in 0..<40 { batched.content(at: at(1 + Double(index) * 0.4), thinking: 0, answer: 1, tool: 0) }
        batched.content(at: at(1 + 39 * 0.4 + 3), thinking: 0, answer: 1, tool: 0)
        var steady = batched.beat(end: "done", finish: nil, streamed: true)
        equal(steady.stalls, 0, "a 3 s gap on a 400 ms beat is not a stall")
        batched.content(at: at(1 + 39 * 0.4 + 3 + 5), thinking: 0, answer: 1, tool: 0)
        steady = batched.beat(end: "done", finish: nil, streamed: true)
        equal(steady.stalls, 1, "a 5 s gap is")
        equal(steady.top.count, 5, "the five longest gaps")
        expect(steady.top[0][1] >= steady.top[1][1], "longest first")

        // Waited to start, then gave up.
        var waited = StreamBeatClock(started: t0)
        waited.headers(at: at(0.05))
        let gaveUp = waited.beat(end: "cancelled", finish: nil, streamed: true)
        equal(gaveUp.firstContentMs, nil, "no content before the client went away")
        equal(gaveUp.summary, "No content, cancelled by the client", "cancelled summary")
        var slow = StreamBeatClock(started: t0)
        slow.content(at: at(6.1), thinking: 0, answer: 1, tool: 0)
        equal(slow.beat(end: "done", finish: nil, streamed: true).summary, "Waited 6.1 s to start", "slow start summary")

        // How it ended.
        equal(ProxyExchange.ending(clientGone: true, error: URLError(.cancelled), status: 200, streamError: nil, finished: false, streamed: true),
              "cancelled", "the client went away")
        equal(ProxyExchange.ending(clientGone: false, error: URLError(.timedOut), status: 200, streamError: nil, finished: false, streamed: true),
              "timeout", "timed out")
        equal(ProxyExchange.ending(clientGone: false, error: URLError(.networkConnectionLost), status: 200, streamError: nil, finished: false, streamed: true),
              "error", "the engine dropped the connection")
        equal(ProxyExchange.ending(clientGone: false, error: nil, status: 500, streamError: nil, finished: false, streamed: false),
              "error", "an error status")
        equal(ProxyExchange.ending(clientGone: false, error: nil, status: 200, streamError: "oom", finished: true, streamed: true),
              "error", "an error inside the stream")
        equal(ProxyExchange.ending(clientGone: false, error: nil, status: 200, streamError: nil, finished: false, streamed: true),
              "cut", "closed with no finish marker")
        equal(ProxyExchange.ending(clientGone: false, error: nil, status: 200, streamError: nil, finished: false, streamed: false),
              "done", "an answer in one piece")

        // The first token is the first content, not the role piece's first byte.
        equal(ProxyExchange.firstToken(slow.beat(end: "done", finish: nil, streamed: true), firstByteMs: 50, pieces: 1), 6100,
              "first content, not first byte")
        equal(ProxyExchange.firstToken(gaveUp, firstByteMs: 50, pieces: 0), nil, "no first token when none came")
        let whole = StreamBeatClock(started: t0).beat(end: "done", finish: "stop", streamed: false)
        equal(ProxyExchange.firstToken(whole, firstByteMs: 900, pieces: 0), 900, "an answer in one piece: its first byte")

        // A row keeps it, and a given-up request has no speed.
        var row = LoggedRequest(server: "127.0.0.1:8080", engine: "llama.cpp", model: "m", requests: 1, prompt: 1000, cached: 0,
                                output: 50, at: at(20))
        row.decodeMs = 1000
        row.prefillMs = 500
        expect(row.writeSpeed != nil && row.readSpeed != nil, "speeds without a heartbeat")
        var timing = OutsideTiming(server: row.server, model: "m", by: "proxy", session: nil, at: at(20), prompt: 1000, output: 50,
                                   firstTokenMs: 500, totalMs: 20_000)
        timing.stream = beat
        row.join(timing)
        equal(row.stream, beat, "the row keeps the heartbeat")
        let coded = try? JSONDecoder().decode(LoggedRequest.self, from: JSONEncoder().encode(row))
        equal(coded?.stream, beat, "heartbeat round-trips")
        let old = try? JSONDecoder().decode(LoggedRequest.self, from: Data(#"{"t":1,"s":"a","e":"x","m":"m","n":1,"p":1,"k":0,"o":1}"#.utf8))
        expect(old != nil && old?.stream == nil, "rows from before read as before")
        row.stream = gaveUp
        expect(row.writeSpeed == nil && row.readSpeed == nil, "a cancelled request has no speed")
        row.stream?.end = "cut"
        expect(row.writeSpeed != nil, "a cut-off stream keeps its speed (some servers send no finish)")
    }
}

extension Tests {
    /// The one-minute test's model part: an agent's replies matched to the Engine Proxy's heartbeats, the model's
    /// time split into waiting to start, writing and frozen, adding up to the model part exactly.
    static func streamSplit() {
        let t0 = 1_800_000_000.0
        func reply(_ end: Double, _ seconds: Double, stop: String) -> SavedReply {
            SavedReply(time: t0 + end, agent: "oh-my-pi", session: "s1", server: "localhost:9099", model: "qwen3",
                       prompt: 4000, output: 300, durationMs: seconds * 1000, stop: stop)
        }
        func row(_ end: Double, _ beat: StreamBeat) -> LoggedRequest {
            var row = LoggedRequest(server: "127.0.0.1:8080", engine: "Engine Proxy", model: "qwen3", requests: 1, prompt: 4000,
                                    cached: 0, output: 300, at: Date(timeIntervalSince1970: t0 + end))
            row.perRequest = true
            row.stream = beat
            return row
        }
        func beat(first: Double?, gaps: [[Double]] = [], end: String = "done") -> StreamBeat {
            StreamBeat(end: end, finish: "stop", streamed: true, headMs: 10, firstContentMs: first, firstAnswerMs: first,
                       lastContentMs: nil, chunks: 100, longestGapMs: gaps.first?[1], gapAtMs: gaps.first?[0], gapPhase: "answer",
                       stalls: gaps.filter { $0[1] > 2000 }.count, stalledMs: gaps.filter { $0[1] > 2000 }.map { $0[1] }.reduce(0, +),
                       top: gaps, medianGapMs: 50, sendLagMs: nil)
        }
        let lines = [SavedReply.event("task_start", at: t0, agent: "oh-my-pi", session: "s1"), reply(20, 20, stop: "toolUse"),
                     reply(58, 8, stop: "stop"), SavedReply.event("task_end", at: t0 + 60, agent: "oh-my-pi", session: "s1")]
        // Reply 1: content after 5 s, quiet 3 s at 10 s in (a 400 ms hiccup too, under the threshold). Reply 2: content after 1 s.
        let rows = [row(20.4, beat(first: 5000, gaps: [[10_000, 3000], [15_000, 400]])), row(57.8, beat(first: 1000))]
        let groups = XRay.groups(replies: lines, rows: rows, since: Date(timeIntervalSince1970: t0 - 60))
        equal(groups.map(\.source), ["agent"], "the proxy's rows are the agent's replies, not a session of their own")
        guard let group = groups.first else { return }
        expect(group.calls.allSatisfy { $0.stream != nil }, "each reply has its heartbeat")
        guard let wait = XRay.story(group).tasks.first?.breakdown, let split = wait.modelSplit else { expect(false, "no model split"); return }
        equal(Int(wait.seconds("model").rounded()), 28, "the model's 28 s")
        equal([split.start, split.writing, split.frozen, split.unsplit].map { ($0 * 10).rounded() / 10 }, [6, 19, 3, 0],
              "6 s waiting to start, 19 s writing, 3 s frozen")
        equal(((split.start + split.writing + split.frozen + split.unsplit) * 1000).rounded() / 1000,
              (wait.seconds("model") * 1000).rounded() / 1000, "the split adds up to the model part exactly")
        equal(wait.sentence, "This task took 1 min 0 s: model 28 s (6.0 s waiting to start, 19 s writing, 3.0 s frozen), tools 30 s (30 s inferred), not seen 2.0 s.",
              "said in the sentence")
        expect(wait.parts.first { $0.key == "model" }?.evidence.first?.contains("Waited 5.0 s to start, quiet 3.0 s at 10 s in (answer) (proxy-observed)") == true,
               "each reply's heartbeat is its evidence")
        expect(wait.watching.contains("the Engine Proxy"), "the Engine Proxy was watching")

        // A reply given up on before any content: all of it is waiting to start, and it is counted.
        let given = [row(20.4, beat(first: nil, end: "cancelled")), row(57.8, beat(first: 1000))]
        let cancelled = XRay.story(XRay.groups(replies: lines, rows: given, since: Date(timeIntervalSince1970: t0 - 60))[0]).tasks.first?.breakdown
        equal(cancelled?.modelSplit?.start, 21, "20 s waiting, never started, plus 1 s")
        expect(cancelled?.sentence.contains("1 reply cancelled") == true, "the cancelled reply is said")

        // No Engine Proxy: no split, and the hint says what would split it.
        let none = XRay.story(XRay.groups(replies: lines, rows: [], since: Date(timeIntervalSince1970: t0 - 60))[0]).tasks.first?.breakdown
        equal(none?.modelSplit, nil, "no split without a heartbeat")
        expect(none?.sentence.contains("waiting to start") == false, "and the sentence says nothing of it")
        expect(none?.missing?.contains("Engine Proxy") == true, "the hint names the Engine Proxy: \(none?.missing ?? "")")
    }
}
