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
                        tip: "\(entry.name): no request was timed in the last hour. Tokenmeter times a request when the engine lists it, or when it goes through the Engine Proxy.")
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
