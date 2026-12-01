#if canImport(Combine)
import Combine
#endif
import Foundation

/// One finished request, kept so speeds can be compared over days: when it ended, which server and model
/// served it, how many tokens it read and wrote, and how long each part took where the engine says.
///
/// Engines that report totals rather than single requests (oMLX, Splash, vLLM, llama.cpp) get one row for the
/// requests that finished between two polls, with `requests` above 1 and the times added up.
/// The short keys keep the file small: it holds one line per request.
struct LoggedRequest: Codable, Equatable {
    /// When it finished, in seconds since 1970.
    var time: Double
    /// The server, as `UsageStore.serverKey` names it.
    var server: String
    var engine: String
    var model: String
    var client: String?
    /// How many requests the row covers.
    var requests: Int
    /// Prompt tokens, cached ones included; the cached ones; and the tokens written.
    var prompt: Int
    var cached: Int
    var output: Int
    /// Milliseconds spent reading the prompt and writing the reply, over all the row's requests.
    var prefillMs: Double?
    var decodeMs: Double?
    /// Milliseconds to the first token, per request, when the engine measures it apart from the prompt time.
    var firstTokenMs: Double?
    /// Writing speed as the engine states it, in tokens per second.
    var tokensPerSecond: Double?
    var finish: String?
    /// Share of drafted tokens accepted (speculative decoding), and tool calls made, where the engine says.
    var acceptance: Double?
    var toolCalls: Int?
    /// True when the engine listed this request with its own figures (rather than totals between readings).
    var perRequest: Bool?
    /// Milliseconds from arrival to the last token, waiting in the queue, and loading the model, where the
    /// engine says.
    var totalMs: Double?
    var queueMs: Double?
    var loadMs: Double?
    /// The conversation the request belongs to: the engine's cache session, or the agent's session.
    var session: String?
    /// Who timed the request from outside the engine ("proxy" or an agent's name), and what they measured:
    /// the wait for the first token and the whole request, in milliseconds.
    var outsideBy: String?
    var outsideFirstTokenMs: Double?
    var outsideTotalMs: Double?
    /// The answer's heartbeat as the Engine Proxy saw it pass: first content, quiet stretches, how it ended.
    var stream: StreamBeat?
    /// Of the output, the tokens spent thinking, and prompt tokens written into the cache, where the answer says.
    var reasoning: Int?
    var cacheWritten: Int?
    /// The key that paid for it (a LiteLLM key's alias, "key " and the end of LiteLLM's hash of it, or "key " and
    /// the Engine Proxy's fingerprint of it), and the dollars the engine says it cost (LiteLLM's spend).
    var key: String?
    var spent: Double?

    enum CodingKeys: String, CodingKey {
        case time = "t", server = "s", engine = "e", model = "m", client = "c", requests = "n", prompt = "p",
             cached = "k", output = "o", prefillMs = "pf", decodeMs = "dc", firstTokenMs = "ft",
             tokensPerSecond = "tps", finish = "f", acceptance = "a", toolCalls = "tc", perRequest = "pr", totalMs = "tt",
             queueMs = "q", loadMs = "ld", session = "ss", outsideBy = "ob", outsideFirstTokenMs = "oft", outsideTotalMs = "ot", stream = "sb",
             reasoning = "rs", cacheWritten = "cw", key = "ky", spent = "sp"
    }

    /// A row for requests an engine reported as totals.
    init(server: String, engine: String, model: String, requests: Int, prompt: Int, cached: Int, output: Int,
         at date: Date = Date()) {
        time = date.timeIntervalSince1970
        self.server = server
        self.engine = engine
        self.model = model
        self.requests = max(1, requests)
        self.prompt = max(0, prompt)
        self.cached = min(max(0, cached), max(0, prompt))
        self.output = max(0, output)
    }

    /// A row for one request an engine listed with its own timings.
    init(_ request: RequestStat, server: String, engine: String, model: String) {
        self.init(server: server, engine: engine, model: model, requests: 1, prompt: request.prompt,
                  cached: request.cached, output: request.output, at: request.time)
        client = request.client.isEmpty || request.client == "—" ? nil : request.client
        prefillMs = request.prefillMs.flatMap { $0 > 0 ? $0 : nil }
        decodeMs = request.decodeMs > 0 ? request.decodeMs : nil
        tokensPerSecond = request.tokensPerSecond > 0 ? request.tokensPerSecond : nil
        finish = request.finish.isEmpty ? nil : request.finish
        firstTokenMs = request.firstTokenMs.flatMap { $0 > 0 ? $0 : nil }
        acceptance = request.acceptance
        toolCalls = request.toolCalls
        perRequest = true
        totalMs = request.totalMs.flatMap { $0 > 0 ? $0 : nil }
        queueMs = request.queueMs.flatMap { $0 > 0 ? $0 : nil }
        session = request.session
        key = request.key
        spent = request.spent
    }

    var date: Date { Date(timeIntervalSince1970: time) }

    /// Tokens written per second: the engine's figure, else the reply over the time spent writing it.
    var writeSpeed: Double? {
        // A request the client gave up on, or that failed, wrote only part of its answer: not a speed.
        if stream?.countsForSpeed == false { return nil }
        if let tokensPerSecond, tokensPerSecond > 0 { return tokensPerSecond }
        guard let decodeMs, decodeMs > 0, output > 0 else { return nil }
        return Double(output) * 1000 / decodeMs
    }

    /// Prompt tokens read per second, leaving out the ones the cache already held.
    var readSpeed: Double? {
        guard stream?.countsForSpeed != false, let prefillMs, prefillMs > 0, prompt > cached else { return nil }
        return Double(prompt - cached) * 1000 / prefillMs
    }

    /// Seconds to the first token of one request: measured by the engine, else by the proxy or an agent, else
    /// the time spent reading the prompt.
    var firstToken: Double? {
        if let firstTokenMs, firstTokenMs > 0 { return firstTokenMs / 1000 }
        if let outsideFirstTokenMs, outsideFirstTokenMs > 0 { return outsideFirstTokenMs / 1000 }
        guard let prefillMs, prefillMs > 0 else { return nil }
        return prefillMs / 1000 / Double(max(1, requests))
    }
}

/// Every finished request Tokenmeter has seen, for the Performance page, kept for `keepDays` days.
///
/// The service keeps them in the database (`RequestTable`) and holds only the last `windowDays` in memory, which
/// is what its every-few-seconds work reads (the Doctor, the targets, the Machine Room). A page that looks further
/// back asks for the stretch it shows (`rows(since:)`), which is read from the database then and let go again.
/// The app showing the service's figures holds them all, read from the database once when it opens, and takes
/// what is new from the service.
@MainActor
final class RequestLogStore: ObservableObject {
    static let shared = RequestLogStore()
    /// 90 unless changed on Settings' Storage card (`HistoryLength`).
    nonisolated static var keepDays: Int { HistoryLength.requests.days }
    /// Rows kept at most; the oldest go first.
    nonisolated static let limit = 150_000
    /// How far back the service holds rows in memory.
    nonisolated static let windowDays = 15.0

    /// The rows in memory, oldest first: in the service the last `windowDays` (see `rows(since:)` for more), in
    /// the app every row.
    @Published private(set) var rows: [LoggedRequest] = []
    /// Rows that finished before this are in the database only. 0 where every row is in memory.
    private(set) var windowStart = 0.0
    /// False until the saved rows are in (the app's Performance page says "Reading history" meanwhile).
    @Published private(set) var loaded = false
    private var unsaved: [LoggedRequest] = []
    private var pendingSave: Task<Void, Never>?
    private var prunedAt = Date()

    private nonisolated static var url: URL { AppPaths.support.appendingPathComponent("requests.jsonl") }
    /// The app's one read of the saved rows happens here, off the main thread.
    private static let reader = DispatchQueue(label: "tokenmeter.requests.read", qos: .utility)

    private init() {
        if ServiceLink.isClient {
            // The app: every saved row, read once. Rows the service sent meanwhile (see `adopt`) stand for the same
            // stretch, so the saved copy of it goes.
            Self.reader.async {
                let saved = Self.savedForApp()
                Task { @MainActor in
                    let store = RequestLogStore.shared
                    let first = store.rows.first?.time ?? .infinity
                    store.rows = saved.filter { $0.time < first } + store.rows
                    store.loaded = true
                }
            }
            return
        }
        guard let database = Database.shared else {
            // No database (it couldn't be opened): what is counted from now on is held in memory only.
            loaded = true
            return
        }
        // The service: the old file is taken into the database first, if it is still there, then the window is read.
        HistoryMove.begin()
        let start = Date().timeIntervalSince1970 - min(Self.windowDays, Double(Self.keepDays)) * 86_400
        windowStart = start
        database.afterWrites {
            Self.prune(database)
            let saved = database.read { RequestTable.table.rows($0, "WHERE t >= ? ORDER BY t, id") { $0.bind(1, start) } }
            Task { @MainActor in
                let store = RequestLogStore.shared
                // Requests that finished while the saved ones were read are already here, and not saved yet.
                store.rows = saved + store.rows
                store.loaded = true
            }
        }
    }

    /// What the app reads when it opens: the database's rows, once the service has finished moving the old file
    /// into it (a first start after the update); the old file itself where there is no database (an older service).
    private nonisolated static func savedForApp() -> [LoggedRequest] {
        let earliest = Date().timeIntervalSince1970 - Double(keepDays) * 86_400
        for _ in 0..<60 {
            if let database = try? Database.start(readOnly: true) {
                if HistoryMove.waiting("requests.jsonl", in: database) {
                    Thread.sleep(forTimeInterval: 2)
                    continue
                }
                return database.read { RequestTable.table.rows($0, "WHERE t >= ? ORDER BY t, id") { $0.bind(1, earliest) } }
            }
            guard !FileManager.default.fileExists(atPath: url.path) else { break }
            Thread.sleep(forTimeInterval: 2)
        }
        return decode((try? Data(contentsOf: url)) ?? Data()).rows
    }

    /// The rows of a `requests.jsonl`, oldest first, without the ones past `keepDays`, and how many lines it had.
    nonisolated static func decode(_ data: Data, now: Date = Date()) -> (rows: [LoggedRequest], lines: Int) {
        let earliest = now.timeIntervalSince1970 - Double(keepDays) * 86_400
        let decoder = JSONDecoder()
        var rows: [LoggedRequest] = []
        var lines = 0
        for line in data.split(separator: UInt8(ascii: "\n")) {
            lines += 1
            guard let row = try? decoder.decode(LoggedRequest.self, from: Data(line)), row.time >= earliest else { continue }
            rows.append(row)
        }
        if rows.count > limit { rows.removeFirst(rows.count - limit) }
        return (rows, lines)
    }

    /// Drops what is past `keepDays` or over `limit` from the database.
    private nonisolated static func prune(_ database: Database) {
        let earliest = Date().timeIntervalSince1970 - Double(keepDays) * 86_400
        database.writeNow { connection in
            try? connection.run("DELETE FROM requests WHERE t < ?") { $0.bind(1, earliest) }
            let over = Int(connection.number("SELECT COUNT(*) FROM requests")) - limit
            if over > 0 {
                try? connection.run("DELETE FROM requests WHERE id IN (SELECT id FROM requests ORDER BY t, id LIMIT ?)") { $0.bind(1, over) }
            }
        }
    }

    // MARK: Further back than memory

    /// What a reader on another line needs to find any stretch: the rows in memory as they are now, and where
    /// the database's begin.
    struct Reach: @unchecked Sendable {
        var window: [LoggedRequest]
        var windowStart: Double
        /// Rows from before the window, read ahead on another line for the question being answered (`HistoryReach`).
        var lent: Lent?

        /// The rows that finished from `since` on (up to `until`), oldest first. Read on the caller's line.
        func rows(since: Double, until: Double = .infinity) -> [LoggedRequest] {
            var found: [LoggedRequest] = []
            if since < windowStart {
                let end = min(until, windowStart)
                if let lent, lent.since <= since, lent.until >= end {
                    found = lent.rows.filter { $0.time >= since && $0.time < windowStart && $0.time <= until }
                } else if let database = Database.shared {
                    found = database.read {
                        RequestTable.table.rows($0, "WHERE t >= ? AND t < ? AND t <= ? ORDER BY t, id") {
                            $0.bind(1, since)
                            $0.bind(2, windowStart)
                            $0.bind(3, until.isFinite ? until : Double.greatestFiniteMagnitude)
                        }
                    }
                }
            }
            guard until >= windowStart else { return found }
            if let first = window.first, first.time >= since, until == .infinity { return found + window }
            return found + window.filter { $0.time >= since && $0.time <= until }
        }
    }

    /// Every row of these sessions (an engine's conversation, an agent's session) from before `before`, oldest
    /// first: what makes a session that began before a stretch whole again. Read on the caller's line.
    nonisolated static func earlier(sessions: Set<String>, before: Double) -> [LoggedRequest] {
        guard !sessions.isEmpty, before > 0, let database = Database.shared else { return [] }
        var found: [LoggedRequest] = []
        database.read { connection in
            for session in sessions.sorted() {
                found += RequestTable.table.rows(connection, "WHERE ss = ? AND t < ? ORDER BY t, id") {
                    $0.bind(1, session)
                    $0.bind(2, before)
                }
            }
        }
        return found.sorted { $0.time < $1.time }
    }

    /// The saved rows of a stretch before the window: those from `since` up to `until`.
    struct Lent: @unchecked Sendable {
        var since: Double
        var until: Double
        var rows: [LoggedRequest]
    }

    /// Set while a question that reaches back before the window is answered (`HistoryReach.lending`).
    var lent: Lent?

    var reach: Reach { Reach(window: rows, windowStart: windowStart, lent: lent) }

    /// The newest `count` rows at most, of those that finished after `since`, oldest first.
    func latest(_ count: Int, since: Double) -> [LoggedRequest] {
        let inMemory = since > 0 ? rows.filter { $0.time > since } : rows
        guard inMemory.count < count, since < windowStart, let database = Database.shared else { return Array(inMemory.suffix(count)) }
        let end = windowStart
        let older = database.read {
            RequestTable.table.rows($0, "WHERE t > ? AND t < ? ORDER BY t DESC, id DESC LIMIT ?") {
                $0.bind(1, since)
                $0.bind(2, end)
                $0.bind(3, count - inMemory.count)
            }
        }
        return older.reversed() + inMemory
    }

    /// How much of the log is a server's: its rows, the requests they cover, and its engine as last named.
    struct ServerCount: Equatable {
        var rows = 0
        var requests = 0
        var engine = ""
    }

    private var counted: (at: Date, until: Double, servers: [String: ServerCount])?

    /// Every server in the log with its share of it, over everything kept. The part in the database is counted
    /// again every five minutes at most.
    func servers(now: Date = Date()) -> [String: ServerCount] {
        var found: [String: ServerCount] = [:]
        if windowStart > 0, let database = Database.shared {
            if counted.map({ abs(now.timeIntervalSince($0.at)) > 300 || $0.until != windowStart }) ?? true {
                let until = windowStart
                var servers: [String: ServerCount] = [:]
                database.read {
                    $0.each("SELECT s, COUNT(*), SUM(n), e, MAX(t) FROM requests WHERE t < ? GROUP BY s", { $0.bind(1, until) }) {
                        servers[$0.text(0)] = ServerCount(rows: Int($0.int(1)), requests: Int($0.int(2)), engine: $0.text(3))
                    }
                }
                counted = (now, until, servers)
            }
            found = counted?.servers ?? [:]
        }
        RequestServers.count(rows, into: &found)
        return found
    }

    private var lastCounted: (at: Date, until: Double, models: [String: Double])?

    /// When each model last finished a request, over everything kept. The part in the database is asked again
    /// every five minutes at most.
    func lastByModel(now: Date = Date()) -> [String: Double] {
        var found: [String: Double] = [:]
        if windowStart > 0, let database = Database.shared {
            if lastCounted.map({ abs(now.timeIntervalSince($0.at)) > 300 || $0.until != windowStart }) ?? true {
                let until = windowStart
                var models: [String: Double] = [:]
                database.read {
                    $0.each("SELECT m, MAX(t) FROM requests WHERE t < ? GROUP BY m", { $0.bind(1, until) }) { models[$0.text(0)] = $0.double(1) }
                }
                lastCounted = (now, until, models)
            }
            found = lastCounted?.models ?? [:]
        }
        for row in rows { found[row.model] = max(found[row.model] ?? 0, row.time) }
        return found
    }

    /// Every model a kept request names.
    func models() -> [String] {
        var found = Set(rows.map(\.model))
        if windowStart > 0, let database = Database.shared {
            found.formUnion(database.read { $0.all("SELECT DISTINCT m FROM requests") { $0.text(0) } })
        }
        return Array(found)
    }

    /// The rows that finished from `since` on (up to `until`), oldest first: from memory when they are there, else
    /// from the database too.
    func rows(since: Double, until: Double = .infinity) -> [LoggedRequest] {
        if since < windowStart, lent.map({ $0.since > since || $0.until < min(until, windowStart) }) ?? true {
            missed = min(missed ?? .infinity, since)
        }
        return reach.rows(since: since, until: until)
    }

    /// The furthest back the main line itself had to read the database for, since this was last set to nil: what
    /// tells the service to read that stretch ahead, on another line, the next time the same thing is asked.
    var missed: Double?

    func add(_ row: LoggedRequest) {
        guard row.prompt + row.output > 0 else { return }
        // The Tuning Lab's requests would move the typical speeds the Performance page compares against.
        guard let yours = TuningLab.shared.yours(.log, server: row.server, requests: row.requests, prompt: row.prompt, cached: row.cached,
                                                 output: row.output, at: row.date) else { return }
        var row = row
        if yours.mixed {
            // A row of totals that had lab requests in it: yours are what is left, and its times mixed the lab's in.
            row.requests = max(1, yours.requests)
            row.prompt = yours.prompt
            row.cached = yours.cached
            row.output = yours.output
            row.prefillMs = nil
            row.decodeMs = nil
            row.firstTokenMs = nil
            row.tokensPerSecond = nil
            row.totalMs = nil
            row.queueMs = nil
        }
        if row.outsideBy == nil, let index = outside.firstIndex(where: { $0.matches(row) }) {
            row.join(outside.remove(at: index))
        }
        if !outsideOnly.contains(row.engine) { engineLogged[row.server] = Date() }
        append(row)
    }

    /// How many rows came in long after they finished (an engine listing old requests, a gap filled from another
    /// machine): what was counted of the past no longer holds then (`PerformanceTally`).
    private(set) var late = 0

    private func append(_ row: LoggedRequest) {
        if row.time < Date().timeIntervalSince1970 - PerformanceTally.settle / 2 { late += 1 }
        // A row from before the window (an engine listing an old request late) is the database's alone.
        if row.time >= windowStart { rows.append(row) }
        if rows.count > Self.limit + 1000 { rows.removeFirst(rows.count - Self.limit) }
        unsaved.append(row)
        trim()
        guard pendingSave == nil else { return }
        // Rows wait a while before they are written, so a proxy or agent timing that arrives after the
        // engine's row can still be joined to it.
        pendingSave = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(OutsideTiming.window * 1_000_000_000))
            self?.flush(wait: false)
        }
    }

    // MARK: Timings from outside the engine

    /// Proxy and agent timings not joined to an engine's row yet, oldest first.
    private var outside: [OutsideTiming] = []
    /// When an engine last logged a row for each server: a timing for a server no engine logs becomes a row.
    private var engineLogged: [String: Date] = [:]
    /// Engine names given to rows that only the proxy or an agent saw.
    private var outsideOnly: Set<String> = []
    private var outsideSweep: Task<Void, Never>?

    /// A request the proxy or a coding agent timed. Joined to the engine's row for the same request when there
    /// is one (now or within `OutsideTiming.window` seconds); kept as a row of its own when no engine logs that
    /// server.
    func addOutside(_ timing: OutsideTiming) {
        // A proxy or an agent timed it, so it was yours: the lab sends straight to the engine.
        guard timing.prompt + timing.output > 0 || timing.totalMs != nil else { return }
        if let index = unsaved.lastIndex(where: { timing.matches($0) }) {
            let original = unsaved[index]
            var row = original
            row.join(timing)
            unsaved[index] = row
            if let kept = rows.lastIndex(of: original) { rows[kept] = row }
            return
        }
        outside.append(timing)
        if outside.count > 500 { outside.removeFirst(outside.count - 500) }
        guard outsideSweep == nil else { return }
        outsideSweep = Task { [weak self] in
            while let self, !self.outside.isEmpty, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                self.settleOutside()
            }
            self?.outsideSweep = nil
        }
    }

    /// Timings that waited their window: rows of their own where no engine logged their server lately.
    func settleOutside(now: Date = Date()) {
        let due = outside.filter { now.timeIntervalSince($0.at) > OutsideTiming.window }
        guard !due.isEmpty else { return }
        outside.removeAll { now.timeIntervalSince($0.at) > OutsideTiming.window }
        for timing in due {
            if let last = engineLogged[timing.server], now.timeIntervalSince(last) < 3600 { continue }
            // The proxy and an agent can both time a request that went through the proxy: one row for it.
            if let index = rows.indices.suffix(200).last(where: { timing.sameRequest(as: rows[$0]) }) {
                if rows[index].client == nil, timing.by != "proxy" { rows[index].client = timing.by }
                if rows[index].session == nil { rows[index].session = timing.session }
                if let beat = timing.stream { rows[index].stream = beat }
                if rows[index].reasoning == nil { rows[index].reasoning = timing.reasoning }
                if rows[index].cacheWritten == nil { rows[index].cacheWritten = timing.cacheWritten }
                if let unsavedIndex = unsaved.lastIndex(where: { timing.sameRequest(as: $0) }) { unsaved[unsavedIndex] = rows[index] }
                continue
            }
            let engine = timing.by == "proxy" ? "Engine Proxy" : timing.by
            outsideOnly.insert(engine)
            append(LoggedRequest(outside: timing, engine: engine))
        }
    }

    /// Writes the rows not in the database yet. With `wait`, returns once they are (when the service stops).
    func flush(wait: Bool) {
        // The app showing the background service's figures leaves the saving to the service.
        guard !ServiceLink.isClient else { return }
        pendingSave?.cancel()
        pendingSave = nil
        guard !unsaved.isEmpty, let database = Database.shared else { return unsaved = [] }
        let rows = unsaved
        unsaved = []
        let write: (Database.Connection) -> Void = { connection in
            try? connection.transaction { for row in rows { try RequestTable.table.add(row, to: connection) } }
        }
        if wait { database.writeNow(write) } else { database.write(write) }
    }

    /// After the days kept were set shorter: what is too old goes now, not within the hour.
    func shorten() {
        prunedAt = .distantPast
        trim()
    }

    /// Once an hour: the service lets go of the rows that left the window, and the database of what is too old.
    private func trim(now: Date = Date()) {
        guard windowStart > 0, now.timeIntervalSince(prunedAt) >= 3600, let database = Database.shared else { return }
        prunedAt = now
        let start = now.timeIntervalSince1970 - min(Self.windowDays, Double(Self.keepDays)) * 86_400
        // Only what is saved may go: the unsaved rows are seconds old, far inside the window.
        windowStart = start
        if let first = rows.first, first.time < start { rows.removeAll { $0.time < start } }
        database.afterWrites { Self.prune(database) }
    }

    #if TESTING
    func replaceForTesting(_ rows: [LoggedRequest], windowStart: Double = 0) {
        self.rows = rows
        self.windowStart = windowStart
    }
    #endif
}

// MARK: - Activity

/// How long one server was up and busy on one day, the energy the Mac's chip drew while it worked, and the
/// tokens it wrote in that time.
struct ServerActivity: Codable, Equatable {
    var engine = ""
    var model = ""
    var port = 0
    /// Seconds it was online while Tokenmeter ran, and seconds of those it was serving a request.
    var up = 0.0
    var busy = 0.0
    /// Watt-hours the chip (CPU, GPU and neural engine) drew while it was busy, shared between the servers busy
    /// at the same moment.
    var wattHours = 0.0
    /// Tokens written while Tokenmeter watched, to set against the energy.
    var tokens = 0

    mutating func add(_ other: ServerActivity) {
        up += other.up
        busy += other.busy
        wattHours += other.wattHours
        tokens += other.tokens
    }
}

/// Server activity by day ("yyyy-MM-dd") and card, kept in `activity.json` for as long as the request log.
@MainActor
final class ActivityStore: ObservableObject {
    static let shared = ActivityStore()

    /// Read by the Performance page; `saved` changes when it is worth reading again.
    private(set) var days: [String: [String: ServerActivity]] = [:]
    @Published private(set) var saved = 0
    private var pendingSave: Task<Void, Never>?

    private static var url: URL { AppPaths.support.appendingPathComponent("activity.json") }
    private static let writer = DispatchQueue(label: "tokenmeter.activity.save", qos: .utility)

    private init() {
        guard let data = try? Data(contentsOf: Self.url),
              let saved = try? JSONDecoder().decode([String: [String: ServerActivity]].self, from: data) else { return }
        let earliest = UsageStore.dayFormat.string(from: Date().addingTimeInterval(-Double(RequestLogStore.keepDays) * 86_400))
        days = saved.filter { $0.key >= earliest }
    }

    /// Adds a stretch of one server's time: `seconds` online, busy or not, with the energy drawn and tokens written.
    func note(_ server: ServerSnapshot, seconds: Double, busy: Bool, wattHours: Double, tokens: Int, at date: Date = Date()) {
        let day = UsageStore.dayFormat.string(from: date)
        var entry = days[day]?[server.placeKey] ?? ServerActivity()
        entry.engine = server.engine
        entry.model = server.model
        entry.port = server.port
        entry.up += seconds
        if busy { entry.busy += seconds }
        entry.wattHours += max(0, wattHours)
        entry.tokens += max(0, tokens)
        days[day, default: [:]][server.placeKey] = entry
        guard pendingSave == nil else { return }
        pendingSave = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Saver.interval) * 1_000_000_000)
            self?.save(wait: false)
        }
    }

    func save(wait: Bool) {
        // The app showing the background service's figures leaves its files to the service.
        guard !ServiceLink.isClient else { return }
        guard pendingSave != nil else { return }
        pendingSave?.cancel()
        pendingSave = nil
        saved += 1
        let days = SendableBox(days)
        let url = Self.url
        // Encoded where it is written, off the main thread.
        let write: @Sendable () -> Void = { if let data = try? JSONEncoder().encode(days.value) { try? data.write(to: url, options: .atomic) } }
        if wait { Self.writer.sync(execute: write) } else { Self.writer.async(execute: write) }
    }
}

// MARK: - Analysis

/// What the Performance page shows, worked out from the request log and the activity record over a span of days.
struct RequestAnalysis {
    /// The requests of one model, one client, or everything, added up.
    struct Group: Identifiable {
        let id: String
        var requests = 0
        var prompt = 0
        var cached = 0
        var output = 0
        /// Prompt tokens read with a known time, and that time, for an overall reading speed.
        var timedPrompt = 0
        var prefillMs = 0.0
        var writeSpeeds: [Double] = []
        var readSpeeds: [Double] = []
        var firstTokens: [Double] = []
        var wattHours = 0.0
        var energyTokens = 0

        var name: String { id }
        /// Tokens per second written: in the middle request, and in a slow one (the 5th percentile).
        var typicalWrite: Double? { Stats.percentile(writeSpeeds, 0.5) }
        var slowWrite: Double? { writeSpeeds.count >= 5 ? Stats.percentile(writeSpeeds, 0.05) : nil }
        var typicalRead: Double? { Stats.percentile(readSpeeds, 0.5) }
        /// Seconds to the first token: in the middle request, and in a slow one (the 95th percentile).
        var typicalFirstToken: Double? { Stats.percentile(firstTokens, 0.5) }
        var slowFirstToken: Double? { firstTokens.count >= 5 ? Stats.percentile(firstTokens, 0.95) : nil }
        var averagePrompt: Double? { requests > 0 ? Double(prompt) / Double(requests) : nil }
        var averageReply: Double? { requests > 0 ? Double(output) / Double(requests) : nil }
        /// Prompt tokens read for each token written.
        var promptPerReply: Double? { output > 0 ? Double(prompt) / Double(output) : nil }
        var cacheRate: Double? { prompt > 0 ? Double(cached) / Double(prompt) : nil }
        /// Prompt tokens per second over every timed request together.
        var overallRead: Double? { prefillMs > 0 && timedPrompt > 0 ? Double(timedPrompt) * 1000 / prefillMs : nil }
        /// Seconds the cache saved: the time reading the cached tokens would have taken at this group's speed.
        var cacheSavedSeconds: Double? { overallRead.map { Double(cached) / $0 } }
        var tokensPerWattHour: Double? { wattHours > 0.01 && energyTokens > 0 ? Double(energyTokens) / wattHours : nil }

        mutating func add(_ row: LoggedRequest) {
            requests += row.requests
            prompt += row.prompt
            cached += row.cached
            output += row.output
            if let speed = row.writeSpeed, row.output >= 8 { writeSpeeds.append(speed) }
            if let time = row.firstToken { firstTokens.append(time) }
            if let milliseconds = row.prefillMs, milliseconds > 0, row.prompt > row.cached, row.stream?.countsForSpeed != false {
                timedPrompt += row.prompt - row.cached
                prefillMs += milliseconds
                // A handful of tokens is read too quickly to time.
                if row.prompt - row.cached >= 32 * row.requests, let speed = row.readSpeed { readSpeeds.append(speed) }
            }
        }
    }

    /// The middle writing speed of one model on one day.
    struct TrendPoint: Identifiable {
        let day: Date
        let model: String
        let speed: Double
        var id: String { "\(model)|\(day.timeIntervalSince1970)" }
    }

    /// Requests whose prompts fall in one size range.
    struct Bucket: Identifiable {
        let id: Int
        let label: String
        var group: Group
    }

    /// One server card's time over the span.
    struct Server: Identifiable {
        let id: String
        var activity: ServerActivity
        var busyShare: Double? { activity.up > 0 ? activity.busy / activity.up : nil }
        var tokensPerWattHour: Double? {
            activity.wattHours > 0.01 && activity.tokens > 0 ? Double(activity.tokens) / activity.wattHours : nil
        }
    }

    var all = Group(id: "All")
    /// How the answers that streamed through an Engine Proxy went; nil when none did.
    var streams: StreamSummary?
    /// How the requests ended: on their own, cut off, aborted or failed.
    var reliability = Reliability()
    var models: [Group] = []
    var clients: [Group] = []
    var trend: [TrendPoint] = []
    var buckets: [Bucket] = []
    var servers: [Server] = []
    /// Rows counted, and how many of them stand for several requests an engine reported together.
    var rows = 0
    var batchedRows = 0
    /// Requests by how their timings were obtained (`Evidence`).
    var coverage = EvidenceCoverage()
    /// Seconds of prompt reading the cache saved, model by model.
    var cacheSavedSeconds: Double?
    var wattHours = 0.0
    var tokensPerWattHour: Double?

    /// Busiest first; servers equally busy (idle ones at zero above all) stay in name order, so the table doesn't
    /// shuffle them each time it refreshes.
    static func busierFirst(_ a: Server, _ b: Server) -> Bool {
        if a.activity.busy != b.activity.busy { return a.activity.busy > b.activity.busy }
        let left = (a.activity.model.lowercased(), a.activity.engine.lowercased(), a.activity.port, a.id)
        let right = (b.activity.model.lowercased(), b.activity.engine.lowercased(), b.activity.port, b.id)
        return left < right
    }

    fileprivate static let bucketEdges: [(limit: Int, label: String)] = [
        (1_000, "under 1K"), (4_000, "1K–4K"), (16_000, "4K–16K"), (64_000, "16K–64K"), (Int.max, "over 64K"),
    ]

    /// The requests counted so far, before anything is worked out from them: more can be added at any time, so a
    /// long stretch is counted once and only what came since is added (`PerformanceTally`).
    struct Tally {
        var rows = 0
        var batchedRows = 0
        var coverage = EvidenceCoverage()
        var all = Group(id: "All")
        var byModel: [String: Group] = [:]
        var byClient: [String: Group] = [:]
        var byDay: [String: [Double]] = [:]
        var dayOf: [String: (day: Date, model: String)] = [:]
        var buckets = RequestAnalysis.bucketEdges.enumerated().map { Bucket(id: $0.offset, label: $0.element.label, group: Group(id: $0.element.label)) }
        var beats: [StreamBeat] = []
        /// How the requests ended (`Reliability`).
        var endings = ReliabilityTally()
        private var calendar = Calendar.current

        init() {}

        mutating func add(_ row: LoggedRequest) {
            rows += 1
            if row.requests > 1 { batchedRows += 1 }
            coverage.add(row.trace.evidence, requests: row.requests)
            all.add(row)
            endings.add(row)
            if let beat = row.stream { beats.append(beat) }
            byModel[row.model, default: Group(id: row.model)].add(row)
            let client = row.client ?? DayUsage.unidentified
            byClient[client, default: Group(id: client)].add(row)
            let size = row.prompt / max(1, row.requests)
            if let index = RequestAnalysis.bucketEdges.firstIndex(where: { size < $0.limit }) { buckets[index].group.add(row) }
            if let speed = row.writeSpeed, row.output >= 8 {
                let day = calendar.startOfDay(for: row.date)
                let key = "\(row.model)|\(day.timeIntervalSince1970)"
                byDay[key, default: []].append(speed)
                dayOf[key] = (day, row.model)
            }
        }
    }

    /// `since` is the first moment counted; nil for everything kept.
    init(rows log: [LoggedRequest], activity: [String: [String: ServerActivity]], since: Date?) {
        let start = since?.timeIntervalSince1970 ?? 0
        var tally = Tally()
        for row in log where row.time >= start { tally.add(row) }
        self.init(tally: tally, activity: activity, since: since)
    }

    /// From requests counted already (all of them from `since` on), and the activity of the same time.
    init(tally: Tally, activity: [String: [String: ServerActivity]], since: Date?) {
        rows = tally.rows
        batchedRows = tally.batchedRows
        coverage = tally.coverage
        all = tally.all
        var byModel = tally.byModel
        let byClient = tally.byClient, byDay = tally.byDay, dayOf = tally.dayOf, buckets = tally.buckets, beats = tally.beats

        // Activity: by server card, and the energy and tokens of each model for the comparison.
        let firstDay = since.map { UsageStore.dayFormat.string(from: $0) } ?? ""
        var byServer: [String: ServerActivity] = [:]
        for (day, entries) in activity where day >= firstDay {
            for (key, entry) in entries {
                if var sum = byServer[key] {
                    sum.add(entry)
                    byServer[key] = sum
                } else {
                    byServer[key] = entry
                }
                wattHours += entry.wattHours
                all.wattHours += entry.wattHours
                all.energyTokens += entry.wattHours > 0 ? entry.tokens : 0
                if byModel[entry.model] != nil {
                    byModel[entry.model]!.wattHours += entry.wattHours
                    byModel[entry.model]!.energyTokens += entry.wattHours > 0 ? entry.tokens : 0
                }
            }
        }
        streams = StreamSummary(beats)
        reliability = tally.endings.result
        tokensPerWattHour = all.tokensPerWattHour
        servers = byServer.map { Server(id: $0.key, activity: $0.value) }.filter { $0.activity.up >= 60 }
            .sorted(by: Self.busierFirst)

        // Ties fall back to the name: the dictionaries above come back in a different order on every refresh.
        models = byModel.values.sorted { ($0.requests, $1.id) > ($1.requests, $0.id) }
        clients = byClient.values.sorted { ($0.requests, $1.id) > ($1.requests, $0.id) }
        self.buckets = buckets.filter { $0.group.requests > 0 }

        // The trend follows the five busiest models, so the chart stays readable.
        let charted = Set(models.prefix(5).map(\.id))
        trend = byDay.compactMap { key, speeds -> TrendPoint? in
            guard let place = dayOf[key], charted.contains(place.model), let speed = Stats.percentile(speeds, 0.5) else { return nil }
            return TrendPoint(day: place.day, model: place.model, speed: speed)
        }.sorted { ($0.day, $0.model) < ($1.day, $1.model) }

        // Each model's cached tokens at its own reading speed; a model never timed uses the overall speed.
        var saved = 0.0, any = false
        for model in models where model.cached > 0 {
            guard let speed = model.overallRead ?? all.overallRead else { continue }
            saved += Double(model.cached) / speed
            any = true
        }
        cacheSavedSeconds = any ? saved : nil
    }
}

// MARK: - One server

/// The Performance page's server menu: each server requests came from, and the rows and activity of one.
enum RequestServers {
    struct Choice: Identifiable, Hashable {
        /// The server's key, as `LoggedRequest.server` names it.
        let id: String
        /// The engine and where it runs, such as "oMLX · 192.168.1.242:8000".
        let name: String
    }

    /// Every server in `rows`, the busiest first.
    static func choices(_ rows: [LoggedRequest]) -> [Choice] {
        var counts: [String: RequestLogStore.ServerCount] = [:]
        count(rows, into: &counts)
        return choices(counts)
    }

    /// Adds `rows` to the servers counted so far (oldest first: the engine named last stands).
    static func count(_ rows: [LoggedRequest], into counts: inout [String: RequestLogStore.ServerCount]) {
        for row in rows {
            var entry = counts[row.server] ?? RequestLogStore.ServerCount()
            entry.rows += 1
            entry.requests += row.requests
            entry.engine = row.engine
            counts[row.server] = entry
        }
    }

    /// The servers counted, the busiest first.
    static func choices(_ counts: [String: RequestLogStore.ServerCount]) -> [Choice] {
        counts.sorted { ($0.value.requests, $1.key) > ($1.value.requests, $0.key) }.map { key, count in
            let place = key.hasPrefix("localhost:") ? "this computer :" + key.dropFirst("localhost:".count) : key
            return Choice(id: key, name: [count.engine, place].filter { !$0.isEmpty }.joined(separator: " · "))
        }
    }

    /// The rows of one server, and the busy time of the servers on its port that served its models.
    static func only(_ server: String, rows: [LoggedRequest], activity: [String: [String: ServerActivity]])
        -> (rows: [LoggedRequest], activity: [String: [String: ServerActivity]]) {
        let kept = rows.filter { $0.server == server }
        let models = Set(kept.map(\.model))
        let port = server.split(separator: ":").last.flatMap { Int($0) }
        var days: [String: [String: ServerActivity]] = [:]
        for (day, entries) in activity {
            let matching = entries.filter { $0.value.port == port && models.contains($0.value.model) }
            if !matching.isEmpty { days[day] = matching }
        }
        return (kept, days)
    }
}

// MARK: Shown from the background service

extension RequestLogStore: MirroredStore {
    func mirror(since: Double?) -> TailMirror<LoggedRequest> {
        // An app that last looked before the window began is given the stretch from the database.
        if let since, since - Tail.overlap < windowStart { return Tail.mirror(rows(since: since - Tail.overlap), since: since, time: \.time) }
        return Tail.mirror(rows, since: since, time: \.time)
    }

    func adopt(_ mirror: TailMirror<LoggedRequest>) -> Double? {
        if let next = Tail.adopt(mirror, into: rows, time: \.time) { rows = next }
        return Tail.next(rows, mirror, time: \.time)
    }
}

// MARK: Shown from the background service

extension ActivityStore: MirroredStore {
    struct Mirror: Codable { var days: [String: [String: ServerActivity]] }

    func mirror(since: Double?) -> Mirror { Mirror(days: days) }

    func adopt(_ mirror: Mirror) -> Double? {
        guard days != mirror.days else { return nil }
        days = mirror.days
        saved += 1
        return nil
    }
}
