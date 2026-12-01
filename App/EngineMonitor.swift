import Foundation
#if canImport(IOKit)
import IOKit
#endif

/// Polls every registered engine on a fixed interval, keeps the latest snapshot of every server, and a short
/// history of throughput and GPU load for the charts.
@MainActor
final class EngineMonitor: ObservableObject {
    static let shared = EngineMonitor()

    /// The engines watched. Add another engine's instance here to monitor it.
    let engines: [any InferenceEngine]
    private let kapitsa = KapitsaEngine()
    private let omlx = OMLXEngine()
    /// The engines read over HTTP, in the order they claim ports on this Mac. Several default to port 8000
    /// (oMLX, MTPLX, Splash, vLLM, TensorRT-LLM, and Lemonade before 2026), SGLang 30000, llama.cpp, NInfer, Adamant, Basalt and the Strata app share 8080 with
    /// Kapitsa (`strata serve` uses 8095), LM Studio uses
    /// 1234, Ollama 11434, Lemonade 13305 and the LiteLLM proxy 4000; each identifies its own server by how it answers, and a port one
    /// engine claimed is skipped by the ones after it. Lemonade comes before llama.cpp because it claims the ports
    /// of the `llama-server` processes it runs for its models, and Adamant, Basalt and Strata because they answer
    /// llama.cpp's /props and /slots too. Adamant answers exactly like Basalt and comes first; the two split servers on
    /// this machine by their GPUs (see `AdamantEngine`). TensorRT-LLM comes before vLLM so vLLM never reads its /metrics,
    /// which hands each reader the engine steps since the last read and so would leave TensorRT-LLM's own read empty.
    /// `OpenAIEngine` (any other OpenAI-compatible server) looks for nothing on this machine: it reads only what was added.
    /// Kapitsa, oMLX, MTPLX and Splash run on Apple silicon only: off a Mac they find nothing locally and read the
    /// Macs added as engines. `KapitsaRemoteEngine` reads Kapitsa servers on other machines, and has no local ports.
    private let http: [HTTPEngine] = [MTPLXEngine(), SplashEngine(), TensorRTEngine(), VLLMEngine(), SGLangEngine(), LemonadeEngine(), NinferEngine(), AdamantEngine(), BasaltEngine(), StrataEngine(), LlamaCppEngine(), LMStudioEngine(), OllamaEngine(), LiteLLMEngine(), OpenAIEngine(),
                                      KapitsaRemoteEngine()]

    init() { engines = [kapitsa, omlx] + http }
    /// Seconds between refreshes while a server is up or the window is on screen.
    static let interval: TimeInterval = 2
    /// Seconds between refreshes while nothing is running and nobody is looking: enough to notice a server starting.
    static let idleInterval: TimeInterval = 10
    /// How far back the charts go, in seconds.
    static let historySpan: TimeInterval = 300
    /// How far back the one-a-minute history goes, in seconds: a day.
    static let minutesSpan: TimeInterval = 86_400

    struct Sample: Identifiable, Codable {
        let id: Date
        var time: Date { id }
        /// GPU utilization, 0–100; nil when macOS doesn't report it.
        let gpuPercent: Double?
        /// Memory in use by the GPU, in GB.
        let gpuMemoryGB: Double?
        /// Share of physical memory in use, 0–100.
        let memoryPercent: Double
        /// Generation tokens per second by server id (by card `placeKey` in the one-a-minute history, so a
        /// server keeps its line across restarts).
        let throughput: [String: Double]
        /// New prompt tokens read a second (not from the cache), by the same keys, from the servers' prompt and
        /// cached counters between samples; nil in history saved before the Token river, and a key is missing
        /// for a server that doesn't count prompt tokens.
        var input: [String: Double]? = nil
        /// Prompt tokens taken from the cache a second, likewise.
        var cached: [String: Double]? = nil
    }

    /// What a chart series is called and which card it belongs to.
    struct Series: Equatable, Codable {
        var model: String
        var port: Int
        /// The card's `placeKey`, which its colour is saved under.
        var place: String
        /// The machine the server runs on, by name; nil in history saved before the Token river.
        var machine: String? = nil
    }

    @Published private(set) var servers: [ServerSnapshot] = []
    @Published private(set) var history: [Sample] = []
    @Published private(set) var gpu = GPUStats.Reading()
    /// The last day, one sample a minute (each the average of that minute), kept across launches.
    @Published private(set) var minutes: [Sample] = []
    /// The samples of the minute in progress, with throughput by card `placeKey`.
    private var minute: (start: Date, samples: [Sample])?
    private var unsavedMinutes = 0
    /// What the chip draws now; nil where macOS doesn't say (see `PowerMeter`).
    @Published private(set) var power: PowerMeter.Reading?
    /// This machine's network cards with the bytes a second each carried since the previous sample.
    @Published private(set) var network: [NetworkCard] = []
    /// What an oMLX prefill helper on this machine sends and receives now, per machine it helps.
    @Published private(set) var helperTraffic: [HelperFlow] = []
    /// This machine's connections to the machines Tokenmeter calls, as the kernel counted them (Linux).
    @Published private(set) var peerTraffic: [PeerFlow] = []
    /// The last sample's time and each server's token total then, to count up time, energy and tokens between samples.
    private var tracked: (at: Date, tokens: [String: Int])?
    /// Each server's prompt and cached counters at the last sample, by sample key, for the Token river's read rates.
    private var promptCounters: [String: (at: Date, prompt: Int, cached: Int)] = [:]
    private var tasks: [Task<Void, Never>] = []
    /// The servers seen in the history, by id, so a series keeps its name and colour after its server stops.
    private(set) var series: [String: Series] = [:]
    /// Whether the main window is on screen; set by the Mac app. The Linux service has no window of its own: it is
    /// watched while something that is being looked at keeps asking it (`noteAsked`).
    var isWatched: () -> Bool = { false }
    /// When a reader that someone is looking at last asked for this machine's figures.
    private var lastAsked: Date?
    /// How long one such ask counts for: the app asks every two seconds, another machine every five.
    static let askedFor: TimeInterval = 12
    /// The waits at the idle pace, which end at once when someone starts watching or a server comes up.
    private var idleWaits: [Int: Task<Void, Never>] = [:]
    private var waits = 0

    /// Whether anyone is looking: this machine's window is on screen, or a reader that is being looked at asked
    /// in the last few seconds. The monitor slows down when nobody is and no server is up.
    var watched: Bool {
        isWatched() || (lastAsked.map { Date().timeIntervalSince($0) < Self.askedFor } ?? false)
    }

    /// The gap between refreshes now.
    var currentInterval: TimeInterval {
        servers.contains(where: \.isUp) || watched ? Self.interval : Self.idleInterval
    }

    /// A reader asked for the status report. It counts as someone watching unless the reader says nobody is
    /// (`?watch=0`): the notification area icon, a folded widget, and another machine's Tokenmeter whose own
    /// window is shut. So two idle machines that list each other don't keep each other awake.
    func noteAsked(_ request: LocalRequest) {
        // A change made from a page (an engine added, a setting switched) shows without waiting out the idle pace.
        if request.method.uppercased() != "GET", ["/engines", "/settings", "/machines"].contains(request.path) { hurry() }
        guard request.method.uppercased() == "GET", request.path == "/status", !request.has(query: "watch=0") else { return }
        let before = watched
        lastAsked = Date()
        if !before { hurry() }
    }

    /// Goes up whenever what the monitor shows may have changed: a server came, went or changed, or a sample was
    /// taken. A reader that has seen this number has nothing new to read (`GET /feed`).
    private(set) var revision = 0

    /// A reader that holds a request open while it waits for news is someone watching for as long as it waits.
    func noteWatched() {
        let before = watched
        lastAsked = Date()
        if !before { hurry() }
    }

    /// Ends the waits at the idle pace, so the figures are fresh at once for whoever just started looking.
    func hurry() {
        for wait in idleWaits.values { wait.cancel() }
        idleWaits = [:]
    }

    /// Each engine refreshes on its own, so one that waits on a busy or silent server doesn't hold up the others
    /// or the charts; a sampler collects their latest snapshots.
    func start() {
        guard tasks.isEmpty else { return }
        loadMinutes()
        for engine in engines {
            tasks.append(Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    self.claimPorts(for: engine)
                    let began = Date()
                    await engine.poll()
                    SelfWatch.shared.noteRefresh(engine: engine.displayName, seconds: Date().timeIntervalSince(began))
                    self.collect()
                    await self.pause()
                }
            })
        }
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.sample()
                await self.pause()
            }
        })
        #if os(Linux)
        // At the idle pace the engines ask their ports every ten seconds. The kernel's list of listening ports
        // costs two small reads, so it is looked at every two seconds meanwhile: a port that starts listening
        // puts everything back on the quick pace at once, and a server shows as soon as it answers.
        tasks.append(Task { [weak self] in
            var before: Set<Int>?
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(Self.interval * 1_000_000_000))
                guard let self else { return }
                guard self.currentInterval > Self.interval else { before = nil; continue }
                let listening = await Task.detached { LinuxSystem.listeningPorts() }.value
                if let before, !listening.isSubset(of: before) { self.hurry() }
                before = listening
            }
        })
        #endif
    }

    /// Waits one interval in one sleep. A wait at the idle pace is cut short by `hurry`, so the monitor speeds up
    /// at once when the window opens, a reader starts asking or a server comes up.
    private func pause() async {
        let seconds = currentInterval
        let wait = Task { _ = try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
        waits += 1
        let id = waits
        if seconds > Self.interval { idleWaits[id] = wait }
        await withTaskCancellationHandler { await wait.value } onCancel: { wait.cancel() }
        idleWaits[id] = nil
    }

    /// Tells an engine which ports on this Mac the others hold, before it polls. Several engines share default
    /// ports; each identifies its own server by how it answers, and skips ports claimed by Kapitsa (which can
    /// take seconds to answer anything while generating) and by the engines ahead of it.
    private func claimPorts(for engine: any InferenceEngine) {
        if engine === kapitsa {
            // Kapitsa doesn't list another engine's server on its watched port.
            kapitsa.foreignPorts = http.reduce(omlx.localPorts) { $0.union($1.localPorts) }.subtracting(kapitsa.ownPorts)
        } else if let index = http.firstIndex(where: { $0 === engine }) {
            http[index].foreignPorts = http[..<index].reduce(kapitsa.ownPorts.union(omlx.localPorts)) { $0.union($1.localPorts) }
        }
    }

    /// The engines' latest snapshots, published when they changed.
    private func collect() {
        var latest = engines.flatMap(\.snapshots)
        // Each server's reaction time, from the calls its engine made to it (to the millisecond, so a card
        // doesn't redraw for less).
        for index in latest.indices {
            latest[index].extras.reactionMs = NetworkTimings.shared.reactionMs(host: latest[index].host, port: latest[index].port)
                .map { $0.rounded() }
        }
        guard latest != servers else { return }
        let wasUp = servers.contains(where: \.isUp)
        servers = latest
        revision += 1
        // The first server to come up puts every engine and the sampler back on the quick pace.
        if !wasUp, latest.contains(where: \.isUp) { hurry() }
    }

    private func sample() async {
        collect()
        gpu = await Task.detached { GPUStats.read() }.value
        power = await Task.detached { PowerMeter.shared.read() }.value
        network = await Task.detached { NetworkCards.shared.read() }.value
        helperTraffic = await Task.detached { HelperTraffic.shared.read() }.value
        let peers = NetworkTimings.shared.links().map(\.host)
        let flows = await Task.detached { PeerTraffic.shared.read(hosts: peers) }.value
        if flows != peerTraffic { peerTraffic = flows }
        await MachineMonitor.shared.sample(power: power, gpu: gpu, servers: servers)
        GizmoStore.shared.checkDiagnosis()
        GizmoStore.shared.checkInsights()
        // The Machine Room's own history: the facilities as they are now, recorded when they changed. Here
        // rather than in the page, so the queue, the busy desks and the models loaded are kept while it is shut.
        CampusStore.shared.sample()
        let now = Date()
        track(now)
        SelfWatch.shared.tick(busy: currentInterval <= Self.interval, at: now)
        let memory = max(0, min(100, (SystemMemory.totalGB - SystemMemory.availableGB()) / SystemMemory.totalGB * 100))
        // Other machines' servers that have a card here are charted too, under the card's key ("address/id"),
        // so the throughput chart and its totals match the cards.
        let remote = FleetStore.shared.remoteCards.filter { $0.server.status == "online" }
        var throughput = Dictionary(servers.filter(\.isUp).map { ($0.id, $0.generationTPS ?? 0) }, uniquingKeysWith: max)
        for card in remote { throughput[card.id] = card.server.generationTPS ?? 0 }
        // Tokens read a second, new and cached, from each server's counters since the last sample.
        var counters: [String: (prompt: Int?, cached: Int?)] = [:]
        for server in servers where server.isUp { counters[server.id] = (server.promptTokens, server.cachedTokens) }
        for card in remote { counters[card.id] = (card.server.promptTokens, card.server.cachedTokens) }
        let (input, cached) = readRates(counters, at: now)
        history.append(Sample(id: now, gpuPercent: gpu.utilization, gpuMemoryGB: gpu.memoryInUseGB,
                              memoryPercent: memory, throughput: throughput, input: input, cached: cached))
        if let first = history.firstIndex(where: { now.timeIntervalSince($0.time) <= Self.historySpan }), first > 0 {
            history.removeFirst(first)
        }
        for server in servers {
            let entry = Series(model: server.model, port: server.port, place: server.placeKey, machine: StatusReport.machineName)
            series[server.id] = entry
            series[server.placeKey] = entry
        }
        for card in remote {
            series[card.id] = Series(model: card.server.model, port: card.server.port, place: card.id, machine: card.machineName)
        }
        var placed = Dictionary(servers.filter(\.isUp).map { ($0.placeKey, $0.generationTPS ?? 0) }, uniquingKeysWith: +)
        for card in remote { placed[card.id] = card.server.generationTPS ?? 0 }
        // The read rates under the card places too, added up where two servers share one.
        var placedInput: [String: Double] = [:], placedCached: [String: Double] = [:]
        let places = Dictionary(servers.map { ($0.id, $0.placeKey) }, uniquingKeysWith: { first, _ in first })
        for (key, value) in input { placedInput[places[key] ?? key, default: 0] += value }
        for (key, value) in cached { placedCached[places[key] ?? key, default: 0] += value }
        addToMinute(Sample(id: now, gpuPercent: gpu.utilization, gpuMemoryGB: gpu.memoryInUseGB, memoryPercent: memory,
                           throughput: placed, input: placedInput, cached: placedCached))
        // Forget servers that have left the charts.
        let charted = Set(history.flatMap { $0.throughput.keys }).union(minutes.flatMap { $0.throughput.keys })
            .union(servers.map(\.id)).union(servers.map(\.placeKey)).union(remote.map(\.id))
        series = series.filter { charted.contains($0.key) }
        revision += 1
    }

    /// Tokens read a second since the last sample, new and cached, by key, from prompt counters (prompt includes
    /// cached). A server seen for the first time, or whose counters went down (it restarted), has no rate yet.
    private func readRates(_ counters: [String: (prompt: Int?, cached: Int?)], at now: Date) -> ([String: Double], [String: Double]) {
        var input: [String: Double] = [:], cached: [String: Double] = [:]
        var kept: [String: (at: Date, prompt: Int, cached: Int)] = [:]
        for (key, counter) in counters {
            guard let prompt = counter.prompt else { continue }
            let reused = counter.cached ?? 0
            kept[key] = (now, prompt, reused)
            guard let last = promptCounters[key] else { continue }
            let seconds = now.timeIntervalSince(last.at)
            guard seconds > 0.2, prompt >= last.prompt, reused >= last.cached else { continue }
            let fresh = Double((prompt - reused) - (last.prompt - last.cached))
            input[key] = max(0, fresh) / seconds
            if counter.cached != nil { cached[key] = Double(reused - last.cached) / seconds }
        }
        promptCounters = kept
        return (input, cached)
    }

    // MARK: The last day, a sample a minute

    private struct Saved: Codable {
        var minutes: [Sample]
        var series: [String: Series]
    }

    private static var minutesURL: URL { AppPaths.support.appendingPathComponent("history.json") }
    private static let writer = DispatchQueue(label: "tokenmeter.history.save", qos: .utility)

    /// Adds a sample to the minute in progress; when a new minute starts, the finished one joins the history
    /// as one averaged sample.
    private func addToMinute(_ sample: Sample) {
        let start = Date(timeIntervalSince1970: (sample.time.timeIntervalSince1970 / 60).rounded(.down) * 60)
        if let current = minute, current.start != start {
            minutes.append(Self.average(current.samples, at: current.start))
            if let first = minutes.firstIndex(where: { sample.time.timeIntervalSince($0.time) <= Self.minutesSpan }), first > 0 {
                minutes.removeFirst(first)
            }
            minute = nil
            // On disk every five minutes, and when the app quits.
            unsavedMinutes += 1
            if unsavedMinutes >= 5 { saveMinutes(wait: false) }
        }
        minute = (start, (minute?.samples ?? []) + [sample])
    }

    /// One sample standing for several: the mean of each figure. A server absent from part of the minute
    /// counts as zero for that part.
    static func average(_ samples: [Sample], at time: Date) -> Sample {
        let count = Double(max(1, samples.count))
        let gpu = samples.compactMap(\.gpuPercent), gpuMemory = samples.compactMap(\.gpuMemoryGB)
        var throughput: [String: Double] = [:], input: [String: Double] = [:], cached: [String: Double] = [:]
        for sample in samples {
            for (key, value) in sample.throughput { throughput[key, default: 0] += value / count }
            for (key, value) in sample.input ?? [:] { input[key, default: 0] += value / count }
            for (key, value) in sample.cached ?? [:] { cached[key, default: 0] += value / count }
        }
        let counted = samples.contains { $0.input != nil || $0.cached != nil }
        return Sample(id: time, gpuPercent: gpu.isEmpty ? nil : gpu.reduce(0, +) / Double(gpu.count),
                      gpuMemoryGB: gpuMemory.isEmpty ? nil : gpuMemory.reduce(0, +) / Double(gpuMemory.count),
                      memoryPercent: samples.map(\.memoryPercent).reduce(0, +) / count, throughput: throughput,
                      input: counted ? input : nil, cached: counted ? cached : nil)
    }

    private func loadMinutes() {
        guard let data = try? Data(contentsOf: Self.minutesURL),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        let now = Date()
        minutes = saved.minutes.filter { now.timeIntervalSince($0.time) <= Self.minutesSpan && $0.time <= now }
        let kept = Set(minutes.flatMap { $0.throughput.keys })
        for (key, entry) in saved.series where kept.contains(key) { series[key] = entry }
    }

    /// Writes the one-a-minute history. With `wait`, returns once it is on disk (when the app quits).
    func saveMinutes(wait: Bool) {
        // The app showing the background service's figures leaves its files to the service.
        guard !ServiceLink.isClient else { return }
        unsavedMinutes = 0
        let kept = Set(minutes.flatMap { $0.throughput.keys })
        guard let data = try? JSONEncoder().encode(Saved(minutes: minutes, series: series.filter { kept.contains($0.key) })) else { return }
        let url = Self.minutesURL
        let write: @Sendable () -> Void = { _ = try? data.write(to: url, options: .atomic) }
        if wait { Self.writer.sync(execute: write) } else { Self.writer.async(execute: write) }
    }

    /// Adds the stretch since the last sample to each online server's record: its time up, whether it was
    /// serving a request, its share of the energy the chip drew meanwhile, and the tokens it wrote.
    private func track(_ now: Date) {
        let up = servers.filter(\.isUp)
        defer {
            tracked = (now, Dictionary(up.compactMap { server in server.tokensGenerated.map { (server.id, $0) } },
                                       uniquingKeysWith: max))
        }
        // A long gap is the Mac asleep, not a server at work.
        guard let tracked, now.timeIntervalSince(tracked.at) > 0, now.timeIntervalSince(tracked.at) < 60 else { return }
        let seconds = now.timeIntervalSince(tracked.at)
        let busy = Set(up.filter { ($0.activeRequests ?? 0) > 0 || ($0.generationTPS ?? 0) > 0.5 || ($0.promptTPS ?? 0) > 0.5 }.map(\.id))
        let share = (power?.joules ?? 0) / 3600 / Double(max(1, busy.count))
        for server in up {
            var tokens = 0
            if let total = server.tokensGenerated, let before = tracked.tokens[server.id], total > before { tokens = total - before }
            ActivityStore.shared.note(server, seconds: seconds, busy: busy.contains(server.id),
                                      wattHours: busy.contains(server.id) ? share : 0, tokens: tokens, at: now)
        }
    }

    // MARK: Totals for the summary bar

    var online: Int { servers.filter(\.isUp).count }
    var totalThroughput: Double { servers.compactMap(\.generationTPS).reduce(0, +) }
    var tokensGenerated: Int { servers.compactMap(\.tokensGenerated).reduce(0, +) }
    var promptTokens: Int { servers.compactMap(\.promptTokens).reduce(0, +) }
    var activeRequests: Int { servers.compactMap(\.activeRequests).reduce(0, +) }
    var deferredRequests: Int { servers.compactMap(\.deferredRequests).reduce(0, +) }
    /// Slots busy and slots known, over servers that state a slot count.
    var slots: (busy: Int, total: Int) {
        var busy = 0, total = 0
        for server in servers where server.isUp {
            guard let slots = server.slots else { continue }
            busy += min(slots, server.activeRequests ?? 0)
            total += slots
        }
        return (busy, total)
    }
}

/// The Monitor's summary bar: totals over this machine's servers and the other machines' servers that have a
/// card here, or over the one server picked. The status report keeps to this machine's own servers, so a
/// machine reading it doesn't count another's twice.
struct MonitorTotals {
    struct Figures: Equatable {
        var online = false
        var throughput: Double?
        var tokensGenerated: Int?
        var promptTokens: Int?
        var activeRequests: Int?
        var deferredRequests: Int?
        var slots: Int?
        /// Totals this server has nothing to add to (a queue on an engine that never queues): its missing value
        /// there is no reason to call the total unknown.
        var nothingToAdd: Set<String> = []
        /// Totals this server's engine can never report (LM Studio's and Ollama's token counts).
        var cannotReport: Set<String> = []
        /// "qwen3 (LM Studio)", to name it where a total leaves it out.
        var name = ""
    }

    var servers = 0
    var online = 0
    var throughput = 0.0
    var tokensGenerated = 0
    var promptTokens = 0
    var activeRequests = 0
    var deferredRequests = 0
    var slots: (busy: Int, total: Int) = (0, 0)
    /// The totals that aren't known, by name ("throughput", "tokensGenerated", "promptTokens", "activeRequests",
    /// "deferredRequests"): no online server reported its part. The summary bar shows a dash for these, never a
    /// zero. With no server online, every one of them is unknown.
    var unknown: Set<String> = []
    /// For each total, the online servers that didn't report their part and so are left out of the sum, by name.
    /// One server that keeps no such count (LM Studio, Ollama) doesn't make the whole total a dash.
    var leftOut: [String: [String]] = [:]
    /// For each total, how many online servers reported their part.
    var reported: [String: Int] = [:]
    /// The totals whose left-out servers can never report it (rather than not answering this time).
    var neverReported: Set<String> = []

    /// A total, or nil when it isn't known.
    func known<Value>(_ name: String, _ value: Value) -> Value? { unknown.contains(name) ? nil : value }

    init(_ figures: [Figures]) {
        servers = figures.count
        let up = figures.filter(\.online)
        let names = ["throughput", "tokensGenerated", "promptTokens", "activeRequests", "deferredRequests"]
        var never = Set(names)
        for server in up {
            func check(_ name: String, _ value: Any?) {
                if value != nil { reported[name, default: 0] += 1; return }
                guard !server.nothingToAdd.contains(name) else { return }
                leftOut[name, default: []].append(server.name.isEmpty ? "a server" : server.name)
                if !server.cannotReport.contains(name) { never.remove(name) }
            }
            check("throughput", server.throughput)
            check("tokensGenerated", server.tokensGenerated)
            check("promptTokens", server.promptTokens)
            check("activeRequests", server.activeRequests)
            check("deferredRequests", server.deferredRequests)
        }
        unknown = up.isEmpty ? Set(names) : Set(names.filter { (reported[$0] ?? 0) == 0 && !(leftOut[$0] ?? []).isEmpty })
        neverReported = never
        for server in figures {
            if server.online { online += 1 }
            throughput += server.throughput ?? 0
            tokensGenerated += server.tokensGenerated ?? 0
            promptTokens += server.promptTokens ?? 0
            activeRequests += server.activeRequests ?? 0
            deferredRequests += server.deferredRequests ?? 0
            if server.online, let count = server.slots {
                slots.busy += min(count, server.activeRequests ?? 0)
                slots.total += count
            }
        }
    }
}

extension MonitorTotals {
    /// How a total is known, for the summary bar's mark or dash (see `Confidence.total`).
    func figure(_ name: String) -> Provenance {
        Confidence.total(online: online, reported: reported[name] ?? 0, leftOut: leftOut[name] ?? [],
                         neverReported: neverReported.contains(name))
    }
}

extension MonitorTotals.Figures {
    /// A server up with no model loaded counts as idle: it has nothing to add, so it neither makes a total
    /// unknown nor counts as online.
    init(_ server: ServerSnapshot) {
        self.init(online: server.isUp && server.hasModel, throughput: server.generationTPS, tokensGenerated: server.tokensGenerated,
                  promptTokens: server.promptTokens, activeRequests: server.activeRequests,
                  deferredRequests: server.deferredRequests, slots: server.slots,
                  nothingToAdd: Self.nothingToAdd(Confidence.figures(of: server)),
                  cannotReport: Self.cannotReport(Confidence.figures(of: server)), name: "\(server.model) (\(server.engine))")
    }

    init(_ server: StatusReport.Server) {
        self.init(online: server.isServing, throughput: server.generationTPS, tokensGenerated: server.tokensGenerated,
                  promptTokens: server.promptTokens, activeRequests: server.activeRequests,
                  deferredRequests: server.deferredRequests, slots: server.slots,
                  nothingToAdd: Self.nothingToAdd(server.figures ?? [:]),
                  cannotReport: Self.cannotReport(server.figures ?? [:]), name: "\(server.model) (\(server.engine))")
    }

    private static let names = ["generationTPS": "throughput", "tokensGenerated": "tokensGenerated", "promptTokens": "promptTokens",
                                "activeRequests": "activeRequests", "deferredRequests": "deferredRequests"]

    /// The totals' names whose figure the grades call not applicable.
    private static func nothingToAdd(_ figures: [String: Provenance]) -> Set<String> {
        Set(figures.compactMap { key, figure in figure.availability == .notApplicable ? names[key] : nil })
    }

    /// The totals' names whose figure the engine can never report.
    private static func cannotReport(_ figures: [String: Provenance]) -> Set<String> {
        Set(figures.compactMap { key, figure in figure.availability == .notSupported ? names[key] : nil })
    }
}

/// GPU figures macOS publishes in the I/O Registry, the same ones Activity Monitor's GPU History reads.
/// No elevated rights needed. Power draw comes from `PowerMeter`.
enum GPUStats {
    struct Reading: Equatable, Sendable, Codable {
        var utilization: Double?
        var memoryInUseGB: Double?
        var name: String?
        /// What only a separate graphics card reports (Linux): its own memory, temperature in °C, clock in MHz
        /// and fan speed 0 to 100.
        var memoryTotalGB: Double?
        var temperature: Double?
        var mhz: Double?
        var fanPercent: Double?
        /// How many cores the GPU has: Apple's GPU cores, NVIDIA's streaming multiprocessors (`coreKind` "SM"),
        /// AMD's compute units ("CU"); added up over the cards. Nothing reports each core's own load.
        var cores: Int?
        var coreKind: String?
        /// Each card on its own (Linux), for a machine with several; empty where only the total is known.
        var cards: [MachineStats.GPUCard] = []
    }

    #if os(macOS)
    static func read() -> Reading {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else {
            return Reading()
        }
        defer { IOObjectRelease(iterator) }
        var reading = Reading()
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            defer { IOObjectRelease(entry); entry = IOIteratorNext(iterator) }
            var properties: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(entry, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dictionary = properties?.takeRetainedValue() as? [String: Any],
                  let performance = dictionary["PerformanceStatistics"] as? [String: Any] else { continue }
            if let value = (performance["Device Utilization %"] as? NSNumber)?.doubleValue {
                reading.utilization = max(reading.utilization ?? 0, value)
            }
            if let bytes = (performance["In use system memory"] as? NSNumber)?.doubleValue {
                reading.memoryInUseGB = (reading.memoryInUseGB ?? 0) + bytes / 1_073_741_824
            }
            if reading.name == nil { reading.name = dictionary["model"] as? String }
        }
        reading.cores = coreCount
        return reading
    }

    /// How many GPU cores the chip has, found once: `gpu-core-count` on the accelerator or anywhere above or below it
    /// in the registry (where it sits differs between chips), else what System Information says.
    private static let coreCount: Int? = {
        var iterator: io_iterator_t = 0
        if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS {
            defer { IOObjectRelease(iterator) }
            var entry = IOIteratorNext(iterator)
            while entry != 0 {
                defer { IOObjectRelease(entry); entry = IOIteratorNext(iterator) }
                let options = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
                for found in [IORegistryEntryCreateCFProperty(entry, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
                              IORegistryEntrySearchCFProperty(entry, kIOServicePlane, "gpu-core-count" as CFString, kCFAllocatorDefault, options),
                              IORegistryEntrySearchCFProperty(entry, kIOServicePlane, "gpu-core-count" as CFString, kCFAllocatorDefault,
                                                              IOOptionBits(kIORegistryIterateRecursively))] {
                    if let cores = (found as? NSNumber)?.intValue, cores > 0 { return cores }
                }
            }
        }
        // System Information: "sppci_cores": "10" on the graphics entry.
        guard let result = try? Kapitsa.runSync("/usr/sbin/system_profiler", ["-json", "SPDisplaysDataType"], timeout: 15), result.code == 0,
              let json = try? JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [String: Any],
              let displays = json["SPDisplaysDataType"] as? [[String: Any]] else { return nil }
        for display in displays {
            if let text = display["sppci_cores"] as? String, let cores = Int(text.filter(\.isNumber)), cores > 0 { return cores }
            if let cores = (display["sppci_cores"] as? NSNumber)?.intValue, cores > 0 { return cores }
        }
        return nil
    }()

    /// "Apple M3 Ultra", from the CPU brand string.
    static var chipName: String {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return "This Mac" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0) == 0 else { return "This Mac" }
        return String(cString: buffer)
    }
    #else
    /// On Linux: NVIDIA from its library or `nvidia-smi`, else AMD and other drivers from sysfs, integrated graphics
    /// left out next to a discrete card (`LinuxSystem.gpu`).
    static func read() -> Reading {
        let gpu = LinuxSystem.gpu()
        return Reading(utilization: gpu.utilization, memoryInUseGB: gpu.memoryInUseGB, name: gpu.name,
                       memoryTotalGB: gpu.memoryTotalGB, temperature: gpu.temperature, mhz: gpu.mhz, fanPercent: gpu.fanPercent,
                       cores: gpu.cores, coreKind: gpu.coreKind, cards: gpu.cards)
    }

    /// The processor's name, and the graphics card's once one has been read.
    static var chipName: String { LinuxSystem.cpuName }
    #endif
}

// MARK: Shown from the background service

extension EngineMonitor: MirroredStore {
    struct Mirror: Codable {
        var servers: [ServerSnapshot]
        var history: [Sample]
        var gpu: GPUStats.Reading
        /// The one-a-minute history: all of it, or the minutes after `since`.
        var minutes: [Sample]
        var whole: Bool
        var power: PowerMeter.Reading?
        var network: [NetworkCard]
        var helperTraffic: [HelperFlow]
        var peerTraffic: [PeerFlow]? = nil
        var series: [String: Series]
    }

    func mirror(since: Double?) -> Mirror {
        Mirror(servers: servers, history: history, gpu: gpu,
               minutes: since.map { since in minutes.filter { $0.time.timeIntervalSince1970 >= since } } ?? minutes,
               whole: since == nil, power: power, network: network, helperTraffic: helperTraffic, peerTraffic: peerTraffic, series: series)
    }

    func adopt(_ mirror: Mirror) -> Double? {
        if servers != mirror.servers { servers = mirror.servers }
        history = mirror.history
        if gpu != mirror.gpu { gpu = mirror.gpu }
        if mirror.whole {
            minutes = mirror.minutes
        } else if !mirror.minutes.isEmpty {
            let now = Date()
            minutes = (minutes.filter { $0.time < mirror.minutes[0].time } + mirror.minutes)
                .filter { now.timeIntervalSince($0.time) <= Self.minutesSpan }
        }
        if power != mirror.power { power = mirror.power }
        if network != mirror.network { network = mirror.network }
        if helperTraffic != mirror.helperTraffic { helperTraffic = mirror.helperTraffic }
        if peerTraffic != (mirror.peerTraffic ?? []) { peerTraffic = mirror.peerTraffic ?? [] }
        series = mirror.series
        revision += 1
        return minutes.last?.time.timeIntervalSince1970
    }
}
