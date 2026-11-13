import Foundation

/// NInfer's `ninfer-serve` (github.com/Neroued/ninfer): native C++/CUDA inference on RTX 5090 and DGX Spark,
/// serving OpenAI- and Anthropic-style APIs. It runs on Linux with an NVIDIA GPU, so on a Mac it is only added by
/// the address of the machine running it. Default port 8080, the same as llama.cpp's (and Kapitsa's on a Mac);
/// NInfer sits before llama.cpp and claims a port only once its `/metrics` names its series `ninfer_`.
///
/// - `GET /health` (never needs the key): `{"status":"ok"}`, or 503 `{"status":"unavailable"}` after an
///   engine-wide failure.
/// - `GET /metrics` (the API key when one is set): Prometheus counters and gauges for requests running, waiting,
///   paused and prefilling, prompt, cached and generated tokens, speculative decoding, preemptions and restores,
///   the KV/State context pools, GPU allocations and free memory, expert and media caches, and histograms for time
///   to first token, request duration and queue wait. Counters start after warmup and reset on restart.
/// - `GET /v1/models`: the public model id and `max_model_len`.
/// - `GET /monitor/info` (the key too): the model's architecture and KV type, the estimated token capacity of the
///   context pool, and each rank's GPU.
@MainActor
final class NinferEngine: HTTPEngine {
    init() {
        super.init(kind: .ninfer)
        // Live speed comes from the token counters between polls, which HTTPEngine does by default.
    }

    override var keyHint: String { "Add the server's key (--api-key, or server.api_key in its config) to this engine." }

    nonisolated override func localCandidates() -> [LocalCandidate] {
        #if os(Linux)
        // Each running ninfer-serve, on the ports it listens on, with the key from its command line or config.
        var found: [LocalCandidate] = []
        let listeners = SystemProcess.listeners()
        for pid in SystemProcess.pids(named: "ninfer-serve") {
            let key = Self.apiKey(ofProcess: pid)
            for (port, owner) in listeners where owner == pid {
                found.append(LocalCandidate(port: port, apiKey: key, vouched: true))
            }
        }
        return found.sorted { $0.port < $1.port } + [LocalCandidate(port: 8080)]
        #else
        // NInfer needs CUDA: there is none on a Mac to find.
        return []
        #endif
    }

    nonisolated override func read(_ target: EngineTarget) async -> EngineReading {
        var reading = EngineReading()
        guard let health = await EngineHTTP.get(target, "/health") else { return reading }
        reading.reachable = true
        // NInfer's health is exactly {"status": "ok"} or {"status": "unavailable"}.
        guard let status = health.json?["status"] as? String, status == "ok" || status == "unavailable" else { return reading }
        let timeout: TimeInterval = target.isLocal ? 2 : 4
        async let metricsResponse = EngineHTTP.get(target, "/metrics", timeout: timeout)
        async let modelsResponse = EngineHTTP.get(target, "/v1/models")
        async let infoResponse = EngineHTTP.get(target, "/monitor/info", timeout: timeout)
        guard let metrics = await metricsResponse else { return reading }
        if metrics.denied {
            reading.denied = true
            return reading
        }
        let models = await modelsResponse
        let info = await infoResponse
        return Self.parse(metrics: metrics.ok ? metrics.text : "", models: models?.ok == true ? models?.json : nil,
                          info: info?.ok == true ? info?.json : nil, healthy: health.ok)
    }

    // MARK: Reading the answers

    /// Everything one poll learns, from `/metrics`, `/v1/models` and `/monitor/info`. Separate from the HTTP so
    /// the tests can feed it sample answers.
    nonisolated static func parse(metrics text: String, models: [String: Any]?, info: [String: Any]?, healthy: Bool) -> EngineReading {
        var reading = EngineReading()
        reading.reachable = true
        let metrics = PrometheusText(text)
        let firstModel = (models?["data"] as? [[String: Any]])?.first
        guard metrics.has(prefix: "ninfer_") || firstModel?["owned_by"] as? String == "ninfer" else { return reading }
        reading.identified = true
        reading.detailed = metrics.has(prefix: "ninfer_")
        if !healthy || metrics.sum("ninfer_engine_ready") == 0 {
            reading.warning = "NInfer's engine stopped accepting work after a failure; restart ninfer-serve."
        }

        let infoModel = info?["model"] as? [String: Any]
        reading.model = firstModel?["id"] as? String ?? infoModel?["id"] as? String ?? metrics.label("model_name", of: "ninfer_model_info")
        reading.usableContext = metrics.sum("ninfer_max_context_tokens").map { Int($0) }
            ?? JSONValue.int(firstModel?["max_model_len"]) ?? JSONValue.int(infoModel?["max_context"])
        reading.slots = metrics.sum("ninfer_max_concurrency").map { Int($0) } ?? JSONValue.int(infoModel?["max_concurrency"])
        if let start = metrics.sum("ninfer_server_start_time_seconds") ?? JSONValue.double(info?["start_time_seconds"]), start > 0 {
            reading.startedAt = Date(timeIntervalSince1970: start)
        }

        func int(_ name: String) -> Int? { metrics.sum(name).map { Int($0) } }
        func value(_ name: String, _ label: String, _ wanted: String) -> Double? { metrics.byLabel(label, of: name)[wanted] }

        // Requests now, and totals since the server started.
        reading.active = int("ninfer_requests_running")
        reading.waiting = int("ninfer_requests_waiting")
        let outcomes = metrics.byLabel("outcome", of: "ninfer_requests_total")
        if !outcomes.isEmpty {
            // Every request that ran, however it ended; rejected ones never started.
            reading.requests = Int(outcomes.filter { $0.key != "rejected" }.values.reduce(0, +))
            reading.extras.finishReasons = outcomes.mapValues { Int($0) }.filter { $0.value > 0 }
        }
        reading.promptTokens = int("ninfer_prompt_tokens_total")
        reading.cachedTokens = int("ninfer_prompt_tokens_cached_total")
        reading.completionTokens = int("ninfer_generation_tokens_total")
        if let prompt = reading.promptTokens, prompt > 0, let cached = reading.cachedTokens {
            reading.cacheHitRate = Double(cached) / Double(prompt)
        }

        // Speculative decoding: MTP or DFlash, how many tokens each verification step yields, and how many
        // drafted tokens the model kept.
        if let backend = metrics.label("speculative_backend", of: "ninfer_model_info"), backend != "none" {
            reading.drafter = ["mtp": "MTP", "dflash": "DFlash", "dflash2": "DFlash2"][backend] ?? backend
            if let rounds = metrics.sum("ninfer_spec_decode_rounds_total"), rounds > 0 {
                reading.draftYield = 1 + (metrics.sum("ninfer_spec_decode_accepted_tokens_total") ?? 0) / rounds
            }
            if let drafted = metrics.sum("ninfer_spec_decode_draft_tokens_total"), drafted > 0 {
                reading.extras.draftAcceptance = min(1, (metrics.sum("ninfer_spec_decode_accepted_tokens_total") ?? 0) / drafted)
            }
        }

        // Latency: time to first token, the wait in the queue, and the engine's own prefill and decode clocks.
        reading.extras.firstToken = metrics.quantile(0.5, of: "ninfer_time_to_first_token_seconds")
        reading.extras.firstTokenSlow = metrics.quantile(0.95, of: "ninfer_time_to_first_token_seconds")
        if let waits = metrics.sum("ninfer_request_queue_seconds_count"), waits > 0,
           let waited = metrics.sum("ninfer_request_queue_seconds_sum") {
            reading.extras.queueWait = waited / waits
        }
        reading.firstTokenSecondsTotal = metrics.sum("ninfer_time_to_first_token_seconds_sum")
        reading.promptSeconds = value("ninfer_execution_elapsed_seconds_total", "kind", "prefill")
        reading.decodeSeconds = value("ninfer_execution_elapsed_seconds_total", "kind", "decode")
        reading.extras.preemptions = int("ninfer_preemptions_total")
        if let rounds = metrics.sum("ninfer_decode_rounds_total"), rounds > 0,
           let rows = metrics.sum("ninfer_decode_row_rounds_total") {
            reading.extras.batchSize = rows / rounds
            reading.extras.batchUnit = "req/step"
        }

        // Memory: what NInfer allocated on its GPUs against its startup budget, and how full the KV/State pool is.
        let allocations = metrics.samples.filter { $0.name == "ninfer_memory_allocation_bytes" }
        if !allocations.isEmpty {
            reading.memoryUsedGB = allocations.filter { $0.labels["location"] == "device" }.map(\.value).reduce(0, +) / 1_073_741_824
        }
        if let budget = metrics.sum("ninfer_memory_budget_bytes"), budget > 0 { reading.memoryBudgetGB = budget / 1_073_741_824 }
        let device = pool(metrics, domain: "device")
        if device.capacity > 0 { reading.contextUsedFraction = device.occupied / device.capacity }

        reading.extras.figures = figures(metrics, info: info, device: device)
        return reading
    }

    /// One domain's context pool, all ranks together: its size, what is taken, and what of it holds reusable cache.
    private nonisolated static func pool(_ metrics: PrometheusText, domain: String) -> (capacity: Double, occupied: Double, cached: Double?) {
        var kinds: [String: Double] = [:]
        for sample in metrics.samples where sample.name == "ninfer_context_pool_bytes" && sample.labels["domain"] == domain {
            if let kind = sample.labels["kind"] { kinds[kind, default: 0] += sample.value }
        }
        var cached: Double?
        for sample in metrics.samples where sample.name == "ninfer_context_pool_live_bytes" && sample.labels["domain"] == domain
            && sample.labels["kind"] == "cached" {
            cached = (cached ?? 0) + sample.value
        }
        let capacity = kinds["capacity"] ?? 0
        return (capacity, max(0, capacity - (kinds["assigned_free"] ?? 0) - (kinds["unassigned_free"] ?? 0)), cached)
    }

    /// The rest of what NInfer reports, as named figures on its card.
    private nonisolated static func figures(_ metrics: PrometheusText, info: [String: Any]?,
                                            device: (capacity: Double, occupied: Double, cached: Double?)) -> [EngineFigure] {
        var figures: [EngineFigure] = []
        func add(_ id: String, _ value: String, _ unit: String? = nil, help: String) {
            figures.append(EngineFigure(id: id, value: value, unit: unit, help: help))
        }
        func sum(_ name: String) -> Double? { metrics.sum(name) }
        func byKind(_ name: String, _ label: String = "kind") -> [String: Double] { metrics.byLabel(label, of: name) }

        // What the engine is doing now, beyond running and waiting.
        if let prefilling = sum("ninfer_requests_prefilling") {
            add("Prefilling", "\(Int(prefilling))", help: "Requests reading their prompt now.")
        }
        if let paused = sum("ninfer_requests_paused") {
            add("Paused", "\(Int(paused))", help: "Requests paused to free context memory, waiting to be restored.")
        }
        if let replaying = sum("ninfer_requests_replaying"), replaying > 0 {
            add("Replaying", "\(Int(replaying))", help: "Requests rebuilding their history after a pause.")
        }

        // The context pool: the KV cache and model state shared by every request.
        if device.capacity > 0 {
            add("Context Pool", "\(gib(device.occupied)) / \(gib(device.capacity))", "GiB",
                help: "GPU memory NInfer set aside for KV cache and model state, and how much of it is taken now.")
            if let cached = device.cached {
                add("Prefix Cache", gib(cached), "GiB", help: "Of the context pool, the part holding finished conversations kept for reuse.")
            }
        }
        let host = pool(metrics, domain: "host")
        if host.capacity > 0 {
            add("Host Cache", "\(gib(host.occupied)) / \(gib(host.capacity))", "GiB",
                help: "Pinned system memory holding context moved off the GPU for later reuse.")
        }
        if let capacity = JSONValue.int((info?["model"] as? [String: Any])?["context_token_capacity_estimate"]), capacity > 0 {
            add("Pool Capacity", tokens(capacity), "tok", help: "About how many tokens of context fit in the pool, all requests together.")
        }
        let checkpoints = byKind("ninfer_prefix_checkpoints", "role").values.reduce(0, +)
        if metrics.has(prefix: "ninfer_prefix_checkpoints") {
            add("Checkpoints", "\(Int(checkpoints))", help: "Saved prompt prefixes a new request can continue from instead of reading again.")
        }

        // Recovery after memory pressure.
        if let replayed = sum("ninfer_replayed_tokens_total"), replayed > 0 {
            add("Replayed", tokens(Int(replayed)), "tok", help: "History tokens computed again to restore paused requests.")
        }
        let restores = ["ninfer_snapshot_restores_total", "ninfer_direct_restores_total", "ninfer_replay_restores_total"]
            .compactMap(sum).reduce(0, +)
        if restores > 0 { add("Restores", "\(Int(restores))", help: "Paused requests brought back, from a snapshot, directly or by replaying.") }

        // Speculative decoding details.
        if let window = sum("ninfer_spec_decode_draft_window"), window > 0 {
            add("Draft Window", "\(Int(window))", "tok", help: "Tokens the drafter proposes per step.")
        }
        if let fallback = sum("ninfer_spec_decode_fallback_steps_total"), fallback > 0 {
            add("Draft Fallbacks", "\(Int(fallback))", help: "Decode steps that ran without a draft.")
        }

        // Timing.
        if let duration = metrics.quantile(0.5, of: "ninfer_request_duration_seconds") {
            add("Request Time", duration < 1 ? String(format: "%.0f", duration * 1000) : String(format: "%.1f", duration),
                duration < 1 ? "ms" : "s", help: "How long a typical request takes from arrival to its last token (the median).")
        }
        let decodeUnits = byKind("ninfer_execution_units_total")["decode"] ?? 0
        if decodeUnits > 0, let seconds = byKind("ninfer_execution_elapsed_seconds_total")["decode"] {
            add("Decode Step", String(format: "%.1f", seconds / decodeUnits * 1000), "ms", help: "Average time of one decode step across the GPUs.")
        }

        // GPU and system memory.
        if let free = sum("ninfer_cuda_memory_free_bytes") {
            add("GPU Free", gib(free), "GiB", help: "GPU memory not in use by anything, as CUDA reports it.")
        }
        if let available = sum("ninfer_system_memory_available_bytes") {
            add("RAM Free", gib(available), "GiB", help: "System memory available on the machine (MemAvailable).")
        }
        let experts = byKind("ninfer_expert_cache_bytes")
        if let capacity = experts["capacity"], capacity > 0 {
            add("Expert Cache", "\(gib(experts["used"] ?? 0)) / \(gib(capacity))", "GiB",
                help: "GPU cache for MoE experts offloaded to system memory.")
        }
        if let hits = sum("ninfer_media_hits_total"), let misses = sum("ninfer_media_misses_total"), hits + misses > 0 {
            add("Media Cache", String(format: "%.0f%%", hits / (hits + misses) * 100),
                help: "Images and videos served from the media cache instead of being prepared again.")
        }

        // Other work and failures.
        if let scored = sum("ninfer_scored_tokens_total"), scored > 0 {
            add("Scored", tokens(Int(scored)), "tok", help: "Tokens scored for perplexity, apart from generation.")
        }
        let constrained = byKind("ninfer_constraint_requests_total", "outcome").values.reduce(0, +)
        if constrained > 0 { add("Constrained", "\(Int(constrained))", help: "Requests with structured output (JSON or a schema).") }
        if let failures = sum("ninfer_response_failures_total"), failures > 0 {
            add("Response Failures", "\(Int(failures))", help: "Replies that failed to render, store or send after generating.")
        }

        // The model and the hardware it runs on.
        if let model = info?["model"] as? [String: Any] {
            if let architecture = model["architecture"] as? String, !architecture.isEmpty {
                add("Architecture", architecture, help: "The model's architecture.")
            }
            if let kv = model["kv_cache"] as? String, !kv.isEmpty { add("KV Type", kv, help: "How the KV cache is stored.") }
        }
        let gpus = ((info?["ranks"] as? [[String: Any]]) ?? []).compactMap { $0["hardware"] as? String }.filter { !$0.isEmpty }
        if let first = gpus.first {
            add("GPUs", gpus.count > 1 ? "\(gpus.count) × \(first)" : first, help: "The GPUs the model runs on, one per rank.")
        }
        return figures
    }

    private nonisolated static func gib(_ bytes: Double) -> String { String(format: "%.1f", bytes / 1_073_741_824) }

    private nonisolated static func tokens(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000) }
        if count >= 10_000 { return String(format: "%.0fK", Double(count) / 1000) }
        return "\(count)"
    }

    // MARK: Finding the key on Linux

    #if os(Linux)
    /// The key a running ninfer-serve was started with: `--api-key`, or `server.api_key` in its `--config` file.
    nonisolated static func apiKey(ofProcess pid: Int32) -> String {
        guard let data = FileManager.default.contents(atPath: "/proc/\(pid)/cmdline") else { return "" }
        let arguments = data.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
        func option(_ name: String) -> String? {
            for (index, argument) in arguments.enumerated() {
                if argument == name, index + 1 < arguments.count { return arguments[index + 1] }
                if argument.hasPrefix(name + "=") { return String(argument.dropFirst(name.count + 1)) }
            }
            return nil
        }
        if let key = option("--api-key") { return key }
        guard var config = option("--config") else { return "" }
        if !config.hasPrefix("/"), let folder = try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/\(pid)/cwd") {
            config = folder + "/" + config
        }
        guard let text = try? String(contentsOfFile: config, encoding: .utf8) else { return "" }
        return apiKey(inConfig: text)
    }
    #endif

    /// `api_key` under `[server]` in a NInfer TOML config, or "".
    nonisolated static func apiKey(inConfig text: String) -> String {
        var section = ""
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                section = line.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
                continue
            }
            guard section == "server", line.hasPrefix("api_key") else { continue }
            let value = line.drop { $0 != "=" }.dropFirst().trimmingCharacters(in: .whitespaces)
            guard let quote = value.first, quote == "\"" || quote == "'" else { return "" }
            return String(value.dropFirst().prefix { $0 != quote })
        }
        return ""
    }
}
