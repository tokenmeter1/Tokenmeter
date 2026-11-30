#if canImport(Combine)
import Combine
#endif
import Foundation

/// Tokens the local models read and wrote, by day, kept on this Mac only.
struct DayUsage: Codable, Equatable {
    var requests = 0
    var prompt = 0      // every prompt token, cached ones included
    var cached = 0
    var output = 0
    var models: [String: Int] = [:]
    /// Each model's tokens split into prompt, cached and output, for pricing it in the cloud. Recorded since
    /// cloud prices came in, so a model's older tokens are only in `models`.
    var modelTokens: [String: TokenSplit] = [:]
    var clients: [String: Int] = [:]
    /// Tokens by hour of the day, 0 to 23, in the user's time zone. Recorded since the Usage page zoomed in
    /// to hours, so it is empty for older days.
    var hours: [Int] = []
    var total: Int { prompt + output }
    /// Requests whose app the dashboard didn't name.
    static let unidentified = "Unidentified"

    private enum CodingKeys: String, CodingKey { case requests, prompt, cached, output, models, modelTokens, clients, hours }

    init() {}

    /// Tolerates missing fields, so a file from an older or newer version still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requests = try c.decodeIfPresent(Int.self, forKey: .requests) ?? 0
        prompt = try c.decodeIfPresent(Int.self, forKey: .prompt) ?? 0
        cached = try c.decodeIfPresent(Int.self, forKey: .cached) ?? 0
        output = try c.decodeIfPresent(Int.self, forKey: .output) ?? 0
        models = try c.decodeIfPresent([String: Int].self, forKey: .models) ?? [:]
        modelTokens = try c.decodeIfPresent([String: TokenSplit].self, forKey: .modelTokens) ?? [:]
        // Older builds called unidentified requests "Other".
        var clients = try c.decodeIfPresent([String: Int].self, forKey: .clients) ?? [:]
        if let other = clients.removeValue(forKey: "Other") { clients[Self.unidentified, default: 0] += other }
        self.clients = clients
        let hours = try c.decodeIfPresent([Int].self, forKey: .hours) ?? []
        self.hours = hours.count == 24 ? hours : []
    }

    /// Adds `tokens` to an hour of the day (0 to 23).
    mutating func add(_ tokens: Int, hour: Int) {
        guard (0..<24).contains(hour) else { return }
        if hours.count != 24 { hours = Array(repeating: 0, count: 24) }
        hours[hour] += tokens
    }

    /// This day's use and another's together.
    func adding(_ other: DayUsage) -> DayUsage {
        var sum = self
        sum.requests += other.requests; sum.prompt += other.prompt; sum.cached += other.cached; sum.output += other.output
        for (name, tokens) in other.models { sum.models[name, default: 0] += tokens }
        for (name, split) in other.modelTokens { sum.modelTokens[name, default: TokenSplit()] += split }
        for (name, tokens) in other.clients { sum.clients[name, default: 0] += tokens }
        for (hour, tokens) in other.hours.enumerated() { sum.add(tokens, hour: hour) }
        return sum
    }
}

/// One counted request, or a batch of them from an engine that reports totals.
struct UsageEvent {
    let prompt: Int
    let output: Int
    let requests: Int
    let model: String
    let date: Date
    /// The day had no use before this.
    let firstOfDay: Bool
}

/// Prompt (cached included), cached and output tokens.
struct TokenSplit: Codable, Equatable {
    var prompt = 0
    var cached = 0
    var output = 0
    var total: Int { prompt + output }

    static func += (lhs: inout TokenSplit, rhs: TokenSplit) {
        lhs.prompt += rhs.prompt; lhs.cached += rhs.cached; lhs.output += rhs.output
    }
}

/// A run of days of use, summed and summarized for the Usage page: everything, or one server's share.
struct UsageHistory: Equatable {
    /// Keyed "yyyy-MM-dd" in the user's time zone.
    var days: [String: DayUsage] = [:]

    var all: DayUsage {
        days.values.reduce(into: DayUsage()) { sum, day in
            sum.requests += day.requests; sum.prompt += day.prompt; sum.cached += day.cached; sum.output += day.output
            for (name, tokens) in day.models { sum.models[name, default: 0] += tokens }
            for (name, split) in day.modelTokens { sum.modelTokens[name, default: TokenSplit()] += split }
            for (name, tokens) in day.clients { sum.clients[name, default: 0] += tokens }
        }
    }

    func usage(on date: Date) -> DayUsage? { days[UsageStore.dayFormat.string(from: date)] }

    var activeDays: Int { days.values.filter { $0.total > 0 }.count }

    /// Consecutive days with use, ending today (or yesterday, so a streak survives until the day is over).
    var currentStreak: Int {
        let calendar = Calendar.current
        var day = calendar.startOfDay(for: Date())
        if (usage(on: day)?.total ?? 0) == 0 { day = calendar.date(byAdding: .day, value: -1, to: day)! }
        var count = 0
        while let used = usage(on: day), used.total > 0 {
            count += 1
            day = calendar.date(byAdding: .day, value: -1, to: day)!
        }
        return count
    }

    var longestStreak: Int {
        let dates = days.filter { $0.value.total > 0 }.keys.compactMap { UsageStore.dayFormat.date(from: $0) }.sorted()
        var longest = 0, run = 0
        var previous: Date?
        for date in dates {
            if let previous, Calendar.current.dateComponents([.day], from: previous, to: date).day == 1 { run += 1 } else { run = 1 }
            longest = max(longest, run)
            previous = date
        }
        return longest
    }

    var busiestDay: (date: Date, usage: DayUsage)? {
        days.filter { $0.value.total > 0 }.max { $0.value.total < $1.value.total }.flatMap { key, usage in UsageStore.dayFormat.date(from: key).map { ($0, usage) } }
    }

    /// The first day with any use.
    var firstDay: Date? {
        days.filter { $0.value.total > 0 }.keys.min().flatMap { UsageStore.dayFormat.date(from: $0) }
    }

    /// Only the days in `range`.
    func within(_ range: UsageRange, now: Date = Date()) -> UsageHistory {
        guard let start = range.start(now: now) else { return self }
        // "yyyy-MM-dd" keys sort as dates do.
        let first = UsageStore.dayFormat.string(from: start)
        return UsageHistory(days: days.filter { $0.key >= first })
    }
}

/// The time range picked last on any history page, which the others open on when they offer it: Usage and
/// Performance offer every `UsageRange`, Sessions and Dig Deeper spans of days. So "Last 7 Days" follows from page
/// to page, and a page that doesn't offer the range picked elsewhere (Sessions has no "All") keeps the one last
/// picked on it. Named as `UsageRange` names them, with "hour" and "days14" for the two only Dig Deeper and
/// Sessions have. The KDE window keeps the same (Backend.qml `ranges`).
enum SharedRange {
    /// Where the Mac app keeps it.
    static let key = "sharedRange"
    private static let spans: [(name: String, days: Double)] =
        [("hour", 1.0 / 24), ("today", 1), ("last3Days", 3), ("last7Days", 7), ("days14", 14), ("last30Days", 30)]

    /// The name of a span of days, or "" for one no page offers.
    static func name(days: Double) -> String {
        spans.first { abs($0.days - days) < 0.001 }?.name ?? ""
    }

    /// The days the shared range `name` stands for on a page offering `offered`, or nil when it isn't one of them.
    static func days(_ name: String, offered: [Double]) -> Double? {
        guard let days = spans.first(where: { $0.name == name })?.days else { return nil }
        return offered.contains { abs($0 - days) < 0.001 } ? days : nil
    }
}

/// The span of days the Usage page counts.
enum UsageRange: String, CaseIterable, Identifiable {
    case all, thisMonth, last30Days, last7Days, last3Days, today

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .thisMonth: return "This Month"
        case .last30Days: return "Last 30 Days"
        case .last7Days: return "Last 7 Days"
        case .last3Days: return "Last 3 Days"
        case .today: return "Today"
        }
    }

    /// "in the last 7 days", for sentences.
    var phrase: String {
        switch self {
        case .all: return "yet"
        case .thisMonth: return "this month"
        case .last30Days: return "in the last 30 days"
        case .last7Days: return "in the last 7 days"
        case .last3Days: return "in the last 3 days"
        case .today: return "today"
        }
    }

    /// The first day in the range, at midnight; nil for all time. "Last 7 Days" is today and the six before it.
    func start(now: Date = Date(), calendar: Calendar = .current) -> Date? {
        let today = calendar.startOfDay(for: now)
        switch self {
        case .all: return nil
        case .thisMonth: return calendar.dateInterval(of: .month, for: today)?.start ?? today
        case .last30Days: return calendar.date(byAdding: .day, value: -29, to: today)
        case .last7Days: return calendar.date(byAdding: .day, value: -6, to: today)
        case .last3Days: return calendar.date(byAdding: .day, value: -2, to: today)
        case .today: return today
        }
    }
}

@MainActor
final class UsageStore: ObservableObject {
    static let shared = UsageStore()
    /// Every server's use together, keyed "yyyy-MM-dd" in the user's time zone.
    @Published private(set) var days: [String: DayUsage] = [:]
    /// The same, per server (keyed by `serverKey`), for each engine's own Usage page. Kept in its own file so
    /// usage.json keeps the format older builds read. Requests from before servers were told apart are only in `days`.
    @Published private(set) var servers: [String: [String: DayUsage]] = [:]

    /// Every request as it is counted, for Gizmo's reactions. Engines that report totals send one event per batch.
    let counted = PassthroughSubject<UsageEvent, Never>()

    private static var url: URL { AppPaths.support.appendingPathComponent("usage.json") }
    private static var serversURL: URL { AppPaths.support.appendingPathComponent("usage-servers.json") }

    /// Read from any thread: DateFormatter is safe to share, and this one is never changed after it is set up.
    nonisolated static let dayFormat: DateFormatter = {
        let format = DateFormatter()
        format.calendar = Calendar(identifier: .gregorian)
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return format
    }()

    /// Names one server across engines and restarts: "localhost:8080". Only one server listens on a host and
    /// port, so the engine kind is left out: a saved engine then matches its server even when another engine's
    /// reader is the one that recognized it. Loopback names and this Mac's own names and addresses all become
    /// "localhost", so a saved engine at 127.0.0.1, studio.local or 192.168.1.20 matches the server found here.
    nonisolated static func serverKey(host: String, port: Int) -> String {
        "\(LocalHost.isThisMac(host) ? "localhost" : host.trimmingCharacters(in: .whitespaces).lowercased()):\(port)"
    }

    private init() {
        if let saved: [String: DayUsage] = Self.load(Self.url) { days = saved }
        if let saved: [String: [String: DayUsage]] = Self.load(Self.serversURL) {
            servers = Self.migrated(saved)
        }
        // What was counted after the last save, when Tokenmeter stopped without saving: added back, then saved.
        let left = journal.read()
        if !left.isEmpty {
            for entry in left { entry.apply(to: &days, servers: &servers) }
            unsaved = true
            Saver.shared.schedule("usage", within: 2) { [weak self] in self?.saving() }
        }
    }

    /// Earlier builds keyed servers "kind:host:port"; folds those into "host:port", adding up days kept under
    /// two kinds for the same server.
    private static func migrated(_ saved: [String: [String: DayUsage]]) -> [String: [String: DayUsage]] {
        var result: [String: [String: DayUsage]] = [:]
        for (key, days) in saved {
            var parts = key.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            if parts.count >= 3, EngineKind(rawValue: parts[0]) != nil { parts.removeFirst() }
            guard let port = parts.last.flatMap({ Int($0) }) else { result[key] = days; continue }
            let newKey = serverKey(host: parts.dropLast().joined(separator: ":"), port: port)
            for (day, usage) in days {
                if let existing = result[newKey]?[day] {
                    result[newKey]![day] = existing.adding(usage)
                } else {
                    result[newKey, default: [:]][day] = usage
                }
            }
        }
        return result
    }

    private static func load<T: Decodable>(_ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let saved = try? JSONDecoder().decode(T.self, from: data) { return saved }
        // Unreadable: set it aside rather than overwrite the history with the next request.
        let backup = url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: url, to: backup)
        return nil
    }

    /// Adds one finished request, served by the server `server` names (see `serverKey`).
    /// `requests` is how many requests the tokens cover, for engines that report totals rather than single requests.
    /// An engine that doesn't know who asked passes "—"; the request ledger then names whoever the proxy or an
    /// agent report said it was. `fromLedger` marks usage the ledger records itself, for servers no engine counts.
    func record(prompt: Int, cached: Int, output: Int, model: String, client: String, server: String,
                requests: Int = 1, on date: Date = Date(), fromLedger: Bool = false) {
        var prompt = max(0, prompt), output = max(0, output), cached = min(max(0, cached), prompt), requests = requests
        guard prompt + output > 0 else { return }
        // The Tuning Lab's own requests aren't use: what an engine counted of them is taken out.
        guard let yours = TuningLab.shared.yours(.usage, server: server, requests: requests, prompt: prompt, cached: cached, output: output,
                                                 at: date) else { return }
        (requests, prompt, cached, output) = (yours.requests, yours.prompt, yours.cached, yours.output)
        let key = Self.dayFormat.string(from: date)
        let client = client.isEmpty || client == "—" ? DayUsage.unidentified : client
        let hour = Calendar.current.component(.hour, from: date)
        let tokens = prompt + output
        var shares = [(client: client, tokens: tokens)]
        if !fromLedger {
            RequestLedger.shared.engineCounted(server)
            if client == DayUsage.unidentified { shares = RequestLedger.shared.split(tokens: tokens, server: server, at: date) }
        }
        let entry = UsageEntry(day: key, hour: hour, server: server, requests: max(1, requests), prompt: prompt, cached: cached,
                               output: output, model: model,
                               shares: Dictionary(shares.map { ($0.client, $0.tokens) }, uniquingKeysWith: +))
        let firstOfDay = (days[key]?.total ?? 0) == 0
        entry.apply(to: &days, servers: &servers)
        journal.append(entry)
        counted.send(UsageEvent(prompt: prompt, output: output, requests: max(1, requests), model: model,
                                date: date, firstOfDay: firstOfDay))
        scheduleSave()
    }

    /// Credits `tokens` already counted as unidentified to the client that turned out to have sent them.
    func rename(tokens: Int, to client: String, server: String, on date: Date) {
        let key = Self.dayFormat.string(from: date)
        let entry = UsageEntry(day: key, server: server, moved: tokens, client: client)
        entry.apply(to: &days, servers: &servers)
        journal.append(entry)
        scheduleSave()
    }

    // MARK: Saving

    /// What was counted since the history was last saved whole, a line each (see `UsageJournal`).
    private let journal = UsageJournal(url: AppPaths.support.appendingPathComponent("usage.journal"))
    private var unsaved = false

    /// The history is written whole once a minute at most; meanwhile each request is a line in the journal.
    private func scheduleSave() {
        unsaved = true
        Saver.shared.schedule("usage") { [weak self] in self?.saving() }
    }

    /// The writing of both files as they are now, then the journal emptied: everything in it is in them.
    private func saving() -> (() -> Void)? {
        guard unsaved else { return nil }
        unsaved = false
        let days = days, servers = servers, journal = journal
        let url = Self.url, serversURL = Self.serversURL
        return {
            guard let allData = try? JSONEncoder().encode(days), let serverData = try? JSONEncoder().encode(servers) else { return }
            do {
                try allData.write(to: url, options: .atomic)
                try serverData.write(to: serversURL, options: .atomic)
                journal.clear()
            } catch {}
        }
    }

    /// Writes any use not saved yet. With `wait`, returns once it is on disk (when the app quits).
    func save(wait: Bool) {
        // The app showing the background service's figures leaves its files to the service.
        guard !ServiceLink.isClient else { return }
        guard let write = saving() else { return }
        let job = SendableBox(write)
        let run: @Sendable () -> Void = { job.value() }
        if wait { Saver.queue.sync(execute: run) } else { Saver.queue.async(execute: run) }
    }

    // MARK: Summaries

    /// Every server's use.
    var history: UsageHistory { UsageHistory(days: days) }
    /// One server's use, since servers were told apart.
    func history(server: String) -> UsageHistory { UsageHistory(days: servers[server] ?? [:]) }

    func usage(on date: Date) -> DayUsage? { history.usage(on: date) }
    var currentStreak: Int { history.currentStreak }
}

/// Well-known texts to measure token counts against, spaced about 2 to 3× apart so there is always one near
/// any total. Word counts are the commonly cited figures, rounded; English runs at about 1.3 tokens per word,
/// so every comparison is an approximation. Training sets are published in tokens and are used as given.
enum TokenComparisons {
    static let tokensPerWord = 1.3
    /// Average silent reading speed, in words per minute.
    static let wordsPerMinute = 250.0

    struct Work {
        let name: String
        let tokens: Double
        init(_ name: String, words: Double) { self.name = name; tokens = words * TokenComparisons.tokensPerWord }
        init(_ name: String, tokens: Double) { self.name = name; self.tokens = tokens }
    }

    /// Smallest first.
    static let works: [Work] = [
        Work("the Declaration of Independence", words: 1_460),
        Work("the US Constitution", words: 7_600),
        Work("The Old Man and the Sea", words: 26_600),
        Work("The Great Gatsby", words: 47_000),
        Work("The Hobbit", words: 95_000),
        Work("Pride and Prejudice", words: 122_000),
        Work("Dune", words: 188_000),
        Work("Ulysses", words: 265_000),
        Work("The Lord of the Rings", words: 480_000),
        Work("the King James Bible", words: 783_000),
        Work("all seven Harry Potter books", words: 1_084_000),
        Work("In Search of Lost Time", words: 1_270_000),
        Work("A Song of Ice and Fire", words: 1_770_000),
        Work("The Wheel of Time", words: 4_410_000),
        Work("the Encyclopaedia Britannica", words: 44_000_000),
        Work("the Oxford English Dictionary", words: 59_000_000),
        Work("a lifetime of reading (3,000 books)", words: 240_000_000),
        Work("everything a person says in a lifetime", words: 470_000_000),
        Work("the whole English Wikipedia", words: 4_500_000_000),
        Work("GPT-3’s training data", tokens: 300_000_000_000),
        Work("Llama 3’s training data", tokens: 15_000_000_000_000),
    ]

    /// The largest work the total covers at least once, else the smallest.
    private static func closest(_ total: Double) -> Work {
        works.last { total >= $0.tokens } ?? works[0]
    }

    /// "about 8.8× all seven Harry Potter books", or "about 40% of The Hobbit".
    static func phrase(_ total: Int) -> String {
        let total = Double(total), work = closest(total), ratio = total / work.tokens
        return "about " + (ratio < 1 ? percent(ratio) + " of " : times(ratio) + " ") + work.name
    }

    /// The headline: the whole total against the closest work.
    static func headline(_ total: Int) -> String { phrase(total) }

    /// The next work the total hasn't reached yet, and how much of it the total already is.
    static func next(_ total: Int) -> (work: Work, progress: Double)? {
        let total = Double(total)
        guard let work = works.first(where: { total < $0.tokens }) else { return nil }
        return (work, total / work.tokens)
    }

    /// "about 3 days of nonstop reading", at 250 words a minute.
    static func readingTime(_ total: Int) -> String {
        let minutes = Double(total) / tokensPerWord / wordsPerMinute
        let (value, unit): (Double, String) =
            minutes < 60 ? (minutes, "minute") :
            minutes < 60 * 24 ? (minutes / 60, "hour") :
            minutes < 60 * 24 * 365 ? (minutes / (60 * 24), "day") : (minutes / (60 * 24 * 365), "year")
        let amount = value >= 10 ? Int(value.rounded()).formatted() : String(format: "%.1f", value).replacingOccurrences(of: ".0", with: "")
        let plural = amount == "1" ? unit : unit + "s"
        return "\(amount) \(plural) of nonstop reading"
    }

    /// 1% to 99%: a share just under a whole one reads as 99%, not 100%.
    static func percent(_ ratio: Double) -> String {
        "\(min(99, max(1, Int((ratio * 100).rounded()))))%"
    }

    private static func times(_ ratio: Double) -> String {
        ratio >= 100 ? "\(Int(ratio.rounded()).formatted())×" : ratio >= 10 ? String(format: "%.0f×", ratio) : String(format: "%.1f×", ratio)
    }
}

/// "845K", "12.4M", "1.2B".
func compactTokens(_ count: Int) -> String {
    let value = Double(max(0, count))
    // Each unit is chosen after rounding, so 999,999 reads 1M rather than 1000K.
    if value < 1_000 { return "\(Int(value))" }
    if (value / 1_000).rounded() < 1_000 { return String(format: "%.0fK", value / 1_000) }
    if (value / 1_000_000 * 10).rounded() / 10 < 1_000 {
        return String(format: "%.1fM", value / 1_000_000).replacingOccurrences(of: ".0M", with: "M")
    }
    if (value / 1_000_000_000 * 10).rounded() / 10 < 1_000 {
        return String(format: "%.1fB", value / 1_000_000_000).replacingOccurrences(of: ".0B", with: "B")
    }
    return String(format: "%.1fT", value / 1_000_000_000_000).replacingOccurrences(of: ".0T", with: "T")
}

/// "1 day", "3 days".
func days(_ count: Int) -> String { count == 1 ? "1 day" : "\(count) days" }

/// How dark a day is drawn in the activity grid.
enum Heatmap {
    /// 0 for no use, else 1–4 by rank among the days with use in view (sorted), like GitHub's quartiles: a few
    /// heavy days don't wash out the rest, the busiest day is always the darkest, and equal days look alike.
    static func level(_ total: Int, among used: [Int]) -> Int {
        guard total > 0, !used.isEmpty else { return 0 }
        guard used.count > 1 else { return 4 }
        // Days at or below this one, as a share of the others: 0 for the quietest, 1 for the busiest.
        var low = 0, high = used.count
        while low < high { let mid = (low + high) / 2; if used[mid] <= total { low = mid + 1 } else { high = mid } }
        let rank = Double(low - 1) / Double(used.count - 1)
        return 1 + min(3, Int(rank * 3.999))
    }
}

/// Whether a host name or address is this Mac, for matching a saved engine to the server found here.
enum LocalHost {
    static func isThisMac(_ host: String) -> Bool {
        let host = host.trimmingCharacters(in: .whitespaces).lowercased()
        return OMLX.isLoopback(host) || hostAliases.contains(host) || names.contains(host)
    }

    /// The names a Docker container, a Podman container or a VM uses for the machine it runs on, so an agent
    /// there that reports a request to `host.docker.internal:8080` counts as using this machine's server.
    static let hostAliases: Set<String> = [
        "host.docker.internal", "gateway.docker.internal", "docker.for.mac.localhost", "docker.for.mac.host.internal",
        "host.containers.internal", "host.lima.internal", "host.orb.internal",
    ]

    private static let lock = NSLock()
    private static var cached: (names: Set<String>, read: Date)?

    /// This Mac's host names and the addresses of its network interfaces, read again each minute: a VM's
    /// network (the bridge a VM reaches this machine on) comes and goes.
    private static var names: Set<String> {
        lock.lock(); defer { lock.unlock() }
        if let cached, Date().timeIntervalSince(cached.read) < 60 { return cached.names }
        let names = readNames()
        cached = (names, Date())
        return names
    }

    private static func readNames() -> Set<String> {
        var names: Set<String> = []
        // gethostname rather than ProcessInfo.hostName, which can wait on DNS.
        let hostName = HostCalls.hostName().lowercased()
        if let short = hostName.split(separator: ".").first.map(String.init), !short.isEmpty {
            names.formUnion([hostName, short, short + ".local"])
        }
        for address in HostCalls.addresses() {
            let text = address.text.lowercased()
            names.insert(text)
            names.insert("[\(text)]")
        }
        return names
    }
}

// MARK: Shown from the background service

extension UsageStore: MirroredStore {
    struct Mirror: Codable {
        var days: [String: DayUsage]
        var servers: [String: [String: DayUsage]]
    }

    func mirror(since: Double?) -> Mirror { Mirror(days: days, servers: servers) }

    func adopt(_ mirror: Mirror) -> Double? {
        if days != mirror.days { days = mirror.days }
        if servers != mirror.servers { servers = mirror.servers }
        return nil
    }
}
