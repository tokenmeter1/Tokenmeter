import Foundation

/// Splash (github.com/incoai/splash), Inco's DFlash speculative-decoding engine for Apple Silicon.
///
/// - `GET /health` (public) answers while the server is up; `GET /ready` (public) is 503 until the engine can serve.
/// - `GET /status` (the API key when the server has one) is the full picture: the model and instance, native
///   request counters, each request the engine holds and its phase, prefill and decode token totals, cache reuse,
///   draft acceptance, Metal memory against the memory governor's limit, the context limit and thermal state.
///
/// Splash reports totals, not live speed, so speed comes from the decode and prefill totals between polls.
/// On this Mac it finds servers from the launcher's port locks (`~/Library/Application Support/Splash/runtime/
/// serve-<port>.lock`, the files the Splash app watches), and also tries Splash's default port 8000.
@MainActor
final class SplashEngine: HTTPEngine {
    init() { super.init(kind: .splash) }

    override var keyHint: String { "Add the server's key (SPLASH_API_KEY, or the Splash app's key) to this engine." }

    nonisolated override func localCandidates() -> [LocalCandidate] {
        #if !os(macOS)
        // Splash runs on Apple silicon only; elsewhere it is watched on the Macs added as engines.
        return []
        #else
        let key = ProcessInfo.processInfo.environment["SPLASH_API_KEY"] ?? ""
        let runtime = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Splash/runtime")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: runtime.path)) ?? []
        let ports = files.compactMap { name -> Int? in
            guard name.hasPrefix("serve-"), name.hasSuffix(".lock") else { return nil }
            return Int(name.dropFirst("serve-".count).dropLast(".lock".count))
        }.sorted()
        // A lock file stays after its server stops; it vouches for the port only while something listens there,
        // which the read finds out.
        var candidates = ports.map { LocalCandidate(port: $0, apiKey: key, vouched: true) }
        if !ports.contains(8000) { candidates.append(LocalCandidate(port: 8000, apiKey: key)) }
        return candidates
        #endif
    }

    nonisolated override func read(_ target: EngineTarget) async -> EngineReading {
        var reading = EngineReading()
        guard let health = await EngineHTTP.get(target, "/health") else { return reading }
        reading.reachable = true
        // Splash's /health is {"status": "ok"}; anything else isn't Splash.
        guard health.ok, health.json?["status"] as? String == "ok" else { return reading }

        guard let response = await EngineHTTP.get(target, "/status", timeout: target.isLocal ? 2 : 4) else { return reading }
        if response.denied {
            reading.denied = true
            return reading
        }
        guard response.ok, let json = response.json, json["instance"] is [String: Any], json["requests"] is [String: Any] else {
            return reading
        }
        reading.identified = true
        reading.detailed = true
        reading.loading = json["ready"] as? Bool == false

        if let instance = json["instance"] as? [String: Any] {
            reading.model = instance["model"] as? String
            reading.startedAt = JSONValue.double(instance["started_at"]).map { Date(timeIntervalSince1970: $0) }
        }
        reading.usableContext = JSONValue.int(JSONValue.at(json, "capabilities.max_context_tokens"))
            ?? JSONValue.int(json["maximum_context_tokens"])

        // Requests: finished ones, and the ones the engine holds now by phase.
        reading.requests = JSONValue.int(JSONValue.at(json, "requests.completed"))
        let held = json["active_requests"] as? [[String: Any]] ?? []
        let queued: Set<String> = ["queued", "waiting_resources", "waiting_prefix"]
        reading.active = held.filter { !queued.contains($0["phase"] as? String ?? "") }.count
        reading.waiting = held.count - (reading.active ?? 0)
        var contextUsed = 0
        for request in held {
            contextUsed = max(contextUsed, (JSONValue.int(request["prompt_processed"]) ?? 0) + (JSONValue.int(request["generated_tokens"]) ?? 0))
        }
        if let limit = reading.usableContext, limit > 0, !held.isEmpty {
            reading.contextUsedFraction = Double(contextUsed) / Double(limit)
        }

        // Tokens: prefill reads only what the cache didn't hold, so the prompt total adds the reused tokens back.
        let metrics = json["metrics"] as? [String: Any]
        let prefilled = JSONValue.int(metrics?["prefill_input_tokens"])
        let reused = JSONValue.int(JSONValue.at(json, "cache.reused_tokens")) ?? 0
        reading.completionTokens = JSONValue.int(metrics?["decode_output_tokens"])
        reading.promptTokens = prefilled.map { $0 + reused }
        reading.cachedTokens = reused
        if let prompt = reading.promptTokens, prompt > 0 { reading.cacheHitRate = Double(reused) / Double(prompt) }
        reading.averageGenerationTPS = JSONValue.double(metrics?["decode_tokens_per_second"])
        if JSONValue.double(metrics?["drafted_tokens"]) ?? 0 > 0 {
            reading.drafter = "DFlash"
            reading.extras.draftAcceptance = JSONValue.double(metrics?["draft_acceptance_rate"]).map { min(1, max(0, $0)) }
        }
        // Time to first token as Splash measures it, its reading and writing clocks, the longest wait in its
        // admission queue, and how its requests ended.
        reading.extras.firstToken = JSONValue.double(JSONValue.at(json, "metrics.ttft_ms.p50")).flatMap { $0 > 0 ? $0 / 1000 : nil }
        reading.extras.firstTokenSlow = JSONValue.double(JSONValue.at(json, "metrics.ttft_ms.p95")).flatMap { $0 > 0 ? $0 / 1000 : nil }
        reading.promptSeconds = JSONValue.double(metrics?["prefill_wall_ms"]).map { $0 / 1000 }
        reading.decodeSeconds = JSONValue.double(metrics?["decode_wall_ms"]).map { $0 / 1000 }
        if let wait = JSONValue.double(JSONValue.at(json, "admission.oldest_wait_ms")), wait > 0 { reading.extras.queueWait = wait / 1000 }
        for (reason, key) in [("completed", "requests.completed"), ("cancelled", "requests.cancelled"), ("failed", "requests.failed")] {
            if let count = JSONValue.int(JSONValue.at(json, key)), count > 0 { reading.extras.finishReasons[reason] = count }
        }
        Self.details(&reading, json: json)
        if let pressure = json["memory_pressure"] as? String, pressure != "normal" { reading.extras.memoryPressure = pressure }
        if let thermal = json["thermal_state"] as? String, thermal != "nominal" { reading.extras.thermalState = thermal }

        if let used = JSONValue.double(JSONValue.at(json, "memory_actual.current_bytes")) { reading.memoryUsedGB = used / 1_073_741_824 }
        if let limit = JSONValue.double(JSONValue.at(json, "memory_governor.limit_bytes")), limit > 0 {
            reading.memoryBudgetGB = limit / 1_073_741_824
        }

        if JSONValue.at(json, "transport.stopped") as? Bool == true {
            reading.warning = "Splash stopped restarting its engine: \(JSONValue.at(json, "transport.error") as? String ?? "see its log")."
        } else if let thermal = json["thermal_state"] as? String, thermal == "serious" || thermal == "critical" {
            reading.warning = "The Mac's thermal state is \(thermal): Splash slows down as it heats."
        } else if json["memory_pressure"] as? String == "critical" {
            reading.warning = "macOS reports critical memory pressure; Splash holds new requests until it lifts."
        }
        return reading
    }

    /// The rest of Splash's /status: draft totals, its prefix cache (hits, cold misses, RAM state and the SSD
    /// tier), the longest decode stall, KV pages in use, peak memory, and failures.
    private nonisolated static func details(_ reading: inout EngineReading, json: [String: Any]) {
        let metrics = json["metrics"] as? [String: Any]
        if let drafted = JSONValue.int(metrics?["drafted_tokens"]), drafted > 0 {
            var speculation = EngineExtras.Speculation()
            speculation.scope = "since start"
            speculation.drafted = drafted
            speculation.accepted = JSONValue.int(metrics?["accepted_draft_tokens"])
            reading.extras.speculation = speculation
        }
        if let cache = json["cache"] as? [String: Any] {
            var detail = EngineExtras.CacheDetail()
            detail.hits = JSONValue.int(cache["hits"])
            detail.misses = JSONValue.int(cache["cold_misses"])
            detail.entries = JSONValue.int(JSONValue.at(json, "state.entries"))
            detail.memoryBytes = JSONValue.double(JSONValue.at(json, "state.bytes"))
            detail.diskBytes = JSONValue.double(JSONValue.at(json, "disk.used_bytes"))
            detail.diskLimitBytes = JSONValue.double(JSONValue.at(json, "disk.limit_bytes")).flatMap { $0 > 0 ? $0 : nil }
            if detail != EngineExtras.CacheDetail() { reading.extras.cache = detail }
        }
        if let stall = JSONValue.double(JSONValue.at(json, "metrics.decode_gap_ms.max")), stall > 0 {
            reading.extras.figures.append(EngineFigure(id: "Longest Stall", value: shortDuration(stall / 1000),
                                                       help: "The longest gap between two decode steps, as Splash measured it."))
        }
        if let active = JSONValue.double(JSONValue.at(json, "kv.pages_active")),
           let allocated = JSONValue.double(JSONValue.at(json, "kv.pages_allocated")), allocated > 0 {
            reading.extras.figures.append(EngineFigure(id: "KV Pages", value: String(format: "%.0f", active / allocated * 100), unit: "%",
                                                       help: "KV cache pages in use by requests, of the pages Splash has allocated."))
        }
        if let peak = JSONValue.double(JSONValue.at(json, "memory_actual.peak_bytes")), peak > 0 {
            reading.extras.figures.append(EngineFigure(id: "Peak Memory", value: String(format: "%.1f", peak / 1_073_741_824), unit: "GB",
                                                       help: "The most memory Splash has held since it started."))
        }
        if let waiting = JSONValue.int(JSONValue.at(json, "admission.waiting_memory")), waiting > 0 {
            reading.extras.figures.append(EngineFigure(id: "Waiting on Memory", value: "\(waiting)",
                                                       help: "Requests Splash holds back until there is memory for them."))
        }
        let failures = (JSONValue.int(metrics?["capacity_failures"]) ?? 0) + (JSONValue.int(metrics?["metal_failures"]) ?? 0)
        if failures > 0 {
            reading.extras.figures.append(EngineFigure(id: "Engine Failures", value: "\(failures)",
                                                       help: "Requests that failed for lack of capacity or a Metal error."))
        }
    }
}
