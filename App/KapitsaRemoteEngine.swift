import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Kapitsa servers on another machine, added in the Engines section by address (on Linux, every Kapitsa engine:
/// Kapitsa runs on Apple silicon only).
///
/// `KapitsaEngine` reads a server through its control socket and log, which exist only on the machine it runs on.
/// Over the network Kapitsa answers its OpenAI-style API, so this engine:
///
/// - asks `GET /v1/models` whether the server is up and which model it serves, and
/// - when that machine runs Tokenmeter with its status endpoint open to other machines, takes the server's live
///   figures (speed, requests, slots, totals, memory, context, drafts) from that endpoint's `GET /status`, where
///   the Mac's own Tokenmeter has read them from the control socket and log.
@MainActor
final class KapitsaRemoteEngine: HTTPEngine {
    init() { super.init(kind: .kapitsa) }

    override var keyHint: String { "Add the server's key (KAPITSA_API_KEY) to this engine." }

    /// On a Mac, `KapitsaEngine` reads the servers on this Mac; here go the ones on other machines.
    override func watches(_ config: EngineConfig) -> Bool {
        #if os(macOS)
        return !OMLX.isLoopback(config.server)
        #else
        return true
        #endif
    }

    nonisolated override func read(_ target: EngineTarget) async -> EngineReading {
        var reading = EngineReading()
        guard let models = await EngineHTTP.get(target, "/v1/models") else { return reading }
        reading.reachable = true
        if models.denied {
            reading.denied = true
            return reading
        }
        // Any OpenAI-style server lists its models the same way, so a saved engine is taken at its word.
        guard models.ok, let first = (models.json?["data"] as? [[String: Any]])?.first else { return reading }
        reading.identified = true
        reading.model = first["id"] as? String
        reading.usableContext = JSONValue.int(first["max_model_len"]) ?? JSONValue.int(first["context_length"])

        guard let server = await Self.tokenmeterFigures(host: target.host, port: target.port) else {
            reading.warning = "Only the model and whether it is up can be read over the network. For live figures, run Tokenmeter on \(target.host) with its status endpoint on and Let Other Machines Read It switched on."
            return reading
        }
        reading.detailed = true
        reading.model = server.model.isEmpty ? reading.model : server.model
        reading.loading = server.status == "loading"
        reading.version = server.version
        reading.startedAt = server.startedAt
        reading.generationTPS = server.generationTPS
        reading.promptTPS = server.promptTPS
        reading.active = server.activeRequests
        reading.waiting = server.deferredRequests
        reading.slots = server.slots
        reading.requests = server.requestsServed
        reading.promptTokens = server.promptTokens
        reading.completionTokens = server.tokensGenerated
        reading.cachedTokens = server.cachedTokens
        reading.cacheHitRate = server.cacheHitRate
        reading.averageGenerationTPS = server.averageGenerationTPS
        reading.memoryUsedGB = server.memoryUsedGB
        reading.memoryBudgetGB = server.memoryBudgetGB
        reading.usableContext = server.usableContext ?? server.contextTokens ?? reading.usableContext
        reading.contextUsedFraction = server.contextUsedFraction
        reading.warning = server.warning
        return reading
    }

    /// The Kapitsa server on `port`, as the Tokenmeter on `host` reports it; nil when that machine has no Tokenmeter
    /// answering on the default status port, or it doesn't list a Kapitsa server there.
    nonisolated static func tokenmeterFigures(host: String, port: Int) async -> StatusReport.Server? {
        let address = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        guard let url = URL(string: "http://\(address):\(StatusReport.defaultPort)/status") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 2
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let report = try? StatusReport.decoder.decode(StatusReport.self, from: data) else { return nil }
        return report.servers.first { $0.engine == "Kapitsa" && $0.port == port && OMLX.isLoopback($0.host) }
    }
}
