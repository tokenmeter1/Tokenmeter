import Foundation

/// Telemetry Confidence: every figure on a server card says how it is known, or why it is missing, and a total
/// some server can't add to is unknown rather than a sum that leaves it out.
extension Tests {
    static func confidence() {
        func snapshot(_ engine: String, status: ServerSnapshot.Status = .online) -> ServerSnapshot {
            ServerSnapshot(id: "\(engine):8080", engine: engine, model: "qwen3", port: 8080, status: status)
        }

        // MARK: A known figure carries its grade, source and method.
        var vllm = snapshot("vLLM")
        vllm.generationTPS = 42
        vllm.cacheHitRate = 0.5
        vllm.extras.firstToken = 0.31
        var figures = Confidence.figures(of: vllm)
        equal(figures["generationTPS"]?.grade, .averaged, "vLLM's speed is its token totals between two readings")
        equal(figures["generationTPS"]?.availability, .reported, "it was reported")
        equal(figures["generationTPS"]?.source, "vLLM /metrics", "it names the source")
        equal(figures["cacheHitRate"]?.grade, .calculated, "a hit rate is arithmetic on known counts")
        equal(figures["firstToken"]?.grade, .calculated, "a median from a histogram is calculated")
        expect(figures["firstToken"]?.caveat?.contains("bucket") == true, "and says it is as fine as the buckets")
        equal(figures.count, ServerFigure.allCases.count, "every figure graded")

        // MARK: A missing figure says why, and never reads as known.
        equal(figures["activeRequests"]?.availability, .unavailable, "vLLM reports it but didn't this time")
        equal(figures["activeRequests"]?.known, false, "a missing figure isn't known")
        equal(figures["activeRequests"]?.grade, .unknown, "and has no grade")
        equal(figures["slots"]?.availability, .notSupported, "vLLM never reports its slot limit")

        var llama = snapshot("llama.cpp")
        llama.activeRequests = 1
        llama.slots = 4
        figures = Confidence.figures(of: llama)
        if case .notEnabled(let hint)? = figures["generationTPS"]?.availability {
            expect(hint.contains("--metrics"), "the hint says what to switch on")
        } else {
            expect(false, "llama.cpp's speed can be switched on")
        }
        equal(figures["slots"]?.grade, .measured, "llama.cpp's slot limit is its own")
        equal(figures["firstToken"]?.availability, .notSupported, "llama.cpp doesn't time the first token")
        expect(figures["firstToken"]?.method.contains("Engine Proxy") == true, "and the Engine Proxy can")

        figures = Confidence.figures(of: snapshot("Ollama"))
        equal(figures["generationTPS"]?.availability, .notSupported, "Ollama reports no speed")
        equal(figures["queueWait"]?.availability, .notSupported, "nor a queue wait")
        equal(Confidence.figures(of: snapshot("Lemonade"))["queueWait"]?.availability, .notApplicable, "Lemonade has no queue to time")

        var kapitsa = snapshot("Kapitsa")
        kapitsa.generationTPS = 30
        kapitsa.extras.firstToken = 0.4
        kapitsa.recentRequests = [RequestStat(id: 1, prompt: 100, cached: 0, prefillMs: 200, output: 50, decodeMs: 1000, tokensPerSecond: 50, finish: "stop", draftYield: nil)]
        figures = Confidence.figures(of: kapitsa)
        equal(figures["generationTPS"]?.grade, .measured, "Kapitsa's speed is its own")
        equal(figures["firstToken"]?.grade, .calculated, "a median of finished requests is calculated")
        equal(figures["firstToken"]?.caveat, nil, "with no caveat while it has rows")

        // MARK: Only an online server is graded.
        equal(Confidence.figures(of: snapshot("vLLM", status: .offline)).count, 0, "an offline server gets no grades")

        // MARK: The status JSON carries the grades, and a reader gets them back.
        let server = StatusReport.server(vllm)
        equal(server.figures?["generationTPS"]?.grade, .averaged, "the report carries each figure's grade")
        let report = StatusReport(host: "forge", time: Date(), servers: [server])
        let decoded = try? StatusReport.decoder.decode(StatusReport.self, from: report.json())
        equal(decoded?.servers.first?.figures?["generationTPS"], server.figures?["generationTPS"], "grades survive the JSON")
        let older = Data(#"{"schema":1,"app":"Tokenmeter","host":"old","time":"2026-11-01T00:00:00Z","totals":{"online":1,"servers":1,"throughput":1,"tokensGenerated":0,"promptTokens":0,"activeRequests":0,"deferredRequests":0},"system":{"memoryTotalGB":0,"memoryAvailableGB":0,"memoryPressure":0,"swapUsedGB":0},"today":{"requests":0,"prompt":0,"cached":0,"output":0},"servers":[{"id":"x","engine":"vLLM","model":"m","host":"h","port":1,"status":"online","generationTPS":3}]}"#.utf8)
        let old = try? StatusReport.decoder.decode(StatusReport.self, from: older)
        expect(old != nil, "a report from before grades still reads")
        equal(old?.servers.first?.figures, nil, "and its figures have no grade")

        // MARK: Totals add up the servers that report their part, and name the ones left out; a dash, never a
        // zero, only when no online server reported it.
        var a = StatusReport.Server(id: "a", engine: "vLLM", model: "m", host: "h", port: 1, status: "online")
        a.generationTPS = 10; a.activeRequests = 1
        var b = StatusReport.Server(id: "b", engine: "Ollama", model: "n", host: "h", port: 2, status: "online")
        b.activeRequests = 0
        let totals = StatusReport.totals([a, b])
        equal(totals.figures?["generationTPS"]?.grade, .calculated, "one server without a speed doesn't make the total a dash")
        expect(totals.figures?["generationTPS"]?.caveat?.contains("n (Ollama)") == true, "it is left out, by name")
        equal(totals.throughput, 10, "the sum of the servers that report it")
        equal(totals.figures?["activeRequests"]?.grade, .calculated, "a total every server reports is calculated")
        var c = StatusReport.server(snapshot("Lemonade"))
        c.activeRequests = 2
        equal(StatusReport.totals([a, c]).figures?["deferredRequests"]?.grade, .unknown, "no server reported a queue: the total is unknown")
        equal(StatusReport.totals([a, c]).figures?["deferredRequests"]?.availability, .unavailable, "vLLM usually reports it: amber")
        let ollamaOnly = StatusReport.totals([b]).figures?["tokensGenerated"]
        equal(ollamaOnly?.availability, .notSupported, "only Ollama online: it can never count tokens, a grey dash")
        expect(ollamaOnly?.method.contains("n (Ollama)") == true, "naming it")
        var d = a
        d.deferredRequests = 1
        equal(StatusReport.totals([d, c]).figures?["deferredRequests"]?.grade, .calculated, "an engine with no queue has nothing to add")
        let none = StatusReport.totals([])
        equal(none.figures?["generationTPS"]?.availability, .notApplicable, "no server online: nothing to total")

        let monitor = MonitorTotals([
            .init(online: true, throughput: 10, tokensGenerated: 5, promptTokens: nil, activeRequests: 1, deferredRequests: nil, slots: nil),
            .init(online: true, throughput: nil, tokensGenerated: 6, promptTokens: nil, activeRequests: 0, deferredRequests: nil, slots: nil),
        ])
        equal(monitor.known("throughput", monitor.throughput), 10, "the summary bar's speed adds up the server that reports it")
        equal(monitor.known("promptTokens", monitor.promptTokens), nil, "a total no server reports is a dash")
        equal(monitor.known("tokensGenerated", monitor.tokensGenerated), 11, "a total every server has is shown")
        equal(MonitorTotals([]).known("activeRequests", 0), nil, "no server online: a dash, not 0")

        // A server up with no model loaded (LM Studio, Ollama, Lemonade) is idle: another machine's busy server
        // still gets its totals.
        var idle = ServerSnapshot(id: "lmstudio:1234", engine: "LM Studio", model: ServerSnapshot.noModel, port: 1234, status: .online)
        expect(idle.isUp && !idle.hasModel, "up with nothing loaded")
        var busy = StatusReport.Server(id: "omlx:8000", engine: "oMLX", model: "qwen3", host: "127.0.0.1", port: 8000, status: "online")
        busy.generationTPS = 40
        busy.tokensGenerated = 900
        busy.promptTokens = 3000
        busy.activeRequests = 1
        busy.deferredRequests = 0
        let mixed = MonitorTotals([MonitorTotals.Figures(idle), MonitorTotals.Figures(busy)])
        equal(mixed.known("throughput", mixed.throughput), 40, "the idle server doesn't make the speed a dash")
        equal(mixed.known("deferredRequests", mixed.deferredRequests), 0, "nor the queue")
        equal(mixed.online, 1, "only the busy server counts as online")
        var idleReport = StatusReport.Server(id: "lmstudio:1234", engine: "LM Studio", model: ServerSnapshot.noModel, host: "127.0.0.1", port: 1234, status: "online")
        equal(Confidence.totals([idleReport, busy])["generationTPS"]?.grade, .calculated, "the report's totals skip it too")
        idleReport.model = ""
        expect(!idleReport.isServing, "an empty model is nothing loaded")
        idle.model = "qwen3"
        expect(idle.hasModel, "a model loaded")

        // A real Monitor (2026-11-19): LM Studio with a model loaded beside a busy oMLX. LM Studio keeps no counters,
        // so before this every total was a dash; now each is oMLX's, with LM Studio named as left out.
        var studio = ServerSnapshot(id: "lmstudio:1234", engine: "LM Studio", model: "gemma-3", port: 1234, status: .online)
        studio.activeRequests = nil
        let withStudio = MonitorTotals([MonitorTotals.Figures(studio), MonitorTotals.Figures(busy)])
        equal(withStudio.known("throughput", withStudio.throughput), 40, "the speed is oMLX's")
        equal(withStudio.known("tokensGenerated", withStudio.tokensGenerated), 900, "and so are the tokens")
        equal(withStudio.online, 2, "both count as online")
        expect(withStudio.figure("tokensGenerated").caveat?.contains("gemma-3 (LM Studio)") == true, "LM Studio named as left out")
        equal(withStudio.figure("tokensGenerated").grade, .calculated, "a sum, with a dot")
        let studioAlone = MonitorTotals([MonitorTotals.Figures(studio)])
        equal(studioAlone.known("tokensGenerated", studioAlone.tokensGenerated), nil, "LM Studio alone: a dash, not 0")
        equal(studioAlone.figure("tokensGenerated").availability, .notSupported, "grey: it never reports it")

        // MARK: The grades in order, and the new ones counted as worked out.
        expect(Evidence.calculated < Evidence.declared && Evidence.declared < Evidence.inferred, "calculated and declared rank between averaged and inferred")
        var coverage = EvidenceCoverage()
        coverage.add(.calculated, requests: 2)
        coverage.add(.declared, requests: 1)
        equal(coverage.inferred, 3, "calculated and declared count with the worked-out ones")
    }
}

extension Tests {
    static func telemetryCoverage() {
        var llama = ServerSnapshot(id: "llama.cpp:8080", engine: "llama.cpp", model: "q", port: 8080, status: .online)
        llama.generationTPS = 40; llama.activeRequests = 1; llama.slots = 4; llama.contextUsedFraction = 0.2
        let rows = Confidence.telemetry(kind: .llamacpp, figures: Confidence.figures(of: llama))
        equal(rows.count, ServerFigure.allCases.count, "a line per figure")
        equal(rows.first?.label, "Generation speed", "in the card's order, named plainly")
        let coverage = TelemetryCoverage(rows)
        equal(coverage.visible, 4, "the figures known now")
        equal(coverage.applicable, 14, "every figure applies to llama.cpp")
        equal(coverage.never, 5, "served, memory, first token, request time and queue wait it never reports")
        equal(coverage.switchable, 5, "prompt speed, the queue, the cache and token counts need --metrics")
        equal(coverage.missing, 0, "nothing it reports went unanswered")
        equal(coverage.summary, "4 of 14 visible", "the meter's words")

        let offline = Confidence.telemetry(kind: .lemonade)
        equal(offline.first { $0.figure == "generationTPS" }?.provenance.availability, .unavailable, "offline: a figure it reports didn't answer")
        equal(offline.first { $0.figure == "generationTPS" }?.provenance.source, "Lemonade /stats", "and names where it would come from")
        let lemonade = TelemetryCoverage(offline)
        equal(lemonade.applicable, 12, "the queue and its wait don't count on an engine with no queue")
        equal(lemonade.visible, 0, "nothing is known while it doesn't answer")
        equal(Confidence.telemetry(kind: .llamacpp).first { $0.figure == "requestsServed" }?.provenance.method,
              "llama.cpp keeps no request counter.", "a card speaks plainly, without the room's parcels")
    }
}
