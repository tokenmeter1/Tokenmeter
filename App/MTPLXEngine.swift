import Foundation

/// MTPLX (github.com/youssofal/mtplx), the multi-token-prediction server for Apple Silicon. Its own dashboard
/// reads one endpoint, and so does this engine:
///
/// - `GET /v1/mtplx/snapshot` (the API key when the server has one): the model and context window, each request in
///   flight with its decode speed and prefill progress, totals since the server started (requests, prompt,
///   completion and cached tokens), MLX's Metal memory, and the last 32 finished requests.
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
        if let pressure = JSONValue.int(json["memory_pressure_level"]), pressure >= 2 {
            reading.extras.memoryPressure = pressure >= 4 ? "critical" : "warning"
            reading.warning = pressure >= 4 ? "macOS reports critical memory pressure." : "macOS reports memory pressure."
        }
        return reading
    }

    private nonisolated static func request(_ index: Int, _ row: [String: Any]) -> RequestStat? {
        guard let output = JSONValue.int(row["completion_tokens"]) ?? JSONValue.int(row["generated_tokens"]) else { return nil }
        let finishedAt = JSONValue.double(row["completed_at_s"])
        var finish = "stop"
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
        return stat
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
