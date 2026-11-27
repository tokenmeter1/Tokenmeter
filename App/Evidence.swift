import Foundation

/// How a figure about a request was obtained, best first. Every timing Tokenmeter shows for a single request
/// carries one, so a diagnosis can rank what it knows above what it worked out, and say what it can't tell.
enum Evidence: String, Codable, CaseIterable, Comparable {
    /// The engine reported it for this request (or its totals covered this request alone).
    case measured
    /// Tokenmeter's proxy or a coding agent clocked it from outside the engine.
    case timed
    /// The engine's totals between two polls, spread over the requests that finished in between.
    case averaged
    /// Exact arithmetic on figures that are known, such as cached prompt tokens over all prompt tokens.
    case calculated
    /// Something the user told Tokenmeter, such as a machine's address or a slot limit typed into an editor.
    case declared
    /// An estimate or a judgment: worked out from other figures, such as the queue as the first token's wait
    /// minus the prompt time, a baseline, or a likely cause.
    case inferred
    /// No source covers it.
    case unknown

    private var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    static func < (lhs: Evidence, rhs: Evidence) -> Bool { lhs.rank < rhs.rank }

    var label: String {
        switch self {
        case .measured: return "Measured"
        case .timed: return "Timed"
        case .averaged: return "Averaged"
        case .calculated: return "Calculated"
        case .declared: return "Declared"
        case .inferred: return "Inferred"
        case .unknown: return "Unknown"
        }
    }

    /// What the grade means, for a tooltip or a footnote.
    var meaning: String {
        switch self {
        case .measured: return "The engine reported it for this request."
        case .timed: return "Clocked from outside the engine, by Tokenmeter's Engine Proxy or a coding agent."
        case .averaged: return "The engine's totals between two readings, shared over the requests that finished in between."
        case .calculated: return "Exact arithmetic by Tokenmeter on figures that are known."
        case .declared: return "Something you told Tokenmeter."
        case .inferred: return "An estimate or a judgment, worked out from other figures."
        case .unknown: return "Nothing reports it for this request."
        }
    }
}

/// A figure and how it was obtained.
struct Graded: Equatable, Codable {
    var seconds: Double?
    var evidence: Evidence

    static let unknown = Graded(seconds: nil, evidence: .unknown)
    var isKnown: Bool { seconds != nil && evidence != .unknown }
}

/// One request laid out as a timeline: waiting in the queue, loading the model, reading the prompt, writing the
/// reply, with the first token's wait and the whole request alongside, each graded.
struct RequestTrace: Equatable, Codable {
    var queue = Graded.unknown
    /// Loading the model before the request could start (Ollama says so; other engines don't).
    var load = Graded.unknown
    var prefill = Graded.unknown
    var decode = Graded.unknown
    var firstToken = Graded.unknown
    var total = Graded.unknown
    /// When it started: the finish time less the whole request, where the whole request is known.
    var start: Date?
    var end: Date

    /// The weaker grade of the two phases that make up most of a request's time: reading the prompt and writing
    /// the reply. What the Performance page counts, so the share of requests with real timings shows.
    var evidence: Evidence {
        max(prefill.evidence, decode.evidence)
    }
}

/// A request timed from outside the engine, by the proxy or a coding agent, waiting to be joined to the row the
/// engine logs for the same request (or to become a row of its own when no engine logs that server).
struct OutsideTiming: Equatable {
    var server: String
    var model: String
    /// "proxy", or the agent's name.
    var by: String
    var session: String?
    /// When the reply finished.
    var at: Date
    var prompt = 0
    var cached = 0
    var output = 0
    var firstTokenMs: Double?
    var totalMs: Double?
    /// The engine's own times that came back inside the reply (llama.cpp `timings`, Ollama's durations), which
    /// the proxy reads on its way through.
    var prefillMs: Double?
    var decodeMs: Double?
    var loadMs: Double?
    /// The answer's heartbeat, from the Engine Proxy.
    var stream: StreamBeat?
    /// Thinking tokens and tokens written into the cache, where the answer's usage block says.
    var reasoning: Int?
    var cacheWritten: Int?
    /// The Engine Proxy's fingerprint of the key the client sent ("key 3f9a2c1b").
    var key: String?

    /// Whether this is about the request `row` stands for: the same server, finished within `window` seconds,
    /// one request, and the same prompt size where both know it.
    func matches(_ row: LoggedRequest, window: TimeInterval = OutsideTiming.window) -> Bool {
        guard row.server == server, row.requests == 1, row.outsideBy == nil,
              abs(row.time - at.timeIntervalSince1970) <= window else { return false }
        if prompt > 0, row.prompt > 0 {
            let slack = max(16, Double(max(prompt, row.prompt)) * 0.05)
            return abs(Double(prompt - row.prompt)) <= slack
        }
        return model.isEmpty || row.model.isEmpty || row.model == model
    }

    /// Whether `row` is a row of its own made from another outside timing of this same request.
    func sameRequest(as row: LoggedRequest) -> Bool {
        guard row.server == server, row.outsideBy != nil, row.outsideBy != by, row.perRequest == true,
              abs(row.time - at.timeIntervalSince1970) <= 10 else { return false }
        guard prompt > 0, row.prompt > 0 else { return true }
        return abs(Double(prompt - row.prompt)) <= max(16, Double(max(prompt, row.prompt)) * 0.05)
    }

    /// Seconds an engine's row and an outside timing of the same request may finish apart. Engines that are read
    /// every few seconds, or flush their counters every five (oMLX), log a request a little after it ended.
    static let window: TimeInterval = 30
}

extension LoggedRequest {
    /// Whether the engine's figures in this row are this one request's own: it listed the request, or its
    /// totals between two readings covered only this request.
    var ownFigures: Bool { perRequest == true || requests == 1 }

    /// The row as a graded timeline.
    var trace: RequestTrace {
        var trace = RequestTrace(end: date)
        let n = Double(max(1, requests))
        let engineGrade: Evidence = ownFigures ? .measured : .averaged

        func seconds(_ ms: Double?) -> Double? { ms.flatMap { $0 > 0 && $0.isFinite ? $0 / 1000 : nil } }

        if let value = seconds(prefillMs) { trace.prefill = Graded(seconds: value / n, evidence: engineGrade) }
        if let value = seconds(decodeMs) { trace.decode = Graded(seconds: value / n, evidence: engineGrade) }
        if let value = seconds(loadMs) { trace.load = Graded(seconds: value, evidence: ownFigures ? .measured : .averaged) }

        // The first token: the engine's clock, else the proxy's or agent's, else the prompt time stands in.
        if let value = seconds(firstTokenMs) {
            trace.firstToken = Graded(seconds: value, evidence: engineGrade)
        } else if let value = seconds(outsideFirstTokenMs) {
            trace.firstToken = Graded(seconds: value, evidence: .timed)
        } else if let prefill = trace.prefill.seconds {
            trace.firstToken = Graded(seconds: prefill + (trace.load.seconds ?? 0), evidence: .inferred)
        }

        // The whole request.
        if let value = seconds(totalMs) {
            trace.total = Graded(seconds: value, evidence: engineGrade)
        } else if let value = seconds(outsideTotalMs) {
            trace.total = Graded(seconds: value, evidence: .timed)
        } else if trace.prefill.isKnown || trace.decode.isKnown {
            let sum = (trace.prefill.seconds ?? 0) + (trace.decode.seconds ?? 0) + (trace.load.seconds ?? 0) + (seconds(queueMs).map { $0 / n } ?? 0)
            trace.total = Graded(seconds: sum, evidence: .inferred)
        }

        // The queue: the engine's own wait, else what is left of the first token's wait after loading and
        // reading the prompt. That remainder also holds network time, so it is only ever inferred.
        if let value = seconds(queueMs) {
            trace.queue = Graded(seconds: value / n, evidence: engineGrade)
        } else if ownFigures, trace.firstToken.evidence <= .timed, let first = trace.firstToken.seconds,
                  let prefill = trace.prefill.seconds {
            trace.queue = Graded(seconds: max(0, first - prefill - (trace.load.seconds ?? 0)), evidence: .inferred)
        }

        if let total = trace.total.seconds, trace.total.evidence != .inferred { trace.start = date.addingTimeInterval(-total) }
        return trace
    }

    /// Fills in what an outside timing of the same request adds: its clocks, its session, and the engine's
    /// own times the proxy read from the reply where the row has none.
    mutating func join(_ outside: OutsideTiming) {
        outsideBy = outside.by
        outsideFirstTokenMs = outside.firstTokenMs
        outsideTotalMs = outside.totalMs
        if let beat = outside.stream { stream = beat }
        if reasoning == nil { reasoning = outside.reasoning }
        if cacheWritten == nil { cacheWritten = outside.cacheWritten }
        if key == nil { key = outside.key }
        if session == nil { session = outside.session }
        if prefillMs == nil { prefillMs = outside.prefillMs }
        if decodeMs == nil { decodeMs = outside.decodeMs }
        if loadMs == nil { loadMs = outside.loadMs }
    }

    /// A row of its own for a request only the proxy or an agent saw, on a server no engine logs.
    init(outside: OutsideTiming, engine: String) {
        self.init(server: outside.server, engine: engine, model: outside.model.isEmpty ? "—" : outside.model, requests: 1,
                  prompt: outside.prompt, cached: outside.cached, output: outside.output, at: outside.at)
        perRequest = true
        if outside.by != "proxy" { client = outside.by }
        join(outside)
    }
}

/// How many of a set of requests have timings of each grade, for the Performance page.
struct EvidenceCoverage: Equatable, Codable {
    var measured = 0
    var timed = 0
    var averaged = 0
    var inferred = 0
    var unknown = 0

    mutating func add(_ evidence: Evidence, requests: Int) {
        switch evidence {
        case .measured: measured += requests
        case .timed: timed += requests
        case .averaged: averaged += requests
        case .calculated, .declared, .inferred: inferred += requests
        case .unknown: unknown += requests
        }
    }

    var total: Int { measured + timed + averaged + inferred + unknown }

    /// Whether most requests lack timings of their own, so the page should say how to get them.
    var needsProxyHint: Bool { total > 0 && Double(averaged + inferred + unknown) / Double(total) > 0.5 }

    static let proxyHint = "Most of these requests only have averaged timings, because their engine reports totals. "
        + "To time each request, send your apps through Tokenmeter's Engine Proxy (Settings → Engine Proxy) or install an agent reporter."
}
