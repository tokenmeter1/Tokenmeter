import Foundation

/// LM Studio's local server (lmstudio.ai). Default port 1234.
///
/// - `GET /api/v1/models` (LM Studio 0.4 and later): every downloaded model, with `loaded_instances` for the ones
///   in memory and each instance's load settings (`context_length`, `parallel`). The token from
///   "Require authentication" goes in as a bearer key, like LM_API_TOKEN.
/// - `GET /api/v0/models` (0.3.x): the same list with `state` "loaded"/"not-loaded" and `loaded_context_length`.
///
/// LM Studio's API has no live speed, request or token counters, so the card shows what is loaded and how.
@MainActor
final class LMStudioEngine: HTTPEngine {
    init() { super.init(kind: .lmstudio) }

    override var keyHint: String { "Add the server's API token (Developer › Server Settings) to this engine." }

    nonisolated override func localCandidates() -> [LocalCandidate] {
        let key = ProcessInfo.processInfo.environment["LM_API_TOKEN"] ?? ""
        var candidates = [LocalCandidate(port: 1234, apiKey: key)]
        // The port the user picked in LM Studio, when its settings file has one; that file vouches for it.
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".lmstudio/.internal/http-server-config.json")
        if let data = try? Data(contentsOf: file),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let port = JSONValue.int(json["port"]), port > 0 {
            candidates.removeAll { $0.port == port }
            candidates.insert(LocalCandidate(port: port, apiKey: key, vouched: true), at: 0)
        }
        return candidates
    }

    private struct Loaded {
        /// The loaded instance's id, which tells apart two instances of one model.
        let id: String
        let name: String
        let context: Int?
        let parallel: Int?
        let sizeBytes: Double?
        /// The model's figures besides: quantisation, parameters, architecture, format, the longest context it takes.
        var figures: [EngineFigure] = []
    }

    /// The figures LM Studio lists for a model, in either API version.
    private nonisolated static func figures(_ model: [String: Any]) -> [EngineFigure] {
        var figures: [EngineFigure] = []
        func add(_ label: String, _ value: String?, _ help: String) {
            if let value, !value.isEmpty { figures.append(EngineFigure(id: label, value: value, help: help)) }
        }
        let quantization = (model["quantization"] as? [String: Any])?["name"] as? String ?? model["quantization"] as? String
        add("Quantization", quantization, "How the model's weights are stored.")
        add("Parameters", model["params_string"] as? String, "The model's parameter count.")
        add("Architecture", model["architecture"] as? String ?? model["arch"] as? String, "The model's architecture.")
        add("Format", (model["format"] as? String ?? model["compatibility_type"] as? String)?.uppercased(), "The weight format LM Studio runs: GGUF (llama.cpp) or MLX.")
        add("Max Context", JSONValue.int(model["max_context_length"]).map(compactTokens), "The longest context the model was trained for.")
        return figures
    }

    nonisolated override func read(_ target: EngineTarget) async -> EngineReading {
        var reading = EngineReading()
        guard let response = await EngineHTTP.get(target, "/api/v1/models") else { return reading }
        reading.reachable = true
        if response.denied {
            reading.denied = true
            return reading
        }

        var loaded: [Loaded] = []
        if response.ok, let models = response.json?["models"] as? [[String: Any]],
           !models.isEmpty, models.allSatisfy({ $0["key"] != nil && $0["loaded_instances"] != nil }) {
            for model in models {
                let instances = model["loaded_instances"] as? [[String: Any]] ?? []
                for instance in instances {
                    let config = instance["config"] as? [String: Any]
                    let name = model["display_name"] as? String ?? instance["id"] as? String ?? model["key"] as? String ?? ""
                    loaded.append(Loaded(id: instance["id"] as? String ?? name, name: name,
                                         context: JSONValue.int(config?["context_length"]) ?? JSONValue.int(model["max_context_length"]),
                                         parallel: JSONValue.int(config?["parallel"]),
                                         sizeBytes: JSONValue.double(model["size_bytes"]), figures: Self.figures(model)))
                }
            }
        } else {
            // LM Studio before 0.4.
            guard let old = await EngineHTTP.get(target, "/api/v0/models") else { return reading }
            if old.denied {
                reading.denied = true
                return reading
            }
            guard old.ok, let models = old.json?["data"] as? [[String: Any]],
                  !models.isEmpty, models.allSatisfy({ $0["state"] != nil && $0["compatibility_type"] != nil }) else { return reading }
            for model in models where model["state"] as? String == "loaded" {
                loaded.append(Loaded(id: model["id"] as? String ?? "", name: model["id"] as? String ?? "",
                                     context: JSONValue.int(model["loaded_context_length"]) ?? JSONValue.int(model["max_context_length"]),
                                     parallel: nil, sizeBytes: nil, figures: Self.figures(model)))
            }
        }

        reading.identified = true
        reading.detailed = true
        guard !loaded.isEmpty else {
            reading.model = ServerSnapshot.noModel
            reading.warning = "LM Studio is running with no model loaded."
            return reading
        }
        reading.warning = "LM Studio's API has no live speed or token counters, so this card shows the loaded model and its settings."
        // A card for each loaded model; two instances of one model show their instance ids.
        var seen = Set<String>()
        for instance in loaded where seen.insert(instance.id).inserted {
            let twice = loaded.filter { $0.name == instance.name }.count > 1 && instance.id != instance.name
            var model = reading.forModel(twice ? "\(instance.name) · \(instance.id)" : instance.name, key: instance.id)
            model.usableContext = instance.context
            model.slots = instance.parallel
            model.memoryUsedGB = instance.sizeBytes.map { $0 / 1_073_741_824 }
            model.extras.figures = instance.figures
            reading.perModel.append(model)
        }
        return reading
    }
}
