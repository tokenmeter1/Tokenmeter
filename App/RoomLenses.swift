import Foundation

/// The Machine Room's Topology and Performance lenses: the same campus as boxes and lines, and as bars on
/// shared scales. Both are worked out here, so the Mac and the KDE app only lay them out. Foundation only.

/// What Tokenmeter has seen of who sends requests: today's use by server, today's timed requests, and the
/// latest notes from the proxy and the agent reporters.
struct RoomTraffic {
    /// Today's use of each server, keyed as `UsageStore.serverKey` names it. Its clients are who asked.
    var usage: [String: DayUsage] = [:]
    /// The requests timed today, oldest first.
    var requests: [LoggedRequest] = []
    /// The latest notes from the proxy and the agent reporters, oldest first.
    var notes: [RequestNote] = []
    /// True when as many notes are kept as ever are, so older ones may have been dropped.
    var notesFull = false
    /// The day the usage is of, as the cards say it: "today", or "that day" in a replay.
    var day = "today"
}

enum RoomLenses {
    /// How far back the timed figures look.
    static let span: TimeInterval = 3600

    /// The server a facility's requests are logged under. Nil for a connected machine's, whose requests are
    /// timed and named on that machine.
    static func key(_ facility: FacilityState) -> String? {
        guard facility.machineID == "here" else { return nil }
        let parts = facility.endpoint.split(separator: ":")
        guard let port = parts.last.flatMap({ Int($0) }) else { return nil }
        return UsageStore.serverKey(host: parts.dropLast().joined(separator: ":"), port: port)
    }

    /// The port of "127.0.0.1:8080"; empty when the endpoint has none.
    static func port(_ facility: FacilityState) -> String {
        facility.endpoint.split(separator: ":").last.flatMap { Int($0) }.map { "\($0)" } ?? ""
    }

    /// The requests timed for a facility since a moment, oldest first. A server holding several models has a
    /// facility for each, so there the model has to match too.
    static func rows(of facility: FacilityState, campus: CampusState, scene: CampusScene, in requests: [LoggedRequest],
                     since: Date) -> [LoggedRequest] {
        guard let key = key(facility) else { return [] }
        let after = since.timeIntervalSince1970
        let rows = requests.filter { $0.time >= after && $0.server == key }
        guard campus.facilities.filter({ Self.key($0) == key }).count > 1,
              let model = scene.buildings.first(where: { $0.id == facility.id })?.model else { return rows }
        return rows.filter { $0.model == model }
    }

    /// The middle value, so one slow request doesn't speak for the hour.
    static func middle(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
    }

    /// The typical wait for the first token of a facility's requests in the last hour, in seconds.
    static func firstToken(_ facility: FacilityState, campus: CampusState, scene: CampusScene, traffic: RoomTraffic,
                           now: Date) -> Double? {
        middle(rows(of: facility, campus: campus, scene: scene, in: traffic.requests, since: now.addingTimeInterval(-span))
            .compactMap(\.firstToken))
    }

    /// 62.7 as "62.7" and 40 as "40".
    static func figure(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? "\(Int(rounded))" : String(format: "%.1f", rounded)
    }

    /// 1,900,000 as "1.9M", 212,400 as "212k", 1,480 as "1.5k".
    static func short(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000) }
        if count >= 100_000 { return String(format: "%.0fk", Double(count) / 1_000) }
        if count >= 1_000 { return String(format: "%.1fk", Double(count) / 1_000) }
        return "\(count)"
    }

    /// A scale's top: the least it may be, or the largest value rounded up to a step when that is more.
    static func top(_ values: [Double], least: Double, step: Double) -> Double {
        max(least, ((values.max() ?? 0) / step).rounded(.up) * step)
    }
}

// MARK: - The Topology lens

/// Who sends requests, the engines on each machine and the models they hold, as observed. A client is only
/// drawn with a solid line to an engine when Tokenmeter has seen its traffic there, through the proxy, an
/// agent report or the engine's own request list. An engine that is reachable but whose clients nobody named
/// hangs on "Unknown clients" by a dashed line.
///
/// Everything is placed on a sheet `width` wide and `height` tall, as the concept's drawing is, and the views
/// scale the sheet to the room they have.
struct RoomTopology: Encodable, Equatable {
    /// What a box's hover card says.
    struct Tip: Encodable, Equatable {
        var title: String
        /// The state beside a coloured dot; empty for none.
        var status = ""
        var tone = ""
        var sub = ""
        /// A figure and what it is.
        var rows: [[String]] = []
        var foot = ""
    }

    struct Client: Encodable, Equatable, Identifiable {
        var id: String
        var name: String
        /// How Tokenmeter knows of it: "agent report", "through the proxy", "named by the engine" or
        /// "not observed".
        var via: String
        /// False for "Unknown clients", drawn dim with dashed lines.
        var known: Bool
        var y: Double
        /// The engines it is drawn to, by their ids.
        var to: [String]
        var tip: Tip
    }

    struct Engine: Encodable, Equatable, Identifiable {
        /// The facility's id: a double-click goes inside it.
        var id: String
        /// "llama.cpp :8080".
        var name: String
        var status: String
        var tone: String
        /// True for one that isn't running: drawn dim, with a dashed line to its model.
        var dim: Bool
        var y: Double
        var model: String
        /// "21.4 GB", or why the memory isn't known.
        var holds: String
        var tip: Tip
        var modelTip: Tip
    }

    /// The outline round a machine's engines.
    struct Frame: Encodable, Equatable, Identifiable {
        var id: String
        /// "FORGE", or "RACK BOX · UNREACHABLE".
        var name: String
        var y: Double
        var height: Double
        var dashed: Bool
    }

    var clients: [Client] = []
    var engines: [Engine] = []
    var frames: [Frame] = []
    var height = 200.0

    // The sheet, as the concept draws it.
    static let width = 860.0
    static let box = 44.0
    static let clientX = 20.0, clientWidth = 190.0
    static let frameX = 300.0, frameWidth = 250.0
    static let engineX = 320.0, engineWidth = 200.0
    static let modelX = 640.0, modelWidth = 200.0
    /// From one engine to the next on a machine, and the extra step to the next machine.
    static let pitch = 65.0, between = 20.0
    static let unknown = "unknown"

    static func of(_ campus: CampusState, scene: CampusScene, traffic: RoomTraffic = RoomTraffic(), now: Date) -> RoomTopology {
        var topology = RoomTopology()
        func building(_ facility: FacilityState) -> CampusScene.Building? { scene.buildings.first { $0.id == facility.id } }

        // Who asked each engine today. A server with several models has an engine box for each, and a client
        // is only drawn to the ones its requests named, when its requests say.
        let today = traffic.requests
        var asked: [String: [String]] = [:]
        var names: [String] = []
        for facility in campus.facilities {
            guard let key = RoomLenses.key(facility), let model = building(facility)?.model else { continue }
            let shared = campus.facilities.filter { RoomLenses.key($0) == key }.count > 1
            for (name, tokens) in traffic.usage[key]?.clients ?? [:] where name != DayUsage.unidentified && tokens > 0 {
                if shared {
                    let models = Set(today.filter { $0.server == key && ($0.client == name || $0.outsideBy == name) }.map(\.model)
                        + traffic.notes.filter { $0.server == key && $0.client == name }.map(\.model)).subtracting(["", "—"])
                    if !models.isEmpty, !models.contains(model) { continue }
                }
                asked[facility.id, default: []].append(name)
                if !names.contains(name) { names.append(name) }
            }
        }
        func tokens(_ name: String) -> Int {
            Set(campus.facilities.compactMap(RoomLenses.key)).reduce(0) { $0 + (traffic.usage[$1]?.clients[name] ?? 0) }
        }
        names.sort { (tokens($0), $1) > (tokens($1), $0) }

        // The engines, machine by machine.
        var y = 40.0
        for plot in campus.plots {
            let own = campus.facilities(on: plot.id).filter { building($0) != nil }
            guard !own.isEmpty else { continue }
            topology.frames.append(Frame(id: plot.id, name: plot.name.uppercased() + (plot.online ? "" : " · UNREACHABLE"),
                                         y: y - 8, height: Double(own.count) * pitch - 5, dashed: !plot.online))
            for facility in own {
                guard let building = building(facility) else { continue }
                let port = RoomLenses.port(facility)
                let status = status(facility, building: building, plot: plot, now: now)
                let memory = facility.memoryGB.known ? facility.memoryGB.value.flatMap { $0 > 0 ? String(format: "%.1f GB", $0) : nil } : nil
                let first = RoomLenses.firstToken(facility, campus: campus, scene: scene, traffic: traffic, now: now)
                let who = asked[facility.id] ?? []
                var rows: [[String]] = []
                func flow() {
                    if facility.throughput.known, let value = facility.throughput.value {
                        rows.append([String(format: "%.1f", max(0, value)), "Tokens a second out"])
                    }
                }
                switch facility.mode {
                case "full":
                    let busy = max(0, facility.active.value ?? 0)
                    rows.append(["\(busy)" + (building.limitKnown ? " / \(facility.desks.value ?? building.desks)" : ""),
                                 building.limitKnown ? "Slots answering a request" : "Requests being answered"])
                    if building.queue >= 0 { rows.append(["\(building.queue)", "Waiting for a slot"]) }
                    flow()
                    rows.append([first.map { String(format: "%.1f s", $0) } ?? "–", "Wait for the first token"])
                    if facility.served.known, let served = facility.served.value {
                        rows.append([RoomInside.grouped(served), "Finished since start"])
                    }
                    rows.append([memory ?? "–", "Memory"])
                case "flow":
                    flow()
                    if facility.active.known, let busy = facility.active.value {
                        rows.append(["\(max(0, busy))", "Requests being answered"])
                    } else {
                        rows.append(["–", "Requests not reported"])
                    }
                    if let first { rows.append([String(format: "%.1f s", first), "Wait for the first token"]) }
                    rows.append([memory ?? "–", "Memory"])
                case "loaded":
                    if facility.desks.known, let slots = facility.desks.value, slots > 0 {
                        rows.append(["\(slots)", "Parallel slots configured"])
                    }
                    rows.append(["–", "Activity not visible"])
                    rows.append([memory ?? "–", "Memory"])
                case "loading":
                    rows.append([memory ?? "–", "Loaded so far"])
                default:
                    rows.append([facility.lastSeen.map { RoomDrawers.ago($0, now: now) } ?? "–", "Last seen"])
                }
                let clients = who.isEmpty ? (facility.isUp ? "not known" : "none seen") : who.joined(separator: ", ")
                var holds = [[memory ?? "–", "In memory"]]
                if let context = facility.modules.first?.context, context.known, let size = context.value, size > 0 {
                    holds.append([RoomInside.short(size), "Context window"])
                }
                topology.engines.append(Engine(
                    id: facility.id, name: port.isEmpty ? facility.engine : "\(facility.engine) :\(port)", status: status,
                    tone: building.tone, dim: facility.mode == "dark", y: y, model: building.model,
                    holds: memory ?? (facility.isUp ? "memory not reported" : facility.mode == "loading" ? "loading" : "stale"),
                    tip: Tip(title: port.isEmpty ? facility.engine : "\(facility.engine) · port \(port)", status: status,
                             tone: building.tone, sub: "\(building.model) · \(facility.machine)", rows: rows,
                             foot: "Clients: \(clients). Double-click to go inside."),
                    modelTip: Tip(title: "Model vault", sub: building.model, rows: holds)))
                y += pitch
            }
            y += between
        }
        topology.height = topology.engines.isEmpty ? 200 : y - 8

        // The clients, the busiest first, and last the one that stands for everybody nobody named.
        let hourAgo = now.addingTimeInterval(-RoomLenses.span)
        for name in names {
            let to = topology.engines.filter { asked[$0.id]?.contains(name) == true }.map(\.id)
            let rows = today.filter { $0.client == name || $0.outsideBy == name }
            let notes = traffic.notes.filter { $0.client == name }
            let agent = rows.contains { $0.outsideBy == name }
            let via = agent ? "agent report" : rows.contains { $0.client == name } ? "named by the engine" : "through the proxy"
            var figures: [[String]] = []
            func average(_ values: [Double], _ label: String) {
                guard !values.isEmpty else { return }
                figures.append([String(format: "%.1f s", values.reduce(0, +) / Double(values.count) / 1000), label])
            }
            let prompt: Int, cached: Int
            if rows.isEmpty {
                // Only the proxy saw it, and it keeps its latest notes rather than the whole day.
                let recent = notes.filter { $0.at >= hourAgo }
                let more = traffic.notesFull && (traffic.notes.first?.at ?? now) >= hourAgo
                figures.append(["\(recent.count)\(more ? "+" : "")", "Requests in the last hour"])
                figures.append([RoomLenses.short(tokens(name)), "Tokens \(traffic.day)"])
                average(notes.compactMap(\.ttftMs), "Average wait for the first token")
                average(notes.compactMap(\.durationMs), "Average request time")
                prompt = notes.reduce(0) { $0 + $1.prompt }
                cached = notes.reduce(0) { $0 + $1.cached }
            } else {
                figures.append(["\(rows.filter { $0.time >= hourAgo.timeIntervalSince1970 }.reduce(0) { $0 + $1.requests })",
                                "Requests in the last hour"])
                prompt = rows.reduce(0) { $0 + $1.prompt }
                cached = rows.reduce(0) { $0 + $1.cached }
                figures.append([RoomLenses.short(prompt), "Prompt tokens \(traffic.day)"])
                figures.append([RoomLenses.short(rows.reduce(0) { $0 + $1.output }), "Tokens written \(traffic.day)"])
                average(rows.compactMap { $0.firstToken.map { $0 * 1000 } }, "Average wait for the first token")
                average(rows.compactMap { $0.outsideTotalMs ?? $0.totalMs }, "Average request time")
            }
            // A cache share of nothing is as likely not to have been reported as to be none, so it isn't shown.
            if prompt > 0, cached > 0 {
                figures.append(["\(Int((Double(cached) / Double(prompt) * 100).rounded()))%", "Of its prompt tokens came from cache"])
            }
            let sessions = Set(rows.compactMap(\.session)).count
            if agent, sessions > 0 { figures.append(["\(sessions)", sessions == 1 ? "Agent session \(traffic.day)" : "Agent sessions \(traffic.day)"]) }
            let last = max(rows.last?.time ?? 0, notes.last?.at.timeIntervalSince1970 ?? 0)
            let seen = last > 0 ? " · last request \(RoomDrawers.ago(Date(timeIntervalSince1970: last), now: now))" : ""
            let note = agent ? "Reported by the agent itself, so its sessions are known."
                : via == "named by the engine" ? "Named by the engine in its own list of requests."
                : "Seen by the proxy, so every request is timed. Sessions and tool time are not known."
            topology.clients.append(Client(id: name, name: name, via: via, known: true, y: 0, to: to,
                                           tip: Tip(title: name, sub: via + seen, rows: figures, foot: note)))
        }

        // Unknown clients: every engine that answers but that nobody was named for, and every one where a
        // good part of today's tokens has no name on it.
        let nameless = campus.facilities.filter { facility in
            guard facility.isUp, building(facility) != nil else { return false }
            guard let key = RoomLenses.key(facility) else { return true }
            guard asked[facility.id]?.isEmpty == false else { return true }
            let clients = traffic.usage[key]?.clients ?? [:], all = clients.values.reduce(0, +)
            return all > 0 && Double(clients[DayUsage.unidentified] ?? 0) / Double(all) > 0.1
        }
        if !nameless.isEmpty {
            var figures = [["\(nameless.count)", nameless.count == 1 ? "Engine whose clients are not all known"
                                                                      : "Engines whose clients are not all known"]]
            let counted = Set(campus.facilities.compactMap(RoomLenses.key)).compactMap { traffic.usage[$0]?.clients }
            let all = counted.reduce(0) { $0 + $1.values.reduce(0, +) }
            let unnamed = counted.reduce(0) { $0 + ($1[DayUsage.unidentified] ?? 0) }
            if all > 0 {
                figures.append(["\(Int((Double(unnamed) / Double(all) * 100).rounded()))%", traffic.day == "today" ? "Of today's tokens here with no client name" : "Of that day's tokens here with no client name"])
            }
            var note = "Point these clients at the Tokenmeter proxy, or install an agent reporter, to name them and time their requests."
            if nameless.contains(where: { $0.machineID != "here" }) {
                note += " Requests to a connected machine are named on that machine."
            }
            topology.clients.append(Client(id: unknown, name: "Unknown clients", via: "not observed", known: false, y: 0,
                                           to: nameless.map(\.id),
                                           tip: Tip(title: "Unknown clients", sub: "not observed · requests reach these engines directly",
                                                    rows: figures, foot: note)))
        }

        // Down the left side, evenly, and the sheet grows when there are more clients than it has room for.
        let count = topology.clients.count
        if count > 0 {
            let room = topology.height - 25 - box - 60
            let step = count > 1 ? min(120, max(56, room / Double(count - 1))) : 0
            for index in topology.clients.indices { topology.clients[index].y = 60 + Double(index) * step }
            topology.height = max(topology.height, 60 + Double(count - 1) * step + box + 25)
        }
        return topology
    }

    /// An engine's state in a word or two, as the concept's boxes say it.
    static func status(_ facility: FacilityState, building: CampusScene.Building, plot: PlotState?, now: Date) -> String {
        guard facility.isUp else {
            switch facility.connection {
            case "loading": return "Loading the model"
            case "stopping": return "Stopping"
            case "failed": return "Failed"
            default:
                let word = plot?.online == false ? "Unreachable" : "Not running"
                return facility.lastSeen.map { "\(word) · last seen \(RoomDrawers.ago($0, now: now))" } ?? word
            }
        }
        if building.queue > 0 { return "Queueing" }
        if facility.mode == "loaded" { return "Loaded · activity not visible" }
        if !facility.active.known { return facility.isWorking ? "Generating" : "Quiet" }
        return facility.isWorking ? "Active" : "Idle"
    }
}

// MARK: - The Performance lens

/// One measure per panel, so buildings and machines compare on a shared scale. A figure an engine doesn't
/// report is named, never drawn as zero.
struct RoomMeasures: Encodable, Equatable {
    struct Bar: Encodable, Equatable, Identifiable {
        var id: String
        var name: String
        /// How full the bar is, 0 to 1; -1 when there is no figure, and `text` says why.
        var share: Double
        var text: String
        /// What hovering the row says.
        var tip: String
    }

    struct Panel: Encodable, Equatable, Identifiable {
        var id: String
        var title: String
        var bars: [Bar]
    }

    var panels: [Panel] = []

    static func of(_ campus: CampusState, scene: CampusScene, traffic: RoomTraffic = RoomTraffic(), now: Date) -> RoomMeasures {
        let facilities: [(facility: FacilityState, name: String, plot: PlotState?)] = campus.facilities.compactMap { facility in
            guard let building = scene.buildings.first(where: { $0.id == facility.id }) else { return nil }
            return (facility, building.model, campus.plots.first { $0.id == facility.machineID })
        }
        func bar(_ id: String, _ name: String, _ value: Double, of top: Double, _ unit: String, tip: String = "") -> Bar {
            let text = RoomLenses.figure(value)
            return Bar(id: id, name: name, share: min(1, max(0, value / top)), text: text,
                       tip: tip.isEmpty ? "\(name): \(text) \(unit)" : tip)
        }
        func none(_ id: String, _ name: String, _ why: String, tip: String = "") -> Bar {
            Bar(id: id, name: name, share: -1, text: why, tip: tip.isEmpty ? "\(name): \(why)" : tip)
        }
        /// Why a building that isn't running has nothing to show.
        func away(_ facility: FacilityState, _ plot: PlotState?) -> String? {
            if facility.isUp { return nil }
            if facility.connection == "loading" { return "loading" }
            return plot?.online == false ? "unreachable" : "not running"
        }

        // Output.
        let speeds = facilities.compactMap { $0.facility.isUp && $0.facility.throughput.known ? $0.facility.throughput.value : nil }
        let fastest = RoomLenses.top(speeds, least: 100, step: 50)
        let output = facilities.map { entry -> Bar in
            let facility = entry.facility
            if let why = away(facility, entry.plot) { return none(facility.id, entry.name, why) }
            guard facility.throughput.known, let value = facility.throughput.value else {
                return none(facility.id, entry.name, "not reported", tip: "\(entry.name): \(facility.throughput.availability.detail(now: now))")
            }
            return bar(facility.id, entry.name, max(0, value), of: fastest, "tokens a second")
        }

        // The wait for the first token, from the requests timed in the last hour.
        let waits = facilities.map { RoomLenses.firstToken($0.facility, campus: campus, scene: scene, traffic: traffic, now: now) }
        let longest = RoomLenses.top(waits.compactMap { $0 }, least: 4, step: 2)
        let first = zip(facilities, waits).map { entry, wait -> Bar in
            let facility = entry.facility
            if let wait { return bar(facility.id, entry.name, wait, of: longest, "seconds, typical of the last hour") }
            if let why = away(facility, entry.plot), why != "loading" { return none(facility.id, entry.name, why) }
            if facility.machineID != "here" {
                return none(facility.id, entry.name, "timed on that machine",
                            tip: "\(entry.name): requests on a connected machine are timed on that machine.")
            }
            return none(facility.id, entry.name, "none timed",
                        tip: "\(entry.name): no request was timed in the last hour. Tokenmeter times a request when the engine lists it, or when it goes through the proxy.")
        }

        // Memory.
        let sizes = facilities.compactMap { $0.facility.memoryGB.known ? $0.facility.memoryGB.value : nil }
        let largest = RoomLenses.top(sizes, least: 64, step: 16)
        let memory = facilities.map { entry -> Bar in
            guard entry.facility.memoryGB.known, let value = entry.facility.memoryGB.value, value > 0 else {
                return none(entry.facility.id, entry.name, "unknown")
            }
            return bar(entry.facility.id, entry.name, value, of: largest, "GB")
        }

        // The machines.
        func machines(_ reading: (PlotState) -> Reading<Double>, least: Double, step: Double, unit: String,
                      tip: (PlotState, String) -> String = { _, _ in "" }) -> [Bar] {
            let known = campus.plots.compactMap { $0.online && reading($0).known ? reading($0).value : nil }
            let top = RoomLenses.top(known, least: least, step: step)
            return campus.plots.map { plot in
                guard plot.online else { return none(plot.id, plot.name, "unreachable") }
                guard reading(plot).known, let value = reading(plot).value else { return none(plot.id, plot.name, "not reported") }
                return bar(plot.id, plot.name, value.rounded(), of: top, unit, tip: tip(plot, RoomLenses.figure(value.rounded())))
            }
        }
        let power = machines({ $0.watts }, least: 500, step: 100, unit: "W")
        let heat = machines({ $0.hottestCelsius }, least: 110, step: 10, unit: "°C") { plot, text in
            "\(plot.name): \(text)°" + (plot.throttling ? ", slowing down" : "")
        }

        // Tokens for a watt-hour: what every building on the machine writes, over what the machine draws.
        let yields: [(plot: PlotState, value: Double?, why: String)] = campus.plots.map { plot in
            guard plot.online else { return (plot, nil, "unreachable") }
            guard plot.watts.known, let watts = plot.watts.value, watts > 0 else { return (plot, nil, "power not reported") }
            let flows = campus.facilities(on: plot.id).filter { $0.isUp && $0.throughput.known }.compactMap(\.throughput.value)
            guard !flows.isEmpty else { return (plot, nil, "speed not reported") }
            guard let value = TokenEnergy.perWattHour(tps: flows.reduce(0, +), watts: watts) else { return (plot, nil, "idle") }
            return (plot, value, "")
        }
        let best = RoomLenses.top(yields.compactMap(\.value), least: 4000, step: 1000)
        let efficiency = yields.map { entry -> Bar in
            guard let value = entry.value else { return none(entry.plot.id, entry.plot.name, entry.why) }
            return bar(entry.plot.id, entry.plot.name, value.rounded(), of: best, "tokens for a watt-hour, right now")
        }

        return RoomMeasures(panels: [Panel(id: "output", title: "Output, tok/s", bars: output),
                                     Panel(id: "first", title: "Time to first token, s", bars: first),
                                     Panel(id: "memory", title: "Memory, GB", bars: memory),
                                     Panel(id: "power", title: "Power by machine, W", bars: power),
                                     Panel(id: "heat", title: "Temperature by machine, °C", bars: heat),
                                     Panel(id: "efficiency", title: "Tokens per watt-hour, by machine", bars: efficiency)])
    }
}

// MARK: - This machine's traffic

extension RoomTraffic {
    /// What the usage store, the request log and the ledger hold about today. The Mac's Machine Room and the
    /// Linux service's `/room/campus` both read this.
    @MainActor static func current(now: Date = Date()) -> RoomTraffic {
        RoomTraffic(usage: usage(on: now), requests: requests(on: now, until: now), notes: RequestLedger.shared.recent,
                    notesFull: RequestLedger.shared.recent.count >= 50)
    }

    /// The same for a replayed moment: that day's use, and the requests timed that day up to the moment. The
    /// ledger's notes are only the latest, so a replay has none.
    @MainActor static func replayed(at moment: Date, now: Date = Date()) -> RoomTraffic {
        RoomTraffic(usage: usage(on: moment), requests: requests(on: moment, until: moment),
                    day: Calendar.current.isDate(moment, inSameDayAs: now) ? "today" : "that day")
    }

    @MainActor private static func usage(on date: Date) -> [String: DayUsage] {
        let day = UsageStore.dayFormat.string(from: date)
        return UsageStore.shared.servers.compactMapValues { $0[day] }
    }

    /// The requests timed on a day up to a moment of it, oldest first.
    @MainActor static func requests(on date: Date, until: Date) -> [LoggedRequest] {
        let start = Calendar.current.startOfDay(for: date).timeIntervalSince1970, end = until.timeIntervalSince1970
        let rows = RequestLogStore.shared.rows
        // The log is oldest first, so a day's rows are one stretch of it, found from the end.
        let to = (rows.lastIndex { $0.time <= end } ?? -1) + 1
        let from = (rows[..<to].lastIndex { $0.time < start } ?? -1) + 1
        return Array(rows[from..<to])
    }
}
