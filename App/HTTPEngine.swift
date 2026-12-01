import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One server an HTTP engine watches: one the user saved under Engines, or one found on this Mac.
struct EngineTarget: Equatable, Sendable {
    /// "local:<port>" for a server found on this Mac, else the saved engine's id.
    let key: String
    /// The name the user gave it, for saved engines.
    let name: String?
    let host: String
    let port: Int
    let apiKey: String
    /// Found from the engine's own files on this Mac (a lock file, say), so it counts as this engine even
    /// when it refuses to say more without a key.
    var vouched = false

    var isLocal: Bool { OMLX.isLoopback(host) }
    var isSaved: Bool { !key.hasPrefix("local:") }
    var address: String { "\(host):\(port)" }
}

/// A port on this Mac where an engine's server may listen, the key to try there, and whether the engine's own
/// files (a lock file, say) vouch for it.
struct LocalCandidate: Sendable {
    let port: Int
    var apiKey = ""
    var vouched = false
}

/// What one poll of one server found, in engine-neutral terms. Counters are totals since the server started;
/// `HTTPEngine` turns them into rates and Usage.
struct EngineReading {
    var reachable = false
    /// It answered the way this engine does.
    var identified = false
    var loading = false
    /// It wants an API key (or a different one) for its figures.
    var denied = false
    var detailed = false

    var model: String?
    var version: String?
    var startedAt: Date?

    var generationTPS: Double?
    var promptTPS: Double?
    var active: Int?
    var waiting: Int?
    var slots: Int?

    // Counters since the server started. `promptTokens` includes cached ones.
    var requests: Int?
    var promptTokens: Int?
    var completionTokens: Int?
    var cachedTokens: Int?
    /// The tasks running now, for servers that keep no request counter (llama.cpp): one that was running last
    /// poll and isn't now has finished.
    var runningTasks: Set<Int>?
    var averageGenerationTPS: Double?

    var memoryUsedGB: Double?
    var memoryBudgetGB: Double?
    var usableContext: Int?
    var contextUsedFraction: Double?
    var cacheHitRate: Double?
    var drafter: String?
    var draftYield: Double?
    var recentRequests: [RequestStat] = []
    var warning: String?
    var extras = EngineExtras()
    /// Seconds the server has spent reading prompts and writing replies since it started, and the times to
    /// first token of all its requests added up, for engines that count them. Between two polls they time the
    /// requests that finished in between.
    var promptSeconds: Double?
    var decodeSeconds: Double?
    var firstTokenSecondsTotal: Double?

    /// For a server that holds several models at once: one reading per loaded model, each its own card. What a
    /// model's reading leaves out (version, uptime, memory ceiling, warning) comes from the server's.
    var perModel: [EngineReading] = []
    /// Tells apart models with the same name (two instances of one model, say); the model name when nil.
    var modelKey: String?
    /// Where a proxy sends this model's requests ("host:port"), for a proxy in front of other servers (LiteLLM).
    var upstream: (host: String, port: Int)?
    /// Other ports on this Mac that belong to this server (Lemonade's backend processes), claimed with its own so
    /// the engines after it don't show them as servers of their own.
    var ownedPorts: [Int] = []

    /// A reading for one of this server's models, showing `model` with the figures given after.
    func forModel(_ name: String, key: String? = nil) -> EngineReading {
        var reading = EngineReading()
        reading.reachable = true
        reading.identified = true
        reading.detailed = detailed
        reading.model = name
        reading.modelKey = key
        return reading
    }

    /// This model's reading with the server's own fields filled in where it has none.
    func inheriting(from server: EngineReading) -> EngineReading {
        var reading = self
        reading.loading = loading || server.loading
        reading.version = version ?? server.version
        reading.startedAt = startedAt ?? server.startedAt
        reading.memoryBudgetGB = memoryBudgetGB ?? server.memoryBudgetGB
        reading.warning = warning ?? server.warning
        reading.extras.memoryPressure = extras.memoryPressure ?? server.extras.memoryPressure
        reading.extras.thermalState = extras.thermalState ?? server.extras.thermalState
        return reading
    }
}

/// The shared half of every engine that is read over HTTP (MTPLX, Splash, vLLM, Lemonade, llama.cpp…): it gathers the
/// saved and local servers, polls them all at once, turns counters into live speed and Usage, and builds the
/// snapshots. A subclass says where to look on this Mac (`localCandidates`) and how to read one server (`read`).
@MainActor
class HTTPEngine: InferenceEngine {
    let kind: EngineKind
    var id: String { kind.rawValue }
    var displayName: String { kind.displayName }
    private(set) var snapshots: [ServerSnapshot] = []
    /// Ports on this Mac where this engine found its server, so later engines don't claim them too.
    private(set) var localPorts: Set<Int> = []
    /// Ports on this Mac other engines already identified; local candidates there are skipped.
    var foreignPorts: Set<Int> = []
    /// Whether live speed comes from counter deltas between polls when the server doesn't report it.
    var derivesRates = true

    private struct Counters {
        var at: Date
        var requests: Int?
        var prompt: Int
        var completion: Int
        var cached: Int
        var promptSeconds: Double?
        var decodeSeconds: Double?
        var firstTokenSeconds: Double?
    }

    private struct State {
        /// The finished requests already in the request log, by id, for engines that list them one by one.
        var logged: Set<Int>?
        var last: Counters?
        /// Totals at the last Usage record; finished requests add the tokens since then.
        var recorded: Counters?
        var running: Set<Int> = []
        var detail: String?
    }

    private var states: [String: State] = [:]
    private var candidates: (list: [LocalCandidate], read: Date)?
    private var polls = 0
    private var backoff = PollBackoff()
    private var ports = PortMemory()

    init(kind: EngineKind) { self.kind = kind }

    /// Ports on this Mac where this engine's server may listen. Called at most every 10 seconds.
    nonisolated func localCandidates() -> [LocalCandidate] { [] }

    /// Whether this engine reads a saved engine of its kind. Kapitsa's is split: servers on this Mac are read
    /// through their control socket by `KapitsaEngine`, others over the network by `KapitsaRemoteEngine`.
    func watches(_ config: EngineConfig) -> Bool { true }

    /// Reads one server. Runs off the main actor, every poll.
    nonisolated func read(_ target: EngineTarget) async -> EngineReading { EngineReading() }

    /// The name of the engine whose card already counts what this reading counts, for a proxy in front of a server
    /// Tokenmeter also watches; nil when nothing else counts it. Its requests and tokens then go into neither Usage
    /// nor the request log a second time.
    func countedElsewhere(_ reading: EngineReading, target: EngineTarget) -> String? { nil }

    /// A line under the sheet's fields, and the hint shown when a server wants a key.
    var keyHint: String { "Add the server's API key to this engine to see its figures." }

    func poll() async {
        polls += 1
        let targets = currentTargets()
        // A server's state is under its key; each of its models' under "<key>|<model>".
        states = states.filter { key, _ in targets.contains { key == $0.key || key.hasPrefix($0.key + "|") } }

        // A saved server that keeps not answering is asked less often; meanwhile it shows as not answering.
        func backoffKey(_ target: EngineTarget) -> String { "\(target.key)@\(target.address)" }
        backoff.keep(Set(targets.map(backoffKey)))
        // A port on this machine that can't be this engine's server now is left alone for a while.
        let found = targets.filter { !$0.isSaved }
        ports.keep(Set(found.map(\.port)))
        ports.see(listening: found.isEmpty ? nil : await Task.detached { SystemProcess.listeningPorts() }.value)
        let due = targets.filter { $0.isSaved ? backoff.isDue(backoffKey($0)) : ports.isDue($0.port) }
        var results = await withTaskGroup(of: (String, EngineReading).self) { group in
            for target in due { group.addTask { (target.key, await self.read(target)) } }
            var results: [String: EngineReading] = [:]
            for await (key, reading) in group { results[key] = reading }
            return results
        }
        for target in targets {
            if !target.isSaved {
                if let reading = results[target.key] {
                    ports.note(target.port, reachable: reading.reachable, identified: reading.identified || (reading.denied && target.vouched))
                }
            } else if let reading = results[target.key] {
                backoff.note(backoffKey(target), answered: reading.reachable)
            } else {
                results[target.key] = EngineReading()
            }
        }

        // The process behind each local server, for its CPU and RAM, every other poll.
        if polls % 2 == 1 {
            let local = targets.filter { $0.isLocal && results[$0.key]?.identified == true }
            let found = await Task.detached { () -> [String: String] in
                var found: [String: String] = [:]
                for target in local {
                    let pid = SystemProcess.listener(target.port)
                    if pid != 0 { found[target.key] = SystemProcess.usage(pid) }
                }
                return found
            }.value
            for target in local { states[target.key, default: State()].detail = found[target.key] }
        }

        var result: [ServerSnapshot] = []
        var owned: Set<Int> = []
        for target in targets {
            guard var reading = results[target.key] else { continue }
            if reading.denied && target.vouched { reading.identified = true }
            // A server found on this Mac shows only while it answers like this engine; saved ones show offline too.
            if !target.isSaved && !reading.identified { continue }
            if target.isLocal && reading.identified { owned.insert(target.port); owned.formUnion(reading.ownedPorts) }
            guard reading.identified, !reading.perModel.isEmpty else {
                if reading.identified { update(&reading, for: target, state: target.key) }
                result.append(snapshot(for: target, reading: reading))
                continue
            }
            // A card for each model the server holds, in the order it lists them.
            for var model in reading.perModel {
                let key = model.modelKey ?? model.model ?? ""
                update(&model, for: target, state: "\(target.key)|\(key)")
                var card = snapshot(for: target, reading: model.inheriting(from: reading))
                card.id = "\(id):\(target.key):\(key)"
                card.cardKey = key
                result.append(card)
            }
        }
        localPorts = owned
        // By port, then each server's models in the order it lists them.
        snapshots = result.enumerated().sorted { ($0.element.port, $0.offset) < ($1.element.port, $1.offset) }.map(\.element)
    }

    /// The key this engine uses for the server at that address, if it watches one there.
    func apiKey(host: String, port: Int) -> String? {
        currentTargets().first { $0.port == port && ($0.host == host || ($0.isLocal && OMLX.isLoopback(host))) }?.apiKey
    }

    private func currentTargets() -> [EngineTarget] {
        if candidates == nil || Date().timeIntervalSince(candidates!.read) > 10 {
            candidates = (localCandidates(), Date())
        }
        let local = candidates?.list ?? []
        var targets = EngineConfigStore.shared.engines.filter { $0.kind == kind && watches($0) }.map { config -> EngineTarget in
            var key = config.apiKey ?? ""
            // A saved server on this Mac without a key uses the one in this Mac's settings for that port.
            if key.isEmpty, OMLX.isLoopback(config.server) {
                key = local.first { $0.port == config.port }?.apiKey ?? ""
            }
            return EngineTarget(key: config.id.uuidString, name: config.name, host: config.server, port: config.port, apiKey: key)
        }
        var seen = Set<Int>()
        for candidate in local where !foreignPorts.contains(candidate.port) && seen.insert(candidate.port).inserted {
            if targets.contains(where: { $0.isLocal && $0.port == candidate.port }) { continue }
            targets.append(EngineTarget(key: "local:\(candidate.port)", name: nil, host: "127.0.0.1", port: candidate.port,
                                        apiKey: candidate.apiKey, vouched: candidate.vouched))
        }
        return targets
    }

    /// Live speed from counters, and what finished since the last poll into Usage.
    private func update(_ reading: inout EngineReading, for target: EngineTarget, state key: String) {
        var state = states[key] ?? State()
        defer { states[key] = state }

        // Requests that were running last poll and aren't now have finished (servers without a request counter).
        var finished = 0
        if let running = reading.runningTasks {
            finished = state.running.subtracting(running).count
            state.running = running
        }

        let model = reading.model ?? target.name ?? displayName
        let server = UsageStore.serverKey(host: target.host, port: target.port)
        let elsewhere = countedElsewhere(reading, target: target)
        if let elsewhere, reading.warning == nil {
            reading.warning = "This model's requests go to a \(elsewhere) server Tokenmeter also watches; they are counted in Usage on that card, not again here."
        }
        // An engine that lists its finished requests: each new one goes into the request log with its own
        // timings. The ones listed when the server is first seen finished before, so they only set the baseline.
        if !reading.recentRequests.isEmpty {
            let ids = Set(reading.recentRequests.map(\.id))
            if let logged = state.logged {
                for request in reading.recentRequests where !logged.contains(request.id) && elsewhere == nil {
                    RequestLogStore.shared.add(LoggedRequest(request, server: server, engine: displayName, model: model))
                }
                state.logged = logged.count > 2000 ? ids : logged.union(ids)
            } else {
                state.logged = ids
            }
        }

        guard let prompt = reading.promptTokens, let completion = reading.completionTokens else { return }
        let now = Counters(at: Date(), requests: reading.requests, prompt: prompt, completion: completion,
                           cached: reading.cachedTokens ?? 0, promptSeconds: reading.promptSeconds,
                           decodeSeconds: reading.decodeSeconds, firstTokenSeconds: reading.firstTokenSecondsTotal)
        defer { state.last = now }

        // Totals that drop mean the server restarted: start again from here.
        func dropped(_ before: Counters) -> Bool {
            now.prompt < before.prompt || now.completion < before.completion || (now.requests ?? 0) < (before.requests ?? 0)
        }
        if let last = state.last, !dropped(last) {
            let seconds = now.at.timeIntervalSince(last.at)
            if derivesRates, seconds > 0.2 {
                if reading.generationTPS == nil { reading.generationTPS = Double(now.completion - last.completion) / seconds }
                if reading.promptTPS == nil {
                    reading.promptTPS = Double(max(0, (now.prompt - now.cached) - (last.prompt - last.cached))) / seconds
                }
            }
        }

        guard let recorded = state.recorded, !dropped(recorded) else {
            // The first reading is the baseline.
            state.recorded = now
            return
        }
        let requests = now.requests.map { $0 - (recorded.requests ?? $0) } ?? finished
        guard requests > 0 else { return }
        state.recorded = now
        guard elsewhere == nil else { return }
        UsageStore.shared.record(prompt: now.prompt - recorded.prompt,
                                 cached: max(0, now.cached - recorded.cached),
                                 output: now.completion - recorded.completion,
                                 model: model, client: "—", server: server, requests: requests)
        // An engine that reports totals: one row for the requests that finished together, timed by how much
        // the engine's own clocks moved.
        guard reading.recentRequests.isEmpty else { return }
        func gained(_ now: Double?, _ before: Double?) -> Double? {
            guard let now, let before, now > before else { return nil }
            return (now - before) * 1000
        }
        var row = LoggedRequest(server: server, engine: displayName, model: model, requests: requests,
                                prompt: now.prompt - recorded.prompt, cached: max(0, now.cached - recorded.cached),
                                output: now.completion - recorded.completion)
        row.prefillMs = gained(now.promptSeconds, recorded.promptSeconds)
        row.decodeMs = gained(now.decodeSeconds, recorded.decodeSeconds)
        row.firstTokenMs = gained(now.firstTokenSeconds, recorded.firstTokenSeconds).map { $0 / Double(requests) }
        RequestLogStore.shared.add(row)
    }

    private func snapshot(for target: EngineTarget, reading: EngineReading) -> ServerSnapshot {
        var snapshot = ServerSnapshot(id: "\(id):\(target.key)", engine: displayName,
                                      model: reading.model ?? target.name ?? displayName, port: target.port, status: .offline)
        let place = [target.name, target.isLocal ? nil : target.address].compactMap { $0 }.joined(separator: " · ")
        snapshot.host = target.host

        guard reading.reachable else {
            snapshot.model = target.name ?? target.address
            snapshot.warning = "No answer from \(target.address)."
            snapshot.processDetail = place.isEmpty ? nil : place
            return snapshot
        }
        guard reading.identified || reading.denied else {
            snapshot.model = target.name ?? target.address
            snapshot.status = .failed("Something answers on \(target.address), but it doesn't look like \(displayName).")
            return snapshot
        }
        snapshot.status = reading.loading ? .loading : .online
        snapshot.detailed = reading.detailed
        snapshot.version = reading.version
        snapshot.startedAt = reading.startedAt
        snapshot.generationTPS = reading.generationTPS.map { max(0, $0) }
        snapshot.promptTPS = reading.promptTPS.map { max(0, $0) }
        snapshot.activeRequests = reading.active
        snapshot.deferredRequests = reading.waiting
        snapshot.slots = reading.slots
        snapshot.requestsServed = reading.requests
        snapshot.tokensGenerated = reading.completionTokens
        snapshot.promptTokens = reading.promptTokens
        snapshot.cachedTokens = reading.cachedTokens
        snapshot.cacheHitRate = reading.cacheHitRate
        snapshot.averageGenerationTPS = reading.averageGenerationTPS.flatMap { $0 > 0 ? $0 : nil }
        snapshot.memoryUsedGB = reading.memoryUsedGB
        snapshot.memoryBudgetGB = reading.memoryBudgetGB
        snapshot.usableContext = reading.usableContext
        snapshot.contextUsedFraction = reading.contextUsedFraction.map { min(1, max(0, $0)) }
        snapshot.drafter = reading.drafter
        snapshot.draftYield = reading.draftYield
        snapshot.recentRequests = reading.recentRequests
        snapshot.warning = reading.warning
        snapshot.extras = reading.extras
        snapshot.extras.fill(from: reading.recentRequests)
        // Averages over the whole run, from the engine's own clocks.
        if snapshot.extras.averagePromptTPS == nil, let seconds = reading.promptSeconds, seconds > 0,
           let prompt = reading.promptTokens, prompt > (reading.cachedTokens ?? 0) {
            snapshot.extras.averagePromptTPS = Double(prompt - (reading.cachedTokens ?? 0)) / seconds
        }
        if snapshot.averageGenerationTPS == nil, let seconds = reading.decodeSeconds, seconds > 0,
           let completion = reading.completionTokens, completion > 0 {
            snapshot.averageGenerationTPS = Double(completion) / seconds
        }
        if reading.denied && snapshot.warning == nil {
            snapshot.warning = "\(target.address) wants an API key. \(keyHint)"
        }

        let process = states[target.key]?.detail.flatMap { $0.isEmpty ? nil : $0 }
        let detail = [place.isEmpty ? nil : place, process].compactMap { $0 }.joined(separator: " · ")
        snapshot.processDetail = detail.isEmpty ? nil : detail
        return snapshot
    }
}

// MARK: - HTTP and parsing helpers

/// Small HTTP helpers the engines share, used off the main actor.
enum EngineHTTP {
    struct Response: Sendable {
        let code: Int
        let data: Data
        let headers: [String: String]

        var ok: Bool { code == 200 }
        var denied: Bool { code == 401 || code == 403 }
        var json: [String: Any]? { try? JSONSerialization.jsonObject(with: data) as? [String: Any] }
        var jsonArray: [[String: Any]]? { try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] }
        var text: String { String(decoding: data, as: UTF8.self) }
        func header(_ name: String) -> String? { headers[name.lowercased()] }
    }

    static func get(_ target: EngineTarget, _ path: String, key: String? = nil, timeout: TimeInterval? = nil) async -> Response? {
        let host = target.host.contains(":") && !target.host.hasPrefix("[") ? "[\(target.host)]" : target.host
        guard let url = URL(string: "http://\(host):\(target.port)\(path)") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout ?? (target.isLocal ? 1.5 : 3)
        let key = key ?? target.apiKey
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        guard let (data, response) = try? await HTTPFetch.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        var headers: [String: String] = [:]
        for (name, value) in http.allHeaderFields {
            if let name = name as? String, let value = value as? String { headers[name.lowercased()] = value }
        }
        return Response(code: http.statusCode, data: data, headers: headers)
    }

    /// The first model `GET /v1/models` lists, with its context length when the server gives one.
    static func firstModel(_ target: EngineTarget) async -> (id: String, context: Int?)? {
        guard let response = await get(target, "/v1/models"), response.ok,
              let first = (response.json?["data"] as? [[String: Any]])?.first,
              let id = first["id"] as? String else { return nil }
        let context = JSONValue.int(first["max_model_len"]) ?? JSONValue.int(first["context_length"])
        return (id, context)
    }
}

/// `URLSession.shared.data(for:)`, made safe to cancel on Linux.
///
/// On Linux, cancelling a request just as it completes deadlocks Foundation's URLSession: the cancel holds the task's
/// status lock while it waits for the session's queue, and the queue, finishing the request, waits for that lock. Every
/// later request then waits on the stuck queue, so the service stops answering. Requests are cancelled more often than
/// it looks: an `async let` an engine's reader doesn't await (it returned early, finding another engine's server) is
/// cancelled as the reader returns. Here the request runs in a task of its own, which a cancelled caller doesn't
/// cancel; it ends at its own timeout.
enum HTTPFetch {
    /// The session every poll goes through. It keeps no cache and no cookies: the shared session looks each request up
    /// in a cache on disk first, several times a second, for answers that are never worth keeping.
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }()

    static func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let started = Date()
        #if os(Linux)
        // URLSession on Linux keeps waking while it waits for the answer; libcurl itself sleeps (Linux/CurlFetch.swift).
        let answer = CurlFetch.available ? try await CurlFetch.data(for: request)
            : try await Task.detached { try await session.data(for: request) }.value
        #elseif canImport(FoundationNetworking)
        let answer = try await Task.detached { try await session.data(for: request) }.value
        #else
        let answer = try await session.data(for: request)
        #endif
        // Every call Tokenmeter makes anyway times the network to where it went; nothing is sent to measure it.
        NetworkTimings.shared.note(request.url, seconds: Date().timeIntervalSince(started))
        return answer
    }
}

/// Reading numbers out of loosely typed JSON.
enum JSONValue {
    static func double(_ value: Any?) -> Double? {
        // JSON booleans are NSNumbers too; they aren't numbers here.
        #if canImport(Darwin)
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        #else
        // Linux's Foundation has no CoreFoundation calls. A JSON boolean arrives as an NSNumber stored as a char
        // ("c"); `is Bool` can't tell, since it is also true for the numbers 0 and 1.
        guard let number = value as? NSNumber, String(cString: number.objCType) != "c" else { return nil }
        #endif
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }

    static func int(_ value: Any?) -> Int? { double(value).map { Int($0) } }

    /// The value at a dotted path, such as "metrics.decode_output_tokens".
    static func at(_ object: [String: Any]?, _ path: String) -> Any? {
        var current: Any? = object
        for key in path.split(separator: ".") {
            current = (current as? [String: Any])?[String(key)]
        }
        return current
    }
}

/// The Prometheus text format (`GET /metrics`), enough of it to sum a metric's series and read a label.
struct PrometheusText {
    struct Sample {
        let name: String
        let labels: [String: String]
        let value: Double
    }

    let samples: [Sample]

    init(samples: [Sample]) { self.samples = samples }

    init(_ text: String) {
        var samples: [Sample] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            if let sample = Self.parse(Substring(line)) { samples.append(sample) }
        }
        self.samples = samples
    }

    var isEmpty: Bool { samples.isEmpty }

    /// Only the series for which `keep` holds, such as one model's.
    func filtered(_ keep: (Sample) -> Bool) -> PrometheusText { PrometheusText(samples: samples.filter(keep)) }

    func has(prefix: String) -> Bool { samples.contains { $0.name.hasPrefix(prefix) } }

    /// The sum over every series of a metric, or nil when the server doesn't export it.
    func sum(_ name: String) -> Double? {
        let values = samples.filter { $0.name == name }.map(\.value)
        return values.isEmpty ? nil : values.reduce(0, +)
    }

    /// A metric's value by one of its labels, summed over the others: `finished_reason` to how many.
    func byLabel(_ label: String, of name: String) -> [String: Double] {
        var result: [String: Double] = [:]
        for sample in samples where sample.name == name {
            if let value = sample.labels[label] { result[value, default: 0] += sample.value }
        }
        return result
    }

    /// The value below which the share `q` (0–1) of a histogram's observations fall, read from its
    /// `<name>_bucket` series the way Prometheus does (straight line inside the bucket); nil when it has none.
    func quantile(_ q: Double, of name: String) -> Double? {
        var buckets: [Double: Double] = [:]
        for sample in samples where sample.name == name + "_bucket" {
            guard let edge = sample.labels["le"] else { continue }
            let bound = edge == "+Inf" ? Double.infinity : (Double(edge) ?? Double.infinity)
            buckets[bound, default: 0] += sample.value
        }
        let sorted = buckets.sorted { $0.key < $1.key }
        guard let total = sorted.last?.value, total > 0 else { return nil }
        let rank = max(0, min(1, q)) * total
        var lowerBound = 0.0, lowerCount = 0.0
        for (bound, count) in sorted {
            if count >= rank {
                // Past the last finite edge all that is known is "more than it".
                if bound.isInfinite { return lowerBound }
                let span = count - lowerCount
                return span > 0 ? lowerBound + (bound - lowerBound) * (rank - lowerCount) / span : bound
            }
            lowerBound = bound
            lowerCount = count
        }
        return nil
    }

    func label(_ label: String, of name: String) -> String? {
        samples.first { $0.name == name && $0.labels[label] != nil }?.labels[label]
    }

    /// The first value of `label` on any metric whose name starts with `prefix`.
    func label(_ label: String, prefix: String) -> String? {
        samples.first { $0.name.hasPrefix(prefix) && $0.labels[label] != nil }?.labels[label]
    }

    private static func parse(_ line: Substring) -> Sample? {
        var index = line.startIndex
        while index < line.endIndex, line[index] != "{", line[index] != " ", line[index] != "\t" { index = line.index(after: index) }
        let name = String(line[line.startIndex..<index])
        guard !name.isEmpty else { return nil }
        var labels: [String: String] = [:]
        if index < line.endIndex, line[index] == "{" {
            index = line.index(after: index)
            // key="value" pairs, values with \\, \" and \n escapes.
            while index < line.endIndex, line[index] != "}" {
                while index < line.endIndex, line[index] == "," || line[index] == " " { index = line.index(after: index) }
                guard index < line.endIndex, line[index] != "}" else { break }
                let keyStart = index
                while index < line.endIndex, line[index] != "=" { index = line.index(after: index) }
                guard index < line.endIndex else { return nil }
                let key = String(line[keyStart..<index]).trimmingCharacters(in: .whitespaces)
                index = line.index(after: index)
                guard index < line.endIndex, line[index] == "\"" else { return nil }
                index = line.index(after: index)
                var value = ""
                while index < line.endIndex, line[index] != "\"" {
                    if line[index] == "\\" {
                        index = line.index(after: index)
                        guard index < line.endIndex else { return nil }
                        value.append(line[index] == "n" ? "\n" : line[index])
                    } else {
                        value.append(line[index])
                    }
                    index = line.index(after: index)
                }
                guard index < line.endIndex else { return nil }
                index = line.index(after: index)
                labels[key] = value
            }
            guard index < line.endIndex else { return nil }
            index = line.index(after: index)
        }
        let rest = line[index...].split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard let first = rest.first else { return nil }
        let value: Double?
        switch first {
        case "NaN": value = nil
        case "+Inf", "-Inf": value = nil
        default: value = Double(first)
        }
        guard let value else { return nil }
        return Sample(name: name, labels: labels, value: value)
    }
}
