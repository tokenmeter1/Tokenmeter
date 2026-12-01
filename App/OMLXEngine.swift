import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// oMLX (github.com/jundot/omlx), the MLX inference server for Apple Silicon. It watches:
///
/// - the oMLX server on this Mac, found from oMLX's own settings (`~/.omlx/settings.json`, default port 8000), and
/// - every oMLX server added in the sidebar's Machines section, on this Mac or another one.
///
/// One oMLX server can hold several models at once, so each loaded model gets its own card. Four HTTP
/// endpoints, all in oMLX releases since 0.7:
///
/// - `GET /health` (no key): whether the server is up or still loading its pinned models.
/// - `GET /api/status` (API key when one is set): version, uptime, loaded models, requests in progress and waiting,
///   totals since the server started (requests, prompt, completion and cached tokens, average speeds) and
///   model memory against its ceiling.
/// - `GET /admin/api/activity` (the main API key): each loaded model with its size, requests in progress (with
///   their generation speed) and prompts being read (with their prefill speed).
/// - `GET /admin/api/stats?model=…` (the main API key): one model's totals, asked only when several are loaded.
/// - `GET /admin/api/usage?range=today` (the main API key, oMLX releases with usage history): each model's totals
///   for the day with the seconds spent reading prompts and writing replies, read while requests finish so the
///   Performance page can time them.
///
/// Without the main key a card shows everything but live speed, and with several models loaded the server's
/// totals show on the first model's card.
@MainActor
final class OMLXEngine: InferenceEngine {
    let id = "omlx"
    let displayName = "oMLX"
    private(set) var snapshots: [ServerSnapshot] = []
    /// Ports on this Mac where this engine found an oMLX server, so another engine doesn't claim them too.
    private(set) var localPorts: Set<Int> = []

    private struct State {
        var totals: OMLX.Status?
        /// Each model's totals at the last poll that read them, to split new use between models.
        var modelTotals: [String: OMLX.Status] = [:]
        /// When the activity endpoint last refused the key; it's asked again after a while.
        var activityDenied: Date?
        var detail: String?
        /// The usage history's totals at the last poll that read them, to time the requests finished since.
        var served: OMLX.Served?
        /// Requests finished lately, so the usage history is read until then: oMLX writes it every 5 seconds.
        var servedUntil: Date?
        /// When the server last said it keeps no usage history; it's asked again after a while.
        var servedMissing: Date?
        /// When each model's prefill helper was last asked for, and when the server last said it has none.
        var helpersRead: Date?
        var helpersMissing: Date?
        /// The helpers from the last time they were asked for, shown until the next.
        var helpers: [String: PrefillHelper] = [:]
    }

    private var states: [String: State] = [:]
    private var local: (port: Int, apiKey: String, read: Date)?
    /// The key of the oMLX on this machine, when it serves on that port.
    func localKey(port: Int) -> String? { local.flatMap { $0.port == port ? $0.apiKey : nil } }
    private var polls = 0
    private var backoff = PollBackoff()

    func poll() async {
        polls += 1
        let targets = currentTargets()
        let previous = states
        states = states.filter { key, _ in targets.contains { $0.key == key } }

        // Every server at once, so a slow remote host doesn't hold up the rest.
        // A saved server that keeps not answering is asked less often; meanwhile it shows as not answering.
        func backoffKey(_ target: OMLX.Target) -> String { "\(target.key)@\(target.address)" }
        backoff.keep(Set(targets.map(backoffKey)))
        let due = targets.filter { $0.key == "local" || backoff.isDue(backoffKey($0)) }
        var results = await withTaskGroup(of: (String, OMLX.Reading).self) { group in
            for target in due {
                let state = previous[target.key]
                let askActivity = state?.activityDenied.map { Date().timeIntervalSince($0) > 30 } ?? true
                // The usage history is read for a baseline, then while requests finish, unless the server keeps none.
                let askServed: OMLX.ServedAsk
                if let missing = state?.servedMissing, Date().timeIntervalSince(missing) < 600 {
                    askServed = .never
                } else if state?.served == nil || (state?.servedUntil.map { $0 > Date() } ?? false) {
                    askServed = .always
                } else {
                    askServed = .ifRequestsChangedFrom(state?.totals?.requests)
                }
                // Each model's prefill helper every 15 seconds, unless the server has none to tell of (asked again
                // after 10 minutes); every poll while a prompt is read with one.
                let helpersMissing = state?.helpersMissing.map { Date().timeIntervalSince($0) < 600 } ?? false
                let askHelpers = !helpersMissing && (state?.helpersRead.map { Date().timeIntervalSince($0) > 15 } ?? true)
                group.addTask { (target.key, await OMLX.read(target, activity: askActivity, served: askServed, helpers: askHelpers)) }
            }
            var results: [String: OMLX.Reading] = [:]
            for await (key, reading) in group { results[key] = reading }
            return results
        }
        for target in targets where target.key != "local" {
            if let reading = results[target.key] {
                backoff.note(backoffKey(target), answered: reading.reachable)
            } else {
                results[target.key] = OMLX.Reading()
            }
        }

        // The process behind each local server, for its CPU and RAM, every other poll.
        if polls % 2 == 1 {
            let local = targets.filter { $0.isLocal && results[$0.key]?.isOMLX == true }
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
        var ports: Set<Int> = []
        for target in targets {
            guard let reading = results[target.key] else { continue }
            // The server found on this Mac shows only while it answers like oMLX; saved ones show offline too.
            if target.key == "local" && !reading.isOMLX { continue }
            if target.isLocal && reading.isOMLX { ports.insert(target.port) }
            if reading.activityDenied {
                states[target.key, default: State()].activityDenied = Date()
            } else if reading.activity != nil {
                states[target.key, default: State()].activityDenied = nil
            }
            recordUsage(reading, for: target)
            noteHelpers(reading, for: target)
            result += snapshots(for: target, reading: reading)
        }
        localPorts = ports
        // By server, then each server's models in the order oMLX lists them.
        snapshots = result.enumerated().sorted { ($0.element.port, $0.offset) < ($1.element.port, $1.offset) }.map(\.element)
    }

    /// Keeps the prefill helpers a reading brought; between askings, the last ones, with any a prompt is being
    /// read with on this poll marked as such.
    private func noteHelpers(_ reading: OMLX.Reading, for target: OMLX.Target) {
        guard reading.activity != nil else { return }
        if reading.helpersAsked {
            states[target.key, default: State()].helpersRead = Date()
            states[target.key, default: State()].helpersMissing = reading.helpersMissing ? Date() : nil
            states[target.key, default: State()].helpers = reading.helpers
        } else {
            var kept = states[target.key]?.helpers ?? [:]
            for key in kept.keys { kept[key]?.reading = false }
            states[target.key, default: State()].helpers = kept.merging(reading.helpers) { old, new in
                var helper = old
                helper.reading = new.reading
                return helper
            }
        }
    }

    /// The saved oMLX engines, plus the one this Mac's oMLX settings point at unless a saved one already covers it.
    private func currentTargets() -> [OMLX.Target] {
        if local == nil || Date().timeIntervalSince(local!.read) > 30 {
            let settings = OMLX.localSettings()
            local = (settings.port, settings.apiKey, Date())
        }
        var targets = EngineConfigStore.shared.engines.filter { $0.kind == .omlx }.map { config -> OMLX.Target in
            var key = config.apiKey ?? ""
            // A saved server on this Mac without a key uses the one in this Mac's oMLX settings.
            if key.isEmpty, OMLX.isLoopback(config.server), config.port == local?.port { key = local?.apiKey ?? "" }
            return OMLX.Target(key: config.id.uuidString, name: config.name, host: config.server, port: config.port, apiKey: key)
        }
        // oMLX runs on Apple silicon only, so elsewhere only the saved servers (on Macs) are watched.
        #if os(macOS)
        if let local, !targets.contains(where: { $0.isLocal && $0.port == local.port }) {
            targets.append(OMLX.Target(key: "local", name: nil, host: "127.0.0.1", port: local.port, apiKey: local.apiKey))
        }
        #endif
        return targets
    }

    /// One card per model the server has loaded or is loading; one card for the server when it has none, or
    /// doesn't answer.
    private func snapshots(for target: OMLX.Target, reading: OMLX.Reading) -> [ServerSnapshot] {
        let state = states[target.key]
        let status = reading.status
        var server = ServerSnapshot(id: "\(id):\(target.key)", engine: displayName,
                                    model: status?.defaultModel ?? target.name ?? "oMLX", port: target.port, status: .offline)
        let place = [target.name, target.isLocal ? nil : target.address].compactMap { $0 }.joined(separator: " · ")
        server.host = target.host

        guard reading.reachable else {
            server.model = target.name ?? target.address
            server.warning = "No answer from \(target.address)."
            server.processDetail = place.isEmpty ? nil : place
            return [server]
        }
        guard reading.isOMLX else {
            server.model = target.name ?? target.address
            server.status = .failed("Something answers on \(target.address), but it doesn't look like oMLX.")
            return [server]
        }
        server.status = reading.loading ? .loading : .online
        server.detailed = reading.activity != nil
        server.version = status?.version
        if let status { server.startedAt = Date().addingTimeInterval(-status.uptime) }
        let process = state?.detail.flatMap { $0.isEmpty ? nil : $0 }
        let detail = [place.isEmpty ? nil : place, process].compactMap { $0 }.joined(separator: " · ")
        server.processDetail = detail.isEmpty ? nil : detail

        // The memory ceiling and pressure are the server's, whichever model's card shows them.
        let budget = (reading.activity?.memoryMax).flatMap { $0 > 0 ? $0 : nil } ?? status?.memoryMax.flatMap { $0 > 0 ? $0 : nil }
        server.memoryBudgetGB = budget.map { $0 / 1_073_741_824 }
        var warning: String?
        if let pressure = reading.activity?.pressure, pressure != "ok" {
            server.extras.memoryPressure = pressure
            warning = "Memory pressure is \(pressure): oMLX may unload idle models."
        } else if status == nil, reading.statusDenied {
            warning = "\(target.address) wants an API key. Add the server's key to this engine to see its figures."
        } else if status != nil, reading.activity == nil, reading.activityDenied || state?.activityDenied != nil {
            warning = "Live speed needs the server's main API key\(target.key == "local" ? " (oMLX settings → API key)" : ""). Totals still show."
        }
        server.warning = warning

        let models = reading.models
        guard !models.isEmpty else {
            // Nothing loaded: the server's own figures on one card.
            fillTotals(&server, status, reading: reading)
            return [server]
        }

        // The server's totals go on each model's card only when oMLX gave each model's own; otherwise on the first
        // card alone, so the summary bar doesn't count them once per model.
        let perModel = models.count == 1 || models.allSatisfy { reading.modelStatus[$0] != nil }
        return models.enumerated().map { entry -> ServerSnapshot in
            let (index, model) = entry
            var card = server
            card.id = "\(id):\(target.key):\(model)"
            card.model = model
            card.cardKey = model
            let activity = reading.activity?.models[model]
            if activity?.loading == true { card.status = .loading }
            card.extras.prefillHelper = state?.helpers[model]
            if models.count == 1 {
                fillTotals(&card, status, reading: reading)
            } else if perModel, let own = reading.modelStatus[model] {
                fillTotals(&card, own, reading: nil)
            } else if index == 0 && !perModel && status != nil {
                fillTotals(&card, status, reading: reading)
                if reading.activity?.pressure.map({ $0 != "ok" }) != true {
                    card.warning = "Figures for all \(models.count) models on this server." +
                        (reading.activity == nil ? " Each model's own, and live speed, need the server's main API key." : "")
                }
            }
            if let activity, models.count > 1 {
                card.generationTPS = activity.generationTPS
                card.promptTPS = activity.prefillTPS
                card.activeRequests = activity.active
                card.deferredRequests = activity.waiting
                card.contextUsedFraction = activity.contextUsedFraction
                if activity.size > 0 { card.memoryUsedGB = activity.size / 1_073_741_824 }
            }
            return card
        }
    }

    /// The figures in `status` (a server's or one model's), plus the server's live ones when `reading` is given.
    private func fillTotals(_ snapshot: inout ServerSnapshot, _ status: OMLX.Status?, reading: OMLX.Reading?) {
        if let status {
            snapshot.requestsServed = status.requests
            snapshot.tokensGenerated = status.completionTokens
            snapshot.promptTokens = status.promptTokens
            snapshot.cachedTokens = status.cachedTokens
            snapshot.cacheHitRate = status.promptTokens > 0 ? status.cacheEfficiency / 100 : nil
            snapshot.averageGenerationTPS = status.averageGenerationTPS > 0 ? status.averageGenerationTPS : nil
            snapshot.extras.averagePromptTPS = status.averagePrefillTPS > 0 ? status.averagePrefillTPS : nil
            if status.ssdBytes != nil || status.hotCacheBytes != nil {
                var cache = EngineExtras.CacheDetail()
                cache.diskBytes = status.ssdBytes
                cache.diskLimitBytes = status.ssdLimit.flatMap { $0 > 0 ? $0 : nil }
                cache.entries = status.ssdFiles
                cache.memoryBytes = status.hotCacheBytes.flatMap { $0 > 0 ? $0 : nil }
                snapshot.extras.cache = cache
            }
            if reading != nil {
                snapshot.activeRequests = status.activeRequests
                snapshot.deferredRequests = status.waitingRequests
                if status.memoryUsed > 0 { snapshot.memoryUsedGB = status.memoryUsed / 1_073_741_824 }
            }
        }
        if let activity = reading?.activity {
            snapshot.generationTPS = activity.generationTPS
            snapshot.promptTPS = activity.prefillTPS
            snapshot.activeRequests = activity.active
            snapshot.deferredRequests = activity.waiting
            if activity.memoryUsed > 0 { snapshot.memoryUsedGB = activity.memoryUsed / 1_073_741_824 }
            snapshot.contextUsedFraction = activity.contextUsedFraction
        }
    }

    /// Adds what a server served since the last poll to Usage, under the model that served it. oMLX reports
    /// totals, not single requests, so a poll that saw several requests finish records them together.
    private func recordUsage(_ reading: OMLX.Reading, for target: OMLX.Target) {
        guard let status = reading.status else { return }
        let server = UsageStore.serverKey(host: target.host, port: target.port)
        // With the usage history, the request log gets timed rows from it, and the totals below go only to Usage.
        let timed = recordTimings(reading, for: target, server: server)
        let before = states[target.key]?.totals
        let beforeModels = states[target.key]?.modelTotals ?? [:]
        states[target.key, default: State()].totals = status
        states[target.key, default: State()].modelTotals = beforeModels.merging(reading.modelStatus) { $1 }
        // The first reading is the baseline; totals that drop mean the server restarted or its stats were cleared.
        guard let before, status.requests >= before.requests, status.promptTokens >= before.promptTokens,
              status.completionTokens >= before.completionTokens else {
            states[target.key, default: State()].modelTotals = reading.modelStatus
            return
        }
        var left = (requests: status.requests - before.requests,
                    prompt: status.promptTokens - before.promptTokens,
                    cached: max(0, status.cachedTokens - before.cachedTokens),
                    output: status.completionTokens - before.completionTokens)
        guard left.requests > 0 else { return }

        // Each model whose own totals oMLX gave, then whatever is left under the server's model.
        for (model, now) in reading.modelStatus.sorted(by: { $0.key < $1.key }) {
            guard let then = beforeModels[model], now.requests >= then.requests else { continue }
            let requests = min(left.requests, now.requests - then.requests)
            guard requests > 0 else { continue }
            let prompt = min(left.prompt, max(0, now.promptTokens - then.promptTokens))
            let cached = min(left.cached, max(0, now.cachedTokens - then.cachedTokens))
            let output = min(left.output, max(0, now.completionTokens - then.completionTokens))
            UsageStore.shared.record(prompt: prompt, cached: cached, output: output, model: model, client: "—",
                                     server: server, requests: requests)
            if !timed {
                RequestLogStore.shared.add(LoggedRequest(server: server, engine: displayName, model: model, requests: requests,
                                                         prompt: prompt, cached: cached, output: output))
            }
            left = (left.requests - requests, left.prompt - prompt, left.cached - cached, left.output - output)
        }
        guard left.requests > 0 else { return }
        let model = status.loadedModels.count == 1 ? status.loadedModels[0] : (status.defaultModel ?? "oMLX")
        UsageStore.shared.record(prompt: left.prompt, cached: left.cached, output: left.output,
                                 model: model, client: "—", server: server, requests: left.requests)
        if !timed {
            RequestLogStore.shared.add(LoggedRequest(server: server, engine: displayName, model: model, requests: left.requests,
                                                     prompt: left.prompt, cached: left.cached, output: left.output))
        }
    }

    /// Logs the requests the usage history counted since the last time it was read, model by model, with the
    /// time they spent reading their prompts and writing. Returns whether the history is used: false when the
    /// server keeps none (an older oMLX, or history turned off), or hasn't answered yet.
    private func recordTimings(_ reading: OMLX.Reading, for target: OMLX.Target, server: String) -> Bool {
        let key = target.key
        if reading.servedMissing {
            states[key, default: State()].servedMissing = Date()
            states[key, default: State()].served = nil
            return false
        }
        if let status = reading.status, let before = states[key]?.totals, status.requests != before.requests {
            states[key, default: State()].servedUntil = Date().addingTimeInterval(20)
        }
        // Not read this poll: the requests show up in the next reading that is.
        guard let now = reading.served else { return states[key]?.served != nil }
        states[key, default: State()].servedMissing = nil
        let before = states[key]?.served
        states[key, default: State()].served = now
        // The first reading is the baseline, and a new day starts the history's totals again.
        guard let before, before.day == now.day else { return true }
        for row in OMLX.timedRows(from: before, to: now, server: server, engine: displayName) {
            RequestLogStore.shared.add(row)
        }
        return true
    }
}

enum OMLX {
    /// One server to watch.
    struct Target: Equatable {
        /// "local" for the server found on this Mac, else the saved engine's id.
        let key: String
        /// The name the user gave it, for saved engines.
        let name: String?
        let host: String
        let port: Int
        let apiKey: String

        var isLocal: Bool { OMLX.isLoopback(host) }
        var address: String { "\(host):\(port)" }
    }

    struct Status: Equatable {
        var version: String?
        var uptime: TimeInterval = 0
        var defaultModel: String?
        var loadedModels: [String] = []
        var activeRequests = 0
        var waitingRequests = 0
        var requests = 0
        var promptTokens = 0
        var completionTokens = 0
        var cachedTokens = 0
        /// Percent of prompt tokens served from the cache.
        var cacheEfficiency = 0.0
        var averageGenerationTPS = 0.0
        var averagePrefillTPS = 0.0
        /// The SSD prompt cache (`runtime_cache` of the admin stats): bytes on disk, the disk limit, files, and
        /// the in-memory hot cache.
        var ssdBytes: Double?
        var ssdLimit: Double?
        var ssdFiles: Int?
        var hotCacheBytes: Double?
        var memoryUsed = 0.0
        var memoryMax: Double?
    }

    /// One loaded (or loading) model's share of the activity endpoint.
    struct ModelActivity: Equatable {
        var generationTPS = 0.0
        var prefillTPS = 0.0
        var active = 0
        var waiting = 0
        /// Bytes the model takes in memory, as loaded or as oMLX estimates it.
        var size = 0.0
        var loading = false
        var contextUsedFraction: Double?
        /// The prefill helper a prompt is being read with right now ("via <name>" on the prompt), if any.
        var helper: String?
    }

    struct Activity: Equatable {
        /// Each model by id, in the order oMLX lists them.
        var models: [String: ModelActivity] = [:]
        var modelOrder: [String] = []
        var generationTPS = 0.0
        var prefillTPS = 0.0
        var active = 0
        var waiting = 0
        var memoryUsed = 0.0
        var memoryMax = 0.0
        /// The furthest prompt being read, as a share of its length; nil when none is.
        var contextUsedFraction: Double?
        var pressure: String?
    }

    struct Reading {
        var reachable = false
        var isOMLX = false
        var loading = false
        var status: Status?
        var statusDenied = false
        var activity: Activity?
        var activityDenied = false
        /// Each loaded model's own totals, read only when several are loaded and the key allows it.
        var modelStatus: [String: Status] = [:]
        /// Today's usage history, when it was asked for and answered; whether the server said it keeps none.
        var served: Served?
        var servedMissing = false
        /// Each model's prefill helper (oMLX's Prefill Accelerator), when it was asked for and the model has one.
        var helpers: [String: PrefillHelper] = [:]
        /// The helper endpoint was asked for and answered for none of the models (Distributed Inference off, an
        /// oMLX before 0.8, or a key that isn't the main one).
        var helpersMissing = false
        var helpersAsked = false

        /// The models loaded or loading: those `/api/status` lists, then any only the activity endpoint shows.
        var models: [String] {
            let loaded = status?.loadedModels ?? []
            return loaded + (activity?.modelOrder ?? []).filter { !loaded.contains($0) }
        }
    }

    static func isLoopback(_ host: String) -> Bool {
        ["127.0.0.1", "localhost", "::1", "[::1]", "0.0.0.0"].contains(host.lowercased())
    }

    /// What one model served on a day, from oMLX's usage history: requests, tokens, and the seconds spent.
    struct ServedModel: Equatable {
        var requests = 0
        var prompt = 0
        var cached = 0
        var output = 0
        var prefillSeconds = 0.0
        var generationSeconds = 0.0
    }

    /// The usage history's totals for one day (the day's start, as oMLX gives it), by model.
    struct Served: Equatable {
        var day: String
        var models: [String: ServedModel] = [:]
    }

    /// When to read the usage history.
    enum ServedAsk: Equatable {
        case never, always
        /// Only when the server's request count isn't this one (nil: always).
        case ifRequestsChangedFrom(Int?)
    }

    /// The rows for what each model served between two readings of the usage history, timed. A model whose
    /// totals went down (history cleared) is skipped.
    static func timedRows(from before: Served, to now: Served, server: String, engine: String,
                          at date: Date = Date()) -> [LoggedRequest] {
        var rows: [LoggedRequest] = []
        for (model, after) in now.models.sorted(by: { $0.key < $1.key }) {
            let then = before.models[model] ?? ServedModel()
            guard after.requests > then.requests, after.prompt >= then.prompt, after.output >= then.output,
                  after.cached >= then.cached else { continue }
            var row = LoggedRequest(server: server, engine: engine, model: model, requests: after.requests - then.requests,
                                    prompt: after.prompt - then.prompt, cached: after.cached - then.cached,
                                    output: after.output - then.output, at: date)
            let prefill = after.prefillSeconds - then.prefillSeconds
            let generation = after.generationSeconds - then.generationSeconds
            if prefill > 0 { row.prefillMs = prefill * 1000 }
            if generation > 0 { row.decodeMs = generation * 1000 }
            rows.append(row)
        }
        return rows
    }

    /// Today's usage history from `GET /admin/api/usage?range=today`: nil when it isn't kept (turned off, or
    /// unavailable).
    static func served(from json: [String: Any]) -> Served? {
        guard json["enabled"] as? Bool != false, json["available"] as? Bool != false,
              let models = json["models"] as? [[String: Any]] else { return nil }
        var served = Served(day: json["start"] as? String ?? "")
        for model in models {
            guard let id = model["model_id"] as? String, !id.isEmpty else { continue }
            served.models[id] = ServedModel(requests: int(model["requests"]), prompt: int(model["prompt_tokens"]),
                                            cached: int(model["cached_tokens"]), output: int(model["completion_tokens"]),
                                            prefillSeconds: double(model["prefill_seconds"]),
                                            generationSeconds: double(model["generation_seconds"]))
        }
        return served
    }

    static func read(_ target: OMLX.Target, activity askActivity: Bool, served askServed: ServedAsk = .never,
                     helpers askHelpers: Bool = false) async -> Reading {
        var reading = Reading()
        guard let health = await get(target, "/health", key: "", timeout: target.isLocal ? 1.5 : 3) else { return reading }
        reading.reachable = true
        // oMLX's /health answers {"status": "healthy" | "loading", "default_model", "engine_pool", "mcp"}.
        guard let object = health.json, object["engine_pool"] != nil, object["status"] as? String != nil else { return reading }
        reading.isOMLX = true
        reading.loading = health.code == 503 || object["status"] as? String == "loading"

        async let statusResponse = get(target, "/api/status", key: target.apiKey, timeout: 3)
        async let activityResponse = activity(target, ask: askActivity)
        if let response = await statusResponse {
            if response.code == 200, let json = response.json { reading.status = status(from: json) }
            reading.statusDenied = response.code == 401 || response.code == 403
        }
        if let response = await activityResponse {
            if response.code == 200, let json = response.json { reading.activity = activity(from: json) }
            reading.activityDenied = response.code == 401 || response.code == 403
        }

        // Today's usage history, for timing the requests that finished.
        let readServed: Bool
        switch askServed {
        case .never: readServed = false
        case .always: readServed = true
        case .ifRequestsChangedFrom(let requests): readServed = requests == nil || reading.status?.requests != requests
        }
        if readServed, let response = await get(target, "/admin/api/usage?range=today", key: target.apiKey, timeout: 3) {
            // Anything but the history (an older oMLX, history off, a key that isn't the main one) means none.
            reading.served = response.code == 200 ? response.json.flatMap(served(from:)) : nil
            reading.servedMissing = reading.served == nil
        }

        // With several models loaded, each one's own totals, from the endpoint oMLX's own dashboard uses.
        let models = reading.models
        // With one, the same endpoint's server-wide figures for the SSD cache.
        if models.count <= 1, reading.activity != nil,
           let response = await get(target, "/admin/api/stats", key: target.apiKey, timeout: 3),
           response.code == 200, let json = response.json, json["runtime_cache"] != nil {
            let cache = status(from: json)
            reading.status?.ssdBytes = cache.ssdBytes
            reading.status?.ssdLimit = cache.ssdLimit
            reading.status?.ssdFiles = cache.ssdFiles
            reading.status?.hotCacheBytes = cache.hotCacheBytes
        }
        if models.count > 1, reading.activity != nil {
            reading.modelStatus = await withTaskGroup(of: (String, Status?).self) { group in
                for model in models {
                    group.addTask {
                        var query = CharacterSet.urlQueryAllowed
                        query.remove(charactersIn: "&+=?#")
                        let id = model.addingPercentEncoding(withAllowedCharacters: query) ?? model
                        guard let response = await get(target, "/admin/api/stats?model=\(id)", key: target.apiKey, timeout: 3),
                              response.code == 200, let json = response.json, json["total_requests"] != nil else { return (model, nil) }
                        return (model, status(from: json))
                    }
                }
                var found: [String: Status] = [:]
                for await (model, status) in group { if let status { found[model] = status } }
                return found
            }
        }

        // Each model's prefill helper: asked from time to time, and on every poll while a prompt is read with one.
        let activityNow = reading.activity
        let offloading = models.contains { activityNow?.models[$0]?.helper != nil }
        if (askHelpers || offloading), reading.activity != nil, !models.isEmpty {
            reading.helpersAsked = true
            let answers = await withTaskGroup(of: (String, Int?, PrefillHelper?).self) { group in
                for model in models {
                    group.addTask {
                        let id = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? model
                        guard let response = await get(target, "/admin/api/prefill-helper/models/\(id)", key: target.apiKey, timeout: 3)
                        else { return (model, nil, nil) }
                        return (model, response.code, response.code == 200 ? response.json.flatMap(prefillHelper(from:)) : nil)
                    }
                }
                var answers: [(String, Int?, PrefillHelper?)] = []
                for await answer in group { answers.append(answer) }
                return answers
            }
            for (model, _, helper) in answers { if let helper { reading.helpers[model] = helper } }
            // Missing only when the server answered and refused every model (not when it didn't answer).
            reading.helpersMissing = !answers.isEmpty && answers.allSatisfy { $0.1 != nil && $0.1 != 200 }
        }
        for model in models {
            guard let name = reading.activity?.models[model]?.helper else { continue }
            var helper = reading.helpers[model] ?? PrefillHelper(name: name)
            if helper.name.isEmpty { helper.name = name }
            helper.reading = true
            reading.helpers[model] = helper
        }
        return reading
    }

    /// A model's helper from `GET /admin/api/prefill-helper/models/{id}`; nil when the model has none ("unloaded",
    /// "off") or the answer isn't one.
    static func prefillHelper(from json: [String: Any]) -> PrefillHelper? {
        guard let state = json["state"] as? String, !["unloaded", "off", ""].contains(state) else { return nil }
        var helper = PrefillHelper()
        helper.state = state
        helper.name = json["name"] as? String ?? ""
        helper.link = json["link"] as? String
        helper.device = (json["device"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        helper.held = (json["held"] as? NSNumber)?.intValue
        helper.used = (json["layers"] as? NSNumber)?.intValue
        if let last = json["last_prompt"] as? [String: Any] {
            helper.lastTokens = (last["tokens"] as? NSNumber)?.intValue
            helper.lastSeconds = (last["seconds"] as? NSNumber)?.doubleValue
            helper.lastAt = (last["at"] as? NSNumber)?.doubleValue
        }
        helper.outOfMemory = json["out_of_memory"] as? Bool == true
        helper.reason = (json["reason"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        // A helper oMLX hasn't named yet still says which machine it is.
        if helper.name.isEmpty, let node = json["node_id"] as? String { helper.name = String(node.prefix(8)) }
        return helper
    }

    private static func activity(_ target: Target, ask: Bool) async -> (code: Int, json: [String: Any]?)? {
        guard ask else { return nil }
        return await get(target, "/admin/api/activity", key: target.apiKey, timeout: 3)
    }

    private static func status(from json: [String: Any]) -> Status {
        var status = Status()
        status.version = json["version"] as? String
        status.uptime = double(json["uptime_seconds"])
        status.defaultModel = (json["default_model"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        status.loadedModels = json["loaded_models"] as? [String] ?? []
        status.activeRequests = int(json["active_requests"])
        status.waitingRequests = int(json["waiting_requests"])
        status.requests = int(json["total_requests"])
        status.promptTokens = int(json["total_prompt_tokens"])
        status.completionTokens = int(json["total_completion_tokens"])
        status.cachedTokens = int(json["total_cached_tokens"])
        status.cacheEfficiency = double(json["cache_efficiency"])
        status.averageGenerationTPS = double(json["avg_generation_tps"])
        status.averagePrefillTPS = double(json["avg_prefill_tps"])
        if let cache = json["runtime_cache"] as? [String: Any] {
            status.ssdBytes = (cache["total_size_bytes"] as? NSNumber)?.doubleValue
            status.ssdLimit = (cache["disk_max_bytes"] as? NSNumber)?.doubleValue
            status.ssdFiles = (cache["total_num_files"] as? NSNumber)?.intValue
            status.hotCacheBytes = (cache["hot_cache_size_bytes"] as? NSNumber)?.doubleValue
        }
        status.memoryUsed = double(json["model_memory_used"])
        status.memoryMax = json["model_memory_max"].map(double)
        return status
    }

    static func activity(from json: [String: Any]) -> Activity? {
        guard let models = json["active_models"] as? [String: Any] else { return nil }
        var activity = Activity()
        activity.active = int(models["total_active_requests"])
        activity.waiting = int(models["total_waiting_requests"])
        activity.memoryUsed = double(models["model_memory_used"])
        activity.memoryMax = double(models["model_memory_max"])
        if let pressure = models["memory_pressure"] as? [String: Any], pressure["enabled"] as? Bool == true {
            activity.pressure = pressure["pressure_level"] as? String
        }
        for model in models["models"] as? [[String: Any]] ?? [] {
            var one = ModelActivity()
            one.active = int(model["active_requests"])
            one.waiting = int(model["waiting_requests"])
            one.loading = model["is_loading"] as? Bool == true
            one.size = double(model["actual_size"]) > 0 ? double(model["actual_size"]) : double(model["estimated_size"])
            for request in model["generating"] as? [[String: Any]] ?? [] {
                one.generationTPS += double(request["tokens_per_second"])
            }
            for request in model["prefilling"] as? [[String: Any]] ?? [] {
                one.prefillTPS += double(request["speed"])
                if let detail = request["detail"] as? String, detail.hasPrefix("via "), one.helper == nil {
                    let name = detail.dropFirst(4).trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { one.helper = name }
                }
                let total = double(request["total"])
                if total > 0 {
                    one.contextUsedFraction = max(one.contextUsedFraction ?? 0, min(1, double(request["processed"]) / total))
                }
            }
            activity.generationTPS += one.generationTPS
            activity.prefillTPS += one.prefillTPS
            if let fraction = one.contextUsedFraction {
                activity.contextUsedFraction = max(activity.contextUsedFraction ?? 0, fraction)
            }
            if let id = model["id"] as? String, !id.isEmpty, activity.models[id] == nil {
                activity.models[id] = one
                activity.modelOrder.append(id)
            }
        }
        return activity
    }

    private static func get(_ target: OMLX.Target, _ path: String, key: String,
                            timeout: TimeInterval) async -> (code: Int, json: [String: Any]?)? {
        let host = target.host.contains(":") && !target.host.hasPrefix("[") ? "[\(target.host)]" : target.host
        guard let url = URL(string: "http://\(host):\(target.port)\(path)") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        guard let (data, response) = try? await HTTPFetch.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        return (http.statusCode, try? JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private static func int(_ value: Any?) -> Int { (value as? NSNumber)?.intValue ?? 0 }
    private static func double(_ value: Any?) -> Double { (value as? NSNumber)?.doubleValue ?? 0 }

    // MARK: Settings on this Mac

    /// Where oMLX keeps settings.json: `OMLX_BASE_PATH`, else the folder the oMLX app moved it to, else ~/.omlx.
    static var basePath: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        if let env = ProcessInfo.processInfo.environment["OMLX_BASE_PATH"], !env.isEmpty {
            return URL(fileURLWithPath: (env as NSString).expandingTildeInPath)
        }
        let bootstrap = home.appendingPathComponent("Library/Application Support/oMLX/base-path")
        if let raw = try? String(contentsOf: bootstrap, encoding: .utf8) {
            let path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !path.isEmpty { return URL(fileURLWithPath: (path as NSString).expandingTildeInPath) }
        }
        return home.appendingPathComponent(".omlx")
    }

    /// The port and main API key in this Mac's oMLX settings; port 8000 and no key when there are none.
    static func localSettings() -> (port: Int, apiKey: String) {
        let url = basePath.appendingPathComponent("settings.json")
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return (8000, "") }
        let server = json["server"] as? [String: Any]
        let port = int(server?["port"])
        let auth = json["auth"] as? [String: Any]
        return ((1...65535).contains(port) ? port : 8000, auth?["api_key"] as? String ?? "")
    }
}
