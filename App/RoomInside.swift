import Foundation

/// The inside of one building: the room a model works in. Desks are the requests the engine serves at once and
/// stay in place when idle; couriers carry a parcel in for each request the engine says it started and a crate
/// out for each it says it finished; the racks are the model in memory, the shelves the prompt cache, the core
/// and cooler the machine's graphics card and its heat. Like the campus, it is worked out here once, with
/// nothing left to either painter to decide, and a part the engine doesn't report is marked as not visible
/// rather than made up.
struct RoomInside: Encodable, Equatable, Identifiable {
    /// One desk: a slot the engine answers a request in.
    struct Station: Encodable, Equatable {
        var index: Int
        /// The desk's near corner and where a courier stands to reach it, in tiles of the room.
        var x: Double
        var y: Double
        var spot: Double
        /// Whether a request is being answered here. Engines report how many are running, not which slot
        /// holds which, so the busy desks fill from the first.
        var busy: Bool
        /// What Gizmo says when it stands here.
        var say: String
    }

    /// One stretch of a courier's errand: where it walks, what it carries, and how long it stands at the end.
    struct Leg: Encodable, Equatable {
        var path: [CampusScene.Spot]
        /// "" for empty hands, "amber" for a request, "blue" for a request with its cached part on board,
        /// "green" for a finished answer.
        var carry: String
        /// Seconds it stands at the end of the path: at the prompt cache, collecting.
        var pause: Double
        /// True while it stands at the prompt cache: the shelves hand their part over.
        var sparks: Bool
        /// What the hover says it is doing.
        var doing: String
    }

    /// One errand: a parcel carried to a desk for a request the engine started, or a finished answer carried
    /// from a desk to the way out. Timed from the moment the engine reported it, so a painter only has to
    /// work out how far along it is.
    struct Trip: Encodable, Equatable {
        var courier: Int
        /// "deliver" or "ship".
        var kind: String
        var station: Int
        /// When it sets off: seconds since 1970.
        var start: Double
        var legs: [Leg]
        /// Seconds after `start` when the parcel is put on the desk, or the finished answer is lifted off it.
        var handover: Double
        /// Seconds after `start` when the courier is back on its pad.
        var length: Double
    }

    /// What the hover card says about a desk, a courier or a piece of equipment.
    struct Tip: Encodable, Equatable {
        var id: String
        var title: String
        var sub: String
        /// A figure and what it is.
        var rows: [[String]] = []
        var foot = ""
    }

    var id: String
    var model: String
    var engine: String
    var machine: String
    /// "full", "flow", "loaded", "loading" or "dark", as on the campus.
    var mode: String
    /// False when nobody is answering here: the room is drawn as it was last seen, with nothing lit.
    var online: Bool
    /// True when the engine reports its requests against its slots, so a desk can be lit or idle.
    var visible: Bool
    var stations: [Station]
    /// Requests waiting on the way in; -1 when the engine doesn't report a queue.
    var queue: Int
    /// The board on the back wall: the model, what it is doing, what it holds.
    var board: [String]
    var boardTone: String
    /// The two plaques on the left wall.
    var concurrency: String
    var cache: String
    /// How much of the vault's racks are lit, 0 to 1: the model's memory against what the racks hold.
    var vault: Double
    /// How full the prompt-cache shelves are drawn, 0 to 1: the share of prompt tokens the engine reused.
    var cacheFill: Double
    /// Whether the graphics card is working for this room, and whether the machine is slowing down to cool.
    var coreActive: Bool
    var hot: Bool
    /// Tokens a second leaving, and the dots on the way out.
    var stream: Double
    var streamDots: Int
    var streamSpeed: Double
    /// The light on the conduit from the vault to each desk that is writing: how many dots run along it and
    /// how fast, in tiles a second. Both follow the tokens a second each writing desk accounts for.
    var feedDots: Int
    var feedSpeed: Double
    /// The last ten minutes of tokens a second, each 0 to 1 of the highest; empty when nothing was recorded.
    var spark: [Double]
    /// What the panel says in place of the line when there is none.
    var sparkNote: String
    var trips: [Trip]
    /// When each finished answer reached the way out and began to ride away: seconds since 1970.
    var belt: [Double]
    /// What Gizmo says when it isn't standing at a desk.
    var say: String
    var inLabel: String
    var outLabel: String
    var note: String
    var tips: [Tip]

    // The room's plan, in tiles, as the concept rendering draws it.
    static let wide = 12.0
    static let deep = 8.0
    static let aisle = 4.9
    static let front = 7.5
    /// Where parcels come in, and where a courier collects from the prompt cache.
    static let inbound = 2.3
    static let cacheStop = CampusScene.Spot(x: 1.85, y: 2.05)
    /// Where finished answers are put down.
    static let outbound = 11.3
    static let homes = [5.12, 7.27, 9.42]
    static let couriers = ["Bolt", "Pip", "Dot"]
    /// Tiles a second a courier walks, and seconds it stands at the cache.
    static let pace = 4.4
    static let cachePause = 1.5
    /// How fast a finished answer rides away, and where the way out ends.
    static let beltPace = 1.5
    static let beltEnd = 14.9
    /// Desks drawn at most: two rows of four, as the room holds.
    static let mostStations = 8
    /// How long Gizmo stands at one desk before moving to the next busy one.
    static let attention = 6.5
    /// What the room reaches once it is drawn, for fitting it to the view.
    static let reach = CampusScene.Reach(left: -10.9, right: 13, top: -3.1, bottom: 10.9)

    func tip(_ id: String) -> Tip? { tips.first { $0.id == id } }
}

// MARK: - Building it

extension RoomInside {
    /// A room for every building on the campus.
    static func all(_ campus: CampusState, scene: CampusScene, events: [RoomEvent], frames: [RoomFrame],
                    now: Date) -> [RoomInside] {
        campus.facilities.compactMap { facility in
            guard let building = scene.buildings.first(where: { $0.id == facility.id }) else { return nil }
            return of(facility, building: building, plot: campus.plots.first { $0.id == facility.machineID },
                      events: events, frames: frames, now: now)
        }
    }

    /// The light on a writing desk's conduit: more dots, moving faster, the more tokens a second the desk
    /// accounts for. The engine's speed is shared between the desks that are writing, since engines report
    /// one speed and not one for each request. An engine that reports no speed gets one unhurried dot.
    static func feed(_ flow: Double, desks: Int, known: Bool) -> (dots: Int, speed: Double) {
        guard known else { return (1, 3) }
        guard flow > 0.05 else { return (1, 1.5) }
        let each = flow / Double(max(1, desks))
        return (max(1, min(7, Int((1 + log2(1 + each) * 0.9).rounded()))), 2.5 + min(9.5, each / 5))
    }

    static func of(_ facility: FacilityState, building: CampusScene.Building, plot: PlotState?,
                   events: [RoomEvent] = [], frames: [RoomFrame] = [], now: Date) -> RoomInside {
        // A room can be seen into whenever the engine counts the requests it is running, with or without a
        // limit on them.
        let mode = facility.mode, up = facility.isUp, visible = up && facility.active.known
        let model = building.model, engine = facility.engine
        let limit = facility.desks.known ? max(0, facility.desks.value ?? 0) : 0
        let active = up && facility.active.known ? max(0, facility.active.value ?? 0) : 0
        let flow = up && facility.throughput.known ? max(0, facility.throughput.value ?? 0) : 0
        let queue = up && facility.waiting.known ? max(0, facility.waiting.value ?? 0) : -1
        let cacheShare = up && facility.cacheShare.known ? min(1, max(0, facility.cacheShare.value ?? 0)) : -1
        let memory = facility.memoryGB.known ? facility.memoryGB.value ?? 0 : 0
        let hot = plot?.throttling ?? false

        // Desks: the slots the engine has, or, when it only says what is running, one for each running
        // request; two unlit ones when it says neither, so the room is never bare.
        let count = limit > 0 ? limit : visible ? max(active, 1) : 2
        let drawn = min(count, mostStations)
        var stations: [Station] = []
        for index in 0..<drawn {
            let column = index % 4, back = index < 4
            stations.append(Station(index: index, x: 3.3 + Double(column) * 2.15, y: back ? 3 : 6,
                                    spot: back ? 4.25 : 5.55, busy: visible && index < active, say: ""))
        }

        // What Gizmo says: in a room it can see into, about the desk it stands at; otherwise about the room.
        let speed = String(format: "%.1f", flow)
        var say = ""
        switch mode {
        case _ where visible:
            // Gizmo stands at a desk and speaks about that one.
            say = ""
        case "flow":
            say = flow > 0.05
                ? "\(model) is writing at \(speed) tokens a second. \(engine) only reports the speed here, so I can't say which desks are busy. They stay marked as not visible."
                : "\(model) is quiet. \(engine) reports its speed and not its requests, so the desks stay marked as not visible."
        case "loaded":
            say = "\(model) is loaded\(limit > 0 ? " and set up for \(limit) \(limit == 1 ? "request" : "requests") at once" : ""). \(engine) doesn't say whether any are running, so the desks show as not visible and the couriers stay parked."
        case "loading":
            say = "\(model) is still being loaded into memory. The desks open once it is in."
        default:
            say = "Nobody is answering here. This is the room as it was last seen."
        }
        for index in stations.indices where visible {
            let name = "Slot \(index + 1)"
            if stations[index].busy {
                let share = active > 1 && flow > 0.05 ? " The \(active) busy desks write \(speed) tokens a second between them."
                    : flow > 0.05 ? " It is writing \(speed) tokens a second." : ""
                stations[index].say = "\(name) is answering a request.\(share) \(engine) reports how many requests are running and not how far along each one is, so there is no percentage."
            } else if queue > 0 {
                stations[index].say = "\(name) is free and \(queue == 1 ? "one parcel is" : "\(queue) parcels are") waiting. A courier brings the next one as soon as \(engine) starts it."
            } else {
                stations[index].say = "\(name) is free. Nothing is waiting, so it idles until the next request arrives."
            }
        }

        // The board on the back wall.
        let status = building.line.hasPrefix(engine + " · ") ? String(building.line.dropFirst(engine.count + 3)) : building.line
        var holds = memory > 0 ? String(format: "%.1f GB in memory", memory) : "memory not reported"
        if let context = facility.modules.first?.context, context.known, let tokens = context.value, tokens > 0 {
            holds += " · context \(short(tokens))"
        }
        let board = [model.uppercased(),
                     up && facility.throughput.known ? "\(engine) · \(speed) tok/s out" : "\(engine) · \(status)",
                     holds]

        // The plaques.
        var concurrency = "not reported by \(engine)"
        if limit > 0 {
            concurrency = "\(limit) \(limit == 1 ? "slot" : "slots")"
            if limit > drawn { concurrency += " · \(drawn) shown" }
            else if !facility.desks.source.isEmpty { concurrency += " · \(facility.desks.source)" }
        } else if visible {
            concurrency = "no limit reported"
        }
        let cache = !up ? "unknown" : cacheShare >= 0 ? "\(percent(cacheShare)) of prompts reused" : "not reported"

        // The vault's four racks hold the next step of eight gigabytes above the model, so they are never
        // quite full and never nearly empty.
        let holdsGB = ((memory / 8 + 0.6).rounded(.up)) * 8
        let vault = up && memory > 0 ? min(1, memory / holdsGB) : 0

        // Errands, from what the engine said started and finished.
        let errands = visible ? trips(facility, stations: stations, events: events, cached: cacheShare > 0.02, now: now)
            : (trips: [], belt: finished(facility, events: events, now: now))

        let served = facility.served.known ? facility.served.value : nil
        let feed = Self.feed(flow, desks: stations.filter(\.busy).count, known: up && facility.throughput.known)
        var room = RoomInside(
            id: facility.id, model: model, engine: engine, machine: facility.machine, mode: mode, online: up || mode == "loading",
            visible: visible, stations: stations, queue: visible ? queue : -1, board: board, boardTone: building.tone,
            concurrency: concurrency, cache: cache, vault: vault, cacheFill: max(0, cacheShare),
            coreActive: (up && flow > 1) || mode == "loading", hot: hot,
            stream: flow, streamDots: flow > 1 ? max(4, min(16, Int((3 + log2(1 + flow) * 1.8).rounded()))) : 0,
            streamSpeed: 0.9 + min(3.1, flow / 40),
            feedDots: feed.dots, feedSpeed: feed.speed,
            spark: up && facility.throughput.known ? spark(facility.id, frames: frames, flow: flow, now: now) : [],
            sparkNote: !up ? "not running" : facility.throughput.known ? "nothing recorded yet" : "speed not reported by \(engine)",
            trips: errands.trips, belt: errands.belt, say: say,
            inLabel: visible && queue >= 0 ? "In · \(queue) waiting" : "In",
            outLabel: served.map { "Out · \(grouped($0)) finished" } ?? "Out",
            note: visible
                ? "Desks are the engine's parallel slots and stay in place when idle. A courier brings a parcel in for each request \(engine) says it started, stops at the prompt cache while prompts are being reused from it, and carries each finished answer out. Hover a courier, a desk, a parcel or the equipment for figures. Click a desk to send Gizmo there."
                : "This room shows what \(engine) reports and marks the rest as not visible. Hover the equipment for figures.",
            tips: [])
        room.tips = tips(room, facility: facility, plot: plot, limit: limit, memory: memory,
                         holdsGB: holdsGB, cacheShare: cacheShare, queue: queue, served: served)
        return room
    }

    /// 32768 as "32k", 1234567 as "1.2M".
    static func short(_ tokens: Int) -> String {
        if tokens >= 1_000_000 { return String(format: "%.1fM", Double(tokens) / 1_000_000) }
        if tokens >= 1000 { return "\(Int((Double(tokens) / (tokens % 1024 == 0 ? 1024 : 1000)).rounded()))k" }
        return "\(tokens)"
    }

    /// 1286 as "1,286".
    static func grouped(_ number: Int) -> String {
        var digits = String(abs(number)), parts: [String] = []
        while digits.count > 3 {
            parts.insert(String(digits.suffix(3)), at: 0)
            digits = String(digits.dropLast(3))
        }
        parts.insert(digits, at: 0)
        return (number < 0 ? "-" : "") + parts.joined(separator: ",")
    }

    static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }

    // MARK: Errands

    private static func length(_ path: [CampusScene.Spot]) -> Double {
        zip(path, path.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    private static func spot(_ x: Double, _ y: Double) -> CampusScene.Spot { CampusScene.Spot(x: x, y: y) }

    /// A parcel carried from the way in to a desk, by way of the prompt cache when the engine is reusing prompts.
    static func deliver(courier: Int, to station: Station, cached: Bool, start: Double) -> Trip {
        let home = homes[courier], reach = station.x + 0.75
        var legs = [Leg(path: [spot(home, front), spot(inbound, front), spot(inbound, 7.55)], carry: "", pause: 0,
                        sparks: false, doing: "Fetching the next parcel")]
        var from = spot(inbound, 7.55)
        if cached {
            legs.append(Leg(path: [from, spot(inbound, aisle), spot(cacheStop.x, aisle), cacheStop], carry: "amber",
                            pause: 0, sparks: false, doing: "Carrying a request to the prompt cache"))
            legs.append(Leg(path: [cacheStop], carry: "amber", pause: cachePause, sparks: true,
                            doing: "At the prompt cache, collecting the part of the prompt that is already stored"))
            from = cacheStop
            legs.append(Leg(path: [from, spot(cacheStop.x, aisle), spot(reach, aisle), spot(reach, station.spot)],
                            carry: "blue", pause: 0, sparks: false, doing: "Carrying a request to slot \(station.index + 1)"))
        } else {
            legs.append(Leg(path: [from, spot(inbound, aisle), spot(reach, aisle), spot(reach, station.spot)],
                            carry: "amber", pause: 0, sparks: false, doing: "Carrying a request to slot \(station.index + 1)"))
        }
        let handover = seconds(legs)
        legs.append(Leg(path: [spot(reach, station.spot), spot(reach, aisle), spot(home, aisle), spot(home, front)],
                        carry: "", pause: 0, sparks: false, doing: "Heading back to its pad"))
        return Trip(courier: courier, kind: "deliver", station: station.index, start: start, legs: legs,
                    handover: handover, length: seconds(legs))
    }

    /// A finished answer carried from a desk to the way out.
    static func ship(courier: Int, from station: Station, start: Double) -> Trip {
        let home = homes[courier], reach = station.x + 0.75
        var legs = [Leg(path: [spot(home, front), spot(home, aisle), spot(reach, aisle), spot(reach, station.spot)],
                        carry: "", pause: 0, sparks: false, doing: "Collecting from slot \(station.index + 1)")]
        let handover = seconds(legs)
        legs.append(Leg(path: [spot(reach, station.spot), spot(reach, aisle), spot(outbound, aisle)], carry: "green",
                        pause: 0, sparks: false, doing: "Taking a finished answer out"))
        legs.append(Leg(path: [spot(outbound, aisle), spot(home, aisle), spot(home, front)], carry: "", pause: 0,
                        sparks: false, doing: "Heading back to its pad"))
        return Trip(courier: courier, kind: "ship", station: station.index, start: start, legs: legs,
                    handover: handover, length: seconds(legs))
    }

    private static func seconds(_ legs: [Leg]) -> Double {
        legs.reduce(0) { $0 + length($1.path) / pace + $1.pause }
    }

    /// When a ship errand's crate is put on the way out, in seconds after it set off.
    static func drop(_ trip: Trip) -> Double { seconds(Array(trip.legs.prefix(2))) }

    /// How long ago a request event may be and still have its errand drawn.
    static let recent = 60.0

    private static func requests(_ facility: FacilityState, events: [RoomEvent], now: Date) -> [RoomEvent] {
        events.filter { event in
            event.facility == facility.id && (event.kind == "requestStarted" || event.kind == "requestFinished")
                && now.timeIntervalSince(event.at) < recent && event.at <= now
        }.sorted { $0.at < $1.at }
    }

    /// The couriers' errands for the requests the engine lately said it started and finished. Each sets off
    /// when the engine reported it, with whichever courier is on its pad then; a request that finds all three
    /// out simply has no courier. Desks: a started request takes the highest of the desks now lit, a finished
    /// one leaves the first desk that went dark, since engines don't say which slot held it.
    private static func trips(_ facility: FacilityState, stations: [Station], events: [RoomEvent], cached: Bool,
                              now: Date) -> (trips: [Trip], belt: [Double]) {
        guard !stations.isEmpty else { return ([], []) }
        var free = [Double](repeating: 0, count: homes.count)
        var trips: [Trip] = [], belt: [Double] = []
        let desks = stations.count
        for event in requests(facility, events: events, now: now) {
            let level = max(0, event.level ?? 0), shipping = event.kind == "requestFinished"
            for step in 0..<min(event.count, homes.count) {
                let start = event.at.timeIntervalSince1970 + Double(step) * 0.35
                let index = shipping ? (level + step) % desks : ((level - 1 - step) % desks + desks) % desks
                let station = stations[index]
                // The courier on its pad whose pad is nearest the desk.
                let ready = free.indices.filter { free[$0] <= start }
                    .min { abs(homes[$0] - station.x - 0.75) < abs(homes[$1] - station.x - 0.75) }
                guard let courier = ready else {
                    if shipping { belt.append(start + 2) }
                    continue
                }
                let trip = shipping ? ship(courier: courier, from: station, start: start)
                    : deliver(courier: courier, to: station, cached: cached, start: start)
                free[courier] = start + trip.length
                trips.append(trip)
                if shipping { belt.append(start + drop(trip)) }
            }
        }
        let clock = now.timeIntervalSince1970
        return (trips.filter { $0.start + $0.length > clock - 1 }, belt.filter { $0 > clock - 6 })
    }

    /// Finished answers riding out of a room whose desks can't be seen.
    private static func finished(_ facility: FacilityState, events: [RoomEvent], now: Date) -> [Double] {
        let clock = now.timeIntervalSince1970
        return requests(facility, events: events, now: now).filter { $0.kind == "requestFinished" }.flatMap { event in
            (0..<min(event.count, 3)).map { event.at.timeIntervalSince1970 + Double($0) * 0.5 }
        }.filter { $0 > clock - 6 }
    }

    // MARK: The sparkline

    /// Tokens a second over the last ten minutes, in forty steps, from the recorder's frames.
    private static func spark(_ id: String, frames: [RoomFrame], flow: Double, now: Date) -> [Double] {
        let steps = 40, span = 600.0
        var values = [Double?](repeating: nil, count: steps + 1)
        for frame in frames {
            let age = now.timeIntervalSince(frame.at)
            guard age >= 0, age <= span, let found = frame.facilities.first(where: { $0.id == id }),
                  let speed = found.tps else { continue }
            let step = min(steps, max(0, Int(((span - age) / span * Double(steps)).rounded())))
            values[step] = max(0, speed)
        }
        guard values.compactMap({ $0 }).count > 1 else { return [] }
        values[steps] = flow
        let top = max(1, values.compactMap { $0 }.max() ?? 1)
        // A step nothing was recorded in carries the one before it.
        var line: [Double] = [], last = values.compactMap { $0 }.first ?? 0
        for value in values {
            last = value ?? last
            line.append(min(1, last / top))
        }
        return line
    }

    // MARK: Hover cards

    private static func tips(_ room: RoomInside, facility: FacilityState, plot: PlotState?, limit: Int,
                             memory: Double, holdsGB: Double, cacheShare: Double, queue: Int, served: Int?) -> [Tip] {
        let engine = room.engine
        var tips: [Tip] = []
        tips.append(Tip(id: "busy", title: "", sub: "Answering a request",
                        foot: "\(engine) reports how many requests are running, not which slot holds which or how far along each one is, so the busy desks fill from the first."))
        tips.append(Tip(id: "idle", title: "", sub: "Idle", foot: "Takes the next parcel a courier brings."))
        tips.append(Tip(id: "awaiting", title: "", sub: "A request has started; a courier is bringing it"))
        tips.append(Tip(id: "ready", title: "", sub: "Finished, waiting for a courier"))
        tips.append(Tip(id: "hidden", title: "", sub: limit > 0 ? "Configured, activity not visible" : "Not reported",
                        foot: limit > 0 ? "\(engine) doesn't say whether a request is running here."
                            : "\(engine) doesn't say how many requests it answers at once."))
        tips.append(Tip(id: "courier", title: "", sub: "Standing by"))
        tips.append(Tip(id: "gizmo", title: "Gizmo", sub: room.visible ? "Click a desk to send Gizmo there." : "Explaining this room."))
        tips.append(Tip(id: "parcel", title: "Waiting request",
                        sub: queue == 1 ? "One request is waiting for a slot" : "\(max(0, queue)) requests are waiting for a slot",
                        rows: [["–", "Size unknown until a slot opens it"]]))

        var holds = [[memory > 0 ? String(format: "%.1f GB", memory) : "–", "In memory"]]
        if let context = facility.modules.first?.context, context.known, let tokens = context.value, tokens > 0 {
            holds.append([short(tokens), "Context window"])
        }
        if facility.contextUsed.known, let used = facility.contextUsed.value { holds.append([percent(used), "Of the context in use"]) }
        if memory > 0 { holds.append([String(format: "%.0f GB", holdsGB), "What the four racks stand for when all are lit"]) }
        tips.append(Tip(id: "vault", title: "Model vault", sub: room.model, rows: holds,
                        foot: memory > 0 ? "" : facility.memoryGB.availability.detail()))

        tips.append(Tip(id: "cache", title: "Prompt cache", sub: "Prompt text already read, kept so it need not be read again",
                        rows: cacheShare >= 0 ? [[percent(cacheShare), "Of prompt tokens came from the cache"]] : [["–", "Not reported"]],
                        foot: cacheShare >= 0
                            ? "\(engine) reports the share for all its requests, not which request used the cache, so every courier stops here while it is in use."
                            : facility.cacheShare.availability.detail()))

        func figure(_ reading: Reading<Double>?, _ text: (Double) -> String) -> String {
            guard let reading, reading.known, let value = reading.value else { return "–" }
            return text(value)
        }
        let machine = plot?.name ?? room.machine
        tips.append(Tip(id: "core", title: "GPU", sub: "\(machine) · shared by every model on it",
                        rows: [[figure(plot?.gpuPercent) { "\(Int($0.rounded()))%" }, "Load"],
                               [figure(plot?.hottestCelsius) { "\(Int($0.rounded()))°" }, "Temperature"],
                               [figure(plot?.watts) { "\(Int($0.rounded())) W" }, "Power"]]))
        tips.append(Tip(id: "cool", title: "Cooling", sub: machine,
                        rows: [[figure(plot?.hottestCelsius) { "\(Int($0.rounded()))°" },
                                room.hot ? "Hot, the machine is slowing down" : "Temperature"]]))
        tips.append(Tip(id: "in", title: "Inbound", sub: "Requests waiting for a slot",
                        rows: [[room.visible && queue >= 0 ? "\(queue)" : "–", room.visible && queue >= 0 ? "Waiting" : "Not reported"]],
                        foot: room.visible && queue >= 0 ? "" : facility.waiting.availability.detail()))
        var out = [[served.map { grouped($0) } ?? "–", "Finished since start"]]
        if facility.throughput.known { out.append([String(format: "%.1f", room.stream), "Tokens a second out"]) }
        tips.append(Tip(id: "out", title: "Outbound", sub: "Finished answers leaving", rows: out))
        return tips
    }
}

// MARK: - The Activity lens

/// One building as a lane of the Activity lens: who is waiting, which desks are busy and how fast tokens leave,
/// each only when the engine reports it.
struct RoomLane: Encodable, Equatable, Identifiable {
    var id: String
    var model: String
    /// "llama.cpp · Forge".
    var sub: String
    var status: String
    var tone: String
    /// Parcels waiting, drawn as cells (nine at most, then "+3"); or the words when none can be drawn.
    var waiting: Int
    var waitingMore: String
    var waitingText: String
    /// "Workstations" or, for an engine with no fixed limit, "Requests running".
    var desksHead: String
    var desks: Int
    var busy: Int
    var desksText: String
    /// "Output · 63.7 tok/s", and how full its bar is; -1 with the words when there is no bar.
    var outputHead: String
    var output: Double
    var outputText: String

    static let mostWaiting = 9

    static func all(_ campus: CampusState, scene: CampusScene) -> [RoomLane] {
        // The output bars share one scale: 320 tokens a second, or the fastest building rounded up when one
        // writes faster, so a bar says how fast and not only which is fastest.
        let top = max(320, ((campus.facilities.compactMap { $0.isUp && $0.throughput.known ? $0.throughput.value : nil }
            .max() ?? 0) / 50).rounded(.up) * 50)
        return campus.facilities.compactMap { facility in
            guard let building = scene.buildings.first(where: { $0.id == facility.id }) else { return nil }
            let mode = facility.mode, full = facility.isUp && facility.active.known
            let status = building.line.hasPrefix(facility.engine + " · ")
                ? String(building.line.dropFirst(facility.engine.count + 3)) : building.line
            var lane = RoomLane(id: facility.id, model: building.model, sub: "\(facility.engine) · \(facility.machine)",
                                status: status, tone: building.tone, waiting: 0, waitingMore: "", waitingText: "",
                                desksHead: "Workstations", desks: 0, busy: 0, desksText: "", outputHead: "Output",
                                output: -1, outputText: "")
            let off = mode == "dark"
            // Waiting.
            if full, building.queue >= 0 {
                lane.waiting = min(building.queue, mostWaiting)
                if building.queue > mostWaiting { lane.waitingMore = "+\(building.queue - mostWaiting)" }
                if building.queue == 0 { lane.waitingText = "nobody" }
            } else {
                lane.waitingText = off ? "unknown" : "not reported"
            }
            // Desks.
            if full {
                lane.desksHead = building.limitKnown ? "Workstations" : "Requests running"
                lane.desks = building.desks
                lane.busy = building.busy
                if building.desks == 0 { lane.desksText = "none" }
            } else if off {
                lane.desksText = "unknown"
            } else if facility.desks.known, let limit = facility.desks.value, limit > 0 {
                lane.desksText = "\(limit) \(limit == 1 ? "slot" : "slots"), use not visible"
            } else if facility.active.known {
                lane.desksHead = "Requests running"
                lane.desksText = "\(max(0, facility.active.value ?? 0))"
            } else {
                lane.desksText = "not reported"
            }
            // Output.
            if facility.isUp, facility.throughput.known {
                let flow = max(0, facility.throughput.value ?? 0)
                lane.outputHead = String(format: "Output · %.1f tok/s", flow)
                lane.output = min(1, flow / top)
            } else {
                lane.outputText = mode == "loading" ? "loading the model" : off ? "unreachable" : "not visible"
            }
            return lane
        }
    }
}
