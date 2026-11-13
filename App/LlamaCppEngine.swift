import Foundation

/// llama.cpp's `llama-server` (github.com/ggml-org/llama.cpp, tools/server). Default port 8080, the same as
/// Kapitsa's, so Kapitsa leaves a port to this engine once it answers like llama.cpp.
///
/// - `GET /health` (public): 200 when ready, 503 "Loading model" while it loads.
/// - `GET /props`: the model, build, slot count and each slot's context.
/// - `GET /slots` (on by default; `--no-slots` turns it off): each slot, whether it's processing, its task and
///   how far its prompt and generation got. Requests finishing are counted from tasks leaving the slots.
/// - `GET /metrics` (only with `--metrics`): prompt and generated token counters, cached prompt tokens,
///   generation and prompt speed averaged over the time since the last scrape, requests processing and
///   deferred, and speculative decoding counters. The `Process-Start-Time-Unix` header gives the uptime.
///
/// In router mode (`llama-server` started without a model, loading models on demand) `/props` says so, `GET /models`
/// lists the models and which are loaded, and the endpoints above answer for one model given as `?model=`.
/// Each loaded model gets its own card. Every request here says `autoload=false`, so watching never loads a model.
@MainActor
final class LlamaCppEngine: HTTPEngine {
    init() {
        super.init(kind: .llamacpp)
        derivesRates = false
    }

    override var keyHint: String { "Add the server's key (--api-key) to this engine." }

    nonisolated override func localCandidates() -> [LocalCandidate] {
        [LocalCandidate(port: 8080, apiKey: ProcessInfo.processInfo.environment["LLAMA_API_KEY"] ?? "")]
    }

    nonisolated override func read(_ target: EngineTarget) async -> EngineReading {
        var reading = EngineReading()
        guard let health = await EngineHTTP.get(target, "/health") else { return reading }
        reading.reachable = true
        if health.code == 503 {
            let message = (health.json?["error"] as? [String: Any])?["message"] as? String
            guard message == "Loading model" else { return reading }
            reading.identified = true
            reading.loading = true
            return reading
        }
        guard health.ok, health.json?["status"] as? String == "ok" else { return reading }

        async let propsResponse = EngineHTTP.get(target, "/props")
        async let slotsResponse = EngineHTTP.get(target, "/slots")
        async let metricsResponse = EngineHTTP.get(target, "/metrics", timeout: target.isLocal ? 2 : 4)
        guard let props = await propsResponse else { return reading }
        if props.denied {
            reading.denied = true
            return reading
        }
        guard props.ok, let json = props.json, json["build_info"] != nil else { return reading }
        if json["role"] as? String == "router" { return await readRouter(target, props: json) }
        guard json["total_slots"] != nil else { return reading }
        reading.identified = true
        reading.detailed = true
        reading.version = json["build_info"] as? String
        fill(&reading, props: json, slots: await slotsResponse, metrics: await metricsResponse)
        return reading
    }

    /// A router: one card per model it has loaded, loading or asleep.
    private nonisolated func readRouter(_ target: EngineTarget, props: [String: Any]) async -> EngineReading {
        var reading = EngineReading()
        reading.reachable = true
        reading.identified = true
        reading.detailed = true
        reading.version = props["build_info"] as? String
        reading.model = "llama-server (router)"
        guard let response = await EngineHTTP.get(target, "/models") else { return reading }
        if response.denied {
            reading.denied = true
            return reading
        }
        let listed = (response.json?["data"] as? [[String: Any]] ?? []).compactMap { model -> (id: String, state: String)? in
            guard let id = model["id"] as? String, let state = (model["status"] as? [String: Any])?["value"] as? String,
                  ["loaded", "loading", "sleeping"].contains(state) else { return nil }
            return (id, state)
        }
        guard !listed.isEmpty else {
            reading.warning = "The llama-server router has no model loaded; it loads one on its first request."
            return reading
        }
        let server = reading
        reading.perModel = await withTaskGroup(of: (Int, EngineReading).self) { group in
            for (index, entry) in listed.enumerated() {
                group.addTask {
                    var model = server.forModel(entry.id)
                    switch entry.state {
                    case "loading":
                        model.loading = true
                    case "sleeping":
                        model.warning = "Asleep: the model is unloaded until its next request."
                    default:
                        var query = CharacterSet.urlQueryAllowed
                        query.remove(charactersIn: "&+=?#/:")
                        let name = entry.id.addingPercentEncoding(withAllowedCharacters: query) ?? entry.id
                        let suffix = "?model=\(name)&autoload=false"
                        async let props = EngineHTTP.get(target, "/props" + suffix)
                        async let slots = EngineHTTP.get(target, "/slots" + suffix)
                        async let metrics = EngineHTTP.get(target, "/metrics" + suffix, timeout: target.isLocal ? 2 : 4)
                        if let props = await props, props.ok, let json = props.json {
                            self.fill(&model, props: json, slots: await slots, metrics: await metrics)
                            model.model = entry.id
                        }
                    }
                    return (index, model)
                }
            }
            var found: [(Int, EngineReading)] = []
            for await result in group { found.append(result) }
            return found.sorted { $0.0 < $1.0 }.map(\.1)
        }
        return reading
    }

    /// One server's (or one routed model's) figures from its `/props`, `/slots` and `/metrics` answers.
    private nonisolated func fill(_ reading: inout EngineReading, props json: [String: Any],
                                  slots slotsResponse: EngineHTTP.Response?, metrics metricsResponse: EngineHTTP.Response?) {
        let alias = (json["model_alias"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let path = (json["model_path"] as? String).map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
        reading.model = alias ?? path
        reading.slots = JSONValue.int(json["total_slots"])
        let slotContext = JSONValue.int(JSONValue.at(json, "default_generation_settings.n_ctx")) ?? JSONValue.int(json["n_ctx"])
        reading.usableContext = slotContext
        if json["is_sleeping"] as? Bool == true { reading.warning = "llama-server is asleep (--sleep-idle-seconds): the model is unloaded until the next request." }

        if let slots = slotsResponse, slots.ok, let list = slots.jsonArray {
            var running = Set<Int>(), contextUsed = 0.0
            for slot in list where slot["is_processing"] as? Bool == true {
                if let task = JSONValue.int(slot["id_task"]) { running.insert(task) }
                let context = Double(JSONValue.int(slot["n_ctx"]) ?? slotContext ?? 0)
                let tokens = Double((JSONValue.int(slot["n_prompt_tokens"]) ?? 0)
                                    + (JSONValue.int(JSONValue.at(slot, "next_token.n_decoded")) ?? 0))
                if context > 0 { contextUsed = max(contextUsed, tokens / context) }
            }
            reading.runningTasks = running
            reading.active = list.filter { $0["is_processing"] as? Bool == true }.count
            if !running.isEmpty { reading.contextUsedFraction = contextUsed }
        }

        guard let response = metricsResponse, response.ok else {
            reading.warning = reading.warning ?? "Start llama-server with --metrics to see speed and token totals."
            return
        }
        let metrics = PrometheusText(response.text)
        guard metrics.has(prefix: "llamacpp:") else { return }
        if let start = response.header("Process-Start-Time-Unix").flatMap(Double.init), start > 0 {
            reading.startedAt = Date(timeIntervalSince1970: start)
        }
        reading.generationTPS = metrics.sum("llamacpp:predicted_tokens_seconds")
        reading.promptTPS = metrics.sum("llamacpp:prompt_tokens_seconds")
        reading.active = metrics.sum("llamacpp:requests_processing").map { Int($0) } ?? reading.active
        reading.waiting = metrics.sum("llamacpp:requests_deferred").map { Int($0) }
        // prompt_tokens_total leaves out tokens reused from the cache; Usage counts them in the prompt.
        let cached = metrics.sum("llamacpp:prompt_tokens_cached_total").map { Int($0) } ?? 0
        reading.promptTokens = metrics.sum("llamacpp:prompt_tokens_total").map { Int($0) + cached }
        reading.cachedTokens = cached
        if let prompt = reading.promptTokens, prompt > 0 { reading.cacheHitRate = Double(cached) / Double(prompt) }
        reading.completionTokens = metrics.sum("llamacpp:tokens_predicted_total").map { Int($0) }
        if let tokens = metrics.sum("llamacpp:tokens_predicted_total"),
           let seconds = metrics.sum("llamacpp:tokens_predicted_seconds_total"), seconds > 0 {
            reading.averageGenerationTPS = tokens / seconds
        }
        // The server's reading and writing clocks, slots busy per decode step, and the longest context it has held.
        reading.promptSeconds = metrics.sum("llamacpp:prompt_seconds_total")
        reading.decodeSeconds = metrics.sum("llamacpp:tokens_predicted_seconds_total")
        if let busy = metrics.sum("llamacpp:n_busy_slots_per_decode"), busy > 0 {
            reading.extras.batchSize = busy
            reading.extras.batchUnit = "slots/step"
        }
        reading.extras.peakContext = metrics.sum("llamacpp:n_tokens_max").flatMap { $0 > 0 ? Int($0) : nil }
        if let steps = metrics.sum("llamacpp:spec_decode_num_drafts_total"), steps > 0 {
            reading.drafter = "draft"
            let accepted = metrics.sum("llamacpp:spec_decode_num_accepted_tokens_total") ?? 0
            reading.draftYield = 1 + accepted / steps
            let drafted = metrics.sum("llamacpp:spec_decode_num_draft_tokens_total")
            if let drafted, drafted > 0 { reading.extras.draftAcceptance = min(1, accepted / drafted) }
            reading.extras.speculation = EngineExtras.Speculation.counters(
                drafts: steps, drafted: drafted, accepted: accepted,
                byPosition: metrics.byLabel("position", of: "llamacpp:spec_decode_num_accepted_tokens_per_pos_total"))
        }
        if let decodes = metrics.sum("llamacpp:n_decode_total"), decodes > 0 {
            reading.extras.figures.append(EngineFigure(id: "Decode Calls", value: compactTokens(Int(decodes)),
                                                       help: "llama_decode calls since the server started; one call can serve several slots."))
        }
    }
}
