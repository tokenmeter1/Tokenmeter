import Foundation

/// Request traces: every timing carries how it was obtained, and timings from the proxy or an agent join the
/// engine's row for the same request.
extension Tests {
    @MainActor static func traces() {
        let end = Date(timeIntervalSince1970: 1_800_000_000)

        // MTPLX lists each request with its queue wait, first token and whole time: all measured.
        var stat = RequestStat(id: 1, prompt: 12_000, cached: 2_000, prefillMs: 3_000, output: 400, decodeMs: 8_000,
                               tokensPerSecond: 50, finish: "stop", draftYield: nil)
        stat.time = end
        stat.queueMs = 1_500
        stat.firstTokenMs = 4_600
        stat.totalMs = 12_600
        stat.session = "abc12345"
        let mtplx = LoggedRequest(stat, server: "localhost:8090", engine: "MTPLX", model: "qwen3")
        let full = mtplx.trace
        equal(full.queue, Graded(seconds: 1.5, evidence: .measured), "MTPLX queue is measured")
        equal(full.prefill, Graded(seconds: 3, evidence: .measured), "MTPLX prompt time is measured")
        equal(full.decode, Graded(seconds: 8, evidence: .measured), "MTPLX reply time is measured")
        equal(full.firstToken.evidence, .measured, "MTPLX first token is measured")
        equal(full.total, Graded(seconds: 12.6, evidence: .measured), "MTPLX whole request is measured")
        equal(full.start, end.addingTimeInterval(-12.6), "start is the end less the whole request")
        equal(full.evidence, .measured, "an MTPLX row counts as measured")
        equal(mtplx.session, "abc12345", "the engine's session is kept")

        // Totals over three requests: averaged, and no queue can be inferred.
        var batch = LoggedRequest(server: "localhost:8000", engine: "vLLM", model: "llama", requests: 3, prompt: 3000,
                                  cached: 0, output: 300, at: end)
        batch.prefillMs = 3_000
        batch.decodeMs = 6_000
        let averaged = batch.trace
        equal(averaged.prefill, Graded(seconds: 1, evidence: .averaged), "totals are spread over the requests")
        equal(averaged.decode, Graded(seconds: 2, evidence: .averaged), "reply time spread too")
        equal(averaged.queue.evidence, .unknown, "no queue for a batch")
        equal(averaged.firstToken.evidence, .inferred, "first token stands in from the prompt time")
        equal(averaged.evidence, .averaged, "the row's weaker phase counts")

        // Totals that covered a single request are that request's own figures.
        var single = LoggedRequest(server: "localhost:8000", engine: "oMLX", model: "gemma", requests: 1, prompt: 5000,
                                   cached: 1000, output: 200, at: end)
        single.prefillMs = 2_000
        single.decodeMs = 4_000
        equal(single.trace.prefill.evidence, .measured, "totals of one request are measured")

        // The proxy timed it from outside: first token and whole request are timed, the queue is inferred.
        let proxy = OutsideTiming(server: "localhost:8000", model: "gemma", by: "proxy", session: nil, at: end.addingTimeInterval(-3),
                                  prompt: 5010, cached: 1000, output: 200, firstTokenMs: 2_600, totalMs: 6_700)
        expect(proxy.matches(single), "a timing of the same request matches its row")
        var joined = single
        joined.join(proxy)
        let trace = joined.trace
        equal(trace.firstToken, Graded(seconds: 2.6, evidence: .timed), "first token from the Engine Proxy is timed")
        equal(trace.total, Graded(seconds: 6.7, evidence: .timed), "whole request from the Engine Proxy is timed")
        equal(trace.queue.evidence, .inferred, "queue is what the first token's wait leaves after the prompt")
        expect(abs((trace.queue.seconds ?? 0) - 0.6) < 0.0001, "queue is 2.6 s less 2 s of prompt")
        equal(joined.firstToken, 2.6, "the Performance page uses the outside first token")
        equal(joined.outsideBy, "proxy", "who timed it is kept")
        expect(!proxy.matches(joined), "a row is joined once")

        // What doesn't match: another server, too far apart, a different prompt, a batch.
        var other = proxy
        other.server = "localhost:1234"
        expect(!other.matches(single), "another server doesn't match")
        other = proxy
        other.at = end.addingTimeInterval(-90)
        expect(!other.matches(single), "a minute and a half apart doesn't match")
        other = proxy
        other.prompt = 9000
        expect(!other.matches(single), "a different prompt doesn't match")
        expect(!proxy.matches(batch), "a batch row isn't joined to one timing")

        // Ollama through the proxy: its own durations come back in the reply.
        var ollama = ProxySniffer()
        ollama.read(request: Data(#"{"model":"llama3","stream":false}"#.utf8))
        ollama.read(response: Data(#"{"model":"llama3","done":true,"prompt_eval_count":900,"eval_count":120,"load_duration":250000000,"prompt_eval_duration":1200000000,"eval_duration":3000000000}"#.utf8 + [0x0A]))
        ollama.finish()
        equal(ollama.loadMs, 250, "Ollama load time")
        equal(ollama.prefillMs, 1200, "Ollama prompt time")
        equal(ollama.decodeMs, 3000, "Ollama reply time")
        let alone = LoggedRequest(outside: OutsideTiming(server: "localhost:11434", model: "llama3", by: "proxy", session: nil, at: end,
                                                         prompt: 900, output: 120, firstTokenMs: 1_600, totalMs: 4_700,
                                                         prefillMs: ollama.prefillMs, decodeMs: ollama.decodeMs, loadMs: ollama.loadMs),
                                  engine: "Engine Proxy")
        let ollamaTrace = alone.trace
        equal(ollamaTrace.prefill.evidence, .measured, "Ollama's own prompt time is measured")
        equal(ollamaTrace.load, Graded(seconds: 0.25, evidence: .measured), "Ollama's load time is measured")
        expect(abs((ollamaTrace.queue.seconds ?? 0) - 0.15) < 0.0001, "queue is first token less load and prompt")

        // llama.cpp's timings through the proxy.
        var llama = ProxySniffer()
        llama.read(response: Data(#"{"choices":[],"timings":{"prompt_n":100,"cache_n":400,"predicted_n":50,"prompt_ms":180.5,"predicted_ms":900}}"#.utf8 + [0x0A]))
        llama.finish()
        equal(llama.prefillMs, 180.5, "llama.cpp prompt time")
        equal(llama.decodeMs, 900, "llama.cpp reply time")

        // Coverage on the Performance page, and when to suggest the proxy.
        var coverage = EvidenceCoverage()
        coverage.add(.measured, requests: 2)
        coverage.add(.averaged, requests: 3)
        equal(coverage.total, 5, "coverage counts requests")
        expect(coverage.needsProxyHint, "mostly averaged suggests the Engine Proxy")
        coverage.add(.timed, requests: 4)
        expect(!coverage.needsProxyHint, "mostly measured or timed doesn't")

        // Old rows (before traces) still read, with no new fields.
        let old = try? JSONDecoder().decode(LoggedRequest.self, from: Data(#"{"t":1800000000,"s":"localhost:8080","e":"llama.cpp","m":"q","n":1,"p":10,"k":0,"o":5,"pf":100}"#.utf8))
        equal(old?.trace.prefill.evidence, .measured, "an old single row reads")
        equal(old?.perRequest, nil, "old rows have no per-request mark")

        // Machine samples keep pressure, swap, throttling and other programs' processor use, averaged a minute.
        var stats = MachineStats(time: end)
        stats.info.cores = 10
        stats.cpu.percent = 70
        stats.memory = MachineStats.Memory(totalGB: 64, usedGB: 60, swapUsedGB: 3, pressure: 4)
        stats.thermals = MachineStats.Thermals(cpu: 90, gpu: 80, state: "serious", throttling: nil)
        stats.processes = [MachineStats.Process(pid: 1, name: "llama-server", port: 8080, server: "llama:8080", cpu: 400, memoryGB: 20)]
        let sample = MachineSample(stats)
        equal(sample.pressure, 4, "pressure kept")
        equal(sample.swap, 3, "swap kept")
        equal(sample.throttled, 1, "a serious thermal state counts as throttled")
        equal(sample.otherCPU, 30, "70% less the server's 40% of the machine")
        let minute = MachineSample.average([sample, MachineSample(time: end, pressure: 1, swap: 1, throttled: 0, otherCPU: 10)], at: end)
        equal(minute.pressure, 2.5, "pressure averaged")
        equal(minute.throttled, 0.5, "throttled half the minute")

        // The history length setting, and the day span staying a day.
        let saved = Prefs.defaults.object(forKey: MachineHistoryLength.key)
        Prefs.defaults.removeObject(forKey: MachineHistoryLength.key)
        equal(MachineHistoryLength.days, 14, "14 days unless set")
        MachineHistoryLength.set(500)
        equal(MachineHistoryLength.days, 90, "at most 90 days")
        if let saved { Prefs.defaults.set(saved, forKey: MachineHistoryLength.key) } else { Prefs.defaults.removeObject(forKey: MachineHistoryLength.key) }
        let now = Date()
        let history = MachineHistory(recent: [], minutes: [MachineSample(time: now.addingTimeInterval(-3 * 86_400)), MachineSample(time: now.addingTimeInterval(-60))])
        equal(history.samples("day").count, 1, "the day chart shows one day of a longer history")
    }
}
