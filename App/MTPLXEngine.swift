import Foundation

/// MTPLX (github.com/youssofal/mtplx), the multi-token-prediction server for Apple Silicon. Its own dashboard
/// reads one endpoint, and so does this engine:
///
/// - `GET /v1/mtplx/snapshot` (the API key when the server has one): the model and context window, each request in
///   flight with its decode speed and prefill progress, totals since the server started (requests, prompt,
///   completion and cached tokens), MLX's Metal memory, the session cache (RAM and SSD tiers), and the last 32
///   finished requests, each with its speculative-decoding counters (drafts and acceptance by depth), its
///   verify-time breakdown, time to first token, cache hit and restore time, tool calls and caller.
/// - `GET /metrics` (JSON, not Prometheus): the tool-call parser's counters (clean parses, fallbacks, unknown
///   tool names).
///
/// On this Mac it looks where `mtplx` itself looks for a running daemon: the port in the MTPLX app's settings
/// (`~/Library/Application Support/MTPLX/settings.json`, with its API key), 8000, and the ports `mtplx start`
/// gives coding agents (18083–18085).
@MainActor
final class MTPLXEngine: HTTPEngine {
    init() { super.init(kind: .mtplx) }

    override var keyHint: String { "Add the server's key (mtplx serve --api-key) to this engine." }

    nonisolated override func localCandidates() -> [LocalCandidate] {
        #if !os(macOS)
        // MTPLX runs on Apple silicon only; elsewhere it is watched on the Macs added as engines.
        return []
        #else
        let settings = Self.appSettings()
        var ports = [8000, 18083, 18084, 18085]
        if let port = settings.port { ports.insert(port, at: 0) }
        return ports.map { LocalCandidate(port: $0, apiKey: settings.apiKey) }
        #endif
    }

    nonisolated override func read(_ target: EngineTarget) async -> EngineReading {
        var reading = EngineReading()
        async let toolResponse = EngineHTTP.get(target, "/metrics", timeout: target.isLocal ? 2 : 4)
        guard let response = await EngineHTTP.get(target, "/v1/mtplx/snapshot", timeout: target.isLocal ? 2 : 4) else { return reading }
        reading.reachable = true
        if response.denied {
            // A 401 alone doesn't say it's MTPLX; its /health answers the same way, so only a saved one is trusted.
            reading.denied = true
            return reading
        }
        guard response.ok, let json = response.json, json["lifetime"] is [String: Any], json["in_flight"] != nil else { return reading }
        reading.identified = true
        reading.detailed = true
        reading.model = (json["model_id"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent }
        reading.usableContext = JSONValue.int(json["context_window"])

        if let lifetime = json["lifetime"] as? [String: Any] {
            reading.startedAt = JSONValue.double(lifetime["started_at_s"]).map { Date(timeIntervalSince1970: $0) }
            reading.requests = JSONValue.int(lifetime["requests_total"])
            reading.promptTokens = JSONValue.int(lifetime["prompt_tokens_total"])
            reading.completionTokens = JSONValue.int(lifetime["completion_tokens_total"])
            reading.cachedTokens = JSONValue.int(lifetime["cached_tokens_total"])
            if let prompt = reading.promptTokens, prompt > 0, let cached = reading.cachedTokens {
                reading.cacheHitRate = Double(cached) / Double(prompt)
            }
        }

        // Requests in flight: decode speed of those generating, prefill speed of those reading their prompt.
        let flights = json["in_flight"] as? [[String: Any]] ?? []
        reading.active = JSONValue.int(json["active_requests"]) ?? flights.count
        var generation = 0.0, prefill = 0.0, contextUsed = 0
        for flight in flights {
            let progress = flight["last_progress"] as? [String: Any]
            let prefillState = flight["prefill_state"] as? [String: Any]
            if let state = prefillState, state["phase"] as? String != "completed" {
                prefill += JSONValue.double(state["prefill_tok_s"]) ?? 0
            } else {
                generation += JSONValue.double(progress?["decode_tok_s"]) ?? 0
            }
            let prompt = JSONValue.int(flight["prompt_tokens"]) ?? JSONValue.int(prefillState?["tokens_total"]) ?? 0
            contextUsed = max(contextUsed, prompt + (JSONValue.int(progress?["completion_tokens"]) ?? 0))
        }
        reading.generationTPS = generation
        reading.promptTPS = prefill
        if let window = reading.usableContext, window > 0, !flights.isEmpty {
            reading.contextUsedFraction = Double(contextUsed) / Double(window)
        }

        if let mem = json["mem"] as? [String: Any], let active = JSONValue.double(mem["active_memory_bytes"]) {
            reading.memoryUsedGB = active / 1_073_741_824
        }
        if let total = JSONValue.double(JSONValue.at(json, "machine.unified_memory_bytes")), total > 0 {
            reading.memoryBudgetGB = total / 1_073_741_824
        }
        reading.averageGenerationTPS = JSONValue.double(JSONValue.at(json, "rolling.mean"))

        // Finished requests, newest last, as the request table shows them.
        let recent = json["recent"] as? [[String: Any]] ?? []
        reading.recentRequests = recent.enumerated().compactMap { Self.request($0.offset, $0.element) }
        if let latest = recent.last {
            let depth = JSONValue.int(latest["mtp_depth"]) ?? 0
            if depth > 0 {
                reading.drafter = "MTP depth \(depth)"
                if let verifies = JSONValue.double(latest["verify_calls"]), verifies > 0,
                   let tokens = JSONValue.double(latest["completion_tokens"]) {
                    reading.draftYield = tokens / verifies
                }
            }
            if reading.averageGenerationTPS == nil { reading.averageGenerationTPS = JSONValue.double(latest["decode_tok_s"]) }
        }
        Self.details(&reading, json: json, recent: recent)
        if let tools = await toolResponse, let counters = tools.json?["tool_parse_counters"] as? [String: Any] {
            var parsing = EngineExtras.ToolParsing()
            parsing.clean = JSONValue.int(counters["tool_parse_success"]) ?? 0
            parsing.fallback = JSONValue.int(counters["tool_parse_fallback"]) ?? 0
            parsing.unknownTool = JSONValue.int(counters["unknown_tool_name"]) ?? 0
            parsing.malformed = JSONValue.int(counters["malformed_tool_call"]) ?? 0
            parsing.unclosed = JSONValue.int(counters["unclosed_tool_call"]) ?? 0
            if parsing.total > 0 { reading.extras.toolParsing = parsing }
        }
        if let pressure = JSONValue.int(json["memory_pressure_level"]), pressure >= 2 {
            reading.extras.memoryPressure = pressure >= 4 ? "critical" : "warning"
            reading.warning = pressure >= 4 ? "macOS reports critical memory pressure." : "macOS reports memory pressure."
        }
        return reading
    }

    private nonisolated static func request(_ index: Int, _ row: [String: Any]) -> RequestStat? {
        guard let output = JSONValue.int(row["completion_tokens"]) ?? JSONValue.int(row["generated_tokens"]) else { return nil }
        let finishedAt = JSONValue.double(row["completed_at_s"])
        var finish = (row["finish_reason"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "stop"
        if row["request_cancelled"] as? Bool == true { finish = "cancelled" }
        if let error = row["error_kind"] as? String, !error.isEmpty { finish = error }
        let verifies = JSONValue.double(row["verify_calls"]) ?? 0
        var stat = RequestStat(id: finishedAt.map { Int($0 * 1000) } ?? index,
                               prompt: JSONValue.int(row["prompt_tokens"]) ?? 0,
                               cached: JSONValue.int(row["cached_tokens"]) ?? 0,
                               prefillMs: JSONValue.double(row["prompt_eval_time_s"]).map { $0 * 1000 },
                               output: output,
                               decodeMs: (JSONValue.double(row["decode_elapsed_s"]) ?? 0) * 1000,
                               tokensPerSecond: JSONValue.double(row["decode_tok_s"]) ?? JSONValue.double(row["tok_s"]) ?? 0,
                               finish: finish,
                               draftYield: verifies > 0 ? Double(output) / verifies : nil)
        if let finishedAt { stat.time = Date(timeIntervalSince1970: finishedAt) }
        for key in ["request_client_label", "client_label", "request_client_hint"] {
            if let client = row[key] as? String, !client.isEmpty { stat.client = client; break }
        }
        stat.firstTokenMs = JSONValue.double(row["ttft_s"]).map { $0 * 1000 }
        stat.totalMs = (JSONValue.double(row["request_elapsed_s"]) ?? JSONValue.double(row["elapsed_s"])).map { $0 * 1000 }
        stat.queueMs = JSONValue.double(row["queue_wait_s"]).map { $0 * 1000 }
        if let drafted = JSONValue.double(row["drafted_tokens"]), drafted > 0 {
            stat.acceptance = min(1, Double(acceptedTokens(row) ?? 0) / drafted)
        }
        stat.toolCalls = JSONValue.int(row["tool_call_count"]) ?? JSONValue.int(row["tool_calls_emitted"])
        stat.messages = JSONValue.int(row["request_message_count"])
        stat.thinkingTokens = JSONValue.int(row["reasoning_tokens"]).flatMap { $0 > 0 ? $0 : nil }
        stat.session = (row["session_id"] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(8)) }
        return stat
    }

    /// Drafted tokens the main model kept: the sum over depths, else the request's own count.
    private nonisolated static func acceptedTokens(_ row: [String: Any]) -> Int? {
        let byDepth = (row["accepted_by_depth"] as? [Any] ?? []).compactMap(JSONValue.int)
        return byDepth.isEmpty ? JSONValue.int(row["accepted_drafts"]) : byDepth.reduce(0, +)
    }

    /// What MTPLX's own dashboard shows beyond the basics: speculative decoding by depth, where decoding time
    /// went, the session cache, queue wait, and the speed records of its rolling window.
    private nonisolated static func details(_ reading: inout EngineReading, json: [String: Any], recent: [[String: Any]]) {
        if let latest = recent.last, let depth = JSONValue.int(latest["mtp_depth"]) ?? JSONValue.int(latest["speculative_depth"]), depth > 0 {
            var speculation = EngineExtras.Speculation()
            speculation.scope = "last request"
            speculation.depth = depth
            speculation.verifyCalls = JSONValue.int(latest["verify_calls"])
            speculation.drafted = JSONValue.int(latest["drafted_tokens"])
            speculation.accepted = acceptedTokens(latest)
            speculation.bonus = JSONValue.int(latest["bonus_tokens"])
            speculation.corrections = JSONValue.int(latest["correction_tokens"])
            speculation.draftedByDepth = (latest["drafted_by_depth"] as? [Any] ?? []).compactMap(JSONValue.int)
            speculation.acceptedByDepth = (latest["accepted_by_depth"] as? [Any] ?? []).compactMap(JSONValue.int)
            speculation.acceptProbabilityByDepth = (latest["mean_accept_probability_by_depth"] as? [Any] ?? []).compactMap(JSONValue.double)
            if let calls = speculation.verifyCalls, calls > 0,
               let output = JSONValue.double(latest["completion_tokens"]) ?? JSONValue.double(latest["generated_tokens"]) {
                speculation.tokensPerPass = output / Double(calls)
            }
            speculation.recentAcceptance = recent.compactMap { row in
                guard let drafted = JSONValue.double(row["drafted_tokens"]), drafted > 0 else { return nil }
                return min(1, Double(acceptedTokens(row) ?? 0) / drafted)
            }
            reading.extras.speculation = speculation
            reading.extras.draftAcceptance = speculation.acceptance
        }

        if let latest = recent.last {
            let parts: [(String, String)] = [("Draft (MTP heads)", "draft_time_s"), ("Verify forward", "verify_forward_time_s"),
                                             ("Verify eval", "verify_eval_time_s"), ("Accept", "accept_time_s"),
                                             ("Repair", "repair_time_s"), ("Commit", "commit_time_s"), ("Rollback", "rollback_time_s")]
            reading.extras.decodeBreakdown = parts.compactMap { name, key in
                guard let seconds = JSONValue.double(latest[key]), seconds > 0 else { return nil }
                return EngineExtras.TimeShare(name: name, seconds: seconds)
            }

            var cache = EngineExtras.CacheDetail()
            cache.hit = latest["session_cache_hit"] as? Bool
            cache.source = (latest["cache_source"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            cache.cachedTokens = JSONValue.int(latest["cached_tokens"])
            cache.restoreSeconds = JSONValue.double(latest["cache_restore_time_s"])
            cache.missReason = (latest["cache_miss_reason"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            cache.ssdHit = latest["ssd_cache_hit"] as? Bool
            cache.ssdCachedTokens = JSONValue.int(latest["ssd_cached_tokens"])
            cache.ssdRestoreSeconds = JSONValue.double(latest["ssd_restore_s"])
            if let bank = json["session_bank"] as? [String: Any] {
                cache.entries = JSONValue.int(bank["entries"]) ?? (bank["prefixes"] as? [Any])?.count
                cache.memoryBytes = JSONValue.double(bank["total_nbytes"])
                if let cold = bank["cold_tier"] as? [String: Any], cold["enabled"] as? Bool == true {
                    cache.diskBytes = JSONValue.double(cold["bytes"])
                    cache.diskLimitBytes = JSONValue.double(cold["effective_max_bytes"]) ?? JSONValue.double(cold["max_bytes"])
                }
            }
            reading.extras.cache = cache

            if let bytes = JSONValue.double(latest["peak_memory_bytes"]), bytes > 0 {
                reading.extras.figures.append(EngineFigure(id: "Peak Memory", value: String(format: "%.1f", bytes / 1_073_741_824), unit: "GB",
                                                           help: "The most Metal memory MTPLX held during its latest request."))
            }
        }
        let waits = recent.compactMap { JSONValue.double($0["queue_wait_s"]) }.filter { $0 > 0 }
        if !waits.isEmpty { reading.extras.queueWait = Stats.percentile(waits, 0.5) }

        if let best = JSONValue.double(JSONValue.at(json, "rolling.sticky_all_time_max")), best > 0 {
            reading.extras.figures.append(EngineFigure(id: "Best Decode", value: String(format: "%.1f", best), unit: "tok/s",
                                                       help: "The fastest decode speed this MTPLX server has reached since it started."))
        }
        if let slow = JSONValue.double(JSONValue.at(json, "rolling.p95")), slow > 0 {
            reading.extras.figures.append(EngineFigure(id: "Decode p95", value: String(format: "%.1f", slow), unit: "tok/s",
                                                       help: "MTPLX's rolling window: 95% of its recent decode speeds are below this."))
        }
        if let cancelled = JSONValue.int(JSONValue.at(json, "lifetime.cancelled_total")), cancelled > 0 {
            reading.extras.figures.append(EngineFigure(id: "Cancelled", value: "\(cancelled)",
                                                       help: "Requests cancelled since the server started (the client hung up or stopped them)."))
        }
        if let profile = JSONValue.at(json, "profile.name") as? String, !profile.isEmpty {
            reading.extras.figures.append(EngineFigure(id: "Profile", value: profile, help: "The MTPLX profile the server runs with."))
        }
        let fans = (JSONValue.at(json, "thermal.fans") as? [[String: Any]] ?? []).compactMap { JSONValue.double($0["rpm"]) ?? JSONValue.double($0["actual_rpm"]) }
        if let fastest = fans.max(), fastest > 0 {
            reading.extras.figures.append(EngineFigure(id: "Fans", value: String(format: "%.0f", fastest), unit: "rpm",
                                                       help: "The fastest fan's speed, as MTPLX last read it."))
        }
    }

    /// The port and API key the MTPLX app saved, when it has.
    private nonisolated static func appSettings() -> (port: Int?, apiKey: String) {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MTPLX/settings.json")
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return (nil, "") }
        let port = JSONValue.int(json["port"]).flatMap { (1...65535).contains($0) ? $0 : nil }
        return (port, json["api_key"] as? String ?? "")
    }
}
