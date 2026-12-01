import Foundation

/// The parsers and rules, checked without any server or window. Built with every file in App/ and `-D TESTING`
/// (which leaves out the app's own entry point), then run: it prints each failure and exits non-zero if any.
///
/// The sample answers below are written from each engine's documentation, not captured from a live server;
/// replace them with real captures when you have them.
@main
enum Tests {
    static var failures = 0
    static var checks = 0

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String, line: Int = #line) {
        checks += 1
        if !condition() {
            failures += 1
            print("FAIL (line \(line)): \(message)")
        }
    }

    static func equal<T: Equatable>(_ got: T, _ want: T, _ message: String, line: Int = #line) {
        expect(got == want, "\(message): got \(got), want \(want)", line: line)
    }

    @MainActor static func main() {
        prometheus()
        bench()
        intelGPU()
        mesh()
        viewers()
        phoneAlerts()
        alertDelivery()
        alertChannels()
        targets()
        spend()
        meshDNS()
        servicePackage()
        remoteInstall()
        updates()
        toolHosts()
        toolWaits()
        toolRoom()
        mcpProxy()
        toolCalls()
        waitBreakdown()
        agentTrace()
        toolStats()
        agentLive()
        wireSplit()
        campusWire()
        peerTraffic()
        streamBeat()
        stretch()
        share()
        workload()
        streamSplit()
        streamSummary()
        freezesFinding()
        clientConfirm()
        doctorTasks()
        pairedSplit()
        mcpRewire()
        systemFacts()
        kapitsaLog()
        sniffer()
        proxyNetwork()
        clients()
        backoff()
        pace()
        sharedRange()
        database()
        storage()
        #if os(Linux)
        answerWire()
        #endif
        historyMove()
        databaseNewer()
        historyReach()
        sessionTools()
        performanceTally()
        ports()
        portProblems()
        windowsReaders()
        emptyPages()
        journal()
        saver()
        footprint()
        agentConnect()
        setupChecklist()
        setupMap()
        commandPalette()
        settingsIndex()
        serviceMirror()
        #if os(Linux)
        feedAnswers()
        listenRows()
        feedKeep()
        #endif
        alerts()
        statusReport()
        ollama()
        lemonade()
        ninfer()
        strata()
        adamant()
        addresses()
        averages()
        ledger()
        agentReports()
        agentInstaller()
        cloudMatch()
        omlxTimings()
        omlxPrefillHelper()
        prefillHelperRoom()
        helperTraffic()
        helperTrafficOnCampus()
        doctorPrefillHelper()
        networkTimings()
        requestServers()
        monitorTotals()
        gizmoSync()
        combinedUsage()
        systemFiles()
        doctor()
        specialties()
        gizmoGuide()
        narrator()
        battles()
        machineRoom()
        facilities()
        confidence()
        telemetryCoverage()
        insights()
        unnamedCallers()
        pinnedStrip()
        changes()
        forecasts()
        visibility()
        topology()
        campusScene()
        campusAgents()
        roomDrawer()
        roomInside()
        campusGuide()
        roomLenses()
        roomReplay()
        roomBackfill()
        roomLayout()
        campusZoom()
        traces()
        digDeeper()
        phaseHistory()
        xRay()
        xRayPowerSpeed()
        drills()
        receipts()
        tokenFlows()
        tokenRiver()
        liveTap()
        taskCompare()
        lab()
        labRemote()
        gpuLoad()
        mcp()
        spark()
        litellm()
        openAIEngine()
        reliability()
        modelsPage()
        otlp()
        print(failures == 0 ? "\(checks) checks passed." : "\(failures) of \(checks) checks failed.")
        exit(failures == 0 ? 0 : 1)
    }

    /// /proc files report a length of 0 and change while read; SystemFile reads them in chunks to the end.
    static func systemFiles() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tokenmeter-systemfile-\(getpid())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let big = String(repeating: "cpu0 1 2 3 4 5 6 7 8 9 10\n", count: 5000)
        let file = folder.appendingPathComponent("stat").path
        try? big.write(toFile: file, atomically: true, encoding: .utf8)
        equal(SystemFile.text(file), big, "a file larger than one chunk is read whole")
        let empty = folder.appendingPathComponent("empty").path
        FileManager.default.createFile(atPath: empty, contents: Data())
        equal(SystemFile.text(empty), "", "an empty file is empty text")
        expect(SystemFile.text(folder.appendingPathComponent("missing").path) == nil, "a missing file is nil")
        try? Data([0x63, 0x70, 0x75, 0xFF, 0x0A]).write(to: URL(fileURLWithPath: empty))
        equal(SystemFile.text(empty), "cpu\u{FFFD}\n", "bad UTF-8 is replaced, not a failure")
        #if os(Linux)
        // Many threads reading /proc/stat at once, as the samplers do: every read has the per-core lines.
        let reads = 64
        let lock = NSLock()
        var good = 0
        DispatchQueue.concurrentPerform(iterations: reads) { _ in
            for _ in 0..<20 {
                let text = SystemFile.text("/proc/stat") ?? ""
                if text.hasPrefix("cpu ") && text.contains("\ncpu0 ") { lock.lock(); good += 1; lock.unlock() }
            }
        }
        equal(good, reads * 20, "concurrent /proc/stat reads")
        expect((SystemFile.text("/proc/self/status") ?? "").contains("Name:"), "/proc/self/status")
        #endif
    }

    static func prometheus() {
        let text = """
        # HELP llamacpp:prompt_tokens_total Number of prompt tokens processed.
        # TYPE llamacpp:prompt_tokens_total counter
        llamacpp:prompt_tokens_total 1200
        llamacpp:tokens_predicted_total 345
        vllm:generation_tokens_total{model_name="qwen \\"q4\\"",engine="0"} 10
        vllm:generation_tokens_total{model_name="other",engine="0"} 5.5
        vllm:broken{model_name="x" NaN
        vllm:nan_value NaN
        """
        let metrics = PrometheusText(text)
        equal(metrics.sum("llamacpp:prompt_tokens_total"), 1200, "plain counter")
        equal(metrics.sum("vllm:generation_tokens_total"), 15.5, "sum over series")
        equal(metrics.label("model_name", of: "vllm:generation_tokens_total"), "qwen \"q4\"", "escaped label")
        expect(metrics.sum("vllm:nan_value") == nil, "NaN is not a value")
        expect(metrics.sum("missing") == nil, "missing metric")
        expect(metrics.has(prefix: "llamacpp:"), "prefix")
    }

    static func kapitsaLog() {
        var stats = LogStats()
        expect(!stats.consume("[kapitsa] engine ready: qwen3-27b, context 32768, greedy, speculative"), "engine line is not a request")
        equal(stats.model, "qwen3-27b", "model from the log")
        equal(stats.context, 32768, "context from the log")
        expect(stats.consume("[kapitsa] chat: prompt 1200 (cached 1000) in 35.5 ms, 51 tokens in 1000.0 ms (50.0 tok/s), stop"), "request line")
        equal(stats.finishedRequests, 1, "one request")
        equal(stats.promptTokens, 1200, "prompt tokens")
        equal(stats.cachedTokens, 1000, "cached tokens")
        equal(stats.outputTokens, 51, "output tokens")
        equal(stats.requests.last?.finish, "stop", "finish reason")
        expect(abs((stats.meanSpeed ?? 0) - 50) < 0.01, "mean speed leaves out the first token")
    }

    static func proxyNetwork() {
        // Routes saved before the network switch existed read as this-machine-only.
        let old = Data(#"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","listenPort":9000,"host":"127.0.0.1","port":11434}"#.utf8)
        let route = try? JSONDecoder().decode(ProxyRoute.self, from: old)
        equal(route?.network, false, "old route stays local")
        equal(route?.networkURLs(["192.168.1.5"]), [], "no network URLs while local")
        let open = ProxyRoute(listenPort: 9000, host: "127.0.0.1", port: 11434, network: true)
        equal(open.networkURLs(["192.168.1.5", "172.17.0.1", "fd00::2"]),
              ["http://192.168.1.5:9000/v1", "http://172.17.0.1:9000/v1", "http://[fd00::2]:9000/v1"], "network URLs")
        let saved = try? JSONDecoder().decode(ProxyRoute.self, from: JSONEncoder().encode(ProxyRoute(listenPort: 1, host: "h", port: 2, network: true)))
        equal(saved?.network, true, "network round-trips")
        // Who a proxy open to the network lets in.
        for address in ["127.0.0.1", "10.1.2.3", "172.17.0.2", "172.31.255.1", "192.168.122.5", "169.254.3.3", "100.101.102.103",
                        "::1", "fd7a:115c::1", "fe80::1%en0", "::ffff:192.168.1.9", "[fd00::1]"] {
            expect(ProxyRoute.allowsPeer(address), "\(address) is let in")
        }
        for address in ["8.8.8.8", "172.32.0.1", "192.169.0.1", "100.128.0.1", "2001:db8::1", "::ffff:8.8.8.8", "", "nonsense"] {
            expect(!ProxyRoute.allowsPeer(address), "\(address) is turned away")
        }
    }

    static func sniffer() {
        // OpenAI chat, streamed, with the usage block a client asks for.
        var openai = ProxySniffer()
        openai.read(request: Data(#"{"model":"qwen3","stream":true,"messages":[]}"#.utf8))
        let stream = """
        data: {"id":"1","object":"chat.completion.chunk","choices":[{"index":0,"delta":{"role":"assistant","content":""}}]}

        data: {"id":"1","object":"chat.completion.chunk","choices":[{"index":0,"delta":{"content":"Hel"}}]}

        data: {"id":"1","object":"chat.completion.chunk","choices":[{"index":0,"delta":{"content":"lo"}}]}

        data: {"id":"1","object":"chat.completion.chunk","choices":[],"usage":{"prompt_tokens":20,"completion_tokens":2,"prompt_tokens_details":{"cached_tokens":16}}}

        data: [DONE]


        """
        // In two pieces split mid-line, as a network delivers it.
        let bytes = Data(stream.utf8)
        openai.read(response: bytes.prefix(150))
        openai.read(response: bytes.dropFirst(150))
        openai.finish()
        equal(openai.model, "qwen3", "model from the request")
        equal(openai.prompt, 20, "OpenAI prompt tokens")
        equal(openai.cached, 16, "OpenAI cached tokens")
        equal(openai.outputTokens, 2, "OpenAI output tokens")
        equal(openai.pieces, 2, "pieces that carried text")

        // The same without a usage block: the pieces stand in for output tokens.
        var bare = ProxySniffer()
        bare.read(response: Data(stream.replacingOccurrences(of: #","usage":{"prompt_tokens":20,"completion_tokens":2,"prompt_tokens_details":{"cached_tokens":16}}"#, with: "").utf8))
        bare.finish()
        equal(bare.prompt, 0, "no usage block, no prompt count")
        equal(bare.outputTokens, 2, "pieces counted as output")

        // Anthropic messages, streamed: input at the start (cached tokens apart), output at the end.
        var anthropic = ProxySniffer()
        anthropic.read(response: Data("""
        event: message_start
        data: {"type":"message_start","message":{"model":"claude","usage":{"input_tokens":10,"cache_read_input_tokens":90,"cache_creation_input_tokens":0,"output_tokens":1}}}

        event: content_block_delta
        data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hi"}}

        event: message_delta
        data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":7}}


        """.utf8))
        anthropic.finish()
        equal(anthropic.prompt, 100, "Anthropic prompt includes cached tokens")
        equal(anthropic.cached, 90, "Anthropic cached tokens")
        equal(anthropic.outputTokens, 7, "Anthropic output tokens")
        equal(anthropic.model, "claude", "model from the answer")

        // Ollama's native API: one JSON object per line.
        var ollama = ProxySniffer()
        ollama.read(response: Data("""
        {"model":"llama3","message":{"role":"assistant","content":"Hi"},"done":false}
        {"model":"llama3","message":{"role":"assistant","content":""},"done":true,"prompt_eval_count":26,"eval_count":9}

        """.utf8))
        ollama.finish()
        equal(ollama.prompt, 26, "Ollama prompt tokens")
        equal(ollama.outputTokens, 9, "Ollama output tokens")

        // An unstreamed answer: one object, no newline after it.
        var whole = ProxySniffer()
        whole.read(response: Data(#"{"model":"m","choices":[{"message":{"content":"Hello"}}],"usage":{"prompt_tokens":5,"completion_tokens":3}}"#.utf8))
        whole.finish()
        equal(whole.prompt, 5, "unstreamed prompt tokens")
        equal(whole.outputTokens, 3, "unstreamed output tokens")

        // The Responses API keeps usage under "response".
        var responses = ProxySniffer()
        responses.read(response: Data(#"data: {"type":"response.completed","response":{"usage":{"input_tokens":11,"output_tokens":4,"input_tokens_details":{"cached_tokens":8}}}}"#.utf8))
        responses.finish()
        equal(responses.prompt, 11, "Responses prompt tokens")
        equal(responses.cached, 8, "Responses cached tokens")
        equal(responses.outputTokens, 4, "Responses output tokens")
    }

    static func clients() {
        equal(ProxySniffer.client(headers: ["user-agent": "claude-cli/2.1.0 (external, cli)"]), "Claude Code", "known agent")
        equal(ProxySniffer.client(headers: ["user-agent": "OpenAI/Python 1.40.0"]), "OpenAI Python SDK", "SDK")
        equal(ProxySniffer.client(headers: ["user-agent": "curl/8.7.1", "x-title": "My Tool"]), "My Tool", "a naming header wins")
        equal(ProxySniffer.client(headers: ["user-agent": "frobnicator/3.0 (mac)"]), "frobnicator", "unknown product")
        equal(ProxySniffer.client(headers: [:]), DayUsage.unidentified, "no headers")
    }

    static func backoff() {
        var backoff = PollBackoff()
        let start = Date(timeIntervalSince1970: 1_000_000)
        expect(backoff.isDue("a", now: start), "new server is due")
        backoff.note("a", answered: false, now: start)
        backoff.note("a", answered: false, now: start)
        expect(backoff.isDue("a", now: start), "two misses are free")
        backoff.note("a", answered: false, now: start)
        expect(!backoff.isDue("a", now: start.addingTimeInterval(3)), "third miss waits")
        expect(backoff.isDue("a", now: start.addingTimeInterval(4)), "third miss waits four seconds")
        for _ in 0..<10 { backoff.note("a", answered: false, now: start) }
        expect(!backoff.isDue("a", now: start.addingTimeInterval(29)), "the wait grows")
        expect(backoff.isDue("a", now: start.addingTimeInterval(30)), "the wait stops at thirty seconds")
        backoff.note("a", answered: true, now: start)
        expect(backoff.isDue("a", now: start), "an answer clears it")
    }

    static func alerts() {
        let all = AlertRules.Options(serverDown: true, memoryPressure: true, swapGrowth: true)
        let start = Date(timeIntervalSince1970: 2_000_000)
        func server(_ model: String, port: Int = 8080, active: Int = 0) -> ServerSnapshot {
            var snapshot = ServerSnapshot(id: "kapitsa:abc:\(port)", engine: "Kapitsa", model: model, port: port, status: .online)
            snapshot.activeRequests = active
            return snapshot
        }
        func check(_ rules: inout AlertRules, _ servers: [ServerSnapshot], pressure: Int = 1, swap: Double = 0, at seconds: TimeInterval) -> [MonitorAlert] {
            rules.check(servers: servers, pressure: pressure, availableGB: 8, swapGB: swap, options: all, now: start.addingTimeInterval(seconds))
        }

        // Up for a minute, then gone: one alert, after ten seconds.
        var rules = AlertRules()
        expect(check(&rules, [server("qwen")], at: 0).isEmpty, "up is quiet")
        expect(check(&rules, [server("qwen")], at: 60).isEmpty, "still up")
        expect(check(&rules, [], at: 62).isEmpty, "just gone")
        expect(check(&rules, [], at: 68).isEmpty, "gone under ten seconds")
        let down = check(&rules, [], at: 73)
        equal(down.count, 1, "one alert once gone ten seconds")
        equal(down.first?.title, "qwen stopped", "alert names the model")
        equal(down.first?.severity, .critical, "a server stopping is critical")
        expect(check(&rules, [], at: 90).isEmpty, "not repeated")
        let back = check(&rules, [server("qwen")], at: 120)
        equal(back.map(\.resolved), [true], "coming back is the all clear")
        equal(back.first?.id, down.first?.id, "with the same id as the alert")
        expect(check(&rules, [server("qwen")], at: 130).isEmpty, "said once")

        // A restart inside ten seconds, and a server that never settled, stay quiet.
        var restart = AlertRules()
        _ = check(&restart, [server("qwen")], at: 0)
        _ = check(&restart, [server("qwen")], at: 60)
        _ = check(&restart, [], at: 62)
        expect(check(&restart, [server("qwen")], at: 66).isEmpty, "back in time")
        expect(check(&restart, [server("qwen")], at: 80).isEmpty, "and stays quiet")
        var flap = AlertRules()
        _ = check(&flap, [server("qwen")], at: 0)
        _ = check(&flap, [], at: 5)
        expect(check(&flap, [], at: 30).isEmpty, "a server that never settled is forgotten")

        // Memory pressure: once, then again only after it eased.
        var memory = AlertRules()
        equal(check(&memory, [], pressure: 4, at: 0).count, 1, "critical alerts")
        expect(check(&memory, [], pressure: 4, at: 5).isEmpty, "not repeated while critical")
        equal(check(&memory, [], pressure: 1, at: 10).map(\.title), ["Memory pressure has eased"], "the all clear once it eases")
        expect(check(&memory, [], pressure: 1, at: 12).isEmpty, "said once")
        equal(check(&memory, [], pressure: 4, at: 15).count, 1, "alerts again after easing")

        // Swap: a gigabyte within a minute while a model works.
        var swap = AlertRules()
        expect(check(&swap, [server("qwen", active: 1)], swap: 1, at: 0).isEmpty, "first sample")
        expect(check(&swap, [server("qwen", active: 0)], swap: 2.5, at: 20).isEmpty, "nothing working")
        equal(check(&swap, [server("qwen", active: 1)], swap: 2.5, at: 40).count, 1, "growing while working")
        expect(check(&swap, [server("qwen", active: 1)], swap: 4, at: 50).isEmpty, "quiet for ten minutes after")

        // With an alert switched off, nothing is sent.
        var off = AlertRules()
        expect(off.check(servers: [], pressure: 4, availableGB: 1, swapGB: 0, options: AlertRules.Options(), now: start).isEmpty, "switched off")

        // The Servers section's machines: hot once until it cools, a nearly full disk once, a machine that stops answering once.
        let machineOptions = AlertRules.Options(tooHot: true, diskFull: true, machineOffline: true)
        func machine(_ id: String, online: Bool = true, cpu: Double? = 60, throttling: Bool = false, freeGB: Double = 500) -> AlertRules.Machine {
            var stats = MachineStats(time: start)
            stats.thermals.cpu = cpu
            stats.thermals.throttling = throttling
            stats.disk = MachineStats.Disk(path: "/Users/j", freeGB: freeGB, totalGB: 1000)
            return AlertRules.Machine(id: id, name: id, online: online, stats: stats)
        }
        var machines = AlertRules()
        expect(machines.check(machines: [machine("here"), machine("studio")], options: machineOptions).isEmpty, "all well")
        equal(machines.check(machines: [machine("here", cpu: 97)], options: machineOptions).map(\.id), ["hot:here"], "too hot")
        expect(machines.check(machines: [machine("here", cpu: 90)], options: machineOptions).isEmpty, "still warm: quiet")
        let cooled = machines.check(machines: [machine("here", cpu: 70)], options: machineOptions)
        equal(cooled.map(\.id), ["hot:here"], "cooled: the all clear")
        equal(cooled.first?.resolved, true, "marked as the all clear")
        equal(machines.check(machines: [machine("here", throttling: true)], options: machineOptions).count, 1, "throttling after cooling")
        // The throttling eased on the same reading: its all clear comes with the disk alert.
        equal(machines.check(machines: [machine("here", freeGB: 20)], options: machineOptions).map(\.id), ["hot:here", "disk:here"], "cooled, and the disk nearly full")
        expect(machines.check(machines: [machine("here", freeGB: 30)], options: machineOptions).isEmpty, "said once")
        equal(machines.check(machines: [machine("studio", online: false)], options: machineOptions).map(\.id), ["offline:studio"], "stopped answering")
        expect(machines.check(machines: [machine("studio", online: false)], options: machineOptions).isEmpty, "said once")
        equal(machines.check(machines: [machine("studio")], options: machineOptions).map(\.resolved), [true], "answering again: the all clear")
        // With the alert off, nothing was said, so there is no all clear either.
        var quiet = AlertRules()
        _ = quiet.check(machines: [machine("here", cpu: 97)], options: AlertRules.Options(diskFull: true))
        expect(quiet.check(machines: [machine("here", cpu: 70)], options: AlertRules.Options(diskFull: true)).isEmpty, "no all clear for an alert not said")
        expect(machines.check(machines: [machine("never", online: false)], options: machineOptions).isEmpty, "never answered: quiet")
    }

    static func statusReport() {
        var snapshot = ServerSnapshot(id: "llamacpp:local:8080", engine: "llama.cpp", model: "qwen \"q4\"", port: 8080, status: .online)
        snapshot.generationTPS = 42.5
        snapshot.tokensGenerated = 1000
        var failed = ServerSnapshot(id: "vllm:x", engine: "vLLM", model: "other", port: 8000, status: .failed("no"))
        failed.host = "studio.local"
        var report = StatusReport(host: "mac", time: Date(timeIntervalSince1970: 1_700_000_000))
        report.servers = [StatusReport.server(snapshot), StatusReport.server(failed)]
        report.totals = StatusReport.totals(report.servers)
        equal(report.totals.online, 1, "one online")
        equal(report.totals.servers, 2, "two servers")
        equal(report.totals.throughput, 42.5, "throughput")
        equal(report.servers[1].failure, "no", "failure reason")

        let json = report.json()
        let text = String(decoding: json, as: UTF8.self)
        expect(text.contains("\"schema\":1"), "schema in the JSON")
        // The figure's name still appears among the grades (saying why it is missing), never with a value.
        expect(!text.contains("\"promptTPS\":0") && !text.contains("\"promptTPS\":null"), "a figure that isn't reported is left out")
        expect(text.contains("\"promptTPS\":{"), "and its grade says why")
        expect(text.contains("2023-11-14T22:13:20Z"), "ISO 8601 time")
        equal(try? StatusReport.decoder.decode(StatusReport.self, from: json), report, "JSON round trip")

        let metrics = PrometheusText(report.prometheus())
        equal(metrics.sum("tokenmeter_servers_online"), 1, "Prometheus servers online")
        equal(metrics.sum("tokenmeter_generation_tokens_per_second"), 42.5, "Prometheus speed")
        equal(metrics.label("model", of: "tokenmeter_server_up"), "qwen \"q4\"", "Prometheus label escaping")
        expect(report.text().contains("42.5 tok/s"), "terminal text")
    }

    static func ollama() {
        equal(OllamaEngine.port(inHost: "127.0.0.1:11435"), 11435, "host:port")
        equal(OllamaEngine.port(inHost: "http://0.0.0.0:8000/"), 8000, "URL")
        equal(OllamaEngine.port(inHost: ":9999"), 9999, "port alone")
        equal(OllamaEngine.port(inHost: "[::1]:7000"), 7000, "IPv6")
        expect(OllamaEngine.port(inHost: "0.0.0.0") == nil, "no port")
        expect(OllamaEngine.port(inHost: "[::1]") == nil, "IPv6 without a port")

        var server = EngineReading()
        server.reachable = true
        server.identified = true
        let entry: [String: Any] = ["name": "llama3:latest", "size": 8_589_934_592.0, "size_vram": 4_294_967_296.0, "context_length": 8192]
        let card = OllamaEngine.card(for: entry, named: "llama3:latest", server: server)
        equal(card.model, "llama3:latest", "card model")
        equal(card.memoryUsedGB, 8, "card memory")
        equal(card.usableContext, 8192, "card context")
        expect(card.warning?.hasPrefix("50% of this model is on the GPU") == true, "partly on the CPU")
        let onGPU = OllamaEngine.card(for: ["size": 1024.0, "size_vram": 1024.0], named: "m", server: server)
        expect(onGPU.warning == nil, "all on the GPU")
    }

    static func lemonade() {
        // From Lemonade's API docs: /v1/health, /v1/stats and /v1/system-stats.
        let health: [String: Any] = [
            "status": "ok", "version": "2026.47.0", "model_loaded": "Qwen3-8B-GGUF",
            "all_models_loaded": [
                ["model_name": "nomic-embed-text-v1-GGUF", "type": "embedding", "device": "gpu", "is_busy": false,
                 "backend_url": "http://127.0.0.1:8005/v1"],
                ["model_name": "Qwen3-8B-GGUF", "type": "llm", "device": "gpu", "status": "ready", "is_busy": true,
                 "recipe_options": ["ctx_size": 16384],
                 "launch_command": ["llama-server", "--ctx-size", "16384", "--port", "8006", "--parallel", "2"],
                 "backend_url": "http://127.0.0.1:8006/v1"],
                ["model_name": "Gemma-3-4b-it-GGUF", "type": "llm", "device": "cpu", "status": "ready",
                 "max_context_window": 8192, "backend_url": "http://10.0.0.5:8007/v1"],
            ] as [[String: Any]],
        ]
        let stats: [String: Any] = [
            "time_to_first_token": 0.25, "tokens_per_second": 61.5,
            "request_count_total": 9, "input_tokens_total": 165, "output_tokens_total": 1817,
            "prompt_tokens_total": 226, "cache_tokens_total": 75,
            "live": ["active_requests": 1, "estimated_tokens_per_second": 58.0],
        ]
        let system: [String: Any] = [
            "vram_gb": 21.5, "primary_gpu_id": "amd:1",
            "gpus": [["id": "amd:0", "memory_total_gb": 8.0], ["id": "amd:1", "memory_total_gb": 61.8]] as [[String: Any]],
        ]
        expect(LemonadeEngine.isLemonade(health), "health is Lemonade's")
        expect(LemonadeEngine.isLemonade(["status": "ok", "model_loaded": NSNull()]), "nothing loaded is Lemonade's too")
        expect(!LemonadeEngine.isLemonade(["status": "ok"]), "a bare ok is someone else's")

        let reading = LemonadeEngine.reading(health: health, stats: stats, system: system)
        equal(reading.model, "Qwen3-8B-GGUF", "the chat model used last")
        equal(reading.version, "2026.47.0", "version")
        equal(reading.usableContext, 16384, "context from its options")
        equal(reading.slots, 2, "slots from --parallel")
        equal(reading.requests, 9, "requests")
        equal(reading.promptTokens, 226, "prompt tokens include cached ones")
        equal(reading.completionTokens, 1817, "output tokens")
        equal(reading.cachedTokens, 75, "cached tokens")
        equal(reading.active, 1, "live streams")
        equal(reading.generationTPS, 58, "live speed")
        equal(reading.extras.firstToken, 0.25, "last time to first token")
        equal(reading.memoryUsedGB, 21.5, "GPU memory in use")
        equal(reading.memoryBudgetGB, 61.8, "the primary GPU's memory")
        equal(reading.warning, "Also loaded: Gemma-3-4b-it-GGUF.", "other chat models")
        equal(LemonadeEngine.backendPorts(health), [8005, 8006], "backend ports on this computer only")

        // A version before the 2026 releases: the last request only.
        let old = LemonadeEngine.reading(health: ["status": "ok", "model_loaded": "Llama-3.2-1B-Instruct-Hybrid", "checkpoint_loaded": "amd/x"],
                                         stats: ["tokens_per_second": 30.0, "time_to_first_token": 0.5], system: nil)
        equal(old.model, "Llama-3.2-1B-Instruct-Hybrid", "old version's model")
        expect(old.completionTokens == nil && old.generationTPS == nil, "no totals or live speed")
        expect(old.warning?.contains("only its last request") == true, "says why")

        let empty = LemonadeEngine.reading(health: ["status": "ok", "model_loaded": NSNull(), "all_models_loaded": [Any]()], stats: nil, system: nil)
        equal(empty.model, "No model loaded", "nothing loaded")
        equal(LemonadeEngine.flag(["-c"], in: ["x", "-c"]), nil, "flag without a value")
    }

    static func ninfer() {
        let metrics = """
        # HELP ninfer_engine_ready Whether Engine can accept work.
        # TYPE ninfer_engine_ready gauge
        ninfer_engine_ready 1
        ninfer_server_start_time_seconds 1700000000
        ninfer_model_info{model_name="Qwen3.8-27B",speculative_backend="mtp"} 1
        ninfer_max_concurrency 4
        ninfer_max_context_tokens 240000
        ninfer_spec_decode_draft_window 3
        ninfer_requests_running 2
        ninfer_requests_waiting 1
        ninfer_requests_paused 0
        ninfer_requests_prefilling 1
        ninfer_prompt_tokens_total 10000
        ninfer_prompt_tokens_cached_total 4000
        ninfer_generation_tokens_total 3000
        ninfer_decode_rounds_total 100
        ninfer_decode_row_rounds_total 150
        ninfer_preemptions_total 2
        ninfer_spec_decode_rounds_total 100
        ninfer_spec_decode_draft_tokens_total 300
        ninfer_spec_decode_accepted_tokens_total 150
        ninfer_context_pool_bytes{rank="0",domain="device",kind="capacity"} 4294967296
        ninfer_context_pool_bytes{rank="0",domain="device",kind="assigned_free"} 1073741824
        ninfer_context_pool_bytes{rank="0",domain="device",kind="unassigned_free"} 2147483648
        ninfer_context_pool_live_bytes{rank="0",domain="device",kind="cached"} 536870912
        ninfer_execution_units_total{kind="decode"} 100
        ninfer_execution_elapsed_seconds_total{kind="prefill"} 2
        ninfer_execution_elapsed_seconds_total{kind="decode"} 3
        ninfer_memory_allocation_bytes{rank="0",node="0",resource="weights",location="device"} 17179869184
        ninfer_memory_allocation_bytes{rank="0",node="0",resource="context",location="device"} 4294967296
        ninfer_memory_allocation_bytes{rank="0",node="0",resource="context",location="host_pinned"} 8589934592
        ninfer_memory_budget_bytes{rank="0",node="0"} 32212254720
        ninfer_requests_total{outcome="completed"} 8
        ninfer_requests_total{outcome="cancelled"} 1
        ninfer_requests_total{outcome="failed"} 0
        ninfer_requests_total{outcome="rejected"} 3
        ninfer_request_queue_seconds_sum 0.5
        ninfer_request_queue_seconds_count 10
        """
        let models: [String: Any] = ["data": [["id": "qwen3.8-27b", "owned_by": "ninfer", "max_model_len": 240000]]]
        let info: [String: Any] = ["model": ["architecture": "Qwen3_5", "kv_cache": "fp8"],
                                   "ranks": [["hardware": "NVIDIA GB10"], ["hardware": "NVIDIA GB10"]]]
        let reading = NinferEngine.parse(metrics: metrics, models: models, info: info, healthy: true)
        expect(reading.identified, "identified")
        equal(reading.model, "qwen3.8-27b", "model from /v1/models")
        equal(reading.slots, 4, "slots")
        equal(reading.usableContext, 240000, "context")
        equal(reading.active, 2, "running")
        equal(reading.waiting, 1, "waiting")
        equal(reading.requests, 9, "requests, rejected left out")
        equal(reading.promptTokens, 10000, "prompt")
        equal(reading.cachedTokens, 4000, "cached")
        equal(reading.completionTokens, 3000, "generated")
        equal(reading.cacheHitRate, 0.4, "hit rate")
        equal(reading.drafter, "MTP", "drafter")
        equal(reading.draftYield, 2.5, "tokens per step")
        equal(reading.extras.draftAcceptance, 0.5, "acceptance")
        equal(reading.extras.batchSize, 1.5, "batch")
        equal(reading.extras.preemptions, 2, "preemptions")
        equal(reading.extras.queueWait, 0.05, "queue wait")
        equal(reading.memoryUsedGB, 20, "GPU allocations")
        equal(reading.memoryBudgetGB, 30, "budget")
        equal(reading.contextUsedFraction, 0.25, "context pool")
        equal(reading.decodeSeconds, 3, "decode clock")
        equal(reading.extras.finishReasons["rejected"], 3, "outcomes")
        let figures = Dictionary(uniqueKeysWithValues: reading.extras.figures.map { ($0.id, $0.value) })
        equal(figures["Context Pool"], "1.0 / 4.0", "pool figure")
        equal(figures["Prefix Cache"], "0.5", "prefix cache")
        equal(figures["GPUs"], "2 × NVIDIA GB10", "GPUs")
        equal(figures["KV Type"], "fp8", "KV type")
        equal(figures["Decode Step"], "30.0", "decode step")

        // llama.cpp also answers /health with {"status":"ok"} on 8080: NInfer must not claim it.
        let llama = NinferEngine.parse(metrics: "llamacpp:prompt_tokens_total 5\n", models: ["data": [["id": "m", "owned_by": "llamacpp"]]],
                                       info: nil, healthy: true)
        expect(!llama.identified, "llama.cpp isn't NInfer")

        equal(NinferEngine.apiKey(inConfig: "[model]\napi_key = \"no\"\n[server]\nport = 8080\napi_key = \"local-secret\" # set\n"),
              "local-secret", "key from config")
        equal(NinferEngine.apiKey(inConfig: "[server]\napi_key = \"\"\n"), "", "empty key")
    }

    static func strata() {
        // From Strata's serve/server.py metrics() and Basalt's serve/service.py metrics(): their /metrics JSON.
        let strataHealth: [String: Any] = ["status": "ok", "max_context": 131072, "model": "Qwen3.8-Flash-Next", "service": "strata"]
        let strata: [String: Any] = [
            "engine": ["model": "Qwen3.8-Flash-Next", "max_context": 131072, "version": "0.1.50", "kv": "int8",
                       "expert_slots": 9000, "expert_cache_mib": 20480, "drafting": "mtp"] as [String: Any],
            "live": ["state": "generating", "queued": 1, "tok_s": 42.5, "prompt_tokens": 1000, "generated": 310,
                     "parallel": 2, "running": 2, "slots": [["slot": 0, "state": "decoding"], ["slot": 1, "state": "idle"]]] as [String: Any],
            "requests": [
                ["id": "b", "time": 1_700_000_100.0, "duration_s": 2.0, "finish": "length", "prompt_tokens": 900, "reused": 400,
                 "output_tokens": 120, "prompt_ms": 250.0, "decode_ms": 2000.0, "decode_tok_s": 60.0, "first_engine_token_s": 0.3,
                 "hit_rate": 0.9, "pcie_share": 0.05, "drafts_offered": 100, "drafts_accepted": 75],
                ["id": "a", "time": 1_700_000_000.0, "duration_s": 1.0, "finish": "stop", "prompt_tokens": 100, "reused": 0,
                 "output_tokens": 10, "prompt_ms": 50.0, "decode_ms": 500.0, "decode_tok_s": 20.0],
            ] as [[String: Any]],
            "totals": ["since": 1_699_999_000.0, "requests": 7, "prompt_tokens": 10000, "reused": 4000, "output_tokens": 3000,
                       "prompt_ms": 2000.0, "decode_ms": 60000.0, "drafts_offered": 400, "drafts_accepted": 300,
                       "tool_args_repaired": 2] as [String: Any],
            "hardware": ["gpu_util": 90, "gpu_mem_used": 21_474_836_480.0, "gpu_mem_total": 25_769_803_776.0, "gpu_temp": 70,
                         "gpu_power": 320.0, "ram_used": 68_719_476_736.0, "ram_total": 103_079_215_104.0] as [String: Any],
            "hardware_static": ["gpu_name": "NVIDIA GeForce RTX 4090", "gpu_count": 1] as [String: Any],
            "conversation_cache": ["enabled": true, "requests": 2, "requests_reused": 1] as [String: Any],
        ]
        let reading = StrataFamily.parse(metrics: strata, health: strataHealth)
        expect(reading.identified && reading.detailed, "identified")
        equal(reading.model, "Qwen3.8-Flash-Next", "model")
        equal(reading.version, "0.1.50", "version")
        equal(reading.usableContext, 131072, "context")
        equal(reading.slots, 2, "batch slots")
        equal(reading.active, 2, "running")
        equal(reading.waiting, 1, "queued")
        equal(reading.generationTPS, 42.5, "live speed")
        equal(reading.promptTPS, 0, "not reading a prompt")
        equal(reading.requests, 7, "requests")
        equal(reading.promptTokens, 10000, "prompt tokens include reused ones")
        equal(reading.cachedTokens, 4000, "reused")
        equal(reading.completionTokens, 3000, "output")
        equal(reading.cacheHitRate, 0.4, "cache share")
        equal(reading.promptSeconds, 2, "prompt clock")
        equal(reading.decodeSeconds, 60, "decode clock")
        equal(reading.startedAt, Date(timeIntervalSince1970: 1_699_999_000), "started")
        equal(reading.memoryUsedGB, 20, "GPU memory")
        equal(reading.memoryBudgetGB, 24, "GPU size")
        equal(reading.drafter, "MTP", "drafter")
        equal(reading.extras.draftAcceptance, 0.75, "acceptance since start")
        equal(reading.recentRequests.map(\.finish), ["stop", "length"], "requests oldest first")
        let last = reading.recentRequests.last
        equal(last?.id, 1_700_000_100_000, "request id from its start")
        equal(last?.firstTokenMs, 300, "first token")
        equal(last?.totalMs, 2000, "duration")
        equal(last?.acceptance, 0.75, "request acceptance")
        equal(last?.prefillMs, 250, "prompt time")
        var figures = Dictionary(uniqueKeysWithValues: reading.extras.figures.map { ($0.id, $0.value) })
        equal(figures["KV Cache"], "8-bit", "KV")
        equal(figures["Experts in VRAM"], "9000 · 20.0 GB", "experts")
        equal(figures["Expert Hits"], "90.0%", "hit rate of the latest request")
        equal(figures["GPU"], "NVIDIA GeForce RTX 4090", "GPU")
        equal(figures["Conversation Cache"], "1 / 2 reused", "conversation cache")
        equal(figures["Tool Args Repaired"], "2", "repairs")

        // Basalt: its own totals names, a slot summary, several GPUs, models and a swap.
        let basaltHealth: [String: Any] = ["status": "ok", "max_context": 262144, "model": "/m/Qwen3.8-FN-NVFP4-DQ6_K.basalt",
                                           "service": "basalt", "loading": false, "swap": NSNull()]
        let basalt: [String: Any] = [
            "engine": ["model": "/m/Qwen3.8-FN-NVFP4-DQ6_K.basalt", "max_context": 262144,
                       "spill": ["experts": 120, "total": 15360, "bytes": 3.0e9] as [String: Any]] as [String: Any],
            "live": ["state": "reading", "queued": 0, "prefill_tok_s_mean": 1800.0,
                     "slots": ["total": 4, "active": 1, "queue_depth": 0] as [String: Any]] as [String: Any],
            "requests": [["time": 1_700_000_000.0, "duration_s": 3.0, "finish": "stop", "prompt_tokens": 500, "reused": 100,
                          "output_tokens": 200, "prompt_ms": 100.0, "decode_tok_s": 100.0, "ttft_s": 0.2, "draft_len": 2.5,
                          "drafts_offered": 80, "drafts_accepted": 60, "ssd_share": 0.02]] as [[String: Any]],
            "totals": ["since": 1_699_999_000, "requests": 3, "prompt": 1500, "reused": 300, "written": 600,
                       "prompt_ms": 300.0, "decode_ms": 6000.0] as [String: Any],
            "hardware": ["gpus": [["index": 0, "mem_used": 10_737_418_240.0, "mem_total": 34_359_738_368.0, "temp": 60, "power": 300.0],
                                  ["index": 1, "mem_used": 10_737_418_240.0, "mem_total": 34_359_738_368.0, "temp": 65, "power": 200.0]]
                         as [[String: Any]]] as [String: Any],
            "hardware_static": ["gpus": [["index": 0, "name": "NVIDIA GeForce RTX 5090"]] as [[String: Any]]] as [String: Any],
            "best": ["decode": ["tok_s": 120.0] as [String: Any]] as [String: Any],
            "models": [["id": "a", "status": ["value": "loaded"]], ["id": "b", "status": ["value": "unloaded"]]] as [[String: Any]],
            "swap": ["from": "a", "to": "/m/DeepSeek.basalt", "phase": "unloading"] as [String: Any],
        ]
        let b = StrataFamily.parse(metrics: basalt, health: basaltHealth)
        equal(b.model, "Qwen3.8-FN-NVFP4-DQ6_K", "model file's name")
        equal(b.slots, 4, "slots")
        equal(b.active, 1, "active")
        equal(b.promptTPS, 1800, "reading a prompt")
        equal(b.generationTPS, 0, "not generating")
        equal(b.promptTokens, 1500, "prompt total")
        equal(b.completionTokens, 600, "written")
        equal(b.memoryUsedGB, 20, "both GPUs' memory")
        equal(b.memoryBudgetGB, 64, "both GPUs' size")
        equal(b.extras.speculation?.scope, "recent requests", "drafts from the requests")
        equal(b.draftYield, 2.5, "tokens per window")
        equal(b.recentRequests.first?.decodeMs, 2000, "decode time from speed")
        equal(b.warning, "Switching to DeepSeek (unloading).", "swap")
        figures = Dictionary(uniqueKeysWithValues: b.extras.figures.map { ($0.id, $0.value) })
        equal(figures["Experts on SSD"], "120 / 15K", "spill")
        equal(figures["GPU"], "2 × NVIDIA GeForce RTX 5090", "GPUs")
        equal(figures["GPU Temp"], "65", "hottest GPU")
        equal(figures["GPU Power"], "500", "both GPUs' power")
        equal(figures["Models"], "1 / 2 loaded", "models")
        equal(figures["Best Decode"], "120.0", "best decode")

        // Without the key: identified from /health, with what it tells.
        let locked = StrataFamily.parse(metrics: nil, health: strataHealth)
        expect(locked.identified && !locked.detailed, "health alone")
        equal(StrataFamily.apiKey(in: ["python", "-m", "serve.server", "--api-key=k1"]), "k1", "key from the command line")
        expect(StrataFamily.isServer(["python3", "-m", "serve.server", "--engine-bin", "/opt/basalt/bin/basalt"], named: "basalt"), "Basalt's server")
        expect(StrataFamily.isServer(["/home/j/Strata/.venv/bin/python", "strata.py", "serve"], named: "strata"), "Strata's serve")
        expect(!StrataFamily.isServer(["python3", "-m", "serve.server"], named: "strata"), "someone else's serve.server")
    }

    static func adamant() {
        // Adamant answers exactly like Basalt; the GPUs /metrics names split a server found here between the two.
        for name in ["NVIDIA GeForce RTX 4090", "NVIDIA GeForce RTX 3090 Ti", "NVIDIA RTX 6000 Ada Generation", "NVIDIA RTX A6000",
                     "NVIDIA A100-SXM4-80GB", "NVIDIA L40S", "NVIDIA L4", "NVIDIA GeForce RTX 4060 Laptop GPU"] {
            expect(StrataFamily.isAdaOrAmpere(name), "\(name) is Ada or Ampere")
        }
        for name in ["NVIDIA GeForce RTX 5090", "NVIDIA RTX PRO 6000 Blackwell Workstation Edition", "NVIDIA GB10", "NVIDIA B200",
                     "NVIDIA RTX PRO 4500 Blackwell", "NVIDIA GeForce RTX 2080 Ti", "Apple M4 Max", ""] {
            expect(!StrataFamily.isAdaOrAmpere(name), "\(name) isn't Ada or Ampere")
        }
        func metrics(_ gpu: String) -> [String: Any] {
            ["hardware": ["gpus": [["index": 0, "mem_used": 1.0, "mem_total": 2.0]] as [[String: Any]]] as [String: Any],
             "hardware_static": ["gpus": [["index": 0, "name": gpu]] as [[String: Any]]] as [String: Any]]
        }
        let ada = metrics("NVIDIA GeForce RTX 4090"), blackwell = metrics("NVIDIA GeForce RTX 5090")
        expect(StrataFamily.claims(.adamant, ada, vouched: false), "Adamant takes an Ada server")
        expect(!StrataFamily.claims(.basalt, ada, vouched: true), "Basalt leaves an Ada server, even from a basalt folder")
        expect(!StrataFamily.claims(.adamant, blackwell, vouched: false), "Adamant leaves a Blackwell server")
        expect(StrataFamily.claims(.basalt, blackwell, vouched: false), "Basalt takes a Blackwell server")
        expect(StrataFamily.claims(.adamant, blackwell, vouched: true), "a server from an adamant folder is Adamant's")
        expect(StrataFamily.claims(.basalt, nil, vouched: false) && !StrataFamily.claims(.adamant, nil, vouched: false),
               "no figures: Basalt's, as before")
        expect(StrataFamily.isServer(["python3", "-m", "serve.server", "--engine-bin", "/home/j/adamant/bin/basalt"], named: "adamant"),
               "Adamant's server from its folder")

        // Its figures: Basalt's, plus the peer GPU tier and the pack's quant (INFO words in /metrics' engine).
        var peer = metrics("NVIDIA GeForce RTX 4090")
        peer["engine"] = ["model": "models/Qwen3.8-FN-GSQ-RCO-IQ3_S.basalt", "max_context": 8192, "expert_slots": 12000,
                          "expert_slots_primary": 9000, "quant": "GSQ-RCO-IQ3_S", "kv": "int8"] as [String: Any]
        peer["live"] = ["state": "idle", "slots": ["total": 1, "active": 0, "queue_depth": 0] as [String: Any]] as [String: Any]
        let reading = StrataFamily.parse(metrics: peer, health: ["status": "ok", "service": "basalt"])
        equal(reading.model, "Qwen3.8-FN-GSQ-RCO-IQ3_S", "model")
        let figures = Dictionary(uniqueKeysWithValues: reading.extras.figures.map { ($0.id, $0.value) })
        equal(figures["Experts on Peer GPU"], "3000", "peer tier")
        equal(figures["Quant"], "GSQ-RCO-IQ3_S", "quant")
        equal(EngineKind.adamant.defaultPort, 8080, "default port")
    }

    static func addresses() {
        equal(FleetStore.url(for: "studio.local")?.absoluteString, "http://studio.local:7733/status", "default port")
        equal(FleetStore.url(for: "studio.local:9000")?.absoluteString, "http://studio.local:9000/status", "given port")
        equal(FleetStore.url(for: "[::1]:9000")?.absoluteString, "http://[::1]:9000/status", "IPv6 with a port")
        equal(FleetStore.url(for: "::1")?.absoluteString, "http://[::1]:7733/status", "bare IPv6")
        expect(FleetStore.url(for: "studio.local:port") == nil, "bad port")
        expect(FleetStore.url(for: "two words") == nil, "not a host")

        // This machine's own address isn't another machine.
        let mine = ["192.168.1.20", "fe80::1c2b:3a4d", "10.0.0.7"]
        for host in ["127.0.0.1", "127.0.1.1", "localhost", "LOCALHOST.", "::1", "[::1]", "0.0.0.0", "::ffff:192.168.1.20",
                     "192.168.1.20", "10.0.0.7", "FE80::1C2B:3A4D", "fedora", "fedora.local", "Fedora.lan", "fedora.lan.local"] {
            expect(FleetStore.isThisMachine(host, addresses: mine, hostName: "fedora.lan"), "\(host) is this machine")
        }
        for host in ["192.168.1.21", "studio.local", "studio", "fedora2.local", "10.0.0.70", "::2"] {
            expect(!FleetStore.isThisMachine(host, addresses: mine, hostName: "fedora.lan"), "\(host) is another machine")
        }
        expect(FleetStore.isThisMachine("js-macbook.local", addresses: [], hostName: "Js-MacBook.local"), "Mac .local name")
        expect(FleetStore.isThisMachine("js-macbook", addresses: [], hostName: "Js-MacBook.local"), "Mac short name")
        expect(!FleetStore.isThisMachine("anything", addresses: [], hostName: ""), "no host name")

        var snapshot = ServerSnapshot(id: "kapitsa:instance-1:8080", engine: "Kapitsa", model: "m", port: 8080, status: .online)
        equal(snapshot.placeKey, "kapitsa:8080", "place key leaves the instance out")
        snapshot.cardKey = "qwen"
        equal(snapshot.placeKey, "kapitsa:8080:qwen", "place key with a model")
        equal(snapshot.apiURL, "http://127.0.0.1:8080/v1", "API URL")
        snapshot.host = "fe80::1"
        equal(snapshot.apiURL, "http://[fe80::1]:8080/v1", "IPv6 API URL")
    }

    @MainActor static func averages() {
        let time = Date(timeIntervalSince1970: 3_000_000)
        let samples = [
            EngineMonitor.Sample(id: time, gpuPercent: 50, gpuMemoryGB: nil, memoryPercent: 40, throughput: ["a": 30]),
            EngineMonitor.Sample(id: time.addingTimeInterval(2), gpuPercent: nil, gpuMemoryGB: 10, memoryPercent: 60, throughput: ["a": 10, "b": 20]),
        ]
        let average = EngineMonitor.average(samples, at: time)
        equal(average.gpuPercent, 50, "GPU averaged over the samples that have it")
        equal(average.gpuMemoryGB, 10, "GPU memory likewise")
        equal(average.memoryPercent, 50, "memory mean")
        equal(average.throughput["a"], 20, "throughput mean")
        equal(average.throughput["b"], 10, "a server absent from a sample counts as zero there")
    }

    static func omlxTimings() {
        let answer = #"""
        {"range": "today", "start": "2026-11-16T00:00:00+09:00", "enabled": true, "available": true,
         "models": [{"model_id": "Qwen3.8-Flash-Next-oQ6e-mtp", "requests": 10, "prompt_tokens": 50000,
                     "completion_tokens": 2000, "cached_tokens": 45000, "prefill_seconds": 4.0,
                     "generation_seconds": 40.0, "request_seconds": 46.0, "timed_requests": 10}]}
        """#
        let json = try! JSONSerialization.jsonObject(with: Data(answer.utf8)) as! [String: Any]
        guard let before = OMLX.served(from: json) else { return expect(false, "usage history read") }
        equal(before.day, "2026-11-16T00:00:00+09:00", "day")
        equal(before.models["Qwen3.8-Flash-Next-oQ6e-mtp"]?.generationSeconds, 40, "generation seconds")
        var after = before
        after.models["Qwen3.8-Flash-Next-oQ6e-mtp"] = OMLX.ServedModel(requests: 11, prompt: 60000, cached: 54000, output: 2500,
                                                                       prefillSeconds: 6.0, generationSeconds: 50.0)
        after.models["other"] = OMLX.ServedModel(requests: 1, prompt: 100, cached: 0, output: 10, prefillSeconds: 0, generationSeconds: 0.5)
        let rows = OMLX.timedRows(from: before, to: after, server: "mac:8000", engine: "oMLX")
        equal(rows.count, 2, "a row per model that served")
        let row = rows.first { $0.model == "Qwen3.8-Flash-Next-oQ6e-mtp" }
        equal(row?.requests, 1, "requests since")
        equal(row?.output, 500, "tokens written since")
        equal(row?.writeSpeed, 50, "500 tokens in 10 s")
        equal(row?.readSpeed, 500, "1,000 uncached tokens in 2 s")
        equal(row?.firstToken, 2, "first token after reading the prompt")
        equal(rows.first { $0.model == "other" }?.prefillMs, nil, "no prefill time when none was spent")
        var off = json
        off["enabled"] = false
        expect(OMLX.served(from: off) == nil, "history turned off reads as none")
    }

    /// oMLX 0.8's Prefill Accelerator: the helper named on a prompt being read, and a model's helper status.
    static func omlxPrefillHelper() {
        func json(_ text: String) -> [String: Any] { try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any] }
        let activity = OMLX.activity(from: json(#"""
        {"active_models": {"total_active_requests": 1, "total_waiting_requests": 0, "model_memory_used": 1, "model_memory_max": 2,
         "models": [{"id": "Qwen3.8-27B-oQ4e", "active_requests": 1, "waiting_requests": 0, "actual_size": 1,
                     "generating": [], "prefilling": [{"request_id": "r1", "processed": 4096, "total": 32104,
                     "speed": 2079.4, "detail": "via gpu-box", "phase": "prefill"}]},
                    {"id": "MiMo", "active_requests": 0, "waiting_requests": 0, "actual_size": 1, "generating": [],
                     "prefilling": [{"request_id": "r2", "processed": 1, "total": 9, "speed": 3, "detail": "cluster prefill"}]}]}}
        """#))
        equal(activity?.models["Qwen3.8-27B-oQ4e"]?.helper, "gpu-box", "helper named on the prompt being read")
        equal(activity?.models["MiMo"]?.helper, nil, "another detail is no helper")

        let ready = OMLX.prefillHelper(from: json(#"""
        {"state": "working", "name": "gpu-box", "link": "ethernet", "node_id": "abcdef0123", "held": 58, "layers": 56,
         "device": "NVIDIA RTX A6000", "memory": 51539607552, "on_battery": false,
         "last_prompt": {"tokens": 32104, "seconds": 15.4, "at": 1763584000.5}, "out_of_memory": false, "since": 1763583000}
        """#))
        equal(ready?.name, "gpu-box", "helper name")
        equal(ready?.held, 58, "layers held")
        equal(ready?.used, 56, "layers the next prompt uses")
        equal(ready?.linkName, "Ethernet", "link")
        equal(ready?.isUp, true, "working is up")
        equal(ready?.line, "Prefill helper gpu-box: reading a prompt · NVIDIA RTX A6000 · Ethernet · 56 of 58 layers", "card line")
        equal(ready?.lastLine, "Last prompt with it 32,104 tok in 15.4 s (2085 tok/s)", "last prompt line")
        var reading = ready!
        reading.reading = true
        equal(reading.line, "Prefill offloaded to gpu-box · NVIDIA RTX A6000 · Ethernet · 56 of 58 layers", "line while reading")

        let offline = OMLX.prefillHelper(from: json(#"{"state": "offline", "node_id": "abcdef0123", "reason": "no route to host"}"#))
        equal(offline?.name, "abcdef01", "an unnamed helper goes by its node")
        equal(offline?.isUp, false, "offline isn't up")
        equal(offline?.reason, "no route to host", "why")
        expect(OMLX.prefillHelper(from: json(#"{"state": "unloaded"}"#)) == nil, "a model without a helper has none")
        expect(OMLX.prefillHelper(from: json(#"{"state": "off"}"#)) == nil, "a helper turned off is none")

        // The helper travels with a card's extras in the status report.
        var extras = EngineExtras()
        extras.prefillHelper = reading
        let coded = try! JSONDecoder().decode(EngineExtras.self, from: JSONEncoder().encode(extras))
        equal(coded.prefillHelper, reading, "helper survives the status report")
    }

    /// Round trip, jitter and reaction time from the calls Tokenmeter makes anyway, and card rates from counters.
    static func networkTimings() {
        let timings = NetworkTimings()
        let now = Date(timeIntervalSince1970: 1_000_000)
        let peer = URL(string: "http://192.168.1.242:7733/status")!
        let engine = URL(string: "http://192.168.1.242:8000/api/status")!
        for (index, ms) in [0.8, 0.6, 1.4, 0.9, 0.7].enumerated() { timings.note(peer, seconds: ms / 1000, at: now.addingTimeInterval(Double(index))) }
        for (index, ms) in [180.0, 190.0, 175.0].enumerated() { timings.note(engine, seconds: ms / 1000, at: now.addingTimeInterval(Double(index))) }
        let link = timings.links(now: now.addingTimeInterval(5)).first
        equal(link?.host, "192.168.1.242", "a link per machine called")
        equal(link?.roundTripMs, 0.6, "round trip is the fastest call")
        equal(link?.calls, 8, "calls to every port of the machine count")
        expect((link?.jitterMs ?? 0) > 100, "jitter counts the slow engine calls too")
        equal(timings.reactionMs(host: "192.168.1.242", port: 8000, now: now.addingTimeInterval(5)).map { ($0 * 10).rounded() / 10 }, 179.4,
              "reaction is the typical call less the round trip")
        equal(timings.reactionMs(host: "192.168.1.242", port: 7733, now: now.addingTimeInterval(5)).map { ($0 * 100).rounded() / 100 }, 0.2,
              "the peer itself answers at once")
        expect(timings.links(now: now.addingTimeInterval(120)).isEmpty, "a minute later nothing is left")
        timings.note(URL(string: "http://127.0.0.1:8080/slots")!, seconds: 0.004, at: now)
        expect(timings.links(now: now).allSatisfy { $0.host != "127.0.0.1" }, "this machine is no link")
        equal(timings.roundTripMs(to: "localhost"), 0, "no network to this machine")

        let before = ["enp5s0": NetworkCards.Counters(received: 1_000, sent: 5_000, speedMbps: 5000, wireless: false),
                      "wlp6s0": NetworkCards.Counters(received: 10, sent: 10, speedMbps: nil, wireless: true)]
        let after = ["enp5s0": NetworkCards.Counters(received: 3_000, sent: 429_005_000, speedMbps: 5000, wireless: false),
                     "wlp6s0": NetworkCards.Counters(received: 5, sent: 20, speedMbps: nil, wireless: true)]
        let cards = NetworkCards.rates(from: before, to: after, seconds: 2)
        equal(cards.map(\.name), ["enp5s0"], "a card whose counters went back is left out")
        equal(cards.first?.sentPerSecond, 214_500_000, "bytes a second sent")
        equal(cards.first?.linkName, "5 GbE", "link speed")
        equal(NetworkWords.rate(214_500_000), "214 MB/s", "rate words")
        equal(NetworkWords.milliseconds(0.62), "0.6 ms", "round trip words")
        equal(FleetStore.hostOnly("studio.local:7733"), "studio.local", "host of an address")
        equal(FleetStore.hostOnly("[fe80::1]:7733"), "fe80::1", "host of an IPv6 address")
    }

    static func monitorTotals() {
        let totals = MonitorTotals([
            .init(online: true, throughput: 110.9, tokensGenerated: 100, promptTokens: 1000, activeRequests: 3, deferredRequests: 1, slots: 2),
            .init(online: false, throughput: nil, tokensGenerated: 5, promptTokens: nil, activeRequests: nil, deferredRequests: nil, slots: 4),
        ])
        equal(totals.servers, 2, "every card counted")
        equal(totals.online, 1, "online ones")
        equal(totals.throughput, 110.9, "throughput added up")
        equal(totals.tokensGenerated, 105, "tokens added up")
        equal(totals.slots.busy, 2, "busy slots capped at the slots")
        equal(totals.slots.total, 2, "an offline server's slots left out")
    }

    static func requestServers() {
        var a = LoggedRequest(server: "localhost:8000", engine: "oMLX", model: "m1", requests: 3, prompt: 10, cached: 0, output: 5)
        a.decodeMs = 1000
        let b = LoggedRequest(server: "192.168.1.242:8000", engine: "oMLX", model: "m2", requests: 1, prompt: 10, cached: 0, output: 5)
        let choices = RequestServers.choices([a, b])
        equal(choices.map(\.id), ["localhost:8000", "192.168.1.242:8000"], "busiest server first")
        equal(choices.first?.name, "oMLX · this computer :8000", "this computer named")
        let activity = ["2026-11-16": ["omlx:x:8000": ServerActivity(engine: "oMLX", model: "m2", port: 8000, up: 60, busy: 5),
                                       "omlx:y:8000": ServerActivity(engine: "oMLX", model: "m1", port: 8000, up: 60, busy: 5)]]
        let one = RequestServers.only("192.168.1.242:8000", rows: [a, b], activity: activity)
        equal(one.rows.map(\.model), ["m2"], "only that server's rows")
        equal(one.activity["2026-11-16"]?.keys.sorted(), ["omlx:x:8000"], "only its models' activity")

        // Idle servers tie at no busy time; they keep name order however the dictionary comes back.
        var idle: [String: ServerActivity] = [:]
        for name in ["zeta", "Alpha", "mid", "beta", "omega", "kappa"] {
            idle["omlx:\(name):8000"] = ServerActivity(engine: "oMLX", model: name, port: 8000, up: 600, busy: 0)
        }
        idle["omlx:busy:8000"] = ServerActivity(engine: "oMLX", model: "busy", port: 8000, up: 600, busy: 30)
        let want = ["busy", "Alpha", "beta", "kappa", "mid", "omega", "zeta"]
        for _ in 0..<20 {
            let shuffled = Dictionary(uniqueKeysWithValues: idle.shuffled())
            let order = RequestAnalysis(rows: [], activity: ["2026-11-16": shuffled], since: nil).servers.map(\.activity.model)
            if order != want { return equal(order, want, "busiest first, then idle servers by name") }
        }
        checks += 1
    }

    static func cloudMatch() {
        func model(_ id: String, _ input: Double = 1, hf: String? = nil) -> CloudModel {
            CloudModel(id: id, name: id, input: input, cachedInput: nil, output: input, huggingFaceID: hf)
        }
        let models = [
            model("qwen/qwen3.8-flash-next"), model("qwen/qwen3.8-flash"), model("qwen/qwen3.8-flash-next:free", 0),
            model("qwen/qwen3.6-27b"), model("qwen/qwen3.6-35b"),
            model("qwen/qwen3-30b-a3b", hf: "Qwen/Qwen3-30B-A3B"), model("meta-llama/llama-3.3-70b-instruct"),
        ]
        func found(_ local: String) -> String? { CloudPrices.match(for: local, in: models)?.model.id }
        func closest(_ local: String) -> Bool? { CloudPrices.match(for: local, in: models)?.closest }

        equal(found("mlx-community/Qwen3-30B-A3B-4bit"), "qwen/qwen3-30b-a3b", "quant suffix dropped")
        equal(closest("mlx-community/Qwen3-30B-A3B-4bit"), false, "an exact match is not marked closest")
        equal(found("Llama-3.3-70B-Instruct-Q4_K_M.gguf"), "meta-llama/llama-3.3-70b-instruct", "loose match")
        equal(found("qwen3.6-27b-oQ4e-MTP"), "qwen/qwen3.6-27b", "trailing build tags dropped")
        equal(closest("qwen3.6-27b-oQ4e-MTP"), true, "a dropped tag is marked closest")
        equal(found("Swift1.5-Qwen3.8-Flash-Next-oQ8e-fp16-mtp"), "qwen/qwen3.8-flash-next",
              "a fine-tune's leading tag and build tags in the middle are skipped, the longest name wins")
        equal(closest("Swift1.5-Qwen3.8-Flash-Next-oQ8e-fp16-mtp"), true, "a fine-tune is marked closest")
        equal(found("MyTune-Qwen3.6-27B-v2"), "qwen/qwen3.6-27b", "a leading tag before a sized name")
        equal(found("qwen3.6-120b-oQ4e"), nil, "never a different size of the model")
        equal(found("Swift1.5-Qwen3.8-oQ8e"), nil, "a name part alone matches nothing")
        equal(found("totally-unknown-model"), nil, "no match")
    }

    @MainActor static func ledger() {
        let ledger = RequestLedger.shared
        let now = Date()
        // Nobody said who asked: all unidentified.
        let none = ledger.split(tokens: 100, server: "test-a:1", at: now)
        equal(none.count, 1, "one share")
        equal(none.first?.client, DayUsage.unidentified, "unidentified")

        // Two notes wait for a server; the engine then records a batch that covers both and a little more.
        ledger.note(RequestNote(server: "test-b:1", model: "m", client: "Claude Code", prompt: 80, cached: 0, output: 20,
                                ttftMs: 100, durationMs: 1100, at: now))
        ledger.note(RequestNote(server: "test-b:1", model: "m", client: "curl", prompt: 0, cached: 0, output: 0,
                                ttftMs: nil, durationMs: nil, at: now))
        let shares = Dictionary(ledger.split(tokens: 160, server: "test-b:1", at: now).map { ($0.client, $0.tokens) }, uniquingKeysWith: +)
        equal(shares["Claude Code"], 100, "a note with counts takes its tokens")
        equal(shares["curl"], 60, "a note without counts takes the rest")
        expect(shares[DayUsage.unidentified] == nil, "nothing left over")
        equal(ledger.split(tokens: 10, server: "test-b:1", at: now).first?.client, DayUsage.unidentified, "notes are used once")

        let note = RequestNote(server: "s", model: "m", client: "c", prompt: 10, cached: 0, output: 50, ttftMs: 500, durationMs: 1500, at: now)
        equal(note.outputSpeed, 50, "speed after the first token")
    }
}
