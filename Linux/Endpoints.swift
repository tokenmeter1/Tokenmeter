#if os(Linux) || TOKENMETER_SERVICE
import Foundation

/// The routes of the service's local server. The Mac app has the same class over Network.framework
/// (App/StatusServer.swift); shared code adds its routes with `StatusEndpoint.shared.route`, so the service
/// opens one port.
@MainActor
final class StatusEndpoint {
    static let shared = StatusEndpoint()

    typealias Handler = @MainActor (LocalRequest) -> LocalResponse
    private var routes: [String: Handler] = [:]

    private init() {}

    /// Adds a route to the local server, such as `route("POST", "/v1/agent-reports") { request in … }`.
    func route(_ method: String, _ path: String, _ handler: @escaping Handler) {
        routes["\(method.uppercased()) \(path)"] = handler
    }

    /// What another machine may read once the endpoint is open to the network: the figures, as on the Mac.
    /// The usage history is answered only once it is shared in Settings (`SharedHistory`); the rest (saved
    /// engines' keys, settings, agents' projects) stays on this machine.
    static let sharedPaths: Set<String> = Set<String>(["/", "/status", "/metrics", SharedHistory.path, MachineHistory.path,
                                           SharedInsights.path, SharedRoom.path,
                                           // A member's question for another member; its handler checks the signature.
                                           MeshRoutes.relayPath,
                                           // What a machine being installed fetches; answered only while offered (MeshInstall).
                                           "/mesh/install.sh", "/mesh/package",
                                           // What members ask each other about updates; the handlers check the signature.
                                           "/mesh/update", "/mesh/update/package", "/mesh/tools/process",
                                           // Another member's Setup page and Models page; the handlers check the signature.
                                           "/mesh/setup/map", "/mesh/models",
                                           // Standard runs between members; the handlers check the signature.
                                           BenchMesh.path,
                                           // Asked for with the agents' key, which their handlers check.
                                           "/agents/setup.py", "/agents/kit"])
                                           // The web dashboard's files, so a browser that isn't paired yet gets the
                                           // sign-in page (they hold no figures; the pages behind it ask as a viewer).
                                           .union(ViewerLogic.webPaths)
    /// What another member of the mesh may also read when it signs the request: its own agents, which the Agents
    /// Live card and the Machine Room's agent houses show beside this machine's (`AgentLiveMesh`).
    static let memberPaths: Set<String> = ["/agents/live"]

    /// A request from another machine as the routes should see it: marked as a viewer's when a paired viewer
    /// signed it (or sent its cookie) for a page it may read, refused when a viewer asks for any other page. A
    /// client's own viewer mark is never kept. The server calls this before the feed, the relay or a route.
    func admit(_ asked: LocalRequest) -> (request: LocalRequest, refusal: LocalResponse?) {
        guard asked.headers[LocalServer.peerHeader] != "local" else { return (asked, nil) }
        var headers = asked.headers
        headers[ViewerLogic.viewerIDHeader] = nil
        switch Self.viewerCheck(asked) {
        case .refused(let response): return (asked, response)
        case .viewer(let id):
            headers[LocalServer.peerHeader] = "viewer"
            headers[ViewerLogic.viewerIDHeader] = id
        case .none: break
        }
        return (LocalRequest(method: asked.method, path: asked.path, query: asked.query, headers: headers, body: asked.body), nil)
    }

    /// As `respond(to:)`, with the work-history answers (the session list, a session, the tool stats, alike tasks)
    /// worked out on the history line: this line gathers what they are made from, is free while they are told, and
    /// takes the finished answer back.
    func answer(_ request: LocalRequest) async -> LocalResponse {
        guard request.method.uppercased() == "GET", ["local", "viewer"].contains(request.headers[LocalServer.peerHeader] ?? "") else {
            return respond(to: request)
        }
        guard TokenmeterService.historyPaths.contains(request.path) else {
            return await reaching(request.path + "?" + request.query, request) { self.respond(to: request) }
        }
        EngineMonitor.shared.noteAsked(request)
        var response = await historyAnswer(request)
        if response.headers[MeshLogic.idHeader] == nil { response.headers[MeshLogic.idHeader] = MeshStore.shared.state.machineID }
        return response
    }

    /// How far back, in seconds before now, an answer had this line read the request log and the agents' replies
    /// from the database, by path and query. The service holds only the last days of both in memory; a page that
    /// shows more (Performance over a month, a session of three weeks ago) has the rest read from the database.
    private var deepSpans: [String: (requests: Double?, replies: Double?)] = [:]

    /// `work`'s answer. The first time a question reaches back before what memory holds, this line reads the
    /// database for it itself (a fraction of a second) and notes how far; from then on the same question has that
    /// stretch read ahead on the history line, and this line only hands it over.
    private func reaching(_ key: String, _ request: LocalRequest, _ work: @escaping @MainActor () -> LocalResponse) async -> LocalResponse {
        let log = RequestLogStore.shared, agents = AgentHistoryStore.shared
        func noted(_ now: Double) {
            guard log.missed != nil || agents.missed != nil else { return }
            if deepSpans.count > 200 { deepSpans.removeAll() }
            // A little further than asked: a stretch that begins with a day grows until the day ends.
            let known = deepSpans[key]
            deepSpans[key] = (log.missed.map { now - $0 + 6 * 3600 } ?? known?.requests, agents.missed.map { now - $0 + 6 * 3600 } ?? known?.replies)
        }
        let now = Date().timeIntervalSince1970
        // (The Performance page's totals are kept running: once a stretch is counted, nothing old is read for it.)
        guard let span = deepSpans[key], !Self.countedAlready(request) else {
            log.missed = nil
            agents.missed = nil
            let response = work()
            noted(now)
            return response
        }
        return await HistoryWork.run {
            HistoryReach.lending(requests: span.requests.map { now - $0 }, replies: span.replies.map { now - $0 }) {
                let log = RequestLogStore.shared, agents = AgentHistoryStore.shared
                log.missed = nil
                agents.missed = nil
                let response = work()
                MainActor.assumeIsolated { StatusEndpoint.shared.widen(key, now: now) }
                return response
            }
        }
    }

    private static func countedAlready(_ request: LocalRequest) -> Bool {
        guard request.path == "/performance" else { return false }
        let range = request.value("range").flatMap(UsageRange.init(rawValue:)) ?? .last30Days
        let scope = MachineScope(request.value("machine"))
        // (As the route does: a server no longer in the log reads as all of them.)
        let server = request.value("server").flatMap { key in FleetStore.shared.requestServers(scope)[key] == nil ? nil : key }
        return PerformanceTally.ready(range: range, scope: scope, server: server)
    }

    /// Notes a question that reached further back than was read ahead for it.
    private func widen(_ key: String, now: Double) {
        let log = RequestLogStore.shared, agents = AgentHistoryStore.shared
        guard log.missed != nil || agents.missed != nil else { return }
        let known = deepSpans[key]
        deepSpans[key] = (log.missed.map { now - $0 + 6 * 3600 } ?? known?.requests, agents.missed.map { now - $0 + 6 * 3600 } ?? known?.replies)
    }

    /// One telling for each question at a time: a second reader of the same answer (the feed asks again every two
    /// seconds) waits for the first one's.
    private func historyAnswer(_ request: LocalRequest) async -> LocalResponse {
        let key = request.path + "?" + request.query
        if let working = historyTasks[key] { return await working.value }
        guard let work = TokenmeterService.historyWork(request) else { return respond(to: request) }
        let task = Task { await HistoryWork.run(work) }
        historyTasks[key] = task
        let response = await task.value
        historyTasks[key] = nil
        return response
    }

    func respond(to request: LocalRequest) -> LocalResponse {
        // The service has no window: it keeps its quick pace while the app, or another machine being looked at, asks.
        EngineMonitor.shared.noteAsked(request)
        // A change (a proxy added, a setting, an agent's report) shows in the feed at once, not after the pause.
        if request.method.uppercased() != "GET" { feedCache.removeAll() }
        if request.method.uppercased() == "GET", !["local", "viewer"].contains(request.headers[LocalServer.peerHeader] ?? ""),
           !Self.sharedPaths.contains(request.path),
           !(Self.memberPaths.contains(request.path) && MeshStore.shared.member(signing: request) != nil) {
            return .text("Other machines can read /status and /metrics only.\n", code: 403)
        }
        if let handler = routes["\(request.method.uppercased()) \(request.path)"] {
            // Every answer says which machine gave it, so a member knows whom an address reached.
            var response = handler(request)
            if response.headers[MeshLogic.idHeader] == nil { response.headers[MeshLogic.idHeader] = MeshStore.shared.state.machineID }
            return response
        }
        let known = routes.keys.contains { $0.hasSuffix(" " + request.path) }
        return known ? .text("That method isn't answered here.\n", code: 405) : .text("Not found. Try /status or /metrics.\n", code: 404)
    }

    enum ViewerCheck {
        /// Not a viewer's request (or one this check leaves to the routes, such as pairing).
        case none
        /// A viewer's GET of a page it may read.
        case viewer(String)
        case refused(LocalResponse)
    }

    /// Whether a request from another machine comes from a paired viewer, and may be answered. A viewer reads the
    /// pages in `ViewerLogic.paths` and nothing else; whatever else it sends goes on as any other machine's
    /// would, and is refused by the routes that change things.
    static func viewerCheck(_ request: LocalRequest) -> ViewerCheck {
        let claims = request.headers[ViewerLogic.viewerHeader] != nil || ViewerLogic.cookieValue(request.headers["cookie"]) != nil
        guard claims, request.method.uppercased() == "GET" else { return .none }
        guard let viewer = MeshStore.shared.viewer(for: request) else {
            // A signature that doesn't hold is refused; a stale cookie is left alone, so the shared pages still answer.
            if request.headers[ViewerLogic.viewerHeader] != nil { return .refused(.text("This viewer isn't paired with the mesh (any more).\n", code: 403)) }
            return .none
        }
        guard ViewerLogic.mayRead(request.path), request.path != "/feed" || ViewerLogic.mayFeed(request.query) else {
            return .refused(.text("Viewers can read the mesh's pages only.\n", code: 403))
        }
        return .viewer(viewer.id)
    }

    // MARK: The feed

    /// The longest a feed request is held, in seconds.
    static let feedWait = 10.0
    /// `GET /feed`: several of this service's answers in one request, and only the ones that changed. The app
    /// read each on a timer of its own (twenty requests every ten seconds on the Monitor page, each the whole
    /// answer); with the feed it asks once and is told when there is something new.
    ///
    /// The query lists what to read as `p=` (a GET path of this service with its query, percent-encoded), each
    /// followed in the same order by `h=` (the hash the reader got for it last time, empty at first), then `r=`
    /// (the revision it saw last), `wait=` (seconds to hold the request for news, 10 at most) and `watch=0` as on
    /// `/status`. The answer is `{"revision": n, "answers": [{"index": i, "hash": "…", "body": …}]}` with the
    /// answers that changed, or 204 when nothing did in that time. For this machine's own programs only.
    func feed(_ request: LocalRequest) async -> LocalResponse {
        // A viewer's feed got here only with pages it may read inside (`viewerCheck`).
        guard ["local", "viewer"].contains(request.headers[LocalServer.peerHeader] ?? "") else {
            return .text("Other machines can read /status and /metrics only.\n", code: 403)
        }
        var paths: [String] = [], have: [String] = []
        for item in request.query.split(separator: "&") {
            let parts = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let value = String(parts[1]).removingPercentEncoding ?? String(parts[1])
            if parts[0] == "p" { paths.append(value) } else if parts[0] == "h" { have.append(value) }
        }
        guard !paths.isEmpty, paths.count <= 32 else { return .text("Name 1 to 32 paths as p=.\n", code: 400) }
        let wait = min(Self.feedWait, max(0, request.value("wait").flatMap(Double.init) ?? 0))
        let watching = !request.has(query: "watch=0")
        let monitor = EngineMonitor.shared
        let deadline = Date().addingTimeInterval(wait)
        // A reader that has seen this revision waits for the next; one that is behind is answered at once.
        // The monitor's revision moves with every sample it takes (two seconds apart while someone watches or a
        // server is up, ten otherwise), and that is when the answers are looked at again.
        var seen = request.value("r").flatMap(Int.init) ?? -1
        while true {
            if watching { monitor.noteWatched() }
            let now = Date()
            if monitor.revision != seen {
                seen = monitor.revision
                if let body = Self.feedBody(await answers(paths, request: request), have: have, revision: seen) {
                    return LocalResponse(body: body)
                }
            }
            if now >= deadline { return LocalResponse(code: 204) }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    /// The answers of the slower pages, by full path, kept for `feedSlowEvery`. Emptied by any change.
    private var feedCache: [String: (body: Data?, at: Date)] = [:]
    /// The work-history answers being worked out now, by path and query (`historyAnswer`).
    private var historyTasks: [String: Task<LocalResponse, Never>] = [:]
    /// How long the answer of a page that changes slowly stands in the feed.
    nonisolated static let feedSlowEvery: TimeInterval = 10
    /// The paths answered anew at every sample: what the Monitor, the Machine Room and the charts show live.
    nonisolated static let feedLivePaths: Set<String> = [
        "/status", "/monitor", "/servers", "/server", "/gpu", "/river", "/room/campus", "/agents", "/agents/live",
        ServiceMirror.path + "monitor", ServiceMirror.path + "machine", ServiceMirror.path + "campus",
        ServiceMirror.path + "activity", ServiceMirror.path + "reports", ServiceMirror.path + "requests",
        ServiceMirror.path + "ledger",
    ]

    /// How long a path's answer may stand in the feed before it is worked out again: 0 for the live ones. The
    /// others (usage, insights, forecasts, Gizmo, the Lab, the Mesh…) were worked out and encoded at every
    /// sample, every two seconds while a window watched, for answers that change every few minutes.
    nonisolated static func feedKeep(_ path: String) -> TimeInterval {
        let bare = String(path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        return feedLivePaths.contains(bare) ? 0 : feedSlowEvery
    }

    /// Each path's answer as its own route gives it now (or, for a slower one, as it gave it within the last few
    /// seconds); nil for one that isn't a GET answered with JSON.
    private func answers(_ paths: [String], request: LocalRequest, now: Date = Date()) async -> [Data?] {
        var found: [Data?] = []
        for full in paths {
            let keep = Self.feedKeep(full)
            if keep > 0, let kept = feedCache[full], now.timeIntervalSince(kept.at) >= 0, now.timeIntervalSince(kept.at) < keep {
                found.append(kept.body)
                continue
            }
            let parts = full.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
            let path = String(parts.first ?? "")
            guard path != "/feed", let handler = routes["GET \(path)"] else { found.append(nil); continue }
            let asked = LocalRequest(method: "GET", path: path, query: parts.count > 1 ? String(parts[1]) : "",
                                     headers: request.headers, body: Data())
            // The work-history answers are told on the history line; this line goes on meanwhile.
            // Others may reach back before what memory holds: that stretch is read ahead, off this line (`reaching`).
            let answer = TokenmeterService.historyPaths.contains(path) ? await historyAnswer(asked)
                : await reaching(full, asked) { handler(asked) }
            let body = answer.code == 200 && answer.type.hasPrefix("application/json") && !answer.body.isEmpty ? answer.body : nil
            if keep > 0 {
                if feedCache.count > 64 { feedCache.removeAll() }
                feedCache[full] = (body, Date())
            }
            found.append(body)
        }
        return found
    }

    /// The feed's answer: the answers whose hash isn't the one the reader has, or nil when there is none.
    nonisolated static func feedBody(_ answers: [Data?], have: [String], revision: Int) -> Data? {
        var body = Data("{\"revision\":\(revision),\"answers\":[".utf8)
        var changed = 0
        for (index, answer) in answers.enumerated() {
            guard let answer else { continue }
            let hash = feedHash(answer)
            if index < have.count, have[index] == hash { continue }
            if changed > 0 { body.append(UInt8(ascii: ",")) }
            body.append(Data("{\"index\":\(index),\"hash\":\"\(hash)\",\"body\":".utf8))
            body.append(answer)
            body.append(UInt8(ascii: "}"))
            changed += 1
        }
        guard changed > 0 else { return nil }
        body.append(Data("]}".utf8))
        return body
    }

    /// A short name for an answer's bytes (FNV-1a), so a reader can say which one it has.
    nonisolated static func feedHash(_ data: Data) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return String(hash, radix: 16)
    }
}

extension LocalRequest {
    /// A query item's value, decoded; nil when it isn't there.
    func value(_ name: String) -> String? {
        for item in query.split(separator: "&") {
            let parts = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0] == name else { continue }
            return String(parts[1]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String(parts[1])
        }
        return nil
    }

    /// The body as a JSON object; empty when it isn't one.
    var fields: [String: Any] { ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any]) ?? [:] }
}

/// What the KDE app's Settings, Performance, Usage and Gizmo pages ask the service: the features the Mac app
/// keeps in its own window. Everything that changes a setting is answered to this machine only.
extension TokenmeterService {
    @MainActor static func registerFeatureRoutes() {
        let endpoint = StatusEndpoint.shared

        // Insights: what Tokenmeter noticed, the models still learning their normal, and the sensitivity.
        // Times are ISO 8601, as in `GET /status`.
        func insights() -> LocalResponse {
            LocalResponse(body: (try? StatusReport.encode(InsightsReport.current())) ?? Data("{}".utf8))
        }
        endpoint.route("GET", "/insights") { _ in insights() }
        endpoint.route("POST", "/insights/normal") { request in
            if let refusal = refusal(request) { return refusal }
            guard let id = request.fields["id"] as? String, InsightStore.shared.markNormal(id) else {
                return .text("Send JSON with the id of an open finding.\n", code: 400)
            }
            return insights()
        }
        endpoint.route("POST", "/insights/sensitivity") { request in
            if let refusal = refusal(request) { return refusal }
            guard let level = (request.fields["level"] as? String).flatMap(InsightSensitivity.init(rawValue:)) else {
                return .text("Send JSON with level: conservative, normal or aggressive.\n", code: 400)
            }
            Prefs.defaults.set(level.rawValue, forKey: InsightSensitivity.key)
            Prefs.defaults.synchronize()
            return insights()
        }
        // History: every finding's moments and every change seen (restarts, new versions, context sizes, models
        // loaded for the first time, machines that stopped answering), newest first, and how long it is kept.
        func history() -> LocalResponse {
            LocalResponse(body: (try? StatusReport.encode(InsightsHistory.current())) ?? Data("{}".utf8))
        }
        endpoint.route("GET", "/insights/history") { _ in history() }
        // Visibility: how much of each engine, here and on the connected machines, Tokenmeter can see.
        endpoint.route("GET", "/insights/visibility") { _ in
            LocalResponse(body: (try? StatusReport.encode(Visibility.current())) ?? Data("{}".utf8))
        }
        // Topology: who talks to what, as observed in the last day, and how each line is known.
        endpoint.route("GET", "/topology") { _ in
            LocalResponse(body: (try? StatusReport.encode(Topology.current())) ?? Data("{}".utf8))
        }
        endpoint.route("POST", "/insights/retention") { request in
            if let refusal = refusal(request) { return refusal }
            guard let days = JSONValue.int(request.fields["days"]), InsightStore.shared.setRetention(days) else {
                return .text("Send JSON with days: 30, 90, 180 or 365.\n", code: 400)
            }
            Prefs.defaults.synchronize()
            return history()
        }

        endpoint.route("GET", "/settings") { _ in json(SettingsAnswer()) }
        endpoint.route("POST", "/settings") { request in
            if let refusal = refusal(request) { return refusal }
            let fields = request.fields
            // The alerts' own settings (also what another member of the mesh changes here: Linux/AlertRoutes.swift).
            if let problem = AlertRoutes.applySettings(fields) { return .text(problem + "\n", code: 400) }
            Prefs.defaults.synchronize()
            if let on = fields["shareStatus"] as? Bool { setSharing(on) }
            if let days = JSONValue.int(fields["machineHistoryDays"]) { MachineHistoryLength.set(days) }
            if let on = fields["shareHistory"] as? Bool {
                Prefs.defaults.set(on, forKey: SharedHistory.key)
                Prefs.defaults.synchronize()
            }
            if let on = fields["meshDiscovery"] as? Bool {
                Prefs.defaults.set(on, forKey: MeshDiscovery.key)
                Prefs.defaults.synchronize()
            }
            if let on = fields["meshInvitations"] as? Bool {
                Prefs.defaults.set(on, forKey: MeshStore.invitationsKey)
                Prefs.defaults.synchronize()
            }
            return json(SettingsAnswer())
        }
        // Settings › Alerts › On Your Phone: sends a test alert to the ntfy topic now. The answer ({"sending": true})
        // comes at once; what ntfy said shows in `GET /settings` as alertNtfyStatus a moment later.
        // With {"channel": "<id or name>"} it tests that channel instead; its answer shows in that channel's status.
        endpoint.route("POST", "/alerts/test") { request in
            if let refusal = refusal(request) { return refusal }
            if let problem = AlertRoutes.test(request.fields) { return .text(problem.text + "\n", code: problem.code) }
            return json(["sending": true])
        }
        // Settings › Alerts › Where Alerts Go: {"action": "add", "kind": "email" | "webhook" | "pushover" | "gotify", …},
        // {"action": "update", "id": …, "name"?, "minSeverity"?, "quietFrom"?, "quietTo"?, "secret"?} ("ntfy" for
        // the phone's topic), or {"action": "remove", "id": …}. Answers with the channels as GET /settings lists them.
        endpoint.route("POST", "/alerts/channels") { request in
            if let refusal = refusal(request) { return refusal }
            let problem = AlertRoutes.applyChannels(request.fields, body: request.body)
            if let problem { return .text(problem + "\n", code: 400) }
            return json(SettingsAnswer())
        }
        // The last 30 days of alerts, newest first: what each said, about which machine, and what each channel answered.
        endpoint.route("GET", "/alerts/log") { request in
            let limit = request.value("limit").flatMap(Int.init).map { min(max($0, 1), AlertLog.keepAtMost) } ?? 200
            return json(AlertLogAnswer(entries: AlertLog.shared.recent(limit).map(AlertLogAnswer.Row.init), sender: AlertCenter.shared.sender,
                                       limit: AlertThrottle.limit.text, channels: AlertChannels.names))
        }
        // A new private topic on ntfy.sh to fill in (nothing is sent).
        endpoint.route("GET", "/alerts/new-topic") { _ in json(["address": PhoneAlerts.newTopic()]) }

        // Welcome: what Tokenmeter is for and its five steps (see SetupChecklist). The window passes `login=1` or `login=0`
        // when it knows better than the files whether the service starts at login (it asks systemd itself).
        endpoint.route("GET", "/setup") { request in
            json(SetupChecklist.current(platform: TokenmeterService.setupPlatform, startsAtLogin: request.value("login").map { $0 == "1" } ?? TokenmeterService.startsAtLogin(),
                                        found: MeshRoutes.MeshAnswer().found.map(\.name)))
        }
        // {"shown": false} closes it (its Close button), {"shown": true} brings it back (Settings, the command palette).
        endpoint.route("POST", "/setup") { request in
            if let refusal = refusal(request) { return refusal }
            guard let shown = request.fields["shown"] as? Bool else { return .text("Send JSON with shown: true or false.\n", code: 400) }
            SetupChecklist.show(shown)
            Prefs.defaults.synchronize()
            return json(SetupChecklist.current(platform: TokenmeterService.setupPlatform, startsAtLogin: request.value("login").map { $0 == "1" } ?? TokenmeterService.startsAtLogin(),
                                        found: MeshRoutes.MeshAnswer().found.map(\.name)))
        }
        // The history database: how large it is, what it holds, and the files set aside when they were moved into it.
        endpoint.route("GET", "/storage") { _ in json(StorageAnswer()) }
        endpoint.route("POST", "/storage") { request in
            if let refusal = refusal(request) { return refusal }
            let fields = request.fields
            var understood = false
            if let remove = fields["remove"] as? String {
                guard remove == Database.backupFolder else { return .text("Only \"\(Database.backupFolder)\" can be removed.\n", code: 400) }
                guard let database = Database.shared, !HistoryMove.reading else {
                    return .text("The history is still being moved in. Try again in a moment.\n", code: 409)
                }
                HistoryMove.removeAside(in: database)
                understood = true
            }
            if let keep = fields["keep"] as? [String: Any] {
                for length in HistoryLength.allCases {
                    guard let days = JSONValue.int(keep[length.rawValue]) else { continue }
                    guard length.range.contains(days) else {
                        return .text("\(length.rawValue) are kept \(length.range.lowerBound) to \(length.range.upperBound) days.\n", code: 400)
                    }
                    length.set(days)
                    understood = true
                }
                // What is now too old goes at the next hourly tidy, so a slip of the hand in Settings can be put
                // right; with "now" (`tokenmeter storage keep`) it goes at once.
                if fields["now"] as? Bool == true {
                    RequestLogStore.shared.shorten()
                    AgentHistoryStore.shared.shorten()
                }
            }
            if let export = fields["export"] as? [String: Any] {
                let kind = export["kind"] as? String ?? "", format = export["format"] as? String ?? "csv"
                guard !HistoryMove.pending else { return .text("The history is still being read. Try again in a moment.\n", code: 409) }
                guard StorageExport.start(kind: kind, format: format) != nil else {
                    return .text("Export takes a kind (\(StorageExport.kinds.joined(separator: ", "))) and, but for everything, a format (\(StorageExport.formats.joined(separator: " or "))).\n", code: 400)
                }
                understood = true
            }
            guard understood else {
                return .text("Send {\"remove\": \"\(Database.backupFolder)\"}, {\"keep\": {\"requests\": days, \"replies\": days}, \"now\": true} or {\"export\": {\"kind\": …, \"format\": …}}.\n", code: 400)
            }
            return json(StorageAnswer())
        }
        // What each page says when it has nothing, and the buttons that lead to what would fill it (see EmptyPages).
        endpoint.route("GET", "/empty") { _ in json(EmptyPages.current(platform: TokenmeterService.setupPlatform)) }
        // The command palette's matches for what was typed (`q`), best first in each section (see CommandPalette).
        endpoint.route("GET", "/palette") { request in
            json(PaletteAnswer(items: CommandPalette.search(request.value("q") ?? "", platform: TokenmeterService.palettePlatform)))
        }
        // Settings' search field: the settings matching `q`, best first, each with its section (see SettingsIndex).
        endpoint.route("GET", "/settings/search") { request in
            json(SettingsSearchAnswer(entries: SettingsIndex.search(request.value("q") ?? "", platform: TokenmeterService.palettePlatform)))
        }

        // The MCP Proxy: `GET` lists them, `POST {"name", "url", "listenPort"?, "network"?}` puts one in front of an
        // MCP server (a free port from 9100 when none is given), `POST …/network` and `…/port` change one, `DELETE
        // ?id=` takes it away.
        endpoint.route("GET", "/mcp-proxies") { _ in json(MCPProxiesAnswer()) }
        endpoint.route("POST", "/mcp-proxies") { request in
            if let refusal = refusal(request) { return refusal }
            let fields = request.fields, store = MCPProxyStore.shared
            guard let name = fields["name"] as? String, let url = fields["url"] as? String else {
                return .text("Send JSON with the server's name and url, and a listenPort if you want a certain one.\n", code: 400)
            }
            guard let port = JSONValue.int(fields["listenPort"]) ?? store.freePort() else {
                return .text("No free port was found for an MCP Proxy.\n", code: 400)
            }
            if let problem = store.add(name: name, listenPort: port, url: url, network: fields["network"] as? Bool ?? false) {
                return .text(problem + "\n", code: 400)
            }
            return json(MCPProxiesAnswer())
        }
        endpoint.route("POST", "/mcp-proxies/network") { request in
            if let refusal = refusal(request) { return refusal }
            let fields = request.fields
            guard let id = (fields["id"] as? String).flatMap(UUID.init(uuidString:)), let network = fields["network"] as? Bool else {
                return .text("Send JSON with an MCP Proxy's id and network (true or false).\n", code: 400)
            }
            MCPProxyStore.shared.setNetwork(id, network)
            return json(MCPProxiesAnswer())
        }
        endpoint.route("POST", "/mcp-proxies/port") { request in
            if let refusal = refusal(request) { return refusal }
            let fields = request.fields
            guard let id = (fields["id"] as? String).flatMap(UUID.init(uuidString:)), let port = JSONValue.int(fields["listenPort"]) else {
                return .text("Send JSON with an MCP Proxy's id and listenPort.\n", code: 400)
            }
            if let problem = MCPProxyStore.shared.move(id, to: port) { return .text(problem + "\n", code: 400) }
            return json(MCPProxiesAnswer())
        }
        // The MCP servers in the agents' settings files on this machine, and putting one behind the MCP Proxy
        // (or taking it out again): {"file": "~/.copilot/mcp-config.json", "server": "search", "on": true}.
        endpoint.route("GET", "/mcp-proxies/settings") { _ in json(MCPSettingsAnswer()) }
        endpoint.route("POST", "/mcp-proxies/rewire") { request in
            if let refusal = refusal(request) { return refusal }
            let fields = request.fields
            guard let file = fields["file"] as? String, let server = fields["server"] as? String, let on = fields["on"] as? Bool else {
                return .text("Send JSON with file, server and on (true or false).\n", code: 400)
            }
            if let problem = MCPProxyStore.shared.rewire(path: file, server: server, on: on) { return .text(problem + "\n", code: 400) }
            return json(MCPSettingsAnswer())
        }
        endpoint.route("DELETE", "/mcp-proxies") { request in
            if let refusal = refusal(request) { return refusal }
            guard let id = request.value("id").flatMap(UUID.init(uuidString:)),
                  MCPProxyStore.shared.routes.contains(where: { $0.id == id }) else { return .text("No MCP Proxy has that id.\n", code: 404) }
            MCPProxyStore.shared.remove(id)
            return json(MCPProxiesAnswer())
        }

        endpoint.route("GET", "/proxies") { _ in json(ProxiesAnswer()) }
        endpoint.route("POST", "/proxies") { request in
            if let refusal = refusal(request) { return refusal }
            let fields = request.fields
            guard let port = JSONValue.int(fields["listenPort"]), let target = fields["target"] as? String else {
                return .text("Send JSON with listenPort and target (host:port).\n", code: 400)
            }
            let network = fields["network"] as? Bool ?? false
            if let problem = ProxyStore.shared.add(listenPort: port, target: target, network: network) { return .text(problem + "\n", code: 400) }
            return json(ProxiesAnswer())
        }
        // Opens a proxy to Docker, VMs and the local network, or back to this machine only: {"id": …, "network": true}.
        endpoint.route("POST", "/proxies/network") { request in
            if let refusal = refusal(request) { return refusal }
            let fields = request.fields
            guard let id = (fields["id"] as? String).flatMap(UUID.init(uuidString:)), let network = fields["network"] as? Bool,
                  ProxyStore.shared.routes.contains(where: { $0.id == id }) else {
                return .text("Send JSON with an Engine Proxy's id and network (true or false).\n", code: 400)
            }
            ProxyStore.shared.setNetwork(id, network)
            return json(ProxiesAnswer())
        }
        // Moves a proxy to another listen port, such as the free one its problem offers: {"id": …, "listenPort": 9001}.
        endpoint.route("POST", "/proxies/port") { request in
            if let refusal = refusal(request) { return refusal }
            let fields = request.fields
            guard let id = (fields["id"] as? String).flatMap(UUID.init(uuidString:)), let port = JSONValue.int(fields["listenPort"]) else {
                return .text("Send JSON with an Engine Proxy's id and listenPort.\n", code: 400)
            }
            if let problem = ProxyStore.shared.move(id, to: port) { return .text(problem + "\n", code: 400) }
            return json(ProxiesAnswer())
        }
        endpoint.route("DELETE", "/proxies") { request in
            if let refusal = refusal(request) { return refusal }
            guard let id = request.value("id").flatMap(UUID.init(uuidString:)),
                  ProxyStore.shared.routes.contains(where: { $0.id == id }) else { return .text("No Engine Proxy has that id.\n", code: 404) }
            ProxyStore.shared.remove(id)
            return json(ProxiesAnswer())
        }

        endpoint.route("GET", "/agents") { _ in json(AgentsAnswer()) }
        // What coding agents are running now: tool calls and model requests, each tool late past its usual time.
        // `own=1`: this machine's agents only, as another member asks for them; else every member's.
        endpoint.route("GET", "/agents/live") { request in
            // Another member is given this machine's own agents only, never what this machine was given.
            let own = request.query.split(separator: "&").contains("own=1") || !["local", "viewer"].contains(request.headers[LocalServer.peerHeader] ?? "")
            return LocalResponse(body: (try? StatusReport.encode(AgentLiveSource.answer(everywhere: !own))) ?? Data("{}".utf8))
        }
        // Connect an Agent: the model's address from where the agent runs, and the live checks.
        // ?agent=<id>&place=<here|docker|remote>&server=<id>&opened=<seconds since 1970>
        endpoint.route("GET", "/agents/connect") { request in
            if let refusal = refusal(request) { return refusal }
            return json(ConnectAnswer(agent: request.value("agent") ?? "", place: AgentConnect.Place(rawValue: request.value("place") ?? "") ?? .here,
                                      server: request.value("server") ?? "", opened: request.value("opened").flatMap(Double.init) ?? Date().timeIntervalSince1970))
        }
        endpoint.route("POST", "/agents") { request in
            if let refusal = refusal(request) { return refusal }
            let fields = request.fields
            switch fields["action"] as? String {
            case "forget":
                ElsewhereStore.shared.forget(fields["id"] as? String ?? "")
                return json(AgentsAnswer())
            case "network":
                // Reports from other machines, with the key; the endpoint opens to the network for them.
                let on = fields["on"] as? Bool ?? false
                AgentNetwork.accepting = on
                if on && !sharing { setSharing(true) }
                return json(AgentsAnswer())
            case "newKey":
                AgentNetwork.newKey()
                return json(AgentsAnswer())
            case "openToGuests":
                // Tokenmeter's proxy in front of a model that answers this machine only, opened to containers and VMs.
                guard let port = JSONValue.int(fields["port"]), let opened = AgentConnect.openToGuests(port: port) else {
                    return .text("No free port was found for an Engine Proxy in front of that model.\n", code: 400)
                }
                struct Opened: Encodable { let id: String, created: Bool }
                return json(Opened(id: opened.id, created: opened.created))
            case "undoOpen":
                AgentConnect.undoOpen(id: fields["proxy"] as? String ?? "", created: fields["created"] as? Bool ?? false)
                return json(AgentsAnswer())
            default: break
            }
            guard let reporter = AgentReporter.all.first(where: { $0.id == fields["id"] as? String }) else {
                return .text("No agent has that id.\n", code: 404)
            }
            do {
                switch fields["action"] as? String {
                case "install": try reporter.install()
                case "remove": try reporter.remove()
                case "locate":
                    // A folder chosen for the agent; an empty one goes back to the usual folder.
                    let folder = (fields["folder"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let path = (folder as NSString).expandingTildeInPath
                    var isFolder: ObjCBool = false
                    if !folder.isEmpty, !FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) || !isFolder.boolValue {
                        return .text("There is no folder at \(folder).\n", code: 400)
                    }
                    AgentFolders.choose(folder, for: reporter.id)
                default: return .text("The action is install, remove, locate or forget.\n", code: 400)
                }
            } catch {
                return .text("\(error.localizedDescription)\n", code: 400)
            }
            return json(AgentsAnswer())
        }

        endpoint.route("GET", "/performance") { request in
            let range = request.value("range").flatMap(UsageRange.init(rawValue:)) ?? .last30Days
            return json(PerformanceAnswer(range: range, scope: MachineScope(request.value("machine")),
                                          server: request.value("server").flatMap { $0.isEmpty ? nil : $0 }))
        }

        endpoint.route("GET", "/costs") { request in
            // Prices are fetched when the Usage page first asks, and again once they are a day old.
            Task { await CloudPrices.shared.refreshIfStale() }
            let range = request.value("range").flatMap(UsageRange.init(rawValue:)) ?? .all
            return json(CostsAnswer(range: range, server: request.value("server"), scope: MachineScope(request.value("machine"))))
        }
        endpoint.route("GET", "/costs/models") { request in
            let found = CloudPrices.shared.search(request.value("q") ?? "").prefix(60).map(PricedModel.init)
            return json(ModelsAnswer(models: Array(found), count: CloudPrices.shared.models.count))
        }
        endpoint.route("POST", "/costs") { request in
            if let refusal = refusal(request) { return refusal }
            let fields = request.fields
            if let model = fields["model"] as? String, !model.isEmpty {
                Prefs.defaults.set(model, forKey: costModelKey)
                Prefs.defaults.synchronize()
            }
            if fields["refresh"] as? Bool == true { Task { await CloudPrices.shared.refresh() } }
            return LocalResponse(code: 204, type: "text/plain; charset=utf-8")
        }

        endpoint.route("GET", "/gizmo") { _ in json(GizmoAnswer()) }
        // The machine room: every server as a room, for the KDE app to animate.
        endpoint.route("GET", "/room") { _ in json(MachineRoom.current) }
        // The campus: the same machines and engines as facilities, each figure saying whether it may be drawn,
        // with what just happened and the activity feed. The redesigned page reads this.
        endpoint.route("GET", "/room/campus") { request in
            // `?at=` (seconds since 1970) asks for the room as it was at a moment of the last day.
            json(CampusAnswer(at: request.value("at").flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }))
        }
        // The campus as its owner arranged it: `{"move": id, "onto": id}` makes two connected machines, or two
        // buildings on one machine, trade places (with `at` when the page shows a recorded moment), and
        // `{"reset": true}` puts the campus back as the monitor lists it.
        endpoint.route("POST", "/room/layout") { request in
            if let refusal = refusal(request) { return refusal }
            let fields = request.fields, layout = RoomLayoutStore.shared
            if fields["reset"] as? Bool == true {
                layout.reset()
                return json(["arranged": false])
            }
            guard let id = fields["move"] as? String, let target = fields["onto"] as? String else {
                return .text("Send move and onto, or reset.\n", code: 400)
            }
            let campus = ((fields["at"] as? NSNumber)?.doubleValue).map {
                RoomReplayStore.shared.moment(at: Date(timeIntervalSince1970: $0), now: Date()).state
            } ?? CampusStore.shared.current()
            guard layout.move(id, onto: target, in: campus) else {
                return .text("Those two can't trade places: this machine stays in front, and a building stays on its own machine.\n", code: 400)
            }
            return json(["arranged": layout.isArranged])
        }
        // The campus as it was: the recorded frames of a span, for the replay.
        endpoint.route("GET", "/room/history") { request in
            let minutes = request.value("minutes").flatMap(Double.init) ?? 60
            let span = min(max(minutes, 1), Double(RoomRecorder.keepDays) * 24 * 60)
            let now = Date()
            return json(ReplayAnswer(from: now.addingTimeInterval(-span * 60), to: now))
        }
        endpoint.route("POST", "/gizmo") { request in
            if let refusal = refusal(request) { return refusal }
            let fields = request.fields, gizmo = GizmoStore.shared
            let value = fields["value"] as? String ?? ""
            switch fields["action"] as? String {
            case "open": gizmo.pageOpened()
            case "close": gizmo.pageClosed()
            case "seen": gizmo.markAllSeen()
            case "wear":
                guard let accessory = GizmoAccessory(rawValue: value), gizmo.unlockedAccessories.contains(value) else {
                    return .text("That accessory isn't unlocked.\n", code: 400)
                }
                gizmo.toggle(accessory)
            case "preset":
                guard let preset = GizmoEconomy.Preset(rawValue: value) else { return .text("No such economy.\n", code: 400) }
                gizmo.setPreset(preset)
            case "recalibrate": gizmo.recalibrate()
            case "humor":
                guard let humor = GizmoPersonality.HumorSetting(rawValue: value) else { return .text("No such humor.\n", code: 400) }
                gizmo.setHumor(humor)
            case "notify": gizmo.setNotify(fields["value"] as? Bool ?? false)
            case "drill":
                // One of the incident drills solved in this machine's own window (the KDE app or the Mac's).
                guard let solved = fields["value"] as? [String: Any], let id = solved["id"] as? String, Drills.pack(id) != nil,
                      let seconds = (solved["seconds"] as? NSNumber)?.doubleValue else {
                    return .text("A solved drill is {\"id\", \"seconds\", \"pinned\"}.\n", code: 400)
                }
                gizmo.solveDrill(id, seconds: seconds, pinned: solved["pinned"] as? Bool ?? false)
            case "reset": gizmo.reset()
            case "presence":
                guard let presence = GizmoPresence(rawValue: value) else { return .text("Presence is chatty, helpful, quiet or off.\n", code: 400) }
                gizmo.setPresence(presence)
            case let action? where gizmo.guide(action, value): break
            default: return .text("The action is open, close, seen, wear, preset, recalibrate, humor, notify, drill, reset, presence, mutePage, unmutePage, unmuteAll, snooze, unsnooze, dismiss, explained, tour, tourSkip or ask.\n", code: 400)
            }
            return json(GizmoAnswer())
        }
        // Gizmo as a guide on every page. A page that opens asks once (`{"page": "monitor"}`): the answer says
        // whether Gizmo pops up there and with what, and remembers that he did. Clicking him, Quiet's count and
        // the web viewer read the notes without popping up.
        endpoint.route("POST", "/gizmo/guide") { request in
            if let refusal = refusal(request) { return refusal }
            guard let page = request.fields["page"] as? String else { return .text("Send the page that opened: {\"page\": \"monitor\"}.\n", code: 400) }
            let pop = GizmoStore.shared.guideOpened(page)
            return json(GuideAnswer(page: page, pop: pop))
        }
        endpoint.route("GET", "/gizmo/notes") { request in
            json(GuideAnswer(page: request.value("page") ?? "monitor", pop: nil))
        }
        // Explain mode: what a figure is, and what Gizmo knows about it now (`?figure=monitor.gpu`).
        endpoint.route("GET", "/gizmo/explain") { request in
            guard let id = request.value("figure"), let figure = GizmoGlossary.figure(id) else {
                return .text("No such figure. GET /gizmo/glossary lists them.\n", code: 404)
            }
            let notes = GizmoStore.shared.guideNotes(figure.page)
            return json(GizmoGuide.explain(id, notes: notes))
        }
        // Ask Gizmo: `{"page": "usage", "question": "..."}` starts an answer by a model on this machine's servers (only
        // when switched on); GET says how it is going and gives the latest answer.
        endpoint.route("POST", "/gizmo/ask") { request in
            if let refusal = refusal(request) { return refusal }
            let page = request.fields["page"] as? String ?? "monitor", question = request.fields["question"] as? String ?? ""
            if let problem = GizmoAsker.shared.ask(page: page, question: question) { return .text(problem + "\n", code: 409) }
            guard let latest = GizmoAsker.shared.latest else { return .text("Nothing asked.\n", code: 500) }
            return json(latest)
        }
        endpoint.route("GET", "/gizmo/ask") { _ in
            guard let latest = GizmoAsker.shared.latest else { return .text("Nothing asked yet.\n", code: 404) }
            return json(latest)
        }
        // Every figure Gizmo explains (`?page=` for one page's), or those matching `?q=` ("where is first token").
        endpoint.route("GET", "/gizmo/glossary") { request in
            if let query = request.value("q") { return json(GizmoGlossary.search(query)) }
            if let page = request.value("page") { return json(GizmoGlossary.figures(on: GizmoGuide.page(page))) }
            return json(GizmoGlossary.all)
        }
    }

    static let costModelKey = "costModel"

    // MARK: Which app the answers are for

    /// The pages the answers are worded for: the KDE app's on Linux, the Mac app's on a Mac.
    #if os(macOS)
    static let setupPlatform = SetupChecklist.Platform.mac
    static let palettePlatform = CommandPalette.Platform.mac
    #else
    static let setupPlatform = SetupChecklist.Platform.linux
    static let palettePlatform = CommandPalette.Platform.linux
    #endif

    /// Whether the service starts at login: its systemd unit or autostart entry on Linux; on a Mac, its launchd
    /// agent (the plist Tokenmeter.app registers, or one put in ~/Library/LaunchAgents by hand).
    static func startsAtLogin() -> Bool {
        #if os(macOS)
        return MacService.registeredAtLogin
        #else
        return LinuxSystem.startsAtLogin()
        #endif
    }

    // MARK: Settings, proxies and agents

    /// `GET /settings`: which alerts are on, whether this desktop can show them, and who can read the status
    /// endpoint.
    /// `GET /storage`: the history database and the files set aside when they were moved into it.
    private struct StorageAnswer: Encodable {
        struct Store: Encodable {
            let file: String
            /// On disk, with its write-ahead log.
            let bytes: Int
            let layout: Int
            let requests: Int, replies: Int, sessions: Int
        }
        struct Aside: Encodable {
            let folder: String
            let files: [String]
            let bytes: Int
        }
        /// Nil when the database couldn't be opened (`problem` says why): the history is held in memory only then.
        let database: Store?
        let problem: String?
        let aside: Aside
        /// Files that couldn't be moved in at this start, and why; they are tried again at the next.
        let unread: [String: String]
        let reading: Bool
        /// Since 0.9.1: what is kept, kind by kind, with its size and days; the data folder and all of it in
        /// bytes; where exports are written, and the last one asked for.
        let kinds: [Storage.Kind]
        let folder: String
        let bytes: Int
        let exportsTo: String
        let export: StorageExport.State?

        @MainActor init() {
            let shared = Database.shared
            database = shared.map { database in
                let counts = database.read { connection in
                    ["requests", "replies", "sessions"].map { Int(connection.number("SELECT COUNT(*) FROM \($0)")) }
                }
                return Store(file: database.url.path, bytes: database.bytes, layout: Int(Database.layout), requests: counts[0], replies: counts[1], sessions: counts[2])
            }
            problem = Database.trouble
            let set = shared.map { HistoryMove.aside(in: $0) } ?? ([], 0)
            aside = Aside(folder: AppPaths.support.appendingPathComponent(Database.backupFolder).path, files: set.0, bytes: set.1)
            unread = HistoryMove.problems
            reading = HistoryMove.pending
            kinds = Storage.kinds()
            folder = AppPaths.support.path
            bytes = Storage.folderBytes(AppPaths.support)
            exportsTo = StorageExport.folder.path
            export = StorageExport.state
        }
    }

    private struct PaletteAnswer: Encodable {
        let items: [CommandPalette.Item]
    }

    private struct SettingsSearchAnswer: Encodable {
        let entries: [SettingsIndex.Entry]
    }

    /// `GET /alerts/log`.
    private struct AlertLogAnswer: Encodable {
        struct Row: Encodable {
            let id: Int, time: Double, title: String, body: String, severity: String, resolved: Bool
            let machine: String?, outcome: String, outcomeText: String, channels: [ChannelResult]
            init(_ entry: AlertLogEntry) {
                id = entry.id; time = entry.time; title = entry.alert.title; body = entry.alert.body
                severity = entry.alert.severity.rawValue; resolved = entry.alert.resolved; machine = entry.alert.machine
                outcome = entry.outcome.rawValue; outcomeText = entry.outcomeText; channels = entry.channels
            }
        }
        let entries: [Row]
        /// The machine of the mesh that sends the alerts now, the rate limit in words, and the channels set here.
        let sender: String
        let limit: String
        let channels: [String]
    }

    private struct SettingsAnswer: Encodable {
        let alertServerDown: Bool, alertMemoryPressure: Bool, alertSwapGrowth: Bool
        let alertTooHot: Bool, alertDiskFull: Bool, alertMachineOffline: Bool
        let alertInsights: Bool, alertForecasts: Bool
        /// The phone's ntfy topic ("" when none), whether an access token is set (it is never sent back), and what
        /// happened to the last alert sent there.
        let alertNtfyURL: String
        let alertNtfyTokenSet: Bool
        let alertNtfyStatus: String?
        /// The rate limit (at most count alerts every minutes; 0 minutes is none) and the machine of the mesh that
        /// sends the alerts now (this one's name when it does).
        let alertRateCount: Int
        let alertRateMinutes: Double
        let alertSender: String
        let alertSenderIsHere: Bool
        /// ntfy's lowest severity and quiet hours, the other channels (their secrets are never sent back, only
        /// whether one is set), and the heartbeat's address and its last call.
        let alertNtfyMinSeverity: String
        let alertNtfyQuietFrom: String
        let alertNtfyQuietTo: String
        let alertChannels: [AlertChannelRow]
        let alertHeartbeatURL: String
        let alertHeartbeatStatus: String?
        /// False where `notify-send` isn't installed: alerts then only reach the service's journal.
        let notifications: Bool
        /// Whether other machines can read the status endpoint, and whether that was set on the command line
        /// (`tokenmeter serve --network`), which the setting can't undo.
        let shareStatus: Bool, shareForced: Bool
        /// Whether other machines may also read the usage history (`GET /shared/history`).
        let shareHistory: Bool
        /// Whether this machine, while it is in no mesh, joins the mesh of a machine that adds it without asking here.
        let meshInvitations: Bool
        /// Whether this machine announces itself on the local network and lists the Tokenmeter services it hears.
        let meshDiscovery: Bool
        /// Days of one-a-minute machine history kept, and the request log's own length.
        let machineHistoryDays: Int
        let requestDays: Int
        let statusPort: Int
        /// This machine's name and its addresses on the network, for the address to give another machine.
        let host: String
        let addresses: [String]
        let statusProblem: String?
        let version: String?
        /// What the service itself costs this machine now.
        let footprint: Footprint

        @MainActor init() {
            let options = AlertCenter.shared.options
            alertServerDown = options.serverDown
            alertMemoryPressure = options.memoryPressure
            alertSwapGrowth = options.swapGrowth
            alertTooHot = options.tooHot
            alertDiskFull = options.diskFull
            alertMachineOffline = options.machineOffline
            alertInsights = Prefs.defaults.bool(forKey: AlertCenter.Key.insights.rawValue)
            alertForecasts = Prefs.defaults.bool(forKey: AlertCenter.Key.forecasts.rawValue)
            alertNtfyURL = Prefs.defaults.string(forKey: PhoneAlerts.urlKey) ?? ""
            alertNtfyTokenSet = !(Prefs.defaults.string(forKey: PhoneAlerts.tokenKey) ?? "").isEmpty
            alertNtfyStatus = PhoneAlerts.status
            let limit = AlertThrottle.limit
            alertRateCount = limit.count
            alertRateMinutes = limit.minutes
            alertSender = AlertCenter.shared.sender
            alertSenderIsHere = alertSender == StatusReport.machineName
            alertNtfyMinSeverity = AlertChannelStore.ntfySeverity.rawValue
            alertNtfyQuietFrom = AlertChannelStore.ntfyQuiet.from ?? ""
            alertNtfyQuietTo = AlertChannelStore.ntfyQuiet.to ?? ""
            alertChannels = AlertChannelStore.channels.map(AlertChannelRow.init)
            alertHeartbeatURL = AlertHeartbeat.url
            alertHeartbeatStatus = AlertHeartbeat.status
            notifications = DesktopNotification.available
            shareStatus = TokenmeterService.sharing
            shareHistory = SharedHistory.isShared
            meshInvitations = Prefs.defaults.object(forKey: MeshStore.invitationsKey) as? Bool != false
            meshDiscovery = Prefs.defaults.object(forKey: MeshDiscovery.key) as? Bool != false
            machineHistoryDays = MachineHistoryLength.days
            requestDays = RequestLogStore.keepDays
            shareForced = TokenmeterService.networkFlag
            statusPort = TokenmeterService.statusPort
            host = StatusReport.machineName
            addresses = TokenmeterService.networkAddresses
            statusProblem = TokenmeterService.sharingProblem
            footprint = SelfWatch.shared.footprint()
            version = StatusReport.appVersion
        }
    }

    /// This machine's addresses on the network, as `hostname -I` lists them (IPv4 first); empty where that
    /// command isn't there. Asked once: the addresses are only shown as a hint in Settings.
    static let networkAddresses: [String] = {
        #if canImport(Darwin) || os(Windows)
        // macOS's hostname has no -I, and Windows' neither: the addresses the agents' setup lists.
        return Array(AgentNetwork.addresses().prefix(4))
        #else
        guard let command = ["/usr/bin/hostname", "/bin/hostname"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }),
              let answer = try? Kapitsa.runSync(command, ["-I"], timeout: 2), answer.code == 0 else { return [] }
        let all = answer.output.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        return Array((all.filter { !$0.contains(":") } + all.filter { $0.contains(":") }).prefix(4))
        #endif
    }()

    /// `GET /mcp-proxies/settings`: the MCP servers in the agents' settings on this machine, each with whether it
    /// goes through the MCP Proxy and the button that changes that.
    private struct MCPSettingsAnswer: Encodable {
        let servers: [MCPProxyStore.Wired]
        let note: String
        @MainActor init() {
            servers = MCPProxyStore.shared.wired()
            note = MCPRewire.unsupported
        }
    }

    /// `GET /mcp-proxies`: each MCP Proxy, the address an agent uses for it, what went through it since the
    /// service started, and why it isn't listening when it isn't.
    private struct MCPProxiesAnswer: Encodable {
        struct Proxy: Encodable {
            let id: String, name: String
            let listenPort: Int
            let target: String, clientURL: String
            let network: Bool
            let networkURLs: [String]
            /// Tool calls passed on, how many failed, the seconds they took and the client that made the last.
            let calls: Int, failed: Int
            let seconds: Double
            let client: String
            /// One line for a person: "12 calls · 48 s · claude-code", or that nothing went through yet.
            let detail: String
            let problem: String?
            let freePort: Int?
            let freeAction: String?
        }
        let proxies: [Proxy]
        /// A port a new one could take.
        let nextPort: Int?

        @MainActor init() {
            let store = MCPProxyStore.shared
            let addresses = store.routes.contains { $0.network } ? AgentNetwork.addresses() : []
            proxies = store.routes.map { route in
                let seen = store.seen[route.id] ?? MCPProxyStore.Seen()
                var parts: [String] = []
                if seen.calls > 0 {
                    parts.append("\(seen.calls) \(seen.calls == 1 ? "call" : "calls")")
                    parts.append(CampusScene.toolTime(seen.seconds))
                    if seen.failed > 0 { parts.append("\(seen.failed) failed") }
                }
                if !seen.client.isEmpty { parts.append(seen.client) }
                return Proxy(id: route.id.uuidString, name: route.name, listenPort: route.listenPort, target: route.target,
                             clientURL: route.clientURL, network: route.network, networkURLs: route.networkURLs(addresses),
                             calls: seen.calls, failed: seen.failed, seconds: seen.seconds, client: seen.client,
                             detail: parts.isEmpty ? "No tool call has gone through it since Tokenmeter started." : parts.joined(separator: " · "),
                             problem: store.problems[route.id]?.text, freePort: store.problems[route.id]?.suggestion,
                             freeAction: store.problems[route.id]?.action)
            }
            nextPort = store.freePort()
        }
    }

    /// `GET /proxies`: each proxy, the address clients use for it, and why it isn't listening when it isn't.
    private struct ProxiesAnswer: Encodable {
        struct Proxy: Encodable {
            let id: String
            let listenPort: Int
            let target: String, clientURL: String
            /// Whether the proxy is open to Docker, VMs and the local network, and the addresses they use for it then.
            let network: Bool
            let networkURLs: [String]
            /// Why it isn't listening, and a free port to move it to ("Use 9001 Instead") when its own is taken.
            let problem: String?
            let freePort: Int?
            let freeAction: String?
        }
        let proxies: [Proxy]

        @MainActor init() {
            let store = ProxyStore.shared
            let addresses = store.routes.contains { $0.network } ? AgentNetwork.addresses() : []
            proxies = store.routes.map {
                Proxy(id: $0.id.uuidString, listenPort: $0.listenPort, target: $0.target, clientURL: $0.clientURL,
                      network: $0.network, networkURLs: $0.networkURLs(addresses), problem: store.problems[$0.id]?.text,
                      freePort: store.problems[$0.id]?.suggestion, freeAction: store.problems[$0.id]?.action)
            }
        }
    }

    /// `GET /agents`: the coding agents that can be taught to report, and what agents reported lately about the
    /// servers watched here.
    private struct AgentsAnswer: Encodable {
        struct Reporter: Encodable {
            let id: String, title: String
            /// "missing" (the agent isn't on this machine), "notInstalled", "outdated" or "installed".
            let state: String
            /// The settings file the reporter changes, or its own file.
            let file: String
            /// What the agent's reports carry, and what is left to do by hand after installing.
            let coverage: String, afterInstall: String
            /// The agent's folder, the usual one, and how the folder was found: "usual", "chosen" (in Settings)
            /// or "variable" (the agent's own variable, named in `variable`, set in the login shell).
            let home: String, usualHome: String, location: String, variable: String
            /// The command that installs this reporter inside a container that shares Tokenmeter's folder.
            let dockerCommand: String
        }
        struct Elsewhere: Encodable {
            let id: String, agent: String, title: String, machine: String
            let place: String, placeTitle: String, placePill: String
            let status: String, reporting: Bool
            /// The member of the mesh it reports to, when not this machine (then it can't be forgotten here).
            let via: String?
        }
        /// What a Docker container needs to share Tokenmeter's folder.
        struct Kit: Encodable {
            let folder: String, dockerOption: String, composeLine: String
        }
        /// Reports from a VM or another computer: whether they are taken in, the addresses this machine may be
        /// reached at, and each reporter's command with "{address}" where the chosen address goes.
        struct Network: Encodable {
            let accepting: Bool, open: Bool, port: Int
            let addresses: [String]
            let commands: [String: String]
            let problem: String?
        }
        struct Report: Encodable {
            /// Seconds since 1970.
            let time: Double
            let agent: String, project: String, model: String
            /// ":8080" for a server on this machine, "host:8080" for another.
            let place: String
            let firstTokenMs: Double?
            let tokensPerSecond: Double?
            let finish: String, error: String
        }
        let reporters: [Reporter]
        let elsewhere: [Elsewhere]
        let kit: Kit
        let network: Network
        let folder: String
        let waiting: [Report]
        let replies: [Report]

        @MainActor init() {
            reporters = AgentReporter.all.map { reporter in
                let state: String
                switch reporter.state {
                case .agentMissing: state = "missing"
                case .notInstalled: state = "notInstalled"
                case .outdated: state = "outdated"
                case .installed: state = "installed"
                }
                return Reporter(id: reporter.id, title: reporter.title, state: state, file: reporter.file.path,
                                coverage: reporter.coverage, afterInstall: reporter.afterInstall ?? "",
                                home: reporter.home.path, usualHome: reporter.usualHome?.path ?? reporter.home.path,
                                location: reporter.location.rawValue, variable: AgentFolders.variables[reporter.id] ?? "",
                                dockerCommand: AgentKit.dockerCommand(reporter.id))
            }
            let titles = Dictionary(AgentReporter.all.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
            let now = Date()
            elsewhere = ElsewhereStore.everywhere().map {
                Elsewhere(id: $0.id, agent: $0.agent, title: titles[$0.agent] ?? $0.agent, machine: $0.machine,
                          place: $0.place, placeTitle: $0.placeTitle, placePill: $0.placePill,
                          status: $0.status(now: now), reporting: $0.reporting, via: $0.via)
            }
            kit = Kit(folder: AgentKit.folder.path, dockerOption: AgentKit.dockerOption, composeLine: AgentKit.composeLine)
            let port = TokenmeterService.statusPort
            network = Network(accepting: AgentNetwork.accepting && TokenmeterService.sharing, open: TokenmeterService.sharing, port: port,
                              addresses: AgentNetwork.addresses(),
                              commands: Dictionary(AgentReporter.all.map { ($0.id, AgentNetwork.command($0.id, address: "{address}", port: port)) },
                                                   uniquingKeysWith: { first, _ in first }),
                              problem: TokenmeterService.sharingProblem)
            folder = AgentReportStore.folder.path
            let store = AgentReportStore.shared
            let watched = AgentReportStore.watchedServers(EngineMonitor.shared.servers, EngineConfigStore.shared.engines)
            func row(_ report: AgentReport) -> Report {
                Report(time: report.time.timeIntervalSince1970, agent: report.agent, project: report.projectName, model: report.model,
                       place: report.server.hasPrefix("localhost:") ? ":\(report.port)" : report.server,
                       firstTokenMs: report.ttftMs, tokensPerSecond: report.tokensPerSecond, finish: report.stop, error: report.error)
            }
            waiting = store.waiting.filter { watched.contains($0.server) }.map(row)
            replies = store.replies.filter { watched.contains($0.server) }.suffix(8).reversed().map(row)
        }
    }

    /// `GET /agents/connect`: Connect an Agent's servers, the address for the chosen one, and the live checks.
    private struct ConnectAnswer: Encodable {
        struct Hint: Encodable { let title: String, text: String }
        let servers: [AgentConnect.Server]
        let server: String
        let address: AgentConnect.Address?
        let checks: [AgentConnect.Check]
        let hint: Hint?

        @MainActor init(agent: String, place: AgentConnect.Place, server chosen: String, opened: Double) {
            servers = AgentConnect.servers()
            let picked = servers.first { $0.id == chosen } ?? servers.first
            server = picked?.id ?? ""
            let watch = Self.watch(opened)
            let title = AgentReporter.all.first { $0.id == agent }?.title ?? "the agent"
            let reporter = AgentReporter.all.first { $0.id == agent }
            let installed = reporter.map { $0.state == .installed || $0.state == .outdated } ?? false
            let hello = ElsewhereStore.shared.agents
                .filter { $0.agent == agent && place != .here && max($0.setUp, $0.lastReport ?? .distantPast) >= watch.opened.addingTimeInterval(-600) }
                .max { max($0.setUp, $0.lastReport ?? .distantPast) < max($1.setUp, $1.lastReport ?? .distantPast) }
                .map { (machine: $0.machine, time: max($0.setUp, $0.lastReport ?? .distantPast)) }
            let named = AgentReportStore.shared.replies.last { $0.agent == agent && $0.time >= watch.opened }?.time
            guard let picked else {
                address = nil
                checks = []
                hint = nil
                return
            }
            address = AgentConnect.address(place: place, port: picked.port, reach: picked.reach, proxyPort: picked.proxyPort,
                                           proxyOpen: picked.proxyOpen, addresses: AgentNetwork.addresses().filter { $0.first?.isNumber ?? false }, mac: false)
            let snapshot = EngineMonitor.shared.servers.first { $0.id == picked.id }
            let reached = snapshot.map(watch.reached) ?? false
            // Through the proxy the far end is known; straight to the model, it isn't.
            let peer = picked.proxyPort.flatMap { ProxyStore.shared.peers[$0] }.flatMap { $0.time >= watch.opened ? $0 : nil }
            let port = place == .here || picked.reach != .loopback ? picked.port : picked.proxyPort ?? picked.port
            checks = AgentConnect.checks(place: place, agentTitle: title, port: port, reached: reached || peer != nil, peer: place == .here ? nil : peer,
                                         reporterInstalled: installed, hello: hello, named: named, now: Date())
            hint = AgentConnect.hint(place: place, checks: checks).map { Hint(title: $0.title, text: $0.text) }
        }

        /// The watches of open Connect an Agent windows, by the moment they opened; an hour old, they are let go.
        @MainActor private static var watches: [Double: AgentConnect.Watch] = [:]
        @MainActor private static func watch(_ opened: Double) -> AgentConnect.Watch {
            let now = Date().timeIntervalSince1970
            watches = watches.filter { now - $0.key < 3600 }
            if let watch = watches[opened] { return watch }
            let watch = AgentConnect.Watch(opened: Date(timeIntervalSince1970: opened))
            watches[opened] = watch
            return watch
        }
    }

    // MARK: Performance

    /// `GET /performance?range=<all|thisMonth|last30Days|last7Days|last3Days|today>&server=<key>`: what the Mac
    /// app's Performance page shows, worked out by the same `RequestAnalysis`, for every server or one of
    /// `servers`. Waits are in seconds.
    private struct PerformanceAnswer: Encodable {
        struct Group: Encodable {
            let name: String
            let requests: Int, prompt: Int, cached: Int, output: Int
            let typicalWrite: Double?, slowWrite: Double?, typicalRead: Double?
            let typicalFirstToken: Double?, slowFirstToken: Double?
            let averagePrompt: Double?, averageReply: Double?, promptPerReply: Double?, cacheRate: Double?
            let tokensPerWattHour: Double?

            init(_ group: RequestAnalysis.Group) {
                name = group.name
                requests = group.requests; prompt = group.prompt; cached = group.cached; output = group.output
                typicalWrite = group.typicalWrite; slowWrite = group.slowWrite
                typicalRead = group.typicalRead ?? group.overallRead
                typicalFirstToken = group.typicalFirstToken; slowFirstToken = group.slowFirstToken
                averagePrompt = group.averagePrompt; averageReply = group.averageReply
                promptPerReply = group.promptPerReply; cacheRate = group.cacheRate
                tokensPerWattHour = group.tokensPerWattHour
            }
        }
        struct Point: Encodable {
            /// "yyyy-MM-dd".
            let day: String
            let model: String
            let speed: Double
        }
        struct Bucket: Encodable {
            let label: String
            let typicalWrite: Double?, typicalFirstToken: Double?
        }
        struct Server: Encodable {
            let name: String
            let up: Double, busy: Double
            let busyShare: Double?
            let wattHours: Double
            let tokensPerWattHour: Double?
        }

        struct ServerChoice: Encodable {
            let id: String, name: String
        }
        /// How requests ended (since 0.9.9): a row for everything, each day, each model and each client. `share` is
        /// the part of the requests with a known ending that didn't finish on their own, 0 to 1.
        struct Ended: Encodable {
            let name: String
            let known: Int, finished: Int, cut: Int, aborted: Int, failed: Int
            let share: Double?

            init(_ name: String, _ endings: Endings) {
                self.name = name
                known = endings.known; finished = endings.finished; cut = endings.cut; aborted = endings.aborted; failed = endings.failed
                share = endings.share
            }
        }
        struct ReliabilityAnswer: Encodable {
            /// One sentence that sums it up.
            let said: String
            /// Requests in the range, whether or not they say how they ended.
            let requests: Int
            let all: Ended
            /// Oldest first, named "yyyy-MM-dd".
            let days: [Ended]
            let models: [Ended], clients: [Ended]

            init(_ reliability: Reliability) {
                said = reliability.said
                requests = reliability.requests
                all = Ended("All", reliability.all)
                days = reliability.days.suffix(90).map { Ended($0.id, $0.endings) }
                models = reliability.models.prefix(12).map { Ended($0.id, $0.endings) }
                clients = reliability.clients.prefix(10).map { Ended($0.id, $0.endings) }
            }
        }

        let range: String
        let keepDays: Int
        /// The servers requests came from, for the menu, and the one shown (nil: all of them together).
        let serverChoices: [ServerChoice]
        let server: String?
        /// Requests ever logged, and in the range.
        let logged: Int, rows: Int
        /// True while the saved requests are still being read (since 0.9.0): the figures are short of them meanwhile.
        let reading: Bool
        let batchedRows: Int
        /// Requests by how their timings were obtained, and whether to suggest the proxy.
        let coverage: EvidenceCoverage
        let proxyHint: String?
        let all: Group
        let models: [Group], clients: [Group]
        let trend: [Point]
        let buckets: [Bucket]
        let servers: [Server]
        let cacheSavedSeconds: Double?
        let wattHours: Double
        let tokensPerWattHour: Double?
        /// How the answers through an Engine Proxy streamed (since 0.8.23).
        let streams: StreamSummary?
        /// How the requests ended (since 0.9.9).
        let reliability: ReliabilityAnswer

        /// `scope` is whose requests to count: every machine's that shares its history, this one's, or one other's.
        @MainActor init(range: UsageRange, scope: MachineScope, server: String?) {
            let fleet = FleetStore.shared
            let counts = fleet.requestServers(scope)
            // Which servers there are comes from the whole log's counts; the requests themselves are counted by
            // `PerformanceTally`, which reads only what it hasn't counted yet.
            let choices = RequestServers.choices(counts)
            serverChoices = choices.map { ServerChoice(id: $0.id, name: $0.name) }
            // A server no longer in the log reads as all of them.
            self.server = server.flatMap { key in choices.contains { $0.id == key } ? key : nil }
            let analysis = PerformanceTally.analysis(range: range, scope: scope, server: self.server, activity: fleet.activity(scope))
            self.range = range.rawValue
            reading = HistoryMove.pending
            keepDays = RequestLogStore.keepDays
            logged = self.server.map { counts[$0]?.rows ?? 0 } ?? counts.values.reduce(0) { $0 + $1.rows }
            rows = analysis.rows
            batchedRows = analysis.batchedRows
            coverage = analysis.coverage
            proxyHint = analysis.coverage.needsProxyHint ? EvidenceCoverage.proxyHint : nil
            all = Group(analysis.all)
            models = analysis.models.prefix(12).map(Group.init)
            clients = analysis.clients.prefix(10).map(Group.init)
            trend = analysis.trend.map { Point(day: UsageStore.dayFormat.string(from: $0.day), model: $0.model, speed: $0.speed) }
            buckets = analysis.buckets.map {
                Bucket(label: $0.label, typicalWrite: $0.group.typicalWrite, typicalFirstToken: $0.group.typicalFirstToken)
            }
            servers = analysis.servers.prefix(12).map {
                Server(name: "\($0.activity.model)  ·  \($0.activity.engine) :\($0.activity.port)", up: $0.activity.up,
                       busy: $0.activity.busy, busyShare: $0.busyShare, wattHours: $0.activity.wattHours,
                       tokensPerWattHour: $0.tokensPerWattHour)
            }
            cacheSavedSeconds = analysis.cacheSavedSeconds
            wattHours = analysis.wattHours
            tokensPerWattHour = analysis.tokensPerWattHour
            streams = analysis.streams
            reliability = ReliabilityAnswer(analysis.reliability)
        }
    }

    // MARK: Cloud prices

    private struct PricedModel: Encodable {
        let id: String, name: String, provider: String
        /// Dollars per million tokens.
        let input: Double, output: Double
        let cachedInput: Double?

        init(_ model: CloudModel) {
            id = model.id; name = model.name; provider = model.provider
            input = model.input; output = model.output; cachedInput = model.cachedInput
        }
    }

    /// `GET /costs/models?q=<text>`: cloud models matching a search, for choosing the one to price use as.
    private struct ModelsAnswer: Encodable {
        let models: [PricedModel]
        /// Every model known, matching or not.
        let count: Int
    }

    /// `GET /costs?range=<range>&server=<host:port>`: what the tokens in a range (all use, or one server's)
    /// would have cost on the chosen cloud model, and each local model priced at a cloud host of the same model.
    private struct CostsAnswer: Encodable {
        struct Twin: Encodable {
            let local: String
            let tokens: Int
            /// The cloud model's name; left out when no host has the model.
            let twin: String?
            let closest: Bool
            let cost: Double
            let estimated: Bool
        }

        let model: PricedModel
        /// Dollars for the range's tokens on `model`.
        let cost: Double
        /// A few of each big lab's newest models, for the menu.
        let featured: [PricedModel]
        let twins: [Twin]
        let twinsCost: Double
        /// Whether prices came from OpenRouter rather than the built-in table, when (seconds since 1970), whether
        /// a fetch is under way, and why the last one failed.
        let live: Bool
        let updated: Double?
        let loading: Bool
        let failure: String?

        @MainActor init(range: UsageRange, server: String?, scope: MachineScope) {
            let prices = CloudPrices.shared, usage = UsageStore.shared
            let history = server.map { usage.history(server: $0) } ?? FleetStore.shared.usage(scope)
            let all = history.within(range).all
            let chosen = prices.model(Prefs.defaults.string(forKey: TokenmeterService.costModelKey) ?? "sonnet")
            model = PricedModel(chosen)
            cost = chosen.cost(TokenSplit(prompt: all.prompt, cached: all.cached, output: all.output))
            let menu = prices.featured.isEmpty ? Array(prices.models.prefix(12)) : prices.featured
            featured = menu.map(PricedModel.init)
            let rows = LocalModelCost.all(all, prices: prices)
            twins = rows.map {
                Twin(local: $0.local, tokens: $0.tokens, twin: $0.twin?.name, closest: $0.closest, cost: $0.cost, estimated: $0.estimated)
            }
            twinsCost = rows.filter { $0.twin != nil }.reduce(0) { $0 + $1.cost }
            live = prices.isLive
            updated = prices.updated?.timeIntervalSince1970
            loading = prices.isLoading
            failure = prices.failure
        }
    }

    // MARK: Gizmo

    /// "1,234,567".
    static func grouped(_ count: Int) -> String {
        var digits = String(abs(count)), result = ""
        while digits.count > 3 {
            result = "," + String(digits.suffix(3)) + result
            digits = String(digits.dropLast(3))
        }
        return (count < 0 ? "-" : "") + digits + result
    }

    private static let mediumDate: DateFormatter = {
        let format = DateFormatter()
        format.dateStyle = .medium
        format.timeStyle = .none
        return format
    }()

    private static let weekdayLetter: DateFormatter = {
        let format = DateFormatter()
        format.dateFormat = "EEEEE"
        return format
    }()

    /// `GET /room/campus`: the campus as the redesigned Machine Room draws it. Every figure carries whether it
    /// may be drawn and where it came from, so the KDE app leaves a part out rather than inventing it.
    struct CampusAnswer: Encodable {
        /// Where every plot and building stands and which of its parts may be drawn, so the KDE painter only
        /// has to paint it.
        let scene: CampusScene
        /// The same campus for the Wire view: what the network carried (`CampusScene.wired`).
        let wire: CampusScene
        let campus: CampusState
        /// The latest events, newest last, for anything that wants them raw.
        let feed: [RoomEvent]
        /// The feed as the page shows it, newest first.
        let entries: [RoomEvents.Entry]
        /// Everything there is to say about each building and plot, for the drawer: one per facility, one per
        /// machine. Built here so the KDE drawer holds the same account as the Mac's.
        let drawers: [RoomDrawer]
        /// The inside of every building, for the view a double-click opens: desks, errands, the vault, the
        /// prompt cache and the hover cards, worked out here so the KDE painter only paints.
        let insides: [RoomInside]
        /// The Activity lens: one lane per building.
        let lanes: [RoomLane]
        /// The Performance lens: one measure per panel.
        let measures: RoomMeasures
        /// This machine's clock when the answer was made, in seconds since 1970: the couriers' errands inside
        /// a building are timed on it, so the app follows this clock rather than its own.
        let clock: Double
        /// The oldest moment still kept in memory, so the page knows how far back a replay can start without
        /// a file read; the replay route gives the whole recorded span.
        let recordedFrom: Date?

        /// The replay's scrubber: the last day, where the recording starts in it, and the marks along it.
        let timeline: RoomReplay.Timeline
        /// Set when the answer is a recorded moment (`?at=` seconds since 1970) and not the room as it is now.
        let replay: Replay?
        /// Whether the campus was arranged by hand (`POST /room/layout`), so the page can offer to put it back.
        let arranged: Bool
        /// Set on a drill's room (`GET /drill/room/campus`): the drill, for the bar every page shows over it.
        var drill: Drills.Brief? = nil

        struct Replay: Encodable {
            let at: Double
            /// "Replaying 14:02", and the line beside the scrubber.
            let label: String
            let note: String
            /// False when nothing was recorded at that moment.
            let recorded: Bool
        }

        @MainActor init(at moment: Date? = nil) {
            let now = Date()
            arranged = RoomLayoutStore.shared.isArranged
            timeline = RoomReplayStore.shared.timeline(now: now)
            recordedFrom = RoomRecorder.shared.recent.first?.at
            guard let moment else {
                let campus = RoomLayoutStore.shared.arranged(CampusStore.shared.current())
                self.campus = campus
                scene = CampusScene.withMechanic(campus)
                wire = scene.wired(campus)
                feed = CampusStore.shared.feed
                entries = RoomEvents.entries(feed)
                drawers = RoomDrawers.current(campus)
                insides = RoomInside.all(campus, scene: scene, events: feed, frames: RoomRecorder.shared.recent, now: now)
                lanes = RoomLane.all(campus, scene: scene)
                let traffic = RoomTraffic.current()
                measures = RoomMeasures.of(campus, scene: scene, traffic: traffic, now: now)
                clock = now.timeIntervalSince1970
                replay = nil
                return
            }
            // The room as it was: the same scene, drawers, rooms and lenses, built from the recorded frame.
            let then = RoomReplayStore.shared.moment(at: moment, now: now)
            campus = RoomLayoutStore.shared.arranged(then.state)
            scene = CampusScene.of(campus, mechanic: RoomReplay.words(then, now: now))
            wire = scene.wired(campus, live: false)
            feed = then.feed
            entries = RoomEvents.entries(feed)
            let traffic = RoomTraffic.replayed(at: then.at, now: now)
            drawers = RoomDrawers.all(campus, requests: traffic.requests, frames: then.frames, now: then.at)
            insides = RoomInside.all(campus, scene: scene, events: feed, frames: then.frames, now: then.at)
            lanes = RoomLane.all(campus, scene: scene)
            measures = RoomMeasures.of(campus, scene: scene, traffic: traffic, now: then.at)
            clock = then.at.timeIntervalSince1970
            replay = Replay(at: then.at.timeIntervalSince1970, label: RoomReplay.label(then.at, now: now),
                            note: RoomReplay.note(then, now: now), recorded: then.recorded)
        }

        /// A drill's room at a moment of its recording: the same scene, drawers, rooms and lenses as a replay,
        /// from the drill's own frames and requests, never this machine's, and never arranged by hand.
        @MainActor init(drill pack: DrillPack, at moment: Date?) {
            let then = Drills.moment(pack, at: moment)
            arranged = false
            timeline = Drills.timeline(pack)
            recordedFrom = pack.frames.first?.at
            campus = then.state
            scene = CampusScene.of(campus, mechanic: Drills.words(pack, then))
            wire = scene.wired(campus, live: false)
            feed = then.feed
            entries = RoomEvents.entries(feed)
            let traffic = Drills.traffic(pack, until: then.at)
            drawers = RoomDrawers.all(campus, requests: traffic.requests, frames: then.frames, now: then.at)
            insides = RoomInside.all(campus, scene: scene, events: feed, frames: then.frames, now: then.at)
            lanes = RoomLane.all(campus, scene: scene)
            measures = RoomMeasures.of(campus, scene: scene, traffic: traffic, now: then.at)
            clock = then.at.timeIntervalSince1970
            replay = Replay(at: then.at.timeIntervalSince1970, label: Drills.label(then.at),
                            note: "A drill: a sample recording on made-up machines, not yours. The figures are the ones its engines reported then.",
                            recorded: then.recorded)
            drill = Drills.brief(pack)
        }
    }

    /// `GET /room/history?minutes=60`: the recorded frames of a span, oldest first, for the replay.
    private struct ReplayAnswer: Encodable {
        let from: Date, to: Date
        let frames: [RoomFrame]
        let recordedFrom: Date?

        @MainActor init(from: Date, to: Date) {
            self.from = from
            self.to = to
            frames = RoomRecorder.shared.frames(from: from, to: to)
            recordedFrom = frames.first?.at
        }
    }

    /// `GET /gizmo`: the Gizmo page, with its sentences already written, since the rewards, missions and voice
    /// are worked out here by the same code as on the Mac. The KDE app draws Gizmo and lays the cards out.
    /// What a page needs to show Gizmo in its corner: whether he is there at all, what he wears, and what he says.
    private struct GuideAnswer: Encodable {
        let page: String
        /// "chatty", "helpful", "quiet" or "off", and the choices with their explanations for Settings.
        let presence: String
        let presences: [Choice]
        /// Whether he stands on this page: not when Off, not on the Machine Room or his own page.
        let shown: Bool
        let muted: Bool
        let snoozed: Bool
        /// The note he pops up with, if this was a page opening and he does.
        let pop: GizmoNote?
        let notes: [GizmoNote]
        /// The count on him in Quiet.
        let badge: Int
        let stage: Int
        let mood: String
        let wearing: [String]
        /// Whether this page's tour was taken or turned down, and its stops (empty for a page without one).
        let toured: Bool
        let tour: [GizmoGuide.Stop]
        /// Whether Ask Gizmo is on.
        let ask: Bool

        struct Choice: Encodable { let id: String, title: String, detail: String }

        @MainActor init(page: String, pop: GizmoNote?) {
            let gizmo = GizmoStore.shared, guide = gizmo.state.guide, id = GizmoGuide.page(page), now = Date()
            self.page = id
            presence = guide.presence.rawValue
            presences = GizmoPresence.allCases.map { Choice(id: $0.rawValue, title: $0.title, detail: $0.detail) }
            shown = guide.presence != .off && GizmoGuide.pages.contains(id)
            muted = guide.mutedPages.contains(id)
            snoozed = guide.snoozed(now)
            self.pop = pop
            notes = gizmo.guideNotes(id)
            badge = shown ? notes.count : 0
            stage = gizmo.ledger.stage
            mood = GizmoGuide.mood(day: GizmoMood(today: gizmo.today.total, typical: gizmo.typicalDay), notes: notes)
            wearing = gizmo.outfit.map(\.rawValue)
            toured = guide.toursDone.contains(id)
            tour = GizmoGuide.tour(id)
            ask = guide.ask
        }
    }

    private struct GizmoAnswer: Encodable {
        struct Award: Encodable {
            let id: String
            /// "trophy", "streak", "level" or "evolution".
            let kind: String
            let title: String, detail: String
            let isNew: Bool
        }
        struct Tile: Encodable {
            let title: String, value: String, detail: String
            /// "blue", "purple", "gold" or "" for no star.
            let star: String
        }
        struct Mission: Encodable {
            let title: String
            let stretch: Bool
            let detail: String, badge: String
            let done: Bool
            let fraction: Double
        }
        struct Board: Encodable {
            let detail: String
            let missions: [Mission]
            let clear: String
            let weeklyTitle: String, weekly: String
        }
        struct WeekDay: Encodable {
            let label: String
            let active: Bool, today: Bool
        }
        struct Locked: Encodable {
            let kind: String, title: String, detail: String
        }
        struct Accessory: Encodable {
            let name: String, slot: String
            let owned: Bool, wearing: Bool
            let detail: String
        }
        struct Choice: Encodable {
            let id: String, title: String
        }
        /// An efficiency specialty: the title held (or the first one to earn), what counts toward it and how far along.
        struct Specialty: Encodable {
            let id: String
            let title: String
            /// Titles earned, 0 to 3.
            let tier: Int
            let rule: String
            let detail: String
            let fraction: Double
            /// "Today counts so far", "Today doesn't count yet" or "".
            let today: String
        }
        struct Settings: Encodable {
            let preset: String
            let presets: [Choice]
            let blueStar: String, purpleStar: String, goldStar: String, firstLevel: String
            /// A line about Auto's calibration; empty for the fixed economies.
            let calibration: String
            let rewardsNote: String
            let humor: String
            let humors: [Choice]
            let humorNote: String
            let notify: Bool
            /// A line per connected machine on whether its Gizmo is in step with this one.
            let sync: [String]
            /// Gizmo on the pages: how often he speaks up, the choices, and the pages and kinds muted.
            let presence: String
            let presences: [Choice]
            let presenceNote: String
            let mutedPages: [String]
            let mutedKinds: Int
            let snoozed: Bool
            /// The Tour Guide title: how many figures he has explained, of how many it takes.
            let explained: Int
            let tourGuideFigures: Int
            let tourGuide: Bool
            /// Ask Gizmo, off until switched on.
            let ask: Bool
        }

        // The hero card.
        let stage: Int
        /// "bored", "content", "busy", "concerned" or "overwhelmed": where the gauge's needle points.
        let mood: String
        let moodTitle: String
        let wearing: [String]
        let heroDetail: String
        let speech: String
        /// Changes when Gizmo says something new.
        let spokeAt: Double
        let humorTitle: String
        let stars: String

        let newAwardsTitle: String
        let newAwards: [Award]
        let moreNewAwards: Int
        let tiles: [Tile]
        let levelTitle: String, levelDetail: String
        let levelProgress: Double
        let board: Board?
        let streakTitle: String, streakDetail: String, streakNote: String
        let week: [WeekDay]
        let achievementsNote: String
        let achievements: [Award]
        let locked: [Locked]
        let announcement: String
        let wardrobeDetail: String
        let wardrobe: [Accessory]
        let specialtiesNote: String
        let specialties: [Specialty]
        /// The Machine Cup; absent with no other machine connected.
        let battle: BattleCard?
        let settings: Settings

        @MainActor init() {
            let gizmo = GizmoStore.shared
            let ledger = gizmo.ledger, today = gizmo.today, rewards = gizmo.todayRewards, economy = ledger.economy
            let gizmoMood = GizmoMood(today: today.total, typical: gizmo.typicalDay)
            let outfit = gizmo.outfit
            let seen = gizmo.state.seen
            func award(_ award: GizmoAward) -> Award {
                let kind: String
                switch award.kind {
                case .trophy: kind = "trophy"
                case .streak: kind = "streak"
                case .level: kind = "level"
                case .evolution: kind = "evolution"
                }
                let date = UsageStore.dayFormat.date(from: award.day).map { TokenmeterService.mediumDate.string(from: $0) } ?? award.day
                return Award(id: award.id, kind: kind, title: award.title, detail: "\(award.detail) · \(date)", isNew: !seen.contains(award.id))
            }
            func starCount(_ count: Int, _ colour: String) -> String { "\(count) \(colour) \(count == 1 ? "star" : "stars")" }

            stage = ledger.stage
            switch gizmoMood {
            case .asleep, .bored: mood = "bored"
            case .content: mood = "content"
            case .busy: mood = "busy"
            case .concerned: mood = "concerned"
            case .overwhelmed: mood = "overwhelmed"
            }
            moodTitle = gizmoMood.rawValue
            wearing = outfit.map(\.rawValue)
            var parts = ["Stage \(ledger.stage + 1) of \(GizmoLevels.stages.count)", ledger.stageName]
            if let accessory = outfit.last { parts.append("wearing the \(accessory.rawValue)") }
            heroDetail = parts.joined(separator: " · ")
            speech = gizmo.state.speech?.text ?? gizmoMood.line
            spokeAt = gizmo.state.speech?.at.timeIntervalSince1970 ?? 0
            humorTitle = (gizmo.state.speech?.mode ?? gizmo.mode).title
            self.stars = "\(TokenmeterService.grouped(ledger.blue + ledger.purple)) stars lifetime"

            let fresh = gizmo.newAwards
            newAwardsTitle = gizmo.state.backfilledAt.map { Date().timeIntervalSince($0) < 3600 } == true
                ? "I’ve been keeping score while you were away" : "New since your last visit"
            newAwards = fresh.prefix(8).map(award)
            moreNewAwards = max(0, fresh.count - 8)

            let missionGoldToday = gizmo.missionGoldToday
            tiles = [
                Tile(title: "INPUT TODAY", value: TokenmeterService.grouped(today.prompt),
                     detail: "\(starCount(rewards.blue, "blue")) · 1 per \(compactTokens(economy.inputUnit))", star: "blue"),
                Tile(title: "OUTPUT TODAY", value: TokenmeterService.grouped(today.output),
                     detail: "\(starCount(rewards.purple, "purple")) · 1 per \(compactTokens(economy.outputUnit))", star: "purple"),
                Tile(title: "GOLD TODAY", value: TokenmeterService.grouped(rewards.gold + missionGoldToday),
                     detail: rewards.capped ? "Star mint slowed for today"
                        : missionGoldToday > 0 ? "\(rewards.gold) from stars, \(missionGoldToday) from missions"
                        : "1 for every \(GizmoEconomy.starsPerGold) stars", star: "gold"),
                Tile(title: "LIFETIME", value: compactTokens(ledger.lifetime),
                     detail: "\(TokenmeterService.grouped(ledger.gold + gizmo.missionGold + gizmo.specialtyGold)) gold · \(ledger.trophies) \(ledger.trophies == 1 ? "trophy" : "trophies")",
                     star: ""),
            ]

            levelTitle = ledger.nextLevel.map { "Next level: \($0.name)" } ?? "Top level: \(ledger.levelName)"
            if let next = ledger.nextLevel, let end = ledger.levelEnd {
                levelDetail = "Level \(ledger.level) · \(compactTokens(ledger.lifetime)) of \(compactTokens(end)) · "
                    + next.reward
            } else {
                levelDetail = ""
            }
            levelProgress = ledger.levelProgress

            let calendar = Calendar.current, start = calendar.startOfDay(for: Date())
            if let drawn = gizmo.board {
                let inputs = gizmo.missionInputs
                let tomorrow = calendar.date(byAdding: .day, value: 1, to: start) ?? Date()
                let left = max(0, Int(tomorrow.timeIntervalSinceNow / 60))
                board = Board(
                    detail: "\(drawn.done) of \(drawn.missions.count) done · new board in \(left / 60)h \(left % 60)m",
                    missions: drawn.missions.map { mission in
                        let done = mission.completedAt != nil
                        return Mission(title: mission.title, stretch: mission.tier == .stretch,
                                       detail: done ? mission.goal : "\(mission.goal) · \(mission.status(inputs))",
                                       badge: done ? "Done · +\(mission.gold) gold" : "\(Int(mission.fraction(inputs) * 100))% · +\(mission.gold) gold",
                                       done: done, fraction: done ? 1 : mission.fraction(inputs))
                    },
                    clear: drawn.clearedAt == nil ? "+\(GizmoBoard.clearBonus) bonus gold" : "Cleared · +\(GizmoBoard.clearBonus) gold",
                    weeklyTitle: "This week: \(GizmoWeekly.title.lowercased())",
                    weekly: gizmo.weeklyDone ? "Done · +\(GizmoWeekly.gold) gold"
                        : "\(min(gizmo.weeklyActiveDays, GizmoWeekly.target)) of \(GizmoWeekly.target) · +\(GizmoWeekly.gold) gold")
            } else {
                board = nil
            }

            streakTitle = ledger.currentStreak == 1 ? "1-day streak" : "\(ledger.currentStreak)-day streak"
            streakDetail = ledger.nextStreakBadge.map { "\($0 - ledger.currentStreak) to the \($0)-day badge" } ?? "Every streak badge earned"
            streakNote = "Longest: \(ledger.longestStreak) days. A day counts once it earns a star."
            week = (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: start) }.map { day in
                WeekDay(label: day == start ? "Today" : TokenmeterService.weekdayLetter.string(from: day),
                        active: ledger.days[UsageStore.dayFormat.string(from: day)]?.active == true, today: day == start)
            }

            achievementsNote = ledger.awards.isEmpty
                ? "Nothing yet. The first level comes at \(compactTokens(economy.lifetimeUnit)) lifetime tokens." : ""
            achievements = ledger.awards.prefix(4).map(award)
            var locked: [Locked] = []
            if let next = ledger.nextLevel, let end = ledger.levelEnd {
                locked.append(Locked(kind: next.evolution == nil ? "level" : "evolution",
                                     title: next.lockedTitle,
                                     detail: "At \(compactTokens(end)) lifetime tokens"))
            }
            if let badge = ledger.nextStreakBadge {
                locked.append(Locked(kind: "streak", title: "\(badge)-day streak", detail: "\(badge - ledger.currentStreak) more days in a row"))
            }
            self.locked = locked
            announcement = gizmo.announcement

            let unlocked = Set(gizmo.unlockedAccessories)
            specialtiesNote = GizmoSpecialtyText.note
            battle = gizmo.battle
            specialties = gizmo.specialties.map {
                Specialty(id: $0.specialty.rawValue, title: $0.title ?? $0.specialty.titles[0], tier: $0.tier, rule: $0.specialty.rule,
                          detail: GizmoSpecialtyText.detail($0), fraction: $0.fraction, today: GizmoSpecialtyText.today($0))
            }
            wardrobeDetail = "\(unlocked.count) of \(GizmoAccessory.allCases.count) unlocked · one per slot"
            wardrobe = GizmoAccessory.allCases.map { accessory in
                let owned = unlocked.contains(accessory.rawValue), worn = outfit.contains(accessory)
                return Accessory(name: accessory.rawValue, slot: accessory.slot.rawValue, owned: owned, wearing: worn,
                                 detail: owned ? (worn ? "Wearing" : "In the closet") : accessory.unlockedBy)
            }

            let set = gizmo.state.economy
            var calibration = ""
            if set.preset == .auto {
                calibration = set.calibratedAt.map { "Set from your history on \(TokenmeterService.mediumDate.string(from: $0))." }
                    ?? "Using Regular until there are \(GizmoEconomy.daysToCalibrate) active days of history."
            }
            settings = Settings(
                preset: set.preset.rawValue,
                presets: GizmoEconomy.Preset.allCases.map { Choice(id: $0.rawValue, title: $0.title) },
                blueStar: "every \(compactTokens(set.inputUnit)) input tokens",
                purpleStar: "every \(compactTokens(set.outputUnit)) output tokens",
                goldStar: "every \(GizmoEconomy.starsPerGold) stars",
                firstLevel: "\(compactTokens(set.lifetimeUnit)) lifetime tokens",
                calibration: calibration,
                rewardsNote: "Auto sets the prices so a typical day earns about \(GizmoEconomy.starsPerTypicalDay) blue and \(GizmoEconomy.starsPerTypicalDay) purple stars, then keeps them, so busier days earn more. After \(GizmoEconomy.dailySoftCap) stars in a day, stars come at a quarter of the rate. Changing this recounts every reward from your history.",
                humor: gizmo.state.humor.rawValue,
                humors: GizmoPersonality.HumorSetting.allCases.map { Choice(id: $0.rawValue, title: $0.title) },
                humorNote: "Rotate daily switches between Sarcastic, Wholesome, Unhinged and Corporate parody each day. Gizmo doesn’t repeat any of the last \(GizmoPersonality.memory) lines it said.",
                notify: gizmo.state.notify,
                sync: gizmo.syncStatus,
                presence: gizmo.state.guide.presence.rawValue,
                presences: GizmoPresence.allCases.map { Choice(id: $0.rawValue, title: $0.title) },
                presenceNote: gizmo.state.guide.presence.detail,
                mutedPages: gizmo.state.guide.mutedPages.sorted().map { GizmoGuide.title($0) },
                mutedKinds: gizmo.state.guide.mutedKinds.values.filter { $0 > Date() }.count,
                snoozed: gizmo.state.guide.snoozed(Date()),
                explained: gizmo.state.guide.explained.count,
                tourGuideFigures: GizmoGuide.tourGuideFigures,
                tourGuide: gizmo.tourGuide,
                ask: gizmo.state.guide.ask)
        }
    }
}
#endif
