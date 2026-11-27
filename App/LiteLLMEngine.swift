import Foundation

/// The LiteLLM proxy (github.com/BerriAI/litellm): one OpenAI-compatible address in front of many model servers,
/// local or in the cloud. Default port 4000. Everything here works without a LiteLLM Enterprise licence.
///
/// - `GET /health/liveliness` (public): "I'm alive!", which tells it from every other server.
/// - `GET /v1/model/info` (a key): every deployment it routes to, by id: the name clients ask for, the backend model
///   and its address (`api_base`), and the context length. Each deployment gets its own card.
/// - `GET /metrics` (Prometheus, the master key unless `require_auth_for_metrics_endpoint: false`), once
///   `callbacks: ["prometheus"]` is in `litellm_settings`: requests, failures, prompt, cached and output tokens,
///   spend, time to first token, whole-call latency and each deployment's health, all labelled by deployment id.
///   Live speed comes from the token counters between polls.
/// - `GET /health/backlog` (a key, 2026 releases): the HTTP requests in flight and queued, for the whole proxy.
/// - `GET /health/readiness/details` (a key), or `/health/readiness` on older releases: the version and whether the
///   database is connected.
/// - `GET /spend/logs/v2` (a key, needs the database): each finished request with its tokens, start, first-token
///   and end times, for the request log. Asked every 15 seconds at most; LiteLLM writes these rows in batches, so
///   they arrive up to a minute late.
@MainActor
final class LiteLLMEngine: HTTPEngine {
    init() { super.init(kind: .litellm) }

    override var keyHint: String { "Add the Engine Proxy's master key (LITELLM_MASTER_KEY) or a virtual key to this engine." }

    nonisolated override func localCandidates() -> [LocalCandidate] {
        let environment = ProcessInfo.processInfo.environment
        var candidates = [LocalCandidate(port: 4000, apiKey: environment["LITELLM_MASTER_KEY"] ?? "")]
        if let port = environment["PORT"].flatMap(Int.init), port != 4000, environment["LITELLM_MASTER_KEY"] != nil {
            candidates.insert(LocalCandidate(port: port, apiKey: environment["LITELLM_MASTER_KEY"] ?? ""), at: 0)
        }
        return candidates
    }

    /// A deployment whose requests go to a server Tokenmeter watches already is counted on that server's card.
    override func countedElsewhere(_ reading: EngineReading, target: EngineTarget) -> String? {
        guard let upstream = reading.upstream else { return nil }
        return EngineMonitor.shared.servers.first { server in
            server.engine != displayName && server.isUp && server.port == upstream.port
                && Self.sameHost(server.host, upstream.host)
        }?.engine
    }

    nonisolated static func sameHost(_ a: String, _ b: String) -> Bool {
        let a = a.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let b = b.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return a == b || (OMLX.isLoopback(a) && OMLX.isLoopback(b))
    }

    nonisolated override func read(_ target: EngineTarget) async -> EngineReading {
        var reading = EngineReading()
        guard let alive = await EngineHTTP.get(target, "/health/liveliness") else { return reading }
        reading.reachable = true
        guard alive.ok, alive.text.contains("I'm alive") else { return reading }
        reading.identified = true

        // The backlog first and on its own, so the requests this poll makes aren't counted in it.
        let backlog = await EngineHTTP.get(target, "/health/backlog")
        async let detailsResponse = EngineHTTP.get(target, "/health/readiness/details")
        async let readinessResponse = EngineHTTP.get(target, "/health/readiness")
        async let infoResponse = EngineHTTP.get(target, "/v1/model/info", timeout: target.isLocal ? 2 : 4)
        async let metricsResponse = EngineHTTP.get(target, "/metrics", timeout: target.isLocal ? 2 : 4)

        let details = await detailsResponse
        let health = details?.ok == true ? details?.json : await readinessResponse?.json
        reading.version = health?["litellm_version"] as? String
        let database = (health?["db"] as? String)?.lowercased()
        let info = await infoResponse
        let metricsAnswer = await metricsResponse
        if info?.denied == true {
            reading.denied = true
            reading.model = "LiteLLM"
            return reading
        }
        reading.detailed = true

        var active: Int?, waiting: Int?
        if let json = backlog?.json, backlog?.ok == true {
            // The backlog counts the request asking for it.
            active = JSONValue.int(json["in_flight_requests"]).map { max(0, $0 - 1) }
            waiting = JSONValue.int(json["queued_requests"])
        }

        let metrics = metricsAnswer.flatMap { $0.ok ? PrometheusText($0.text) : nil }
        let hasMetrics = metrics?.has(prefix: "litellm_") == true
        let deployments = Self.deployments(info?.json, proxyHost: target.host)
        let requests = database == "connected" ? await SpendLogCache.shared.requests(target) : nil

        var notes: [String] = []
        if !hasMetrics {
            if metricsAnswer?.denied == true {
                notes.append("LiteLLM's /metrics wants the master key.")
            } else {
                notes.append("For speed, requests and tokens, add prometheus to callbacks under litellm_settings in LiteLLM's config.")
            }
        }

        guard !deployments.isEmpty else {
            reading.model = "LiteLLM"
            reading.active = active
            reading.waiting = waiting
            if let metrics, hasMetrics { Self.fill(&reading, from: metrics) }
            reading.warning = (["LiteLLM lists no models for this key."] + notes).joined(separator: " ")
            return reading
        }
        // Two deployments behind one name (load balancing) are told apart by where they send requests.
        let names = Dictionary(grouping: deployments, by: \.name)
        let byID = metrics.map { Self.split($0, deployments: deployments) } ?? [:]
        for deployment in deployments {
            var card = reading.forModel(names[deployment.name, default: []].count > 1
                                        ? "\(deployment.name) · \(deployment.backend)" : deployment.name,
                                        key: deployment.id)
            card.usableContext = deployment.context
            card.upstream = deployment.upstream
            if deployments.count == 1 {
                card.active = active
                card.waiting = waiting
            }
            if let series = byID[deployment.id] { Self.fill(&card, from: series) }
            if let requests {
                card.recentRequests = requests.filter { $0.deployment == deployment.id || ($0.deployment.isEmpty && $0.group == deployment.name) }
                    .map(\.stat)
            }
            card.extras.figures.insert(EngineFigure(id: "Routes To", value: deployment.backend,
                                                    help: "The model LiteLLM sends this name's requests to (litellm_params.model)."), at: 0)
            if let base = deployment.base {
                card.extras.figures.insert(EngineFigure(id: "Upstream", value: base, help: "The server LiteLLM sends these requests to (api_base)."), at: 1)
            }
            if deployments.count > 1, let active {
                card.extras.figures.append(EngineFigure(id: "Proxy In Flight", value: "\(active)",
                                                        help: "Requests the whole LiteLLM proxy is handling now, for every model."))
            }
            if !notes.isEmpty, card.warning == nil { card.warning = notes.joined(separator: " ") }
            reading.perModel.append(card)
        }
        return reading
    }

    // MARK: Deployments

    struct Deployment {
        /// LiteLLM's id for the deployment (`model_info.id`), which its metrics are labelled with.
        let id: String
        /// The name clients ask for (`model_name`).
        let name: String
        /// The model LiteLLM calls (`litellm_params.model`), such as "openai/qwen3" or "anthropic/claude-…".
        let backend: String
        /// The server it calls, as written (`api_base`), and its host and port.
        let base: String?
        let upstream: (host: String, port: Int)?
        let context: Int?

    }

    /// The deployments `/v1/model/info` lists. An `api_base` on loopback means the proxy's own machine.
    nonisolated static func deployments(_ json: [String: Any]?, proxyHost: String) -> [Deployment] {
        var result: [Deployment] = []
        var seen = Set<String>()
        for entry in json?["data"] as? [[String: Any]] ?? [] {
            guard let name = entry["model_name"] as? String else { continue }
            let params = entry["litellm_params"] as? [String: Any] ?? [:]
            let info = entry["model_info"] as? [String: Any] ?? [:]
            let backend = params["model"] as? String ?? name
            let id = info["id"] as? String ?? "\(name)|\(backend)"
            guard seen.insert(id).inserted else { continue }
            let base = (params["api_base"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            var upstream: (host: String, port: Int)?
            if let base, let url = URL(string: base), let host = url.host {
                let port = url.port ?? (url.scheme == "https" ? 443 : 80)
                upstream = (OMLX.isLoopback(host) && !OMLX.isLoopback(proxyHost) ? proxyHost : host, port)
            }
            let context = JSONValue.int(info["max_input_tokens"]) ?? JSONValue.int(info["max_tokens"])
            result.append(Deployment(id: id, name: name, backend: backend, base: base, upstream: upstream,
                                     context: context.flatMap { $0 > 0 ? $0 : nil }))
        }
        return result
    }

    /// Each deployment's series, by its id. LiteLLM labels its series with `model_id` since 2025; before that, a
    /// series belongs to the deployment whose name (`requested_model`, `model_group`) or backend (`model`,
    /// `litellm_model_name`) it names, which can't tell apart two deployments behind one name.
    nonisolated static func split(_ metrics: PrometheusText, deployments: [Deployment]) -> [String: PrometheusText] {
        let labelled = metrics.samples.contains { $0.name.hasPrefix("litellm_") && !($0.labels["model_id"] ?? "").isEmpty }
        var result: [String: PrometheusText] = [:]
        for deployment in deployments {
            result[deployment.id] = metrics.filtered { sample in
                if labelled { return sample.labels["model_id"] == deployment.id }
                return sample.labels["requested_model"] == deployment.name || sample.labels["model_group"] == deployment.name
                    || sample.labels["model"] == deployment.backend || sample.labels["litellm_model_name"] == deployment.backend
            }
        }
        return result
    }

    // MARK: Metrics

    /// A counter's value: prometheus_client exports a counter named `x` as `x_total`.
    nonisolated static func counter(_ metrics: PrometheusText, _ name: String) -> Double? {
        metrics.sum(name + "_total") ?? metrics.sum(name)
    }

    /// What `/metrics` says about one deployment (or the whole proxy).
    nonisolated static func fill(_ reading: inout EngineReading, from metrics: PrometheusText) {
        let succeeded = counter(metrics, "litellm_deployment_success_responses")
        let failed = counter(metrics, "litellm_deployment_failure_responses")
        reading.requests = (succeeded ?? counter(metrics, "litellm_deployment_total_requests")).map { Int($0) }
        reading.promptTokens = counter(metrics, "litellm_input_tokens_metric").map { Int($0) }
        reading.completionTokens = counter(metrics, "litellm_output_tokens_metric").map { Int($0) }
        if reading.promptTokens != nil || reading.completionTokens != nil {
            reading.promptTokens = reading.promptTokens ?? 0
            reading.completionTokens = reading.completionTokens ?? 0
        }
        if let cached = counter(metrics, "litellm_input_cached_tokens_metric") {
            reading.cachedTokens = Int(cached)
            if let prompt = reading.promptTokens, prompt > 0 { reading.cacheHitRate = min(1, cached / Double(prompt)) }
        }

        reading.extras.firstToken = metrics.quantile(0.5, of: "litellm_llm_api_time_to_first_token_metric")
        reading.extras.firstTokenSlow = metrics.quantile(0.95, of: "litellm_llm_api_time_to_first_token_metric")
        reading.extras.requestLatency = metrics.quantile(0.5, of: "litellm_llm_api_latency_metric")
        reading.extras.interTokenLatency = metrics.quantile(0.5, of: "litellm_deployment_latency_per_output_token")
        if let count = metrics.sum("litellm_request_queue_time_seconds_count"), count > 0,
           let total = metrics.sum("litellm_request_queue_time_seconds_sum") {
            reading.extras.queueWait = total / count
        }
        // LiteLLM's own time on top of the model server's: auth, routing, hooks.
        if let overhead = metrics.quantile(0.5, of: "litellm_overhead_latency_metric") {
            reading.extras.figures.append(EngineFigure(id: "Proxy Overhead", value: shortDuration(overhead),
                                                       help: "Median time LiteLLM itself adds to a request: auth, routing and hooks."))
        }
        if let failed, failed > 0 {
            reading.extras.figures.append(EngineFigure(id: "Failed", value: "\(Int(failed))",
                                                       help: "Calls to this model that failed since LiteLLM started."))
            reading.extras.finishReasons["error"] = Int(failed)
        }
        if let spend = counter(metrics, "litellm_spend_metric"), spend > 0 {
            reading.extras.figures.append(EngineFigure(id: "Spend", value: String(format: spend < 10 ? "$%.4f" : "$%.2f", spend),
                                                       help: "What LiteLLM priced these requests at since it started, from its model price list."))
        }
        let fallbacks = counter(metrics, "litellm_deployment_successful_fallbacks") ?? 0
        if fallbacks > 0 {
            reading.extras.figures.append(EngineFigure(id: "Fallbacks", value: "\(Int(fallbacks))",
                                                       help: "Requests LiteLLM sent to a fallback model after this one failed."))
        }
        // 0 healthy, 1 partly failing, 2 down.
        if let state = metrics.samples.filter({ $0.name == "litellm_deployment_state" }).map(\.value).max() {
            if state >= 2 {
                reading.warning = "LiteLLM marks this model as down: its recent calls failed."
            } else if state >= 1 {
                reading.warning = "LiteLLM marks this model as partly failing: some recent calls failed."
            }
        }
        if (metrics.samples.filter { $0.name == "litellm_deployment_cooled_down_total" || $0.name == "litellm_deployment_cooled_down" }
            .map(\.value).max() ?? 0) > 0, reading.warning == nil {
            reading.warning = "LiteLLM has put this model in cooldown after failures at least once since it started."
        }
    }

    // MARK: Spend logs

    /// One finished request from `/spend/logs/v2`.
    struct LoggedCall: Sendable {
        let deployment: String
        let group: String
        let stat: RequestStat
    }

    /// One row of `/spend/logs/v2`, or nil when it isn't a finished call with tokens.
    nonisolated static func call(_ row: [String: Any]) -> LoggedCall? {
        guard let requestID = row["request_id"] as? String,
              let start = (row["startTime"] as? String).flatMap(date), let end = (row["endTime"] as? String).flatMap(date)
        else { return nil }
        let prompt = JSONValue.int(row["prompt_tokens"]) ?? 0
        let output = JSONValue.int(row["completion_tokens"]) ?? 0
        let status = (row["status"] as? String)?.lowercased() ?? "success"
        guard prompt + output > 0 || status != "success" else { return nil }
        let totalMs = max(0, end.timeIntervalSince(start) * 1000)
        // completionStartTime is the first streamed token; without streaming it is the end.
        let first = (row["completionStartTime"] as? String).flatMap(date).map { max(0, $0.timeIntervalSince(start) * 1000) }
        let streamed = first.map { $0 < totalMs - 1 } ?? false
        let decodeMs = streamed ? totalMs - (first ?? 0) : 0
        let metadata = row["metadata"] as? [String: Any]
        let cached = JSONValue.int(JSONValue.at(metadata ?? [:], "additional_usage_values.prompt_tokens_details.cached_tokens")) ?? 0
        var stat = RequestStat(id: stableID(requestID), prompt: prompt, cached: min(cached, prompt), prefillMs: nil, output: output,
                               decodeMs: decodeMs, tokensPerSecond: decodeMs > 0 ? Double(output) * 1000 / decodeMs : 0,
                               finish: status == "success" ? "stop" : "error", draftYield: nil)
        stat.time = end
        stat.client = metadata?["user_api_key_alias"] as? String ?? row["end_user"] as? String ?? ""
        stat.firstTokenMs = streamed ? first : nil
        stat.totalMs = totalMs
        stat.session = (row["session_id"] as? String).map { String($0.prefix(12)) }
        // The key: its alias, else the end of LiteLLM's own hash of it (the key itself is never in the logs).
        if let alias = metadata?["user_api_key_alias"] as? String, !alias.isEmpty {
            stat.key = alias
        } else if let hash = row["api_key"] as? String, hash.count >= 6 {
            stat.key = "key " + hash.suffix(6)
        }
        stat.spent = JSONValue.double(row["spend"]).flatMap { $0 >= 0 ? $0 : nil }
        return LoggedCall(deployment: row["model_id"] as? String ?? "", group: row["model_group"] as? String ?? "", stat: stat)
    }

    /// A request id as a number that stays the same from run to run (FNV-1a).
    nonisolated static func stableID(_ text: String) -> Int {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return Int(truncatingIfNeeded: hash & 0x7fff_ffff_ffff_ffff)
    }

    /// LiteLLM's times: "2026-11-20T19:54:41.123456Z", "+00:00", or no zone (UTC), with any number of fraction digits.
    nonisolated static func date(_ text: String) -> Date? {
        var text = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "T")
        var fraction = 0.0
        if let dot = text.firstIndex(of: ".") {
            var end = text.index(after: dot)
            while end < text.endIndex, text[end].isNumber { end = text.index(after: end) }
            fraction = Double("0" + text[dot..<end]) ?? 0
            text.removeSubrange(dot..<end)
        }
        // The zone, read by hand: "Z", "+00:00", "+0000", or none (UTC).
        var offset = 0.0
        if text.hasSuffix("Z") {
            text.removeLast()
        } else if let time = text.firstIndex(of: "T"),
                  let sign = text[time...].lastIndex(where: { $0 == "+" || $0 == "-" }) {
            let digits = text[text.index(after: sign)...].filter(\.isNumber)
            guard digits.count == 4, let hours = Double(digits.prefix(2)), let minutes = Double(digits.suffix(2)) else { return nil }
            offset = (hours * 3600 + minutes * 60) * (text[sign] == "-" ? -1 : 1)
            text.removeSubrange(sign...)
        }
        return ISO8601DateFormatter().date(from: text + "Z").map { $0.addingTimeInterval(fraction - offset) }
    }

    /// The UTC time `/spend/logs/v2` takes for its window: "2026-11-20 19:54:41".
    nonisolated static func windowTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }
}

/// The last hour's finished requests from each LiteLLM proxy's spend logs, asked at most every 15 seconds: they
/// come from its database, and LiteLLM writes them in batches anyway.
final class SpendLogCache: @unchecked Sendable {
    static let shared = SpendLogCache()
    private let lock = NSLock()
    private var entries: [String: (at: Date, calls: [LiteLLMEngine.LoggedCall]?)] = [:]

    func requests(_ target: EngineTarget) async -> [LiteLLMEngine.LoggedCall]? {
        let key = "\(target.key)@\(target.address)"
        let cached: (at: Date, calls: [LiteLLMEngine.LoggedCall]?)? = lock.withLock { entries[key] }
        if let cached, Date().timeIntervalSince(cached.at) < 15 { return cached.calls }
        lock.withLock { entries[key] = (Date(), cached?.calls) }

        let now = Date()
        func query(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value
        }
        let path = "/spend/logs/v2?start_date=\(query(LiteLLMEngine.windowTime(now.addingTimeInterval(-3600))))"
            + "&end_date=\(query(LiteLLMEngine.windowTime(now.addingTimeInterval(60))))&page=1&page_size=100"
            + "&sort_by=startTime&sort_order=desc&exclude_internal_health_checks=true"
        var calls: [LiteLLMEngine.LoggedCall]?
        if let response = await EngineHTTP.get(target, path, timeout: target.isLocal ? 3 : 5), response.ok,
           let rows = response.json?["data"] as? [[String: Any]] {
            // Oldest first, like the other engines' lists.
            calls = rows.compactMap(LiteLLMEngine.call).sorted { $0.stat.time < $1.stat.time }
        }
        lock.withLock { entries[key] = (Date(), calls ?? cached?.calls) }
        return calls ?? cached?.calls
    }
}
