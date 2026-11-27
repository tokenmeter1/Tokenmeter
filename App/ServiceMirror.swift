#if canImport(Combine)
import Combine
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
import Foundation

// The Mac app as a window onto Tokenmeter's background service (see MacService): the service does the work
// (watching the servers, counting, the proxies, agent reports, MCP) and the app's stores show its state instead
// of keeping their own. Each store that is shown this way says what its state is (`MirroredStore.mirror`) and
// takes the service's (`adopt`); the service answers `GET /mirror/<name>` with it and the app reads every part
// in one held request (`GET /feed`), only the parts that changed. What the app changes (a proxy added, an engine
// saved, a machine added) is passed to the service, which already answers the KDE app's same requests.

/// How the app talks to the service, and whether it does: `isClient` is set once at launch, before any store
/// starts, and never changes while the app runs.
enum ServiceLink {
    /// The app shows the service's state and leaves the work to it. Always false in the service itself.
    nonisolated(unsafe) static var isClient = false
    /// The service's port on this machine.
    nonisolated(unsafe) static var port = StatusReport.defaultPort

    static func url(_ path: String) -> URL? { URL(string: "http://127.0.0.1:\(port)\(path)") }

    /// One request to the service, waited for: the status and the body, or nil when it didn't answer. For the
    /// app's own changes (a proxy added), whose answer the page shows at once; a local service answers within
    /// milliseconds, and `timeout` bounds the wait when it doesn't.
    static func request(_ method: String, _ path: String, json: [String: Any]? = nil, timeout: TimeInterval = 3) -> (code: Int, body: Data)? {
        guard let url = url(path) else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        if let json {
            request.httpBody = try? JSONSerialization.data(withJSONObject: json)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let box = SendableBox<(code: Int, body: Data)?>(nil)
        let done = DispatchSemaphore(value: 0)
        session.dataTask(with: request) { data, response, _ in
            if let response = response as? HTTPURLResponse { box.value = (response.statusCode, data ?? Data()) }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + timeout + 1)
        return box.value
    }

    /// A change passed to the service: nil when it took it, else why not, in its own words.
    @discardableResult
    static func change(_ method: String, _ path: String, json: [String: Any]? = nil) -> String? {
        guard let answer = request(method, path, json: json) else { return "Tokenmeter's background service didn't answer." }
        guard (200..<300).contains(answer.code) else {
            let text = String(decoding: answer.body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? "The background service said no (\(answer.code))." : text
        }
        return nil
    }

    /// Whether the service answers on this machine now.
    static func serviceAnswers(timeout: TimeInterval = 1.5) -> Bool {
        guard let answer = request("GET", "/status?watch=0", timeout: timeout), answer.code == 200 else { return false }
        return String(decoding: answer.body.prefix(400), as: UTF8.self).contains("\"app\"")
    }

    /// Its own session: no cache, no cookies, and nothing shared with the engines' requests.
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 30
        return URLSession(configuration: configuration)
    }()
}

/// Whoever does the work holds this lock, a file in Tokenmeter's folder: the service, or the app when it works
/// on its own. The other one sees it taken and stays out, so two never count the same requests or open the same
/// ports. The system lets go of it when the holder quits or crashes.
enum WorkLock {
    nonisolated(unsafe) private static var fd: Int32 = -1

    static var url: URL { AppPaths.support.appendingPathComponent("work.lock") }

    /// Takes the lock for this process; false when another process holds it.
    static func take() -> Bool {
        #if os(Windows)
        // Only the service runs on Windows: there is no app to share the work with.
        return true
        #else
        if fd >= 0 { return true }
        try? FileManager.default.createDirectory(at: AppPaths.support, withIntermediateDirectories: true)
        let opened = open(url.path, O_RDWR | O_CREAT, 0o644)
        guard opened >= 0 else { return true }
        guard flock(opened, LOCK_EX | LOCK_NB) == 0 else {
            close(opened)
            return false
        }
        fd = opened
        // Who holds it, for a person looking.
        _ = ftruncate(opened, 0)
        let line = "\(ProcessInfo.processInfo.processName) \(HostCalls.processID)\n"
        _ = line.withCString { write(opened, $0, strlen($0)) }
        return true
        #endif
    }

    /// Whether another process holds it now (without taking it).
    static var heldElsewhere: Bool {
        #if os(Windows)
        return false
        #else
        if fd >= 0 { return false }
        let opened = open(url.path, O_RDWR | O_CREAT, 0o644)
        guard opened >= 0 else { return false }
        defer { close(opened) }
        guard flock(opened, LOCK_EX | LOCK_NB) == 0 else { return true }
        flock(opened, LOCK_UN)
        return false
        #endif
    }

    /// Who holds it, as they wrote: "tokenmeter 4121".
    static var holder: String? {
        (try? String(contentsOf: url, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A store the app can show from the service.
@MainActor
protocol MirroredStore: AnyObject {
    associatedtype Mirror: Codable
    /// What the store holds now, for the app; with `since` (what the app already has, as the mirror said it last
    /// time), only what is newer where the store keeps a long history.
    func mirror(since: Double?) -> Mirror
    /// Takes the service's state in place of its own, and says what to ask `since` next time (nil: all of it).
    func adopt(_ mirror: Mirror) -> Double?
}

/// The parts of the app the service keeps, by name: `GET /mirror/<name>` on the service, read together by the app.
@MainActor
enum ServiceMirror {
    struct Part {
        let name: String
        /// The service's state as JSON, or what changed `since`.
        let encode: @MainActor (_ since: Double?) -> Data?
        /// Takes the JSON in the app; the `since` to ask next, or nil. False when it couldn't be read.
        let adopt: @MainActor (_ data: Data) -> (ok: Bool, since: Double?)
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return decoder
    }()

    static func part<Store: MirroredStore>(_ name: String, _ store: @escaping @MainActor () -> Store) -> Part {
        Part(name: name,
             encode: { since in try? encoder.encode(store().mirror(since: since)) },
             adopt: { data in
                 do {
                     let mirror = try decoder.decode(Store.Mirror.self, from: data)
                     return (true, store().adopt(mirror))
                 } catch {
                     FileHandle.standardError.write(Data("Background service: couldn't read \(name): \(error)\n".utf8))
                     return (false, nil)
                 }
             })
    }

    /// Every part, in the order the app takes them (the engines' servers first: the others refer to them).
    static var parts: [Part] {
        [
            part("monitor") { EngineMonitor.shared },
            part("machine") { MachineMonitor.shared },
            part("usage") { UsageStore.shared },
            part("ledger") { RequestLedger.shared },
            part("requests") { RequestLogStore.shared },
            part("proxies") { ProxyStore.shared },
            part("mcp-proxies") { MCPProxyStore.shared },
            part("reports") { AgentReportStore.shared },
            part("elsewhere") { ElsewhereStore.shared },
            part("replies") { AgentHistoryStore.shared },
            part("engines") { EngineConfigStore.shared },
            part("insights") { InsightStore.shared },
            part("forecasts") { ForecastStore.shared },
            part("markers") { MarkerStore.shared },
            part("doctor") { DoctorLog.shared },
            part("activity") { ActivityStore.shared },
            part("lab") { TuningLab.shared },
            part("bench") { BenchLab.shared },
            part("gizmo") { GizmoStore.shared },
            part("campus") { CampusStore.shared },
            part("room") { RoomRecorder.shared },
        ] + extraParts
    }

    /// Parts added by later stages (Insights, Gizmo, the Machine Room).
    static var extraParts: [Part] = []

    nonisolated static let path = "/mirror/"

    /// The service answers each part: `GET /mirror/<name>?since=<value>`. This machine's own programs only.
    static func register(route: (_ path: String, _ handler: @escaping @MainActor (_ query: String, _ local: Bool) -> LocalResponse) -> Void) {
        for part in parts {
            route(path + part.name) { query, local in
                guard local else { return .text("Other machines can read /status and /metrics only.\n", code: 403) }
                guard let data = part.encode(since(query)) else { return .text("Couldn't write \(part.name).\n", code: 500) }
                return LocalResponse(body: data)
            }
        }
    }

    /// The `since` of a query, such as "since=1763830000.5".
    nonisolated static func since(_ query: String) -> Double? {
        for item in query.split(separator: "&") where item.hasPrefix("since=") { return Double(item.dropFirst(6)) }
        return nil
    }
}

/// The app's side: one request held open on the service (`GET /feed`) for every part, answered when something
/// changed, and each changed part handed to its store.
@MainActor
final class ServiceClient: ObservableObject {
    static let shared = ServiceClient()

    /// Whether the last request got an answer; the window says so when it didn't.
    @Published private(set) var connected = false
    /// The service hasn't answered several times in a row: the window says so and offers to start it.
    @Published private(set) var failing = false
    /// When the service last answered.
    @Published private(set) var lastAnswer: Date?
    /// The version of the service that answers, asked once a minute: an update through the mesh replaces the
    /// service and not Tokenmeter.app, so it can be later than the app's own (`StatusReport.appVersion`).
    @Published private(set) var serviceVersion: String?
    private var versionAsked = Date.distantPast
    /// How many times each part was taken, for the footprint and the checks.
    private(set) var taken: [String: Int] = [:]

    private var task: Task<Void, Never>?
    private var hashes: [String: String] = [:]
    private var since: [String: Double] = [:]
    private var revision = -1
    /// Whether someone is looking (the window is on screen): the service keeps its quick pace only then.
    var isWatched: @MainActor () -> Bool = { true }

    private init() {}

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                guard let self else { return }
                if await self.round() {
                    failures = 0
                    if self.failing { self.failing = false }
                } else {
                    failures += 1
                    if failures >= 3, !self.failing { self.failing = true }
                    // Not answering: the service may be starting or restarting. Ask again soon, then less often.
                    try? await Task.sleep(nanoseconds: UInt64(min(10, Double(failures)) * 1_000_000_000))
                }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    /// The query of one feed request for these parts.
    nonisolated static func feedQuery(_ names: [String], hashes: [String: String], since: [String: Double], revision: Int,
                                      wait: Int, watched: Bool) -> String {
        var items: [String] = []
        for name in names {
            var path = ServiceMirror.path + name
            if let value = since[name] { path += "?since=\(value)" }
            items.append("p=" + (path.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? path))
            // A part asked `since` answers the same until a newer row arrives (then `since` moves too), so its
            // hash tells the service whether to send it, as for the others.
            items.append("h=" + (hashes[name] ?? ""))
        }
        items.append("r=\(revision)")
        items.append("wait=\(wait)")
        if !watched { items.append("watch=0") }
        return items.joined(separator: "&")
    }

    /// One feed request and what it brought; false when the service didn't answer.
    private func round() async -> Bool {
        let parts = ServiceMirror.parts
        let names = parts.map(\.name)
        let query = Self.feedQuery(names, hashes: hashes, since: since, revision: revision, wait: 10, watched: isWatched())
        guard let url = ServiceLink.url("/feed?" + query) else { return false }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "GET"
        let answer: (Data, URLResponse)
        do { answer = try await Self.load(request) } catch {
            connected = false
            return false
        }
        guard let response = answer.1 as? HTTPURLResponse else { return false }
        connected = true
        lastAnswer = Date()
        if Date().timeIntervalSince(versionAsked) > 60 {
            versionAsked = Date()
            Task {
                let version = await Task.detached { ServiceLink.serviceVersion() }.value
                if let version, !version.isEmpty, version != self.serviceVersion { self.serviceVersion = version }
            }
        }
        if response.statusCode == 204 { return true }
        guard response.statusCode == 200 else { return false }
        apply(answer.0, parts: parts)
        return true
    }

    /// Hands each changed part to its store.
    func apply(_ data: Data, parts: [ServiceMirror.Part]) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let value = object["revision"] as? Int { revision = value }
        for answer in object["answers"] as? [[String: Any]] ?? [] {
            guard let index = answer["index"] as? Int, parts.indices.contains(index), let body = answer["body"],
                  let json = try? JSONSerialization.data(withJSONObject: body) else { continue }
            let part = parts[index]
            let taken = part.adopt(json)
            guard taken.ok else { continue }
            hashes[part.name] = answer["hash"] as? String
            since[part.name] = taken.since
            self.taken[part.name, default: 0] += 1
        }
    }

    private nonisolated static func load(_ request: URLRequest) async throws -> (Data, URLResponse) {
        try await withCheckedThrowingContinuation { continuation in
            ServiceLink.session.dataTask(with: request) { data, response, error in
                if let data, let response { continuation.resume(returning: (data, response)) } else {
                    continuation.resume(throwing: error ?? URLError(.badServerResponse))
                }
            }.resume()
        }
    }
}

/// A long history ordered by time (every request, every agent reply), shown from the service without sending all
/// of it each time: the app reads its own copy from disk at launch, and the service sends the rows after a cutoff
/// a little before what the app has last seen, so rows changed or added late in that stretch arrive too.
struct TailMirror<Row: Codable & Equatable>: Codable {
    /// The app keeps its rows up to here and takes `rows` after it.
    var cutoff: Double
    var rows: [Row]
}

enum Tail {
    /// How far before the app's latest row the service starts again, in seconds.
    static let overlap: Double = 600

    static func mirror<Row>(_ rows: [Row], since: Double?, time: (Row) -> Double, now: Date = Date()) -> TailMirror<Row> {
        let cutoff = (since ?? now.timeIntervalSince1970) - overlap
        let start = rows.lastIndex { time($0) <= cutoff }.map { $0 + 1 } ?? 0
        return TailMirror(cutoff: cutoff, rows: Array(rows[start...]))
    }

    /// The rows with the service's tail in place of the app's own; nil when nothing changed.
    static func adopt<Row>(_ mirror: TailMirror<Row>, into rows: [Row], time: (Row) -> Double) -> [Row]? {
        let start = rows.lastIndex { time($0) <= mirror.cutoff }.map { $0 + 1 } ?? 0
        guard Array(rows[start...]) != mirror.rows else { return nil }
        var result = rows
        result.replaceSubrange(start..., with: mirror.rows)
        return result
    }

    /// What to ask `since` next: the newest row the app has, or the cutoff's own moment.
    static func next<Row>(_ rows: [Row], _ mirror: TailMirror<Row>, time: (Row) -> Double) -> Double {
        max(rows.last.map(time) ?? 0, mirror.cutoff + overlap)
    }
}

extension ServiceMirror {
    /// A change the app passes to the service, then the parts it touched read again at once, so the page shows
    /// the change (a new proxy's id, an engine saved) without waiting for the next feed answer. Nil when the
    /// service took it, else why not.
    @discardableResult
    static func change(_ method: String, _ path: String, json: [String: Any]? = nil, refresh names: [String]) -> String? {
        if let problem = ServiceLink.change(method, path, json: json) { return problem }
        refresh(names)
        return nil
    }

    /// Reads these parts from the service now, waiting for them.
    static func refresh(_ names: [String]) {
        let all = parts
        for name in names {
            guard let part = all.first(where: { $0.name == name }),
                  let answer = ServiceLink.request("GET", path + name), answer.code == 200 else { continue }
            _ = part.adopt(answer.body)
        }
    }
}

extension ServiceLink {
    /// The version of the Tokenmeter service answering on this machine, or nil when none does.
    static func serviceVersion() -> String? {
        guard let answer = request("GET", "/status?watch=0", timeout: 0.5), answer.code == 200,
              let object = try? JSONSerialization.jsonObject(with: answer.body) as? [String: Any],
              object["app"] as? String == "Tokenmeter" else { return nil }
        return object["version"] as? String ?? ""
    }
}
