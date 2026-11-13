import Foundation

/// Kapitsa, the first engine the monitor supports. It watches every `kapitsa serve` on this Mac, however it was
/// started (Terminal, launchd, another app):
///
/// - Each instance's control socket (`$KAPITSA_HOME/run/*.sock`, `GET /status`) gives the live picture: the model,
///   requests in progress and their speed, slots, GPU memory, KV cache and speculative drafts.
/// - Each server's log (`$KAPITSA_HOME/logs/serve-<port>.log`) gives finished requests, hence the totals since it
///   started, the request table and Usage.
/// - A server on the watched port without a control socket (an older Kapitsa) still shows, from its log and
///   `/v1/models`.
@MainActor
final class KapitsaEngine: InferenceEngine {
    let id = "kapitsa"
    let displayName = "Kapitsa"
    private(set) var snapshots: [ServerSnapshot] = []

    private var tails: [Int: LogTail] = [:]
    private var clients: [Int: ClientMatcher] = [:]
    /// Per port: the previous poll's prefilled tokens by request, and draft counters, to turn totals into rates.
    private var prefill: [Int: (at: Date, tokens: [String: Int])] = [:]
    private var drafts: [Int: (cycles: Int, tokens: Int, yield: Double?)] = [:]
    private var legacy: (port: Int, pid: Int32, model: String?, checked: Date)?
    private var polls = 0
    /// Ports on this Mac another engine identified as its own, so they aren't listed as Kapitsa servers.
    var foreignPorts: Set<Int> = []

    /// Ports on this Mac that are certainly Kapitsa's: ones a control socket named, and the watched port while a
    /// kapitsa process listens there. The other engines don't probe these, which matters most while a Kapitsa
    /// server is busy and slow to answer them.
    var ownPorts: Set<Int> {
        var ports = Set(snapshots.filter(\.detailed).map(\.port))
        if let legacy, processPIDs.contains(legacy.pid) { ports.insert(legacy.port) }
        return ports
    }

    func poll() async {
        #if !os(macOS)
        // Kapitsa runs on Apple silicon only. Elsewhere its servers are on Macs, read by `KapitsaRemoteEngine`.
        return
        #else
        polls += 1
        // Kapitsa processes and the files they have open, every few polls.
        if polls % 5 == 1 {
            let found = await Task.detached { KapitsaControl.processes() }.value
            processSockets = found.flatMap { $0.sockets }
            processPIDs = Set(found.map(\.pid))
            processLogs = found.flatMap { $0.logs }
        }
        let homes = Kapitsa.homes, known = processSockets
        let statuses = await Task.detached { () -> [KapitsaStatus] in
            let sockets = (known + KapitsaControl.sockets(in: homes)).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            var seen = Set<Int32>()
            return sockets.compactMap(KapitsaControl.status(socket:)).filter { seen.insert($0.pid).inserted }
        }.value
        var ports = Set(statuses.compactMap(\.port))

        // A server on the watched port that has no control socket: look for one every few polls.
        let watched = Prefs.port
        if ports.contains(watched) || foreignPorts.contains(watched) {
            legacy = nil
        } else if polls % 3 == 1 || legacy != nil {
            let pid = await Task.detached { SystemProcess.listener(watched) }.value
            if pid == 0 {
                legacy = nil
            } else {
                if legacy?.port != watched || legacy?.pid != pid { legacy = (watched, pid, nil, .distantPast) }
                if let current = legacy, Date().timeIntervalSince(current.checked) > 10 {
                    let model = await OpenAICompatible.modelID(port: watched, apiKey: Prefs.apiKey)
                    legacy?.model = model
                    legacy?.checked = Date()
                }
                ports.insert(watched)
            }
        }

        // Finished requests from each server's log; every server's new requests count toward Usage.
        for port in ports {
            let path = processLogs.first { $0.hasSuffix("/serve-\(port).log") } ?? Kapitsa.serveLog(port: port)
            if tails[port]?.path != path { tails[port] = LogTail(path: path) }
        }
        for port in tails.keys where !ports.contains(port) {
            tails[port] = nil; clients[port] = nil; clientNames[port] = nil; prefill[port] = nil; drafts[port] = nil
        }
        for status in statuses {
            guard let port = status.port else { continue }
            for request in status.requests where request.promptTokens > 0 {
                clients[port, default: ClientMatcher()].saw(client: request.client, prompt: request.promptTokens)
            }
        }
        for (port, tail) in tails {
            let finished = await Task.detached { tail.read() }.value
            for request in finished {
                let client = clients[port]?.client(forPrompt: request.prompt) ?? ""
                if !client.isEmpty { clientNames[port, default: [:]][request.id] = client }
                let model = statuses.first { $0.port == port }?.modelID ?? tail.stats.model
                let server = UsageStore.serverKey(host: "localhost", port: port)
                UsageStore.shared.record(prompt: request.prompt, cached: request.cached, output: request.output,
                                         model: model.isEmpty ? "Kapitsa" : model, client: client.isEmpty ? "—" : client,
                                         server: server)
                var row = LoggedRequest(request, server: server, engine: displayName, model: model.isEmpty ? "Kapitsa" : model)
                row.client = client.isEmpty ? nil : client
                RequestLogStore.shared.add(row)
            }
        }

        // CPU and RAM of each server process, every other poll.
        let pids = statuses.map(\.pid) + (legacy.map { [$0.pid] } ?? [])
        if polls % 2 == 1 || pids.contains(where: { processDetails[$0] == nil }) {
            processDetails = await Task.detached { Dictionary(pids.map { ($0, SystemProcess.usage($0)) }, uniquingKeysWith: { a, _ in a }) }.value
        }

        var result = statuses.map { snapshot(from: $0, detail: processDetails[$0.pid]) }
        if let legacy {
            result.append(legacySnapshot(legacy, detail: processDetails[legacy.pid]))
        }
        snapshots = result.sorted { $0.port < $1.port }
        #endif
    }

    private var processDetails: [Int32: String] = [:]
    /// Control sockets and serve logs that running kapitsa processes have open.
    private var processSockets: [String] = []
    /// Every running kapitsa process, so a server without a control socket is known to be Kapitsa's.
    private var processPIDs: Set<Int32> = []
    private var processLogs: [String] = []
    /// Client names matched to finished requests, by port and request number.
    private var clientNames: [Int: [Int: String]] = [:]

    private func snapshot(from status: KapitsaStatus, detail: String?) -> ServerSnapshot {
        let port = status.port ?? 0
        let id = "\(self.id):\(status.instanceID):\(port)"
        var snapshot = ServerSnapshot(id: id, engine: displayName, model: status.modelID ?? status.instanceID,
                                      port: port, status: Self.status(status.state), startedAt: status.startedAt)
        snapshot.detailed = true
        snapshot.version = status.version.isEmpty ? nil : status.version

        // Live: the requests in progress.
        let writing = status.requests.filter { $0.phase == "writing" }
        let reading = status.requests.filter { $0.phase == "prefill" }
        snapshot.generationTPS = writing.reduce(0) { $0 + $1.tokensPerSecond }
        snapshot.activeRequests = writing.count + reading.count
        snapshot.deferredRequests = status.requests.filter { $0.phase == "waiting" }.count
        let now = Date(), before = prefill[port]
        var prompt = 0.0
        if let before, now.timeIntervalSince(before.at) > 0.2 {
            for request in reading {
                let done = request.prefilledTokens - (before.tokens[request.id] ?? 0)
                if done > 0 { prompt += Double(done) / now.timeIntervalSince(before.at) }
            }
        }
        snapshot.promptTPS = prompt
        prefill[port] = (now, Dictionary(status.requests.map { ($0.id, $0.prefilledTokens) }, uniquingKeysWith: max))

        // Engine: slots, memory, KV cache, drafts.
        snapshot.slots = status.slots.isEmpty ? status.slotCount : status.slots.count
        if !status.slots.isEmpty { snapshot.activeRequests = max(snapshot.activeRequests ?? 0, status.slots.filter(\.busy).count) }
        snapshot.memoryUsedGB = status.allocatedBytes.map { $0 / 1_073_741_824 }
        snapshot.memoryBudgetGB = status.budgetBytes.map { $0 / 1_073_741_824 }
        snapshot.contextTokens = status.contextLength
        snapshot.usableContext = status.contextLength
        if let context = status.contextLength, context > 0, let fullest = status.slots.map(\.tokens).max() {
            snapshot.contextUsedFraction = min(1, Double(fullest) / Double(context))
        }
        if let counts = status.drafts {
            var yield = drafts[port]?.yield
            if let previous = drafts[port], counts.cycles > previous.cycles, counts.tokens >= previous.tokens {
                yield = Double(counts.tokens - previous.tokens) / Double(counts.cycles - previous.cycles)
            } else if drafts[port] == nil, counts.cycles > 0 {
                yield = Double(counts.tokens) / Double(counts.cycles)
            }
            drafts[port] = (counts.cycles, counts.tokens, yield)
            snapshot.draftYield = yield
            snapshot.drafter = "draft"
        }

        apply(log: tails[port]?.stats, port: port, to: &snapshot)
        if let context = status.contextLength, let usable = tails[port]?.stats.usableContext { snapshot.usableContext = min(context, usable) }
        snapshot.processDetail = detail.flatMap { $0.isEmpty ? nil : $0 }
        if status.state == "released" { snapshot.warning = "The model was released after an idle spell; the next request loads it again." }
        return snapshot
    }

    private func legacySnapshot(_ legacy: (port: Int, pid: Int32, model: String?, checked: Date), detail: String?) -> ServerSnapshot {
        let id = "\(self.id):port:\(legacy.port)"
        let stats = tails[legacy.port]?.stats
        var snapshot = ServerSnapshot(id: id, engine: displayName,
                                      model: legacy.model ?? (stats?.model.isEmpty == false ? stats!.model : "Server on :\(legacy.port)"),
                                      port: legacy.port, status: .online, startedAt: SystemProcess.startTime(of: legacy.pid))
        snapshot.contextTokens = stats?.context
        snapshot.usableContext = stats?.effectiveContext
        if let last = stats?.requests.last, let usable = stats?.effectiveContext, usable > 0 {
            snapshot.contextUsedFraction = min(1, Double(last.prompt) / Double(usable))
        }
        apply(log: stats, port: legacy.port, to: &snapshot)
        snapshot.processDetail = detail.flatMap { $0.isEmpty ? nil : $0 }
        snapshot.warning = "No control socket answers for this server, so live figures are unavailable; totals come from its log. Kapitsa releases after 0.2.33 open one in their run/ folder."
        return snapshot
    }

    /// Totals and recent requests from the server's log.
    private func apply(log stats: LogStats?, port: Int, to snapshot: inout ServerSnapshot) {
        guard let stats else { return }
        snapshot.requestsServed = stats.finishedRequests
        snapshot.tokensGenerated = stats.outputTokens
        snapshot.promptTokens = stats.promptTokens
        snapshot.cachedTokens = stats.cachedTokens
        snapshot.cacheHitRate = stats.cacheHitRate
        snapshot.averageGenerationTPS = stats.meanSpeed
        let names = clientNames[port] ?? [:]
        snapshot.recentRequests = stats.requests.suffix(8).map { request in
            var request = request
            request.client = names[request.id] ?? "—"
            return request
        }
        if snapshot.memoryUsedGB == nil, let used = Double(stats.allocated.replacingOccurrences(of: " GB", with: "")) {
            snapshot.memoryUsedGB = used
            snapshot.memoryBudgetGB = Double(stats.budget.replacingOccurrences(of: " GB", with: ""))
        }
        if snapshot.draftYield == nil { snapshot.draftYield = stats.requests.last?.draftYield }
        // Time to first token, average reading speed and finish reasons, over the log's latest requests.
        snapshot.extras.fill(from: stats.requests)
        if !stats.drafter.isEmpty { snapshot.drafter = stats.drafter }
    }

    private static func status(_ state: String) -> ServerSnapshot.Status {
        switch state {
        case "ready", "released": return .online
        case "stopping": return .stopping
        default: return .loading  // starting, loading, switching
        }
    }
}
