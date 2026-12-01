import Foundation

/// Any server that speaks the OpenAI API and isn't one of the kinds Tokenmeter knows by name: mlx-lm, TabbyAPI,
/// KoboldCpp, llama-swap, Jan, text-generation-webui, LocalAI, Hugging Face's TGI and the like. It is the kind
/// "Other (OpenAI-compatible)" in the Add Engine sheet, and is only ever added by hand: every engine answers
/// `/v1/models`, so looking for it on this machine would find the named kinds a second time.
///
/// What it reads, and nothing is sent that asks a model to work:
/// - `GET /v1/models` (with the API key when one is set): the models the server offers. One model names the card;
///   several are counted, since a list says what a server can load, not what it holds.
/// - `GET /metrics`, when the server has a Prometheus page with series Tokenmeter knows: TGI's (`tgi_`), vLLM's
///   (`vllm:`) and llama.cpp's (`llamacpp:`), which some servers and proxies write under their own roof. From them
///   come requests running and waiting, finished requests and token totals, and with those live speed and Usage.
///   A server without such a page is asked again only every five minutes.
/// - `GET /api/extra/perf` on KoboldCpp (it names itself in `/v1/models`): finished requests, the queue, whether it
///   is writing, the last request's speed and how long it has been up.
/// - `GET /v1/model` on TabbyAPI (it names itself too): the model it has loaded and its context.
///
/// Everything else (live speed where there is no counter, time to first token, each request's timing) no figure of
/// the server covers, and the card says so: requests sent through Tokenmeter's Engine Proxy are timed from outside.
@MainActor
final class OpenAIEngine: HTTPEngine {
    init() { super.init(kind: .openai) }

    override var keyHint: String { "Add the server's API key to this engine." }

    /// When each server last had no Prometheus page worth reading, by address, so it isn't asked every poll.
    private nonisolated static let withoutMetrics = Locked<[String: Date]>([:])
    private nonisolated static let metricsRetry: TimeInterval = 300

    nonisolated override func read(_ target: EngineTarget) async -> EngineReading {
        var reading = EngineReading()
        guard let models = await EngineHTTP.get(target, "/v1/models") else { return reading }
        reading.reachable = true
        if models.denied {
            reading.denied = true
            return reading
        }
        guard models.ok, let json = models.json, Self.isModelList(json) else { return reading }
        let timeout: TimeInterval = target.isLocal ? 2 : 4
        let flavour = Self.flavour(json)

        var metrics: String?
        let skipped = Self.withoutMetrics.with { $0[target.address] }
        if skipped.map({ Date().timeIntervalSince($0) >= Self.metricsRetry }) ?? true {
            if let answer = await EngineHTTP.get(target, "/metrics", timeout: timeout), answer.ok, Self.isKnownMetrics(answer.text) {
                metrics = answer.text
                Self.withoutMetrics.with { $0[target.address] = nil }
            } else {
                Self.withoutMetrics.with { $0[target.address] = Date() }
            }
        }
        var perf: [String: Any]?
        var loaded: [String: Any]?
        switch flavour {
        case .kobold:
            if let answer = await EngineHTTP.get(target, "/api/extra/perf", timeout: timeout), answer.ok { perf = answer.json }
        case .tabby:
            if let answer = await EngineHTTP.get(target, "/v1/model", timeout: timeout), answer.ok { loaded = answer.json }
        case .plain:
            break
        }
        return Self.parse(models: json, metrics: metrics, perf: perf, loaded: loaded, now: Date())
    }

    // MARK: Reading the answers

    /// The servers that say more than the OpenAI API asks of them, told apart by how they sign their model list.
    enum Flavour: Equatable {
        case plain, kobold, tabby
    }

    /// An OpenAI model list: `{"data": [{"id": …}, …]}`. An empty list still counts: the server is there.
    nonisolated static func isModelList(_ json: [String: Any]) -> Bool {
        guard let data = json["data"] as? [[String: Any]] else { return false }
        return data.allSatisfy { $0["id"] is String }
    }

    nonisolated static func flavour(_ models: [String: Any]) -> Flavour {
        let owners = ((models["data"] as? [[String: Any]]) ?? []).compactMap { ($0["owned_by"] as? String)?.lowercased() }
        if owners.contains("koboldcpp") { return .kobold }
        if owners.contains(where: { $0.hasPrefix("tabby") }) { return .tabby }
        return .plain
    }

    /// Whether a `/metrics` page has series this engine can read. A page of other series (a web framework's own,
    /// say) is left alone rather than guessed at.
    nonisolated static func isKnownMetrics(_ text: String) -> Bool {
        text.contains("tgi_request") || text.contains("vllm:") || text.contains("llamacpp:")
    }

    /// Everything one poll learns. Separate from the HTTP so the tests can feed it sample answers.
    nonisolated static func parse(models: [String: Any], metrics text: String?, perf: [String: Any]?, loaded: [String: Any]?,
                                  now: Date) -> EngineReading {
        var reading = EngineReading()
        reading.reachable = true
        guard isModelList(models) else { return reading }
        reading.identified = true
        let list = (models["data"] as? [[String: Any]]) ?? []
        let names = list.compactMap { $0["id"] as? String }.map(shortModelName)
        if let id = loaded?["id"] as? String, !id.isEmpty {
            // TabbyAPI says which of its models is loaded.
            reading.model = shortModelName(id)
            reading.usableContext = JSONValue.int((loaded?["parameters"] as? [String: Any])?["max_seq_len"])
        } else if names.count == 1 {
            reading.model = names[0]
            reading.usableContext = JSONValue.int(list[0]["max_model_len"]) ?? JSONValue.int(list[0]["context_length"])
                ?? JSONValue.int(list[0]["context_window"])
        } else if names.count > 1 {
            reading.model = "\(names.count) models"
        }

        var counted = false
        if let text, !text.isEmpty {
            counted = fill(&reading, metrics: PrometheusText(text))
        }
        if let perf {
            fill(&reading, perf: perf, now: now)
        }
        // What the card says under its figures: plainly, which of them this server can't give.
        let named = (loaded?["id"] as? String).map { !$0.isEmpty } ?? false
        let listed = names.count > 1 && !named ? "It offers \(names.count) models (\(names.prefix(3).joined(separator: ", "))\(names.count > 3 ? "…" : "")); which is loaded it doesn't say. " : ""
        if counted {
            reading.detailed = true
            reading.warning = listed.isEmpty ? nil : listed.trimmingCharacters(in: .whitespaces)
        } else if perf != nil {
            reading.warning = listed + "KoboldCpp reports its requests, queue and last speed, but no token totals: send requests through Tokenmeter's Engine Proxy for tokens, Usage and timings."
        } else {
            reading.warning = listed + "This server reports only its models. Send requests through Tokenmeter's Engine Proxy for live speed, tokens, Usage and timings."
        }
        return reading
    }

    /// From a Prometheus page with TGI's, vLLM's or llama.cpp's series. Returns whether it held token totals.
    private nonisolated static func fill(_ reading: inout EngineReading, metrics: PrometheusText) -> Bool {
        func int(_ names: [String]) -> Int? {
            for name in names { if let value = metrics.sum(name) { return Int(value) } }
            return nil
        }
        reading.active = int(["tgi_batch_current_size", "vllm:num_requests_running", "llamacpp:requests_processing"])
        reading.waiting = int(["tgi_queue_size", "vllm:num_requests_waiting", "llamacpp:requests_deferred"])
        reading.requests = int(["tgi_request_success", "vllm:request_success_total", "vllm:request_success"])
        reading.promptTokens = int(["tgi_request_input_length_sum", "vllm:prompt_tokens_total", "llamacpp:prompt_tokens_total"])
        reading.completionTokens = int(["tgi_request_generated_tokens_sum", "vllm:generation_tokens_total", "llamacpp:tokens_predicted_total"])
        reading.promptSeconds = metrics.sum("llamacpp:prompt_seconds_total")
        reading.decodeSeconds = metrics.sum("tgi_request_inference_duration_sum") ?? metrics.sum("llamacpp:tokens_predicted_seconds_total")
        for name in ["tgi_request_duration", "vllm:e2e_request_latency_seconds"] {
            if let middle = metrics.quantile(0.5, of: name) { reading.extras.requestLatency = middle; break }
        }
        if let middle = metrics.quantile(0.5, of: "vllm:time_to_first_token_seconds") {
            reading.extras.firstToken = middle
            reading.extras.firstTokenSlow = metrics.quantile(0.95, of: "vllm:time_to_first_token_seconds")
            reading.firstTokenSecondsTotal = metrics.sum("vllm:time_to_first_token_seconds_sum")
        }
        for name in ["tgi_request_queue_duration", "vllm:request_queue_time_seconds"] {
            if let waits = metrics.sum(name + "_count"), waits > 0, let waited = metrics.sum(name + "_sum") {
                reading.extras.queueWait = waited / waits
                break
            }
        }
        if reading.model == nil || reading.model?.hasSuffix(" models") == true,
           let name = metrics.label("model_name", prefix: "vllm:") {
            reading.model = shortModelName(name)
        }
        // A page with what was written but not what was read still gives the writing speed.
        if reading.completionTokens != nil, reading.promptTokens == nil { reading.promptTokens = 0 }
        return reading.completionTokens != nil
    }

    /// From KoboldCpp's `/api/extra/perf`.
    private nonisolated static func fill(_ reading: inout EngineReading, perf: [String: Any], now: Date) {
        reading.requests = reading.requests ?? JSONValue.int(perf["total_gens"])
        reading.waiting = reading.waiting ?? JSONValue.int(perf["queue"])
        if let idle = JSONValue.int(perf["idle"]) {
            reading.active = reading.active ?? (idle == 0 ? 1 : 0)
            reading.slots = reading.slots ?? 1
        }
        if let uptime = JSONValue.double(perf["uptime"]), uptime > 0 { reading.startedAt = now.addingTimeInterval(-uptime) }
        // The last finished request's writing speed: as an average while idle, as the live speed while it writes.
        var speed = JSONValue.double(perf["last_eval_speed"])
        if speed == nil, let tokens = JSONValue.double(perf["last_token_count"]), let seconds = JSONValue.double(perf["last_eval"]), seconds > 0 {
            speed = tokens / seconds
        }
        if let speed, speed > 0 {
            reading.averageGenerationTPS = speed
            if reading.completionTokens == nil { reading.generationTPS = (reading.active ?? 0) > 0 ? speed : 0 }
        }
    }

    nonisolated static func shortModelName(_ name: String) -> String {
        name.hasPrefix("/") ? URL(fileURLWithPath: name).lastPathComponent : name
    }
}
