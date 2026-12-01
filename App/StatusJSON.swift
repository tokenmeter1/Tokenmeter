import Foundation

/// What Tokenmeter says about itself to other programs: the status endpoint's JSON (`GET /status`), which the
/// `tokenmeter` command, another Mac's Tokenmeter and the Linux service's clients all read. Foundation only,
/// so every platform encodes the same thing.
///
/// Schema 1. Fields may be added; a field is never renamed or removed without raising `schema`. A figure an
/// engine doesn't report is left out rather than sent as null or zero. Times are ISO 8601 in UTC.
struct StatusReport: Codable, Equatable {
    static let currentSchema = 1
    /// The port the status endpoint listens on unless told otherwise.
    static let defaultPort = 7733

    struct Totals: Codable, Equatable {
        var online = 0
        var servers = 0
        /// Generation tokens per second, every server together.
        var throughput = 0.0
        var tokensGenerated = 0
        var promptTokens = 0
        var activeRequests = 0
        var deferredRequests = 0
        /// Which of these totals are known, by figure name ("generationTPS", "tokensGenerated"…): a total some
        /// online server can't add to is unknown, and shown as a dash rather than as a sum that leaves it out.
        /// Left out by versions before it.
        var figures: [String: Provenance]?
    }

    struct System: Codable, Equatable {
        var memoryTotalGB = 0.0
        var memoryAvailableGB = 0.0
        /// 1 normal, 2 elevated, 4 critical; 0 when unknown.
        var memoryPressure = 0
        var swapUsedGB = 0.0
        /// 0 to 100.
        var gpuPercent: Double?
        var gpuMemoryGB: Double?
        /// What the processor and graphics draw now, in watts, and each one's part; left out where the
        /// machine doesn't say.
        var powerWatts: Double?
        var cpuWatts: Double?
        var gpuWatts: Double?
        /// This machine's network cards and what they carry now; left out by versions before it.
        var network: [NetworkCard]?
        /// The other machines Tokenmeter called in the last minute: round trip and jitter, from those calls.
        var links: [NetworkTimings.Link]?
        /// What an oMLX prefill helper on this machine sends and receives now, per machine it helps; left out
        /// when none runs here.
        var helperTraffic: [HelperFlow]?
        /// This machine's open connections to the machines in `links`, as the kernel counted them: bytes each way
        /// and resends (Linux, since 0.8.32).
        var peerTraffic: [PeerFlow]?
    }

    /// Tokens counted so far today, in the machine's time zone.
    struct Today: Codable, Equatable {
        var requests = 0
        /// Every prompt token, cached ones included.
        var prompt = 0
        var cached = 0
        var output = 0
        /// Days in a row with use, ending today or yesterday.
        var streak: Int?
    }

    struct Server: Codable, Equatable, Identifiable {
        var id: String
        var engine: String
        var model: String
        var host: String
        var port: Int
        /// "online", "loading", "stopping", "offline" or "failed".
        var status: String
        var generationTPS: Double?
        var promptTPS: Double?
        var activeRequests: Int?
        var deferredRequests: Int?
        var slots: Int?
        var requestsServed: Int?
        var tokensGenerated: Int?
        var promptTokens: Int?
        var cachedTokens: Int?
        var cacheHitRate: Double?
        var memoryUsedGB: Double?
        var memoryBudgetGB: Double?
        var contextTokens: Int?
        var usableContext: Int?
        var contextUsedFraction: Double?
        var version: String?
        var startedAt: Date?
        var warning: String?
        /// Tokens written per second, averaged since the server started.
        var averageGenerationTPS: Double?
        /// One line about the process, such as "kapitsa · PID 123 · CPU 40% · RAM 20 GiB".
        var processDetail: String?
        /// Why, when `status` is "failed".
        var failure: String?
        /// What only some engines measure (time to first token, speculative decoding, cache detail, tool-call
        /// parsing, named figures); left out when the engine reports none of it.
        var extras: EngineExtras?
        /// The latest finished requests the engine listed, newest last; left out when it lists none.
        var requests: [RequestStat]?
        /// How each figure above is known, or why it is missing, by the figure's name ("generationTPS",
        /// "firstToken"…). Only for a server that is online; left out by versions before it, whose figures then
        /// show without a grade.
        var figures: [String: Provenance]?

        var isUp: Bool { status == "online" }
        /// Up with a model loaded (see `ServerSnapshot.hasModel`).
        var isServing: Bool { isUp && ServerSnapshot.hasModel(model) }
    }

    /// An engine saved on this machine (added under Engines), as another machine's Tokenmeter lists it: what it
    /// is and where it listens, never its API key or data folder.
    struct Engine: Codable, Equatable, Identifiable {
        var id: String
        /// The engine kind's raw name ("llamacpp", "omlx"…) and what the app calls it ("llama.cpp", "oMLX").
        var kind: String
        var kindName: String
        var name: String
        /// As it was saved, so "127.0.0.1" for a server on the machine itself.
        var host: String
        var port: Int
    }

    struct Sample: Codable, Equatable {
        var time: Date
        var gpuPercent: Double?
        var gpuMemoryGB: Double?
        var memoryPercent: Double
        /// Generation tokens per second by server `id`.
        var throughput: [String: Double]
    }

    var schema = StatusReport.currentSchema
    var app = "Tokenmeter"
    var version: String?
    /// The machine's name and chip, such as "studio" and "Apple M3 Ultra".
    var host: String
    var chip: String?
    var time: Date
    var totals = Totals()
    var system = System()
    var today = Today()
    var servers: [Server] = []
    /// The engines saved on this machine; left out when there are none.
    var engines: [Engine]?
    /// The last five minutes, oldest first; only when asked for (`GET /status?history=1`).
    var history: [Sample]?
    /// The machine itself: processor, graphics, memory, thermals, power, disk and network, for the Servers
    /// page. Left out by versions before it; its charts' history is at `GET /machine/history`.
    var machine: MachineStats?
    /// What the Doctor finds slowing this machine's servers down, most serious first; empty when nothing is.
    /// Left out by versions before it.
    var doctor: [DoctorFinding]?

    // MARK: Building one

    static func server(_ snapshot: ServerSnapshot) -> Server {
        let status: String
        var failure: String?
        switch snapshot.status {
        case .online: status = "online"
        case .loading: status = "loading"
        case .stopping: status = "stopping"
        case .offline: status = "offline"
        case .failed(let reason): status = "failed"; failure = reason
        }
        var server = Server(id: snapshot.id, engine: snapshot.engine, model: snapshot.model, host: snapshot.host, port: snapshot.port,
                      status: status, generationTPS: snapshot.generationTPS, promptTPS: snapshot.promptTPS,
                      activeRequests: snapshot.activeRequests, deferredRequests: snapshot.deferredRequests, slots: snapshot.slots,
                      requestsServed: snapshot.requestsServed, tokensGenerated: snapshot.tokensGenerated,
                      promptTokens: snapshot.promptTokens, cachedTokens: snapshot.cachedTokens, cacheHitRate: snapshot.cacheHitRate,
                      memoryUsedGB: snapshot.memoryUsedGB, memoryBudgetGB: snapshot.memoryBudgetGB,
                      contextTokens: snapshot.contextTokens, usableContext: snapshot.usableContext,
                      contextUsedFraction: snapshot.contextUsedFraction, version: snapshot.version, startedAt: snapshot.startedAt,
                      warning: snapshot.warning, averageGenerationTPS: snapshot.averageGenerationTPS,
                      processDetail: snapshot.processDetail, failure: failure)
        if snapshot.extras != EngineExtras() { server.extras = snapshot.extras }
        if !snapshot.recentRequests.isEmpty { server.requests = Array(snapshot.recentRequests.suffix(32)) }
        let figures = Confidence.figures(of: snapshot)
        if !figures.isEmpty { server.figures = figures }
        return server
    }

    /// The totals over a list of servers, as the Monitor's summary bar counts them.
    static func totals(_ servers: [Server]) -> Totals {
        var totals = Totals()
        totals.servers = servers.count
        totals.online = servers.filter(\.isUp).count
        for server in servers {
            totals.throughput += server.generationTPS ?? 0
            totals.tokensGenerated += server.tokensGenerated ?? 0
            totals.promptTokens += server.promptTokens ?? 0
            totals.activeRequests += server.activeRequests ?? 0
            totals.deferredRequests += server.deferredRequests ?? 0
        }
        totals.figures = Confidence.totals(servers)
        return totals
    }

    // MARK: JSON

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        // A figure that came out as not-a-number or infinite (a speed over no time, a NaN in an engine's
        // metrics) would otherwise make the whole report fail to encode, and another machine would get nothing
        // it can read and show this one as not answering. It is written as a marker here and turned into 0 by
        // `finite(_:)`, so older readers, which expect a number, still read the rest.
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: nonFinite, negativeInfinity: nonFinite, nan: nonFinite)
        return encoder
    }

    /// What `encoder` writes in place of a number that isn't finite, before `finite(_:)` replaces it.
    private static let nonFinite = "tokenmeter:not-a-finite-number"

    /// `value` as JSON from `encoder`, with any number that wasn't finite written as 0.
    static func encode<Value: Encodable>(_ value: Value, pretty: Bool = false) throws -> Data {
        let encoder = Self.encoder
        if pretty { encoder.outputFormatting = [.sortedKeys, .prettyPrinted] }
        return finite(try encoder.encode(value))
    }

    /// JSON from `encoder` with its non-finite markers turned into 0.
    static func finite(_ data: Data) -> Data {
        let marker = Data("\"\(nonFinite)\"".utf8)
        guard data.range(of: marker) != nil else { return data }
        var data = data
        while let range = data.range(of: marker) { data.replaceSubrange(range, with: Data("0".utf8)) }
        return data
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    func json(pretty: Bool = false) -> Data {
        do {
            return try Self.encode(self, pretty: pretty)
        } catch {
            // Never "{}": another machine reading it would only see a report it can't read.
            let problem = ["error": "The status report couldn't be written out: \(error)"]
            return (try? JSONEncoder().encode(problem)) ?? Data()
        }
    }

    // MARK: Prometheus

    /// The figures other programs read, each with its points: the Prometheus page (`GET /metrics`) writes them as
    /// text, the OpenTelemetry export (App/OTLP.swift) sends the same ones under the same names. Counts, speeds and
    /// sizes only: no prompt, no reply and no client's name is among them.
    func metrics() -> [Metric] {
        var found: [Metric] = []
        func gauge(_ name: String, _ help: String, _ points: [Metric.Point], counter: Bool = false) {
            guard !points.isEmpty else { return }
            found.append(Metric(name: "tokenmeter_" + name, help: help, counter: counter, points: points))
        }
        func labels(_ server: Server) -> [Metric.Label] {
            [.init("engine", server.engine), .init("model", server.model), .init("host", server.host), .init("port", String(server.port))]
        }
        func each(_ value: (Server) -> Double?, since: Bool = false) -> [Metric.Point] {
            servers.compactMap { server in value(server).map { Metric.Point(labels: labels(server), value: $0, since: since ? server.startedAt : nil) } }
        }
        func one(_ value: Double?) -> [Metric.Point] { value.map { [Metric.Point(labels: [], value: $0)] } ?? [] }
        gauge("servers_online", "Servers answering now.", one(Double(totals.online)))
        gauge("server_up", "1 while the server is online.", each { $0.isUp ? 1 : 0 })
        gauge("generation_tokens_per_second", "Tokens being written per second.", each(\.generationTPS))
        gauge("prompt_tokens_per_second", "Prompt tokens being read per second.", each(\.promptTPS))
        gauge("active_requests", "Requests being served.", each { $0.activeRequests.map { Double($0) } })
        gauge("deferred_requests", "Requests waiting for a slot.", each { $0.deferredRequests.map { Double($0) } })
        gauge("tokens_generated_total", "Tokens written since the server started.", each({ $0.tokensGenerated.map { Double($0) } }, since: true), counter: true)
        gauge("prompt_tokens_total", "Prompt tokens read since the server started.", each({ $0.promptTokens.map { Double($0) } }, since: true), counter: true)
        gauge("requests_total", "Requests served since the server started.", each({ $0.requestsServed.map { Double($0) } }, since: true), counter: true)
        gauge("first_token_seconds", "Typical (median) seconds from a request's arrival to its first token.", each { $0.extras?.firstToken })
        gauge("draft_acceptance_ratio", "Share of drafted tokens the main model accepted (speculative decoding).", each { $0.extras?.draftAcceptance })
        gauge("model_memory_gigabytes", "Memory the model uses.", each(\.memoryUsedGB))
        gauge("context_used_ratio", "Share of the usable context in use, 0 to 1.", each(\.contextUsedFraction))
        gauge("gpu_utilization_percent", "GPU load, 0 to 100.", one(system.gpuPercent))
        gauge("gpu_memory_gigabytes", "Memory in use by the GPU.", one(system.gpuMemoryGB))
        gauge("power_watts", "What the processor and graphics draw now.", one(system.powerWatts))
        gauge("memory_available_gigabytes", "Memory the system can hand out without swapping.", one(system.memoryAvailableGB))
        gauge("memory_total_gigabytes", "Physical memory.", one(system.memoryTotalGB))
        gauge("memory_pressure_level", "1 normal, 2 elevated, 4 critical.", one(Double(system.memoryPressure)))
        gauge("swap_used_gigabytes", "Swap in use.", one(system.swapUsedGB))
        gauge("today_tokens", "Tokens counted today, prompt and output.", [
            Metric.Point(labels: [.init("kind", "prompt")], value: Double(today.prompt)),
            Metric.Point(labels: [.init("kind", "cached")], value: Double(today.cached)),
            Metric.Point(labels: [.init("kind", "output")], value: Double(today.output)),
        ])
        gauge("today_requests", "Requests counted today.", one(Double(today.requests)))
        return found
    }

    /// The same figures in the Prometheus text format (`GET /metrics`), for Grafana and the like.
    func prometheus() -> String { Metric.prometheus(metrics()) }

    static func number(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int64(value)) : String(value)
    }

    // MARK: Text

    /// A few lines for a terminal: the machine, then a row per server.
    func text() -> String {
        var lines = ["\(host)\(chip.map { " · \($0)" } ?? "")"]
        var system = String(format: "%.1f tok/s · %d of %d servers online", totals.throughput, totals.online, totals.servers)
        if let gpu = self.system.gpuPercent { system += String(format: " · GPU %.0f%%", gpu) }
        system += String(format: " · %.1f of %.0f GB free", self.system.memoryAvailableGB, self.system.memoryTotalGB)
        lines.append(system)
        lines.append("today: \(today.prompt + today.output) tokens in \(today.requests) requests")
        if !servers.isEmpty { lines.append("") }
        let width = min(48, servers.map(\.model.count).max() ?? 0)
        for server in servers {
            let name = server.model.count > width ? String(server.model.prefix(width - 1)) + "…" : server.model
            let speed = server.isUp ? (server.generationTPS.map { String(format: "%.1f tok/s", $0) } ?? "online") : server.status
            let local = server.host == "127.0.0.1" || server.host == "localhost"
            lines.append("\(name.padding(toLength: width, withPad: " ", startingAt: 0))  \(speed.padding(toLength: 12, withPad: " ", startingAt: 0))  \(server.engine) \(local ? "" : server.host):\(server.port)")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

// MARK: - A machine's saved engines

extension StatusReport {
    /// The servers in this report that a saved engine stands for: the same port on the same host, where every
    /// name for "this machine" counts as one host.
    func servers(for engine: Engine) -> [Server] {
        servers.filter { server in
            server.port == engine.port && (server.host == engine.host || (OMLX.isLoopback(server.host) && OMLX.isLoopback(engine.host)))
        }
    }

    /// Where the engine listens as another machine would say it: "studio:8080" for one on the machine itself.
    func address(of engine: Engine) -> String {
        "\(OMLX.isLoopback(engine.host) ? host : engine.host):\(engine.port)"
    }
}

// MARK: - This machine's report

extension StatusReport {
    /// This machine's figures now, from the monitor and the usage history.
    /// `since` leaves out the history a reader already has: only samples after that moment are given.
    @MainActor static func current(history: Bool, since: Date? = nil) -> StatusReport {
        let monitor = EngineMonitor.shared
        var report = StatusReport(host: machineName, time: Date())
        report.version = StatusReport.appVersion
        report.chip = GPUStats.chipName
        report.servers = monitor.servers.map(StatusReport.server)
        report.totals = StatusReport.totals(report.servers)
        report.system = StatusReport.System(memoryTotalGB: SystemMemory.totalGB, memoryAvailableGB: SystemMemory.availableGB(),
                                            memoryPressure: SystemMemory.pressure(), swapUsedGB: SystemMemory.swapUsedGB(),
                                            gpuPercent: monitor.gpu.utilization, gpuMemoryGB: monitor.gpu.memoryInUseGB)
        if !monitor.network.isEmpty { report.system.network = Array(monitor.network.prefix(4)) }
        let links = NetworkTimings.shared.links()
        if !links.isEmpty { report.system.links = links }
        if !monitor.helperTraffic.isEmpty { report.system.helperTraffic = monitor.helperTraffic }
        if !monitor.peerTraffic.isEmpty { report.system.peerTraffic = monitor.peerTraffic }
        if let power = monitor.power {
            report.system.powerWatts = power.watts
            report.system.cpuWatts = power.cpu
            report.system.gpuWatts = power.gpu
        }
        if let today = UsageStore.shared.usage(on: Date()) {
            report.today = StatusReport.Today(requests: today.requests, prompt: today.prompt, cached: today.cached, output: today.output)
        }
        report.today.streak = UsageStore.shared.currentStreak
        let saved = EngineConfigStore.shared.engines.map {
            StatusReport.Engine(id: $0.id.uuidString, kind: $0.kind.rawValue, kindName: $0.kind.displayName,
                                name: $0.name, host: $0.server, port: $0.port)
        }
        if !saved.isEmpty { report.engines = saved }
        report.machine = MachineMonitor.shared.current
        report.doctor = DoctorStore.shared.findings
        if history {
            report.history = monitor.history.filter { sample in since.map { sample.time > $0 } ?? true }.map {
                StatusReport.Sample(time: $0.time, gpuPercent: $0.gpuPercent, gpuMemoryGB: $0.gpuMemoryGB,
                                    memoryPercent: $0.memoryPercent, throughput: $0.throughput)
            }
        }
        return report
    }

    /// "studio", from the host name without its domain.
    static let machineName: String = {
        // TOKENMETER_NAME names the machine something else than its host name (several services on one host, in checks).
        if let name = ProcessInfo.processInfo.environment["TOKENMETER_NAME"]?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
            return String(name.prefix(100))
        }
        let name = HostCalls.hostName()
        return name.split(separator: ".").first.map(String.init) ?? "This computer"
    }()
}

/// One request to the local server.
struct LocalRequest {
    let method: String
    let path: String
    /// What follows the "?", undecoded.
    let query: String
    /// Header names are lowercased.
    let headers: [String: String]
    let body: Data

    func has(query item: String) -> Bool { query.split(separator: "&").contains { $0 == item } }
}

struct LocalResponse {
    var code = 200
    var type = "application/json"
    var body = Data()
    /// Headers besides the type, length and caching ones every answer has.
    var headers: [String: String] = [:]
    /// What a reader may do with a copy: nil is keep none (`no-store`), as for every figure. A file that only
    /// changes with the version says "no-cache" and sets an `ETag`: keep it, and ask whether it is still the one.
    var cache: String?

    /// The status line and headers, for a connection that closes after the answer.
    var head: String { head(open: false) }

    /// The status line and headers. `open`: the connection stays open for the reader's next question.
    func head(open: Bool) -> String {
        let reasons = [200: "OK", 202: "Accepted", 204: "No Content", 302: "Found", 304: "Not Modified", 400: "Bad Request", 403: "Forbidden",
                       404: "Not Found", 405: "Method Not Allowed", 409: "Conflict", 413: "Payload Too Large", 500: "Internal Server Error"]
        var text = "HTTP/1.1 \(code) \(reasons[code] ?? "OK")\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\n"
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) { text += "\(name): \(value)\r\n" }
        return text + "Cache-Control: \(cache ?? "no-store")\r\nConnection: \(open ? "keep-alive" : "close")\r\n\r\n"
    }

    static func text(_ text: String, code: Int = 200) -> LocalResponse {
        LocalResponse(code: code, type: "text/plain; charset=utf-8", body: Data(text.utf8))
    }
}

extension StatusReport {
    /// Tokenmeter's version. The Mac app reads it from its Info.plist, which build-library-app.sh writes; the
    /// Linux service has no Info.plist, so it uses `releaseVersion`. Keep that in step with the build scripts.
    static let releaseVersion = "0.9.20"
    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? releaseVersion
    }
}
