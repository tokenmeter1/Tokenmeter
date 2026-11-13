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
        /// The Servers section's machines: one runs hot or is throttled, its disk is nearly full, or another
        /// machine stops answering.
        var tooHot = false
        var diskFull = false
        var machineOffline = false
        var any: Bool { serverDown || memoryPressure || swapGrowth || tooHot || diskFull || machineOffline }
    }

    /// A machine of the Servers section as the alerts see it.
    struct Machine {
        /// "here" or the address it was added by, and the name to say.
        var id: String
        var name: String
        var online: Bool
        var stats: MachineStats?
    }

    /// Degrees from which a processor or a graphics card counts as too hot, and how far it must cool before
    /// it is mentioned again.
    static let hotCPU = 95.0
    static let hotGPU = 90.0
    static let coolBy = 10.0
    /// A disk with less free than this share, or this many GB, is nearly full; it is mentioned again once it
    /// has twice that free.
    static let diskShare = 0.05
    static let diskGB = 10.0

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
    private var hot: Set<String> = []
    private var full: Set<String> = []
    /// Machines that have answered, and those already said to have stopped.
    private var answered: Set<String> = []
    private var silent: Set<String> = []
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

    /// The Servers section's alerts: a machine too hot or throttled, a disk nearly full, another machine that
    /// has stopped answering. Each is said once and again only after it has eased.
    mutating func check(machines: [Machine], options: Options) -> [MonitorAlert] {
        var alerts: [MonitorAlert] = []
        for machine in machines {
            if machine.online { answered.insert(machine.id); silent.remove(machine.id) }
            if !machine.online, machine.id != "here", answered.contains(machine.id), !silent.contains(machine.id) {
                silent.insert(machine.id)
                if options.machineOffline {
                    alerts.append(MonitorAlert(id: "offline:\(machine.id)", title: "\(machine.name) stopped answering",
                                               body: "Tokenmeter on \(machine.id) hasn't answered for half a minute."))
                }
            }
            guard machine.online, let stats = machine.stats else { continue }

            let thermals = stats.thermals
            let cpu = thermals.cpu ?? 0, gpu = thermals.gpu ?? stats.gpu?.temperature ?? 0
            let throttled = thermals.throttling == true || thermals.state == "critical"
            if throttled || cpu >= Self.hotCPU || gpu >= Self.hotGPU {
                if !hot.contains(machine.id) {
                    hot.insert(machine.id)
                    if options.tooHot {
                        var parts: [String] = []
                        if cpu > 0 { parts.append(String(format: "CPU %.0f °C", cpu)) }
                        if gpu > 0 { parts.append(String(format: "GPU %.0f °C", gpu)) }
                        let reading = parts.isEmpty ? "" : " (" + parts.joined(separator: ", ") + ")"
                        alerts.append(MonitorAlert(id: "hot:\(machine.id)", title: "\(machine.name) is running hot",
                                                   body: (throttled ? "It is slowing down to cool off" : "It is close to slowing down to cool off")
                                                       + reading + ". Models will write more slowly until it cools."))
                    }
                }
            } else if cpu < Self.hotCPU - Self.coolBy, gpu < Self.hotGPU - Self.coolBy {
                hot.remove(machine.id)
            }

            if let disk = stats.disk, disk.totalGB > 0 {
                let floor = max(Self.diskGB, disk.totalGB * Self.diskShare)
                if disk.freeGB < floor {
                    if !full.contains(machine.id) {
                        full.insert(machine.id)
                        if options.diskFull {
                            alerts.append(MonitorAlert(id: "disk:\(machine.id)", title: "\(machine.name)'s disk is nearly full",
                                                       body: String(format: "%.1f GB of %.0f GB is free where the home folder is. Downloading another model may fail.", disk.freeGB, disk.totalGB)))
                        }
                    }
                } else if disk.freeGB > floor * 2 {
                    full.remove(machine.id)
                }
            }
        }
        return alerts
    }
}
