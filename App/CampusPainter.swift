import Foundation

/// A colour with its opacity, as numbers from 0 to 1, so the drawing can be worked out without a window.
struct RoomColor: Encodable, Equatable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double

    /// A "#rrggbb" colour at an opacity.
    init(_ hex: String, _ opacity: Double = 1) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        let value = UInt32(digits, radix: 16) ?? 0
        r = Double((value >> 16) & 0xFF) / 255
        g = Double((value >> 8) & 0xFF) / 255
        b = Double(value & 0xFF) / 255
        a = min(1, max(0, opacity))
    }

    init(r: Double, g: Double, b: Double, a: Double) {
        self.r = r; self.g = g; self.b = b; self.a = min(1, max(0, a))
    }

    static func white(_ opacity: Double) -> RoomColor { RoomColor(r: 1, g: 1, b: 1, a: opacity) }
    /// One colour blended toward another, keeping the first one's opacity.
    func toward(_ other: RoomColor, _ share: Double) -> RoomColor {
        let t = min(1, max(0, share))
        return RoomColor(r: r + (other.r - r) * t, g: g + (other.g - g) * t, b: b + (other.b - b) * t, a: a)
    }
    static func black(_ opacity: Double) -> RoomColor { RoomColor(r: 0, g: 0, b: 0, a: opacity) }

    /// One colour blended toward another: 0 is the first, 1 the second.
    static func mix(_ first: String, _ second: String, _ share: Double) -> RoomColor {
        let from = RoomColor(first), to = RoomColor(second), t = min(1, max(0, share))
        return RoomColor(r: from.r + (to.r - from.r) * t, g: from.g + (to.g - from.g) * t,
                         b: from.b + (to.b - from.b) * t, a: 1)
    }
}

/// A point in the view.
struct RoomPoint: Encodable, Equatable {
    var x: Double
    var y: Double
}

/// One stroke of the campus: everything the Machine Room draws comes down to a list of these, in order. The
/// list is worked out by `CampusPainter`, which needs no window, so the drawing can be checked by the tests
/// and looked at on a machine that can't build the Mac app; the Mac view only carries the strokes out.
enum RoomInk: Encodable, Equatable {
    /// A polygon (closed) or a line through points, filled and stroked as given.
    case shape(points: [RoomPoint], closed: Bool, fill: RoomColor?, stroke: RoomColor?, width: Double,
               dash: [Double], phase: Double)
    case oval(center: RoomPoint, rx: Double, ry: Double, fill: RoomColor?, stroke: RoomColor?, width: Double)
    /// Light fading out from a point.
    case glow(center: RoomPoint, radius: Double, color: RoomColor)
    /// A line of text with its baseline at a point. `align` is "left", "center" or "right"; `face` is "title"
    /// (the campus's display face, bold), "bold" or "plain".
    case text(at: RoomPoint, words: String, size: Double, face: String, color: RoomColor, align: String)
    /// A building's label: a dark plate with a state dot, the model and what it is doing. `left` is the plate's
    /// left edge (its state dot is `CampusPainter.plateDot` in from it, over the leader to its building); `y` is
    /// the plate's top when it hangs below a building, its bottom when it floats above one.
    case pill(left: Double, y: Double, title: String, line: String, tone: RoomColor, below: Bool)
    /// The amber chip above a machine that is in trouble, centred on a point at its bottom edge.
    case chip(at: RoomPoint, words: String)
    /// Writing on a wall inside a building: a line of text from a point, leaning with the wall. `rise` is how
    /// far the baseline climbs for each point it runs: -0.5 on the left wall, 0.5 on the back wall.
    case slant(at: RoomPoint, words: String, size: Double, face: String, color: RoomColor, rise: Double)
    /// A desk's tag inside a building: a small dark plate with a state dot and one line, centred on `center`
    /// with its top at `y`. `dim` writes the line in the quiet colour.
    case tag(center: Double, y: Double, words: String, tone: RoomColor, dim: Bool)
}

/// Something under the pointer inside a building: a desk, a courier, a parcel or a piece of equipment, with
/// the rectangle of the view it covers. `tip` names the hover card in the room's `tips`; `title` and `sub`,
/// when not empty, replace that card's.
struct RoomHit: Encodable, Equatable {
    var id: String
    var tip: String
    var title: String
    var sub: String
    var x0: Double
    var y0: Double
    var x1: Double
    var y1: Double

    func holds(_ x: Double, _ y: Double) -> Bool { x >= x0 && x <= x1 && y >= y0 && y <= y1 }
}

/// Draws the campus as a list of strokes: the ground, the links between machines, each plot with its roads,
/// trees, lamps and tower, each building in the form its engine's reports allow, the queues and streams, and
/// the labels. It follows the concept rendering stroke for stroke.
struct CampusPainter {
    var scene: CampusScene
    var view: CampusProjection
    /// Seconds, for everything that moves. A still campus is painted at a fixed moment.
    var clock: Double
    /// The building under the pointer, and the building or plot whose drawer is open.
    var hovered = ""
    var opened = ""
    /// When a finished request left each building, on the same clock: a parcel rides out along the stream.
    var leaving: [String: [Double]] = [:]
    /// Where Gizmo is on its rounds, and whether it is saying something; nil draws no Gizmo.
    var guide: CampusGuide.Place?
    var speaking = false
    /// Parts of the stage that something stands over, such as Gizmo's bubble and the zoom buttons: the labels
    /// and the machines' names keep off them.
    var clear: [(x0: Double, y0: Double, x1: Double, y1: Double)] = []

    var inks: [RoomInk] = []
    /// What can be hovered inside a building, in the order it was drawn: the last one a point is in is on top.
    var hits: [RoomHit] = []
    var unit: Double { view.tile }

    init(scene: CampusScene, view: CampusProjection, clock: Double, hovered: String = "", opened: String = "",
         leaving: [String: [Double]] = [:]) {
        self.scene = scene
        self.view = view
        self.clock = clock
        self.hovered = hovered
        self.opened = opened
        self.leaving = leaving
    }

    /// How fast a parcel that has just been finished rides out, in tiles a second.
    static let parcelSpeed = 3.2
    /// A label's plate: its height, and about how wide its two lines make it (a painter measures the real
    /// text; this is only for keeping two plates apart).
    static let plateHeight = 37.0
    /// How far in from a plate's left edge its state dot is: the leader to the building meets the plate there.
    static let plateDot = 13.0
    static func plateWidth(_ title: String, _ line: String) -> Double {
        max(Double(title.count) * 7.3 + 14, Double(line.count) * 5.7) + 18
    }

    // MARK: The whole campus

    /// What to draw. The names on the ground and the labels come last, over everything, and don't move, so a view
    /// can draw them on a layer of their own that is only redrawn when the scene changes (`.writing`), and
    /// everything else (`.scene`) as often as it moves. Drawn one over the other they are the whole campus.
    enum Layer { case all, scene, writing }

    mutating func paint(_ layer: Layer = .all) -> [RoomInk] {
        inks = []
        if layer == .writing {
            yardTags()
            labels()
            return inks
        }
        ground()
        for link in scene.links { draw(link) }
        for plot in scene.plots { draw(ground: plot) }
        for plot in scene.plots { for lamp in plot.lamps { draw(lamp: lamp, lit: plot.online) } }
        for building in scene.buildings { flow(building) }
        for courier in scene.couriers { draw(courier) }

        // Everything that stands up, from the back of the campus to the front.
        var standing: [(depth: Double, draw: (inout CampusPainter) -> Void)] = []
        for plot in scene.plots {
            for tower in plot.fanTowers {
                let b = tower.block
                standing.append((b.x + b.y + b.w / 2 + b.d / 2, { $0.draw(tower: tower, of: plot) }))
            }
            for tree in plot.trees { standing.append((tree.x + tree.y, { $0.draw(tree: tree, dim: !plot.online) })) }
            for panel in plot.panels { standing.append((panel.x + panel.y + 0.3, { $0.draw(panel: panel, dim: !plot.online) })) }
            for cache in plot.caches {
                let b = cache.block
                standing.append((b.x + b.y + b.w / 2 + b.d / 2, { $0.draw(cache: cache, dim: !plot.online) }))
            }
            for turbine in plot.turbines { standing.append((turbine.x + turbine.y, { $0.draw(turbine: turbine, dim: !plot.online) })) }
            for house in plot.houses {
                let b = house.block
                if let glass = house.glass {
                    standing.append((glass.x + glass.y, { $0.glassFloor(glass) }))
                    standing.append((glass.x + glass.y + glass.w + glass.d, { $0.glassFront(glass) }))
                }
                standing.append((b.x + b.y + b.w / 2 + b.d / 2, { $0.draw(house: house) }))
            }
        }
        for building in scene.buildings {
            standing.append((building.x + building.y, { $0.draw(building) }))
        }
        if let guide {
            let speaking = speaking
            standing.append((guide.spot.x + guide.spot.y, {
                $0.gizmo(guide.spot, walking: guide.walking, facing: guide.facing, size: CampusGuide.size, speaking: speaking)
            }))
        }
        for item in standing.sorted(by: { $0.depth < $1.depth }) { item.draw(&self) }
        for beam in scene.beams { draw(beam) }
        if layer == .scene { return inks }
        yardTags()
        labels()
        return inks
    }

    // MARK: Primitives

    func at(_ x: Double, _ y: Double, _ z: Double = 0) -> RoomPoint {
        let found = view.point(x, y, z)
        return RoomPoint(x: found.x, y: found.y)
    }

    mutating func poly(_ points: [RoomPoint], _ fill: RoomColor?, _ stroke: RoomColor? = nil, width: Double = 1,
                               dash: [Double] = []) {
        inks.append(.shape(points: points, closed: true, fill: fill, stroke: stroke, width: width, dash: dash, phase: 0))
    }

    mutating func line(_ points: [RoomPoint], _ stroke: RoomColor, width: Double, dash: [Double] = [],
                               phase: Double = 0) {
        inks.append(.shape(points: points, closed: false, fill: nil, stroke: stroke, width: width, dash: dash, phase: phase))
    }

    mutating func dot(_ center: RoomPoint, _ radius: Double, _ color: RoomColor) {
        inks.append(.oval(center: center, rx: radius, ry: radius, fill: color, stroke: nil, width: 0))
    }

    mutating func glow(_ center: RoomPoint, _ radius: Double, _ hex: String, _ opacity: Double) {
        guard opacity > 0.005, radius > 0.5 else { return }
        inks.append(.glow(center: center, radius: radius, color: RoomColor(hex, opacity)))
    }

    /// A box: the two walls that face the viewer, then its top.
    mutating func box(_ x: Double, _ y: Double, _ w: Double, _ d: Double, _ z: Double, _ h: Double,
                              top: RoomColor, left: RoomColor, right: RoomColor, stroke: RoomColor? = nil) {
        poly([at(x, y + d, z), at(x + w, y + d, z), at(x + w, y + d, z + h), at(x, y + d, z + h)], left, stroke)
        poly([at(x + w, y, z), at(x + w, y + d, z), at(x + w, y + d, z + h), at(x + w, y, z + h)], right, stroke)
        poly([at(x, y, z + h), at(x + w, y, z + h), at(x + w, y + d, z + h), at(x, y + d, z + h)], top, stroke)
    }

    /// A rectangle on a box's left-facing wall, by shares of the wall's width and height.
    func wallLeft(_ b: CampusScene.Block, _ u0: Double, _ u1: Double, _ v0: Double, _ v1: Double) -> [RoomPoint] {
        [at(b.x + u0 * b.w, b.y + b.d, v0 * b.h), at(b.x + u1 * b.w, b.y + b.d, v0 * b.h),
         at(b.x + u1 * b.w, b.y + b.d, v1 * b.h), at(b.x + u0 * b.w, b.y + b.d, v1 * b.h)]
    }

    /// The same on its right-facing wall.
    func wallRight(_ b: CampusScene.Block, _ u0: Double, _ u1: Double, _ v0: Double, _ v1: Double) -> [RoomPoint] {
        [at(b.x + b.w, b.y + b.d - u0 * b.d, v0 * b.h), at(b.x + b.w, b.y + b.d - u1 * b.d, v0 * b.h),
         at(b.x + b.w, b.y + b.d - u1 * b.d, v1 * b.h), at(b.x + b.w, b.y + b.d - u0 * b.d, v1 * b.h)]
    }

    func roof(_ b: CampusScene.Block) -> [RoomPoint] {
        [at(b.x, b.y, b.h), at(b.x + b.w, b.y, b.h), at(b.x + b.w, b.y + b.d, b.h), at(b.x, b.y + b.d, b.h)]
    }

    /// A parcel: a small crate with its own light.
    private mutating func parcel(_ x: Double, _ y: Double, _ z: Double, _ hex: String, size: Double = 0.26) {
        box(x - size / 2, y - size / 2, size, size, z, size * 0.85, top: RoomColor(hex),
            left: .mix(hex, RoomPalette.background, 0.3), right: .mix(hex, RoomPalette.background, 0.5))
        glow(at(x, y, z + size / 2), unit * 0.5, hex, 0.3)
    }

    static func length(_ path: [CampusScene.Spot]) -> Double {
        zip(path, path.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    /// The point a distance along a path.
    static func along(_ path: [CampusScene.Spot], _ distance: Double) -> CampusScene.Spot {
        var left = distance
        for (index, pair) in zip(path, path.dropFirst()).enumerated() {
            let span = hypot(pair.1.x - pair.0.x, pair.1.y - pair.0.y)
            if left <= span || index == path.count - 2 {
                let share = span > 0 ? min(1, max(0, left / span)) : 0
                return CampusScene.Spot(x: pair.0.x + (pair.1.x - pair.0.x) * share, y: pair.0.y + (pair.1.y - pair.0.y) * share)
            }
            left -= span
        }
        return path.last ?? CampusScene.Spot(x: 0, y: 0)
    }

    // MARK: The ground, the links and the plots

    /// A faint grid under everything, so the plots sit on something.
    private mutating func ground() {
        let color = RoomColor.white(0.028)
        let wide = scene.tilesWide, deep = scene.tilesDeep
        var x = -8.0
        while x <= wide + 8 {
            line([at(x, -8, -0.4), at(x, deep + 8, -0.4)], color, width: 1)
            x += 2
        }
        var y = -8.0
        while y <= deep + 8 {
            line([at(-8, y, -0.4), at(wide + 8, y, -0.4)], color, width: 1)
            y += 2
        }
    }

    /// The connection between two machines: dashes that run while both answer, and a cross where one doesn't.
    private mutating func draw(_ link: CampusScene.Link) {
        let points = link.points.map { at($0.x, $0.y, -0.4) }
        guard points.count > 1 else { return }
        let tint = link.tone.map { RoomPalette.color($0) } ?? RoomPalette.blue
        line(points, link.ok ? RoomColor(tint, 0.13) : .white(0.05), width: unit * 0.3)
        line(points, link.ok ? RoomColor(tint, 0.85) : RoomColor(RoomPalette.grey, 0.7), width: 2,
             dash: link.ok ? [6, 9] : [3, 7], phase: link.ok ? -clock * 14 : 0)
        if !link.ok {
            let from = points[(points.count - 1) / 2], to = points[(points.count - 1) / 2 + 1]
            let middle = RoomPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
            let grey = RoomColor(RoomPalette.grey)
            line([RoomPoint(x: middle.x - 5, y: middle.y - 5), RoomPoint(x: middle.x + 5, y: middle.y + 5)], grey, width: 2)
            line([RoomPoint(x: middle.x + 5, y: middle.y - 5), RoomPoint(x: middle.x - 5, y: middle.y + 5)], grey, width: 2)
        }
    }

    /// A machine's slab of ground, with its roads and the pads its servers' models share.
    private mutating func draw(ground plot: CampusScene.Plot) {
        let off = !plot.online
        let edge = RoomColor(plot.hot ? RoomPalette.amber : RoomPalette.blue, off ? 0.08 : 0.22)
        box(plot.x, plot.y, plot.width, plot.depth, -0.4, 0.4,
            top: RoomColor(off ? "#151D30" : "#172138"), left: RoomColor(off ? "#0D1422" : "#0F182B"),
            right: RoomColor(off ? "#0A101C" : "#0C1424"), stroke: edge)
        for road in plot.roads {
            poly([at(road.x, road.y), at(road.x + road.w, road.y), at(road.x + road.w, road.y + road.d),
                  at(road.x, road.y + road.d)], RoomColor(off ? "#171F31" : "#202C47"))
        }
        for pad in plot.pads {
            poly([at(pad.x, pad.y), at(pad.x + pad.w, pad.y), at(pad.x + pad.w, pad.y + pad.d), at(pad.x, pad.y + pad.d)],
                 RoomColor(RoomPalette.violet, off ? 0.03 : 0.06), RoomColor(RoomPalette.violet, off ? 0.15 : 0.32),
                 width: 1, dash: [5, 4])
        }
        if plot.id == opened {
            poly([at(plot.x, plot.y), at(plot.x + plot.width, plot.y), at(plot.x + plot.width, plot.y + plot.depth),
                  at(plot.x, plot.y + plot.depth)], nil, RoomColor(RoomPalette.blue, 0.9), width: 2)
        }
    }

    // MARK: The power yard

    /// The smallest tile the yard's names are written at; below it they would only crowd each other.
    static let yardWriting = 18.0

    /// A solar panel on two short legs, tilted toward the viewer: one cell per core, or four for a panel that
    /// stands for several, each lit with its load. A core on the 3D V-Cache stands on a pink layer of cache.
    private mutating func draw(panel q: CampusScene.Panel, dim: Bool) {
        let tint = q.kind == "E" ? RoomPalette.green : RoomPalette.blue
        let stacked = q.kind == "V"
        let base = stacked ? 0.2 : 0.06, back = base + 0.26, front = base + 0.08
        func surface(_ u: Double, _ v: Double, _ lift: Double = 0) -> RoomPoint {
            at(q.x + u * q.w, q.y + v * q.d, back + (front - back) * v + lift)
        }
        inks.append(.oval(center: at(q.x + q.w / 2, q.y + q.d / 2), rx: q.w * unit * 0.75, ry: q.w * unit * 0.32,
                          fill: .black(0.22), stroke: nil, width: 0))
        line([at(q.x + q.w * 0.25, q.y + q.d * 0.7), surface(0.25, 0.7)], RoomColor("#3A4868"), width: 1.2)
        line([at(q.x + q.w * 0.75, q.y + q.d * 0.7), surface(0.75, 0.7)], RoomColor("#3A4868"), width: 1.2)
        if stacked {
            box(q.x + 0.03, q.y + 0.03, q.w - 0.06, q.d - 0.06, 0.04, 0.13, top: RoomColor("#3A2347"), left: RoomColor("#4A2A57"),
                right: RoomColor("#33203F"), stroke: RoomColor(RoomPalette.pink, dim ? 0.2 : 0.55))
            line([at(q.x + 0.03, q.y + q.d - 0.03, 0.105), at(q.x + q.w - 0.03, q.y + q.d - 0.03, 0.105)],
                 RoomColor(RoomPalette.pink, dim ? 0.3 : 0.9), width: 1.4)
        }
        // The panel's edge, then its cells.
        poly([surface(0, 1), surface(1, 1), surface(1, 1, -0.06), surface(0, 1, -0.06)], RoomColor("#0E1628"))
        poly([surface(1, 0), surface(1, 1), surface(1, 1, -0.06), surface(1, 0, -0.06)], RoomColor("#0B1222"))
        let cells = max(1, q.cells.count), columns = cells == 1 ? 1 : 2, rows = cells == 1 ? 1 : 2
        var average = 0.0
        for (index, value) in q.cells.enumerated() {
            let load = dim ? 0 : max(0, value)
            average += load / Double(cells)
            let column = Double(index % columns), row = Double(index / columns)
            let u0 = column / Double(columns) + 0.03, u1 = (column + 1) / Double(columns) - 0.03
            let v0 = row / Double(rows) + 0.05, v1 = (row + 1) / Double(rows) - 0.05
            poly([surface(u0, v0), surface(u1, v0), surface(u1, v1), surface(u0, v1)],
                 RoomColor.mix(cells > 1 ? "#0F1930" : "#14213C", tint, 0.08 + 0.72 * load))
            let strips = cells == 1 ? 3 : 2
            for strip in 1..<strips {
                let u = u0 + (u1 - u0) * Double(strip) / Double(strips)
                line([surface(u, v0), surface(u, v1)], .white(0.07 + 0.08 * load), width: 0.8)
            }
            line([surface(u0, (v0 + v1) / 2), surface(u1, (v0 + v1) / 2)], .white(0.06 + 0.06 * load), width: 0.8)
        }
        poly([surface(0, 0), surface(1, 0), surface(1, 1), surface(0, 1)], nil,
             RoomColor(tint, dim ? 0.15 : cells > 1 ? 0.75 : 0.5), width: cells > 1 ? 1.4 : 1)
        if !dim { glow(surface(0.5, 0.45, 0.1), unit * (0.35 + 0.45 * average), tint, 0.08 + 0.3 * average) }
    }

    /// The 3D V-Cache beside its cores: a pink battery block with the cache's size over it.
    private mutating func draw(cache: CampusScene.Cache, dim: Bool) {
        let b = cache.block
        box(b.x, b.y, b.w, b.d, 0, b.h, top: RoomColor("#3A2347"), left: RoomColor("#2E1C3A"), right: RoomColor("#251731"),
            stroke: RoomColor(RoomPalette.pink, dim ? 0.2 : 0.6))
        for level in 0..<4 {
            let v = 0.14 + Double(level) * 0.2
            poly(wallLeft(b, 0.18, 0.82, v, v + 0.12), dim ? .white(0.06) : RoomColor(RoomPalette.pink, 0.85))
        }
        box(b.x + b.w * 0.3, b.y + b.d * 0.3, b.w * 0.4, b.d * 0.4, b.h, 0.08,
            top: RoomColor("#F7B5E6"), left: RoomColor("#C06AA8"), right: RoomColor("#9A4F87"))
        if !dim { glow(at(b.x + b.w / 2, b.y + b.d / 2, b.h), unit * 0.8, RoomPalette.pink, 0.22) }
        guard unit >= Self.yardWriting else { return }
        let top = at(b.x + b.w / 2, b.y + b.d / 2, b.h + 0.5)
        inks.append(.text(at: RoomPoint(x: top.x, y: top.y - 4), words: cache.label, size: 11, face: "bold",
                          color: RoomColor("#F7B5E6"), align: "center"))
    }

    /// A wind turbine: a few of one GPU's cores, turning with the card's load and brighter the busier it is.
    private mutating func draw(turbine t: CampusScene.Turbine, dim: Bool) {
        let foot = at(t.x, t.y), top = at(t.x, t.y, 1.75), s = unit
        func point(_ x: Double, _ y: Double) -> RoomPoint { RoomPoint(x: x, y: y) }
        inks.append(.oval(center: foot, rx: s * 0.16, ry: s * 0.07, fill: .black(0.3), stroke: nil, width: 0))
        poly([point(foot.x - 2.2, foot.y), point(foot.x + 2.2, foot.y), point(top.x + 0.9, top.y), point(top.x - 0.9, top.y)],
             RoomColor(dim ? "#4A5672" : "#AEBBD3"))
        poly([foot, point(foot.x + 2.2, foot.y), point(top.x + 0.9, top.y), top], RoomColor(dim ? "#3A4560" : "#7F8DA8"))
        let load = dim ? 0 : max(0, t.load)
        if !dim { glow(top, s * (0.25 + 0.35 * load), RoomPalette.blue, 0.1 + 0.35 * load) }
        let turn = (dim ? 0 : clock * t.spin) + t.phase, r = s * 0.42
        for blade in 0..<3 {
            let angle = turn + Double(blade) * 2.094
            let tip = point(top.x + cos(angle) * r, top.y + sin(angle) * r)
            let side = point(top.x + cos(angle + 0.25) * r * 0.3, top.y + sin(angle + 0.25) * r * 0.3)
            poly([top, side, tip], dim ? RoomColor("#56627C") : .mix("#56627C", "#F2F6FF", 0.25 + 0.75 * load))
        }
        dot(top, 2.3, RoomColor(dim ? "#56627C" : "#E8EDF7"))
    }

    /// The names on the yard's ground: each group of panels and each GPU's turbines, with what one stands for.
    /// Where the power yard stands on screen, panel by panel and turbine by turbine, so labels keep off it.
    private func yardAreas() -> [(x0: Double, y0: Double, x1: Double, y1: Double)] {
        scene.plots.flatMap { plot in
            plot.panels.map { p -> (x0: Double, y0: Double, x1: Double, y1: Double) in
                (at(p.x, p.y + p.d).x, at(p.x, p.y).y - 6, at(p.x + p.w, p.y).x, at(p.x + p.w, p.y + p.d).y)
            } + plot.turbines.map { t -> (x0: Double, y0: Double, x1: Double, y1: Double) in
                let foot = at(t.x, t.y), top = at(t.x, t.y, 1.75), r = unit * 0.42
                return (top.x - r, top.y - r, top.x + r, foot.y)
            } + plot.houses.flatMap { house -> [(x0: Double, y0: Double, x1: Double, y1: Double)] in
                let b = house.glass ?? house.block
                var areas = [(at(b.x, b.y + b.d).x, at(b.x, b.y, b.h + house.roof).y - 20, at(b.x + b.w + 0.5, b.y).x, at(b.x + b.w, b.y + b.d).y)]
                // And off the house's name beside it.
                if let tag = plot.tags.first(where: { $0.text == house.title && $0.x - b.x - b.w >= 0 && $0.x - b.x - b.w <= 0.8
                                                      && $0.y - b.y >= -0.2 && $0.y - b.y <= 0.25 }) {
                    let spot = at(tag.x, tag.y)
                    areas.append((spot.x, spot.y - 2, spot.x + max(Self.tagWidth(tag.text, 6.2), Self.tagWidth(tag.second, 5.6)), spot.y + 28))
                }
                return areas
            }
        }
    }

    /// Ground writing under the power yard. Tags nearest the viewer go first; a tag that would run into one
    /// already written is left out (its panels and turbines still say it on hover), and so is a second line.
    private mutating func yardTags() {
        guard unit >= Self.yardWriting else { return }
        var taken: [(Double, Double, Double, Double)] = []
        func free(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Bool {
            !taken.contains { x < $0.0 + $0.2 + 4 && $0.0 < x + w + 4 && y < $0.1 + $0.3 && $0.1 < y + h }
        }
        let all = scene.plots.flatMap { plot in plot.tags.map { (plot, $0, at($0.x, $0.y)) } }
            .sorted { $0.2.y > $1.2.y }
        for (plot, tag, spot) in all {
            let first = Self.tagWidth(tag.text, 6.2)
            guard free(spot.x, spot.y, first, 13) else { continue }
            taken.append((spot.x, spot.y, first, 13))
            let colour = !plot.online ? RoomColor(RoomPalette.muted) : RoomColor(tag.tone == "pink" ? "#F7B5E6" : "#C9D3E6")
            inks.append(.text(at: RoomPoint(x: spot.x, y: spot.y + 11), words: tag.text, size: 10.5, face: "bold",
                              color: colour, align: "left"))
            let second = Self.tagWidth(tag.second, 5.6)
            if !tag.second.isEmpty, free(spot.x, spot.y + 13, second, 13) {
                taken.append((spot.x, spot.y + 13, second, 13))
                inks.append(.text(at: RoomPoint(x: spot.x, y: spot.y + 24), words: tag.second, size: 10, face: "plain",
                                  color: RoomColor(RoomPalette.muted), align: "left"))
            }
        }
    }

    /// A rough width for ground writing, the same sum on Mac and KDE so both leave out the same tags.
    static func tagWidth(_ words: String, _ perLetter: Double) -> Double { Double(words.count) * perLetter }

    private mutating func draw(tree: CampusScene.Spot, dim: Bool) {
        let base = at(tree.x, tree.y), s = unit
        inks.append(.oval(center: base, rx: s * 0.26, ry: s * 0.1, fill: .black(0.25), stroke: nil, width: 0))
        poly([RoomPoint(x: base.x, y: base.y - s * 0.95), RoomPoint(x: base.x + s * 0.3, y: base.y - s * 0.12),
              RoomPoint(x: base.x - s * 0.3, y: base.y - s * 0.12)], RoomColor(dim ? "#152B29" : "#16382F"))
        poly([RoomPoint(x: base.x, y: base.y - s * 0.95), RoomPoint(x: base.x + s * 0.3, y: base.y - s * 0.12),
              RoomPoint(x: base.x, y: base.y - s * 0.02)], RoomColor(dim ? "#1A3A35" : "#1F5244"))
    }

    private mutating func draw(lamp: CampusScene.Spot, lit: Bool) {
        let foot = at(lamp.x, lamp.y), head = at(lamp.x, lamp.y, 0.75)
        line([foot, head], RoomColor("#3A4868"), width: 1.5)
        guard lit else { return }
        glow(head, unit * 0.7, RoomPalette.blue, 0.16 + 0.03 * sin(clock * 0.8 + lamp.x))
        dot(head, 1.8, RoomColor("#CFE9FF"))
    }

    /// The machine itself: a tower whose bars are its load, with a fan on the roof that turns with the GPU load
    /// while a model is up, and heat rising off it while it is slowing down to cool.
    /// A machine with several graphics cards has a tower for each, its bars and fan following that card.
    private mutating func draw(tower: CampusScene.Tower, of plot: CampusScene.Plot) {
        let b = tower.block, off = !plot.online
        let accent = plot.hot ? RoomPalette.amber : RoomPalette.blue
        box(b.x, b.y, b.w, b.d, 0, b.h,
            top: RoomColor(off ? "#1D2740" : "#2A3757"), left: RoomColor(off ? "#182136" : "#222E4B"),
            right: RoomColor(off ? "#131B2D" : "#19233C"),
            stroke: off ? RoomColor(RoomPalette.grey, 0.35) : RoomColor(accent, 0.25))
        let bars = 8
        let lit = off || tower.load < 0 ? 0 : Int((tower.load * Double(bars)).rounded())
        for bar in 0..<bars {
            let v = 0.1 + Double(bar) * 0.1
            poly(wallLeft(b, 0.16, 0.84, v, v + 0.05),
                 bar < lit ? RoomColor(plot.hot ? RoomPalette.amber : RoomPalette.green, 0.92) : .white(0.05))
        }
        for vent in 0..<4 {
            poly(wallRight(b, 0.2, 0.8, 0.14 + Double(vent) * 0.2, 0.22 + Double(vent) * 0.2), .black(0.32))
        }
        let hub = at(b.x + b.w / 2, b.y + b.d / 2, b.h)
        let rx = b.w * unit * 0.6, ry = rx / 2
        inks.append(.oval(center: hub, rx: rx, ry: ry, fill: RoomColor("#0C1322"),
                          stroke: RoomColor(accent, off ? 0.12 : 0.6), width: 1.5))
        if !off {
            let turn = clock * tower.fan
            for blade in 0..<3 {
                let angle = turn + Double(blade) * 2.094
                line([hub, RoomPoint(x: hub.x + cos(angle) * rx * 0.86, y: hub.y + sin(angle) * ry * 0.86)],
                     RoomColor(RoomPalette.ink, 0.6), width: 2.2)
            }
        }
        if plot.hot {
            glow(hub, rx * 1.5, RoomPalette.amber, 0.22)
            for puff in 0..<7 {
                let rise = (clock * 0.3 + Double(puff) / 7).truncatingRemainder(dividingBy: 1)
                glow(RoomPoint(x: hub.x + sin(Double(puff) * 2.4 + clock * 0.7) * rx * 0.55, y: hub.y - rise * unit * 1.9),
                     3 + rise * 6, RoomPalette.amber, (1 - rise) * 0.42)
            }
        }
    }

    // MARK: Buildings

    private mutating func windows(_ b: CampusScene.Block, lit: Bool, _ hex: String, seed: Double) {
        for row in 0..<2 {
            for column in 0..<3 {
                let k = Double(row * 3 + column)
                let opacity = lit ? 0.22 + 0.12 * sin(clock * 0.45 + k * 1.7 + seed) : 0.04
                let u = 0.14 + Double(column) * 0.27, v = 0.2 + Double(row) * 0.36
                poly(wallLeft(b, u, u + 0.17, v, v + 0.2), RoomColor(hex, opacity))
                poly(wallRight(b, u, u + 0.17, v, v + 0.2), RoomColor(hex, opacity * 0.8))
            }
        }
    }

    /// One model's building, in the form its engine's reports allow.
    private mutating func draw(_ building: CampusScene.Building) {
        let b = building.block
        let tone = RoomPalette.color(building.tone)
        switch building.art {
        case "desks": desks(building)
        default:
            let dead = building.art == "dark"
            box(b.x, b.y, b.w, b.d, 0, b.h,
                top: RoomColor(dead ? "#1D2740" : "#27334F"), left: RoomColor(dead ? "#182136" : "#202B46"),
                right: RoomColor(dead ? "#131B2D" : "#182139"), stroke: dead ? nil : RoomColor(tone, 0.28))
            if dead {
                // Not running: an outline of where it stood, and nothing lit.
                let outline = building.state == "failed" ? RoomPalette.red : RoomPalette.grey
                poly(roof(b), nil, RoomColor(outline, 0.6), width: 1.2, dash: [4, 4])
                poly(wallLeft(b, 0, 1, 0, 1), nil, RoomColor(outline, 0.35), width: 1, dash: [4, 4])
                poly(wallRight(b, 0, 1, 0, 1), nil, RoomColor(outline, 0.35), width: 1, dash: [4, 4])
            }
            switch building.art {
            case "core": core(building)
            case "windows": loaded(building)
            case "gauge": loading(building)
            case "helper": helper(building)
            case "tools": workshop(building)
            default: break
            }
        }
        if building.id == opened || building.id == hovered {
            poly(roof(b), nil, RoomColor(RoomPalette.blue, 0.95), width: 2)
            line([at(b.x, b.y + b.d), at(b.x + b.w, b.y + b.d), at(b.x + b.w, b.y)], RoomColor(RoomPalette.blue, 0.6), width: 2)
        }
    }

    /// An engine that reports its requests: a platform with a workstation for each one it serves at once, lit
    /// while a request is on it.
    private mutating func desks(_ building: CampusScene.Building) {
        let b = building.block
        let edge = building.tone == "amber" || building.tone == "red" ? RoomPalette.color(building.tone) : RoomPalette.violet
        box(b.x, b.y, b.w, b.d, 0, b.h, top: RoomColor("#1B2540"), left: RoomColor("#25314E"),
            right: RoomColor("#1C2743"), stroke: RoomColor(edge, 0.3))
        poly(roof(b), RoomColor(RoomPalette.violet, building.busy > 0 ? 0.12 : 0.07))
        if building.entryFront {
            let u = (building.entry.x - b.x) / b.w
            poly(wallLeft(b, u - 0.07, u + 0.07, 0, 0.86),
                 RoomColor(building.queue > 0 ? RoomPalette.amber : RoomPalette.blue, 0.75))
        }
        let count = building.desks, columns = max(1, building.deskColumns)
        guard count > 0 else { return }
        let rows = (count + columns - 1) / columns
        let size = min(0.74, b.w / Double(columns) * 0.6, b.d / Double(rows) * 0.56)
        for desk in 0..<count {
            let column = desk % columns, row = desk / columns
            let x = b.x + b.w * (Double(column) + 0.5) / Double(columns)
            let y = b.y + b.d * (Double(row) + 0.5) / Double(rows) + 0.12
            let lit: Double = desk < building.busy ? 1 : 0
            box(x - size / 2, y - size / 2, size, size, b.h, 0.26,
                top: .mix("#2C3857", RoomPalette.violet, lit * 0.85), left: .mix("#252F4B", "#6B52C9", lit),
                right: .mix("#1D2641", "#5540A8", lit))
            box(x - size * 0.3, y - size * 0.46, size * 0.6, size * 0.12, b.h + 0.26, 0.4,
                top: .mix("#36435F", "#E4DCFF", lit), left: .mix("#2D3855", "#CFC2FF", lit),
                right: .mix("#242E48", "#9F8BF5", lit))
            guard lit > 0 else { continue }
            let light = at(x, y, b.h + 0.45)
            glow(light, unit * 0.95, RoomPalette.violet, 0.3)
            for spark in 0..<3 {
                let rise = (clock * 0.55 + Double(spark) / 3 + Double(desk) * 0.19).truncatingRemainder(dividingBy: 1)
                dot(RoomPoint(x: light.x + Double(spark - 1) * unit * 0.12, y: light.y - unit * 0.25 - rise * unit * 0.55),
                    1.5, RoomColor("#D9CEFF", (1 - rise) * 0.8))
            }
        }
    }

    /// An engine that reports its speed but not its requests: a lit core, brighter while it writes.
    private mutating func core(_ building: CampusScene.Building) {
        let b = building.block
        let writing = building.stream > 0.05
        let pulse = writing ? 0.5 + 0.22 * sin(clock * 1.3) : 0.16
        poly(wallLeft(b, 0.4, 0.6, 0.08, 0.92), RoomColor(RoomPalette.violet, pulse))
        poly(wallRight(b, 0.36, 0.64, 0.08, 0.92), RoomColor(RoomPalette.violet, pulse * 0.8))
        for u in [0.1, 0.72] {
            poly(wallLeft(b, u, u + 0.18, 0.5, 0.75), RoomColor(RoomPalette.blue, 0.25))
            poly(wallLeft(b, u, u + 0.18, 0.15, 0.4), RoomColor(RoomPalette.blue, 0.18))
        }
        let center = at(b.x + b.w / 2, b.y + b.d / 2, b.h)
        let rx = unit * 0.9
        inks.append(.oval(center: center, rx: rx, ry: rx / 2,
                          fill: RoomColor(RoomPalette.violet, writing ? 0.35 + 0.15 * sin(clock * 1.3) : 0.12),
                          stroke: RoomColor("#D9CEFF", writing ? 0.8 : 0.3), width: 1.5))
        guard writing else { return }
        glow(center, unit * 2, RoomPalette.violet, 0.26)
        for spark in 0..<6 {
            let rise = (clock * 0.4 + Double(spark) / 6).truncatingRemainder(dividingBy: 1)
            dot(RoomPoint(x: center.x + sin(Double(spark) * 1.9 + clock) * rx * 0.5, y: center.y - rise * unit * 1.3),
                1.6, RoomColor("#D9CEFF", (1 - rise) * 0.75))
        }
    }

    /// An engine that says a model is loaded and nothing about the work on it: lit windows and a slow beacon.
    private mutating func loaded(_ building: CampusScene.Building) {
        let b = building.block
        windows(b, lit: true, RoomPalette.blue, seed: 1)
        let foot = at(b.x + b.w / 2, b.y + b.d / 2, b.h), tip = at(b.x + b.w / 2, b.y + b.d / 2, b.h + 0.6)
        line([foot, tip], RoomColor("#44547A"), width: 1.5)
        let blink = 0.35 + 0.3 * sin(clock * 0.9)
        glow(tip, unit * 0.6, RoomPalette.muted, blink * 0.5)
        dot(tip, 2.4, RoomColor(RoomPalette.muted, 0.5 + blink * 0.5))
    }

    /// A prefill helper: lime windows, lit while it reads a prompt, and a dish on the roof facing the way its
    /// work goes.
    private mutating func helper(_ building: CampusScene.Building) {
        let b = building.block
        let reading = building.state == "working"
        windows(b, lit: reading, RoomPalette.lime, seed: 3)
        if building.entryFront {
            let u = (building.entry.x - b.x) / b.w
            poly(wallLeft(b, u - 0.08, u + 0.08, 0, 0.7), RoomColor(RoomPalette.lime, reading ? 0.7 : 0.25))
        }
        let foot = at(b.x + b.w * 0.5, b.y + b.d * 0.5, b.h), mast = at(b.x + b.w * 0.5, b.y + b.d * 0.5, b.h + 0.45)
        line([foot, mast], RoomColor("#44547A"), width: 1.5)
        let rx = unit * 0.36
        inks.append(.oval(center: mast, rx: rx, ry: rx * 0.55, fill: RoomColor(RoomPalette.lime, reading ? 0.55 : 0.18),
                          stroke: RoomColor(RoomPalette.lime, reading ? 0.95 : 0.4), width: 1.2))
        guard reading else { return }
        glow(mast, unit * 1.1, RoomPalette.lime, 0.28 + 0.1 * sin(clock * 2.2))
    }

    /// A workshop of MCP servers: teal windows, lit while an agent waits on a call, and a cog on the roof that
    /// turns while one runs.
    private mutating func workshop(_ building: CampusScene.Building) {
        let b = building.block
        let busy = building.state == "working"
        windows(b, lit: busy, RoomPalette.teal, seed: 5)
        if building.entryFront {
            let u = (building.entry.x - b.x) / b.w
            poly(wallLeft(b, u - 0.08, u + 0.08, 0, 0.7), RoomColor(RoomPalette.teal, busy ? 0.7 : 0.25))
        }
        let cx = b.x + b.w * 0.5, cy = b.y + b.d * 0.5, z = b.h + 0.03
        let turn = busy ? clock * 0.9 : 0.3
        let ink = RoomColor(RoomPalette.teal, busy ? 0.95 : 0.45)
        var rim: [RoomPoint] = []
        for step in 0..<16 {
            let angle = turn + Double(step) * .pi / 8
            rim.append(at(cx + cos(angle) * 0.42, cy + sin(angle) * 0.42, z))
        }
        poly(rim, RoomColor(RoomPalette.teal, busy ? 0.3 : 0.1), ink, width: 1.2)
        for tooth in 0..<8 {
            let angle = turn + Double(tooth) * .pi / 4
            line([at(cx + cos(angle) * 0.42, cy + sin(angle) * 0.42, z), at(cx + cos(angle) * 0.6, cy + sin(angle) * 0.6, z)], ink, width: 2.2)
        }
        dot(at(cx, cy, z), 2.2, ink)
        guard busy else { return }
        glow(at(cx, cy, z), unit * 1.1, RoomPalette.teal, 0.26 + 0.1 * sin(clock * 2.2))
    }

    // MARK: Coding agents

    /// A coding agent's house: walls, a pointed roof (a ribbed container in Docker), a window per session lit in
    /// what it does, an annex per subagent at work, and the agent's mark on a sign above the roof.
    private mutating func draw(house: CampusScene.House) {
        let b = house.block
        let edge = RoomColor.white(0.10)
        if house.shape == "container" {
            box(b.x, b.y, b.w, b.d, 0, b.h, top: RoomColor("#2F4468"), left: RoomColor("#25385A"), right: RoomColor("#1C2B47"),
                stroke: RoomColor("#78AAE6", 0.25))
            for rib in 1..<9 {
                let u = Double(rib) / 9
                line([at(b.x + u * b.w, b.y + b.d, 0.05), at(b.x + u * b.w, b.y + b.d, b.h - 0.05)], RoomColor("#82AAE6", 0.22), width: 1)
            }
            for rib in 1..<4 {
                let u = Double(rib) / 4
                line([at(b.x + b.w, b.y + b.d - u * b.d, 0.05), at(b.x + b.w, b.y + b.d - u * b.d, b.h - 0.05)], RoomColor("#82AAE6", 0.18), width: 1)
            }
            let count = house.windows.count
            for (index, window) in house.windows.enumerated() {
                let u = (Double(index) + 0.5) / Double(count)
                let spot = at(b.x + b.w * (0.12 + 0.76 * u), b.y + b.d, b.h * 0.5)
                let colour = RoomPalette.color(window.tone)
                inks.append(.oval(center: spot, rx: unit * 0.14, ry: unit * 0.14,
                                  fill: RoomColor(colour, window.lit ? 0.75 + 0.2 * sin(clock * 2.4 + Double(index)) : 0.3), stroke: nil, width: 0))
                if window.lit { glow(spot, unit * 0.7, colour, 0.3) }
            }
        } else {
            let h = b.h, r = house.roof
            poly([at(b.x, b.y + b.d), at(b.x + b.w, b.y + b.d), at(b.x + b.w, b.y + b.d, h), at(b.x, b.y + b.d, h)], RoomColor("#232D47"), edge)
            poly([at(b.x + b.w, b.y), at(b.x + b.w, b.y + b.d), at(b.x + b.w, b.y + b.d, h), at(b.x + b.w, b.y, h)], RoomColor("#1A2238"), edge)
            // The roof's ridge runs left to right: the one shape no engine's building has.
            poly([at(b.x, b.y, h), at(b.x + b.w, b.y, h), at(b.x + b.w, b.y + b.d / 2, h + r), at(b.x, b.y + b.d / 2, h + r)], RoomColor("#3A4566"), edge)
            poly([at(b.x + b.w, b.y, h), at(b.x + b.w, b.y + b.d, h), at(b.x + b.w, b.y + b.d / 2, h + r)], RoomColor("#222B44"), edge)
            poly([at(b.x, b.y + b.d / 2, h + r), at(b.x + b.w, b.y + b.d / 2, h + r), at(b.x + b.w, b.y + b.d, h), at(b.x, b.y + b.d, h)],
                 RoomColor("#46527A"), edge)
            let count = Double(house.windows.count)
            for (index, window) in house.windows.enumerated() {
                let u0 = 0.1 + Double(index) * (0.8 / count) + 0.04, u1 = 0.1 + Double(index + 1) * (0.8 / count) - 0.04
                let colour = RoomPalette.color(window.tone)
                poly(wallLeft(b, u0, u1, 0.22, 0.78), RoomColor(colour, window.lit ? 0.75 + 0.2 * sin(clock * 2.4 + Double(index)) : 0.35))
                if window.lit { glow(at(b.x + (u0 + u1) / 2 * b.w, b.y + b.d, 0.5 * h), unit * 0.7, colour, 0.28) }
            }
        }
        for (index, annex) in house.annexes.enumerated() {
            let a = CampusScene.House.annex(index, of: b), colour = RoomPalette.color(annex.tone)
            box(a.x, a.y, a.w, a.d, 0, a.h, top: RoomColor("#3A4566"), left: RoomColor("#232D47"), right: RoomColor("#1A2238"), stroke: edge)
            poly(wallLeft(a, 0.24, 0.76, 0.28, 0.76), RoomColor(colour, annex.lit ? 0.85 : 0.35))
            if annex.lit { glow(at(a.x + a.w / 2, a.y + a.d, 0.22), unit * 0.5, colour, 0.25) }
        }
        let top = house.top()
        let ridge = at(top.spot.x, top.spot.y, top.z)
        sign(RoomPoint(x: ridge.x, y: ridge.y - (house.shape == "container" ? 12 : 10)), house.mark)
        if house.id == hovered {
            line([at(b.x, b.y + b.d), at(b.x + b.w, b.y + b.d), at(b.x + b.w, b.y)], RoomColor(RoomPalette.blue, 0.8), width: 2)
        }
    }

    /// The agent's mark on a light plate: its identity, never a state colour.
    private mutating func sign(_ middle: RoomPoint, _ mark: String) {
        let w = max(22, Double(mark.count) * 7.4 + 11), h = 17.0
        let x0 = (middle.x - w / 2).rounded(), y0 = (middle.y - h / 2).rounded()
        poly([RoomPoint(x: x0, y: y0), RoomPoint(x: x0 + w, y: y0), RoomPoint(x: x0 + w, y: y0 + h), RoomPoint(x: x0, y: y0 + h)],
             RoomColor(RoomPalette.ink, 0.94))
        inks.append(.text(at: RoomPoint(x: middle.x, y: y0 + 12.5), words: mark, size: 11, face: "bold",
                          color: RoomColor(RoomPalette.background), align: "center"))
    }

    /// A VM's glass case: its floor, drawn before the house in it, then its walls and lid, after.
    private mutating func glassFloor(_ g: CampusScene.Block) {
        poly([at(g.x, g.y), at(g.x + g.w, g.y), at(g.x + g.w, g.y + g.d), at(g.x, g.y + g.d)], RoomColor(RoomPalette.blue, 0.06),
             RoomColor(RoomPalette.blue, 0.35), width: 1, dash: [4, 3])
        line([at(g.x, g.y), at(g.x, g.y, g.h)], RoomColor("#96C8FF", 0.25), width: 1)
    }

    private mutating func glassFront(_ g: CampusScene.Block) {
        let ink = RoomColor("#96C8FF", 0.45)
        poly([at(g.x, g.y + g.d), at(g.x + g.w, g.y + g.d), at(g.x + g.w, g.y + g.d, g.h), at(g.x, g.y + g.d, g.h)], RoomColor("#78B4FF", 0.07), ink)
        poly([at(g.x + g.w, g.y), at(g.x + g.w, g.y + g.d), at(g.x + g.w, g.y + g.d, g.h), at(g.x + g.w, g.y, g.h)], RoomColor("#78B4FF", 0.05), ink)
        poly([at(g.x, g.y, g.h), at(g.x + g.w, g.y, g.h), at(g.x + g.w, g.y + g.d, g.h), at(g.x, g.y + g.d, g.h)], RoomColor("#78B4FF", 0.05), ink)
        line([at(g.x + 0.15 * g.w, g.y + g.d, g.h * 0.85), at(g.x + 0.4 * g.w, g.y + g.d, g.h * 0.85)], .white(0.25), width: 1.5)
    }

    /// The points of a beam: a curve from the house's roof up over the campus and down onto the building's,
    /// higher the farther it goes.
    static func beamPoints(from a: RoomPoint, to b: RoomPoint, tile: Double) -> [RoomPoint] {
        let rise = max(40, tile * 2.4) + abs(b.x - a.x) * 0.12
        let control = RoomPoint(x: (a.x + b.x) / 2, y: min(a.y, b.y) - rise)
        return (0...24).map { step in
            let t = Double(step) / 24, u = 1 - t
            return RoomPoint(x: u * u * a.x + 2 * u * t * control.x + t * t * b.x, y: u * u * a.y + 2 * u * t * control.y + t * t * b.y)
        }
    }

    /// A beam from an agent's house to the building a session waits on, its dashes running toward it.
    private mutating func draw(_ beam: CampusScene.Beam) {
        let from = at(beam.from.x, beam.from.y, beam.fromZ), to = at(beam.to.x, beam.to.y, beam.toZ)
        let points = Self.beamPoints(from: from, to: to, tile: unit), colour = RoomPalette.color(beam.tone)
        line(points, RoomColor(colour, 0.16), width: 6)
        line(points, RoomColor(colour, 0.9), width: 1.8, dash: [5, 8], phase: -clock * 22)
        glow(to, unit * 0.8, colour, 0.4)
        dot(to, 2.6, RoomColor(colour))
    }

    /// A model being loaded: a gauge that fills, with no figure, because engines don't report how far along.
    private mutating func loading(_ building: CampusScene.Building) {
        let b = building.block
        let level = 0.15 + 0.8 * (clock * 0.07).truncatingRemainder(dividingBy: 1)
        poly(wallLeft(b, 0.4, 0.6, 0.08, 0.92), .white(0.05))
        poly(wallRight(b, 0.36, 0.64, 0.08, 0.92), .white(0.04))
        poly(wallLeft(b, 0.4, 0.6, 0.08, 0.08 + 0.84 * level), RoomColor(RoomPalette.blue, 0.75))
        poly(wallRight(b, 0.36, 0.64, 0.08, 0.08 + 0.84 * level), RoomColor(RoomPalette.blue, 0.6))
        glow(at(b.x + b.w * 0.5, b.y + b.d, b.h * level), unit * 1.3, RoomPalette.blue, 0.25)
        windows(b, lit: false, RoomPalette.blue, seed: 2)
    }

    // MARK: Queues and streams

    /// Prompts coming in: pink dots from off the machine's far end, along the waiting parcels' side of the road,
    /// up to the door, as many and as fast as the prompt tokens the engine reads a second.
    private mutating func incoming(_ building: CampusScene.Building) {
        let path = building.inPath, whole = Self.length(path)
        guard building.inflowDots > 0, path.count > 1, whole > 0 else { return }
        line(path.map { at($0.x, $0.y, 0.02) }, RoomColor(RoomPalette.pink, 0.13), width: unit * 0.09)
        for index in 0..<building.inflowDots {
            let travelled = (clock * building.inflowSpeed + Double(index) * whole / Double(building.inflowDots))
                .truncatingRemainder(dividingBy: whole)
            let spot = Self.along(path, travelled)
            let point = at(spot.x, spot.y, 0.12 + 0.05 * sin(clock * 3 + Double(index) + 1.5))
            let fade = min(1, travelled * 2.5, (whole - travelled) * 1.2)
            glow(point, unit * 0.24, RoomPalette.pink, 0.55 * fade)
            dot(point, 1.6, RoomColor("#FFE0F5", fade))
        }
    }

    /// Whether a point is on a machine's ground rather than between machines, where the links run lower.
    private func onGround(_ spot: CampusScene.Spot) -> Bool {
        scene.plots.contains { spot.x >= $0.x - 0.01 && spot.x <= $0.x + $0.width + 0.01 && spot.y >= $0.y - 0.01 && spot.y <= $0.y + $0.depth + 0.01 }
    }

    /// A prefill helper at work: lime tiles along the roads from the helper to the model's door, as many and as
    /// fast as the prompt tokens being read a second. An agent's calls to an MCP server travel the same way, teal.
    private mutating func draw(_ courier: CampusScene.Courier) {
        let path = courier.path, whole = Self.length(path)
        guard path.count > 1, whole > 0, courier.dots > 0 else { return }
        let tint = RoomPalette.color(courier.tone)
        for (from, to) in zip(path, path.dropFirst()) {
            let middle = CampusScene.Spot(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
            let z = onGround(middle) ? 0.02 : -0.38
            line([at(from.x, from.y, z), at(to.x, to.y, z)], RoomColor(tint, 0.12), width: unit * 0.1)
        }
        // The Wire view's parcels stand still, spread along the way, each as big as its call's answer.
        if let sizes = courier.sizes, !sizes.isEmpty {
            for (index, share) in sizes.enumerated() {
                let spot = Self.along(path, whole * (0.2 + 0.6 * (Double(index) + 0.5) / Double(sizes.count)))
                let size = 0.16 + 0.5 * share
                parcel(spot.x, spot.y, onGround(spot) ? 0.05 : -0.35, tint, size: size)
            }
            return
        }
        for index in 0..<courier.dots {
            let travelled = (clock * courier.speed + Double(index) * whole / Double(courier.dots))
                .truncatingRemainder(dividingBy: whole)
            let spot = Self.along(path, travelled), size = 0.13
            let z = onGround(spot) ? 0.07 : -0.33
            let fade = min(1, travelled * 2.5, (whole - travelled) * 1.2)
            glow(at(spot.x, spot.y, z), unit * 0.3, tint, 0.4 * fade)
            poly([at(spot.x - size, spot.y - size, z), at(spot.x + size, spot.y - size, z),
                  at(spot.x + size, spot.y + size, z), at(spot.x - size, spot.y + size, z)],
                 RoomColor(tint, fade), RoomColor(RoomPalette.background, 0.7 * fade), width: 0.6)
        }
    }

    /// What moves on the road: the tokens a building writes, a parcel for each request it has just finished,
    /// and the parcels waiting at its door.
    private mutating func flow(_ building: CampusScene.Building) {
        guard building.art != "dark", building.path.count > 1 else { return }
        let path = building.path, whole = Self.length(path)
        line(path.map { at($0.x, $0.y, 0.02) }, RoomColor(RoomPalette.blue, building.stream > 0.05 ? 0.16 : 0.05),
             width: unit * 0.12)
        if building.streamDots > 0, whole > 0 {
            for index in 0..<building.streamDots {
                let travelled = (clock * building.streamSpeed + Double(index) * whole / Double(building.streamDots))
                    .truncatingRemainder(dividingBy: whole)
                let spot = Self.along(path, travelled)
                let point = at(spot.x, spot.y, 0.12 + 0.05 * sin(clock * 3 + Double(index)))
                let fade = min(1, travelled * 2.5, (whole - travelled) * 1.2)
                glow(point, unit * 0.26, RoomPalette.blue, 0.5 * fade)
                dot(point, 1.7, RoomColor("#D6EEFF", fade))
            }
        }
        incoming(building)
        for left in leaving[building.id] ?? [] where clock >= left && (clock - left) * Self.parcelSpeed < whole {
            let spot = Self.along(path, (clock - left) * Self.parcelSpeed)
            parcel(spot.x, spot.y, 0.05, RoomPalette.green, size: 0.24)
        }
        guard building.queue > 0 else { return }
        let shown = min(building.queue, CampusScene.mostParcels)
        for place in stride(from: shown - 1, through: 0, by: -1) {
            parcel(building.entry.x - 0.6 - 0.46 * Double(place), building.lane,
                   0.03 + 0.03 * sin(clock * 2 + Double(place)), RoomPalette.amber)
        }
        if building.queue > shown {
            let point = at(building.entry.x - 0.75 - 0.46 * Double(shown), building.lane, 0.5)
            inks.append(.text(at: point, words: "+\(building.queue - shown)", size: 11, face: "bold",
                              color: RoomColor(RoomPalette.amber), align: "center"))
        }
    }

    // MARK: Labels

    /// Every label after everything that stands, so a name is never hidden behind a roof.
    private mutating func labels() {
        let stage = view.width > 0 ? view.width : 2 * view.originX + (scene.reach.left + scene.reach.right) * unit
        let floor = view.height > 0 ? view.height : Double.infinity
        var plates: [(x0: Double, y0: Double, x1: Double, y1: Double)] = []
        // A building's label hangs on a leader from its own building: a straight line up from a dot in the middle
        // of its roof (or down from its bottom edge, when the label goes below) to the plate. The plate starts
        // right over the line, so its state dot sits on it, and runs to the right. It never covers a tower,
        // another label or another leader, nor does its leader cross another label, and it stays on the stage and
        // off what stands over it (`clear`): where its own place is taken it slides left along the line or moves
        // further from the building, whichever is the smaller move, and where there is no such place on its own
        // side it steps aside to the other side of its building. The buildings furthest right are labelled first,
        // since a plate runs to the right. A building zoomed out of view has no label.
        let towers = scene.plots.flatMap(\.fanTowers).map { tower -> (x0: Double, y0: Double, x1: Double, y1: Double) in
            let t = tower.block
            return (at(t.x, t.y + t.d).x, at(t.x, t.y, t.h).y - 6, at(t.x + t.w, t.y).x, at(t.x + t.w, t.y + t.d).y)
        } + yardAreas()
        func foot(_ building: CampusScene.Building, below: Bool) -> RoomPoint {
            let b = building.block
            let middle = at(b.x + b.w / 2, b.y + b.d / 2, b.h)
            guard below else { return middle }
            // Straight under the middle, on the building's bottom edge facing us.
            let corner = at(b.x + b.w, b.y + b.d), end = middle.x <= corner.x ? at(b.x, b.y + b.d) : at(b.x + b.w, b.y)
            let share = abs(end.x - corner.x) < 0.01 ? 0 : (middle.x - corner.x) / (end.x - corner.x)
            return RoomPoint(x: middle.x, y: corner.y + (end.y - corner.y) * share)
        }
        let order = scene.buildings.indices.sorted {
            let a = foot(scene.buildings[$0], below: scene.buildings[$0].labelBelow).x
            let b = foot(scene.buildings[$1], below: scene.buildings[$1].labelBelow).x
            return a != b ? a > b : $0 < $1
        }
        typealias Area = (x0: Double, y0: Double, x1: Double, y1: Double)
        func overlap(_ a: Area, _ o: Area) -> Bool { a.x0 < o.x1 + 4 && a.x1 > o.x0 - 4 && a.y0 < o.y1 + 3 && a.y1 > o.y0 - 3 }
        func count(_ list: [Area], _ area: Area) -> Int { list.reduce(0) { overlap(area, $1) ? $0 + 1 : $0 } }
        // A machine's name: where it stands for each edge of its plot, and the rectangle it covers. Worked out before
        // the labels, so a label keeps off where a name will be.
        typealias Name = (x: Double, y: Double, align: String, lines: [String], wide: Double)
        func width(_ lines: [String]) -> Double { lines.map { Double($0.count) * 5.6 }.max() ?? 0 }
        // A machine zoomed out of view has no name on the stage.
        func nameShown(_ plot: CampusScene.Plot) -> Bool {
            let left = at(plot.x, plot.y + plot.depth), top = at(plot.x, plot.y)
            let front = at(plot.x + plot.width, plot.y + plot.depth), right = at(plot.x + plot.width, plot.y)
            return right.x > 0 && left.x < stage && front.y > 0 && top.y < floor
        }
        func nameSpot(_ plot: CampusScene.Plot, _ label: String) -> Name {
            let left = at(plot.x, plot.y + plot.depth), top = at(plot.x, plot.y)
            let front = at(plot.x + plot.width, plot.y + plot.depth), right = at(plot.x + plot.width, plot.y)
            let title = Double(plot.title.count) * 9.6
            var lines = [plot.sub]
            switch label {
            case "right":
                let x = (right.x + front.x) / 2 - unit * 1.1, room = stage - 10 - x
                if width(lines) > room {
                    lines = plot.sub.components(separatedBy: " · ")
                    if width(lines) > room {
                        lines = lines.flatMap { line -> [String] in
                            let parts = line.components(separatedBy: ", ")
                            return parts.enumerated().map { $0.offset + 1 < parts.count ? $0.element + "," : $0.element }
                        }
                    }
                }
                let wide = max(title, width(lines))
                return (max(10, min(x, stage - 10 - wide)), (right.y + front.y) / 2 + unit * 1.25, "left", lines, wide)
            case "front":
                return ((left.x + front.x) / 2 - 10, (left.y + front.y) / 2 + 32, "right", lines, max(title, width(lines)))
            default:
                return (left.x, top.y + 8, "left", lines, max(title, width(lines)))
            }
        }
        func nameBox(_ name: Name) -> Area {
            let x = name.align == "right" ? name.x - name.wide : name.x
            return (x, name.y - 13, x + name.wide, name.y + 4 + 16 * Double(name.lines.count))
        }
        func chipBox(_ plot: CampusScene.Plot) -> Area {
            let top = at(plot.tower.x, plot.tower.y, plot.tower.h), half = (Double(plot.chip.count) * 6.2 + 30) / 2
            return (top.x - half, top.y - 34, top.x + half, top.y - 12)
        }
        // The machines' names where they would stand, and the chips over hot machines: labels keep off them.
        let grounds = scene.plots.filter(nameShown).map { nameBox(nameSpot($0, $0.label)) }
            + scene.plots.filter { !$0.chip.isEmpty }.map(chipBox)
        var leaders: [RoomInk] = [], pills: [(Int, RoomInk)] = [], lines: [Area] = []
        for index in order {
            let building = scene.buildings[index], b = building.block
            let tone = RoomColor(RoomPalette.color(building.tone))
            let width = Self.plateWidth(building.model, building.line)
            let home = foot(building, below: building.labelBelow)
            guard home.x > -40, home.x < stage + 40, home.y > -40, home.y < floor + 40 else { continue }
            // The nearest place that is clear: as little further from the building as it can, and with the plate
            // over its leader where it can; a plate slides left along its leader before it climbs. Failing that,
            // the place on the stage that covers least, weighed by what it covers.
            var best: (cost: Double, below: Bool, anchor: RoomPoint, left: Double, top: Double)?
            var least: (covered: Int, cost: Double, below: Bool, anchor: RoomPoint, left: Double, top: Double)?
            for below in [building.labelBelow, !building.labelBelow] {
                let anchor = foot(building, below: below)
                // Stepping aside to the other side of the building costs more than any move on its own side.
                let aside = below == building.labelBelow ? 0.0 : 1000
                let natural = below ? anchor.y + 12
                    : at(b.x, b.y, b.h).y - (building.art == "desks" ? 20 : 10) - Self.plateHeight
                for step in 0...30 {
                    if let best, best.cost <= aside + Double(step) * 8 { break }
                    let top = natural + (below ? 1 : -1) * Double(step) * 8
                    guard top >= 4, top + Self.plateHeight <= floor - 4 else { break }
                    let end = below ? top : top + Self.plateHeight
                    let leader: Area = (anchor.x - 1, min(anchor.y, end), anchor.x + 1, max(anchor.y, end))
                    for slide in stride(from: 0.0, through: max(0, width - 2 * Self.plateDot), by: 12) {
                        let cost = aside + Double(step) * 8 + slide * 0.6
                        if let best, best.cost <= cost { continue }
                        let left = anchor.x - Self.plateDot - slide
                        let plate: Area = (left, top, left + width, top + Self.plateHeight)
                        guard left >= 8, plate.x1 <= stage - 8 else { continue }
                        // How much is covered: another label or what stands over the stage is the worst, a leader
                        // passing behind a label (they are drawn first) the least.
                        var covered: Int = 10 * count(plates, plate)
                        covered += count(plates, leader) + 2 * count(lines, plate) + count(towers, plate)
                        covered += 10 * count(clear, plate) + 10 * count(grounds, plate) + 3 * count(grounds, leader)
                        if covered == 0 {
                            best = (cost, below, anchor, left, top)
                        } else if least.map({ covered < $0.covered || (covered == $0.covered && cost < $0.cost) }) ?? true {
                            least = (covered, cost, below, anchor, left, top)
                        }
                    }
                }
                if best != nil { break }
            }
            let below = best?.below ?? least?.below ?? building.labelBelow
            let anchor = best?.anchor ?? least?.anchor ?? home
            let natural = below ? anchor.y + 12 : at(b.x, b.y, b.h).y - 10 - Self.plateHeight
            let left = best?.left ?? least?.left ?? max(8, min(anchor.x - Self.plateDot, stage - 8 - width))
            let top = best?.top ?? least?.top ?? max(4, min(natural, floor - 4 - Self.plateHeight))
            let end = below ? top : top + Self.plateHeight
            plates.append((left, top, left + width, top + Self.plateHeight))
            lines.append((anchor.x - 1, min(anchor.y, end), anchor.x + 1, max(anchor.y, end)))
            leaders.append(.shape(points: [anchor, RoomPoint(x: anchor.x, y: end)], closed: false, fill: nil,
                                  stroke: RoomColor(RoomPalette.color(building.tone), 0.75), width: 1.3, dash: [], phase: 0))
            leaders.append(.oval(center: anchor, rx: 3, ry: 3, fill: tone, stroke: RoomColor("#0C111D", 0.9), width: 1.2))
            pills.append((index, .pill(left: left, y: below ? top : top + Self.plateHeight, title: building.model,
                                       line: building.line, tone: tone, below: below)))
        }
        // Every leader first, so a line that has to pass a label goes behind it; the plates in the scene's order.
        inks += leaders
        inks += pills.sorted { $0.0 < $1.0 }.map(\.1)
        plates += lines
        plates += clear
        // A machine's chip stands over its tower, and above a label that is already there.
        for plot in scene.plots where !plot.chip.isEmpty {
            let top = at(plot.tower.x, plot.tower.y, plot.tower.h)
            let half = (Double(plot.chip.count) * 6.2 + 30) / 2
            var y = top.y - 12
            for _ in 0..<3 {
                guard let hit = plates.first(where: { top.x - half < $0.x1 + 4 && top.x + half > $0.x0 - 4
                                                      && y - 22 < $0.y1 + 3 && y > $0.y0 - 3 }), hit.y0 - 4 - 22 >= 4 else { break }
                y = hit.y0 - 4
            }
            plates.append((top.x - half, y - 22, top.x + half, y))
            inks.append(.chip(at: RoomPoint(x: top.x, y: y), words: plot.chip))
        }
        // A machine's name stands by an edge of its plot: this machine's beside its upper left edge, another's
        // under its lower right or its lower left edge. Under the lower right edge a long line is broken where
        // it would run off the stage. Where the campus was arranged so that the name would land on a label, it
        // takes the other edge, or moves down until it is clear.
        for plot in scene.plots {
            let right = at(plot.x + plot.width, plot.y)
            guard nameShown(plot) else { continue }
            func spot(_ label: String) -> Name { nameSpot(plot, label) }
            func box(_ name: Name) -> Area { nameBox(name) }
            func hit(_ name: Name) -> (x0: Double, y0: Double, x1: Double, y1: Double)? {
                let area = box(name)
                return plates.first { area.x0 < $0.x1 + 4 && area.x1 > $0.x0 - 4 && area.y0 < $0.y1 + 3 && area.y1 > $0.y0 - 3 }
            }
            // Under the lower right edge there is often room nearer the stage's edge, above what is in the way.
            func raised(_ name: Name) -> Name? {
                guard name.align == "left", let found = hit(name) else { return nil }
                var moved = name
                moved.x = max(name.x, stage - 10 - name.wide)
                moved.y = found.y0 - 10 - 16 * Double(name.lines.count)
                return moved.y - 13 >= right.y && hit(moved) == nil ? moved : nil
            }
            var chosen = spot(plot.label)
            if plot.label != "left", hit(chosen) != nil {
                let other = spot(plot.label == "right" ? "front" : "right")
                if let moved = raised(chosen) {
                    chosen = moved
                } else if hit(other) == nil {
                    chosen = other
                } else if let moved = raised(other) {
                    chosen = moved
                } else {
                    // Down until it is clear, while it stays on the stage.
                    var lowered = chosen
                    for _ in 0..<6 {
                        guard let found = hit(lowered) else { break }
                        lowered.y = found.y1 + 17
                    }
                    if box(lowered).y1 <= floor - 4 { chosen = lowered }
                }
            }
            plates.append(box(chosen))
            inks.append(.text(at: RoomPoint(x: chosen.x, y: chosen.y), words: plot.title, size: 15, face: "title",
                              color: RoomColor(plot.online ? RoomPalette.ink : RoomPalette.muted), align: chosen.align))
            for (row, line) in chosen.lines.enumerated() {
                inks.append(.text(at: RoomPoint(x: chosen.x, y: chosen.y + 16 * Double(row + 1)), words: line, size: 11.5,
                                  face: "plain", color: RoomColor(RoomPalette.muted), align: chosen.align))
            }
        }
    }
}
