#if os(Linux) || TOKENMETER_SERVICE
import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
#if canImport(CRT)
import CRT
#endif

/// The `tokenmeter` command on Linux, and Tokenmeter's background service on a Mac (built from the same package,
/// see Package.swift). `tokenmeter serve` watches the inference servers on this machine with the
/// same engine code as the Mac app and answers the status endpoint (`GET /status`, `GET /metrics`), which the
/// KDE app and tray widget read. Every other command asks a running service and prints the answer, as on the Mac.
@main
enum TokenmeterService {
    static let usage = """
    usage: tokenmeter serve [--port <n>] [--network]
           tokenmeter <status|tps|metrics> [--host <name>] [--port <n>]
           tokenmeter mcp [--port <n>]
           tokenmeter mesh [allow|not-now|ignore|remove <name>] [add <address>] [--port <n>]
           tokenmeter mesh install [<user@machine>] | mesh offer
           tokenmeter join <address> [--port <n>]
           tokenmeter update [check|install [--all]|back|set <check|source|action> <value>]
           tokenmeter tools

      serve             watch this machine's inference servers and answer the status endpoint
                        (port \(StatusReport.defaultPort); other machines can reach it unless "Let Other Machines
                        Read It" was switched off in the app's Settings; --network opens it whatever that says)
      status [--json]   the machine, then a line per server (or the status JSON)
      tps               tokens per second now, as a bare number
      metrics           the figures in the Prometheus text format
      mcp               an MCP server on standard input and output, for coding agents (it asks the service)
      mesh              the machines this one shares with and the ones asking to join; `mesh allow <name>` lets
                        one in, `mesh add <address>` adds the machine at an address
      tools             the MCP servers your coding agents use, and the machine and process each runs on
      mesh install      put Tokenmeter's service on another machine over SSH (with a key, no password) and add it
                        to this mesh; without a machine, lists the ones known here. `mesh offer` prints a
                        command to paste on a machine SSH can't get in to
      update            this machine's version, a later one when there is, and how the mesh's machines stand;
                        `update check` looks now, `update install` installs it here and `--all` on every
                        machine, `update back` returns to the version before
      join <address>    ask the mesh of the machine at an address ("spark-2" or "spark-2:7744") to let this one in

    The service also answers what the KDE app's pages ask: /usage, /engines, /settings, /proxies, /agents,
    /performance, /costs, /gizmo, /monitor, /history, /reading, /machines, /servers and /server. Coding agents can post their reports to /v1/agent-reports and use
    Tokenmeter as an MCP server at /mcp.
    """

    #if canImport(Darwin)
    /// On a Mac the work is scheduled on the main run loop (timers, `receive(on: RunLoop.main)`), which an async
    /// main would never run, so the service starts and then runs it.
    static func main() {
        MainActor.assumeIsolated { start() }
        RunLoop.main.run()
    }
    #else
    @MainActor static func main() async {
        start()
        while true { try? await Task.sleep(nanoseconds: 3_600_000_000_000) }
    }
    #endif

    /// Saves what is counted, before the service stops.
    @MainActor static func saveEverything() {
        MeshDiscovery.shared.stop()
        UsageStore.shared.save(wait: true)
        Saver.shared.flush(wait: true)
        EngineMonitor.shared.saveMinutes(wait: true)
        MachineMonitor.shared.save(wait: true)
        RequestLogStore.shared.flush(wait: true)
        // Everything asked of the database so far is written before the service goes.
        Database.shared?.writeNow { _ in }
        RoomRecorder.shared.flush(wait: true)
        ActivityStore.shared.save(wait: true)
        DoctorLog.shared.save(wait: true)
        Prefs.defaults.synchronize()
    }

    @MainActor static func start() {
        let arguments = CommandLine.arguments
        guard arguments.count > 1, arguments[1] == "serve" else {
            if arguments.count > 1, !["help", "--help", "-h"].contains(arguments[1]), CommandLineTool.handles(arguments) {
                exit(CommandLineTool.run(arguments))
            }
            print(usage)
            exit(arguments.count > 1 && ["help", "--help", "-h"].contains(arguments[1]) ? 0 : 2)
        }

        #if os(macOS)
        // Started by launchd, what it prints would go nowhere: it goes to a log file instead.
        if isatty(STDOUT_FILENO) == 0 { logToFile() }
        #endif
        // Lines reach the journal as they are printed, not when a buffer fills.
        #if os(Windows)
        // Windows has no line buffering: each write goes out as it is made.
        setvbuf(stdout, nil, _IONBF, 0)
        #else
        setlinebuf(stdout)
        raiseOpenFileLimit()
        #endif
        var port = StatusReport.defaultPort, network = false
        #if os(macOS)
        // On a Mac the port is the app's status endpoint setting, so the app finds the service where it looks.
        let saved = Prefs.defaults.integer(forKey: "statusEndpointPort")
        if (1...65535).contains(saved) { port = saved }
        #endif
        var index = 2
        while index < arguments.count {
            switch arguments[index] {
            case "--network": network = true
            case "--port" where index + 1 < arguments.count:
                index += 1
                guard let value = Int(arguments[index]), (1...65535).contains(value) else { fail("--port takes a number from 1 to 65535.") }
                port = value
            default: fail("Unknown option \(arguments[index]).\n\n\(usage)")
            }
            index += 1
        }

        #if os(Windows)
        // Ctrl+C, or the console closing. (A task that Task Scheduler ends is stopped without a word; what is
        // counted is saved every few minutes as well.)
        WindowsCalls.onStop {
            DispatchQueue.main.sync { MainActor.assumeIsolated { saveEverything() } }
            exit(0)
        }
        #else
        // What it prints may have nowhere to go: started from a terminal that has closed, or piped to a reader that
        // has finished. Writing there must not stop the service.
        signal(SIGPIPE, SIG_IGN)

        // Saves what is counted before stopping, as the Mac app does when it quits.
        for number in [SIGINT, SIGTERM] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler {
                MainActor.assumeIsolated { saveEverything() }
                exit(0)
            }
            source.resume()
            signalSources.append(source)
        }
        #endif

        // One of them does the work: this service, or a Tokenmeter app that watches this machine itself.
        guard WorkLock.take() else {
            fail("Tokenmeter is already watching this machine (\(WorkLock.holder ?? "another process")). Quit it first: two of them mustn't count the same requests or open the same ports.")
        }
        // The history database, opened before anything counts or reads. One written by a later version of Tokenmeter
        // is left as it is and the service stops: going back a version is not supported once the history is in it.
        do {
            try Database.start()
            HistoryMove.begin()
        } catch Database.Problem.newer(let found, let known) {
            fail("\(Database.Problem.newer(found: found, known: known))")
        } catch {
            print("History: \(error) What is counted from now on is held in memory only, and is gone when the service stops.")
        }
        registerRoutes()
        networkFlag = network
        statusPort = port
        FleetStore.ownPort = port
        let server = LocalServer { asked in
            // A viewer's request is marked as one, or refused (App/MeshViewers.swift).
            let (request, refusal) = await StatusEndpoint.shared.admit(asked)
            if let refusal { return refusal }
            // The feed may hold its answer until there is news; everything else answers at once.
            if request.path == "/feed", request.method.uppercased() == "GET" { return await StatusEndpoint.shared.feed(request) }
            // Passing a member's question on to another member waits for that one's answer.
            if request.path == MeshRoutes.relayPath, request.method.uppercased() == "GET" { return await MeshRoutes.relay(request) }
            // The waterfall's streams may wait for the next piece too (App/LiveTap.swift).
            if request.path == liveStreamsPath, request.method.uppercased() == "GET" { return await liveStreams(request) }
            // Another member's alert settings, and copying this machine's channels to them, wait for the members.
            if request.path == AlertRoutes.remotePath, request.method.uppercased() == "POST" { return await AlertRoutes.remote(request) }
            if request.path == AlertRoutes.copyPath, request.method.uppercased() == "POST" { return await AlertRoutes.copyToAll(request) }
            // Another member's targets, or a target added on every machine, wait for the members too.
            if await TargetRoutes.isRemote(request) { return await TargetRoutes.remote(request) }
            return await StatusEndpoint.shared.answer(request)
        }
        do {
            try server.start(port: port, network: sharing)
        } catch {
            fail(Self.portMessage(port, error))
        }
        statusServer = server
        print("Tokenmeter is watching this machine. Status: http://\(sharing ? StatusReport.machineName : "127.0.0.1"):\(port)/status")
        EngineMonitor.shared.start()
        // A phone alert's link opens the web dashboard: on HTTPS when `tailscale serve` gives it, else by this
        // machine's Tailscale name (an address at home wouldn't open away from it); no link without Tailscale.
        PhoneAlerts.dashboard = {
            guard let tailscale = TailscaleSelf.cached() else { return nil }
            if let https = tailscale.served[port] { return https + "/view/#/insights" }
            return tailscale.name.map { "http://\($0):\(port)/view/#/insights" }
        }
        AlertCenter.shared.start()
        ProxyStore.shared.start()
        MCPProxyStore.shared.start()
        AgentReportStore.shared.start()
        FleetStore.shared.start()
        // Watch live takes in the other members' streams while it is on here.
        LiveMesh.start()
        // The mesh: this service's place among the other Tokenmeter services, kept from here on.
        MeshRoutes.start(port: port)
        AlertRoutes.start()
        TargetRoutes.start()
        SpendRoutes.start()
        SetupRoutes.start()
        ModelRoutes.start()
        OTLPRoutes.start()
        // Insights watch from the start, so changes and findings are kept while no app is open.
        InsightStore.shared.start()
        // Gizmo listens from the start, so it can react to requests while its page is closed.
        _ = GizmoStore.shared
        // Sessions that have ended are told once and kept (`SessionShelf`): shortly after the start, once the old
        // files are in the database, and every hour from then on.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            while true {
                while HistoryMove.reading { try? await Task.sleep(nanoseconds: 2_000_000_000) }
                XRaySource.catchUp()
                try? await Task.sleep(nanoseconds: 3_600_000_000_000)
            }
        }
    }

    #if !os(Windows)
    @MainActor private static var signalSources: [DispatchSourceSignal] = []
    #endif

    // MARK: Letting other machines read the status endpoint

    /// The setting the Mac app keeps under the same name ("Let Other Machines Read It").
    static let sharingKey = "statusEndpointNetwork"
    @MainActor private static var statusServer: LocalServer?
    @MainActor private(set) static var statusPort = StatusReport.defaultPort
    /// `--network` on the command line: open to other machines whatever the setting says.
    @MainActor private(set) static var networkFlag = false
    /// Why the port couldn't be opened the way the setting asks, when it couldn't.
    @MainActor private(set) static var sharingProblem: String?

    /// Whether other machines can read the status endpoint.
    /// A service answers the other machines unless it was told to keep to itself: the mesh is made of services
    /// that can ask each other. A machine whose setting was switched off before the mesh stays closed.
    @MainActor static var sharing: Bool { networkFlag || Prefs.defaults.object(forKey: sharingKey) as? Bool != false }

    /// Saves the setting and opens the port again the new way: on every address, or on this machine only.
    /// The answer to the request that asked for this still goes out; only the listening socket changes.
    @MainActor static func setSharing(_ on: Bool) {
        let before = sharing
        Prefs.defaults.set(on, forKey: sharingKey)
        Prefs.defaults.synchronize()
        sharingProblem = nil
        guard let server = statusServer, sharing != before else { return }
        server.stop()
        do {
            try server.start(port: statusPort, network: sharing)
            print("The status endpoint now answers \(sharing ? "other machines too" : "this machine only").")
        } catch {
            sharingProblem = "Port \(statusPort) couldn't be opened again: \(error.localizedDescription)"
            Prefs.defaults.set(before, forKey: sharingKey)
            Prefs.defaults.synchronize()
            // Back to how it was, so the app can still reach the service.
            try? server.start(port: statusPort, network: before)
        }
    }

    /// The routes every client reads, then the ones behind the KDE app's pages (Linux/Endpoints.swift). Shared
    /// code adds its own, as `AgentReportStore` does for `POST /v1/agent-reports`.
    @MainActor static func registerRoutes() {
        let endpoint = StatusEndpoint.shared
        endpoint.route("GET", "/status") { request in
            // `since` (seconds since 1970) leaves out the samples a reader already has.
            let since = request.value("since").flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
            return LocalResponse(body: StatusReport.current(history: request.has(query: "history=1") || request.has(query: "history=true"),
                                                            since: since).json())
        }
        endpoint.route("GET", "/metrics") { _ in
            LocalResponse(type: "text/plain; version=0.0.4; charset=utf-8",
                          body: Data((StatusReport.current(history: false).prometheus() + TargetStore.shared.prometheus()).utf8))
        }
        endpoint.route("GET", "/") { _ in
            .text("Tokenmeter status endpoint. GET /status for JSON (add ?history=1 for the last five minutes), GET /metrics for Prometheus.\n")
        }
        // `?machine=` is whose use to answer with: "all" (this machine and every machine that shares its history,
        // the default), "here", or another machine's address. Servers are this machine's own either way.
        endpoint.route("GET", "/usage") { request in
            let history = FleetStore.shared.usage(MachineScope(request.value("machine")))
            return json(UsageAnswer(days: history.days, servers: UsageStore.shared.servers, streak: history.currentStreak))
        }
        registerLiveRoutes()
        SharedHistory.register()
        SharedRoom.register()
        MachineMonitor.register()
        MCP.register()
        endpoint.route("GET", "/engines") { _ in
            json(EnginesAnswer(engines: EngineConfigStore.shared.engines.map(SavedEngine.init), kinds: kinds.map(KindAnswer.init)))
        }
        endpoint.route("POST", "/engines") { request in saveEngine(request) }
        endpoint.route("DELETE", "/engines") { request in deleteEngine(request) }
        registerFeatureRoutes()
        registerMonitorRoutes()
        registerServerRoutes()
        registerDrillRoutes()
        registerHistoryRoutes()
        registerLabRoutes()
        registerBenchRoutes()
        registerShareRoutes()
        WebRoutes.start()
        // What the Mac app shows when it leaves the work to this service (see ServiceMirror).
        ServiceMirror.register { path, handler in
            endpoint.route("GET", path) { request in handler(request.query, request.headers[LocalServer.peerHeader] == "local") }
        }
    }

    // MARK: Usage and engines, for the KDE app

    /// The engines that can be added, in the order the Add Engine sheet lists them: the ones that run on Linux,
    /// then the ones that run on Apple silicon only, which are watched on a Mac over the network, and last the kind for
    /// any other OpenAI-compatible server.
    static let kinds: [EngineKind] = [.llamacpp, .ollama, .vllm, .sglang, .tensorrt, .lmstudio, .lemonade, .litellm, .ninfer, .adamant, .basalt, .strata, .kapitsa, .omlx, .mtplx, .splash, .openai]

    /// `GET /usage?machine=<all|here|address>`: every day's tokens, all servers together and, for this machine,
    /// per server (keyed "host:port").
    private struct UsageAnswer: Encodable {
        let days: [String: DayUsage]
        let servers: [String: [String: DayUsage]]
        let streak: Int
    }

    /// A saved engine as `GET /engines` lists it: everything but the key itself.
    private struct SavedEngine: Encodable {
        let id: String, kind: String, name: String, server: String
        let port: Int
        let hasAPIKey: Bool
        /// What its use is filed under in `GET /usage`'s `servers`.
        let usageKey: String

        init(_ engine: EngineConfig) {
            id = engine.id.uuidString; kind = engine.kind.rawValue; name = engine.name; server = engine.server
            port = engine.port; hasAPIKey = !(engine.apiKey ?? "").isEmpty; usageKey = engine.usageKey
        }
    }

    /// Whether servers of this kind can run on this machine: on Linux, not the ones for Apple silicon only.
    static func runsHere(_ kind: EngineKind) -> Bool {
        #if os(macOS)
        return true
        #else
        return !kind.appleSiliconOnly
        #endif
    }

    private struct KindAnswer: Encodable {
        let id: String, name: String
        let defaultPort: Int
        let note: String?
        /// Runs on Apple silicon only, so it is added by a Mac's address, never this machine's.
        let remoteOnly: Bool
        /// What an engine of this kind can report, figure by figure, for its Telemetry tab while none of its
        /// servers answers; a server that does carries its own grades in `GET /status`.
        let telemetry: [TelemetryRow]

        init(_ kind: EngineKind) {
            id = kind.rawValue; name = kind.displayName; defaultPort = kind.defaultPort; note = kind.note
            remoteOnly = !TokenmeterService.runsHere(kind)
            telemetry = Confidence.telemetry(kind: kind)
        }
    }

    private struct EnginesAnswer: Encodable {
        let engines: [SavedEngine]
        let kinds: [KindAnswer]
    }

    /// What `POST /engines` takes. With an `id` it replaces that engine; a missing `apiKey` then keeps the saved one.
    private struct EngineInput: Decodable {
        var id: String?
        var kind: String
        var name: String?
        var server: String?
        var port: Int?
        var apiKey: String?
        /// Kapitsa's data folder on this Mac (KAPITSA_HOME), from the Mac app's sheet.
        var dataFolder: String?
    }

    static func json<T: Encodable>(_ value: T, code: Int = 200) -> LocalResponse {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return LocalResponse(code: code, body: (try? encoder.encode(value)) ?? Data("{}".utf8))
    }

    /// Saved engines can hold API keys, and settings decide what this machine asks and opens, so only programs
    /// on this machine change them.
    static func refusal(_ request: LocalRequest) -> LocalResponse? {
        request.headers[LocalServer.peerHeader] == "local" ? nil : .text("This can be changed from this machine only.\n", code: 403)
    }

    @MainActor private static func saveEngine(_ request: LocalRequest) -> LocalResponse {
        if let refusal = refusal(request) { return refusal }
        guard let input = try? JSONDecoder().decode(EngineInput.self, from: request.body), let kind = EngineKind(rawValue: input.kind) else {
            return .text("Send JSON with a kind (\(kinds.map(\.rawValue).joined(separator: ", "))) and optionally name, server, port and apiKey.\n", code: 400)
        }
        let port = input.port ?? kind.defaultPort
        guard (1...65535).contains(port) else { return .text("The port must be from 1 to 65535.\n", code: 400) }
        let server = (input.server ?? "").trimmingCharacters(in: .whitespaces)
        let name = (input.name ?? "").trimmingCharacters(in: .whitespaces)
        if !runsHere(kind), server.isEmpty || OMLX.isLoopback(server) {
            return .text("\(kind.displayName) runs on Apple silicon Macs only. Enter the Mac's address, such as studio.local or 192.168.1.20.\n", code: 400)
        }
        let existing = input.id.flatMap { id in EngineConfigStore.shared.engines.first { $0.id.uuidString == id } }
        if input.id != nil, existing == nil { return .text("No engine has that id.\n", code: 404) }
        var engine = existing ?? EngineConfig(kind: kind, name: "", server: "", port: port)
        engine.kind = kind
        engine.name = name.isEmpty ? kind.displayName : name
        engine.server = server.isEmpty ? "127.0.0.1" : server
        engine.port = port
        if let key = input.apiKey { engine.apiKey = key.isEmpty ? nil : key }
        if let folder = input.dataFolder { engine.dataFolder = folder.isEmpty ? nil : folder }
        EngineConfigStore.shared.save(engine)
        return json(SavedEngine(engine))
    }

    @MainActor private static func deleteEngine(_ request: LocalRequest) -> LocalResponse {
        if let refusal = refusal(request) { return refusal }
        let id = request.query.split(separator: "&").first { $0.hasPrefix("id=") }.map { String($0.dropFirst(3)) } ?? ""
        guard let engine = EngineConfigStore.shared.engines.first(where: { $0.id.uuidString == id }) else {
            return .text("No engine has that id.\n", code: 404)
        }
        EngineConfigStore.shared.delete(engine)
        return LocalResponse(code: 204, type: "text/plain; charset=utf-8")
    }

    /// Why the status port couldn't be opened, naming the program on it. No other port is offered: the window and
    /// the tray read the service on its usual one.
    #if os(macOS)
    /// ~/Library/Logs/Tokenmeter/service.log, begun again when it passes a megabyte.
    static let logURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Tokenmeter/service.log")

    private static func logToFile() {
        let url = logURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        let mode = size > 1_000_000 ? "w" : "a"
        guard freopen(url.path, mode, stdout) != nil else { return }
        _ = freopen(url.path, "a", stderr)
        setlinebuf(stderr)
        let stamp = ISO8601DateFormatter().string(from: Date())
        print("\n\(stamp) Tokenmeter service \(StatusReport.appVersion) starting (process \(getpid())).")
    }
    #endif

    static func portMessage(_ port: Int, _ error: Error, holder: String?? = nil) -> String {
        let who = holder ?? PortCheck.holder(port)
        if PortCheck.code(of: error) == EADDRINUSE {
            if let who, who.hasPrefix("tokenmeter") {
                return "Port \(port) can't be opened: another Tokenmeter service, \(who), already serves it, so this one isn't needed. Stop that one first to start this one."
            }
            #if os(macOS)
            return "Port \(port) can't be opened: it is used by " + (who ?? "another program") + ". Stop that program (`lsof -nP -iTCP:\(port) -sTCP:LISTEN` names it), or move Tokenmeter's status endpoint to another port in Settings."
            #else
            return "Port \(port) can't be opened: it is used by " + (who ?? "another program") + ". Stop that program, or start Tokenmeter on another port with `tokenmeter serve --port <n>` (the window and the tray read port \(StatusReport.defaultPort) only)."
            #endif
        }
        return PortCheck.problem(port: port, error: error, what: "the Tokenmeter service", network: false).text
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }
}

#if !os(Windows)
/// Lifts the soft limit on open files to the hard one. systemd starts services with a soft limit of 1024, which
/// the proxies, the status port and the engines they talk to share; the hard limit is usually far higher.
func raiseOpenFileLimit() {
    var limit = rlimit()
    #if canImport(Glibc)
    let resource = Int32(RLIMIT_NOFILE.rawValue)
    #else
    let resource = RLIMIT_NOFILE
    #endif
    guard getrlimit(resource, &limit) == 0, limit.rlim_cur < limit.rlim_max else { return }
    // Capped: a child process started by Foundation closes every descriptor up to the limit before it runs.
    limit.rlim_cur = min(limit.rlim_max, 65_536)
    guard limit.rlim_cur > 1024 else { return }
    setrlimit(resource, &limit)
}
#endif

/// Just enough HTTP for the status endpoint, on plain sockets (the Mac app uses Network.framework): reads a
/// request (with its body, up to 1 MB), answers it compressed where the reader takes that, and reads the next one
/// on the same connection where the reader keeps it open.
final class LocalServer: @unchecked Sendable {
    static let bodyLimit = 1_048_576
    /// Set on every request to "local" or "remote" by where the connection came from; a client can't set it.
    static let peerHeader = LocalRequest.peerHeader

    private let handler: @Sendable (LocalRequest) async -> LocalResponse
    /// Closes the listening socket and waits for its thread to end. Used from the main actor only.
    private var stopListening: (() -> Void)?

    init(handler: @escaping @Sendable (LocalRequest) async -> LocalResponse) { self.handler = handler }

    func start(port: Int, network: Bool) throws {
        let fd = try SocketListener.open(port: port, network: network)
        let ended = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            while let (client, local, peer) = SocketListener.accept(fd) {
                Task.detached { await self.serve(client, local: local, peer: peer) }
            }
            SocketCalls.closeListener(fd)
            ended.signal()
        }
        thread.name = "tokenmeter.status"
        thread.start()
        stopListening = {
            // Shutting a listening socket down wakes the thread waiting in accept, which then closes it and
            // frees the port. Requests already accepted are answered on their own sockets.
            SocketCalls.wake(fd)
            _ = ended.wait(timeout: .now() + 2)
        }
    }

    /// Stops accepting connections, so the port can be opened again another way.
    func stop() {
        stopListening?()
        stopListening = nil
    }

    /// How long an open connection may stand without a question before it is closed.
    static let idleSeconds = 20.0
    /// How many connections may stand open without a question; past that an answer closes its connection.
    static let idleMost = 64
    /// How many questions one connection is answered before it is closed.
    static let questionsMost = 1000
    private let idle = Locked(0)
    private let idleQueue = DispatchQueue(label: "tokenmeter.status.idle")

    /// Answers the questions of one connection, one after the other. A reader that speaks HTTP/1.1 and doesn't
    /// say close keeps its connection for the next question (before 0.9.4 every answer closed it, so a page that
    /// asks every two seconds opened a connection every two seconds). Between questions the connection waits
    /// with the system (`park`), not on a line of the service's own.
    private func serve(_ client: Int32, local: Bool, peer: String, buffer: Data = Data(), answered: Int = 0) async {
        SocketCalls.timeouts(client, receive: 5, send: 5)
        var buffer = buffer, answered = answered
        var chunk = [UInt8](repeating: 0, count: 65_536)
        let separator = Data("\r\n\r\n".utf8)
        while true {
            var request: LocalRequest?
            var version = "HTTP/1.0"
            while request == nil {
                if let end = buffer.range(of: separator) {
                    let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                    let lines = head.components(separatedBy: "\r\n")
                    var headers: [String: String] = [:]
                    for line in lines.dropFirst() {
                        guard let colon = line.firstIndex(of: ":") else { continue }
                        headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    }
                    headers[Self.peerHeader] = LocalRequest.peer(loopback: local, headers: headers)
                    headers[MeshLogic.peerAddressHeader] = peer
                    let length = Int(headers["content-length"] ?? "") ?? 0
                    guard length >= 0, length <= Self.bodyLimit else { return close(client, after: .text("Too large.\n", code: 413)) }
                    let body = buffer[end.upperBound...]
                    if body.count >= length {
                        let parts = (lines.first ?? "").split(separator: " ")
                        guard parts.count >= 2 else { return close(client, after: .text("Bad request\n", code: 400)) }
                        let target = String(parts[1])
                        let question = target.firstIndex(of: "?")
                        if parts.count >= 3 { version = String(parts[2]) }
                        request = LocalRequest(method: String(parts[0]), path: question.map { String(target[..<$0]) } ?? target,
                                               query: question.map { String(target[target.index(after: $0)...]) } ?? "",
                                               headers: headers, body: Data(body.prefix(length)))
                        // What came after this question is the start of the reader's next one.
                        buffer = Data(body.dropFirst(length))
                        break
                    }
                } else if buffer.count > 65_536 {
                    return SocketCalls.close(client)
                }
                let capacity = chunk.count
                let count = chunk.withUnsafeMutableBytes { SocketCalls.receive(client, $0.baseAddress!, capacity) }
                if count <= 0 { return SocketCalls.close(client) }
                buffer.append(chunk, count: count)
            }
            guard var request else { return SocketCalls.close(client) }
            // HEAD is the GET without its body: the routes answer it as the GET.
            let bodiless = request.method.uppercased() == "HEAD"
            if bodiless {
                request = LocalRequest(method: "GET", path: request.path, query: request.query, headers: request.headers, body: Data())
            }
            let response = AnswerWire.finish(await handler(request), for: request)
            answered += 1
            let open = Self.keepsOpen && answered < Self.questionsMost
                && AnswerWire.staysOpen(version: version, connection: request.headers["connection"])
                && idle.with { $0 } < Self.idleMost
            guard send(client, response, open: open, bodiless: bodiless), open else { return SocketCalls.close(client) }
            // The next question is already here, or the connection waits for it.
            if buffer.isEmpty { return park(client, local: local, peer: peer, answered: answered) }
        }
    }

    #if os(Windows)
    static let keepsOpen = false
    private func park(_ client: Int32, local: Bool, peer: String, answered: Int) { SocketCalls.close(client) }
    #else
    static let keepsOpen = true

    /// Leaves an open connection with the system until its reader asks again (then it is served again) or
    /// `idleSeconds` pass or the reader goes away (then it is closed).
    private func park(_ client: Int32, local: Bool, peer: String, answered: Int) {
        idle.with { $0 += 1 }
        let source = DispatchSource.makeReadSource(fileDescriptor: client, queue: idleQueue)
        // Only touched on `idleQueue`.
        final class Wait: @unchecked Sendable { var settled = false, asked = false }
        let wait = Wait()
        source.setEventHandler {
            guard !wait.settled else { return }
            wait.settled = true
            wait.asked = true
            source.cancel()
        }
        // The socket is let go of here, once the system no longer watches it for this source.
        source.setCancelHandler { [self] in
            idle.with { $0 -= 1 }
            if wait.asked {
                Task.detached { await self.serve(client, local: local, peer: peer, answered: answered) }
            } else {
                SocketCalls.close(client)
            }
        }
        idleQueue.asyncAfter(deadline: .now() + Self.idleSeconds) {
            guard !wait.settled else { return }
            wait.settled = true
            source.cancel()
        }
        source.resume()
    }
    #endif

    private func close(_ client: Int32, after response: LocalResponse) {
        _ = send(client, response, open: false)
        SocketCalls.close(client)
    }

    /// Writes the answer; false when the reader has gone.
    @discardableResult
    private func send(_ client: Int32, _ response: LocalResponse, open: Bool, bodiless: Bool = false) -> Bool {
        var data = Data(response.head(open: open).utf8)
        if !bodiless { data.append(response.body) }
        return data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = SocketCalls.send(client, bytes.baseAddress! + sent, bytes.count - sent)
                if count <= 0 { return false }
                sent += count
            }
            return true
        }
    }
}
#endif
