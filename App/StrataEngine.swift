import Foundation

/// Strata (github.com/Niko1221/Strata): a local server for large mixture-of-experts models that keeps what doesn't fit
/// in VRAM in system RAM. It runs on NVIDIA, AMD and Intel GPUs on Linux and Windows, and on Apple silicon with its
/// Metal engine, so it is found on this computer on Linux and on a Mac. `strata serve` listens on 8095 by default; the
/// Strata app and `strata launch` use 8080.
///
/// - `GET /health` (never needs the key): `{"status": "ok", "service": "strata", "model", "max_context", "loaded"…}`.
/// - `GET /metrics` (the key when one is set): JSON, what Strata's own Monitor tab shows. `engine` (model, context,
///   version, KV type, experts in VRAM, drafter), `live` (state, queued, tok/s, prefill speed, the batch slots),
///   `requests` (the last finished ones, newest first: tokens, cache reuse, prompt and decode time, first token,
///   expert-cache hit rate, drafts), `totals` since start (requests, prompt, reused and output tokens, prompt and
///   decode milliseconds, drafts offered and accepted, tool-call repairs) and `hardware` (GPU load, memory,
///   temperature and power, RAM).
@MainActor
final class StrataEngine: HTTPEngine {
    init() { super.init(kind: .strata) }

    override var keyHint: String { "Add the server's key (--api-key, STRATA_API_KEY or \"api_key\" in its config) to this engine." }

    nonisolated override func localCandidates() -> [LocalCandidate] {
        let key = ProcessInfo.processInfo.environment["STRATA_API_KEY"].flatMap { $0 == "none" ? nil : $0 } ?? ""
        return StrataFamily.runningServers(named: "strata", keyVariable: "STRATA_API_KEY")
            + [LocalCandidate(port: 8095, apiKey: key), LocalCandidate(port: 8080, apiKey: key)]
    }

    nonisolated override func read(_ target: EngineTarget) async -> EngineReading {
        await StrataFamily.read(target, variant: .strata)
    }
}

/// Basalt (github.com/jesdga95/basalt): a fork of Strata for NVIDIA Blackwell GPUs (compute capability 12.0) on Linux
/// and Windows, serving several configured models through a router that swaps them in and out. It needs CUDA, so on
/// a Mac it is only added by the address of the machine running it. Default port 8080, shared with llama.cpp:
/// Basalt sits before llama.cpp and claims a port only once its `/health` says `"service": "basalt"`.
///
/// Its routes are Strata's, with a few differences in `/metrics`: `totals` names its counters `prompt` and
/// `written`, `live.slots` is a summary (total, active, queue depth), `hardware` lists each GPU, and it adds the
/// configured `models`, the model `swap` under way, the `best` decode and prefill speeds, and the experts only the
/// model file holds (`engine.spill`, read from the SSD).
@MainActor
final class BasaltEngine: HTTPEngine {
    init() { super.init(kind: .basalt) }

    override var keyHint: String { "Add the server's key (basalt serve --api-key) to this engine." }

    nonisolated override func localCandidates() -> [LocalCandidate] {
        #if os(Linux)
        // An Adamant server runs `bin/basalt` too; the ones in a folder named after Adamant are Adamant's.
        return StrataFamily.runningServers(named: "basalt", keyVariable: nil, excluding: "adamant") + [LocalCandidate(port: 8080)]
        #else
        // Basalt needs an NVIDIA Blackwell GPU: there is none on a Mac to find.
        return []
        #endif
    }

    nonisolated override func read(_ target: EngineTarget) async -> EngineReading {
        await StrataFamily.read(target, variant: .basalt)
    }
}

/// Adamant (github.com/nixcat-dev/adamant): a fork of Basalt for NVIDIA Ada Lovelace (RTX 40-series, compute
/// capability 8.9) and Ampere (RTX 30-series, 8.6) GPUs on Linux and Windows, with an optional second GPU as a peer
/// expert tier. It keeps Basalt's binary, server and routes unchanged (`bin/basalt serve`, `"service": "basalt"` in
/// `/health`, the same JSON `/metrics`), so it is told apart by the GPU `/metrics` names: Basalt can't run on Ada or
/// Ampere, Adamant runs on nothing else. It needs CUDA, so on a Mac it is only added by the address of the machine
/// running it. Default port 8080.
///
/// Adamant sits before Basalt and llama.cpp. On this machine it claims a server whose command line runs from a folder
/// named after Adamant, or one whose GPUs are Ada or Ampere; Basalt leaves both alone. A saved Adamant engine reads
/// any Basalt-style server at its address.
@MainActor
final class AdamantEngine: HTTPEngine {
    init() { super.init(kind: .adamant) }

    override var keyHint: String { "Add the server's key (basalt serve --api-key) to this engine." }

    nonisolated override func localCandidates() -> [LocalCandidate] {
        #if os(Linux)
        // Servers run from an Adamant folder are Adamant's; any other Basalt-style server, and 8080, are Adamant's
        // only when their GPUs say so.
        let named = StrataFamily.runningServers(named: "adamant", keyVariable: nil)
        let others = StrataFamily.runningServers(named: "basalt", keyVariable: nil, excluding: "adamant")
            .map { LocalCandidate(port: $0.port, apiKey: $0.apiKey, vouched: false) }
        return named + others + [LocalCandidate(port: 8080)]
        #else
        // Adamant needs an NVIDIA Ada or Ampere GPU and CUDA: there is none on a Mac to find.
        return []
        #endif
    }

    nonisolated override func read(_ target: EngineTarget) async -> EngineReading {
        await StrataFamily.read(target, variant: .adamant)
    }
}

/// What Strata, Basalt and Adamant share: the same server, read the same way.
enum StrataFamily {
    /// Which of the family a server is read as. Basalt and Adamant answer alike (`"service": "basalt"`).
    enum Variant: Sendable {
        case strata, basalt, adamant
        var service: String { self == .strata ? "strata" : "basalt" }
    }

    nonisolated static func read(_ target: EngineTarget, variant: Variant) async -> EngineReading {
        var reading = EngineReading()
        guard let health = await EngineHTTP.get(target, "/health") else { return reading }
        reading.reachable = true
        guard health.ok, let json = health.json, json["service"] as? String == variant.service else { return reading }
        guard let metrics = await EngineHTTP.get(target, "/metrics", timeout: target.isLocal ? 2 : 4) else { return reading }
        if metrics.denied {
            // Without the key the GPUs are unknown: a server found here is Adamant's only when its folder says so.
            reading.identified = variant != .adamant || target.isSaved || target.vouched
            reading.denied = true
            reading.model = json["model"] as? String
            reading.usableContext = JSONValue.int(json["max_context"])
            return reading
        }
        let figures = metrics.ok ? metrics.json : nil
        if !target.isSaved, !claims(variant, figures, vouched: target.vouched) { return reading }
        return parse(metrics: figures, health: json)
    }

    /// Whether a Basalt-style server found on this machine (not a saved one) belongs to Basalt or Adamant: Adamant
    /// when it runs from an Adamant folder (`vouched`) or on Ada or Ampere GPUs, Basalt otherwise.
    nonisolated static func claims(_ variant: Variant, _ metrics: [String: Any]?, vouched: Bool) -> Bool {
        let adaOrAmpere = metrics.flatMap { hardware($0).name }.map(isAdaOrAmpere) ?? false
        switch variant {
        case .strata: return true
        case .basalt: return !adaOrAmpere
        case .adamant: return vouched || adaOrAmpere
        }
    }

    /// Whether an NVIDIA GPU name is an Ada Lovelace or Ampere card (what Adamant runs on): GeForce RTX 30 and 40,
    /// RTX A-series and RTX … Ada workstation cards, and the A- and L-series data-centre cards.
    nonisolated static func isAdaOrAmpere(_ name: String) -> Bool {
        let lowered = name.lowercased()
        if lowered.contains("blackwell") { return false }
        let words = lowered.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        for (index, word) in words.enumerated() {
            // GeForce RTX 3050-3090 Ti, 4050-4090; RTX A2000-A6000.
            if word == "rtx", index + 1 < words.count {
                let next = words[index + 1]
                if next.count == 4, next.hasPrefix("3") || next.hasPrefix("4"), next.allSatisfy(\.isNumber) { return true }
                if next.count == 5, next.hasPrefix("a"), next.dropFirst().allSatisfy(\.isNumber) { return true }
            }
            // RTX 6000 Ada Generation, RTX 4000 SFF Ada.
            if word == "ada" { return true }
            // A100, A40, A30, A10, A10G, A16, A2, L40, L40S, L20, L4.
            if ["a100", "a800", "a40", "a30", "a10", "a10g", "a16", "a2", "l40", "l40s", "l20", "l4"].contains(word) { return true }
        }
        return false
    }

    // MARK: Reading the answers

    /// Everything one poll learns from `/health` and `/metrics`. Separate from the HTTP so the tests can feed it
    /// sample answers.
    nonisolated static func parse(metrics: [String: Any]?, health: [String: Any]) -> EngineReading {
        var reading = EngineReading()
        reading.reachable = true
        reading.identified = true
        let basalt = health["service"] as? String == "basalt"
        let engine = metrics?["engine"] as? [String: Any] ?? [:]
        let live = metrics?["live"] as? [String: Any] ?? [:]
        let totals = metrics?["totals"] as? [String: Any] ?? [:]
        reading.model = (engine["model"] as? String ?? health["model"] as? String).map(modelName)
        reading.usableContext = JSONValue.int(engine["max_context"]).flatMap { $0 > 0 ? $0 : nil } ?? JSONValue.int(health["max_context"])
        reading.version = (engine["version"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let state = live["state"] as? String ?? ""
        reading.loading = state == "loading" || health["loading"] as? Bool == true || health["swap"] is [String: Any]
        guard let metrics else { return reading }
        reading.detailed = true

        // What runs now.
        if let slots = live["slots"] as? [String: Any] {
            // Basalt: a summary of its slots.
            reading.slots = JSONValue.int(slots["total"])
            reading.active = JSONValue.int(slots["active"])
        } else {
            // Strata: with --parallel, one row per batch slot; otherwise one request at a time.
            let rows = live["slots"] as? [[String: Any]] ?? []
            reading.slots = JSONValue.int(live["parallel"]).flatMap { $0 > 0 ? $0 : nil } ?? 1
            reading.active = JSONValue.int(live["running"])
                ?? (rows.isEmpty ? (state == "reading" || state == "generating" ? 1 : 0)
                    : rows.filter { $0["state"] as? String != "idle" }.count)
        }
        reading.waiting = JSONValue.int(live["queued"])
        reading.generationTPS = state == "generating" ? JSONValue.double(live["tok_s"]) ?? 0 : 0
        reading.promptTPS = state == "reading" ? JSONValue.double(live["prefill_tok_s_mean"]) ?? 0 : 0
        if let context = reading.usableContext, context > 0, let prompt = JSONValue.int(live["prompt_tokens"]) {
            reading.contextUsedFraction = Double(prompt + (JSONValue.int(live["generated"]) ?? 0)) / Double(context)
        }

        // Totals since the server started; Basalt names two of them differently.
        if let since = JSONValue.double(totals["since"]), since > 0 { reading.startedAt = Date(timeIntervalSince1970: since) }
        reading.requests = JSONValue.int(totals["requests"])
        reading.promptTokens = JSONValue.int(totals["prompt_tokens"]) ?? JSONValue.int(totals["prompt"])
        reading.completionTokens = JSONValue.int(totals["output_tokens"]) ?? JSONValue.int(totals["written"])
        reading.cachedTokens = JSONValue.int(totals["reused"])
        if let prompt = reading.promptTokens, prompt > 0, let cached = reading.cachedTokens {
            reading.cacheHitRate = min(1, Double(cached) / Double(prompt))
        }
        reading.promptSeconds = JSONValue.double(totals["prompt_ms"]).map { $0 / 1000 }
        reading.decodeSeconds = JSONValue.double(totals["decode_ms"]).map { $0 / 1000 }

        // Finished requests, oldest first, for the request log and the request table.
        let rows = Array((metrics["requests"] as? [[String: Any]] ?? []).reversed())
        reading.recentRequests = rows.compactMap(request)

        // Speculative decoding: Strata counts drafts since start; Basalt only per request.
        let drafting = (engine["drafting"] as? String)?.lowercased()
        if let drafting, drafting != "off" {
            reading.drafter = ["mtp": "MTP", "dflash2": "DFlash 2", "dflash": "DFlash", "dspark": "DSpark"][drafting] ?? drafting
        } else if drafting == nil, JSONValue.int(engine["spec"]).map({ $0 > 0 }) == true {
            reading.drafter = "MTP"
        }
        var speculation = EngineExtras.Speculation()
        if let offered = JSONValue.int(totals["drafts_offered"]), offered > 0 {
            speculation.scope = "since start"
            speculation.drafted = offered
            speculation.accepted = JSONValue.int(totals["drafts_accepted"]) ?? 0
        } else {
            let drafted = rows.compactMap { JSONValue.int($0["drafts_offered"]) }.reduce(0, +)
            if drafted > 0 {
                speculation.scope = "recent requests"
                speculation.drafted = drafted
                speculation.accepted = rows.compactMap { JSONValue.int($0["drafts_accepted"]) }.reduce(0, +)
            }
        }
        if speculation.drafted != nil {
            speculation.recentAcceptance = reading.recentRequests.compactMap(\.acceptance)
            let lengths = rows.compactMap { JSONValue.double($0["draft_len"]) }.filter { $0 > 0 }
            if let last = lengths.last {
                speculation.tokensPerPass = last
                reading.draftYield = last
            }
            reading.extras.speculation = speculation
            reading.extras.draftAcceptance = speculation.acceptance
            if reading.drafter == nil { reading.drafter = basalt ? "Drafting" : "MTP" }
        }

        // The GPU (all of Basalt's GPUs together): memory in use against its size.
        let gpu = hardware(metrics)
        if let used = gpu.used { reading.memoryUsedGB = used / 1_073_741_824 }
        if let total = gpu.total, total > 0 { reading.memoryBudgetGB = total / 1_073_741_824 }

        reading.extras.figures = figures(metrics, engine: engine, live: live, totals: totals, gpu: gpu)
        if let swap = metrics["swap"] as? [String: Any], let next = swap["to"] as? String {
            reading.warning = "Switching to \(modelName(next))\((swap["phase"] as? String).map { " (\($0))" } ?? "")."
        }
        return reading
    }

    /// One finished request from `/metrics`' `requests`.
    nonisolated static func request(_ row: [String: Any]) -> RequestStat? {
        guard let output = JSONValue.int(row["output_tokens"]), let started = JSONValue.double(row["time"]) else { return nil }
        let speed = JSONValue.double(row["decode_tok_s"]) ?? 0
        let decodeMs = JSONValue.double(row["decode_ms"]) ?? (speed > 0 ? Double(output) / speed * 1000 : 0)
        let duration = JSONValue.double(row["duration_s"])
        var stat = RequestStat(id: Int(started * 1000), prompt: JSONValue.int(row["prompt_tokens"]) ?? 0,
                               cached: JSONValue.int(row["reused"]) ?? 0, prefillMs: JSONValue.double(row["prompt_ms"]),
                               output: output, decodeMs: decodeMs, tokensPerSecond: speed,
                               finish: (row["finish"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "stop",
                               draftYield: JSONValue.double(row["draft_len"]).flatMap { $0 > 0 ? $0 : nil })
        stat.time = Date(timeIntervalSince1970: started + (duration ?? 0))
        stat.totalMs = duration.map { $0 * 1000 }
        stat.firstTokenMs = (JSONValue.double(row["ttft_s"]) ?? JSONValue.double(row["first_engine_token_s"])).map { $0 * 1000 }
        if let offered = JSONValue.double(row["drafts_offered"]), offered > 0 {
            stat.acceptance = min(1, (JSONValue.double(row["drafts_accepted"]) ?? 0) / offered)
        }
        return stat
    }

    /// A model path's file name without `.basalt` or `.gguf`; a plain name as it is.
    nonisolated static func modelName(_ name: String) -> String {
        var last = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? name
        for suffix in [".basalt", ".gguf"] where last.lowercased().hasSuffix(suffix) { last = String(last.dropLast(suffix.count)) }
        return last
    }

    /// The GPU readings in `hardware`: Strata's flat `gpu_*` keys, or Basalt's `gpus` list added up.
    nonisolated static func hardware(_ metrics: [String: Any]) -> (used: Double?, total: Double?, util: Double?, temp: Double?, power: Double?, name: String?, count: Int) {
        let now = metrics["hardware"] as? [String: Any] ?? [:]
        let fixed = metrics["hardware_static"] as? [String: Any] ?? [:]
        if let gpus = now["gpus"] as? [[String: Any]], !gpus.isEmpty {
            func sum(_ key: String) -> Double? {
                let values = gpus.compactMap { JSONValue.double($0[key]) }
                return values.isEmpty ? nil : values.reduce(0, +)
            }
            let utils = gpus.compactMap { JSONValue.double($0["util"]) }
            let temps = gpus.compactMap { JSONValue.double($0["temp"]) }
            let name = (fixed["gpus"] as? [[String: Any]])?.first?["name"] as? String
            return (sum("mem_used"), sum("mem_total"), utils.max(), temps.max(), sum("power"), name, gpus.count)
        }
        return (JSONValue.double(now["gpu_mem_used"]), JSONValue.double(now["gpu_mem_total"]), JSONValue.double(now["gpu_util"]),
                JSONValue.double(now["gpu_temp"]), JSONValue.double(now["gpu_power"]), fixed["gpu_name"] as? String,
                JSONValue.int(fixed["gpu_count"]) ?? 1)
    }

    /// The rest of what Strata and Basalt report, as named figures on the card.
    private nonisolated static func figures(_ metrics: [String: Any], engine: [String: Any], live: [String: Any], totals: [String: Any],
                                            gpu: (used: Double?, total: Double?, util: Double?, temp: Double?, power: Double?, name: String?, count: Int)) -> [EngineFigure] {
        var figures: [EngineFigure] = []
        func add(_ id: String, _ value: String, _ unit: String? = nil, help: String) {
            figures.append(EngineFigure(id: id, value: value, unit: unit, help: help))
        }
        let rows = metrics["requests"] as? [[String: Any]] ?? []
        let latest = rows.first

        if let state = live["state"] as? String, !state.isEmpty {
            add("State", state, help: "What the engine is doing: reading a prompt, generating, idle, loading or unloaded.")
        }
        if let phase = live["phase"] as? String, !phase.isEmpty { add("Phase", phase, help: "The step the running request is at.") }

        // The model and how it is laid out.
        if let kv = engine["kv"] as? String, !kv.isEmpty {
            let named = ["int8": "8-bit", "q4_0": "4-bit", "fp16": "16-bit"][kv] ?? kv
            let resident = JSONValue.int(engine["kv_resident"])
            add("KV Cache", resident.map { "\(named), \(tokens($0)) in VRAM" } ?? named,
                help: "How the KV cache is stored, and how many positions per layer stay in VRAM when the rest streams from RAM.")
        }
        if let slots = JSONValue.int(engine["expert_slots"]), slots > 0 {
            let mib = JSONValue.double(engine["expert_cache_mib"])
            add("Experts in VRAM", mib.map { "\(tokens(slots)) · \(String(format: "%.1f", $0 / 1024)) GB" } ?? tokens(slots),
                help: "Mixture-of-experts experts kept on the GPU; the others are read from system memory when a token needs them.")
        }
        // A second GPU kept as a peer expert tier (Adamant's `gpu 0,1`): the experts beyond the primary card's.
        if let slots = JSONValue.int(engine["expert_slots"]), let primary = JSONValue.int(engine["expert_slots_primary"]),
           slots > primary, primary > 0 {
            add("Experts on Peer GPU", tokens(slots - primary),
                help: "Experts held in the VRAM of the second GPU, used as a peer tier next to the main card's cache.")
        }
        if let quant = engine["quant"] as? String, !quant.isEmpty {
            add("Quant", quant, help: "The model pack's quantization.")
        }
        if let spill = engine["spill"] as? [String: Any], let experts = JSONValue.int(spill["experts"]), experts > 0 {
            let total = JSONValue.int(spill["total"]) ?? JSONValue.int(engine["expert_total"])
            add("Experts on SSD", total.map { "\(tokens(experts)) / \(tokens($0))" } ?? tokens(experts),
                help: "Experts only the model file holds, read from the disk when a token needs them.")
        }
        if let weights = JSONValue.double(engine["gpu_weight_bytes"]), weights > 0 {
            add("Weights on GPU", String(format: "%.1f", weights / 1_073_741_824), "GiB", help: "Model weights held in VRAM.")
        }
        if let weights = JSONValue.double(engine["host_weight_bytes"]), weights > 0 {
            add("Weights in RAM", String(format: "%.1f", weights / 1_073_741_824), "GiB", help: "Model weights held in system memory.")
        }

        // The latest request: how its experts were found.
        if let hit = JSONValue.double(latest?["hit_rate"]) {
            add("Expert Hits", String(format: "%.1f%%", hit * 100), help: "Of the latest request's expert lookups, the share already in VRAM.")
        }
        if let pcie = JSONValue.double(latest?["pcie_share"]), pcie > 0 {
            add("Over PCIe", String(format: "%.1f%%", pcie * 100), help: "Of the latest request's routed experts, the share the GPU read over PCIe.")
        }
        if let ssd = JSONValue.double(latest?["ssd_share"]), ssd > 0 {
            add("From SSD", String(format: "%.1f%%", ssd * 100), help: "Of the latest request's routed experts, the share read from the disk.")
        }

        // Best speeds this engine has reached (Basalt).
        if let best = metrics["best"] as? [String: Any] {
            if let decode = JSONValue.double((best["decode"] as? [String: Any])?["tok_s"]) {
                add("Best Decode", String(format: "%.1f", decode), "tok/s", help: "The fastest decode of a long enough reply since the engine started.")
            }
            if let prefill = JSONValue.double((best["prefill"] as? [String: Any])?["tok_s"]) {
                add("Best Prefill", String(format: "%.0f", prefill), "tok/s", help: "The fastest prompt read of a long enough prompt since the engine started.")
            }
        }

        // The conversation cache (Strata) and repaired tool calls.
        if let cache = metrics["conversation_cache"] as? [String: Any], cache["enabled"] as? Bool == true {
            let requests = JSONValue.int(cache["requests"]) ?? 0
            let reused = JSONValue.int(cache["requests_reused"]) ?? 0
            add("Conversation Cache", requests > 0 ? "\(reused) / \(requests) reused" : "on",
                help: "Finished conversations kept for reuse, and how many of the recent requests continued one.")
        }
        if let repaired = JSONValue.int(totals["tool_args_repaired"]), repaired > 0 {
            add("Tool Args Repaired", "\(repaired)", help: "Tool calls whose JSON arguments were damaged and read as written.")
        }
        if let unread = JSONValue.int(totals["tool_calls_unread"]), unread > 0 {
            add("Tool Calls as Text", "\(unread)", help: "Tool calls returned as text: an undeclared tool, or a form the template doesn't use.")
        }

        // The models Basalt can switch between.
        if let models = metrics["models"] as? [[String: Any]], models.count > 1 {
            let loaded = models.filter { ($0["status"] as? [String: Any])?["value"] as? String == "loaded" }.count
            add("Models", "\(loaded) / \(models.count) loaded", help: "Models this server is configured with; it loads one at a time and swaps on request.")
        }

        // The GPU as the engine sees it.
        if let name = gpu.name, !name.isEmpty {
            add("GPU", gpu.count > 1 ? "\(gpu.count) × \(name)" : name, help: "The GPU the engine runs on.")
        }
        if let util = gpu.util { add("GPU Load", String(format: "%.0f%%", util), help: "How busy the GPU is, as the engine reads it.") }
        if let temp = gpu.temp { add("GPU Temp", String(format: "%.0f", temp), "°C", help: "The GPU's temperature (the hottest one).") }
        if let power = gpu.power { add("GPU Power", String(format: "%.0f", power), "W", help: "What the GPU draws now.") }
        if let hardware = metrics["hardware"] as? [String: Any], let used = JSONValue.double(hardware["ram_used"]),
           let total = JSONValue.double(hardware["ram_total"]), total > 0 {
            add("RAM", "\(String(format: "%.1f", used / 1_073_741_824)) / \(String(format: "%.1f", total / 1_073_741_824))", "GiB",
                help: "System memory in use on the machine, which holds the experts that don't fit on the GPU.")
        }
        return figures
    }

    private nonisolated static func tokens(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000) }
        if count >= 10_000 { return String(format: "%.0fK", Double(count) / 1000) }
        return "\(count)"
    }

    // MARK: Finding running servers

    /// The ports of each running server whose command line names `name` (the server runs as `python -m serve.server`
    /// from the engine's folder, or as `strata serve`), with its `--api-key` or the key in its environment.
    /// A command line that also names `excluding` (a fork run from its own folder) is left out.
    nonisolated static func runningServers(named name: String, keyVariable: String?, excluding: String? = nil) -> [LocalCandidate] {
        #if os(Linux)
        var found: [LocalCandidate] = []
        for (port, pid) in SystemProcess.listeners() {
            guard let data = SystemFile.data("/proc/\(pid)/cmdline") else { continue }
            let arguments = data.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
            guard isServer(arguments, named: name) else { continue }
            if let excluding, isServer(arguments, named: excluding) { continue }
            var key = apiKey(in: arguments) ?? ""
            if key.isEmpty, let keyVariable, let environment = SystemFile.data("/proc/\(pid)/environ") {
                for entry in environment.split(separator: 0) {
                    let text = String(decoding: entry, as: UTF8.self)
                    if text.hasPrefix(keyVariable + "=") { key = String(text.dropFirst(keyVariable.count + 1)) }
                }
            }
            if key == "none" { key = "" }
            // A list of keys ("k1,k2"): any one of them works.
            key = key.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            found.append(LocalCandidate(port: port, apiKey: key, vouched: true))
        }
        return found.sorted { $0.port < $1.port }
        #else
        return []
        #endif
    }

    /// Whether a command line is a Strata or Basalt server: the Python server in a folder named after the engine,
    /// or the engine's own `serve` command.
    nonisolated static func isServer(_ arguments: [String], named name: String) -> Bool {
        let lowered = arguments.map { $0.lowercased() }
        let server = lowered.contains("serve.server") || lowered.contains { $0.hasSuffix("serve/server.py") } || lowered.contains("serve")
        return server && lowered.contains { $0.contains(name) }
    }

    /// `--api-key` from a command line.
    nonisolated static func apiKey(in arguments: [String]) -> String? {
        for (index, argument) in arguments.enumerated() {
            if argument == "--api-key", index + 1 < arguments.count { return arguments[index + 1] }
            if argument.hasPrefix("--api-key=") { return String(argument.dropFirst("--api-key=".count)) }
        }
        return nil
    }
}
