import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// How long the calls Tokenmeter already makes take, by the machine and port they go to. Tokenmeter never sends
/// anything only to measure the network: every time here is a call it makes anyway, to an engine's stats or to
/// another machine's Tokenmeter.
///
/// The fastest call to a machine in the last minute stands for the network's round trip to it (a call can't be
/// faster than the network, and the quickest one spends next to nothing in the server). How much the calls vary
/// above it is the jitter. A server's reaction time is its typical call less that round trip: what is left is
/// the server taking its time, as oMLX does while a long prompt is being read.
final class NetworkTimings: @unchecked Sendable {
    static let shared = NetworkTimings()

    /// What the calls to one machine took in the last minute, in milliseconds.
    struct Link: Codable, Equatable {
        /// The machine's address as Tokenmeter calls it.
        var host: String
        /// The fastest call: the network's round trip, plus the little a server needs to answer.
        var roundTripMs: Double
        /// How much slower than the fastest the slower calls ran (the 90th percentile less the fastest).
        var jitterMs: Double
        var calls: Int
        /// The last call, in seconds since 1970.
        var lastAt: Double
    }

    private struct Call { let at: Date; let seconds: Double; let port: Int }
    private let lock = NSLock()
    private var calls: [String: [Call]] = [:]
    /// How far back a figure looks.
    static let window: TimeInterval = 60

    /// Notes one finished call (any answer, an error code too: the network carried it).
    func note(_ url: URL?, seconds: Double, at date: Date = Date()) {
        guard let url, let host = url.host, seconds.isFinite, seconds >= 0 else { return }
        let port = url.port ?? (url.scheme == "https" ? 443 : 80)
        lock.lock(); defer { lock.unlock() }
        var list = calls[host.lowercased(), default: []]
        list.append(Call(at: date, seconds: seconds, port: port))
        let cutoff = date.addingTimeInterval(-Self.window)
        if let first = list.firstIndex(where: { $0.at >= cutoff }), first > 0 { list.removeFirst(first) }
        if list.count > 400 { list.removeFirst(list.count - 400) }
        calls[host.lowercased()] = list
    }

    /// Every machine called in the last minute, this machine's own addresses left out (no network crossed).
    func links(now: Date = Date()) -> [Link] {
        lock.lock(); let all = calls; lock.unlock()
        return all.keys.sorted().compactMap { host in
            guard !Self.isLocal(host) else { return nil }
            return Self.link(host, all[host] ?? [], now: now)
        }
    }

    /// The round trip to a machine, in milliseconds; 0 for this machine; nil when nothing went there lately.
    func roundTripMs(to host: String, now: Date = Date()) -> Double? {
        if Self.isLocal(host) { return 0 }
        lock.lock(); let list = calls[host.lowercased()] ?? []; lock.unlock()
        return Self.link(host, list, now: now)?.roundTripMs
    }

    /// How long a server takes to answer, less the network's round trip: the typical (median) call to its port
    /// in the last minute. Nil until it has been called at least 3 times.
    func reactionMs(host: String, port: Int, now: Date = Date()) -> Double? {
        lock.lock(); let list = calls[host.lowercased()] ?? []; lock.unlock()
        let cutoff = now.addingTimeInterval(-Self.window)
        let own = list.filter { $0.port == port && $0.at >= cutoff }.map(\.seconds).sorted()
        guard own.count >= 3 else { return nil }
        let typical = own[own.count / 2] * 1000
        let trip = Self.isLocal(host) ? 0 : (Self.link(host, list, now: now)?.roundTripMs ?? 0)
        return max(0, typical - trip)
    }

    private static func link(_ host: String, _ list: [Call], now: Date) -> Link? {
        let cutoff = now.addingTimeInterval(-window)
        let recent = list.filter { $0.at >= cutoff }
        guard let last = recent.last else { return nil }
        let times = recent.map { $0.seconds * 1000 }.sorted()
        let fastest = times[0]
        let slow = times[min(times.count - 1, Int((Double(times.count - 1) * 0.9).rounded()))]
        return Link(host: host, roundTripMs: round(fastest * 100) / 100, jitterMs: round((slow - fastest) * 100) / 100,
                    calls: times.count, lastAt: last.at.timeIntervalSince1970)
    }

    static func isLocal(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return ["127.0.0.1", "localhost", "::1", "0.0.0.0"].contains(host) || host.hasPrefix("127.")
    }

    /// Forgets everything (tests).
    func clear() { lock.lock(); calls = [:]; lock.unlock() }
}

/// The words both apps use for the network figures.
enum NetworkWords {
    static let reactionHelp = "How long the server takes to answer Tokenmeter's calls, less the network's round trip: high while the network is fine means the server is busy, as oMLX is while it reads a long prompt."
    static let reactionMethod = "The typical (median) time of Tokenmeter's calls to this server in the last minute, less the fastest call to its machine. Tokenmeter sends nothing extra to measure it."
    static let linkMethod = "The fastest of the calls Tokenmeter already made to that machine in the last minute; jitter is how much slower the slower ones ran. Nothing is sent only to measure."

    /// "214 MB/s", "940 KB/s", "12 B/s".
    static let peerMethod = "Counted by the kernel on this machine's open connections to that machine: every program's, over the last few seconds. Resends are the share of segments sent to it that went again. Nothing is sent only to measure."
    static let helperMethod = "What the oMLX prefill helper on this machine sends to the Mac it helps, from the byte counts the kernel keeps for its open connections (ports 8851 and 8852). Nothing is sent only to measure."

    static func rate(_ bytesPerSecond: Double) -> String {
        if bytesPerSecond >= 1_000_000_000 { return String(format: "%.2f GB/s", bytesPerSecond / 1_000_000_000) }
        if bytesPerSecond >= 1_000_000 { return String(format: bytesPerSecond >= 100_000_000 ? "%.0f MB/s" : "%.1f MB/s", bytesPerSecond / 1_000_000) }
        if bytesPerSecond >= 1_000 { return String(format: "%.0f KB/s", bytesPerSecond / 1_000) }
        return String(format: "%.0f B/s", bytesPerSecond)
    }

    /// "0.6 ms", "12 ms", "1.2 s".
    static func milliseconds(_ ms: Double) -> String {
        if ms >= 1000 { return String(format: "%.1f s", ms / 1000) }
        if ms >= 10 { return String(format: "%.0f ms", ms) }
        return String(format: "%.1f ms", ms)
    }
}
