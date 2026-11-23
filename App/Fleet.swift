#if canImport(Combine)
import Combine
#endif
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(SwiftUI) && !TOKENMETER_SERVICE
import SwiftUI
#endif

/// Other machines running Tokenmeter (or the Linux service), read through their status endpoints and shown on
/// the Monitor next to this one. A machine is added by address in Settings; it must have its status endpoint
/// on and open to the network. The Linux service keeps the same list for the KDE app (`GET /machines`).
@MainActor
final class FleetStore: ObservableObject {
    static let shared = FleetStore()
    private static let key = "fleetPeers"

    struct Peer: Identifiable, Equatable {
        /// The address as the user typed it: "studio.local" or "studio.local:7733".
        let address: String
        var report: StatusReport?
        /// When it last answered.
        var seen: Date?
        /// Why the last ask got no report, in a few words ("No answer in 6 seconds"); nil when it got one.
        var problem: String?
        var id: String { address }
        /// Answered within the last half minute.
        var isOnline: Bool { seen.map { Date().timeIntervalSince($0) < 30 } ?? false }
        /// The machine's host without the port: "studio.local" for "studio.local:7733".
        var hostOnly: String { FleetStore.hostOnly(address) }
    }

    /// "studio.local" for "studio.local:7733", "fe80::1" for "[fe80::1]:7733".
    nonisolated static func hostOnly(_ address: String) -> String {
        if address.hasPrefix("["), let end = address.firstIndex(of: "]") { return String(address[address.index(after: address.startIndex)..<end]) }
        if address.filter({ $0 == ":" }).count == 1, let colon = address.firstIndex(of: ":") { return String(address[..<colon]) }
        return address
    }

    /// The name a connected machine reports, for an address Tokenmeter calls it at.
    func machineName(at host: String) -> String? {
        peers.first { $0.hostOnly.lowercased() == host.lowercased() }?.report?.host
    }

    @Published private(set) var peers: [Peer]
    private var tasks: [Task<Void, Never>] = []
    private var backoff = PollBackoff()

    /// The usage and request history of the machines that share it (see `SharedHistory`), by address. Kept in
    /// memory only and dropped when a machine stops sharing or is removed. `historyVersion` changes when any
    /// of it does.
    private(set) var histories: [String: SharedHistory] = [:]
    /// Machines that answered that they don't share their history.
    private(set) var historyRefused: Set<String> = []
    @Published private(set) var historyVersion = 0
    private var historyAsked = Date.distantPast
    /// Seconds between two looks at the machines' histories.
    private static let historyInterval = 30.0

    /// The findings and forecasts of the machines that share their usage history, by address (`SharedInsights`).
    @Published private(set) var insights: [String: SharedInsights] = [:]

    /// Each machine's charts for the Servers page (`MachineHistory`), by address: fetched with its status, only
    /// what is new each time, and kept in memory only.
    @Published private(set) var machineHistories: [String: MachineHistory] = [:]

    private init() {
        peers = (Prefs.defaults.stringArray(forKey: Self.key) ?? []).map { Peer(address: $0) }
    }

    /// Adds a machine by host name or address, with an optional ":port". Returns why it wasn't added: not a host
    /// name or address, already listed, or this machine's own status endpoint; nil once it is added.
    @discardableResult
    func add(_ address: String) -> String? {
        let address = address.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "http://", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !address.isEmpty, let url = Self.url(for: address) else { return "“\(address)” isn't a host name or address." }
        guard !peers.contains(where: { $0.address == address }) else { return "“\(address)” is already listed." }
        if let host = url.host, (url.port ?? StatusReport.defaultPort) == Self.ownPort,
           Self.isThisMachine(host, addresses: Self.ownAddresses(), hostName: Self.ownHostName()) {
            return "“\(address)” is \(Self.thisMachine) itself. Its own servers are on the Monitor already; add other computers here."
        }
        peers.append(Peer(address: address))
        save()
        // The app watches the machines it lists itself; the service, which shares their history with Gizmo and
        // the Machine Room, is told too.
        if ServiceLink.isClient { _ = ServiceLink.change("POST", "/machines", json: ["address": address]) }
        // A machine added by address is asked into the mesh: adding it here is the approval on this side.
        if MeshStore.shared.isOwner { MeshStore.shared.ask(address, invite: true) }
        return nil
    }

    /// Lists a member of the mesh, so it is read like any machine added by hand. Nothing is asked or told.
    func adopt(_ address: String) {
        guard !peers.contains(where: { MeshLogic.same($0.address, address) }) else { return }
        peers.append(Peer(address: address))
        save()
    }

    /// Takes a machine off the list when it leaves the mesh. What it sent so far is kept.
    func drop(_ address: String) {
        guard peers.contains(where: { $0.address == address }) else { return }
        peers.removeAll { $0.address == address }
        save()
    }

    /// The window's list follows the one the service keeps: members join it and leave it there.
    private func followSaved() {
        guard ServiceLink.isClient else { return }
        let saved = Prefs.defaults.stringArray(forKey: Self.key) ?? []
        guard saved != peers.map(\.address) else { return }
        peers = saved.map { address in peers.first { $0.address == address } ?? Peer(address: address) }
    }

    #if os(macOS)
    static let thisMachine = "this Mac"
    #else
    static let thisMachine = "this computer"
    #endif
    #if os(macOS) && !TOKENMETER_SERVICE
    /// The port this machine's own status endpoint listens on.
    static var ownPort: Int { StatusEndpoint.port }
    #else
    /// The port this machine's own status endpoint listens on; the service sets it as it starts.
    static var ownPort = StatusReport.defaultPort
    #endif

    /// Whether `host` (a name or an address, IPv6 with or without brackets) names this machine: a loopback or
    /// unspecified address, one of `addresses` (its network addresses), or its host name, short or with
    /// ".local" or a domain.
    nonisolated static func isThisMachine(_ host: String, addresses: [String], hostName: String) -> Bool {
        var host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host.hasSuffix(".") { host.removeLast() }
        if let percent = host.firstIndex(of: "%") { host = String(host[..<percent]) }
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasPrefix("127.") || host == "0.0.0.0" { return true }
        if host.contains(":"), let mapped = host.components(separatedBy: "::ffff:").last, mapped.contains("."), host.hasPrefix("::ffff:") {
            return isThisMachine(mapped, addresses: addresses, hostName: hostName)
        }
        if host == "::1" || host == "::" || host == "0:0:0:0:0:0:0:1" { return true }
        if addresses.contains(where: { $0.lowercased() == host }) { return true }
        let name = hostName.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !name.isEmpty, !host.contains(":"), Int(host.split(separator: ".").last ?? "") == nil else { return false }
        let short = name.split(separator: ".").first.map(String.init) ?? name
        return [name, short, short + ".local", name + ".local"].contains(host)
    }

    /// This machine's network addresses, IPv4 and IPv6, without scope.
    nonisolated static func ownAddresses() -> [String] {
        var found: [String] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return found }
        defer { freeifaddrs(list) }
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let address = entry.pointee.ifa_addr else { continue }
            let family = Int32(address.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            let length = family == AF_INET ? MemoryLayout<sockaddr_in>.size : MemoryLayout<sockaddr_in6>.size
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(length), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                var text = String(cString: buffer)
                if let percent = text.firstIndex(of: "%") { text = String(text[..<percent]) }
                if !found.contains(text) { found.append(text) }
            }
        }
        return found
    }

    nonisolated static func ownHostName() -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        return gethostname(&buffer, buffer.count) == 0 ? String(cString: buffer) : ""
    }

    func remove(_ address: String) {
        // A member is removed for every member; a machine still being asked is no longer asked.
        if MeshStore.shared.isOwner { MeshStore.shared.removeMember(at: address) }
        peers.removeAll { $0.address == address }
        historyRefused.remove(address)
        insights[address] = nil
        if histories.removeValue(forKey: address) != nil { historyVersion += 1 }
        machineHistories.removeValue(forKey: address)
        // Its Machine Room recordings stay: a machine that is removed keeps its place in the past.
        save()
        if ServiceLink.isClient {
            _ = ServiceLink.change("DELETE", "/machines?address=" + (address.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? address))
        }
    }

    /// An engine saved on one of the machines, with whose it is.
    struct SharedEngine: Identifiable, Equatable {
        /// The machine's address as it was added, and the name it gives itself.
        let machine: String
        let machineName: String
        let engine: StatusReport.Engine
        /// Where the engine listens, as this machine would reach it ("studio:8080").
        let address: String
        var id: String { machine + "/" + engine.id }
    }

    /// The engines saved on every machine that has answered, in the machines' order. A machine that has stopped
    /// answering keeps the ones it last sent.
    var sharedEngines: [SharedEngine] {
        peers.flatMap { peer -> [SharedEngine] in
            guard let report = peer.report else { return [] }
            return (report.engines ?? []).map {
                SharedEngine(machine: peer.address, machineName: report.host, engine: $0, address: report.address(of: $0))
            }
        }
    }

    private func save() {
        Prefs.defaults.set(peers.map(\.address), forKey: Self.key)
        Prefs.defaults.synchronize()
    }

    /// "host", "host:port" or "[v6]:port" to the machine's status URL.
    nonisolated static func url(for address: String) -> URL? {
        var host = address, port = StatusReport.defaultPort
        if let colon = address.lastIndex(of: ":"), !address[colon...].contains("]"),
           address.hasPrefix("[") || address.filter({ $0 == ":" }).count == 1 {
            guard let value = Int(address[address.index(after: colon)...]), (1...65535).contains(value) else { return nil }
            host = String(address[..<colon])
            port = value
        }
        if host.contains(":") && !host.hasPrefix("[") { host = "[\(host)]" }
        guard !host.isEmpty, !host.contains(" "), !host.contains("/") else { return nil }
        return URL(string: "http://\(host):\(port)/status")
    }

    /// Asks the machines for their reports, their charts and their histories, each on its own clock: a slow
    /// answer to one (a long usage history over Wi-Fi) must never hold up the others, or the machines would go
    /// unasked for longer than `Peer.isOnline` allows and show as not answering though they do.
    func start() {
        guard tasks.isEmpty else { return }
        for step in [{ (store: FleetStore) in await store.poll() },
                     { (store: FleetStore) in await store.pollMachines() },
                     { (store: FleetStore) in await store.pollHistories() }] {
            tasks.append(Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    await step(self)
                    try? await Task.sleep(nanoseconds: UInt64(self.pollInterval * 1_000_000_000))
                }
            })
        }
    }

    /// Seconds between asks: five while someone is looking or a server is up here or there, twelve while nothing
    /// runs and nobody looks, which still asks a machine twice within the half minute it counts as answering.
    private var pollInterval: TimeInterval {
        EngineMonitor.shared.watched || EngineMonitor.shared.servers.contains(where: \.isUp)
            || remoteCards.contains { $0.server.status == "online" } ? 5 : 12
    }

    /// Asks every machine at once. One that keeps not answering is asked less often.
    private func poll() async {
        followSaved()
        let addresses = peers.map(\.address)
        backoff.keep(Set(addresses))
        let due = addresses.filter { backoff.isDue($0) }
        guard !due.isEmpty else { return }
        let answers = await withTaskGroup(of: (String, Fetched).self) { group in
            // A machine asked while nobody looks here is told so, so the asking doesn't keep it from resting.
            let watched = EngineMonitor.shared.watched
            for address in due { group.addTask { (address, await FleetStore.fetch(address, watched: watched)) } }
            var answers: [String: Fetched] = [:]
            for await (address, answer) in group { answers[address] = answer }
            return answers
        }
        var found: [String: StatusReport] = [:]
        var problems: [String: String] = [:]
        for (address, answer) in answers {
            switch answer {
            case .report(let report, let problem):
                found[address] = report
                if let problem { problems[address] = problem }
            case .failed(let problem): problems[address] = problem
            }
        }
        for address in due { backoff.note(address, answered: found[address] != nil) }
        for (address, problem) in problems where problem != peers.first(where: { $0.address == address })?.problem {
            FleetStore.log("\(address): \(problem)")
        }
        var updated = peers
        for index in updated.indices where answers[updated[index].address] != nil {
            let address = updated[index].address
            updated[index].problem = problems[address]
            if let report = found[address] {
                updated[index].report = report
                updated[index].seen = Date()
            }
        }
        // The list may have changed while the machines were asked.
        let current = Set(peers.map(\.address))
        peers = updated.filter { current.contains($0.address) } + peers.filter { peer in !updated.contains { $0.address == peer.address } }
    }

    /// Asks the machines that are answering for their history: every half minute, and at once a machine that
    /// has just come up. One that has sent its history is asked only for the requests since.
    private func pollHistories() async {
        let online = peers.filter(\.isOnline).map(\.address)
        let everyone = Date().timeIntervalSince(historyAsked) >= Self.historyInterval
        let due = everyone ? online : online.filter { histories[$0] == nil && !historyRefused.contains($0) }
        guard !due.isEmpty else { return }
        if everyone { historyAsked = Date() }
        let asks = due.map { ($0, histories[$0]?.rows.last?.time ?? 0) }
        let answers = await withTaskGroup(of: (String, HistoryAnswer).self) { group in
            for (address, since) in asks { group.addTask { (address, await FleetStore.fetchHistory(address, since: since)) } }
            var answers: [(String, HistoryAnswer)] = []
            for await answer in group { answers.append(answer) }
            return answers
        }
        let listed = Set(peers.map(\.address))
        var changed = false
        for (address, answer) in answers where listed.contains(address) {
            switch answer {
            case .shared(var history):
                // The answer holds the requests since the last one; the earlier ones are kept, for as long as
                // that machine keeps them itself.
                if let before = histories[address], let last = before.rows.last?.time {
                    history.rows = before.rows + history.rows.filter { $0.time > last }
                }
                // Agent replies come the same way, since the last request asked for.
                if let before = histories[address], let since = before.rows.last?.time {
                    history.agents = (before.agents ?? []).filter { $0.time <= since } + (history.agents ?? []).filter { $0.time > since }
                }
                let earliestAgent = Date().timeIntervalSince1970 - Double(AgentHistoryStore.keepDays) * 86_400
                history.agents?.removeAll { $0.time < earliestAgent }
                let earliest = Date().timeIntervalSince1970 - Double(RequestLogStore.keepDays) * 86_400
                if let first = history.rows.first, first.time < earliest { history.rows.removeAll { $0.time < earliest } }
                if history.rows.count > RequestLogStore.limit { history.rows.removeFirst(history.rows.count - RequestLogStore.limit) }
                histories[address] = history
                historyRefused.remove(address)
                changed = true
                // A machine that shares its history fills in the Machine Room's stretches this one wasn't running.
                RoomBackfillStore.shared.check(address)
            case .refused:
                historyRefused.insert(address)
                if histories.removeValue(forKey: address) != nil { changed = true }
            case .silent: break
            }
        }
        if changed { historyVersion += 1 }
        // Findings come with the history: only from machines that share it, and dropped when they stop.
        let sharing = Set(histories.keys)
        insights = insights.filter { sharing.contains($0.key) }
        guard everyone, !sharing.isEmpty else { return }
        let found = await withTaskGroup(of: (String, SharedInsights?).self) { group in
            for address in sharing { group.addTask { (address, await FleetStore.fetchInsights(address)) } }
            var found: [(String, SharedInsights?)] = []
            for await answer in group { found.append(answer) }
            return found
        }
        for (address, answer) in found where histories[address] != nil {
            if let answer { insights[address] = answer } else { insights[address] = nil }
        }
    }

    private nonisolated static func fetchInsights(_ address: String) async -> SharedInsights? {
        guard let status = url(for: address), var parts = URLComponents(url: status, resolvingAgainstBaseURL: false) else { return nil }
        parts.path = SharedInsights.path
        parts.query = nil
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        guard let (data, response) = try? await MeshFetch.data(for: request, peer: address), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? StatusReport.decoder.decode(SharedInsights.self, from: data)
    }

    /// The machines that answer but don't share their usage history, by name.
    var notSharing: [String] {
        peers.filter { $0.isOnline && historyRefused.contains($0.address) }.map { $0.report?.host ?? $0.address }
    }

    /// The connected machines' findings, by machine, for the Insights pages; only those that share.
    var fleetInsights: [FleetInsights] {
        peers.compactMap { peer in
            insights[peer.address].map { FleetInsights(machine: peer.address, shared: $0) }
        }
    }

    /// Asks each machine that answers, and reports its own figures, for its charts since the last answer.
    private func pollMachines() async {
        let due = peers.filter { $0.isOnline && $0.report?.machine != nil }.map(\.address)
        guard !due.isEmpty else { return }
        let asks = due.map { address -> (String, Double, Double) in
            let known = machineHistories[address]
            return (address, known?.recent.last?.time.timeIntervalSince1970 ?? 0, known?.minutes.last?.time.timeIntervalSince1970 ?? 0)
        }
        let answers = await withTaskGroup(of: (String, MachineHistory?).self) { group in
            for (address, since, minutesSince) in asks {
                group.addTask { (address, await FleetStore.fetchMachine(address, since: since, minutesSince: minutesSince)) }
            }
            var answers: [String: MachineHistory] = [:]
            for await (address, history) in group { if let history { answers[address] = history } }
            return answers
        }
        let listed = Set(peers.map(\.address))
        var updated = machineHistories.filter { listed.contains($0.key) }
        for (address, newer) in answers where listed.contains(address) {
            var history = updated[address] ?? MachineHistory()
            history.merge(newer)
            updated[address] = history
        }
        if updated != machineHistories { machineHistories = updated }
    }

    private nonisolated static func fetchMachine(_ address: String, since: Double, minutesSince: Double) async -> MachineHistory? {
        guard let status = url(for: address), var parts = URLComponents(url: status, resolvingAgainstBaseURL: false) else { return nil }
        parts.path = MachineHistory.path
        parts.queryItems = [URLQueryItem(name: "since", value: String(format: "%.3f", since)),
                            URLQueryItem(name: "minutesSince", value: String(format: "%.3f", minutesSince))]
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        guard let (data, response) = try? await MeshFetch.data(for: request, peer: address),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? StatusReport.decoder.decode(MachineHistory.self, from: data)
    }

    private enum HistoryAnswer {
        case shared(SharedHistory)
        /// The machine answered that it doesn't share its history, or is a version that can't.
        case refused
        case silent
    }

    private nonisolated static func fetchHistory(_ address: String, since: Double) async -> HistoryAnswer {
        guard let status = url(for: address), var parts = URLComponents(url: status, resolvingAgainstBaseURL: false) else { return .silent }
        parts.path = SharedHistory.path
        parts.queryItems = [URLQueryItem(name: "since", value: String(format: "%.3f", since))]
        guard let url = parts.url else { return .silent }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        // Says who is reading, so that machine can tell when it doesn't read this one back (see `SharedHistory.readers`).
        request.setValue(StatusReport.machineName, forHTTPHeaderField: SharedHistory.readerHeader)
        guard let (data, response) = try? await MeshFetch.data(for: request, peer: address), let http = response as? HTTPURLResponse else { return .silent }
        if http.statusCode == 200, let history = try? SharedHistory.decoder.decode(SharedHistory.self, from: data) { return .shared(history) }
        return http.statusCode == 403 || http.statusCode == 404 ? .refused : .silent
    }

    /// Seconds to wait for a machine's report. A Mac whose app is busy drawing can take a moment to answer.
    private nonisolated static let timeout = 6.0

    enum Fetched {
        /// A report, with what had to be left out of it when part of it couldn't be read.
        case report(StatusReport, problem: String?)
        case failed(String)
    }

    private nonisolated static func fetch(_ address: String, watched: Bool = true) async -> Fetched {
        guard let status = url(for: address), let url = watched ? status : URL(string: status.absoluteString + "?watch=0") else {
            return .failed("Not an address")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        let data: Data, response: URLResponse
        do {
            let asked = request
            (data, response) = try await withDeadline(timeout + 6) { try await MeshFetch.data(for: asked, peer: address) }
        } catch {
            return .failed(describe(error))
        }
        guard let http = response as? HTTPURLResponse else { return .failed("Not an HTTP answer") }
        guard http.statusCode == 200 else {
            return .failed(http.statusCode == 404 ? "Answered 404: not a Tokenmeter status endpoint on that port"
                                                  : "Answered HTTP \(http.statusCode)")
        }
        return decode(data)
    }

    /// The report in a status answer. When only the machine's own figures (the Servers page) can't be read,
    /// which a newer or older version can cause, the rest is kept rather than the whole machine shown as down.
    nonisolated static func decode(_ data: Data) -> Fetched {
        do {
            return .report(try StatusReport.decoder.decode(StatusReport.self, from: data), problem: nil)
        } catch {
            let reason = describe(decoding: error)
            if var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                if let message = object["error"] as? String, object["host"] == nil { return .failed(message) }
                if object.isEmpty { return .failed("Sent an empty report: update Tokenmeter on that machine") }
                if object.removeValue(forKey: "machine") != nil,
                   let trimmed = try? JSONSerialization.data(withJSONObject: object),
                   let report = try? StatusReport.decoder.decode(StatusReport.self, from: trimmed) {
                    return .report(report, problem: "Its machine figures couldn't be read (\(reason))")
                }
            }
            return .failed("Sent a report this version can't read (\(reason))")
        }
    }

    private nonisolated static func describe(_ error: Error) -> String {
        guard let error = error as? URLError else { return error.localizedDescription }
        switch error.code {
        case .timedOut: return "No answer in \(Int(timeout)) seconds"
        case .cannotConnectToHost: return "Connection refused: the status endpoint there is off or closed to the network"
        case .cannotFindHost: return "Host not found"
        case .notConnectedToInternet, .networkConnectionLost: return "Network unreachable"
        default: return error.localizedDescription
        }
    }

    /// `work`, given up after `seconds` even if the request's own timeout never fires, so one stuck connection
    /// can't hold a machine's polling up for good.
    private nonisolated static func withDeadline<Value: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async throws -> Value) async throws -> Value {
        // Not a task group: that would wait for the stuck request at its end. Whichever finishes first answers.
        let once = Once()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Value, Error>) in
            let worker = Task {
                do {
                    let value = try await work()
                    if once.claim() { continuation.resume(returning: value) }
                } catch {
                    if once.claim() { continuation.resume(throwing: error) }
                }
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                if once.claim() {
                    worker.cancel()
                    continuation.resume(throwing: URLError(.timedOut))
                }
            }
        }
    }

    /// True for the first caller only.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }

    /// Where a report didn't decode: "servers[0].port: expected a number".
    private nonisolated static func describe(decoding error: Error) -> String {
        func path(_ context: DecodingError.Context) -> String {
            context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? "." + $0.stringValue }.joined()
                .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        }
        switch error as? DecodingError {
        case .keyNotFound(let key, let context)?:
            let at = path(context)
            return "\(at.isEmpty ? "" : at + ".")\(key.stringValue) missing"
        case .typeMismatch(_, let context)?, .valueNotFound(_, let context)?: return "\(path(context)): \(context.debugDescription)"
        case .dataCorrupted(let context)?: return "\(path(context).isEmpty ? "not JSON" : path(context)): \(context.debugDescription)"
        default: return error.localizedDescription
        }
    }

    /// One line on the service's or app's standard error, so `journalctl --user -u tokenmeter` shows it.
    private nonisolated static func log(_ line: String) {
        FileHandle.standardError.write(Data("Other machines: \(line)\n".utf8))
    }
}

/// An oMLX model paired with a prefill helper, from a status report's servers: the ones reading through it first.
struct HelpedModel: Identifiable {
    let model: String
    let helper: PrefillHelper
    var id: String { model }

    static func of(_ servers: [StatusReport.Server]) -> [HelpedModel] {
        servers.compactMap { server -> HelpedModel? in
            guard let helper = server.extras?.prefillHelper, !helper.name.isEmpty else { return nil }
            return HelpedModel(model: server.model, helper: helper)
        }
        .sorted { $0.reading && !$1.reading }
    }
    private var reading: Bool { helper.reading }
}

#if canImport(SwiftUI) && !TOKENMETER_SERVICE
/// The Monitor's "Machines" section: this machine first, then one card per machine added under Other Machines,
/// each with its GPU, memory, speed, servers and network (2026-11-19).
struct FleetSection: View {
    @ObservedObject var fleet = FleetStore.shared
    @ObservedObject var monitor = EngineMonitor.shared
    /// Opens the Usage page, from this machine's card.
    var showUsage: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Machines", detail: fleet.peers.isEmpty ? nil : "Others read from each machine's Tokenmeter status endpoint")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14, alignment: .top)], spacing: 14) {
                PeerCard(peer: FleetStore.Peer(address: "this machine", report: StatusReport.current(history: false), seen: Date(), problem: nil),
                         here: true, showUsage: showUsage)
                ForEach(fleet.peers) { PeerCard(peer: $0) }
            }
        }
    }
}

private struct PeerCard: View {
    let peer: FleetStore.Peer
    /// This machine's own card: no address, a swap note, and a link to Usage.
    var here = false
    var showUsage: () -> Void = {}
    @ObservedObject var fleet = FleetStore.shared

    private func name(_ host: String) -> String { fleet.machineName(at: host) ?? host }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(peer.report?.host ?? peer.address).font(.sized(.headline)).lineLimit(1)
                    Text((here ? ["This machine", peer.report?.chip] : [peer.report?.chip, peer.report?.host == nil ? nil : peer.address])
                            .compactMap { $0 }.joined(separator: "  ·  "))
                        .font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(peer.isOnline ? "Online" : "No Answer").font(.sized(.caption).weight(.semibold))
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(Capsule().fill((peer.isOnline ? Tone.green : Tone.grey).opacity(0.85))).foregroundStyle(Tone.onTone)
            }
            if let report = peer.report, peer.isOnline {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(String(format: "%.1f", report.totals.throughput)).font(.system(size: TextLook.pt(22), weight: .semibold, design: .monospaced))
                    Text("tok/s").font(.sized(.caption).monospaced()).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(report.totals.online)/\(report.totals.servers) servers").font(.sized(.caption).monospacedDigit()).foregroundStyle(.secondary)
                }
                if let gpu = report.system.gpuPercent {
                    meter("GPU", gpu / 100, String(format: "%.0f%%", gpu), tint: Tone.violet)
                }
                if report.system.memoryTotalGB > 0 {
                    let used = report.system.memoryTotalGB - report.system.memoryAvailableGB
                    let pressure = report.system.memoryPressure, swap = report.system.swapUsedGB
                    meter("Memory", used / report.system.memoryTotalGB,
                          String(format: "%.0f of %.0f GB", used, report.system.memoryTotalGB),
                          tint: pressure >= 4 ? Tone.red : pressure >= 2 ? Tone.amber : Tone.pink)
                    Text((pressure >= 4 ? "Memory pressure critical.  " : pressure >= 2 ? "Memory pressure elevated.  " : "")
                         + (swap > 0.05 ? String(format: "%.1f GB of swap in use. Swapping slows inference sharply.", swap) : "No swap in use."))
                        .font(.sized(.caption2)).fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(pressure >= 4 ? Tone.red : pressure >= 2 || swap > 0.05 ? Tone.amber : Color.secondary)
                }
                ForEach(report.servers.prefix(6)) { server in
                    HStack(spacing: 6) {
                        Circle().fill(server.isUp ? Tone.green : Color.secondary.opacity(0.4)).frame(width: 7, height: 7)
                        Text(server.model).font(.sized(.caption)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 6)
                        Text(server.isUp ? (server.generationTPS.map { String(format: "%.0f tok/s", $0) } ?? server.engine) : server.status.capitalized)
                            .font(.sized(.caption).monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                if report.servers.count > 6 {
                    Text("and \(report.servers.count - 6) more").font(.sized(.caption2)).foregroundStyle(.secondary)
                }
                HStack {
                    Text("Today: \(compactTokens(report.today.prompt + report.today.output)) tokens in \(report.today.requests) requests"
                         + (here ? report.today.streak.map { "  ·  \($0)-day streak" } ?? "" : ""))
                        .font(.sized(.caption2)).foregroundStyle(.tertiary).lineLimit(1)
                    Spacer(minLength: 6)
                    if here { Button("View Usage", action: showUsage).buttonStyle(.link).font(.sized(.caption2)) }
                }
                network(report)
            } else {
                Text((peer.seen == nil
                     ? "Nothing from \(peer.address) yet. On that machine, switch on the status endpoint and \"Let Other Machines Read It\" in Tokenmeter's settings."
                     : "No answer from \(peer.address) since \(peer.seen!.formatted(date: .omitted, time: .shortened)).")
                     + (peer.problem.map { "\n\($0)." } ?? ""))
                    .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .card()
    }

    /// The machine's network, from traffic already flowing: its cards, the machines it called with round trip and
    /// jitter, and oMLX's prefill offload. Tokenmeter sends nothing only to measure it.
    @ViewBuilder private func network(_ report: StatusReport) -> some View {
        let cards = Array((report.system.network ?? []).prefix(3))
        let links = Array((report.system.links ?? []).prefix(4))
        let sending = Array((report.system.helperTraffic ?? []).prefix(3))
        let helped = Array(HelpedModel.of(report.servers).prefix(3))
        if !cards.isEmpty || !links.isEmpty || !helped.isEmpty || !sending.isEmpty {
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                Text("Network").font(.sized(.caption).weight(.semibold)).foregroundStyle(.secondary)
                ForEach(cards, id: \.name) { card in
                    HStack(spacing: 6) {
                        Text(card.name).font(.sized(.caption).weight(.medium))
                        if let link = card.linkName { Text(link).font(.sized(.caption2)).foregroundStyle(.secondary) }
                        Spacer()
                        Text("↓ \(NetworkWords.rate(card.receivedPerSecond))  ↑ \(NetworkWords.rate(card.sentPerSecond))")
                            .font(.sized(.caption).monospacedDigit())
                    }
                    .help("Bytes a second through \(card.name) since the last refresh, from the counters the system keeps for it.")
                }
                ForEach(links, id: \.host) { link in
                    HStack(spacing: 6) {
                        Circle().fill(Tone.blue).frame(width: 6, height: 6)
                        Text("to \(name(link.host))").font(.sized(.caption)).lineLimit(1)
                        Spacer()
                        Text("\(NetworkWords.milliseconds(link.roundTripMs))  ·  jitter \(NetworkWords.milliseconds(link.jitterMs))")
                            .font(.sized(.caption).monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .help(NetworkWords.linkMethod)
                }
                ForEach(helped) { entry in
                    HStack(spacing: 6) {
                        Circle().fill(entry.helper.reading ? Tone.lime : Tone.grey).frame(width: 6, height: 6)
                        Text((entry.helper.reading ? "Prefill via " : "Prefill helper ") + name(entry.helper.name) + "  ·  " + entry.model)
                            .font(.sized(.caption)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 6)
                        Text(entry.helper.reading && entry.helper.held != nil
                             ? (entry.helper.used.map { "\($0)/" } ?? "") + "\(entry.helper.held!) layers"
                             : entry.helper.stateWords.lowercased())
                            .font(.sized(.caption).monospacedDigit())
                            .foregroundStyle(entry.helper.reading ? Tone.lime : Color.secondary)
                    }
                    .help(entry.helper.line + (entry.helper.lastLine.map { "\n" + $0 } ?? ""))
                }
                ForEach(sending, id: \.peer) { flow in
                    HStack(spacing: 6) {
                        Circle().fill(Tone.lime).frame(width: 6, height: 6)
                        Text("Prefill helper → \(name(flow.peer))").font(.sized(.caption)).lineLimit(1)
                        Spacer()
                        Text("↑ \(NetworkWords.rate(flow.sentPerSecond))").font(.sized(.caption).monospacedDigit()).foregroundStyle(Tone.lime)
                    }
                    .help(NetworkWords.helperMethod)
                }
            }
        }
    }

    private func meter(_ title: String, _ fraction: Double, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.sized(.caption)).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                ProgressView(value: max(0, min(1, fraction))).tint(tint)
                Text(value).font(.sized(.caption).monospacedDigit()).fixedSize()
            }
        }
    }
}

/// What another machine's Tokenmeter says about an engine saved there: the server or servers it stands for,
/// with their figures. Read-only: the engine is edited and removed on its own machine.
struct RemoteEngineView: View {
    let remote: AppStore.RemoteEngine
    @ObservedObject var fleet = FleetStore.shared

    var body: some View {
        let peer = fleet.peers.first { $0.address == remote.machine }
        let shared = fleet.sharedEngines.first { $0.machine == remote.machine && $0.engine.id == remote.id }
        PageScaffold(title: shared?.engine.name ?? "Engine", subtitle: subtitle(shared)) {
            Label("This engine is saved on \(shared?.machineName ?? remote.machine)’s Tokenmeter and shown here as that machine reports it. Edit or remove it there.",
                  systemImage: "network")
                .font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let peer, let report = peer.report, let shared {
                let servers = report.servers(for: shared.engine)
                if !peer.isOnline {
                    notice("No Answer", "\(remote.machine) has stopped answering, so its figures can't be shown.")
                } else if servers.isEmpty {
                    notice("Not Running", "\(shared.machineName) finds no server at \(shared.address).")
                } else {
                    ForEach(servers) { RemoteServerCard(server: $0) }
                }
            } else {
                notice("No Longer Shared", "\(remote.machine) no longer lists this engine. It may have been removed there.")
            }
        }
    }

    private func subtitle(_ shared: FleetStore.SharedEngine?) -> String {
        guard let shared else { return remote.machine }
        return "\(shared.engine.kindName) · \(shared.address) · from \(shared.machineName)’s Tokenmeter"
    }

    private func notice(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.sized(.headline))
            Text(detail).font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.card()
    }
}

/// Whose history Usage and Performance show: every machine's together, this Mac's, or one of the machines that
/// share theirs. `selection` is "all", "here" or a machine's address. Shows nothing until a machine shares.
struct MachinePicker: View {
    @Binding var selection: String
    @ObservedObject var fleet = FleetStore.shared

    var body: some View {
        if !fleet.sharers.isEmpty {
            Picker("Machine", selection: Binding(get: { fleet.resolved(MachineScope(selection)).text }, set: { selection = $0 })) {
                Text("All Machines").tag("all")
                Text("This Mac").tag("here")
                Divider()
                ForEach(fleet.sharers) { Text($0.name).tag($0.address) }
            }
            .labelsHidden().fixedSize()
            .help("All Machines adds up this Mac and the machines that share their usage history. A server two machines both watch is counted once.")
        }
    }
}

/// One server from another machine's status report, with the figures that report carries. On the Monitor it
/// also says which machine reports it.
struct RemoteServerCard: View {
    let server: StatusReport.Server
    /// The name of the machine that reports it, for a badge; nil where the page already says.
    var machine: String? = nil
    /// The name the card is folded under on the Monitor; nil leaves it unfoldable.
    var foldKey: String? = nil
    @AppStorage(CollapsedCards.key, store: Prefs.defaults) private var collapsedCards = ""

    private var folded: Bool { foldKey.map { CollapsedCards.contains(collapsedCards, $0) } ?? false }

    /// The figures the report has for this server, in the order a server card shows them.
    private var figures: [(title: String, value: String, key: String?)] {
        var figures: [(title: String, value: String, key: String?)] = []
        if let speed = server.generationTPS { figures.append(("Generation", String(format: "%.1f tok/s", speed), "generationTPS")) }
        if let speed = server.promptTPS { figures.append(("Prompt", String(format: "%.1f tok/s", speed), "promptTPS")) }
        if let count = server.activeRequests { figures.append(("Active Req.", "\(count)", "activeRequests")) }
        if let count = server.deferredRequests { figures.append(("Deferred Req.", "\(count)", "deferredRequests")) }
        if let count = server.tokensGenerated { figures.append(("Tokens Gen.", compactTokens(count), "tokensGenerated")) }
        if let count = server.promptTokens { figures.append(("Prompt Tokens", compactTokens(count), "promptTokens")) }
        if let count = server.requestsServed { figures.append(("Requests", "\(count)", "requestsServed")) }
        if let speed = server.averageGenerationTPS { figures.append(("Avg. Generation", String(format: "%.1f tok/s", speed), nil)) }
        if let used = server.memoryUsedGB { figures.append(("Memory", String(format: "%.1f GB", used), "memoryUsedGB")) }
        if let context = server.usableContext ?? server.contextTokens { figures.append(("Context", shortTokens(context), nil)) }
        if let rate = server.cacheHitRate { figures.append(("Cache Hit Rate", String(format: "%.1f%%", rate * 100), "cacheHitRate")) }
        return figures
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(server.model).font(.sized(.headline)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text(server.status.capitalized).font(.sized(.caption).weight(.semibold))
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(Capsule().fill((server.isUp ? Tone.green : Tone.grey).opacity(0.85))).foregroundStyle(Tone.onTone)
                if let foldKey {
                    CollapseButton(collapsed: folded) {
                        withAnimation(.snappy) { collapsedCards = CollapsedCards.toggled(collapsedCards, foldKey) }
                    }
                }
            }
            HStack(spacing: 6) {
                if let machine { Badge(text: machine, color: Tone.blue, symbol: "network").help("Reported by \(machine)’s Tokenmeter") }
                Badge(text: ":\(String(server.port))")
                Badge(text: server.engine)
                if let version = server.version { Badge(text: "v\(version)") }
            }
            if !folded { content }
        }.card()
    }

    /// Everything under the header and badges, which a folded card hides.
    @ViewBuilder private var content: some View {
        let figures = self.figures
        if !figures.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 20, alignment: .leading)], alignment: .leading, spacing: 12) {
                ForEach(figures, id: \.title) { figure in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(figure.title).font(.sized(.caption)).foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            // The grade the other machine sent; none from a Tokenmeter before grades.
                            FigureMark(name: figure.title, figure: figure.key.flatMap { server.figures?[$0] })
                                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                            Text(figure.value).font(.sized(.callout, design: .monospaced).weight(.semibold))
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        if let figures = server.figures, server.isUp {
            TelemetryMeter(rows: Confidence.telemetry(kind: Facility.kind(of: server.engine), figures: figures))
        }
        if let extras = server.extras { ServerInsights(extras: extras, figures: server.figures ?? [:]) }
        if let warning = server.warning {
            Text(warning).font(.sized(.caption)).foregroundStyle(Tone.amber).fixedSize(horizontal: false, vertical: true)
        }
        if let failure = server.failure {
            Text(failure).font(.sized(.caption)).foregroundStyle(Tone.red).fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif
