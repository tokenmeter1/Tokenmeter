import Foundation

/// Ollama (ollama.com). Default port 11434, or the one in `OLLAMA_HOST`.
///
/// - `GET /` (public): the text "Ollama is running", which tells it from every other server.
/// - `GET /api/version`: the version.
/// - `GET /api/ps`: the models in memory, each with its size, how much of it is on the GPU (`size_vram`), its
///   context length (recent versions) and when it will be unloaded (`expires_at`).
///
/// Ollama keeps several models loaded at once, so each gets its own card. Its API has no live speed, request or
/// token counters, so a card shows what is loaded, its memory and its context.
@MainActor
final class OllamaEngine: HTTPEngine {
    init() { super.init(kind: .ollama) }

    override var keyHint: String { "Add the key of the proxy in front of this Ollama server to this engine." }

    nonisolated override func localCandidates() -> [LocalCandidate] {
        var candidates = [LocalCandidate(port: 11434)]
        // OLLAMA_HOST is "host", "host:port", ":port" or a URL; only its port matters on this Mac.
        if let host = ProcessInfo.processInfo.environment["OLLAMA_HOST"],
           let port = Self.port(inHost: host), port != 11434 {
            candidates.insert(LocalCandidate(port: port), at: 0)
        }
        return candidates
    }

    /// The port an OLLAMA_HOST value names, or nil when it names none.
    nonisolated static func port(inHost value: String) -> Int? {
        var rest = value.trimmingCharacters(in: .whitespaces)
        if let scheme = rest.range(of: "://") { rest = String(rest[scheme.upperBound...]) }
        if let slash = rest.firstIndex(of: "/") { rest = String(rest[..<slash]) }
        // "[::1]:11434" keeps its colons inside the brackets.
        if let bracket = rest.lastIndex(of: "]") { rest = String(rest[rest.index(after: bracket)...]) }
        guard let colon = rest.lastIndex(of: ":"), let port = Int(rest[rest.index(after: colon)...]),
              (1...65535).contains(port) else { return nil }
        return port
    }

    nonisolated override func read(_ target: EngineTarget) async -> EngineReading {
        var reading = EngineReading()
        guard let root = await EngineHTTP.get(target, "/") else { return reading }
        reading.reachable = true
        if root.denied {
            reading.denied = true
            return reading
        }
        guard root.ok, root.text.contains("Ollama is running") else { return reading }

        async let versionResponse = EngineHTTP.get(target, "/api/version")
        async let loadedResponse = EngineHTTP.get(target, "/api/ps")
        reading.identified = true
        reading.detailed = true
        reading.version = await versionResponse?.json?["version"] as? String
        guard let loaded = await loadedResponse, loaded.ok, let models = loaded.json?["models"] as? [[String: Any]] else {
            reading.model = "Ollama"
            return reading
        }
        guard !models.isEmpty else {
            reading.model = ServerSnapshot.noModel
            reading.warning = "Ollama is running with no model in memory; it loads one on its first request."
            return reading
        }
        reading.warning = "Ollama's API has no live speed or token counters, so this card shows the loaded model, its memory and its context."
        var seen = Set<String>()
        for model in models {
            guard let name = model["name"] as? String ?? model["model"] as? String, seen.insert(name).inserted else { continue }
            reading.perModel.append(Self.card(for: model, named: name, server: reading))
        }
        return reading
    }

    /// One loaded model's card, from its `/api/ps` entry.
    nonisolated static func card(for model: [String: Any], named name: String, server: EngineReading) -> EngineReading {
        var card = server.forModel(name)
        card.usableContext = JSONValue.int(model["context_length"])
        let size = JSONValue.double(model["size"]) ?? 0
        if size > 0 {
            card.memoryUsedGB = size / 1_073_741_824
            // Part of a model that doesn't fit in GPU memory runs on the CPU, which is much slower.
            if let onGPU = JSONValue.double(model["size_vram"]), onGPU < size * 0.99 {
                card.warning = "\(Int((onGPU / size * 100).rounded()))% of this model is on the GPU; the rest runs on the CPU, which is slower."
            }
        }
        // What /api/ps says about the model besides: its quantisation and size, how much sits in GPU memory, and
        // when Ollama will unload it.
        let details = model["details"] as? [String: Any]
        if let parameters = details?["parameter_size"] as? String, !parameters.isEmpty {
            card.extras.figures.append(EngineFigure(id: "Parameters", value: parameters, help: "The model's parameter count, as Ollama names it."))
        }
        if let quantization = details?["quantization_level"] as? String, !quantization.isEmpty {
            card.extras.figures.append(EngineFigure(id: "Quantization", value: quantization, help: "How the model's weights are stored."))
        }
        if size > 0, let onGPU = JSONValue.double(model["size_vram"]) {
            card.extras.figures.append(EngineFigure(id: "On GPU", value: String(format: "%.0f", min(1, onGPU / size) * 100), unit: "%",
                                                    help: "Share of the model held in GPU memory; the rest runs on the CPU."))
        }
        if let text = model["expires_at"] as? String, let date = Self.date(text) {
            let left = date.timeIntervalSinceNow
            // Ollama sets a date far in the future for a model kept loaded for good (keep_alive -1).
            let value = left > 365 * 86_400 ? "never" : shortDuration(max(0, left))
            card.extras.figures.append(EngineFigure(id: "Unloads In", value: value,
                                                    help: "When Ollama will unload the model if no request comes (its keep_alive)."))
        }
        return card
    }

    nonisolated static func date(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}
