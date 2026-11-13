import Foundation

/// Something worth interrupting the user for.
struct MonitorAlert: Equatable {
    /// Stable per subject, so a newer alert about the same thing replaces the older one.
    let id: String
    let title: String
    let body: String
}

/// Decides when the monitor should speak up. It is fed what the monitor sees every few seconds and answers
/// with the alerts that are due; it keeps only what it needs to not repeat itself. No UI or system calls here.
struct AlertRules {
    struct Options: Equatable {
        var serverDown = false
        var memoryPressure = false
        var swapGrowth = false
        var any: Bool { serverDown || memoryPressure || swapGrowth }
    }

    /// A server must have been up this long before its stopping is news, so one that is starting up and
    /// flapping stays quiet.
    static let settledAfter: TimeInterval = 30
    /// A server must be gone this long before the alert, so a restart or one missed answer stays quiet.
    static let goneAfter: TimeInterval = 10
    /// Swap must grow by this many GB within `swapWindow` seconds, while a model is working.
    static let swapGrowthGB = 1.0
    static let swapWindow: TimeInterval = 60
    /// Seconds before swap growth is mentioned again.
    static let swapQuiet: TimeInterval = 600

    private struct Server {
        var name: String
        var place: String
        var upSince: Date
        var goneSince: Date?
    }

    private var servers: [String: Server] = [:]
    private var pressureAlerted = false
    private var swap: [(at: Date, gb: Double)] = []
    private var swapAlerted: Date?

    /// One server across its cards: the engine entry and port. A server that shows a card per model is up
    /// while any card is, so a model being unloaded is not the server stopping.
    static func serverKey(_ snapshot: ServerSnapshot) -> String {
        "\(snapshot.id.split(separator: ":").first ?? Substring(snapshot.id)):\(snapshot.host):\(snapshot.port)"
    }

    mutating func check(servers snapshots: [ServerSnapshot], pressure: Int, availableGB: Double, swapGB: Double,
                        options: Options, now: Date = Date()) -> [MonitorAlert] {
        var alerts: [MonitorAlert] = []

        // Servers that stopped answering.
        let up = Dictionary(grouping: snapshots.filter(\.isUp), by: Self.serverKey)
        for (key, cards) in up {
            let name = cards.count == 1 ? cards[0].model : "\(cards[0].engine) (\(cards.count) models)"
            let local = cards[0].host == "127.0.0.1" || cards[0].host == "localhost"
            let place = "\(cards[0].engine) on \(local ? "" : cards[0].host):\(cards[0].port)"
            if servers[key] == nil {
                servers[key] = Server(name: name, place: place, upSince: now)
            } else {
                servers[key]?.name = name
                servers[key]?.goneSince = nil
            }
        }
        for (key, server) in servers where up[key] == nil {
            guard let gone = server.goneSince else {
                // Gone before it settled: forget it. Otherwise start counting.
                if now.timeIntervalSince(server.upSince) < Self.settledAfter { servers[key] = nil } else { servers[key]?.goneSince = now }
                continue
            }
            guard now.timeIntervalSince(gone) >= Self.goneAfter else { continue }
            servers[key] = nil
            if options.serverDown {
                alerts.append(MonitorAlert(id: "down:\(key)", title: "\(server.name) stopped",
                                           body: "\(server.place) is no longer answering."))
            }
        }

        // Memory pressure: once when it turns critical, again only after it has eased.
        if pressure >= 4 {
            if !pressureAlerted, options.memoryPressure {
                alerts.append(MonitorAlert(id: "memory", title: "Memory pressure is critical",
                                           body: String(format: "%.1f GB of memory is available. Models slow down sharply when macOS has to swap.", availableGB)))
            }
            pressureAlerted = true
        } else if pressure <= 1 {
            pressureAlerted = false
        }

        // Swap growing while a model works.
        swap.append((now, swapGB))
        swap.removeAll { now.timeIntervalSince($0.at) > Self.swapWindow }
        let working = snapshots.contains { $0.isUp && (($0.activeRequests ?? 0) > 0 || ($0.generationTPS ?? 0) > 0) }
        if working, let oldest = swap.first, swapGB - oldest.gb >= Self.swapGrowthGB,
           swapAlerted.map({ now.timeIntervalSince($0) >= Self.swapQuiet }) ?? true {
            swapAlerted = now
            if options.swapGrowth {
                alerts.append(MonitorAlert(id: "swap", title: "Swap is growing",
                                           body: String(format: "Swap grew by %.1f GB in the last minute, to %.1f GB, while a model is working. The model may not fit in memory.", swapGB - oldest.gb, swapGB)))
            }
        }
        return alerts
    }
}
