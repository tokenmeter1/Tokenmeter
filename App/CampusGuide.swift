import Foundation

/// Gizmo's rounds on the campus. It walks the roads from one building to the next, stands in front of each
/// and says what it finds there, crosses to the machines this one is connected to and comes back. The route is
/// worked out once, with the scene, so both painters walk the same way; where Gizmo is at a moment follows
/// from the clock alone, and nothing has to be remembered between two frames.
///
/// What it says comes from what the scene already holds, so it claims nothing an engine doesn't report.
struct CampusGuide: Encodable, Equatable {
    /// A point on the route. One with words is a stop; one without is a corner Gizmo walks through.
    struct Waypoint: Encodable, Equatable {
        var x: Double
        var y: Double
        var say = ""
        /// The building or the plot the words are about.
        var about = ""
    }

    /// Where Gizmo is at a moment.
    struct Place: Equatable {
        var spot: CampusScene.Spot
        var walking: Bool
        /// 1 when it faces right on the screen, -1 when it faces left.
        var facing: Double
        /// The waypoint it is standing at and talking about, or -1.
        var stop: Int
    }

    /// The round, which ends where it began.
    var route: [Waypoint] = []

    /// Tiles a second, and how long it stands at a stop.
    static let pace = 1.5
    static let pause = 5.0
    /// How long it stands still when it is asked for the Doctor's finding.
    static let hold = 7.0
    /// How tall it is drawn, in tiles.
    static let size = 1.12

    // MARK: Where it is

    /// How long one round takes.
    var round: Double {
        var seconds = 0.0
        for index in route.indices {
            if !route[index].say.isEmpty { seconds += Self.pause }
            seconds += length(from: index) / Self.pace
        }
        return seconds
    }

    private func length(from index: Int) -> Double {
        let here = route[index], next = route[(index + 1) % route.count]
        return ((next.x - here.x) * (next.x - here.x) + (next.y - here.y) * (next.y - here.y)).squareRoot()
    }

    /// Where Gizmo is `clock` seconds into its rounds; nil when there is no campus to walk.
    func place(_ clock: Double) -> Place? {
        guard let first = route.first else { return nil }
        let home = Place(spot: CampusScene.Spot(x: first.x, y: first.y), walking: false, facing: 1,
                         stop: first.say.isEmpty ? -1 : 0)
        let whole = round
        guard route.count > 1, whole > 0 else { return home }
        // It arrives at the first stop facing the way the last stretch ran.
        var facing = 1.0
        for index in route.indices where length(from: index) > 0.0001 {
            let here = route[index], next = route[(index + 1) % route.count]
            facing = (next.x - here.x) - (next.y - here.y) >= 0 ? 1 : -1
        }
        var left = max(0, clock).truncatingRemainder(dividingBy: whole)
        for index in route.indices {
            let here = route[index], next = route[(index + 1) % route.count]
            if !here.say.isEmpty {
                if left < Self.pause {
                    return Place(spot: CampusScene.Spot(x: here.x, y: here.y), walking: false, facing: facing, stop: index)
                }
                left -= Self.pause
            }
            let stretch = length(from: index)
            guard stretch > 0.0001 else { continue }
            facing = (next.x - here.x) - (next.y - here.y) >= 0 ? 1 : -1
            let time = stretch / Self.pace
            if left < time {
                let share = left / time
                return Place(spot: CampusScene.Spot(x: here.x + (next.x - here.x) * share, y: here.y + (next.y - here.y) * share),
                             walking: true, facing: facing, stop: -1)
            }
            left -= time
        }
        return home
    }

    /// The part of the view Gizmo covers, for the pointer.
    static func bounds(_ place: Place, view: CampusProjection) -> (x0: Double, y0: Double, x1: Double, y1: Double) {
        let foot = view.point(place.spot.x, place.spot.y), tall = view.tile * size
        return (foot.x - tall * 0.32, foot.y - tall * 1.25, foot.x + tall * 0.32, foot.y + 4)
    }

    // MARK: The round

    /// The round for a campus: every machine that answers, by the roads and the links between them.
    static func of(_ scene: CampusScene) -> CampusGuide {
        guard let home = scene.plots.first else { return CampusGuide() }
        var route: [Waypoint] = []

        func add(_ spot: CampusScene.Spot, say: String = "", about: String = "") {
            if let last = route.last, abs(last.x - spot.x) < 0.01, abs(last.y - spot.y) < 0.01 {
                // Already standing here: the words go with the point it has.
                if !say.isEmpty, last.say.isEmpty {
                    route[route.count - 1].say = say
                    route[route.count - 1].about = about
                    return
                }
                if say.isEmpty { return }
            }
            route.append(Waypoint(x: spot.x, y: spot.y, say: say, about: about))
        }
        // From one road of a plot to another it goes round by the plot's right edge, clear of the buildings.
        func walk(on plot: CampusScene.Plot, to spot: CampusScene.Spot, say: String = "", about: String = "") {
            if let last = route.last, abs(last.y - spot.y) > 0.01 {
                let edge = plot.x + plot.width - 0.4
                add(CampusScene.Spot(x: edge, y: last.y))
                add(CampusScene.Spot(x: edge, y: spot.y))
            }
            add(spot, say: say, about: about)
        }
        func visit(_ index: Int) {
            let plot = scene.plots[index]
            for stop in stops(on: plot, in: scene) {
                walk(on: plot, to: CampusScene.Spot(x: stop.x, y: stop.y), say: stop.say, about: stop.about)
            }
            // The machine behind this one and the one beside it are reached from here; a machine that stands
            // behind another leads nowhere further.
            guard index % 2 == 0 else { return }
            for next in [index + 1, index + 2] where next < scene.plots.count && next - 1 < scene.links.count {
                let other = scene.plots[next], link = scene.links[next - 1]
                guard other.online, plot.online, link.ok, let from = link.points.first, let to = link.points.last,
                      let near = roads(of: plot).first else { continue }
                // Onto this plot's road where the link leaves it, along the link, and onto the other's road.
                var way = [CampusScene.Spot(x: from.x, y: next % 2 == 1 ? near : from.y)] + link.points
                let far = roads(of: other)
                if next % 2 == 1, let last = far.last { way.append(CampusScene.Spot(x: to.x, y: last)) }
                guard let start = way.first, let end = way.last else { continue }
                walk(on: plot, to: start)
                for spot in way.dropFirst() { add(spot) }
                visit(next)
                walk(on: other, to: end)
                for spot in way.reversed().dropFirst() { add(spot) }
            }
        }

        visit(0)
        guard let first = route.first, route.contains(where: { !$0.say.isEmpty }) else {
            // Nothing to say anywhere: it waits by this machine's tower.
            let spot = towerStop(home)
            return CampusGuide(route: [Waypoint(x: spot.x, y: spot.y)])
        }
        walk(on: home, to: CampusScene.Spot(x: first.x, y: first.y))
        if route.count > 1, let last = route.last, last.say.isEmpty,
           abs(last.x - first.x) < 0.01, abs(last.y - first.y) < 0.01 {
            route.removeLast()
        }
        return CampusGuide(route: route)
    }

    /// The middle of each road that runs across a plot, from the back of the plot to the front.
    private static func roads(of plot: CampusScene.Plot) -> [Double] {
        plot.roads.filter { abs($0.w - plot.width) < 0.01 }.map { $0.y + $0.d / 2 }.sorted()
    }

    /// On the road in front of a machine's tower.
    private static func towerStop(_ plot: CampusScene.Plot) -> CampusScene.Spot {
        let road = roads(of: plot).first ?? plot.y + plot.depth / 2
        let middle = plot.tower.x + plot.tower.w / 2
        return CampusScene.Spot(x: min(max(middle, plot.x + 0.4), plot.x + plot.width - 0.4), y: road)
    }

    /// Where Gizmo stops on a plot: at its tower and at the door of every building that is running, road by
    /// road and from left to right.
    private static func stops(on plot: CampusScene.Plot, in scene: CampusScene) -> [Waypoint] {
        guard plot.online else { return [] }
        let tower = towerStop(plot)
        var found = [Waypoint(x: tower.x, y: tower.y, say: line(about: plot), about: plot.id)]
        for building in scene.buildings where building.plot == plot.id {
            let words = line(about: building)
            guard !words.isEmpty else { continue }
            // The road's middle: the queue's lane runs nearer the building than that.
            found.append(Waypoint(x: building.entry.x, y: building.labelBelow ? building.lane - 0.2 : building.lane + 0.2,
                                  say: words, about: building.id))
        }
        return found.sorted { abs($0.y - $1.y) > 0.01 ? $0.y < $1.y : $0.x < $1.x }
    }

    // MARK: What it says

    /// A speed as Gizmo says it: whole tokens a second, with a decimal under ten.
    static func speed(_ flow: Double) -> String {
        String(format: flow >= 10 ? "%.0f" : "%.1f", flow)
    }

    /// The machine's name as it is spoken: without the "This machine" in front.
    static func name(of plot: CampusScene.Plot) -> String {
        let prefix = "This machine · "
        return plot.name.hasPrefix(prefix) ? String(plot.name.dropFirst(prefix.count)) : plot.name
    }

    /// What Gizmo says in front of a machine's tower.
    static func line(about plot: CampusScene.Plot) -> String {
        let name = name(of: plot)
        if plot.hot { return "\(name) is running hot and slowing itself down. I would give it some air." }
        if !plot.chip.isEmpty { return "\(name) wants a look: \(plot.chip)." }
        if plot.load >= 0 {
            let share = Int((plot.load * 100).rounded())
            return share < 5 ? "\(name) is taking it easy. Its graphics card is \(share)% busy."
                : "\(name)'s graphics card is \(share)% busy."
        }
        return "\(name) is answering. It doesn't say how hard its graphics card is working."
    }

    /// What Gizmo says at a building's door; nothing for one that isn't running.
    static func line(about building: CampusScene.Building) -> String {
        let model = building.model, engine = building.engine, flow = building.stream
        switch building.art {
        case "desks":
            let full = building.limitKnown && building.desks > 0 && building.busy >= building.desks
            if building.queue > 0 {
                let line = building.queue == 1 ? "one request in line" : "\(building.queue) requests in line"
                return full ? "\(model) has every desk busy and \(line). More slots would help, if memory allows."
                    : "\(model) has \(line)."
            }
            if building.busy > 0 {
                let nobody = building.queue == 0 ? " and nobody waiting" : ""
                if flow > 0.05 { return "\(model) is cruising. \(speed(flow)) tokens a second\(nobody)." }
                return "\(model) is answering \(building.busy == 1 ? "one request" : "\(building.busy) requests")\(nobody)."
            }
            return "\(model) is ready and quiet."
        case "core":
            return flow > 0.05 ? "\(model) is writing, but \(engine) only tells me how fast, not how many."
                : "\(model) is quiet. \(engine) tells me its speed, not its requests."
        case "windows":
            return "\(model) is loaded. \(engine) doesn't say what it is working on."
        case "gauge":
            return "\(model) is still being loaded into memory."
        case "tools":
            return building.state == "working" ? "An agent is waiting on a tool here. \(building.caption)."
                : "The tools coding agents use on this machine: \(model). Nobody is waiting on one."
        default:
            return ""
        }
    }
}
