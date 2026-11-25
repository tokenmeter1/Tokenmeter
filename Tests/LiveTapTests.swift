import Foundation

/// The token waterfall's tap: memory only, off by itself, text only for this machine, and only what is new.
extension Tests {
    static func liveTap() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let tap = LiveTap()
        equal(tap.begin(server: "s", model: "m", client: "c", listenPort: 1, started: t0, now: t0), nil, "off: nothing is held")
        equal(tap.snapshot(since: nil, local: true, now: t0).on, false, "off by default")

        // On with text: a request's pieces as ticks and text.
        tap.set(on: true, text: true, now: t0)
        guard let id = tap.begin(server: "localhost:8000", model: "qwen3", client: "pi", listenPort: 18961, started: t0, now: t0) else {
            expect(false, "on: the request is held")
            return
        }
        tap.head(id, at: t0.addingTimeInterval(0.01))
        tap.pieces(id, [("t", "hmm"), ("a", "Hello")], at: t0.addingTimeInterval(0.3))
        let first = tap.snapshot(since: nil, local: true, now: t0.addingTimeInterval(0.4))
        equal(first.streams.count, 1, "one request")
        equal(first.streams[0].pieces, [LiveTap.Piece(ms: 300, kind: "t", chars: 3, text: "hmm"), LiveTap.Piece(ms: 300, kind: "a", chars: 5, text: "Hello")],
              "ticks with text for this machine")
        equal(first.streams[0].headMs, 10, "headers")
        equal(first.streams[0].firstMs, 300, "first piece")
        equal(first.textShown, true, "text shown here")
        let elsewhere = tap.snapshot(since: nil, local: false, now: t0.addingTimeInterval(0.4))
        equal(elsewhere.streams[0].pieces.map(\.text), [nil, nil], "no text for another machine")
        equal(elsewhere.textShown, false, "and it says so")
        expect(elsewhere.note.contains("text stays on the machine"), "the note says why")

        // Only what is new, from where the caller left off.
        tap.pieces(id, [("x", "read_file {}")], at: t0.addingTimeInterval(0.5))
        let next = tap.snapshot(since: first.seq, local: true, now: t0.addingTimeInterval(0.6))
        equal(next.streams[0].from, 2, "starts after the two seen")
        equal(next.streams[0].pieces.map(\.kind), ["x"], "only the tool piece")
        equal(next.streams[0].counts, ["t": 1, "a": 1, "x": 1], "counts by kind")

        // The piece round-trips as a short array.
        let row = try? JSONEncoder().encode(LiveTap.Piece(ms: 5, kind: "a", chars: 2, text: "hi"))
        equal(row.map { String(decoding: $0, as: UTF8.self) }, #"[5,"a",2,"hi"]"#, "a piece is [ms, kind, chars, text]")
        equal(row.flatMap { try? JSONDecoder().decode(LiveTap.Piece.self, from: $0) }, LiveTap.Piece(ms: 5, kind: "a", chars: 2, text: "hi"), "and back")

        // Ended: its counts, then gone 60 s later.
        tap.end(id, end: "done", model: "qwen3", prompt: 100, cached: 40, output: 3, at: t0.addingTimeInterval(1))
        let ended = tap.snapshot(since: nil, local: true, now: t0.addingTimeInterval(2))
        equal(ended.streams.first?.end, "done", "how it ended")
        equal(ended.streams.first?.endedMs, 1000, "when")
        equal(ended.streams.first?.prompt, 100, "the engine's count")
        equal(tap.snapshot(since: nil, local: true, now: t0.addingTimeInterval(62)).streams.count, 0, "forgotten 60 s after it ended")

        // Eight at most, the oldest ended first.
        let ids = (0..<10).compactMap { tap.begin(server: "s", model: "m\($0)", client: "c", listenPort: 1, started: t0, now: t0.addingTimeInterval(63)) }
        equal(ids.count, 10, "each request held while on")
        equal(tap.snapshot(since: nil, local: true, now: t0.addingTimeInterval(63)).streams.map(\.model), (2..<10).map { "m\($0)" }, "the latest 8")

        // Text stops at 64 KB; the ticks go on.
        let big = tap.begin(server: "s", model: "big", client: "c", listenPort: 1, started: t0, now: t0.addingTimeInterval(63))!
        tap.pieces(big, (0..<70).map { _ in ("a", String(repeating: "x", count: 1024)) }, at: t0.addingTimeInterval(63))
        let cut = tap.snapshot(since: nil, local: true, now: t0.addingTimeInterval(63)).streams.first { $0.id == big }
        equal(cut?.pieces.count, 70, "every tick")
        equal(cut?.pieces.compactMap(\.text).count, 64, "64 KB of text")
        equal(cut?.textCut, true, "and says it stopped")

        // Ticks only: no text even here.
        tap.set(on: true, text: false, now: t0.addingTimeInterval(64))
        let ticks = tap.begin(server: "s", model: "ticks", client: "c", listenPort: 1, started: t0, now: t0.addingTimeInterval(64))!
        tap.pieces(ticks, [("a", "secret")], at: t0.addingTimeInterval(64))
        equal(tap.snapshot(since: nil, local: true, now: t0.addingTimeInterval(64)).streams.first { $0.id == ticks }?.pieces.first?.text, nil, "the text switch off keeps no text")

        // Off forgets everything; it also goes off by itself.
        tap.set(on: false, now: t0.addingTimeInterval(65))
        equal(tap.snapshot(since: nil, local: true, now: t0.addingTimeInterval(65)).streams.count, 0, "off forgets")
        tap.set(on: true, now: t0)
        equal(tap.isOn(now: t0.addingTimeInterval(80)), true, "asked recently")
        _ = tap.snapshot(since: nil, local: true, now: t0.addingTimeInterval(80))
        equal(tap.isOn(now: t0.addingTimeInterval(200)), false, "off when nobody has asked for 90 s")
        tap.set(on: true, now: t0)
        for minute in 1...29 { _ = tap.snapshot(since: nil, local: true, now: t0.addingTimeInterval(Double(minute) * 60)) }
        equal(tap.isOn(now: t0.addingTimeInterval(29 * 60 + 30)), true, "still on while watched")
        equal(tap.isOn(now: t0.addingTimeInterval(30 * 60)), false, "off after 30 minutes")

        // The pieces' text in each API's shape.
        func text(_ json: String) -> String? {
            (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]).flatMap(ProxySniffer.pieceText).map { "\($0.kind):\($0.text)" }
        }
        equal(text(#"{"choices":[{"delta":{"content":"Hi"}}]}"#), "a:Hi", "OpenAI answer")
        equal(text(#"{"choices":[{"delta":{"reasoning_content":"so"}}]}"#), "t:so", "OpenAI thinking")
        equal(text(#"{"choices":[{"delta":{"tool_calls":[{"function":{"name":"ls","arguments":"{}"}}]}}]}"#), "x:ls {}", "OpenAI tool call")
        equal(text(#"{"type":"content_block_delta","delta":{"type":"text_delta","text":"Yo"}}"#), "a:Yo", "Anthropic text")
        equal(text(#"{"type":"content_block_delta","delta":{"type":"input_json_delta","partial_json":"{\"a\""}}"#), #"x:{"a""#, "Anthropic tool input")
        equal(text(#"{"type":"response.output_text.delta","delta":"ok"}"#), "a:ok", "Responses")
        equal(text(#"{"done":false,"message":{"content":"","thinking":"hm"}}"#), "t:hm", "Ollama thinking")
        equal(text(#"{"choices":[{"delta":{"role":"assistant","content":""}}]}"#), nil, "a role piece isn't one")

        // The sniffer hands them over only while tapping.
        var sniffer = ProxySniffer()
        sniffer.read(response: Data("data: {\"choices\":[{\"delta\":{\"content\":\"a\"}}]}\n".utf8))
        equal(sniffer.takeTapped().count, 0, "not tapping, nothing kept")
        sniffer.tapping = true
        sniffer.read(response: Data("data: {\"choices\":[{\"delta\":{\"content\":\"b\"}}]}\n".utf8))
        equal(sniffer.takeTapped().map(\.text), ["b"], "tapping")
        equal(sniffer.takeTapped().count, 0, "taken once")
    }
}
