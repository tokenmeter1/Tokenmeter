import Foundation

/// Why a figure about a facility is there, or isn't. Every figure the Machine Room draws carries one, so the
/// room can leave a part out instead of inventing it, and say why it is missing.
enum Availability: Equatable {
    /// The engine said so, at this poll.
    case reported
    /// This engine can never say it.
    case notSupported
    /// It could say it, once something is switched on ("start llama-server with --metrics").
    case notEnabled(hint: String)
    /// It usually says it, but didn't this time (loading, an error, a key it wants).
    case unavailable
    /// The last answer still stands but is older than `Facility.staleAfter`.
    case stale(since: Date)
    /// There is nothing to say: a queue on an engine that never queues.
    case notApplicable

    /// Whether the value may be drawn. A stale value may, with its age shown.
    var isKnown: Bool {
        switch self {
        case .reported, .stale: return true
        default: return false
        }
    }

    /// The word for a pill beside the figure.
    var label: String {
        switch self {
        case .reported: return "Reported"
        case .notSupported: return "Not supported"
        case .notEnabled: return "Not switched on"
        case .unavailable: return "Unavailable"
        case .stale: return "Last known"
        case .notApplicable: return "Not applicable"
        }
    }

    /// The sentence under it: the hint, how old the value is, or what the state means.
    func detail(now: Date = Date()) -> String {
        switch self {
        case .reported: return "The engine reported it just now."
        case .notSupported: return "This engine never reports it."
        case .notEnabled(let hint): return hint
        case .unavailable: return "The engine usually reports it, but didn't answer with it this time."
        case .stale(let since):
            let seconds = Int(max(0, now.timeIntervalSince(since)).rounded())
            return seconds < 120 ? "Last reported \(seconds) seconds ago." : "Last reported \(seconds / 60) minutes ago."
        case .notApplicable: return "There is nothing to report here."
        }
    }
}

extension Availability: Codable {
    private enum Keys: String, CodingKey { case state, hint, since }

    /// The state's name on its own, for the KDE app and the status JSON.
    var state: String {
        switch self {
        case .reported: return "reported"
        case .notSupported: return "notSupported"
        case .notEnabled: return "notEnabled"
        case .unavailable: return "unavailable"
        case .stale: return "stale"
        case .notApplicable: return "notApplicable"
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        try container.encode(state, forKey: .state)
        if case .notEnabled(let hint) = self { try container.encode(hint, forKey: .hint) }
        if case .stale(let since) = self { try container.encode(since, forKey: .since) }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        switch try container.decode(String.self, forKey: .state) {
        case "reported": self = .reported
        case "notEnabled": self = .notEnabled(hint: (try? container.decode(String.self, forKey: .hint)) ?? "")
        case "unavailable": self = .unavailable
        case "stale": self = .stale(since: (try? container.decode(Date.self, forKey: .since)) ?? Date())
        case "notApplicable": self = .notApplicable
        default: self = .notSupported
        }
    }
}

/// One figure about a facility: what it is, whether it may be drawn, where it came from and how it was
/// obtained. `value` is nil whenever `availability` isn't `reported` or `stale`.
struct Reading<Value: Codable & Equatable>: Codable, Equatable {
    var value: Value?
    var availability: Availability = .notSupported
    /// Where the figure came from, as the drawer names it: "llama.cpp /slots", "oMLX /api/status", "token flow".
    var source = ""
    var grade: Evidence = .unknown
    var asOf = Date()

    /// Whether the room may draw this figure.
    var known: Bool { value != nil && availability.isKnown }

    static func reported(_ value: Value, from source: String, grade: Evidence = .measured, at time: Date) -> Reading {
        Reading(value: value, availability: .reported, source: source, grade: grade, asOf: time)
    }

    static func missing(_ availability: Availability, from source: String = "", at time: Date) -> Reading {
        Reading(value: nil, availability: availability, source: source, grade: .unknown, asOf: time)
    }
}

// MARK: - What an engine can ever report

/// Whether an engine can report one figure, and what to say when it doesn't.
enum Capability: Equatable {
    /// It reports it; the string names the source for the drawer.
    case reported(String)
    /// It could, once the user switches something on: the hint says what to switch on, and the source names
    /// where the figure comes from once it is on.
    case needs(hint: String, source: String)
    /// It never can; the string says why, or is empty.
    case never(String)
    /// There is nothing to report: a queue on an engine that doesn't queue.
    case notApplicable(String)

    /// What a missing value means for this engine.
    var missing: Availability {
        switch self {
        case .reported: return .unavailable
        case .needs(let hint, _): return .notEnabled(hint: hint)
        case .never: return .notSupported
        case .notApplicable: return .notApplicable
        }
    }

    /// The source to show beside a value this engine did report.
    var source: String {
        switch self {
        case .reported(let source), .needs(_, let source): return source
        case .never, .notApplicable: return ""
        }
    }

    /// The sentence the drawer shows under the figure's name.
    var note: String {
        switch self {
        case .reported(let source): return source.isEmpty ? "" : "From \(source)."
        case .needs(let hint, _): return hint
        case .never(let why): return why
        case .notApplicable(let why): return why
        }
    }
}

/// What each engine can tell Tokenmeter, figure by figure: the table the room consults before it leaves a part
/// out. It follows what the engines in App/ actually read, so a part is never drawn on a guess.
struct EngineCapabilities: Equatable {
    /// Requests being answered now.
    var active: Capability = .never("")
    /// How many the engine serves at once: the desks in the room.
    var desks: Capability = .never("")
    /// Requests waiting for a free slot.
    var waiting: Capability = .never("")
    /// Tokens being written per second.
    var throughput: Capability = .never("")
    /// Requests finished since the engine started.
    var served: Capability = .never("")
    /// Memory the model holds.
    var memory: Capability = .never("")
    /// Share of the usable context the latest request filled.
    var context: Capability = .never("")
    /// Share of the prompt that came from the prompt cache.
    var cache: Capability = .never("")
    /// Whether the engine lists its finished requests one by one.
    var perRequest: Capability = .never("")

    static let proxyHint = "No engine figure covers it. Send requests through Tokenmeter's Engine Proxy and it can time them from outside."

    /// The table for an engine kind, or an empty one for an engine Tokenmeter doesn't know.
    static func of(_ kind: EngineKind?) -> EngineCapabilities {
        guard let kind else { return EngineCapabilities() }
        var table = EngineCapabilities()
        switch kind {
        case .kapitsa:
            let socket = "Kapitsa reports this over its control socket, which Kapitsa main has after v0.2.33. Without it, its log gives totals only."
            let control = "Kapitsa's control socket"
            table.active = .needs(hint: socket, source: control)
            table.desks = .needs(hint: socket, source: control)
            table.waiting = .needs(hint: socket, source: control)
            table.served = .needs(hint: socket, source: control)
            table.throughput = .reported("Kapitsa's control socket, or its log")
            table.memory = .reported("Kapitsa's control socket")
            table.context = .reported("Kapitsa's control socket")
            table.cache = .reported("Kapitsa's control socket")
            table.perRequest = .reported("Kapitsa's control socket")
        case .omlx:
            table.active = .reported("oMLX /api/status")
            table.desks = .never("oMLX takes every request that arrives; it has no slot limit to report.")
            table.waiting = .reported("oMLX /api/status")
            table.throughput = .reported("oMLX's admin API")
            table.served = .reported("oMLX /api/status")
            table.memory = .reported("oMLX /api/status")
            table.context = .reported("oMLX /api/status")
            table.cache = .reported("oMLX /api/status")
            table.perRequest = .reported("oMLX's usage history")
        case .mtplx:
            table.active = .reported("MTPLX /v1/mtplx/snapshot")
            table.desks = .never("MTPLX reports no slot limit.")
            table.waiting = .notApplicable("MTPLX reports no queue.")
            table.throughput = .reported("MTPLX /v1/mtplx/snapshot")
            table.served = .reported("MTPLX /v1/mtplx/snapshot")
            table.memory = .reported("MTPLX /v1/mtplx/snapshot")
            table.context = .reported("MTPLX /v1/mtplx/snapshot")
            table.cache = .reported("MTPLX /v1/mtplx/snapshot")
            table.perRequest = .reported("MTPLX /v1/mtplx/snapshot")
        case .splash:
            table.active = .reported("Splash /status")
            table.desks = .never("Splash reports no slot limit.")
            table.waiting = .reported("Splash /status")
            table.throughput = .reported("Splash's token totals between two readings")
            table.served = .reported("Splash /status")
            table.memory = .reported("Splash /status")
            table.context = .reported("Splash /status")
            table.cache = .reported("Splash /status")
        case .vllm:
            table.active = .reported("vLLM /metrics")
            table.desks = .never("vLLM reports how many requests it is running, not the limit it was started with.")
            table.waiting = .reported("vLLM /metrics")
            table.throughput = .reported("vLLM /metrics")
            table.served = .reported("vLLM /metrics")
            table.memory = .reported("vLLM /metrics")
            table.context = .reported("vLLM /metrics")
            table.cache = .reported("vLLM /metrics")
        case .llamacpp:
            let metrics = "Start llama-server with --metrics and it reports this."
            table.active = .reported("llama.cpp /slots")
            table.desks = .reported("llama.cpp /props")
            table.waiting = .needs(hint: metrics, source: "llama.cpp /metrics")
            table.throughput = .needs(hint: metrics, source: "llama.cpp /metrics")
            table.served = .never("llama.cpp keeps no request counter. A parcel leaves the room when a slot frees.")
            table.memory = .never("llama.cpp doesn't report the model's memory.")
            table.context = .reported("llama.cpp /slots")
            table.cache = .needs(hint: metrics, source: "llama.cpp /metrics")
        case .lmstudio:
            table.active = .never("LM Studio reports the loaded models, not the requests on them. " + EngineCapabilities.proxyHint)
            table.desks = .reported("LM Studio /api/v1/models")
            table.waiting = .never("LM Studio reports no queue.")
            table.throughput = .never("LM Studio reports no speed. " + EngineCapabilities.proxyHint)
            table.served = .never("LM Studio keeps no request counter.")
            table.memory = .reported("LM Studio /api/v1/models")
            table.context = .reported("LM Studio /api/v1/models")
            table.cache = .never("LM Studio reports nothing about the prompt cache.")
        case .ollama:
            table.active = .never("Ollama's /api/ps lists the models in memory, not the requests on them. " + EngineCapabilities.proxyHint)
            table.desks = .never("Ollama reports no slot limit (OLLAMA_NUM_PARALLEL isn't in its API).")
            table.waiting = .never("Ollama reports no queue.")
            table.throughput = .never("Ollama reports no speed. " + EngineCapabilities.proxyHint)
            table.served = .never("Ollama keeps no request counter.")
            table.memory = .reported("Ollama /api/ps")
            table.context = .reported("Ollama /api/ps")
            table.cache = .never("Ollama reports nothing about the prompt cache.")
        case .lemonade:
            table.active = .reported("Lemonade /api/v1/health")
            table.desks = .reported("Lemonade's --parallel setting")
            table.waiting = .notApplicable("Lemonade says whether it is busy, not what is behind it.")
            table.throughput = .reported("Lemonade /stats")
            table.served = .reported("Lemonade /stats")
            table.memory = .reported("Lemonade /system-stats")
            table.context = .reported("Lemonade /stats")
            table.cache = .reported("Lemonade /stats")
        case .ninfer:
            table.active = .reported("NInfer /metrics")
            table.desks = .reported("NInfer /monitor/info (max_concurrency)")
            table.waiting = .reported("NInfer /metrics")
            table.throughput = .reported("NInfer's token totals between two readings")
            table.served = .reported("NInfer /metrics")
            table.memory = .reported("NInfer /monitor/info")
            table.context = .reported("NInfer /metrics")
            table.cache = .reported("NInfer /metrics")
        case .sglang:
            let metrics = "Start SGLang with --enable-metrics and it reports this."
            let live = "SGLang /metrics or /v1/loads"
            table.active = .reported(live)
            table.desks = .never("SGLang reports the requests it is running, not the --max-running-requests limit it was started with.")
            table.waiting = .reported(live)
            table.throughput = .reported("SGLang's own decode speed")
            table.served = .needs(hint: metrics, source: "SGLang /metrics")
            table.memory = .reported(live)
            table.context = .needs(hint: metrics, source: "SGLang /metrics")
            table.cache = .needs(hint: metrics, source: "SGLang /metrics")
        case .tensorrt:
            let perf = "Switch its performance metrics on (return_perf_metrics in --extra_llm_api_options, or enable_iter_perf_stats) and it reports this."
            let source = "TensorRT-LLM's performance metrics"
            table.active = .needs(hint: perf, source: source)
            table.desks = .needs(hint: perf, source: "TensorRT-LLM's active-request limit")
            table.waiting = .needs(hint: perf, source: source)
            table.throughput = .needs(hint: perf, source: "TensorRT-LLM's engine steps")
            table.served = .needs(hint: perf, source: source)
            table.memory = .needs(hint: perf, source: source)
            table.context = .needs(hint: perf, source: source)
            table.cache = .needs(hint: perf, source: source)
        case .litellm:
            let metrics = "Add prometheus to callbacks under litellm_settings in LiteLLM's config and it reports this."
            table.active = .reported("LiteLLM /health/backlog (whole proxy)")
            table.desks = .never("LiteLLM passes requests on; the slot limit is the model server's behind it.")
            table.waiting = .reported("LiteLLM /health/backlog (whole proxy)")
            table.throughput = .needs(hint: metrics, source: "LiteLLM's token totals between two readings")
            table.served = .needs(hint: metrics, source: "LiteLLM /metrics")
            table.memory = .notApplicable("LiteLLM holds no model; the server behind it does.")
            table.context = .reported("LiteLLM /v1/model/info")
            table.cache = .needs(hint: metrics, source: "LiteLLM /metrics (cached prompt tokens the provider reports)")
            table.perRequest = .needs(hint: "Connect LiteLLM to its database and it lists each request.", source: "LiteLLM /spend/logs")
        case .openai:
            let metrics = "Only a server with a Prometheus /metrics page Tokenmeter can read (TGI's, vLLM's or llama.cpp's series), or KoboldCpp, reports this. For any other, send requests through Tokenmeter's Engine Proxy."
            let source = "the server's /metrics, or KoboldCpp's /api/extra/perf"
            table.active = .needs(hint: metrics, source: source)
            table.desks = .never("An OpenAI-compatible server doesn't say how many requests it serves at once.")
            table.waiting = .needs(hint: metrics, source: source)
            table.throughput = .needs(hint: metrics, source: "the server's token totals between two readings")
            table.served = .needs(hint: metrics, source: source)
            table.memory = .never("An OpenAI-compatible server doesn't report the model's memory.")
            table.context = .never("An OpenAI-compatible server doesn't report how full the context is.")
            table.cache = .never("An OpenAI-compatible server doesn't report its prompt cache. " + EngineCapabilities.proxyHint)
        case .strata, .basalt, .adamant:
            let name = kind.displayName
            table.active = .reported("\(name) /metrics")
            table.desks = .reported("\(name) /metrics (slots)")
            table.waiting = .reported("\(name) /metrics")
            table.throughput = .reported("\(name) /metrics")
            table.served = .reported("\(name) /metrics")
            table.memory = .reported("\(name) /metrics")
            table.context = .reported("\(name) /metrics")
            table.cache = .reported("\(name) /metrics")
            table.perRequest = .reported("\(name)'s recent requests")
        }
        return table
    }
}

// MARK: - A facility

/// One model a facility holds: a module inside the room.
struct ModuleState: Codable, Equatable, Identifiable {
    var id: String
    var model: String
    /// "serving", "loaded" or "loading".
    var state: String
    var memoryGB: Reading<Double>
    var context: Reading<Int>
    var contextUsed: Reading<Double>
    var active: Reading<Int>
    var throughput: Reading<Double>
    var cacheShare: Reading<Double>
}

/// One engine on one machine, as the Machine Room draws it: a facility on the campus. Every figure says
/// whether it may be drawn, so a part of the building is left out rather than made up.
struct FacilityState: Codable, Equatable, Identifiable {
    var id: String
    /// The server it belongs to: the machine, the address and the engine. A server holding several models has
    /// a facility for each, and they share this, so the campus can stand them together.
    var group: String = ""
    /// The machine it stands on, as the campus names it ("here", or a peer's address) and as the user reads it.
    var machineID: String
    var machine: String
    /// The engine's name ("llama.cpp") and kind ("llamacpp"; empty for an engine Tokenmeter doesn't know).
    var engine: String
    var kind: String
    /// "127.0.0.1:8080".
    var endpoint: String
    /// "online", "loading", "stopping", "offline" or "failed".
    var connection: String
    /// Why, when the connection failed.
    var failure: String?
    /// When the facility was last seen online; nil when it never has been in this run.
    var lastSeen: Date?
    var active: Reading<Int>
    /// Desks in the room: how many requests the engine serves at once.
    var desks: Reading<Int>
    var waiting: Reading<Int>
    var served: Reading<Int>
    var throughput: Reading<Double>
    var promptThroughput: Reading<Double>
    var memoryGB: Reading<Double>
    var contextUsed: Reading<Double>
    var cacheShare: Reading<Double>
    var modules: [ModuleState] = []
    /// The engine's own warning, such as a key it wants or a model it unloaded.
    var warning: String?
    /// What the Doctor found about this facility; empty when nothing.
    var trouble: String = ""
    /// 0 none, 1 worth knowing, 2 slowing things down, 3 serious.
    var severity: Int = 0
    /// The machine that reads the first layers of this model's prompts for it (oMLX's Prefill Accelerator),
    /// when one is paired with it.
    var helper: PrefillHelper? = nil

    var isUp: Bool { connection == "online" }
    /// Whether anything is happening: a request being answered, or tokens flowing.
    var isWorking: Bool {
        guard isUp else { return false }
        if let active = active.value, active > 0 { return true }
        return (throughput.value ?? 0) > 0.05
    }
    /// Which of the concept's four modes the facility can be drawn in: "full" (desks, queue and flow), "flow"
    /// (what it is doing but not in how many places), "loaded" (what it holds, not what it is doing) or "dark".
    var mode: String {
        guard isUp else { return connection == "loading" ? "loading" : "dark" }
        if active.known, desks.known { return "full" }
        if active.known || throughput.known { return "flow" }
        return "loaded"
    }
}

// MARK: - A machine

/// One machine on the campus: the plot the facilities stand on.
struct PlotState: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var remote: Bool
    /// Whether this machine is answering; a connected machine that stopped answering stays on the campus, dark.
    var online: Bool
    var chip: String?
    var gpuPercent: Reading<Double>
    var memoryUsedShare: Reading<Double>
    var watts: Reading<Double>
    var hottestCelsius: Reading<Double>
    /// Whether the machine is being slowed down to cool it.
    var throttling = false
    var trouble = ""
    var severity = 0
    var lastSeen: Date?
    /// The machine's memory, in GB, when it says: the campus plants a tree for every 8 GB of it.
    var memoryTotalGB: Double? = nil
    /// Each graphics card's load, where the machine reports its cards one by one: a fan tower each on the campus.
    var gpus: [GPU]? = nil
    /// What an oMLX prefill helper on this machine sends and receives now, measured on it.
    var helperFlows: [HelperFlow]? = nil
    /// What the machine's network carries now, for the Wire view: its busiest cards, the share of TCP it sent
    /// again (Linux), and the round trip to each machine it called lately. Missing from older recordings.
    var wire: PlotWire? = nil

    /// One graphics card on a machine.
    struct GPU: Codable, Hashable {
        var name: String?
        /// "NVIDIA", "AMD", "Intel", or nil.
        var vendor: String?
        /// Its load, 0 to 100, when it says.
        var percent: Double?
        /// Its cores ("SM" or "CU"), when it says: a wind turbine on the campus for each few of them.
        var cores: Int? = nil
        var coreKind: String? = nil
    }

    /// The GPU's cores where the machine doesn't list its cards one by one (a Mac): Apple's GPU cores, or
    /// "SM"/"CU" added up.
    var gpuCores: Int? = nil
    var gpuCoreKind: String? = nil
    /// The processor's physical cores in their groups, each with its load: a solar panel each on the campus.
    var cpu: [CoreGroup]? = nil

    /// Physical cores that belong together (`MachineStats.CoreGroup`), with each one's load, 0 to 100.
    struct CoreGroup: Codable, Hashable {
        var name: String
        /// "P", "E", "V" (on 3D V-Cache) or empty.
        var kind: String
        var cacheMB: Double? = nil
        var loads: [Double]
    }
}

/// What a machine's network carries, as its own figures: nothing here is split across models or roads.
struct PlotWire: Codable, Equatable {
    var cards: [NetworkCard]
    var resendPercent: Double?
    var links: [NetworkTimings.Link]
    /// Its open connections to other machines, as its kernel counted them (Linux); missing elsewhere.
    var peers: [PeerFlow]? = nil
}

/// The whole campus at one moment: the plots, their facilities, and what just happened.
struct CampusState: Codable, Equatable {
    var at: Date
    var plots: [PlotState] = []
    var facilities: [FacilityState] = []
    /// What changed since the poll before, newest last.
    var events: [RoomEvent] = []
    var note = Facility.about
    /// The MCP servers coding agents use, by the machine of the campus each runs on: a workshop on its plot.
    /// Missing where no agent sent its servers, and from what was saved before 0.8.5.
    var tools: [MCPTools.Site]? = nil
    /// The coding agents, each a house on the plot of the machine it runs on, with what its sessions wait on.
    /// Missing where none reported lately, and from recordings (a replay has no agents).
    var agents: [AgentSite]? = nil

    /// The facilities standing on one plot, in the order the monitor lists them.
    func facilities(on plot: String) -> [FacilityState] { facilities.filter { $0.machineID == plot } }
}

// MARK: - Building it

/// Turning what the engines reported into facilities: the one place that decides what the Machine Room may
/// draw. The painters (Mac and KDE) only read the result.
enum Facility {
    static let about = "A plot is a machine, and its tower is the machine itself: the bars are its load and the fan turns faster the harder it works. A building is one model on one engine. Workstations are the requests an engine serves at once, parcels on the road are requests waiting, and the stream is tokens being written. A part the engine doesn't report isn't drawn."
    /// A figure older than this is marked as the last known one rather than shown as current.
    static let staleAfter: TimeInterval = 15
    /// After this long without an answer, a facility's last known figures are dropped.
    static let forgetAfter: TimeInterval = 120

    /// The engine kind behind a server card, by the engine's display name.
    static func kind(of engine: String) -> EngineKind? {
        EngineKind.allCases.first { $0.displayName == engine }
            ?? EngineKind.allCases.first { $0.displayName.lowercased() == engine.lowercased() }
            ?? EngineKind(rawValue: engine.lowercased())
    }

    /// A facility's id: the machine, the address and the engine, so it keeps its place while the model changes.
    static func id(machine: String, host: String, port: Int, engine: String) -> String {
        "\(machine)|\(host):\(port)|\(engine)"
    }

    /// How the desk count was arrived at, best first.
    enum Desks: Equatable {
        /// The engine reported its slot limit.
        case reported(String)
        /// The user wrote it in the engine's editor (Concurrency).
        case configured
        /// The most requests this facility has been seen answering at once.
        case seen(Int)

        var availability: Availability {
            switch self {
            case .reported: return .reported
            case .configured: return .reported
            case .seen: return .reported
            }
        }
        var source: String {
            switch self {
            case .reported(let source): return source
            case .configured: return "the Concurrency field in this engine's editor"
            case .seen: return "the most requests seen at once"
            }
        }
        var grade: Evidence {
            switch self {
            case .reported: return .measured
            case .configured: return .declared
            case .seen: return .inferred
            }
        }
    }

    /// One facility from the server cards at one address. `cards` are the status report's servers that share the
    /// engine and port (one per loaded model for engines that hold several).
    ///
    /// - Parameters:
    ///   - previous: the same facility at the poll before, so a figure that has just stopped being reported is
    ///     kept as the last known one rather than vanishing.
    ///   - peakActive: the most requests this facility has been seen answering at once, for engines that never
    ///     report a slot limit.
    ///   - configuredDesks: the concurrency the user wrote in the engine's editor, when they did.
    static func facility(_ cards: [StatusReport.Server], machineID: String, machine: String, findings: [DoctorFinding],
                         previous: FacilityState? = nil, peakActive: Int = 0, configuredDesks: Int? = nil,
                         now: Date = Date()) -> FacilityState? {
        guard let first = cards.first else { return nil }
        let kind = kind(of: first.engine)
        let table = EngineCapabilities.of(kind)
        // The liveliest card decides the facility's state: a server holding three models is loading while any
        // of them is, and online as soon as one answers.
        let connection = cards.contains(where: \.isUp) ? "online"
            : cards.first(where: { $0.status == "loading" })?.status
            ?? cards.first(where: { $0.status == "failed" })?.status
            ?? first.status
        let up = connection == "online"

        /// A figure the engine gave now, else the last known one while it is fresh, else why it is missing.
        func read<Value: Codable & Equatable>(_ value: Value?, _ capability: Capability, _ grade: Evidence = .measured,
                                              was keyPath: KeyPath<FacilityState, Reading<Value>>) -> Reading<Value> {
            if let value, up { return .reported(value, from: capability.source, grade: grade, at: now) }
            if let previous {
                let last = previous[keyPath: keyPath]
                if up, let value = last.value, now.timeIntervalSince(last.asOf) <= staleAfter, case .reported = capability {
                    return Reading(value: value, availability: .stale(since: last.asOf), source: last.source,
                                   grade: last.grade, asOf: last.asOf)
                }
            }
            return .missing(up ? capability.missing : (connection == "loading" ? .unavailable : .notApplicable),
                            from: capability.source, at: now)
        }

        func sum(_ value: (StatusReport.Server) -> Int?) -> Int? {
            let found = cards.compactMap(value)
            return found.isEmpty ? nil : found.reduce(0, +)
        }
        func total(_ value: (StatusReport.Server) -> Double?) -> Double? {
            let found = cards.compactMap(value)
            return found.isEmpty ? nil : found.reduce(0, +)
        }
        func largest(_ value: (StatusReport.Server) -> Double?) -> Double? { cards.compactMap(value).max() }

        var state = FacilityState(
            id: id(machine: machineID, host: first.host, port: first.port, engine: first.engine),
            group: id(machine: machineID, host: first.host, port: first.port, engine: first.engine),
            machineID: machineID, machine: machine, engine: first.engine, kind: kind?.rawValue ?? "",
            endpoint: "\(first.host):\(first.port)", connection: connection, failure: first.failure,
            lastSeen: up ? now : previous?.lastSeen,
            active: read(sum { $0.activeRequests }, table.active, was: \.active),
            desks: .missing(.notSupported, at: now),
            waiting: read(sum { $0.deferredRequests }, table.waiting, was: \.waiting),
            served: read(sum { $0.requestsServed }, table.served, was: \.served),
            throughput: read(total { $0.generationTPS }, table.throughput, was: \.throughput),
            promptThroughput: read(total { $0.promptTPS }, table.throughput, was: \.promptThroughput),
            memoryGB: read(total { $0.memoryUsedGB }, table.memory, was: \.memoryGB),
            contextUsed: read(largest { $0.contextUsedFraction }, table.context, was: \.contextUsed),
            cacheShare: read(largest { $0.cacheHitRate }, table.cache, was: \.cacheShare))

        // Desks never disappear: they are what the engine serves at once, not who is sitting down. The engine's
        // own slot limit first, then what the user configured, then the most requests seen at once.
        let reportedSlots = cards.compactMap(\.slots).max()
        let desks: Desks?
        if let slots = reportedSlots, slots > 0 {
            desks = .reported(table.desks.source.isEmpty ? "the engine's slot limit" : table.desks.source)
        } else if let configured = configuredDesks, configured > 0 {
            desks = .configured
        } else if peakActive > 0 {
            desks = .seen(peakActive)
        } else {
            desks = nil
        }
        if let desks {
            let count: Int
            switch desks {
            case .reported: count = reportedSlots ?? 1
            case .configured: count = configuredDesks ?? 1
            case .seen(let peak): count = peak
            }
            state.desks = Reading(value: max(count, state.active.value ?? 0), availability: desks.availability,
                                  source: desks.source, grade: desks.grade, asOf: now)
        } else {
            state.desks = .missing(table.desks.missing, from: table.desks.source, at: now)
        }

        state.warning = cards.compactMap(\.warning).first
        state.helper = cards.compactMap { $0.extras?.prefillHelper }.first { $0.reading }
            ?? cards.compactMap { $0.extras?.prefillHelper }.first
        /// A module's figure: what the card says now, else why it isn't there. A module is one model of one
        /// facility, so there is nothing of its own to fall back on.
        func fresh<Value: Codable & Equatable>(_ value: Value?, _ capability: Capability) -> Reading<Value> {
            if let value, up { return .reported(value, from: capability.source, at: now) }
            return .missing(up ? capability.missing : .notApplicable, from: capability.source, at: now)
        }
        state.modules = cards.map { card in
            ModuleState(id: "\(state.id)|\(card.model.isEmpty ? card.id : card.model)",
                        model: card.model.isEmpty ? first.engine : card.model,
                        state: card.status == "loading" ? "loading"
                            : card.isUp && ((card.activeRequests ?? 0) > 0 || (card.generationTPS ?? 0) > 0.05) ? "serving" : "loaded",
                        memoryGB: fresh(card.memoryUsedGB, table.memory),
                        context: fresh(card.usableContext, table.context),
                        contextUsed: fresh(card.contextUsedFraction, table.context),
                        active: fresh(card.activeRequests, table.active),
                        throughput: fresh(card.generationTPS, table.throughput),
                        cacheShare: fresh(card.cacheHitRate, table.cache))
        }

        let subjects = Set(cards.map { $0.model.isEmpty ? $0.engine : $0.model })
        if let finding = findings.filter({ $0.subject.map(subjects.contains) ?? false })
            .max(by: { $0.severity < $1.severity }) {
            state.trouble = finding.title
            state.severity = finding.severity
        }
        return state
    }

    /// The facilities on one machine, in the order the monitor lists them: one per server, and one per model
    /// for a server that holds several, since the engine reports each model's own requests and speed. The
    /// first model keeps the server's own id, so a server that loads a second model keeps its place and its
    /// history; the others add the model's name. `perModel: false` keeps one facility per server, with every
    /// model as a module of it.
    static func facilities(_ report: StatusReport, machineID: String, previous: [String: FacilityState] = [:],
                           peaks: [String: Int] = [:], configured: [String: Int] = [:], perModel: Bool = true,
                           now: Date = Date()) -> [FacilityState] {
        var order: [String] = []
        var groups: [String: [StatusReport.Server]] = [:]
        for card in report.servers {
            let key = id(machine: machineID, host: card.host, port: card.port, engine: card.engine)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(card)
        }
        let findings = report.doctor ?? []
        var found: [FacilityState] = []
        for key in order {
            let cards = groups[key] ?? []
            let split = perModel && cards.count > 1
            for (index, share) in (split ? cards.map { [$0] } : [cards]).enumerated() {
                let own = index == 0 ? key : "\(key)|\(share[0].model.isEmpty ? share[0].id : share[0].model)"
                guard var state = facility(share, machineID: machineID, machine: report.host, findings: findings,
                                           previous: previous[own], peakActive: peaks[own] ?? 0,
                                           configuredDesks: configured[key], now: now) else { continue }
                state.id = own
                state.group = key
                found.append(state)
            }
        }
        return found
    }

    /// One machine's plot from its report.
    static func plot(_ report: StatusReport, id: String, remote: Bool, online: Bool = true, now: Date = Date()) -> PlotState {
        let stats = report.machine
        let findings = report.doctor ?? []
        var plot = PlotState(id: id, name: report.host, remote: remote, online: online, chip: report.chip ?? stats?.info.chip,
                             gpuPercent: .missing(.notSupported, at: now), memoryUsedShare: .missing(.notSupported, at: now),
                             watts: .missing(.notSupported, at: now), hottestCelsius: .missing(.notSupported, at: now))
        func reading(_ value: Double?, _ source: String) -> Reading<Double> {
            guard online else { return .missing(.notApplicable, at: now) }
            guard let value else { return .missing(.notSupported, from: source, at: now) }
            return .reported(value, from: source, at: now)
        }
        plot.gpuPercent = reading(stats?.gpu?.percent ?? report.system.gpuPercent, "the machine's graphics card")
        let total = stats?.memory.totalGB ?? report.system.memoryTotalGB
        let used = stats.map { $0.memory.usedGB } ?? max(0, report.system.memoryTotalGB - report.system.memoryAvailableGB)
        plot.memoryUsedShare = reading(total > 0 ? min(1, used / total) : nil, "the machine's memory")
        plot.memoryTotalGB = total > 0 ? total : nil
        if let cards = stats?.gpus, !cards.isEmpty {
            plot.gpus = cards.map { PlotState.GPU(name: $0.name, vendor: $0.vendor, percent: online ? $0.percent : nil,
                                                  cores: $0.cores, coreKind: $0.coreKind) }
        }
        if let cores = stats?.info.gpuCores, cores > 0 {
            plot.gpuCores = cores
            plot.gpuCoreKind = stats?.info.gpuCoreKind
        }
        if let stats, !stats.cpu.cores.isEmpty {
            plot.cpu = stats.coreLoads.map { entry in
                PlotState.CoreGroup(name: entry.group.name, kind: entry.group.kind, cacheMB: entry.group.cacheMB,
                                    loads: online ? entry.loads : entry.loads.map { _ in 0 })
            }
        }
        plot.watts = reading(stats?.power?.watts ?? report.system.powerWatts, "the machine's power sensors")
        plot.hottestCelsius = reading([stats?.thermals.cpu, stats?.thermals.gpu].compactMap { $0 }.max(),
                                      "the machine's temperature sensors")
        plot.throttling = stats?.thermals.throttling ?? false
        if let finding = findings.filter({ $0.subject == nil }).max(by: { $0.severity < $1.severity }) {
            plot.trouble = finding.title
            plot.severity = finding.severity
        }
        plot.lastSeen = online ? now : nil
        if online, let flows = report.system.helperTraffic, !flows.isEmpty { plot.helperFlows = flows }
        if online {
            var wire = PlotWire(cards: Array((report.system.network ?? []).prefix(3)), resendPercent: stats?.health?.retransmitPercent,
                                links: report.system.links ?? [])
            if let peers = report.system.peerTraffic, !peers.isEmpty { wire.peers = peers }
            if !wire.cards.isEmpty || wire.resendPercent != nil || !wire.links.isEmpty || wire.peers != nil { plot.wire = wire }
        }
        return plot
    }
}
