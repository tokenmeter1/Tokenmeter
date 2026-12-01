import Foundation

/// How much an alert matters: what a channel takes (Settings › Alerts › Where Alerts Go) and how loudly it says it.
enum AlertSeverity: String, Codable, CaseIterable, Comparable, Sendable {
    case info, warning, critical

    var rank: Int { self == .critical ? 2 : self == .warning ? 1 : 0 }
    var label: String { self == .critical ? "Critical" : self == .warning ? "Warning" : "Info" }
    static func < (lhs: AlertSeverity, rhs: AlertSeverity) -> Bool { lhs.rank < rhs.rank }
}

/// Something worth interrupting the user for, or the all clear for one that was.
struct MonitorAlert: Codable, Equatable, Sendable {
    /// Stable per subject, so a newer alert about the same thing replaces the older one, and its all clear has the
    /// same id.
    var id: String
    var title: String
    var body: String
    var severity: AlertSeverity
    /// True for the all clear: what the alert was about has eased.
    var resolved: Bool
    /// The machine it is about, by name, set when it is handed to the mesh's sender; nil means this one.
    var machine: String?

    init(id: String, title: String, body: String, severity: AlertSeverity = .warning, resolved: Bool = false, machine: String? = nil) {
        self.id = id
        self.title = title
        self.body = body
        self.severity = severity
        self.resolved = resolved
        self.machine = machine
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        body = try values.decodeIfPresent(String.self, forKey: .body) ?? ""
        severity = try values.decodeIfPresent(AlertSeverity.self, forKey: .severity) ?? .warning
        resolved = try values.decodeIfPresent(Bool.self, forKey: .resolved) ?? false
        machine = try values.decodeIfPresent(String.self, forKey: .machine)
    }
}

/// Decides when the monitor should speak up. It is fed what the monitor sees every few seconds and answers
/// with the alerts that are due, and the all clear for each one said once it has eased; it keeps only what it
/// needs to not repeat itself. No UI or system calls here.
struct AlertRules {
    struct Options: Equatable {
        var serverDown = false
        var memoryPressure = false
        var swapGrowth = false
        /// The Machines section's machines: one runs hot or is throttled, its disk is nearly full, or another
        /// machine stops answering.
        var tooHot = false
        var diskFull = false
        var machineOffline = false
        var any: Bool { serverDown || memoryPressure || swapGrowth || tooHot || diskFull || machineOffline }
    }

    /// A machine of the Machines section as the alerts see it.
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
    /// Servers said to have stopped, by key, with their name and place: their coming back is the all clear.
    private var stopped: [String: (name: String, place: String)] = [:]
    private var hot: Set<String> = []
    private var full: Set<String> = []
    /// What was said (rather than only noticed with its alert off), so only those get an all clear.
    private var saidHot: Set<String> = []
    private var saidFull: Set<String> = []
    private var saidSilent: Set<String> = []
    private var pressureSaid = false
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
            if let was = stopped.removeValue(forKey: key) {
                alerts.append(MonitorAlert(id: "down:\(key)", title: "\(was.name) is answering again",
                                           body: "\(was.place) answers again.", severity: .critical, resolved: true))
            }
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
                stopped[key] = (server.name, server.place)
                alerts.append(MonitorAlert(id: "down:\(key)", title: "\(server.name) stopped",
                                           body: "\(server.place) is no longer answering.", severity: .critical))
            }
        }

        // Memory pressure: once when it turns critical, again only after it has eased.
        if pressure >= 4 {
            if !pressureAlerted, options.memoryPressure {
                pressureSaid = true
                alerts.append(MonitorAlert(id: "memory", title: "Memory pressure is critical",
                                           body: String(format: "%.1f GB of memory is available. Models slow down sharply when macOS has to swap.", availableGB)))
            }
            pressureAlerted = true
        } else if pressure <= 1 {
            pressureAlerted = false
            if pressureSaid {
                pressureSaid = false
                alerts.append(MonitorAlert(id: "memory", title: "Memory pressure has eased",
                                           body: String(format: "%.1f GB of memory is available again.", availableGB), resolved: true))
            }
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

    /// The Machines section's alerts: a machine too hot or throttled, a disk nearly full, another machine that
    /// has stopped answering. Each is said once and again only after it has eased.
    mutating func check(machines: [Machine], options: Options) -> [MonitorAlert] {
        var alerts: [MonitorAlert] = []
        for machine in machines {
            // By name, so the same machine seen from two machines of the mesh is one alert at the sender.
            let offlineID = "offline:\(machine.name.lowercased())"
            if machine.online {
                answered.insert(machine.id)
                silent.remove(machine.id)
                if saidSilent.remove(machine.id) != nil {
                    alerts.append(MonitorAlert(id: offlineID, title: "\(machine.name) is answering again",
                                               body: "Tokenmeter on \(machine.id) answers again.", severity: .critical, resolved: true))
                }
            }
            if !machine.online, machine.id != "here", answered.contains(machine.id), !silent.contains(machine.id) {
                silent.insert(machine.id)
                if options.machineOffline {
                    saidSilent.insert(machine.id)
                    alerts.append(MonitorAlert(id: offlineID, title: "\(machine.name) stopped answering",
                                               body: "Tokenmeter on \(machine.id) hasn't answered for half a minute.", severity: .critical))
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
                        saidHot.insert(machine.id)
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
                if saidHot.remove(machine.id) != nil {
                    alerts.append(MonitorAlert(id: "hot:\(machine.id)", title: "\(machine.name) has cooled down",
                                               body: "Its processor and graphics card are back under the hot mark.", resolved: true))
                }
            }

            if let disk = stats.disk, disk.totalGB > 0 {
                let floor = max(Self.diskGB, disk.totalGB * Self.diskShare)
                if disk.freeGB < floor {
                    if !full.contains(machine.id) {
                        full.insert(machine.id)
                        if options.diskFull {
                            saidFull.insert(machine.id)
                            alerts.append(MonitorAlert(id: "disk:\(machine.id)", title: "\(machine.name)'s disk is nearly full",
                                                       body: String(format: "%.1f GB of %.0f GB is free where the home folder is. Downloading another model may fail.", disk.freeGB, disk.totalGB)))
                        }
                    }
                } else if disk.freeGB > floor * 2 {
                    full.remove(machine.id)
                    if saidFull.remove(machine.id) != nil {
                        alerts.append(MonitorAlert(id: "disk:\(machine.id)", title: "\(machine.name)'s disk has room again",
                                                   body: String(format: "%.0f GB of %.0f GB is free.", disk.freeGB, disk.totalGB), resolved: true))
                    }
                }
            }
        }
        return alerts
    }
}
