import Foundation

/// Lemonade Server (lemonade-server.ai, github.com/lemonade-sdk/lemonade), AMD's local server for GPUs and NPUs.
/// It usually runs on a Windows or Linux machine, so most Lemonade servers are added under Engines by address.
/// Default port 13305 (8000 before the 2026 releases). Every route answers under /api/v1/ (old and new versions)
/// and /v1/ (new ones); this engine asks /api/v1/ so both work.
///
/// - `GET /api/v1/health`: status, version, the most recently used model (`model_loaded`, which tells it from
///   other servers) and every loaded model (`all_models_loaded`: type, device, recipe, options, launch command,
///   status, and the backend process's URL).
/// - `GET /api/v1/stats`: the last request (time to first token, tokens per second), counters since the server
///   started (`request_count_total`, `prompt_tokens_total`, `output_tokens_total`, `cache_tokens_total`), and
///   `live` streams with their estimated speed. Older versions report only the last request.
/// - `GET /api/v1/system-stats`: the host's GPU memory in use and its size, for a machine Tokenmeter can't see.
///
/// All three need the key when `LEMONADE_API_KEY` is set. Lemonade runs each model in a backend process (a
/// `llama-server`, say) on a port of its own; the ports of the ones on this computer are claimed so the
/// llama.cpp engine doesn't show them as servers of their own and count their tokens twice.
@MainActor
final class LemonadeEngine: HTTPEngine {
    init() { super.init(kind: .lemonade) }

    override var keyHint: String { "Add the server's LEMONADE_API_KEY to this engine." }

    nonisolated override func localCandidates() -> [LocalCandidate] {
        let environment = ProcessInfo.processInfo.environment
        let key = environment["LEMONADE_API_KEY"] ?? ""
        var candidates = [LocalCandidate(port: 13305, apiKey: key), LocalCandidate(port: 8000, apiKey: key)]
        // The port in Lemonade's config.json vouches for it; LEMONADE_PORT overrides it, as it does for lemond.
        var vouched: [Int] = []
        for path in Self.configFiles {
            if let data = FileManager.default.contents(atPath: path),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let port = JSONValue.int(json["port"]), (1...65535).contains(port) {
                vouched.append(port)
            }
        }
        if let value = environment["LEMONADE_PORT"], let port = Int(value), (1...65535).contains(port) {
            vouched.insert(port, at: 0)
        }
        for port in vouched.reversed() {
            candidates.removeAll { $0.port == port }
            candidates.insert(LocalCandidate(port: port, apiKey: key, vouched: true), at: 0)
        }
        return candidates
    }

    /// Where Lemonade keeps its settings: a user's own install, and the system service of the Linux packages.
    nonisolated static var configFiles: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        #if os(macOS)
        return [home + "/.config/lemonade/config.json", "/Library/Application Support/lemonade/.config/config.json"]
        #else
        return [home + "/.config/lemonade/config.json", "/var/lib/lemonade/config.json"]
        #endif
    }

    nonisolated override func read(_ target: EngineTarget) async -> EngineReading {
        var reading = EngineReading()
        guard let health = await EngineHTTP.get(target, "/api/v1/health") else { return reading }
        reading.reachable = true
        if health.denied {
            reading.denied = true
            return reading
        }
        guard health.ok, let json = health.json, Self.isLemonade(json) else { return reading }
        async let statsResponse = EngineHTTP.get(target, "/api/v1/stats")
        async let systemResponse = EngineHTTP.get(target, "/api/v1/system-stats")
        let stats = await statsResponse
        let system = await systemResponse
        reading = Self.reading(health: json, stats: stats?.ok == true ? stats?.json : nil,
                               system: system?.ok == true ? system?.json : nil)
        // Backend processes on this computer belong to this server.
        if target.isLocal { reading.ownedPorts = Self.backendPorts(json) }
        return reading
    }

    /// Whether a `/api/v1/health` answer is Lemonade's: "ok" with the most recently used model, null or not.
    nonisolated static func isLemonade(_ health: [String: Any]) -> Bool {
        health["status"] as? String == "ok" && (health.keys.contains("model_loaded") || health["all_models_loaded"] is [Any])
    }

    /// One reading from the three answers; `stats` and `system` are nil when the server didn't give them.
    nonisolated static func reading(health: [String: Any], stats: [String: Any]?, system: [String: Any]?) -> EngineReading {
        var reading = EngineReading()
        reading.reachable = true
        reading.identified = true
        reading.detailed = true
        reading.version = health["version"] as? String

        let loaded = (health["all_models_loaded"] as? [[String: Any]] ?? []).filter { ($0["model_name"] as? String) != nil }
        let recent = health["model_loaded"] as? String
        // The card shows a chat model: the most recently used one when it is one, else the first loaded.
        let chat = loaded.filter { ($0["type"] as? String ?? "llm") == "llm" }
        let shown = chat.first { $0["model_name"] as? String == recent } ?? chat.first
            ?? loaded.first { $0["model_name"] as? String == recent } ?? loaded.first
        var notes: [String] = []
        if let shown {
            reading.model = shown["model_name"] as? String
            reading.loading = shown["status"] as? String == "loading"
            let options = shown["recipe_options"] as? [String: Any]
            let command = (shown["launch_command"] as? [Any])?.compactMap { $0 as? String } ?? []
            reading.usableContext = JSONValue.int(options?["ctx_size"]).flatMap { $0 > 0 ? $0 : nil }
                ?? flag(["--ctx-size", "-c"], in: command) ?? JSONValue.int(shown["max_context_window"])
            reading.slots = flag(["--parallel", "-np"], in: command)
            if let device = shown["device"] as? String, device == "cpu" {
                notes.append("This model runs on the CPU only.")
            }
            let others = chat.compactMap { $0["model_name"] as? String }.filter { $0 != reading.model }
            if !others.isEmpty { notes.append("Also loaded: \(others.joined(separator: ", ")).") }
            if reading.active == nil, loaded.contains(where: { $0["is_busy"] as? Bool == true }) {
                reading.active = loaded.filter { $0["is_busy"] as? Bool == true }.count
            }
        } else if let recent {
            reading.model = recent
        } else {
            reading.model = ServerSnapshot.noModel
            notes.append("Lemonade is running with no model loaded; it loads one on its first request.")
        }

        if let stats {
            // Counters since the server started (2026 releases).
            if let completion = JSONValue.int(stats["output_tokens_total"]) {
                reading.requests = JSONValue.int(stats["request_count_total"])
                reading.completionTokens = completion
                let cached = JSONValue.int(stats["cache_tokens_total"])
                reading.cachedTokens = cached
                // prompt_tokens_total counts cached tokens too; input_tokens_total only the ones read.
                reading.promptTokens = JSONValue.int(stats["prompt_tokens_total"])
                    ?? JSONValue.int(stats["input_tokens_total"]).map { $0 + (cached ?? 0) }
                if let prompt = reading.promptTokens, prompt > 0, let cached {
                    reading.cacheHitRate = Double(cached) / Double(prompt)
                }
            } else if reading.model != nil, JSONValue.double(stats["tokens_per_second"]) != nil {
                notes.append("This Lemonade version reports only its last request, so there are no totals or live speed. Update it for both.")
            }
            if let live = stats["live"] as? [String: Any] {
                reading.active = JSONValue.int(live["active_requests"]) ?? reading.active
                reading.generationTPS = JSONValue.double(live["estimated_tokens_per_second"])
            }
            // The last request's time to its first token, as the backend timed it.
            reading.extras.firstToken = JSONValue.double(stats["time_to_first_token"]).flatMap { $0 > 0 ? $0 : nil }
            // The last request's writing speed and size.
            if let speed = JSONValue.double(stats["tokens_per_second"]), speed > 0 {
                reading.extras.figures.append(EngineFigure(id: "Last Request", value: String(format: "%.1f", speed), unit: "tok/s",
                                                           help: "How fast Lemonade wrote its latest reply."))
            }
            if let input = JSONValue.int(stats["input_tokens"]), let output = JSONValue.int(stats["output_tokens"]), input + output > 0 {
                reading.extras.figures.append(EngineFigure(id: "Last In → Out", value: "\(compactTokens(input)) → \(compactTokens(output))",
                                                           help: "Prompt tokens read and tokens written by the latest request."))
            }
        }
        if let shown {
            // Which backend runs the model and on what device (llama.cpp on Vulkan or ROCm, ONNX on the NPU…).
            if let recipe = shown["recipe"] as? String, !recipe.isEmpty {
                reading.extras.figures.append(EngineFigure(id: "Backend", value: recipe, help: "The Lemonade recipe that runs the model."))
            }
            if let device = shown["device"] as? String, !device.isEmpty {
                reading.extras.figures.append(EngineFigure(id: "Device", value: device.uppercased(), help: "Where the model runs: GPU, NPU or CPU."))
            }
        }

        if let system {
            // The primary GPU: its memory in use (shared system memory on AMD APUs) and how much it can reach.
            reading.memoryUsedGB = JSONValue.double(system["vram_gb"])
            let gpus = system["gpus"] as? [[String: Any]] ?? []
            let primary = gpus.first { $0["id"] as? String == system["primary_gpu_id"] as? String } ?? gpus.first
            reading.memoryBudgetGB = JSONValue.double(primary?["memory_total_gb"])
        }
        reading.warning = notes.isEmpty ? nil : notes.joined(separator: " ")
        return reading
    }

    /// The value after the first of `names` in a launch command, as a whole number.
    nonisolated static func flag(_ names: [String], in command: [String]) -> Int? {
        guard let index = command.firstIndex(where: { names.contains($0) }), index + 1 < command.count,
              let value = Int(command[index + 1]), value > 0 else { return nil }
        return value
    }

    /// The ports of the loaded models' backend processes on this computer, from their `backend_url`.
    nonisolated static func backendPorts(_ health: [String: Any]) -> [Int] {
        (health["all_models_loaded"] as? [[String: Any]] ?? []).compactMap { model in
            guard let text = model["backend_url"] as? String, let url = URL(string: text),
                  let host = url.host, OMLX.isLoopback(host), let port = url.port else { return nil }
            return port
        }
    }
}
