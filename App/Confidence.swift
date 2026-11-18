import Foundation

/// How one figure on a server card is known, or why it isn't: the grade (how it was obtained), whether it is
/// there at all, where it came from and how Tokenmeter got to it. Every figure the Monitor shows carries one,
/// so a card can put a dot beside a value it knows and a dash, never a zero, where it doesn't.
///
/// The colour standard: a dot says how a figure is known, a dash says it is not known and why. A figure never
/// shows both, and a dash never stands for zero.
struct Provenance: Codable, Equatable {
    /// How the value was obtained; `.unknown` when there is no value.
    var grade: Evidence
    /// Whether there is a value, and if not, why not.
    var availability: Availability
    /// Where it came from: "vLLM /metrics", "llama.cpp /slots", "Tokenmeter's proxy".
    var source: String
    /// How Tokenmeter got from the source to the number shown, in a sentence.
    var method: String
    /// What to keep in mind about it, such as a percentile worked out from histogram buckets.
    var caveat: String?

    /// Whether a value may be shown.
    var known: Bool { availability.isKnown && grade != .unknown }

    static func missing(_ availability: Availability, note: String) -> Provenance {
        Provenance(grade: .unknown, availability: availability, source: "", method: note)
    }
}

/// The figures a server card shows, by the name the status JSON gives each one.
enum ServerFigure: String, CaseIterable, Codable {
    case generationTPS, promptTPS, activeRequests, deferredRequests, slots, requestsServed, tokensGenerated, promptTokens
    case memoryUsedGB, contextUsedFraction, cacheHitRate, firstToken, requestLatency, queueWait

    var label: String {
        switch self {
        case .generationTPS: return "Generation"
        case .promptTPS: return "Prompt"
        case .activeRequests: return "Active Requests"
        case .deferredRequests: return "Deferred Requests"
        case .slots: return "Slots"
        case .requestsServed: return "Requests"
        case .tokensGenerated: return "Tokens Generated"
        case .promptTokens: return "Prompt Tokens"
        case .memoryUsedGB: return "Model Memory"
        case .contextUsedFraction: return "Context in Use"
        case .cacheHitRate: return "Cache Hit Rate"
        case .firstToken: return "First Token"
        case .requestLatency: return "Request Time"
        case .queueWait: return "Queue Wait"
        }
    }
}

enum Confidence {
    /// Every figure of a server, graded, for the status JSON and both apps' cards. A server that isn't online
    /// has nothing to grade, so it gets none.
    static func figures(of snapshot: ServerSnapshot) -> [String: Provenance] {
        guard case .online = snapshot.status else { return [:] }
        let kind = Facility.kind(of: snapshot.engine)
        var figures: [String: Provenance] = [:]
        for figure in ServerFigure.allCases {
            figures[figure.rawValue] = provenance(figure, kind: kind, present: value(figure, in: snapshot) != nil,
                                                  hasRequestRows: !snapshot.recentRequests.isEmpty)
        }
        return figures
    }

    /// The value a snapshot holds for a figure, as a number, or nil when it holds none.
    static func value(_ figure: ServerFigure, in snapshot: ServerSnapshot) -> Double? {
        switch figure {
        case .generationTPS: return snapshot.generationTPS
        case .promptTPS: return snapshot.promptTPS
        case .activeRequests: return snapshot.activeRequests.map(Double.init)
        case .deferredRequests: return snapshot.deferredRequests.map(Double.init)
        case .slots: return snapshot.slots.map(Double.init)
        case .requestsServed: return snapshot.requestsServed.map(Double.init)
        case .tokensGenerated: return snapshot.tokensGenerated.map(Double.init)
        case .promptTokens: return snapshot.promptTokens.map(Double.init)
        case .memoryUsedGB: return snapshot.memoryUsedGB
        case .contextUsedFraction: return snapshot.contextUsedFraction
        case .cacheHitRate: return snapshot.cacheHitRate
        case .firstToken: return snapshot.extras.firstToken
        case .requestLatency: return snapshot.extras.requestLatency
        case .queueWait: return snapshot.extras.queueWait
        }
    }

    /// One figure's provenance on an engine of this kind, given whether the engine gave a value this time.
    static func provenance(_ figure: ServerFigure, kind: EngineKind?, present: Bool, hasRequestRows: Bool = false) -> Provenance {
        let capability = self.capability(figure, kind: kind)
        guard present else { return .missing(capability.missing, note: capability.note) }
        var source = capability.source
        if source.isEmpty { source = kind.map { "\($0.displayName)'s API" } ?? "the engine" }
        let (grade, method, caveat) = how(figure, kind: kind, hasRequestRows: hasRequestRows)
        return Provenance(grade: grade, availability: .reported, source: source, method: method, caveat: caveat)
    }

    /// Whether an engine of this kind can report a figure: the Machine Room's table for the figures it covers,
    /// and the engines' own code for the rest.
    static func capability(_ figure: ServerFigure, kind: EngineKind?) -> Capability {
        let table = EngineCapabilities.of(kind)
        switch figure {
        case .generationTPS: return table.throughput
        case .activeRequests: return table.active
        case .deferredRequests: return table.waiting
        case .slots: return table.desks
        case .requestsServed: return table.served
        case .memoryUsedGB: return table.memory
        case .contextUsedFraction: return table.context
        case .cacheHitRate: return table.cache
        case .promptTPS: return promptSpeed(kind)
        case .tokensGenerated, .promptTokens: return tokens(kind)
        case .firstToken: return firstToken(kind)
        case .requestLatency: return requestTime(kind)
        case .queueWait: return queueWait(kind)
        }
    }

    // MARK: How each figure is obtained

    private static func how(_ figure: ServerFigure, kind: EngineKind?, hasRequestRows: Bool) -> (Evidence, String, String?) {
        let histogram = "Worked out from the engine's histogram buckets, so it is as fine as the buckets are."
        let rows = "The middle value (median) of the latest finished requests the engine listed."
        switch figure {
        case .generationTPS, .promptTPS:
            if let kind, countsBetweenReadings(kind, figure) {
                return (.averaged, "The engine's token totals between two readings, divided by the seconds between them.", nil)
            }
            return (.measured, "The engine's own speed figure, read as it is.", nil)
        case .cacheHitRate:
            return (.calculated, "Cached prompt tokens over all prompt tokens, from the engine's counts.", nil)
        case .contextUsedFraction:
            return (.calculated, "Context in use over the usable context, both from the engine.", nil)
        case .slots:
            return (.measured, "The engine's own slot limit, read as it is.", nil)
        case .firstToken, .requestLatency:
            switch kind {
            case .vllm?, .sglang?, .tensorrt?, .ninfer?:
                return (.calculated, "The median, from the engine's histogram.", histogram)
            case .splash?, .lemonade?:
                return (.measured, "The engine's own figure, read as it is.", nil)
            default:
                return (.calculated, rows, hasRequestRows ? nil : "Covers only the requests the engine still lists.")
            }
        case .queueWait:
            switch kind {
            case .vllm?, .sglang?, .tensorrt?, .ninfer?:
                return (.calculated, "Total time waited over the requests that waited, from the engine's counters.", nil)
            case .mtplx?:
                return (.calculated, rows, nil)
            default:
                return (.measured, "The engine's own figure, read as it is.", nil)
            }
        default:
            return (.measured, "Read from the engine as it is.", nil)
        }
    }

    /// Engines whose speed Tokenmeter works out from token totals between two readings, rather than reading a
    /// speed the engine reports.
    private static func countsBetweenReadings(_ kind: EngineKind, _ figure: ServerFigure) -> Bool {
        switch kind {
        case .splash, .ninfer, .vllm: return true
        case .lemonade: return figure == .promptTPS
        default: return false
        }
    }

    private static func promptSpeed(_ kind: EngineKind?) -> Capability {
        guard let kind else { return .never("") }
        switch kind {
        case .llamacpp: return .needs(hint: "Start llama-server with --metrics and it reports this.", source: "llama.cpp /metrics")
        case .tensorrt: return .needs(hint: tensorrtHint, source: "TensorRT-LLM's engine steps")
        case .lmstudio, .ollama: return .never("\(kind.displayName) reports no speed. " + EngineCapabilities.proxyHint)
        case .sglang: return .never("SGLang reports its writing speed only.")
        default: return EngineCapabilities.of(kind).throughput
        }
    }

    private static func tokens(_ kind: EngineKind?) -> Capability {
        guard let kind else { return .never("") }
        switch kind {
        case .lmstudio, .ollama: return .never("\(kind.displayName) keeps no token counter. " + EngineCapabilities.proxyHint)
        case .llamacpp: return .needs(hint: "Start llama-server with --metrics and it reports this.", source: "llama.cpp /metrics")
        case .sglang: return .needs(hint: "Start SGLang with --enable-metrics and it reports this.", source: "SGLang /metrics")
        case .tensorrt: return .needs(hint: tensorrtHint, source: "TensorRT-LLM's performance metrics")
        case .kapitsa: return .reported("Kapitsa's control socket, or its log")
        default:
            let source = EngineCapabilities.of(kind).served.source
            return .reported(source.isEmpty ? "\(kind.displayName)'s counters" : source)
        }
    }

    private static func firstToken(_ kind: EngineKind?) -> Capability {
        guard let kind else { return .never("") }
        switch kind {
        case .vllm: return .reported("vLLM /metrics")
        case .sglang: return .needs(hint: "Start SGLang with --enable-metrics and it reports this.", source: "SGLang /metrics")
        case .tensorrt: return .needs(hint: tensorrtHint, source: "TensorRT-LLM's performance metrics")
        case .ninfer: return .reported("NInfer /metrics")
        case .splash: return .reported("Splash /status")
        case .lemonade: return .reported("Lemonade /stats")
        case .kapitsa, .mtplx, .strata, .basalt, .adamant: return .reported(EngineCapabilities.of(kind).perRequest.source)
        case .omlx: return .reported("oMLX's usage history")
        case .lmstudio, .ollama, .llamacpp:
            return .never("\(kind.displayName) doesn't time the first token. " + EngineCapabilities.proxyHint)
        }
    }

    private static func requestTime(_ kind: EngineKind?) -> Capability {
        guard let kind else { return .never("") }
        switch kind {
        case .vllm: return .reported("vLLM /metrics")
        case .sglang: return .needs(hint: "Start SGLang with --enable-metrics and it reports this.", source: "SGLang /metrics")
        case .tensorrt: return .needs(hint: tensorrtHint, source: "TensorRT-LLM's performance metrics")
        case .kapitsa, .mtplx, .strata, .basalt, .adamant: return .reported(EngineCapabilities.of(kind).perRequest.source)
        case .omlx: return .reported("oMLX's usage history")
        default: return .never("\(kind.displayName) doesn't time whole requests. " + EngineCapabilities.proxyHint)
        }
    }

    private static func queueWait(_ kind: EngineKind?) -> Capability {
        guard let kind else { return .never("") }
        switch kind {
        case .vllm: return .reported("vLLM /metrics")
        case .sglang: return .needs(hint: "Start SGLang with --enable-metrics and it reports this.", source: "SGLang /metrics")
        case .tensorrt: return .needs(hint: tensorrtHint, source: "TensorRT-LLM's performance metrics")
        case .ninfer: return .reported("NInfer /metrics")
        case .splash: return .reported("Splash /status")
        case .mtplx: return .reported("MTPLX /v1/mtplx/snapshot")
        case .lemonade: return .notApplicable("Lemonade reports no queue.")
        default: return .never("\(kind.displayName) doesn't time the wait before a request starts.")
        }
    }

    private static let tensorrtHint = "Switch its performance metrics on (return_perf_metrics in --extra_llm_api_options, or enable_iter_perf_stats) and it reports this."

    // MARK: Totals

    /// Which totals over a list of servers are known: a total is known only when every online server that
    /// could add to it did. One server that never reports its speed makes the fleet's speed unknown, rather
    /// than a sum that silently leaves it out.
    static func totals(_ servers: [StatusReport.Server]) -> [String: Provenance] {
        let online = servers.filter(\.isUp)
        func total(_ figure: ServerFigure, _ value: (StatusReport.Server) -> Double?) -> Provenance {
            guard !online.isEmpty else {
                return .missing(.notApplicable, note: "No server is online.")
            }
            // A server with nothing to add (a queue on an engine that never queues) doesn't make it unknown.
            let missing = online.filter { value($0) == nil && $0.figures?[figure.rawValue]?.availability != .notApplicable }
            if missing.isEmpty {
                return Provenance(grade: .calculated, availability: .reported, source: "every online server",
                                  method: "The sum over \(online.count) online server\(online.count == 1 ? "" : "s").")
            }
            let names = missing.map { "\($0.model) (\($0.engine))" }.joined(separator: ", ")
            return .missing(.unavailable, note: "Not every server reports it: \(names).")
        }
        return [
            ServerFigure.generationTPS.rawValue: total(.generationTPS, \.generationTPS),
            ServerFigure.tokensGenerated.rawValue: total(.tokensGenerated) { $0.tokensGenerated.map(Double.init) },
            ServerFigure.promptTokens.rawValue: total(.promptTokens) { $0.promptTokens.map(Double.init) },
            ServerFigure.activeRequests.rawValue: total(.activeRequests) { $0.activeRequests.map(Double.init) },
            ServerFigure.deferredRequests.rawValue: total(.deferredRequests) { $0.deferredRequests.map(Double.init) },
        ]
    }
}
