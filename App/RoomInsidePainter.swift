import Foundation

/// Where a courier is at one moment, and what it is doing.
struct CourierPlace: Equatable {
    var x: Double
    var y: Double
    /// "" for empty hands, "amber", "blue" or "green" for what it carries.
    var carry = ""
    var walking = false
    /// True while it stands at the prompt cache, collecting.
    var sparks = false
    var doing = ""
}

/// The inside of a building, as strokes: the room, its walls and their writing, the desks, the couriers on
/// their errands, the vault, the prompt cache, the core and its cooler, the ways in and out, and Gizmo. It
/// follows the concept rendering stroke for stroke, as the campus does, and Linux/kde/ui/InsidePainter.js makes
/// the same strokes on a QML canvas.
extension CampusPainter {
    /// A painter for a room: there is no campus behind it.
    init(view: CampusProjection, clock: Double) {
        self.init(scene: CampusScene(), view: view, clock: clock)
    }

    // MARK: What stands where at a moment

    /// The desk Gizmo stands at: the one the user sent it to, else each busy desk in turn.
    static func focus(_ room: RoomInside, clock: Double, pinned: Int? = nil) -> Int {
        if let pinned, room.stations.indices.contains(pinned) { return pinned }
        let busy = room.stations.filter(\.busy).map(\.index)
        guard room.visible, !busy.isEmpty else { return 0 }
        return busy[Int(max(0, clock) / RoomInside.attention) % busy.count]
    }

    /// Where Gizmo stands to explain a desk, in tiles.
    private static func post(_ room: RoomInside, _ index: Int) -> CampusScene.Spot {
        guard room.visible, room.stations.indices.contains(index) else {
            return CampusScene.Spot(x: 6.3, y: RoomInside.aisle + 0.2)
        }
        let station = room.stations[index]
        return CampusScene.Spot(x: station.x + 1.72, y: RoomInside.aisle + (station.y > RoomInside.aisle ? 0.22 : -0.22))
    }

    /// Where Gizmo is: at its desk, or on the way there from the one before.
    static func guide(_ room: RoomInside, clock: Double, pinned: Int? = nil) -> (spot: CampusScene.Spot, walking: Bool, facing: Double) {
        let now = focus(room, clock: clock, pinned: pinned), goal = post(room, now)
        guard pinned == nil, clock >= RoomInside.attention else { return (goal, false, 1) }
        let before = focus(room, clock: clock - RoomInside.attention), from = post(room, before)
        let span = hypot(goal.x - from.x, goal.y - from.y)
        let walked = clock.truncatingRemainder(dividingBy: RoomInside.attention) * 2.3
        guard span > 0.03, walked < span else { return (goal, false, 1) }
        let share = walked / span
        return (CampusScene.Spot(x: from.x + (goal.x - from.x) * share, y: from.y + (goal.y - from.y) * share), true,
                (goal.x - from.x) - (goal.y - from.y) >= 0 ? 1 : -1)
    }

    /// Where a courier is `elapsed` seconds into an errand.
    static func place(on trip: RoomInside.Trip, elapsed: Double) -> CourierPlace {
        var left = elapsed
        for leg in trip.legs {
            let walk = length(leg.path) / RoomInside.pace
            if left < walk {
                let spot = along(leg.path, left * RoomInside.pace)
                return CourierPlace(x: spot.x, y: spot.y, carry: leg.carry, walking: true, sparks: false, doing: leg.doing)
            }
            left -= walk
            if left < leg.pause, let end = leg.path.last {
                return CourierPlace(x: end.x, y: end.y, carry: leg.carry, walking: false, sparks: leg.sparks, doing: leg.doing)
            }
            left -= leg.pause
        }
        let home = RoomInside.homes[trip.courier]
        return CourierPlace(x: home, y: RoomInside.front)
    }

    /// The errand a courier is on at a moment, if any.
    static func errand(_ room: RoomInside, courier: Int, now: Double) -> RoomInside.Trip? {
        room.trips.last { $0.courier == courier && now >= $0.start && now < $0.start + $0.length }
    }

    /// A desk as it is drawn at a moment: "writing", "idle", "awaiting" (a courier is bringing its request),
    /// "ready" (finished, waiting for a courier) or "hidden" (the engine doesn't say).
    static func state(_ room: RoomInside, station: Int, now: Double) -> String {
        guard room.visible else { return "hidden" }
        let pending = room.trips.filter { $0.station == station && now >= $0.start && now < $0.start + $0.handover }
        if pending.contains(where: { $0.kind == "ship" }) { return "ready" }
        if pending.contains(where: { $0.kind == "deliver" }) { return "awaiting" }
        return room.stations[station].busy ? "writing" : "idle"
    }

    // MARK: Shapes the room needs

    private mutating func quad(_ x: Double, _ y: Double, _ w: Double, _ d: Double, _ fill: RoomColor?, _ stroke: RoomColor? = nil) {
        poly([at(x, y), at(x + w, y), at(x + w, y + d), at(x, y + d)], fill, stroke)
    }

    private mutating func seg(_ points: [(Double, Double, Double)], _ color: RoomColor, _ width: Double, dash: [Double] = []) {
        line(points.map { at($0.0, $0.1, $0.2) }, color, width: width, dash: dash)
    }

    /// A rectangle in the view with rounded corners, as a polygon, so every canvas draws it the same way.
    private func rounded(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> [RoomPoint] {
        let corners = [(x + w - r, y + r, -Double.pi / 2), (x + w - r, y + h - r, 0.0), (x + r, y + h - r, Double.pi / 2),
                       (x + r, y + r, Double.pi)]
        var points: [RoomPoint] = []
        for corner in corners {
            for step in 0...4 {
                let angle = corner.2 + Double(step) / 4 * Double.pi / 2
                points.append(RoomPoint(x: corner.0 + cos(angle) * r, y: corner.1 + sin(angle) * r))
            }
        }
        return points
    }

    private mutating func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ fill: RoomColor) {
        poly([RoomPoint(x: x, y: y), RoomPoint(x: x + w, y: y), RoomPoint(x: x + w, y: y + h), RoomPoint(x: x, y: y + h)], fill)
    }

    /// A crate: a parcel a courier carries or a belt moves, with tape across it once it is sealed.
    private mutating func crate(_ x: Double, _ y: Double, _ z: Double, _ hex: String, _ size: Double, tape: RoomColor? = nil) {
        box(x - size / 2, y - size / 2, size, size, z, size * 0.8, top: RoomColor(hex),
            left: .mix(hex, RoomPalette.background, 0.3), right: .mix(hex, RoomPalette.background, 0.5))
        if let tape {
            let top = z + size * 0.8
            poly([at(x - size * 0.1, y - size / 2, top), at(x + size * 0.1, y - size / 2, top),
                  at(x + size * 0.1, y + size / 2, top), at(x - size * 0.1, y + size / 2, top)], tape)
        }
        glow(at(x, y, z + size / 2), unit * 0.55, hex, 0.25)
    }

    private mutating func hit(_ id: String, tip: String, title: String = "", sub: String = "", block: CampusScene.Block) {
        let found = view.bounds(block)
        hits.append(RoomHit(id: id, tip: tip, title: title, sub: sub, x0: found.x0, y0: found.y0, x1: found.x1, y1: found.y1))
    }

    private mutating func wallText(_ x: Double, _ y: Double, _ z: Double, _ words: String, size: Double, face: String,
                                   _ color: RoomColor, left: Bool = false) {
        inks.append(.slant(at: at(x, y, z), words: words, size: size, face: face, color: color, rise: left ? -0.5 : 0.5))
    }

    /// About how wide a line of writing is, in the same units as its size. A painter can't measure text
    /// without a window, and both painters must agree, so both use this.
    static func width(_ words: String, size: Double, face: String) -> Double {
        Double(words.count) * size * (face == "title" ? 0.64 : face == "bold" ? 0.56 : 0.53)
    }

    /// A plaque on the left wall: a quiet heading and a figure, shrunk to fit when the figure is long.
    private mutating func plaque(_ y0: Double, _ z0: Double, _ head: String, _ body: String, _ hex: String, most: Double) {
        var size = unit * 0.22
        var wide = (max(Self.width(body, size: size, face: "bold"), Self.width(head, size: size * 0.84, face: "title"))
            + unit * 0.5) / unit
        if wide > most {
            size *= most / wide
            wide = most
        }
        poly([at(0, y0, z0), at(0, y0 - wide, z0), at(0, y0 - wide, z0 + 0.76), at(0, y0, z0 + 0.76)],
             RoomColor("#0B111E"), RoomColor(hex, 0.45))
        wallText(0, y0 - 0.25, z0 + 0.47, head, size: size * 0.84, face: "title", RoomColor(RoomPalette.muted), left: true)
        wallText(0, y0 - 0.25, z0 + 0.15, body, size: size, face: "bold", RoomColor(RoomPalette.ink), left: true)
    }

    // MARK: The room

    /// The inside of a building at a moment. `now` is seconds since 1970, for the errands; `clock` is the
    /// painter's own, for everything that only loops. `pinned` is the desk the user sent Gizmo to.
    mutating func paint(inside room: RoomInside, now: Double, pinned: Int? = nil) -> [RoomInk] {
        inks = []
        hits = []
        let aisle = RoomInside.aisle, front = RoomInside.front, way = RoomInside.inbound
        let on = room.online, violet = RoomPalette.violet, blue = RoomPalette.blue, amber = RoomPalette.amber
        let green = RoomPalette.green
        let states = room.stations.map { Self.state(room, station: $0.index, now: now) }
        let focus = Self.focus(room, clock: clock, pinned: pinned)
        let guide = Self.guide(room, clock: clock, pinned: pinned)
        let places = RoomInside.homes.indices.map { courier -> CourierPlace in
            guard let trip = Self.errand(room, courier: courier, now: now) else {
                return CourierPlace(x: RoomInside.homes[courier], y: front)
            }
            return Self.place(on: trip, elapsed: now - trip.start)
        }
        let collecting = places.contains { $0.sparks }

        // The floor, its grid and the lanes painted on it.
        box(0, 0, RoomInside.wide, RoomInside.deep, -0.3, 0.3, top: RoomColor("#18223B"), left: RoomColor("#111A2E"),
            right: RoomColor("#0D1525"), stroke: RoomColor(violet, 0.25))
        for x in 1..<12 { seg([(Double(x), 0, 0), (Double(x), 8, 0)], .white(0.03), 1) }
        for y in 1..<8 { seg([(0, Double(y), 0), (12, Double(y), 0)], .white(0.03), 1) }
        let lane = RoomColor("#212D49")
        quad(0.2, aisle - 0.4, 11.8, 0.8, lane)
        quad(1.9, aisle + 0.4, 0.8, 7.6 - aisle, lane)
        quad(1.55, 1.5, 0.6, aisle - 1.9, lane)
        quad(1.53, 1.75, 0.64, 0.6, RoomColor(blue, 0.07), RoomColor(blue, 0.45))
        var y = aisle - 0.9
        while y > 2.6 {
            seg([(1.67, y + 0.15, 0), (1.85, y, 0), (2.03, y + 0.15, 0)], RoomColor(blue, 0.3), 1.5)
            y -= 0.8
        }
        var x = 1.0
        let drift = (clock * 0.5).truncatingRemainder(dividingBy: 1.4)
        while x < 11.5 {
            seg([(x + drift - 0.15, aisle - 0.18, 0), (x + drift, aisle, 0), (x + drift - 0.15, aisle + 0.18, 0)],
                RoomColor(blue, 0.22), 1.5)
            x += 1.4
        }
        y = 7.5
        while y > aisle + 0.7 {
            seg([(2.12, y + 0.15, 0), (2.3, y, 0), (2.48, y + 0.15, 0)], RoomColor(amber, 0.3), 1.5)
            y -= 0.9
        }
        for home in RoomInside.homes {
            quad(home - 0.32, front - 0.3, 0.64, 0.6, RoomColor(blue, 0.07), RoomColor(blue, 0.4))
        }

        // The conduits from the vault to each desk: light runs along one while its desk writes.
        seg([(11.6, 0.95, 0), (11.6, 2.7, 0), (3.1, 2.7, 0)], RoomColor(violet, 0.3), 3)
        for station in room.stations {
            seg([(station.x + 0.79, 2.7, 0), (station.x + 0.79, station.y, 0)], RoomColor(violet, 0.3), 2)
            guard states[station.index] == "writing" else { continue }
            // Down from the vault, along the wall and out to the desk: as many dots, as fast, as the desk's
            // share of the tokens a second calls for.
            let across = 11.6 - station.x - 0.79, whole = 1.75 + across + station.y - 2.7
            for bead in 0..<max(1, room.feedDots) {
                let run = (clock * room.feedSpeed + Double(station.index) + Double(bead) * whole / Double(max(1, room.feedDots)))
                    .truncatingRemainder(dividingBy: whole)
                let spot = run < 1.75 ? at(11.6, 0.95 + run, 0.03)
                    : run < 1.75 + across ? at(11.6 - (run - 1.75), 2.7, 0.03)
                    : at(station.x + 0.79, 2.7 + run - 1.75 - across, 0.03)
                let fade = min(1, run * 2.5, (whole - run) * 2.5)
                glow(spot, unit * 0.3, violet, 0.7 * fade)
                dot(spot, 1.7, RoomColor("#D9CEFF", 0.9 * fade))
            }
        }

        // The two walls, and what is written on them.
        poly([at(0, 0, 0), at(12, 0, 0), at(12, 0, 3), at(0, 0, 3)], RoomColor("#172038"), RoomColor(violet, 0.2))
        poly([at(0, 0, 0), at(0, 8, 0), at(0, 8, 3), at(0, 0, 3)], RoomColor("#1D2844"), RoomColor(violet, 0.2))
        poly([at(0, 0, 2.8), at(12, 0, 2.8), at(12, 0, 3), at(0, 0, 3)], RoomColor("#222E4D"))
        poly([at(0, 0, 2.8), at(0, 8, 2.8), at(0, 8, 3), at(0, 0, 3)], RoomColor("#283558"))
        poly([at(0.45, 0, 1.25), at(5.45, 0, 1.25), at(5.45, 0, 2.6), at(0.45, 0, 2.6)], RoomColor("#0B111E"),
             RoomColor(blue, 0.4))
        let sizes = [0.34, 0.24, 0.19], faces = ["title", "bold", "plain"], heights = [2.2, 1.82, 1.5]
        let colors = [RoomColor(RoomPalette.ink), RoomColor(RoomPalette.color(room.boardTone)), RoomColor(RoomPalette.muted)]
        for (index, words) in room.board.prefix(3).enumerated() {
            // A long name is written smaller rather than run off the board.
            let fit = min(1, 4.5 * unit / max(1, Self.width(words, size: unit * sizes[index], face: faces[index])))
            wallText(0.7, 0, heights[index], words, size: unit * sizes[index] * fit, face: faces[index], colors[index])
        }
        plaque(7.7, 1.95, "CONCURRENCY", room.concurrency, green, most: 3.6)
        plaque(3.85, 1.95, "PROMPT CACHE", room.cache, blue, most: 3.6)
        poly([at(6.3, 0, 2.02), at(11.5, 0, 2.02), at(11.5, 0, 2.72), at(6.3, 0, 2.72)], RoomColor("#0B111E"),
             RoomColor(violet, 0.35))
        wallText(6.45, 0, 2.52, "TOKENS A SECOND · LAST 10 MIN", size: unit * 0.15, face: "bold", RoomColor(RoomPalette.muted))
        if on, room.spark.count > 1 {
            let step = 4.88 / Double(room.spark.count - 1)
            line(room.spark.enumerated().map { at(6.45 + Double($0.offset) * step, 0, 2.08 + 0.3 * $0.element) },
                 RoomColor(violet), width: 1.8)
        } else {
            wallText(6.45, 0, 2.2, room.sparkNote, size: unit * 0.15, face: "plain",
                     RoomColor(RoomPalette.muted, 0.7))
        }

        // Everything that stands on the floor, from the back of the room to the front.
        var standing: [(depth: Double, draw: (inout CampusPainter) -> Void)] = []
        standing.append((0.75 + 5.9, { $0.cooler(room) }))
        for rack in 0..<4 { standing.append((6.25 + Double(rack) * 1.3 + 0.15 + 0.9, { $0.rack(room, rack) })) }
        standing.append((0.4 + 2, { $0.shelves(room, flash: collecting) }))
        standing.append((0.95 + 6.95, { $0.core(room) }))
        standing.append((way + 8.2, { $0.wayIn() }))
        if room.queue > 0 {
            for place in 0..<min(room.queue, 8) {
                let depth = 8.4 + Double(place) * 0.55
                standing.append((way + depth + 0.4, { painter in
                    painter.crate(way, depth, 0.12 + 0.02 * sin(painter.clock * 2 + Double(place)), amber, 0.3)
                    let point = painter.at(way, depth, 0.3), reach = painter.unit * 0.3
                    painter.hits.append(RoomHit(id: "parcel\(place)", tip: "parcel", title: "", sub: "",
                                                x0: point.x - reach, y0: point.y - reach, x1: point.x + reach, y1: point.y + reach))
                }))
            }
        }
        standing.append((13.3 + aisle, { $0.wayOut(room, now: now) }))
        for station in room.stations {
            let state = states[station.index]
            standing.append((station.x + station.y + 1.15, {
                $0.desk(station, state: state, visible: room.visible, focused: room.visible && focus == station.index,
                        feed: room.feedSpeed)
            }))
        }
        for (courier, place) in places.enumerated() {
            standing.append((place.x + place.y, { $0.courier(courier, place, fill: room.cacheFill) }))
        }
        standing.append((guide.spot.x + guide.spot.y, { $0.gizmo(guide.spot, walking: guide.walking, facing: guide.facing, size: 0.98) }))
        for item in standing.sorted(by: { $0.depth < $1.depth }) { item.draw(&self) }

        // The line from Gizmo to the desk it is explaining, the desks' tags, and the ways in and out.
        if room.visible, !guide.walking, room.stations.indices.contains(focus) {
            let station = room.stations[focus]
            seg([(guide.spot.x, guide.spot.y, 1.05), (station.x + 0.79, station.y + 0.16, 0.95)], RoomColor(green, 0.7), 1.5,
                dash: [3, 5])
        }
        for station in room.stations {
            let state = states[station.index], point = at(station.x + 0.79, station.y + 0.1, 1.32)
            let hex = state == "writing" ? violet : state == "ready" ? green : room.visible ? green : RoomPalette.grey
            let idle = state == "idle" || state == "awaiting"
            let words = "Slot \(station.index + 1) · " + (state == "hidden" ? "not visible" : state == "writing" ? "Answering"
                : state == "ready" ? "Ready to ship" : state == "awaiting" ? "Parcel on its way" : "Idle")
            inks.append(.tag(center: point.x, y: point.y - 24, words: words,
                             tone: RoomColor(hex, idle && room.visible ? 0.6 : 1), dim: idle || state == "hidden"))
        }
        let into = at(3, 8.25), out = at(12.5, aisle + 0.75)
        inks.append(.text(at: RoomPoint(x: into.x + 6, y: into.y + 16), words: room.inLabel, size: 11.5, face: "bold",
                          color: RoomColor(RoomPalette.muted), align: "left"))
        inks.append(.text(at: RoomPoint(x: out.x + 6, y: out.y + 16), words: room.outLabel, size: 11.5, face: "bold",
                          color: RoomColor(RoomPalette.muted), align: "left"))
        return inks
    }

    // MARK: Equipment

    private static let casing = (top: RoomColor("#2A3757"), left: RoomColor("#202B47"), right: RoomColor("#19223A"))

    /// The cooler beside the core: its fan races while the machine is slowing down to cool.
    private mutating func cooler(_ room: RoomInside) {
        let b = CampusScene.Block(x: 0.3, y: 5.6, w: 0.9, d: 0.6, h: 1)
        let accent = room.hot ? RoomPalette.amber : RoomPalette.blue
        box(b.x, b.y, b.w, b.d, 0, b.h, top: Self.casing.top, left: Self.casing.left, right: Self.casing.right,
            stroke: RoomColor(accent, 0.35))
        for vent in 0..<4 { poly(wallLeft(b, 0.15, 0.85, 0.15 + Double(vent) * 0.2, 0.24 + Double(vent) * 0.2), .black(0.35)) }
        let hub = at(0.75, 5.9, 1), rx = unit * 0.36
        inks.append(.oval(center: hub, rx: rx, ry: rx / 2, fill: RoomColor("#0C1322"), stroke: RoomColor(accent, 0.7), width: 1.3))
        if room.online {
            let turn = clock * (room.hot ? 6 : 2)
            for blade in 0..<3 {
                let angle = turn + Double(blade) * 2.094
                line([hub, RoomPoint(x: hub.x + cos(angle) * rx * 0.85, y: hub.y + sin(angle) * rx * 0.42)],
                     RoomColor(RoomPalette.ink, 0.6), width: 1.8)
            }
        }
        hit("cool", tip: "cool", block: b)
    }

    /// One rack of the model vault: its rows are lit by the memory the model takes.
    private mutating func rack(_ room: RoomInside, _ index: Int) {
        let b = CampusScene.Block(x: 6.25 + Double(index) * 1.3, y: 0.15, w: 1.1, d: 0.75, h: 1.9)
        box(b.x, b.y, b.w, b.d, 0, b.h, top: Self.casing.top, left: Self.casing.left, right: Self.casing.right,
            stroke: RoomColor(RoomPalette.blue, 0.25))
        let lit = room.online ? Int((room.vault * 28).rounded()) : 0
        for row in 0..<7 {
            let light = index * 7 + row
            poly(wallLeft(b, 0.14, 0.86, 0.1 + Double(row) * 0.12, 0.16 + Double(row) * 0.12),
                 light < lit ? RoomColor(RoomPalette.blue, 0.55 + 0.25 * sin(clock * 1.5 + Double(light))) : .white(0.06))
        }
        if index == 0 { hit("vault", tip: "vault", block: CampusScene.Block(x: 6.25, y: 0.15, w: 5, d: 0.75, h: 1.9)) }
    }

    /// The prompt cache on the left wall: two stepped rows of modules that grow and brighten as it fills, and
    /// flash while a courier collects from them.
    private mutating func shelves(_ room: RoomInside, flash: Bool) {
        let fill = room.online ? room.cacheFill : 0
        let shelf = (top: RoomColor("#34415F"), left: RoomColor("#2B3653"), right: RoomColor("#232D48"))
        box(0.08, 0.5, 0.62, 3.1, 0, 0.95, top: shelf.top, left: shelf.left, right: shelf.right, stroke: RoomColor(RoomPalette.blue, 0.25))
        box(0.7, 0.5, 0.62, 3.1, 0, 0.42, top: shelf.top, left: shelf.left, right: shelf.right, stroke: RoomColor(RoomPalette.blue, 0.25))
        let ground = RoomColor(RoomPalette.background)
        for row in [1, 0] {
            for column in 0..<6 {
                let module = row * 6 + column
                let full = min(1, max(0, fill * 12 - Double(module)))
                let size = 0.16 + 0.22 * full
                let hot = flash && full > 0 ? 0.5 + 0.5 * sin(clock * 14 + Double(module)) : 0
                let top = full > 0 ? RoomColor.mix("#2F7BD6", "#CDEEFF", Double(module) / 11).toward(.white(1), hot * 0.6)
                    : RoomColor("#2A3552")
                let x = row == 1 ? 0.39 : 1.01, z = row == 1 ? 0.95 : 0.42, y = 0.8 + Double(column) * 0.49
                box(x - size / 2, y - size / 2, size, size, z, size * 0.85, top: top,
                    left: full > 0 ? top.toward(ground, 0.35) : RoomColor("#232D48"),
                    right: full > 0 ? top.toward(ground, 0.55) : RoomColor("#1C2540"))
                if full > 0 {
                    glow(at(x, y, z + 0.15), unit * (0.3 + 0.35 * full), RoomPalette.blue,
                         (0.14 + 0.26 * Double(module) / 11) * (full < 1 ? 0.65 + 0.35 * sin(clock * 4) : 1))
                }
            }
        }
        hit("cache", tip: "cache", block: CampusScene.Block(x: 0.08, y: 0.5, w: 1.24, d: 3.1, h: 1.3))
    }

    /// The graphics card: rings that pulse while it works for this room, amber while the machine is hot.
    private mutating func core(_ room: RoomInside) {
        let hex = room.hot ? RoomPalette.amber : RoomPalette.violet
        let active = room.online && room.coreActive
        box(0.3, 6.3, 1.3, 1.3, 0, 0.3, top: Self.casing.top, left: Self.casing.left, right: Self.casing.right,
            stroke: RoomColor(hex, 0.4))
        for ring in 0..<6 {
            let radius = unit * (0.52 - 0.02 * Double(ring))
            let light = active ? 0.3 + 0.25 * sin(clock * 2.2 - Double(ring) * 0.6) : 0.08
            inks.append(.oval(center: at(0.95, 6.95, 0.4 + Double(ring) * 0.22), rx: radius, ry: radius / 2,
                              fill: RoomColor(hex, light * 0.5), stroke: RoomColor(hex, min(1, light + 0.25)), width: 1.5))
        }
        if active { glow(at(0.95, 6.95, 1), unit * 1.5, hex, 0.2) }
        hit("core", tip: "core", block: CampusScene.Block(x: 0.3, y: 6.3, w: 1.3, d: 1.3, h: 1.7))
    }

    private static let belt = (top: RoomColor("#263250"), left: RoomColor("#1B2540"), right: RoomColor("#151D33"))
    private static let gatePost = (top: RoomColor("#44547A"), left: RoomColor("#36435F"), right: RoomColor("#2B3653"))

    /// The way in: a belt up to an amber gate.
    private mutating func wayIn() {
        let amber = RoomPalette.amber
        box(1.95, 8, 0.7, 4.9, -0.3, 0.42, top: Self.belt.top, left: Self.belt.left, right: Self.belt.right,
            stroke: RoomColor(amber, 0.3))
        let drift = (clock * 0.25).truncatingRemainder(dividingBy: 0.5)
        var y = 8.3
        while y < 12.8 {
            seg([(2.05, y + 0.5 - drift, 0.12), (2.55, y + 0.5 - drift, 0.12)], .white(0.07), 1)
            y += 0.5
        }
        for x in [1.85, 2.75] {
            box(x - 0.06, 7.94, 0.12, 0.12, 0, 1.25, top: Self.gatePost.top, left: Self.gatePost.left, right: Self.gatePost.right)
        }
        box(1.79, 7.94, 1.08, 0.12, 1.25, 0.14, top: RoomColor(amber), left: .mix(amber, RoomPalette.background, 0.3),
            right: .mix(amber, RoomPalette.background, 0.5))
        hit("in", tip: "in", block: CampusScene.Block(x: 1.79, y: 7.94, w: 1.08, d: 0.12, h: 1.4))
    }

    /// The way out: a belt past a green gate, with the tokens streaming along it and each finished answer
    /// riding away.
    private mutating func wayOut(_ room: RoomInside, now: Double) {
        let aisle = RoomInside.aisle, green = RoomPalette.green
        box(11.1, aisle - 0.35, 0.9, 0.7, 0, 0.12, top: Self.belt.top, left: Self.belt.left, right: Self.belt.right)
        box(12, aisle - 0.35, 2.9, 0.7, -0.3, 0.42, top: Self.belt.top, left: Self.belt.left, right: Self.belt.right,
            stroke: RoomColor(green, 0.3))
        let drift = (clock * 0.75).truncatingRemainder(dividingBy: 0.5)
        var x = 11.2
        while x < 14.8 {
            seg([(x + drift, aisle - 0.27, 0.12), (x + drift, aisle + 0.27, 0.12)], .white(0.07), 1)
            x += 0.5
        }
        if room.streamDots > 0 {
            for index in 0..<room.streamDots {
                let run = (clock * room.streamSpeed + Double(index) * 3.6 / Double(room.streamDots))
                    .truncatingRemainder(dividingBy: 3.6)
                let point = at(11.2 + run, aisle - 0.28, 0.16), fade = min(1, run * 2, (3.6 - run) * 1.5)
                glow(point, unit * 0.2, RoomPalette.blue, 0.5 * fade)
                dot(point, 1.6, RoomColor("#D6EEFF", fade))
            }
        }
        for landed in room.belt where now >= landed {
            let along = RoomInside.outbound + (now - landed) * RoomInside.beltPace
            if along < RoomInside.beltEnd { crate(along, aisle, 0.12, green, 0.3, tape: .white(0.75)) }
        }
        for y in [aisle - 0.45, aisle + 0.45] {
            box(11.94, y - 0.06, 0.12, 0.12, 0, 1.25, top: Self.gatePost.top, left: Self.gatePost.left, right: Self.gatePost.right)
        }
        box(11.94, aisle - 0.51, 0.12, 1.08, 1.25, 0.14, top: RoomColor(green), left: .mix(green, RoomPalette.background, 0.3),
            right: .mix(green, RoomPalette.background, 0.5))
        hit("out", tip: "out", block: CampusScene.Block(x: 11.1, y: aisle - 0.51, w: 1.1, d: 1.08, h: 1.4))
    }

    // MARK: Desks, couriers and Gizmo

    /// One desk: a bench with a screen, lit violet while a request is answered on it, with the answer filling
    /// a crate beside it; green with a sealed crate once it is finished.
    private mutating func desk(_ station: RoomInside.Station, state: String, visible: Bool, focused: Bool, feed: Double) {
        let hex: String? = state == "writing" ? RoomPalette.violet : state == "ready" ? RoomPalette.green : nil
        let b = CampusScene.Block(x: station.x, y: station.y, w: 1.5, d: 0.8, h: 0.5)
        quad(station.x + 0.4, station.spot - 0.3, 0.7, 0.6, nil, RoomColor(hex ?? RoomPalette.grey, 0.35))
        box(b.x, b.y, b.w, b.d, 0, b.h, top: hex.map { RoomColor.mix("#2B3654", $0, 0.22) } ?? RoomColor("#2B3654"),
            left: RoomColor("#252F4B"), right: RoomColor("#1D2641"),
            stroke: RoomColor(hex ?? RoomPalette.grey, focused ? 0.95 : 0.4))
        poly(wallLeft(b, 0.05, 0.95, 0.58, 0.8),
             hex.map { RoomColor($0, 0.9) } ?? RoomColor(visible ? RoomPalette.green : RoomPalette.grey, 0.28))
        box(station.x + 0.48, station.y + 0.06, 0.62, 0.1, 0.5, 0.58,
            top: hex.map { RoomColor.mix("#36435F", $0, 0.55) } ?? RoomColor("#323E5B"),
            left: hex.map { RoomColor.mix("#2D3855", $0, 0.8) } ?? RoomColor("#2A3552"),
            right: hex.map { RoomColor.mix("#242E48", $0, 0.5) } ?? RoomColor("#222C46"))
        let screen = at(station.x + 0.79, station.y + 0.16, 0.8)
        if let hex {
            glow(screen, unit * 1.1, hex, 0.26)
        } else {
            dot(screen, 2.2, RoomColor(visible ? RoomPalette.green : RoomPalette.muted,
                                       0.5 + 0.3 * sin(clock * 1.2 + Double(station.index))))
        }
        let outX = station.x + 1.24, outY = station.y + 0.5
        if state == "ready" {
            crate(outX, outY, 0.5, RoomPalette.green, 0.34, tape: .white(0.75))
        } else if state == "writing" {
            // The answer being written: an open crate, and the tokens going into it. How far along it is isn't
            // reported, so the crate is drawn half full and never claims a share.
            let size = 0.34, tall = 0.27
            box(outX - size / 2, outY - size / 2, size, size, 0.5, tall, top: RoomColor("#161D30"), left: RoomColor("#53607F"),
                right: RoomColor("#444F6C"))
            let level = 0.5 + tall * 0.5
            poly([at(outX - size / 2, outY - size / 2, level), at(outX + size / 2, outY - size / 2, level),
                  at(outX + size / 2, outY + size / 2, level), at(outX - size / 2, outY + size / 2, level)],
                 RoomColor(RoomPalette.violet, 0.9))
            for spark in 0..<3 {
                let share = (clock * feed * 0.43 + Double(spark) / 3).truncatingRemainder(dividingBy: 1)
                dot(at(station.x + 0.79 + (outX - station.x - 0.79) * share, station.y + 0.16 + (outY - station.y - 0.16) * share,
                       0.85 + 0.3 * sin(share * Double.pi)), 1.9, RoomColor("#D9CEFF", 0.95))
            }
        }
        hit("slot\(station.index)", tip: state == "writing" ? "busy" : state, title: "Slot \(station.index + 1)",
            block: CampusScene.Block(x: station.x, y: station.y, w: 1.5, d: 0.8, h: 1.1))
    }

    /// A courier: a small robot that walks, with what it carries held above it.
    private mutating func courier(_ index: Int, _ place: CourierPlace, fill: Double) {
        let foot = at(place.x, place.y), s = unit * 0.62, x = foot.x, y = foot.y
        let stride = place.walking ? sin(clock * 11 + Double(index)) : 0
        inks.append(.oval(center: foot, rx: s * 0.25, ry: s * 0.1, fill: .black(0.35), stroke: nil, width: 0))
        let leg = RoomColor("#8E9AB8")
        line([RoomPoint(x: x - s * 0.09, y: y - s * 0.28), RoomPoint(x: x - s * 0.09 + stride * s * 0.1, y: y - s * 0.03)], leg, width: s * 0.11)
        line([RoomPoint(x: x + s * 0.09, y: y - s * 0.28), RoomPoint(x: x + s * 0.09 - stride * s * 0.1, y: y - s * 0.03)], leg, width: s * 0.11)
        poly(rounded(x - s * 0.22, y - s * 0.66, s * 0.44, s * 0.42, s * 0.12), RoomColor("#C9D2EA"))
        let band = place.carry.isEmpty ? RoomPalette.grey : place.carry == "green" ? RoomPalette.green : RoomPalette.amber
        rect(x - s * 0.22, y - s * 0.49, s * 0.44, s * 0.09, RoomColor(band))
        // The head: a dome, then a visor with one blue eye.
        var dome: [RoomPoint] = []
        for step in 0...8 {
            let angle = Double.pi + Double(step) / 8 * Double.pi
            dome.append(RoomPoint(x: x + cos(angle) * s * 0.2, y: y - s * 0.72 + sin(angle) * s * 0.2))
        }
        dome.append(RoomPoint(x: x + s * 0.2, y: y - s * 0.64))
        dome.append(RoomPoint(x: x - s * 0.2, y: y - s * 0.64))
        poly(dome, RoomColor("#E3E8F7"))
        poly(rounded(x - s * 0.14, y - s * 0.82, s * 0.28, s * 0.11, s * 0.05), RoomColor("#121829"))
        rect(x - s * 0.1, y - s * 0.79, s * 0.2, s * 0.04, RoomColor(RoomPalette.blue))
        if !place.carry.isEmpty {
            crate(place.x, place.y, 0.72, place.carry == "green" ? RoomPalette.green : RoomPalette.amber, 0.3,
                  tape: place.carry == "green" ? .white(0.75) : place.carry == "blue" ? RoomColor(RoomPalette.blue) : nil)
        }
        if place.sparks {
            // The stored part of the prompt coming off the shelves.
            let modules = max(1, Int((fill * 12).rounded(.up)))
            for spark in 0..<6 {
                let module = (spark * 5 + index) % modules
                let share = (clock * 1.5 + Double(spark) / 6).truncatingRemainder(dividingBy: 1)
                let fromX = module < 6 ? 1.01 : 0.39, fromY = 0.8 + Double(module % 6) * 0.49, fromZ = module < 6 ? 0.6 : 1.15
                let point = at(fromX + (place.x - fromX) * share, fromY + (place.y - fromY) * share,
                               fromZ + (0.95 - fromZ) * share + 0.4 * sin(share * Double.pi))
                glow(point, unit * 0.24, RoomPalette.blue, 0.6)
                dot(point, 1.9, RoomColor("#E4F4FF"))
            }
        }
        hits.append(RoomHit(id: "courier\(index)", tip: "courier", title: "Courier \(RoomInside.couriers[index])",
                            sub: place.doing, x0: x - s * 0.45, y0: y - s * 1.55, x1: x + s * 0.45, y1: y + 5))
    }

    /// Gizmo as an android: it walks to what it explains and stands there.
    mutating func gizmo(_ spot: CampusScene.Spot, walking: Bool, facing: Double, size: Double, speaking: Bool = true) {
        let foot = at(spot.x, spot.y), s = unit * size, x = foot.x, y = foot.y
        let stride = walking ? sin(clock * 9) : 0
        let bob = walking ? abs(stride) * s * 0.03 : sin(clock * 1.6) * s * 0.012
        inks.append(.oval(center: foot, rx: s * 0.22, ry: s * 0.09, fill: .black(0.35), stroke: nil, width: 0))
        let limb = RoomColor("#AEB8D4")
        line([RoomPoint(x: x - s * 0.08, y: y - s * 0.3), RoomPoint(x: x - s * 0.08 + stride * s * 0.09, y: y - s * 0.02)], limb, width: s * 0.085)
        line([RoomPoint(x: x + s * 0.08, y: y - s * 0.3), RoomPoint(x: x + s * 0.08 - stride * s * 0.09, y: y - s * 0.02)], limb, width: s * 0.085)
        line([RoomPoint(x: x - s * 0.2, y: y - s * 0.56 - bob), RoomPoint(x: x - s * 0.25 - stride * s * 0.05, y: y - s * 0.36 - bob)], limb, width: s * 0.07)
        line([RoomPoint(x: x + s * 0.2, y: y - s * 0.56 - bob), RoomPoint(x: x + s * 0.25 + stride * s * 0.05, y: y - s * 0.36 - bob)], limb, width: s * 0.07)
        poly(rounded(x - s * 0.18, y - s * 0.64 - bob, s * 0.36, s * 0.36, s * 0.1), RoomColor("#E3E8F7"))
        dot(RoomPoint(x: x, y: y - s * 0.47 - bob), s * 0.05, RoomColor(RoomPalette.violet))
        let head = y - s - bob
        poly(rounded(x - s * 0.25, head, s * 0.5, s * 0.36, s * 0.13), RoomColor("#F2F4FB"))
        poly(rounded(x - s * 0.19 + facing * s * 0.02, head + s * 0.07, s * 0.38, s * 0.22, s * 0.09), RoomColor("#121829"))
        // Its face is a gauge: a blue dial and an amber needle that drifts.
        let dialX = x + facing * s * 0.02, dialY = head + s * 0.25
        var dial: [RoomPoint] = []
        for step in 0...8 {
            let angle = Double.pi + Double(step) / 8 * Double.pi
            dial.append(RoomPoint(x: dialX + cos(angle) * s * 0.12, y: dialY + sin(angle) * s * 0.12))
        }
        line(dial, RoomColor(RoomPalette.blue), width: s * 0.035)
        let needle = Double.pi * (1.25 + 0.5 * (0.5 + 0.5 * sin(clock * 1.1)))
        line([RoomPoint(x: dialX, y: dialY), RoomPoint(x: dialX + cos(needle) * s * 0.1, y: dialY + sin(needle) * s * 0.1)],
             RoomColor(RoomPalette.amber), width: s * 0.035)
        line([RoomPoint(x: x, y: head), RoomPoint(x: x, y: head - s * 0.13)], limb, width: s * 0.04)
        glow(RoomPoint(x: x, y: head - s * 0.15), s * 0.22, RoomPalette.green, 0.5)
        dot(RoomPoint(x: x, y: head - s * 0.15), s * 0.045, RoomColor(RoomPalette.green))
        if speaking {
            poly(rounded(x + s * 0.2, head - s * 0.5, s * 0.62, s * 0.3, s * 0.15), RoomColor(r: 12 / 255, g: 17 / 255, b: 29 / 255, a: 0.9))
            for bead in 0..<3 {
                dot(RoomPoint(x: x + s * 0.35 + Double(bead) * s * 0.16, y: head - s * 0.35), s * 0.045,
                    RoomColor(RoomPalette.green, 0.45 + 0.45 * sin(clock * 5 - Double(bead))))
            }
        }
        hits.append(RoomHit(id: "gizmo", tip: "gizmo", title: "", sub: "", x0: x - s * 0.3, y0: head - s * 0.2, x1: x + s * 0.3, y1: y + 4))
    }
}
