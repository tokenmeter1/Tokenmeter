import Foundation

/// The Machine Room's colours. State, never engine kind: violet is a request being answered, blue is data or a
/// model loading, green is healthy and quiet, amber wants attention, red is serious, grey is not running. Hex
/// strings, because the same scene is drawn by SwiftUI on the Mac and by a QML canvas on Linux.
enum RoomPalette {
    static let background = "#101522"
    static let surface = "#1A2334"
    static let violet = "#9675FF"
    static let blue = "#48B8FF"
    /// Prompts coming in along the road: the one colour the campus uses for nothing else.
    static let pink = "#F07FD2"
    /// A prefill helper on another machine and what it sends: lime, used for nothing else.
    static let lime = "#D4F24A"
    /// A workshop of MCP servers and the tool calls on their way to it: teal, used for nothing else.
    static let teal = "#22D3EE"
    static let green = "#42D6A4"
    static let amber = "#FFB45C"
    static let red = "#FF6378"
    static let grey = "#6C7A94"
    static let ink = "#E8EDF7"
    /// Second lines and quiet labels.
    static let muted = "#93A0BA"

    /// The colour a tone name stands for.
    static func color(_ tone: String) -> String {
        switch tone {
        case "violet": return violet
        case "blue": return blue
        case "pink": return pink
        case "lime": return lime
        case "teal": return teal
        case "green": return green
        case "amber": return amber
        case "red": return red
        case "ink": return ink
        case "muted": return muted
        case "surface": return surface
        default: return grey
        }
    }
}

/// Everything the Machine Room has to draw, with nothing left to either painter to decide: where each plot,
/// tower, road, tree and building stands (in tiles of the isometric grid), which parts of a building may be
/// shown, what each label says and where it goes. The Mac app reads it in process; the KDE app gets it as
/// JSON. Neither invents a part: a building whose engine reports no requests has no desks.
struct CampusScene: Encodable, Equatable {
    /// A point on the ground, in tiles.
    struct Spot: Encodable, Equatable {
        var x: Double
        var y: Double
    }

    /// A flat rectangle on the ground: a road, or the pad one server's models stand on.
    struct Slab: Encodable, Equatable {
        var x: Double
        var y: Double
        var w: Double
        var d: Double
    }

    /// A box standing on the ground: its near corner, its footprint and its height, in tiles.
    struct Block: Encodable, Equatable {
        var x: Double
        var y: Double
        var w: Double
        var d: Double
        var h: Double

        var middle: Spot { Spot(x: x + w / 2, y: y + d / 2) }
        /// Whether a point on the ground is inside the footprint, with room to spare around it.
        func holds(_ spot: Spot, pad: Double) -> Bool {
            spot.x > x - pad && spot.x < x + w + pad && spot.y > y - pad && spot.y < y + d + pad
        }
    }

    /// A figure on a plot's or a building's panel, with the dash where nothing reports it.
    struct Meter: Encodable, Equatable {
        var name: String
        /// "72%", "48 tok/s", or "—" when nothing reports it.
        var text: String
        /// 0 to 1 for a bar; nil draws the name and text only.
        var fill: Double?
        var tone: String
        /// False when the figure is missing: the painter greys it and the hover says why.
        var known: Bool
        /// Why it is missing, or where it came from: the hover's second line.
        var detail: String
    }

    /// One machine: the ground its engines stand on, and the tower that is the machine itself.
    struct Plot: Encodable, Equatable, Identifiable {
        var id: String
        var name: String
        /// The chip, when the machine says.
        var detail: String
        /// The plot's near corner and its size, in tiles.
        var x: Double
        var y: Double
        var width: Double
        var depth: Double
        var remote: Bool
        var online: Bool
        /// "healthy", "warning", "critical" or "dark".
        var state: String
        var tone: String
        var trouble: String
        /// Where the plot's name goes: "left" (beside its upper left edge), "right" (under its lower right
        /// edge) or "front" (under its lower left edge), whichever is clear of the plots around it.
        var label: String
        var meters: [Meter]
        /// The name as the campus writes it ("FORGE") and the line under it ("This machine · 61° · 412 W").
        var title = ""
        var sub = ""
        /// The machine itself: a tower with its load as bars on one wall and a fan on the roof.
        var tower = Block(x: 0, y: 0, w: 1.8, d: 1.8, h: 3.2)
        /// How hard the machine is working, 0 to 1, for the tower's bars and the fan; -1 when it doesn't say.
        var load = -1.0
        /// True while the machine is slowing itself down to cool off: the fan races and heat rises off the roof.
        var hot = false
        /// How fast the fan on the roof turns, in radians a second: its slowest on a machine with no model
        /// running, and on one with a model up, rising in a straight line with the GPU load to its fastest at 100%.
        var fan = 0.0
        /// Every fan tower on the plot, one per graphics card, each with its own card's load and fan; the first
        /// is `tower`. A machine that doesn't report its cards one by one has the one tower.
        var towers: [Tower] = []
        /// `towers`, or the one tower for a plot laid out without them.
        var fanTowers: [Tower] { towers.isEmpty ? [Tower(block: tower, load: load, fan: fan)] : towers }
        /// The chip above the tower: what is wrong with the machine, when something is.
        var chip = ""
        var roads: [Slab] = []
        /// The ground one server's models share, when it holds several.
        var pads: [Slab] = []
        var trees: [Spot] = []
        var lamps: [Spot] = []
        /// The power yard along the plot's front edge: a solar panel for each processor core (or each four on a
        /// big machine), the 3D V-Cache's battery blocks, a wind turbine for each few GPU cores, and their names.
        var panels: [Panel] = []
        var caches: [Cache] = []
        var turbines: [Turbine] = []
        var tags: [Tag] = []
        /// The coding agents that run on the machine: a house each, in the yard beside the power yard.
        var houses: [House] = []
    }

    /// A coding agent on the machine: a house with a pointed roof (a ribbed container when the agent runs in
    /// Docker, a house in a glass case when it runs in a VM), a window for each of its sessions lately, lit in
    /// what the session does, and a small annex for each subagent at work.
    struct House: Encodable, Equatable, Identifiable {
        /// One lit window or annex: a session, and what it waits on.
        struct Window: Encodable, Equatable {
            /// The state's colour: violet waiting on a model, teal in an MCP call, amber a call past its usual
            /// time, ink working on its own, grey waiting for the user, red its last task failed.
            var tone: String
            var lit: Bool
            /// The hover card's line for it.
            var text: String
            /// The building it waits on, which its beam goes to; "" for none.
            var target = ""
            /// The workshops of MCP calls that just ended, whose teal beams stay a moment.
            var lately: [String] = []
        }
        var id: String
        var plot: String
        var agent: String
        /// "Claude Code", and the two letters on its sign, "CC".
        var title: String
        var mark: String
        /// "house", "container" or "vm".
        var shape: String
        /// The body: the house's walls up to the eaves, or the container. The roof rises `roof` above it.
        var block: Block
        var roof: Double
        /// The glass case around a VM's house; nil for any other.
        var glass: Block?
        var windows: [Window]
        var annexes: [Window]
        /// The hover card: "Claude Code · Docker dev-box" and a line per session.
        var hover: String
        var sub: String

        func moved(_ x: Double, _ y: Double) -> House {
            var house = self
            house.block.x += x
            house.block.y += y
            house.glass?.x += x
            house.glass?.y += y
            return house
        }

        /// Where a beam leaves from: the roof's ridge, or the top of the annex.
        func top(annex: Int? = nil) -> (spot: Spot, z: Double) {
            if let annex {
                let a = Self.annex(annex, of: block)
                return (a.middle, a.h)
            }
            return (block.middle, block.h + roof)
        }

        /// The annex for a subagent: small boxes along the house's right wall, back to front.
        static func annex(_ index: Int, of block: Block) -> Block {
            Block(x: block.x + block.w + 0.08, y: block.y + 0.12 + Double(index) * 0.5, w: 0.42, d: 0.4, h: 0.42)
        }
    }

    /// A line from a coding agent's house, arcing over the campus to the building one of its sessions waits on:
    /// a model's (violet) or a workshop of MCP servers (teal, amber past the call's usual time). Nothing the
    /// agent does on its own has one.
    struct Beam: Encodable, Equatable {
        var house: String
        var target: String
        var from: Spot
        var fromZ: Double
        var to: Spot
        var toZ: Double
        var tone: String
    }

    /// A solar panel: one processor core, or on a machine with 64 or more a few of them as four cells, each
    /// cell glowing with its own cores' load.
    struct Panel: Encodable, Equatable {
        var x: Double
        var y: Double
        var w: Double
        var d: Double
        /// "P" (a big blue panel), "E" (a small green one), "V" (raised on the pink 3D V-Cache layer) or empty.
        var kind: String
        /// Each cell's load, 0 to 1: one cell for one core, four for a panel that stands for several.
        var cells: [Double]
        /// What the hover card says.
        var title: String
        var sub: String
    }

    /// The 3D V-Cache beside the cores on it: a pink battery block with the cache's size.
    struct Cache: Encodable, Equatable {
        var block: Block
        /// "96 MB".
        var label: String
    }

    /// A wind turbine: a few of one GPU's cores. A card's turbines turn together, with its one load, since no GPU
    /// reports each core's own.
    struct Turbine: Encodable, Equatable {
        var x: Double
        var y: Double
        /// 0 to 1, or -1 when the card doesn't say: the blades brighten with it.
        var load: Double
        /// Radians a second, as the card's fan tower turns.
        var spin: Double
        /// Where the blades start, so neighbours don't turn in step.
        var phase: Double
        var title: String
        var sub: String
    }

    /// A name on the ground in front of a group of panels or a GPU's turbines: "CCD 0 · 3D V-Cache".
    struct Tag: Encodable, Equatable {
        var x: Double
        var y: Double
        var text: String
        /// "1 panel = 4 cores", "1 turbine = 16 SMs", or empty.
        var second: String
        /// "pink" for the 3D V-Cache, else empty.
        var tone: String
    }

    /// A fan tower: one graphics card of a machine, its load on the wall and its fan turning with it.
    struct Tower: Encodable, Equatable {
        var block: Block
        /// 0 to 1, or -1 when the card doesn't say.
        var load: Double
        /// Radians a second.
        var fan: Double
        /// "NVIDIA GeForce RTX 4090", "AMD Radeon PRO W7900", or empty when the machine doesn't say.
        var name = ""
        /// "NVIDIA", "AMD", "Intel", or empty.
        var vendor = ""
    }

    /// One model on one engine: a building on its machine's plot.
    struct Building: Encodable, Equatable, Identifiable {
        var id: String
        var plot: String
        var engine: String
        /// The model it runs.
        var model: String
        /// "2 of 4 desks busy · 3 waiting · 48 tok/s", with only the parts the engine reports: the hover's line.
        var caption: String
        /// The label's second line: "llama.cpp · 2/4 busy · 3 waiting · 48 tok/s".
        var line: String
        /// The middle of its footprint, in tiles.
        var x: Double
        var y: Double
        var block: Block
        /// "working", "idle", "loading", "dark" or "failed".
        var state: String
        /// How much of the concept's four modes can be drawn: "full", "flow", "loaded", "loading" or "dark".
        var mode: String
        /// Which building it is: "desks" (a platform with a workstation per request), "core" (it reports speed
        /// but not requests), "windows" (it reports what it holds, not the work on it), "gauge" (a model
        /// loading) or "dark" (not running).
        var art: String
        var tone: String
        /// Workstations to draw and how many are lit. Zero when the engine doesn't report its requests.
        var desks: Int
        var busy: Int
        /// Desks in a row.
        var deskColumns: Int
        /// False when the engine never says how many it serves at once, so the desks are the requests seen.
        var limitKnown: Bool
        /// Requests waiting at the gate; -1 when the engine doesn't report a queue, so none is drawn.
        var queue: Int
        /// Tokens per second leaving the building; 0 draws no stream.
        var stream: Double
        /// How many dots the stream has, and how fast they move (tiles a second).
        var streamDots: Int
        var streamSpeed: Double
        /// Prompt tokens a second coming in while the building has work; 0 draws nothing coming in.
        var inflow: Double = 0
        /// How many pink dots come in, and how fast (tiles a second): the same scale as the stream going out.
        var inflowDots = 0
        var inflowSpeed = 0.0
        /// How lit the windows are, 0 to 1.
        var lit: Double
        /// True when the engine says a model is loaded but nothing about the work on it.
        var activityUnknown: Bool
        /// Whether the building's label goes below it (a building in front of the road) or above it.
        var labelBelow: Bool
        /// Where parcels go in, the line on the road they wait in, and the way the tokens leave.
        var entry: Spot
        /// True when the door is on a wall that faces the viewer, so it is drawn.
        var entryFront: Bool
        var lane: Double
        var path: [Spot]
        /// The way prompts come in: from off the machine's far end, along the side of the road the waiting
        /// parcels stand on, and up to the door.
        var inPath: [Spot] = []
        var trouble: String
        /// Short chips above the roof: "Loading", "Failed", "Wants a key".
        var badges: [String]
        /// The lines the hover card shows, after the name and caption.
        var meters: [Meter]
    }

    /// The connection between two machines: a dashed line between their plots, broken when one doesn't answer.
    struct Link: Encodable, Equatable {
        var points: [Spot]
        var ok: Bool
        /// The Wire view's colour for the dashes: "green" for a steady round trip, "amber" for a jittery one;
        /// nil draws them as always.
        var tone: String? = nil
    }

    /// A prefill helper at work: lime tiles along the roads from the machine reading the first layers of a
    /// prompt to the building of the model it reads them for. Drawn only while oMLX names the helper on a
    /// prompt being read, so a still road means no prompt is being read with it.
    struct Courier: Encodable, Equatable, Identifiable {
        /// The model's building.
        var id: String
        /// The helper's own building, or empty when the helper's machine isn't on the campus and the tiles come
        /// in from off the model's machine.
        var from: String
        var path: [Spot]
        var dots: Int
        /// Tiles a second.
        var speed: Double
        /// The hover card: "Prefill via gpu-box", "gpu-box → Mac Studio · Ethernet", then figure and words rows.
        var title: String
        var sub: String
        var rows: [[String]]
        var foot: String
        /// "lime" for a prefill helper's tiles, "teal" for an agent's calls to an MCP server.
        var tone = "lime"
        /// The Wire view's parcels: one box per call, its size from 0 to 1 (the bytes on a log scale), standing
        /// still along the path from its start; nil for tiles that move.
        var sizes: [Double]? = nil
        /// The drawer a click on the tiles opens, when it isn't the helper's or the model's.
        var opens = ""
    }

    /// One figure in the strip above the campus: "7 requests being answered".
    struct Total: Encodable, Equatable {
        /// The dot's colour; empty for no dot.
        var tone: String
        var figure: String
        var text: String
    }

    struct LegendItem: Encodable, Equatable {
        var tone: String
        var label: String
    }

    /// How far the campus reaches once it is drawn, in tiles: `left` and `right` are the least and greatest
    /// x − y of any plot's corner, `top` and `bottom` the least and greatest (x + y) / 2, with the height of
    /// whatever stands at the back taken off `top`.
    struct Reach: Encodable, Equatable {
        var left = Double.infinity
        var right = -Double.infinity
        var top = Double.infinity
        var bottom = -Double.infinity
    }

    var plots: [Plot] = []
    var buildings: [Building] = []
    var links: [Link] = []
    /// Prefill helpers reading prompts right now, each on its way to the model it helps.
    var couriers: [Courier] = []
    /// What each coding agent's sessions wait on now, from its house.
    var beams: [Beam] = []
    var totals: [Total] = []
    var legend: [LegendItem] = []
    /// What Gizmo says: the most serious finding and its fix, or that all is well.
    var mechanic = ""
    /// Gizmo's rounds: the roads it walks and what it says in front of each tower and building.
    var guide = CampusGuide()
    var note = Facility.about
    /// The campus's size in tiles, so a painter can fit it to the view.
    var tilesWide = 1.0
    var tilesDeep = 1.0
    var reach = Reach()
    /// Whether anything is moving: a painter with nothing to animate can stop its clock.
    var moving = false
    /// Whether work is in flight (a request written, queued, coming in or carried, a model loading). Without any,
    /// only the fans, flags and Gizmo move, and a painter left alone by the pointer draws them at a resting pace.
    var busy = false

    /// What is exact on the campus, under the stage.
    static let legendItems = [LegendItem(tone: "violet", label: "A lit workstation is one request being answered"),
                              LegendItem(tone: "amber", label: "A parcel on the road is one request waiting"),
                              LegendItem(tone: "blue", label: "The stream shows speed, not a token count"),
                              LegendItem(tone: "pink", label: "Pink coming in: prompts, faster while being read"),
                              LegendItem(tone: "green", label: "A tower is the machine: its bars are its load"),
                              LegendItem(tone: "lime", label: "Lime: a helper machine reading the first layers of a prompt"),
                              LegendItem(tone: "teal", label: "Teal: a workshop of MCP servers, and tool calls on their way to it"),
                              LegendItem(tone: "blue", label: "A solar panel is a processor core, lit with its load"),
                              LegendItem(tone: "ink", label: "A turbine is a few GPU cores, turning with the card's load"),
                              LegendItem(tone: "violet", label: "A house is a coding agent: a window per session, a beam to what it waits on"),
                              LegendItem(tone: "grey", label: "Dashed and dark: not running")]

    /// Desks drawn at most; a building with more says the real number in its caption.
    static let mostDesks = 12
    /// Parcels drawn at the gate at most; the rest are a "+3".
    static let mostParcels = 6
}

// MARK: - Laying the campus out

extension CampusScene {
    /// Where the road runs on a plot, how deep a row of buildings is, and the rest of a plot's plan, in tiles.
    /// The numbers are the concept rendering's, so a plot with one engine behind the road and two in front
    /// stands exactly as it does there.
    private enum Plan {
        static let road = 3.9
        static let roadDepth = 0.8
        /// From one road to the next, on a plot with more engines than two rows hold.
        static let pitch = 8.2
        static let gap = 0.9
        /// The ground between two plots, where the link between the machines runs.
        static let between = 2.5
        /// How far in from a plot's right edge the road up its side runs.
        static let spine = 1.6
        /// A machine that stands behind another stands at least this far to its right.
        static let aside = 3.3
        /// From one tree to the next in a grove.
        static let treeSpacing = 0.7
        /// The most ground a plot grows along its front edge to hold its trees.
        static let groveMost = 16.0
        /// From one fan tower to the next, on a machine with several graphics cards.
        static let towerStep = 2.3
    }

    /// The most fan towers one plot holds; a machine with more graphics cards shows its first eight.
    static let mostTowers = 8

    /// One tree stands for this much of a machine's memory, in GB.
    static let gbPerTree = 8.0
    /// The most trees one plot holds (1 TB of memory), so a very big machine doesn't swamp the campus.
    static let mostTrees = 128

    /// How many trees a machine's plot gets: one for every 8 GB of its memory, a part of 8 GB counting as a
    /// whole tree (12 GB is 2), up to `mostTrees`; nil when the machine doesn't say how much it has. A machine
    /// that reports a hair under its size (15.6 GB for 16) gets the trees of its size.
    static func trees(memoryGB: Double?) -> Int? {
        guard let memoryGB, memoryGB > 0 else { return nil }
        return min(mostTrees, max(1, Int(((memoryGB - 0.5) / gbPerTree).rounded(.up))))
    }

    /// A number from -1 to 1 that is always the same for the same grid place.
    private static func wobble(_ row: Int, _ column: Int, _ salt: Int) -> Double {
        let value = sin(Double(row) * 12.9898 + Double(column) * 78.233 + Double(salt) * 37.719) * 43758.5453
        return (value - value.rounded(.down)) * 2 - 1
    }

    /// The scene for a campus. The layout is worked out here, once, so both painters draw the same place and a
    /// building keeps its spot between polls.
    static func of(_ campus: CampusState, mechanic: String = "") -> CampusScene {
        var scene = CampusScene()
        scene.mechanic = mechanic
        scene.legend = legendItems

        // A prefill helper whose machine is on the campus stands there as a building of its own.
        let sites = helperSites(campus)
        // So do the MCP servers coding agents use on a machine: one workshop for all of them.
        let workshops = campus.tools ?? []
        var planned = campus.plots.enumerated().map { index, plot in
            plan(plot, campus.facilities(on: plot.id) + sites.filter { $0.plot == plot.id }.map { helperFacility($0, on: plot, now: campus.at) }
                    + workshops.filter { $0.plot == plot.id && !$0.servers.isEmpty }.map { toolFacility($0, on: plot, now: campus.at) },
                 agents: (campus.agents ?? []).filter { $0.plot == plot.id },
                 behind: index % 2 == 1,
                 leads: index == 0 || index + 1 < campus.plots.count, now: campus.at)
        }

        // This machine stands in front. The next stands behind it, where the road up its side leads; the one
        // after that beside it, along the road across; and so on, two deep.
        // Plots in front line their roads up, so the link between two of them runs straight.
        let frontRoad = planned.enumerated().filter { $0.offset % 2 == 0 }.map(\.element.road).max() ?? Plan.road
        var corners: [Spot] = []
        var frontEdge = 0.0
        var behindEdge = -Double.infinity
        for index in planned.indices {
            let plot = planned[index].plot
            if index % 2 == 0 {
                corners.append(Spot(x: frontEdge, y: frontRoad - planned[index].road))
                frontEdge += plot.width + Plan.between
            } else {
                let front = planned[index - 1].plot
                let spine = corners[index - 1].x + front.width - Plan.spine
                // Its road to the front lines up with the road up the side of the machine in front, unless that
                // would put it straight behind that machine's buildings, where their labels would land on it.
                let x = max(spine - planned[index].gate, corners[index - 1].x + Plan.aside, behindEdge + Plan.between)
                corners.append(Spot(x: x, y: corners[index - 1].y - plot.depth - Plan.between))
                behindEdge = x + plot.width
            }
        }
        let shiftX = -(corners.map(\.x).min() ?? 0), shiftY = -(corners.map(\.y).min() ?? 0)
        for index in planned.indices {
            planned[index].move(to: corners[index].x + shiftX, corners[index].y + shiftY)
            planned[index].plot.label = index == 0 ? "left" : index % 2 == 1 ? "right" : "front"
        }

        // Each machine after the first is linked to the one it stands behind or beside.
        for index in planned.indices.dropFirst() {
            let here = planned[index].plot
            if index % 2 == 1 {
                let other = planned[index - 1].plot
                let from = Spot(x: other.x + other.width - Plan.spine, y: other.y)
                let to = Spot(x: here.x + planned[index].gate, y: here.y + here.depth)
                let turn = (from.y + to.y) / 2
                let points = abs(from.x - to.x) < 0.01 ? [from, to]
                    : [from, Spot(x: from.x, y: turn), Spot(x: to.x, y: turn), to]
                scene.links.append(Link(points: points, ok: here.online && other.online))
            } else {
                let other = planned[index - 2].plot
                let y = other.y + planned[index - 2].road + Plan.roadDepth / 2
                scene.links.append(Link(points: [Spot(x: other.x + other.width, y: y), Spot(x: here.x, y: y)],
                                        ok: here.online && other.online))
            }
        }

        // How far the campus reaches on the screen, in tiles, so a painter can fit what is there rather than
        // the empty corners around it.
        for plot in planned.map(\.plot) {
            scene.tilesWide = max(scene.tilesWide, plot.x + plot.width)
            scene.tilesDeep = max(scene.tilesDeep, plot.y + plot.depth)
            for corner in [(plot.x, plot.y), (plot.x + plot.width, plot.y), (plot.x, plot.y + plot.depth),
                           (plot.x + plot.width, plot.y + plot.depth)] {
                scene.reach.left = min(scene.reach.left, corner.0 - corner.1)
                scene.reach.right = max(scene.reach.right, corner.0 - corner.1)
                scene.reach.top = min(scene.reach.top, (corner.0 + corner.1) / 2)
                scene.reach.bottom = max(scene.reach.bottom, (corner.0 + corner.1) / 2)
            }
        }
        // The roofs at the back of the campus reach higher than the ground they stand on.
        for block in planned.flatMap(\.plot.towers).map(\.block) + planned.flatMap(\.buildings).map(\.block) {
            scene.reach.top = min(scene.reach.top, (block.x + block.y) / 2 - block.h * CampusProjection.lift)
        }
        if planned.isEmpty { scene.reach = Reach(left: -1, right: 1, top: 0, bottom: 1) }

        scene.plots = planned.map(\.plot)
        scene.buildings = planned.flatMap(\.buildings)
        for index in scene.buildings.indices {
            guard let site = sites.first(where: { $0.id == scene.buildings[index].id }) else { continue }
            dress(&scene.buildings[index], as: site)
        }
        for index in scene.buildings.indices {
            guard let site = workshops.first(where: { toolID($0.plot) == scene.buildings[index].id }) else { continue }
            dress(&scene.buildings[index], as: site, on: campus.plots.first { $0.id == site.plot })
        }
        scene.couriers = couriers(sites, campus: campus, scene: scene) + toolCouriers(workshops, campus: campus, scene: scene)
        scene.beams = beams(scene)
        if !scene.plots.contains(where: { !$0.houses.isEmpty }) { scene.legend.removeAll { $0.label.hasPrefix("A house is a coding agent") } }
        if sites.isEmpty { scene.legend.removeAll { $0.tone == "lime" } }
        if !scene.buildings.contains(where: { $0.art == "tools" }) { scene.legend.removeAll { $0.tone == "teal" } }
        scene.totals = totals(campus)
        scene.busy = scene.buildings.contains { $0.state == "working" || $0.state == "loading" || $0.queue > 0 || $0.inflowDots > 0 }
            || !scene.couriers.isEmpty || !scene.beams.isEmpty
        scene.moving = scene.busy || scene.plots.contains { $0.online }
        scene.guide = CampusGuide.of(scene)
        return scene
    }

    /// One plot with everything on it, laid out from its own corner; `move` then puts it on the campus.
    private struct Planned {
        var plot: Plot
        var buildings: [Building]
        /// Where the road to the plot's front edge meets it, from the plot's corner.
        var gate: Double
        /// How far from the plot's back edge its first road runs.
        var road: Double

        mutating func move(to x: Double, _ y: Double) {
            func moved(_ spot: Spot) -> Spot { Spot(x: spot.x + x, y: spot.y + y) }
            func moved(_ slab: Slab) -> Slab { Slab(x: slab.x + x, y: slab.y + y, w: slab.w, d: slab.d) }
            plot.x = x
            plot.y = y
            plot.tower.x += x
            plot.tower.y += y
            for index in plot.towers.indices {
                plot.towers[index].block.x += x
                plot.towers[index].block.y += y
            }
            plot.roads = plot.roads.map(moved)
            plot.pads = plot.pads.map(moved)
            plot.trees = plot.trees.map(moved)
            plot.lamps = plot.lamps.map(moved)
            for index in plot.panels.indices {
                plot.panels[index].x += x
                plot.panels[index].y += y
            }
            for index in plot.caches.indices {
                plot.caches[index].block.x += x
                plot.caches[index].block.y += y
            }
            for index in plot.turbines.indices {
                plot.turbines[index].x += x
                plot.turbines[index].y += y
            }
            for index in plot.tags.indices {
                plot.tags[index].x += x
                plot.tags[index].y += y
            }
            plot.houses = plot.houses.map { $0.moved(x, y) }
            for index in buildings.indices {
                buildings[index].block.x += x
                buildings[index].block.y += y
                buildings[index].x += x
                buildings[index].y += y
                buildings[index].entry = moved(buildings[index].entry)
                buildings[index].lane += y
                buildings[index].path = buildings[index].path.map(moved)
                buildings[index].inPath = buildings[index].inPath.map(moved)
            }
        }
    }

    /// How many buildings stand in each row of a plot: the row behind the first road shares it with the
    /// tower, so it takes fewer.
    static func rows(_ count: Int) -> [Int] {
        guard count > 0 else { return [] }
        if count <= 5 {
            let back = max(1, count / 2)
            return count > back ? [back, count - back] : [back]
        }
        var rows = [2, 3]
        var left = count - 5
        while left > 0 {
            rows.append(min(3, left))
            left -= 3
        }
        return rows
    }

    /// The same, without parting one server's models where another split would keep them in one row, so they
    /// can share a pad.
    static func rows(groups: [String]) -> [Int] {
        let count = groups.count
        let counts = rows(count)
        guard counts.count == 2 else { return counts }
        func parts(_ back: Int) -> Bool { !groups[back].isEmpty && groups[back - 1] == groups[back] }
        let wanted = counts[0]
        for back in [wanted, wanted - 1, wanted + 1, wanted - 2, wanted + 2]
        where back >= 1 && back <= min(3, count - 1) && !parts(back) {
            return [back, count - back]
        }
        return counts
    }

    /// Lays one machine's plot out as the rendering does: the tower in a back corner, a road across, buildings
    /// on both sides of it with their doors on the road, and trees and lamps on the ground left over. The
    /// first machine, and any with another behind it, has a road up its side to its back edge; a machine that
    /// stands behind another has its tower on the other side and a road down to its front edge.
    private static func plan(_ state: PlotState, _ facilities: [FacilityState], agents: [AgentSite] = [], behind standsBehind: Bool = false,
                             leads: Bool = true, now: Date = Date()) -> Planned {
        let counts = rows(groups: facilities.map(\.group))
        let shapes = facilities.map { facility -> (art: String, desks: (drawn: Int, busy: Int, known: Bool), size: (w: Double, d: Double, h: Double)) in
            let kind = art(facility), desks = workstations(facility)
            return (kind, desks, size(kind, desks: desks.drawn))
        }
        // The road runs just in front of the deepest building behind it.
        let deepest = shapes.prefix(counts.first ?? 0).map(\.size.d).max() ?? 0
        let firstRoad = max(2.7, 0.6 + deepest + 0.4)
        var tower = Block(x: 0.4, y: 0.5, w: 1.8, d: 1.8, h: 3.2)
        // A fan tower per graphics card, side by side along the back of the plot.
        let cards = Array((state.gpus ?? []).prefix(Self.mostTowers))
        let extra = Double(max(0, cards.count - 1)) * Plan.towerStep
        var buildings: [Building] = []
        var rowEnds: [Double] = []
        var backEnd = tower.x + tower.w + extra
        var gate = 3.0
        var frontDepth = 0.0
        var next = 0
        for (row, count) in counts.enumerated() {
            let road = firstRoad + Double(row / 2) * Plan.pitch
            let back = row % 2 == 0
            var cursor = row == 0 ? (standsBehind ? 0.7 : 3.3 + extra) : (standsBehind ? 0.5 : 0.8)
            // The road to the plot's front edge runs past the first building of the last row in front, or past
            // the last of the models that share its server, so it doesn't cut their pad in two.
            var gateAfter = 0
            while gateAfter + 1 < count, !facilities[next].group.isEmpty,
                  facilities[next + gateAfter + 1].group == facilities[next].group { gateAfter += 1 }
            for place in 0..<count {
                let facility = facilities[next], shape = shapes[next]
                next += 1
                let size = shape.size
                let block = Block(x: cursor, y: back ? road - 0.4 - size.d : road + Plan.roadDepth + 0.6,
                                  w: size.w, d: size.d, h: size.h)
                let entry = Spot(x: block.x + block.w / 2, y: back ? block.y + block.d : block.y)
                let lane = road + (back ? 0.2 : 0.6)
                buildings.append(building(facility, art: shape.art, desks: shape.desks, block: block, behind: back,
                                          entry: entry, lane: lane, now: now))
                cursor += size.w + Plan.gap
                if !back, row == counts.count - 1 { frontDepth = max(frontDepth, size.d) }
                if !back, place == gateAfter, row == counts.count - 1 {
                    gate = block.x + block.w + 0.5 + Plan.roadDepth / 2
                    cursor += 1.1
                }
            }
            rowEnds.append(cursor - Plan.gap)
            if row == 0 {
                if standsBehind {
                    tower.x = cursor - Plan.gap + 1.0
                    backEnd = tower.x + tower.w + extra
                } else {
                    backEnd = cursor - Plan.gap
                }
            }
        }

        let frontRow = counts.count % 2 == 0 && !counts.isEmpty
        let spine = leads && !standsBehind
        let running = buildings.contains { $0.state == "working" || $0.state == "idle" }
        // The power yard's sections, side by side along the front edge, stepping over the road to the front.
        var sections = yard(state, running: running)
        // The coding agents' houses, after the power yard.
        if let houses = agentYard(agents, plot: state.id, online: state.online) {
            if !sections.isEmpty { sections[sections.count - 1].gap = max(sections[sections.count - 1].gap, 1.0) }
            sections.append(houses)
        }
        let roadBand = frontRow || standsBehind ? (gate - Plan.roadDepth / 2 - 0.35, gate + Plan.roadDepth / 2 + 0.35) : nil
        // The ground the buildings, towers and roads need; the yard is laid in rows to fit beside them.
        let bare = max(5.5, backEnd + (spine ? 2.3 : standsBehind ? 0.4 : 0.7), (rowEnds.max() ?? 0) + 0.6,
                       frontRow ? gate + 1.0 : 0)
        let lastRoad = firstRoad + Double(max(0, counts.count - 1) / 2) * Plan.pitch
        let ground = lastRoad + Plan.roadDepth + (frontRow ? 0.6 + frontDepth + 0.5 : 2.0)
        let laid = shelve(sections, bare: bare, band: roadBand, ground: ground)
        let placedSections = laid.placed
        let width = laid.width
        let yardDepth = laid.depth
        let depth = ground + yardDepth
        gate = min(gate, width - 1.0)
        for index in buildings.indices {
            buildings[index].path.append(Spot(x: width, y: buildings[index].lane))
        }

        var plot = Plot(id: state.id, name: state.remote ? state.name : "This machine · \(state.name)",
                        detail: state.chip ?? "", x: 0, y: 0, width: width, depth: depth,
                        remote: state.remote, online: state.online, state: self.state(of: state), tone: "grey",
                        trouble: state.trouble, label: "left", meters: meters(of: state))
        plot.tone = tone(forState: plot.state)
        plot.title = state.name.uppercased()
        plot.sub = sub(state, now: now)
        plot.tower = tower
        plot.load = state.online && state.gpuPercent.known ? min(1, max(0, (state.gpuPercent.value ?? 0) / 100)) : -1
        plot.hot = state.online && state.throttling
        plot.fan = fan(load: plot.load, running: running, hot: plot.hot)
        plot.towers = [Tower(block: tower, load: plot.load, fan: plot.fan)]
        if !cards.isEmpty {
            plot.towers = cards.enumerated().map { index, card in
                var block = tower
                block.x += Double(index) * Plan.towerStep
                let load = state.online ? card.percent.map { min(1, max(0, $0 / 100)) } ?? -1 : -1
                return Tower(block: block, load: load, fan: fan(load: load, running: running, hot: plot.hot),
                             name: card.name ?? "", vendor: card.vendor ?? "")
            }
            // The machine's own bars and fan are its busiest card's, as before.
            if let busiest = plot.towers.max(by: { $0.load < $1.load }), busiest.load >= 0 {
                plot.load = busiest.load
                plot.fan = busiest.fan
            }
        }
        plot.chip = !state.online ? "" : state.throttling ? "Slowing down to cool off"
            : !state.trouble.isEmpty && state.severity >= 2 ? state.trouble : ""

        // Roads: one across the plot for every two rows, one up the side to the back edge, and one down to the
        // front edge when buildings stand in front of the last road or the plot is reached from there.
        func roads(depth: Double) -> [Slab] {
            var roads: [Slab] = []
            for pair in 0...max(0, (counts.count - 1) / 2) {
                roads.append(Slab(x: 0, y: firstRoad + Double(pair) * Plan.pitch, w: width, d: Plan.roadDepth))
            }
            if spine {
                roads.append(Slab(x: width - Plan.spine - Plan.roadDepth / 2, y: 0, w: Plan.roadDepth, d: firstRoad))
            }
            if frontRow || standsBehind {
                roads.append(Slab(x: gate - Plan.roadDepth / 2, y: lastRoad + Plan.roadDepth, w: Plan.roadDepth,
                                  d: depth - lastRoad - Plan.roadDepth))
            }
            return roads
        }
        plot.roads = roads(depth: depth)

        // The power yard: each section in its place along the front edge.
        for (x, row, section) in placedSections {
            let y = ground + 0.35 + row
            func at(_ spot: Spot) -> Spot { Spot(x: spot.x + x, y: spot.y + y) }
            plot.panels += section.panels.map { var panel = $0; panel.x += x; panel.y += y; return panel }
            plot.caches += section.caches.map { var cache = $0; cache.block.x += x; cache.block.y += y; return cache }
            plot.turbines += section.turbines.map { var turbine = $0; turbine.x += x; turbine.y += y; return turbine }
            plot.tags += section.tags.map { var tag = $0; tag.x += x; tag.y += y; return tag }
            plot.houses += section.houses.map { $0.moved(x, y) }
        }

        // One server's models stand on a pad of their own.
        var groups: [String: [Block]] = [:]
        var order: [String] = []
        for (facility, building) in zip(facilities, buildings) {
            let key = "\(facility.group)|\(building.labelBelow)|\(Int(building.lane))"
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(building.block)
        }
        for key in order {
            guard let blocks = groups[key], blocks.count > 1,
                  let left = blocks.map(\.x).min(), let right = blocks.map({ $0.x + $0.w }).max(),
                  let back = blocks.map(\.y).min(), let front = blocks.map({ $0.y + $0.d }).max() else { continue }
            plot.pads.append(Slab(x: left - 0.22, y: back - 0.22, w: right - left + 0.44, d: front - back + 0.44))
        }

        // Lamps along the road, and trees wherever nothing else stands.
        let roadEnd = lastRoad + Plan.roadDepth
        if width >= 9 {
            plot.lamps = [Spot(x: 2.9, y: firstRoad - 0.15), Spot(x: width - 2.25, y: firstRoad - 0.15),
                          Spot(x: width - 0.4, y: firstRoad + Plan.roadDepth + 0.15)]
        } else if width >= 6.8 {
            plot.lamps = [Spot(x: standsBehind ? 1.0 : 2.75, y: firstRoad - 0.15), Spot(x: width - 2.9, y: firstRoad - 0.15)]
        }
        // The scattered spots the rendering puts its trees on, for a plot this deep.
        func scattered(depth: Double) -> [Spot] {
            var wanted: [Spot] = []
            if spine {
                wanted += [Spot(x: width - 0.65, y: 0.9), Spot(x: width - 0.6, y: 2.0), Spot(x: width - 0.8, y: 3.0)]
            }
            if frontRow {
                let clear = (rowEnds.last ?? 0) + 0.9
                wanted += [Spot(x: 1.1, y: depth - 0.5), Spot(x: 2.3, y: depth - 0.45), Spot(x: gate + 1.0, y: depth - 0.4),
                           Spot(x: clear, y: roadEnd + 1.1), Spot(x: clear + 1.0, y: roadEnd + 1.8),
                           Spot(x: clear + 1.6, y: roadEnd + 0.9), Spot(x: clear + 0.4, y: roadEnd + 2.4)]
            } else {
                // Nothing stands in front of the road: a few trees there instead.
                wanted += [Spot(x: 1.0, y: roadEnd + 0.9), Spot(x: width - 1.1, y: roadEnd + 0.7)]
                if width > 7 { wanted += [Spot(x: width * 0.55, y: roadEnd + 1.2), Spot(x: width * 0.55 + 0.9, y: roadEnd + 0.6)] }
            }
            return wanted
        }
        var blocks = buildings.map(\.block) + plot.towers.map(\.block)
        // Each part of the yard with its names in front of it; trees may grow in the ground between them.
        for (x, row, section) in placedSections {
            blocks.append(Block(x: x - 0.2, y: ground + 0.15 + row, w: section.width + 0.4, d: section.depth + 1.1, h: 0))
        }
        func clear(_ spot: Spot, depth: Double, roads: [Slab], pad: Double) -> Bool {
            spot.x > 0.3 && spot.x < width - 0.3 && spot.y > 0.3 && spot.y < depth - 0.25
                && !blocks.contains { $0.holds(spot, pad: pad) }
                && !roads.contains { Block(x: $0.x, y: $0.y, w: $0.w, d: $0.d, h: 0).holds(spot, pad: 0.2) }
                && !plot.pads.contains { Block(x: $0.x, y: $0.y, w: $0.w, d: $0.d, h: 0).holds(spot, pad: 0.1) }
        }
        if let count = trees(memoryGB: state.memoryTotalGB) {
            // A tree for every 8 GB of the machine's memory: the rendering's spots first, then the free ground
            // from the plot's edges inwards, and when that runs out the plot grows a grove along its front edge.
            var grown = 0.0
            while true {
                let deep = depth + grown, ground = roads(depth: deep)
                var planted: [Spot] = []
                func plant(_ spot: Spot) {
                    guard planted.count < count, clear(spot, depth: deep, roads: ground, pad: 0.3),
                          !plot.lamps.contains(where: { hypot($0.x - spot.x, $0.y - spot.y) < 0.35 }),
                          !planted.contains(where: { hypot($0.x - spot.x, $0.y - spot.y) < Plan.treeSpacing * 0.85 })
                    else { return }
                    planted.append(spot)
                }
                scattered(depth: deep).forEach(plant)
                if planted.count < count {
                    var free: [(spot: Spot, edge: Double)] = []
                    for row in 0..<Int((deep - 0.6) / Plan.treeSpacing) + 1 {
                        for column in 0..<Int((width - 0.6) / Plan.treeSpacing) + 1 {
                            // A little unevenness, the same every time, so the grove doesn't look planted in rows.
                            let jitterX = Self.wobble(row, column, 1) * 0.16, jitterY = Self.wobble(row, column, 2) * 0.12
                            let spot = Spot(x: 0.45 + Double(column) * Plan.treeSpacing + (row % 2 == 0 ? 0 : Plan.treeSpacing / 2) + jitterX,
                                            y: deep - 0.45 - Double(row) * Plan.treeSpacing * 0.8 + jitterY)
                            free.append((spot, min(spot.x, width - spot.x, deep - spot.y, spot.y + 1.5)))
                        }
                    }
                    free.sort { $0.edge != $1.edge ? $0.edge < $1.edge : $0.spot.y > $1.spot.y }
                    for candidate in free where planted.count < count { plant(candidate.spot) }
                }
                if planted.count >= count || grown >= Plan.groveMost {
                    plot.trees = planted
                    break
                }
                grown += Plan.treeSpacing * 0.8
            }
            if grown > 0 {
                plot.depth = depth + grown
                plot.roads = roads(depth: plot.depth)
            }
        } else {
            plot.trees = scattered(depth: depth).filter { clear($0, depth: depth, roads: plot.roads, pad: 0.2) }
        }
        return Planned(plot: plot, buildings: buildings, gate: gate, road: firstRoad)
    }

    // MARK: The power yard

    /// One part of the power yard, laid out from its own back left corner: a group of solar panels (with its
    /// cache battery on an X3D chiplet) or a column of GPU wind farms.
    struct YardSection {
        var width: Double
        var depth: Double
        /// Ground to leave before the next section.
        var gap: Double
        var panels: [Panel] = []
        var caches: [Cache] = []
        var turbines: [Turbine] = []
        var tags: [Tag] = []
        var houses: [House] = []
    }

    /// The yard's sizes, in tiles: panels in rows of four running front to back, turbines in rows of four.
    enum Yard {
        static let panelStep = 0.74
        static let panelRow = 0.6
        static let turbineStep = 1.0
        /// The ground left at the yard's left and right ends, and between one row of it and the next (its names).
        static let edge = 0.6
        static let rowGap = 1.8
        /// A machine with this many cores or more shows four cores to a panel; with `bigger` or more, sixteen.
        static let grouped = 64
        static let bigger = 257
        /// The most turbines one card stands, and one machine.
        static let turbinesPerCard = 12
        static let turbinesPerMachine = 24
        /// The cores one turbine can stand for, smallest first.
        static let turbineSizes = [8, 16, 32, 64, 128, 256, 512]
    }

    /// How many cores one solar panel stands for on a machine with this many.
    static func coresPerPanel(_ cores: Int) -> Int { cores >= Yard.bigger ? 16 : cores >= Yard.grouped ? 4 : 1 }

    /// How many GPU cores one turbine stands for: the fewest that keep each card to 12 turbines and the whole
    /// machine to 24, so a box of eight cards doesn't turn into a forest.
    static func coresPerTurbine(_ cards: [Int]) -> Int {
        Yard.turbineSizes.first { size in
            let each = cards.map { ($0 + size - 1) / size }
            return each.allSatisfy { $0 <= Yard.turbinesPerCard } && each.reduce(0, +) <= Yard.turbinesPerMachine
        } ?? Yard.turbineSizes.last!
    }

    /// The power yard's sections for a machine: its processor's groups of panels, then its GPUs' wind farms.
    static func yard(_ state: PlotState, running: Bool) -> [YardSection] {
        var sections: [YardSection] = []
        let groups = (state.cpu ?? []).filter { !$0.loads.isEmpty }
        let total = groups.reduce(0) { $0 + $1.loads.count }
        let per = coresPerPanel(total)
        var first = 0
        for group in groups {
            let count = group.loads.count
            let panels = (count + per - 1) / per, rows = (panels + 3) / 4
            var section = YardSection(width: Double(rows) * Yard.panelStep - 0.08, depth: Double(min(4, panels)) * Yard.panelRow, gap: 0.45)
            let width = group.kind == "E" ? 0.5 : per > 1 ? 0.66 : 0.62, depth = group.kind == "E" ? 0.36 : 0.44
            for index in 0..<panels {
                let cores = Array(group.loads[(index * per)..<min(count, (index + 1) * per)])
                // Four cells for a panel of several cores, each the average of its share of them.
                let cells: [Double] = per == 1 ? [cores[0] / 100] : (0..<4).map { cell in
                    let share = cores.enumerated().filter { $0.offset * 4 / max(1, per) == cell }.map(\.element)
                    return share.isEmpty ? -1 : share.reduce(0, +) / Double(share.count) / 100
                }
                let row = index / 4, along = index % 4
                let low = first + index * per, high = low + cores.count - 1
                let average = Int((cores.reduce(0, +) / Double(max(1, cores.count))).rounded())
                let title = cores.count == 1 ? "Core \(low) · \(average)%" : "Cores \(low)–\(high) · \(average)% on average"
                var sub = describe(group)
                if cores.count > 1 { sub += " · " + cores.map { "\(Int($0.rounded()))%" }.joined(separator: " ") }
                section.panels.append(Panel(x: Double(row) * Yard.panelStep + (0.66 - width) / 2,
                                            y: Double(along) * Yard.panelRow + (0.44 - depth) / 2, w: width, d: depth,
                                            kind: group.kind, cells: cells, title: title, sub: state.online ? sub : "The machine isn't answering."))
            }
            if group.kind == "V" {
                // The cache, as a battery block beside the cores on it.
                section.caches.append(Cache(block: Block(x: section.width + 0.1, y: 0.3, w: 0.46, d: max(0.6, section.depth - 0.6), h: 0.62),
                                            label: group.cacheMB.map { "\(Int($0.rounded())) MB" } ?? "3D V-Cache"))
                section.width += 0.56
            }
            let name = group.kind == "V" ? (group.name.isEmpty ? "3D V-Cache" : "\(group.name) · 3D V-Cache") : group.name
            let second = per > 1 && group.name == groups.last?.name ? "1 panel = \(per) cores" : ""
            if !name.isEmpty || !second.isEmpty {
                section.tags.append(Tag(x: 0, y: section.depth + 0.15, text: name.isEmpty ? second : name,
                                        second: name.isEmpty ? "" : second, tone: group.kind == "V" ? "pink" : ""))
            }
            first += count
            sections.append(section)
        }
        if !sections.isEmpty { sections[sections.count - 1].gap = 1.0 }

        // The GPUs: each card's own farm, or the machine's one GPU where it doesn't list its cards.
        struct Card { var name: String; var cores: Int; var kind: String; var load: Double }
        var cards: [Card] = []
        let listed = state.gpus ?? []
        if !listed.isEmpty {
            for (index, card) in listed.prefix(mostTowers).enumerated() {
                guard let cores = card.cores, cores > 0 else { continue }
                let label = listed.count > 1 ? "GPU \(index + 1)" : "GPU"
                let load = state.online ? card.percent.map { min(1, max(0, $0 / 100)) } ?? -1 : -1
                cards.append(Card(name: [label, card.name].compactMap { $0 }.joined(separator: " · "), cores: cores,
                                  kind: card.coreKind ?? "", load: load))
            }
        } else if let cores = state.gpuCores, cores > 0 {
            let load = state.online && state.gpuPercent.known ? min(1, max(0, (state.gpuPercent.value ?? 0) / 100)) : -1
            cards.append(Card(name: "GPU", cores: cores, kind: state.gpuCoreKind ?? "", load: load))
        }
        guard !cards.isEmpty else { return sections }
        let size = coresPerTurbine(cards.map(\.cores))
        func unit(_ kind: String, _ count: Int) -> String {
            switch kind {
            case "SM": return count == 1 ? "SM" : "SMs"
            case "CU": return count == 1 ? "CU" : "CUs"
            default: return count == 1 ? "GPU core" : "GPU cores"
            }
        }
        // Farms stacked front to back, in two columns past four cards.
        let columns = cards.count > 4 ? 2 : 1, perColumn = (cards.count + columns - 1) / columns
        for column in 0..<columns {
            let farms = Array(cards.enumerated()).dropFirst(column * perColumn).prefix(perColumn)
            guard !farms.isEmpty else { continue }
            var section = YardSection(width: 0, depth: 0, gap: 0.8)
            var y = 0.0
            for (number, card) in farms {
                let count = (card.cores + size - 1) / size, rows = (count + 3) / 4
                let spin = fan(load: card.load, running: running, hot: state.online && state.throttling)
                let percent = card.load >= 0 ? " · \(Int((card.load * 100).rounded()))%" : ""
                for index in 0..<count {
                    let low = index * size + 1, high = min(card.cores, (index + 1) * size)
                    let range = low == high ? "\(unit(card.kind, 1)) \(low)" : "\(unit(card.kind, 2)) \(low)–\(high)"
                    section.turbines.append(Turbine(
                        x: 0.45 + Double(index % 4) * Yard.turbineStep, y: y + 0.45 + Double(index / 4) * Yard.turbineStep,
                        load: card.load, spin: spin, phase: Double(index) * 0.9 + Double(number) * 1.7,
                        title: card.name + (state.online ? percent : ""),
                        sub: "Turbine \(index + 1) of \(count) · \(range). A card reports one load, so its turbines turn together."))
                }
                section.width = max(section.width, Double(min(4, count)) * Yard.turbineStep)
                y += Double(rows) * Yard.turbineStep + 0.75
            }
            section.depth = y - 0.75
            // One tag at the front of the column: a tag between farms would stand behind the next farm's masts.
            let names = farms.map { $0.element.name.components(separatedBy: " · ").first ?? "GPU" }
            let units = farms.map { unit($0.element.kind, size) }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            let text = names.count == 1 ? names[0]
                : names.first!.hasPrefix("GPU ") && names.last!.hasPrefix("GPU ") ? "\(names.first!)–\(names.last!.dropFirst(4))" : "GPUs"
            section.tags.append(Tag(x: 0, y: section.depth + 0.15, text: text,
                                    second: "1 turbine = \(size) " + units.joined(separator: " / "), tone: ""))
            sections.append(section)
        }
        return sections
    }

    /// The power yard laid along the plot's front edge in rows: a section that would run past the plot's width
    /// starts a new row in front of the last, stepping over the road down to the front edge. Of the widths from the
    /// buildings' own to one long row, the one that leaves the smallest plot is kept, so the yard and the agents'
    /// houses sit close to the buildings instead of stretching the plot out to one side.
    static func shelve(_ sections: [YardSection], bare: Double, band: (Double, Double)?, ground: Double)
        -> (placed: [(x: Double, y: Double, section: YardSection)], depth: Double, width: Double) {
        func lay(_ limit: Double) -> (placed: [(x: Double, y: Double, section: YardSection)], depth: Double, width: Double) {
            var placed: [(x: Double, y: Double, section: YardSection)] = []
            var cursor = Yard.edge, row = 0.0, rowDepth = 0.0, right = 0.0, inRow = 0
            func clearOfRoad(_ x: Double, _ width: Double) -> Double {
                if let band, x < band.1, x + width > band.0 { return band.1 }
                return x
            }
            for section in sections {
                var x = clearOfRoad(cursor, section.width)
                if inRow > 0, x + section.width + Yard.edge > limit {
                    row += rowDepth + Yard.rowGap
                    rowDepth = 0
                    inRow = 0
                    x = clearOfRoad(Yard.edge, section.width)
                }
                placed.append((x, row, section))
                inRow += 1
                rowDepth = max(rowDepth, section.depth)
                right = max(right, x + section.width + Yard.edge)
                cursor = x + section.width + section.gap
            }
            return (placed, placed.isEmpty ? 0 : row + rowDepth + 0.9, max(bare, right))
        }
        let longest = lay(.infinity)
        var best = longest
        var limit = bare
        while limit < longest.width {
            let tried = lay(limit)
            if tried.width * (ground + tried.depth) < best.width * (ground + best.depth) * 0.95 { best = tried }
            limit += 0.5
        }
        return best
    }

    // MARK: The coding agents

    /// The most houses one plot holds: the agents seen most lately.
    static let mostHouses = 8
    /// The most windows a house shows, and annexes beside it.
    static let mostWindows = 6
    static let mostAnnexes = 3
    /// How far apart houses stand front to back, and the columns (a house and its name) side by side, in tiles.
    static let houseStep = 2.3
    static let houseColumn = 8.5
    /// A column's width with its names beside the houses.
    static let houseNames = 7.5

    /// The colour of a session's state.
    static func agentTone(_ state: String) -> String {
        switch state {
        case "model": return "violet"
        case "tool": return "teal"
        case "late": return "amber"
        case "inside": return "ink"
        case "failed": return "red"
        default: return "grey"
        }
    }

    /// What a session is doing, for its line on the hover card.
    static func agentDoing(_ session: AgentSite.Session) -> String {
        let time = session.seconds >= 1 ? " · " + toolTime(session.seconds) : ""
        let what: String
        switch session.state {
        case "model": what = "waiting on " + (session.doing.isEmpty ? "a model" : session.doing) + (session.target.isEmpty ? " (not on the campus)" : "")
        case "tool": what = "in " + session.doing
        case "late": what = "in " + session.doing + ", past its usual time"
        case "inside": what = session.doing.isEmpty ? "working" : "running " + session.doing
        case "failed": return "last task failed" + (session.seconds >= 1 ? " · " + toolTime(session.seconds) + " ago" : "")
        default: return "waiting for you" + (session.seconds >= 1 ? " · " + toolTime(session.seconds) : "")
        }
        return what + time
    }

    /// The agents' yard: their houses one behind the other, in two columns past four, each with its name on the
    /// ground beside it (a name in front would run under the next house).
    static func agentYard(_ agents: [AgentSite], plot: String, online: Bool) -> YardSection? {
        let shown = agents.sorted { $0.lastSeen > $1.lastSeen }.prefix(mostHouses)
        let list = agents.filter { agent in shown.contains { $0.agent == agent.agent && $0.machine == agent.machine } }
        guard !list.isEmpty else { return nil }
        var section = YardSection(width: 0, depth: 0, gap: 0.6)
        let rows = list.count > 4 ? (list.count + 1) / 2 : list.count
        for (index, site) in list.enumerated() {
            let x = Double(index / rows) * houseColumn, y = Double(index % rows) * houseStep
            let shape = ["docker", "container"].contains(site.place) ? "container" : site.place == "vm" ? "vm" : "house"
            let main = site.sessions.filter { !$0.subagent }, subs = site.sessions.filter(\.subagent)
            let lines = main.prefix(mostWindows).map { session in
                House.Window(tone: agentTone(session.state), lit: online && session.state != "you",
                             text: (session.project.isEmpty ? "Session" : session.project) + ": " + agentDoing(session),
                             target: session.target, lately: session.lately)
            }
            let annexes = subs.prefix(mostAnnexes).map { session in
                House.Window(tone: agentTone(session.state), lit: online, text: "Subagent: " + agentDoing(session), target: session.target,
                             lately: session.lately)
            }
            var block: Block, glass: Block? = nil, roof = 0.42
            switch shape {
            case "container":
                block = Block(x: x, y: y + 0.35, w: 2.1, d: 1.05, h: 0.9)
                roof = 0
            case "vm":
                glass = Block(x: x, y: y, w: 2.7, d: 1.9, h: 1.5)
                block = Block(x: x + 0.3, y: y + 0.45, w: 1.6, d: 1.1, h: 0.8)
            default:
                block = Block(x: x, y: y + 0.3, w: 1.6, d: 1.2, h: 0.8)
            }
            let place: String
            switch site.place {
            case "docker": place = "Docker · " + site.machine
            case "container": place = "Container · " + site.machine
            case "vm": place = "VM · " + site.machine
            case "computer": place = "on " + site.machine
            default: place = ""
            }
            let title = CampusAgents.title(site.agent)
            let working = main.filter { $0.state != "you" && $0.state != "failed" }.count
            let count = main.isEmpty ? "no session lately" : working == 0 ? (main.count == 1 ? "1 session, waiting" : "\(main.count) sessions, waiting")
                : working == 1 ? "1 session working" : "\(working) sessions working"
            var said = lines.map(\.text) + annexes.map(\.text)
            if main.count > mostWindows { said.append("and \(main.count - mostWindows) more sessions") }
            if said.isEmpty { said = ["No session in the last \(Int(CampusAgents.waitingFor / 60)) minutes."] }
            section.houses.append(House(id: "agent|\(plot)|\(site.agent)|\(site.machine)", plot: plot, agent: site.agent, title: title,
                                        mark: CampusAgents.mark(site.agent), shape: shape, block: block, roof: roof, glass: glass,
                                        windows: lines.isEmpty ? [House.Window(tone: "grey", lit: false, text: "")] : Array(lines),
                                        annexes: Array(annexes),
                                        hover: [title, place].filter { !$0.isEmpty }.joined(separator: " · "),
                                        sub: said.joined(separator: "\n")))
            // Past the annexes, which have room whether or not any stands now, so a subagent starting moves nothing.
            let right = glass.map { $0.x + $0.w } ?? block.x + block.w + 0.5
            section.tags.append(Tag(x: right + 0.25, y: y + 0.2, text: title,
                                    second: [place, count].filter { !$0.isEmpty }.joined(separator: " · "), tone: ""))
        }
        let columns = (list.count + rows - 1) / rows
        section.width = Double(columns - 1) * houseColumn + houseNames
        section.depth = Double(rows - 1) * houseStep + 1.9
        return section
    }

    /// A beam from each house to every building one of its sessions waits on, when that building is on the
    /// campus.
    static func beams(_ scene: CampusScene) -> [Beam] {
        var found: [Beam] = []
        let buildings = Dictionary(scene.buildings.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for plot in scene.plots where plot.online {
            for house in plot.houses {
                let lights = house.windows.map { ($0, nil as Int?) } + house.annexes.enumerated().map { ($0.element, $0.offset as Int?) }
                for (window, annex) in lights {
                    // What it waits on now, then the MCP calls that just ended (teal, for a moment).
                    let aims = (window.lit && !window.target.isEmpty ? [(window.target, window.tone)] : []) + window.lately.map { ($0, "teal") }
                    for (target, tone) in aims {
                        guard let building = buildings[target], building.art != "dark" else { continue }
                        let from = house.top(annex: annex), b = building.block
                        // One beam per house and building: two sessions waiting on one model share it.
                        guard !found.contains(where: { $0.house == house.id && $0.target == building.id }) else { continue }
                        found.append(Beam(house: house.id, target: building.id, from: from.spot, fromZ: from.z,
                                          to: b.middle, toZ: b.h, tone: tone))
                    }
                }
            }
        }
        return found
    }

    /// What a group of cores is, for a panel's hover card.
    private static func describe(_ group: PlotState.CoreGroup) -> String {
        switch group.kind {
        case "P": return "Performance core"
        case "E": return "Efficiency core"
        case "V":
            let cache = group.cacheMB.map { " (\(Int($0.rounded())) MB of L3)" } ?? ""
            return (group.name.isEmpty ? "" : "\(group.name) · ") + "on the 3D V-Cache" + cache
        default:
            return group.name.isEmpty ? "Processor core" : group.name + (group.cacheMB.map { " · \(Int($0.rounded())) MB of L3" } ?? "")
        }
    }

    /// The fan's slowest and fastest turn, in radians a second.
    static let fanSlowest = 0.8
    static let fanFastest = 6.4

    /// A machine with no model up keeps the fan at its slowest; one with a model up turns it with the GPU load,
    /// from the slowest at 0% to the fastest at 100%; one slowing down to cool off races at the fastest.
    static func fan(load: Double, running: Bool, hot: Bool) -> Double {
        if hot { return fanFastest }
        guard running, load > 0 else { return fanSlowest }
        return fanSlowest + (fanFastest - fanSlowest) * min(1, load)
    }

    private static func state(of plot: PlotState) -> String {
        guard plot.online else { return "dark" }
        if plot.severity >= 3 || plot.throttling { return "critical" }
        return plot.severity >= 1 ? "warning" : "healthy"
    }

    private static func tone(forState state: String) -> String {
        switch state {
        case "critical", "failed": return "red"
        case "warning": return "amber"
        case "loading": return "blue"
        case "working": return "violet"
        case "healthy", "idle": return "green"
        default: return "grey"
        }
    }

    /// The line under a machine's name: where it is, and the heat and power it reports.
    private static func sub(_ plot: PlotState, now: Date) -> String {
        var parts = [plot.remote ? (plot.id == plot.name ? "Connected machine" : plot.id) : "This machine"]
        guard plot.online else {
            return parts[0] + " · not answering" + (plot.lastSeen.map { ", last seen \(RoomDrawers.ago($0, now: now))" } ?? "")
        }
        if plot.hottestCelsius.known, let heat = plot.hottestCelsius.value { parts.append("\(Int(heat.rounded()))°") }
        if plot.watts.known, let watts = plot.watts.value { parts.append("\(Int(watts.rounded())) W") }
        if parts.count == 1, plot.gpuPercent.known, let load = plot.gpuPercent.value {
            parts.append("GPU \(Int(load.rounded()))%")
        }
        return parts.joined(separator: " · ")
    }

    /// A machine's panel: load, memory, power and heat, each with the dash where the machine says nothing.
    private static func meters(of plot: PlotState) -> [Meter] {
        var gpus = [meter("GPU", plot.gpuPercent, tone: "blue", fill: { $0 / 100 }) { percent in "\(Int(percent.rounded()))%" }]
        if let cards = plot.gpus, cards.count > 1 {
            // One row per card, each named by its maker, with its full name as the row's second line.
            gpus = cards.prefix(mostTowers).enumerated().map { index, card in
                let name = [card.vendor, "GPU \(index + 1)"].compactMap { $0 }.joined(separator: " ")
                guard plot.online, let percent = card.percent else {
                    return Meter(name: name, text: "—", fill: nil, tone: "grey", known: false,
                                 detail: plot.online ? "\(card.name ?? "This card") doesn't report its load." : "The machine isn't answering.")
                }
                return Meter(name: name, text: "\(Int(percent.rounded()))%", fill: min(1, max(0, percent / 100)), tone: "blue",
                             known: true, detail: card.name ?? "")
            }
        }
        var cpu: [Meter] = []
        if let groups = plot.cpu, !groups.isEmpty {
            let loads = groups.flatMap(\.loads)
            let average = loads.isEmpty ? 0 : loads.reduce(0, +) / Double(loads.count)
            var parts = ["\(loads.count) cores"]
            for group in groups where group.kind == "P" || group.kind == "E" { parts.append("\(group.loads.count) \(group.kind)") }
            let cached = groups.filter { $0.kind == "V" }.reduce(0) { $0 + $1.loads.count }
            if cached > 0 { parts.append("\(cached) on 3D V-Cache") }
            cpu = [plot.online ? Meter(name: "CPU", text: "\(Int(average.rounded()))%", fill: min(1, average / 100), tone: "blue", known: true,
                                       detail: parts.joined(separator: " · "))
                   : Meter(name: "CPU", text: "—", fill: nil, tone: "grey", known: false, detail: "The machine isn't answering.")]
        }
        return cpu + gpus + [meter("Memory", plot.memoryUsedShare, tone: "violet", fill: { $0 }) { share in "\(Int((share * 100).rounded()))% in use" },
         meter("Power", plot.watts, tone: "amber", fill: nil) { watts in "\(Int(watts.rounded())) W" },
         meter("Hottest", plot.hottestCelsius, tone: "red", fill: nil) { degrees in "\(Int(degrees.rounded()))°C" }]
    }

    /// The strip above the campus: what is running, in a line.
    private static func totals(_ campus: CampusState) -> [Total] {
        var found: [Total] = []
        let online = campus.plots.filter(\.online).count, away = campus.plots.count - online
        found.append(Total(tone: online > 0 ? "green" : "grey", figure: "\(online)",
                           text: (online == 1 ? "machine online" : "machines online")
                               + (away > 0 ? ", \(away) not answering" : "")))
        let running = campus.facilities.filter(\.isUp).count
        found.append(Total(tone: "", figure: "\(campus.facilities.count)",
                           text: (campus.facilities.count == 1 ? "model" : "models")
                               + (running < campus.facilities.count ? ", \(running) running" : "")))
        // Only what engines counted: an engine that reports no requests adds nothing here.
        let counted = campus.facilities.filter { $0.isUp && $0.active.known }
        if !counted.isEmpty {
            let active = counted.reduce(0) { $0 + ($1.active.value ?? 0) }
            found.append(Total(tone: "violet", figure: "\(active)",
                               text: active == 1 ? "request being answered" : "requests being answered"))
        }
        let queues = campus.facilities.filter { $0.isUp && $0.waiting.known }
        if !queues.isEmpty {
            found.append(Total(tone: "amber", figure: "\(queues.reduce(0) { $0 + ($1.waiting.value ?? 0) })", text: "waiting"))
        }
        let speeds = campus.facilities.filter { $0.isUp && $0.throughput.known }
        if !speeds.isEmpty {
            let flow = speeds.reduce(0.0) { $0 + ($1.throughput.value ?? 0) }
            found.append(Total(tone: "blue", figure: String(format: "%.0f", flow), text: "tok/s out"))
        }
        for plot in campus.plots where plot.online && plot.throttling {
            found.append(Total(tone: "amber", figure: "", text: "\(plot.name) is hot"))
        }
        return found
    }

    // MARK: A building

    /// Which building an engine's reports allow: desks need its request count, a core its speed, and windows
    /// are what is left when it says only that a model is loaded.
    static func art(_ facility: FacilityState) -> String {
        if facility.kind == helperKind { return facility.isUp ? "helper" : "dark" }
        if facility.kind == toolKind { return facility.isUp ? "tools" : "dark" }
        guard facility.isUp else { return facility.connection == "loading" ? "gauge" : "dark" }
        if facility.active.known { return "desks" }
        return facility.throughput.known ? "core" : "windows"
    }

    /// The workstations a building shows: the engine's limit when it reports one (or the user wrote one, or
    /// the most requests seen at once), else one for each request being answered, and never none.
    private static func workstations(_ facility: FacilityState) -> (drawn: Int, busy: Int, known: Bool) {
        guard facility.isUp, facility.active.known else { return (0, 0, false) }
        let active = max(0, facility.active.value ?? 0)
        if facility.desks.known, let limit = facility.desks.value, limit > 0 {
            let drawn = min(limit, mostDesks)
            return (drawn, min(active, drawn), true)
        }
        let drawn = min(max(active, 1), mostDesks)
        return (drawn, min(active, drawn), false)
    }

    /// A building's footprint and height, in tiles, as the concept rendering draws each kind.
    private static func size(_ art: String, desks: Int) -> (w: Double, d: Double, h: Double) {
        switch art {
        case "desks":
            let columns = min(4, max(1, desks)), rows = (max(1, desks) + columns - 1) / columns
            return (max(2.6, 1.05 * Double(columns) + 0.2), rows == 2 ? 2.7 : 2.9, 0.55)
        case "core": return (3.6, 2.2, 2.0)
        case "windows": return (2.6, 2.4, 1.5)
        case "helper": return (2.4, 2.0, 1.3)
        case "tools": return (2.4, 2.0, 1.1)
        case "gauge": return (2.7, 2.1, 1.7)
        default: return (2.4, 1.3, 1.3)
        }
    }

    /// One model's building: which kind it is, which parts it may show and what its label says.
    private static func building(_ facility: FacilityState, art: String, desks: (drawn: Int, busy: Int, known: Bool),
                                 block: Block, behind: Bool, entry: Spot, lane: Double, now: Date) -> Building {
        let active = facility.active.known ? max(0, facility.active.value ?? 0) : 0
        let flow = facility.isUp && facility.throughput.known ? max(0, facility.throughput.value ?? 0) : 0
        // An engine that counts nothing is working whenever tokens flow, and that is all the room claims.
        let working = facility.isUp && (active > 0 || flow > 0.05)
        let state = !facility.isUp ? (facility.connection == "failed" ? "failed" : facility.connection == "loading" ? "loading" : "dark")
            : facility.severity >= 3 ? "failed" : working ? "working" : "idle"
        var tone = tone(forState: state)
        if facility.isUp, facility.severity >= 2 { tone = "amber" }
        if facility.severity >= 3 { tone = "red" }
        let queue = facility.isUp && facility.waiting.known ? max(0, facility.waiting.value ?? 0) : -1
        if facility.isUp, queue > 0, tone == "violet" || tone == "green" { tone = "amber" }
        // Loaded, with nothing known about the work on it: neither busy nor quiet can be claimed.
        if art == "windows", tone == "green" { tone = "grey" }
        let inflow = inflow(facility, active: active, queue: queue)
        let arriving = arrivals(facility, active: active, queue: queue, flow: flow)
        let incoming = incoming(inflow, requests: arriving)
        // Prompts come in on the far side of the lane from the stream, past the waiting parcels, to the door.
        let side = behind ? -0.2 : 0.2
        let inPath = [Spot(x: -1.4, y: lane + side), Spot(x: entry.x - 0.26, y: lane + side),
                      Spot(x: entry.x - 0.26, y: entry.y)]

        let models = facility.modules.map(\.model)
        let model = models.isEmpty ? facility.engine
            : models.count == 1 ? models[0] : "\(models[0]) +\(models.count - 1)"

        var badges: [String] = []
        if facility.connection == "loading" { badges.append("Loading") }
        if facility.connection == "failed" { badges.append("Failed") }
        if let warning = facility.warning, warning.lowercased().contains("key") { badges.append("Wants a key") }

        let words = caption(facility, desks: facility.desks.known ? min(facility.desks.value ?? 0, mostDesks) : 0,
                            active: active, flow: flow)
        return Building(id: facility.id, plot: facility.machineID, engine: facility.engine, model: model,
                        caption: words, line: line(facility, active: active, flow: flow, queue: queue, now: now),
                        x: block.middle.x, y: block.middle.y, block: block,
                        state: state, mode: facility.mode, art: art, tone: tone,
                        desks: desks.drawn, busy: desks.busy, deskColumns: min(4, max(1, desks.drawn)),
                        limitKnown: desks.known, queue: queue,
                        stream: flow, streamDots: dots(flow), streamSpeed: speed(flow),
                        inflow: inflow, inflowDots: incoming.dots, inflowSpeed: incoming.speed,
                        lit: state == "working" ? 1 : state == "idle" ? 0.45 : state == "loading" ? 0.6 : 0.12,
                        activityUnknown: art == "windows", labelBelow: !behind,
                        entry: entry, entryFront: behind, lane: lane, path: [entry, Spot(x: entry.x, y: lane)], inPath: inPath,
                        trouble: facility.trouble, badges: badges, meters: meters(of: facility))
    }

    /// The label's second line, as short as the rendering's: the engine, then only what it reports.
    private static func line(_ facility: FacilityState, active: Int, flow: Double, queue: Int, now: Date) -> String {
        guard facility.isUp else {
            switch facility.connection {
            case "loading": return "\(facility.engine) · Loading the model"
            case "failed": return "\(facility.engine) · Failed"
            case "stopping": return "\(facility.engine) · Stopping"
            default:
                guard let seen = facility.lastSeen else { return "\(facility.engine) · Not running" }
                return "\(facility.engine) · Not running · last seen \(RoomDrawers.ago(seen, now: now))"
            }
        }
        var parts = [facility.engine]
        if let helper = facility.helper, helper.reading {
            parts.append("prefill via \(helper.name)")
        }
        if facility.active.known {
            if facility.desks.known, let limit = facility.desks.value, limit > 0 {
                parts.append("\(active)/\(limit) busy")
            } else {
                parts.append(active > 0 ? "\(active) running" : "nothing asked")
            }
            if queue > 0 { parts.append("\(queue) waiting") }
            if facility.throughput.known, flow > 0.05 { parts.append(String(format: "%.0f tok/s", flow)) }
        } else if facility.throughput.known {
            parts.append(flow > 0.05 ? String(format: "%.0f tok/s", flow) : "quiet")
            parts.append("requests not reported")
        } else {
            parts.append("Loaded")
            parts.append("activity not visible")
        }
        return parts.joined(separator: " · ")
    }

    /// One figure as a meter: its value when it was reported, else a dash and the reason.
    static func meter<Value: Codable & Equatable>(_ name: String, _ reading: Reading<Value>, tone: String,
                                                  fill: ((Value) -> Double)?, text: (Value) -> String) -> Meter {
        guard reading.known, let value = reading.value else {
            return Meter(name: name, text: "—", fill: nil, tone: "grey", known: false,
                         detail: reading.availability.detail())
        }
        var detail = reading.source.isEmpty ? "" : "From \(reading.source)."
        if case .stale = reading.availability { detail = reading.availability.detail() }
        return Meter(name: name, text: text(value), fill: fill.map { $0(value) }, tone: tone, known: true, detail: detail)
    }

    /// What the building's one line says: only the parts the engine reports, and the real numbers even when
    /// fewer desks are drawn.
    private static func caption(_ facility: FacilityState, desks: Int, active: Int, flow: Double) -> String {
        guard facility.isUp else {
            switch facility.connection {
            case "loading": return "Loading the model"
            case "failed": return facility.failure.map { "Failed: \($0)" } ?? "Failed"
            case "stopping": return "Stopping"
            default:
                guard let seen = facility.lastSeen else { return "Not running" }
                let minutes = Int(Date().timeIntervalSince(seen) / 60)
                return minutes < 1 ? "Not running · last seen a moment ago" : "Not running · last seen \(minutes) min ago"
            }
        }
        var parts: [String] = []
        if facility.active.known, facility.desks.known, let limit = facility.desks.value {
            parts.append("\(active) of \(limit) \(limit == 1 ? "desk" : "desks") busy")
        } else if facility.active.known {
            parts.append(active > 0 ? "\(active) \(active == 1 ? "request" : "requests") being answered" : "Nothing asked")
        } else if facility.desks.known, let limit = facility.desks.value {
            parts.append("\(limit) \(limit == 1 ? "desk" : "desks")")
        } else {
            parts.append(flow > 0.05 ? "Answering" : "Loaded")
        }
        if facility.waiting.known, let waiting = facility.waiting.value, waiting > 0 { parts.append("\(waiting) waiting") }
        if facility.throughput.known, flow > 0.05 { parts.append(String(format: "%.0f tok/s", flow)) }
        if !facility.active.known, !facility.throughput.known { parts.append("activity not reported") }
        return parts.joined(separator: " · ")
    }

    /// An engine's panel for the hover card: the figures it reports, and the reason for each one it doesn't.
    private static func meters(of facility: FacilityState) -> [Meter] {
        var found = [meter("Answering", facility.active, tone: "violet", fill: nil) { "\($0)" },
                     meter("Serves at once", facility.desks, tone: "violet", fill: nil) { "\($0)" },
                     meter("Waiting", facility.waiting, tone: "amber", fill: nil) { "\($0)" },
                     meter("Writing", facility.throughput, tone: "blue", fill: nil) { String(format: "%.0f tok/s", $0) },
                     meter("Finished", facility.served, tone: "green", fill: nil) { "\($0)" },
                     meter("Memory", facility.memoryGB, tone: "violet", fill: nil) { String(format: "%.1f GB", $0) }]
        if facility.contextUsed.known {
            found.append(meter("Context used", facility.contextUsed, tone: "blue", fill: { $0 }) {
                "\(Int(($0 * 100).rounded()))%"
            })
        }
        if facility.cacheShare.known {
            found.append(meter("From the cache", facility.cacheShare, tone: "blue", fill: { $0 }) {
                "\(Int(($0 * 100).rounded()))% of the prompt"
            })
        }
        if let helper = facility.helper {
            found.append(Meter(name: "Prefill helper", text: helper.reading ? "Reading via \(helper.name)" : "\(helper.name): \(helper.stateWords.lowercased())",
                               fill: nil, tone: helper.reading ? "lime" : helper.isUp ? "green" : "amber", known: true,
                               detail: helper.line))
        }
        return found
    }

    /// Prompt tokens a second coming into a building: only what the engine reports, and only while it has
    /// requests to read them for (llama.cpp's prompt speed is an average that stays up when it is quiet).
    static func inflow(_ facility: FacilityState, active: Int, queue: Int) -> Double {
        guard facility.isUp, facility.promptThroughput.known else { return 0 }
        let reading = max(0, facility.promptThroughput.value ?? 0)
        if facility.active.known || queue >= 0, active + max(0, queue) == 0 { return 0 }
        return reading
    }

    /// Requests the building is taking in: the ones running and waiting when the engine counts them, else one
    /// while tokens flow out (something was asked of it).
    static func arrivals(_ facility: FacilityState, active: Int, queue: Int, flow: Double) -> Int {
        guard facility.isUp else { return 0 }
        if facility.active.known || queue >= 0 { return active + max(0, queue) }
        return flow > 0.05 ? 1 : 0
    }

    /// The pink dots coming in. While the engine reads a prompt they follow its prompt speed, like the stream
    /// going out. Most engines read a prompt in a moment and then only write (oMLX's prefill speed is 0 while
    /// it answers), so between those moments a building with requests still takes data in: a steady trickle,
    /// a little busier for each request running or waiting.
    static func incoming(_ inflow: Double, requests: Int) -> (dots: Int, speed: Double) {
        if inflow > 0.05 { return (dots(inflow), speed(inflow)) }
        guard requests > 0 else { return (0, 0) }
        return (min(12, 3 + 2 * requests), 0.9)
    }

    /// Dots on the stream: more of them the faster the engine writes, but never a crowd.
    static func dots(_ flow: Double) -> Int {
        guard flow > 0.05 else { return 0 }
        return max(4, min(22, Int((3 + log2(1 + flow) * 2.3).rounded())))
    }

    /// How fast the stream moves, in tiles a second: it speeds up with the engine but settles, so a fast server
    /// doesn't flicker.
    static func speed(_ flow: Double) -> Double {
        guard flow > 0.05 else { return 0 }
        return 0.9 + min(1.8, flow / 80)
    }
}

// MARK: - Prefill helpers

extension CampusScene {
    /// The kind a prefill helper's own building is laid out as.
    static let helperKind = "omlx-helper"

    /// A machine reading the first layers of prompts for one or more models (oMLX's Prefill Accelerator).
    struct HelperSite: Equatable {
        /// "helper|<plot>|<name>": the building's id, and its drawer's.
        var id: String
        var name: String
        /// The plot of the machine it runs on, or empty when that machine isn't on the campus.
        var plot: String
        var helper: PrefillHelper
        /// The models it is paired with.
        var serves: [FacilityState]
    }

    /// A machine name with the case, the punctuation and a home network's suffix taken off, so "Gpu-Box",
    /// "gpu-box.local" and "GPUBOX" are the same machine.
    static func plainName(_ name: String) -> String {
        var name = name.lowercased()
        for suffix in [".local", ".lan", ".home", ".localdomain", ".home.arpa"] where name.hasSuffix(suffix) {
            name.removeLast(suffix.count)
        }
        return String(String.UnicodeScalarView(name.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }

    /// The plot of the machine a helper runs on: the one whose name or address is the helper's name. Never the
    /// model's own machine, and none when no machine on the campus has that name.
    static func helperPlot(_ name: String, besides own: String, in plots: [PlotState]) -> PlotState? {
        let wanted = plainName(name)
        guard !wanted.isEmpty else { return nil }
        let host = { (id: String) in plainName(id.split(separator: ":").first.map(String.init) ?? id) }
        return plots.first { $0.id != own && (plainName($0.name) == wanted || host($0.id) == wanted) }
            ?? plots.first { plot in
                guard plot.id != own else { return false }
                let named = plainName(plot.name)
                return min(named.count, wanted.count) >= 4 && (named.hasPrefix(wanted) || wanted.hasPrefix(named))
            }
    }

    /// Every prefill helper paired with a model on the campus, one per helper and machine.
    static func helperSites(_ campus: CampusState) -> [HelperSite] {
        var sites: [HelperSite] = []
        for facility in campus.facilities {
            guard let helper = facility.helper, !helper.name.isEmpty else { continue }
            let plot = helperPlot(helper.name, besides: facility.machineID, in: campus.plots)?.id ?? ""
            let id = "helper|\(plot)|\(plainName(helper.name))"
            if let index = sites.firstIndex(where: { $0.id == id }) {
                sites[index].serves.append(facility)
                // The one reading a prompt says most about it.
                if helper.reading, !sites[index].helper.reading { sites[index].helper = helper }
            } else {
                sites.append(HelperSite(id: id, name: helper.name, plot: plot, helper: helper, serves: [facility]))
            }
        }
        return sites
    }

    /// The helper as a facility of the machine it runs on, so that machine's plot makes room for it.
    static func helperFacility(_ site: HelperSite, on plot: PlotState, now: Date) -> FacilityState {
        func none<Value>() -> Reading<Value> { .missing(.notApplicable, at: now) }
        var facility = FacilityState(id: site.id, group: site.id, machineID: plot.id, machine: plot.name,
                                     engine: "oMLX prefill helper", kind: helperKind, endpoint: "",
                                     connection: site.helper.isUp && plot.online ? "online" : "offline",
                                     lastSeen: nil, active: none(), desks: none(), waiting: none(), served: none(),
                                     throughput: none(), promptThroughput: none(), memoryGB: none(), contextUsed: none(),
                                     cacheShare: none())
        facility.helper = site.helper
        return facility
    }

    /// What the helper's building says: what it is doing and for which model, with no stream of its own.
    private static func dress(_ building: inout Building, as site: HelperSite) {
        let helper = site.helper
        let models = site.serves.map { $0.modules.first?.model ?? $0.engine }
        let reading = site.serves.first { $0.helper?.reading == true }
        let up = building.art == "helper"
        building.engine = "oMLX helper"
        building.model = "Prefill helper"
        building.state = !up ? "dark" : helper.reading ? "working" : "idle"
        building.tone = !up ? "grey" : helper.reading ? "lime" : "green"
        building.lit = helper.reading ? 1 : up ? 0.45 : 0.12
        building.activityUnknown = false
        building.queue = -1
        building.desks = 0
        building.busy = 0
        building.stream = 0
        building.streamDots = 0
        building.inflowDots = 0
        building.path = []
        building.inPath = []
        let target = reading.map { $0.modules.first?.model ?? $0.engine } ?? models.first ?? ""
        let place = (reading ?? site.serves.first)?.machine ?? ""
        building.line = up ? "oMLX helper · " + (helper.reading ? "reading for \(place)" : helper.stateWords.lowercased())
            : "oMLX helper · \(helper.stateWords.lowercased())"
        building.caption = helper.reading ? "Reading the first layers of a prompt for \(target) on \(place)"
            : "\(helper.stateWords) · paired with \(models.joined(separator: ", "))"
        building.meters = helperMeters(helper, models: models, machine: place)
        building.badges = helper.outOfMemory ? ["Out of memory"] : []
    }

    /// The helper's figures, for its hover card: only what oMLX reports.
    static func helperMeters(_ helper: PrefillHelper, models: [String], machine: String) -> [Meter] {
        func row(_ name: String, _ text: String?, tone: String = "ink", detail: String = "") -> Meter {
            guard let text, !text.isEmpty else {
                return Meter(name: name, text: "—", fill: nil, tone: "grey", known: false, detail: "oMLX doesn't say.")
            }
            return Meter(name: name, text: text, fill: nil, tone: tone, known: true, detail: detail)
        }
        var found = [row("State", helper.stateWords, tone: helper.reading ? "lime" : helper.isUp ? "green" : "amber",
                         detail: helper.reason ?? "From oMLX's prefill helper status."),
                     row("Helps", models.joined(separator: ", "), detail: machine.isEmpty ? "" : "On \(machine)."),
                     row("Graphics", helper.device),
                     row("Joined by", helper.linkName, detail: "How oMLX says the helper reaches the Mac."),
                     row("Layers", helper.held.map { held in helper.used.map { "\($0) of \(held)" } ?? "\(held)" },
                         tone: "lime", detail: "Layers the helper reads; the Mac reads the rest and keeps the cache.")]
        if let speed = helper.lastSpeed, let tokens = helper.lastTokens {
            found.append(row("Last prompt", String(format: "%@ tok · %.0f tok/s", grouped(tokens), speed), tone: "lime",
                             detail: helper.lastLine ?? ""))
        }
        if helper.outOfMemory {
            found.append(row("Memory", "Ran out", tone: "amber", detail: "A prompt went past the helper's graphics memory and was finished on the Mac."))
        }
        return found
    }

    static func grouped(_ count: Int) -> String {
        NumberFormatter.localizedString(from: NSNumber(value: count), number: .decimal)
    }

    /// Lime tiles for every model reading a prompt with its helper right now: from the helper's building along
    /// the roads and the links between machines to the model's door, or in from off the model's machine when
    /// the helper's machine isn't on the campus.
    static func couriers(_ sites: [HelperSite], campus: CampusState, scene: CampusScene) -> [Courier] {
        var found: [Courier] = []
        for site in sites where site.helper.reading {
            for facility in site.serves where facility.helper?.reading == true {
                guard let target = scene.buildings.first(where: { $0.id == facility.id }),
                      let into = scene.plots.firstIndex(where: { $0.id == target.plot }) else { continue }
                let from = scene.buildings.first { $0.id == site.id }
                let start = from.flatMap { building in scene.plots.firstIndex { $0.id == building.plot } }
                var path: [Spot]
                if let from, let start {
                    path = route(from: from, at: start, to: target, at: into, in: scene)
                } else {
                    let plot = scene.plots[into], y = road(of: target)
                    path = [Spot(x: plot.x - 1.4, y: y), Spot(x: door(of: target).x, y: y), door(of: target)]
                }
                let reported = facility.promptThroughput.known ? max(0, facility.promptThroughput.value ?? 0) : 0
                let pace = reported > 0.05 ? reported : site.helper.lastSpeed ?? 0
                let helper = facility.helper ?? site.helper
                let model = facility.modules.first?.model ?? facility.engine
                let away = start.flatMap { index in campus.plots.first { $0.id == scene.plots[index].id }?.name } ?? helper.name
                var rows: [[String]] = []
                if let held = helper.held {
                    rows.append([helper.used.map { "\($0)/\(held)" } ?? "\(held)", "layers read on \(helper.name), the rest on \(facility.machine)"])
                }
                if let device = helper.device, !device.isEmpty { rows.append(["GPU", device]) }
                if reported > 0.05 { rows.append([String(format: "%.0f", reported), "prompt tokens a second, as oMLX reports it"]) }
                if let flows = start.flatMap({ index in campus.plots.first { $0.id == scene.plots[index].id }?.helperFlows }), !flows.isEmpty {
                    let sent = flows.reduce(0) { $0 + $1.sentPerSecond }
                    rows.append([NetworkWords.rate(sent), "sent by the helper now, measured on \(away)"])
                }
                if let tokens = helper.lastTokens, let last = helper.lastSpeed {
                    rows.append([grouped(tokens), String(format: "tokens in the last prompt with it, %.0f tok/s", last)])
                }
                found.append(Courier(id: facility.id, from: from?.id ?? "", path: tidy(path),
                                     dots: pace > 0.05 ? dots(pace) : 10, speed: pace > 0.05 ? speed(pace) : 1.4,
                                     title: "Prefill via \(helper.name)",
                                     sub: "\(away) → \(facility.machine)" + (helper.linkName.map { " · \($0)" } ?? "") + " · \(model)",
                                     rows: rows,
                                     foot: "The helper reads the first layers of each part of the prompt and sends what they made back as it goes; the Mac reads the rest and keeps the whole cache. oMLX doesn't report how long each part took."))
            }
        }
        return found
    }

    // MARK: Tool hosts

    /// The kind a workshop of MCP servers is laid out as.
    static let toolKind = "mcp-tools"

    /// The workshop's id on a plot, and its drawer's.
    static func toolID(_ plot: String) -> String { "tools|\(plot)" }

    /// Whether a building is one that stands where its machine has room rather than being one of the owner's
    /// engines: a prefill helper or a workshop.
    static func standsAlone(_ id: String) -> Bool { id.hasPrefix("helper|") || id.hasPrefix("tools|") }

    /// The workshop as a facility of the machine its servers run on, so that machine's plot makes room for it.
    static func toolFacility(_ site: MCPTools.Site, on plot: PlotState, now: Date) -> FacilityState {
        func none<Value>() -> Reading<Value> { .missing(.notApplicable, at: now) }
        return FacilityState(id: toolID(site.plot), group: toolID(site.plot), machineID: plot.id, machine: plot.name,
                             engine: "MCP servers", kind: toolKind, endpoint: "",
                             connection: plot.online ? "online" : "offline",
                             lastSeen: nil, active: none(), desks: none(), waiting: none(), served: none(),
                             throughput: none(), promptThroughput: none(), memoryGB: none(), contextUsed: none(),
                             cacheShare: none())
    }

    /// "1 min 20 s", "42 s", "0.4 s".
    static func toolTime(_ seconds: Double) -> String {
        if seconds >= 3600 { return String(format: "%.1f h", seconds / 3600) }
        if seconds >= 60 { return "\(Int(seconds) / 60) min \(Int(seconds) % 60) s" }
        return seconds >= 10 ? String(format: "%.0f s", seconds) : String(format: "%.1f s", seconds)
    }

    /// What the workshop says: the servers in it, the calls agents wait on now, and the hour's tool time.
    private static func dress(_ building: inout Building, as site: MCPTools.Site, on plot: PlotState?) {
        let up = building.art == "tools"
        let running = site.running, names = site.servers.map(\.name)
        building.engine = "MCP servers"
        building.model = names.count == 1 ? names[0] : names.count == 2 ? "\(names[0]), \(names[1])" : "\(names[0]) +\(names.count - 1)"
        building.state = !up ? "dark" : running > 0 ? "working" : "idle"
        building.tone = !up ? "grey" : "teal"
        building.lit = running > 0 ? 1 : up ? 0.45 : 0.12
        building.activityUnknown = false
        building.queue = -1
        building.desks = 0
        building.busy = 0
        building.stream = 0
        building.streamDots = 0
        building.inflowDots = 0
        building.path = []
        building.inPath = []
        building.badges = []
        let count = names.count == 1 ? "1 MCP server" : "\(names.count) MCP servers"
        let seconds = site.servers.map(\.seconds).reduce(0, +), runs = site.servers.map(\.runs).reduce(0, +)
        building.line = !up ? "MCP servers · \(plot?.name ?? "the machine") doesn't answer"
            : running > 0 ? "MCP servers · \(running) \(running == 1 ? "call" : "calls") running"
            : runs > 0 ? "MCP servers · \(toolTime(seconds)) in the last hour" : "MCP servers · no calls lately"
        let busy = site.servers.filter { $0.running > 0 }.map(\.name)
        building.caption = running > 0 ? "An agent is waiting on \(busy.joined(separator: ", "))"
            : "\(count) coding agents use on \(plot?.name ?? "this machine")"
        building.meters = site.servers.map { server in
            let text = server.running > 0 ? "\(server.running) running"
                : server.runs > 0 ? "\(server.runs) \(server.runs == 1 ? "call" : "calls") · \(toolTime(server.seconds))" : "no calls"
            var detail = [server.detail, "used by \(server.agents.joined(separator: ", "))"].filter { !$0.isEmpty }.joined(separator: " · ")
            if server.failed > 0 { detail += " · \(server.failed) failed" }
            return Meter(name: server.name, text: text, fill: nil, tone: server.running > 0 ? "teal" : server.failed > 0 ? "amber" : "ink",
                         known: true, detail: detail + ". Calls in the last hour, as the agents reporting to this machine timed them.")
        }
    }

    /// Teal tiles for every MCP server an agent waits on now: from the door of the model on the agent's machine
    /// (the reply that asked for the tool came from there) along the roads to the workshop. When the agent's
    /// machine isn't on the campus, or has no building, they come in from off the workshop's plot.
    static func toolCouriers(_ sites: [MCPTools.Site], campus: CampusState, scene: CampusScene) -> [Courier] {
        var found: [Courier] = []
        for site in sites where site.running > 0 {
            guard let target = scene.buildings.first(where: { $0.id == toolID(site.plot) }), target.art == "tools",
                  let into = scene.plots.firstIndex(where: { $0.id == target.plot }) else { continue }
            let busy = site.servers.filter { $0.running > 0 }
            var origins: [String] = []
            for plot in busy.flatMap(\.from) where !origins.contains(plot) { origins.append(plot) }
            if origins.isEmpty { origins = [""] }
            let host = campus.plots.first { $0.id == site.plot }?.name ?? ""
            for origin in origins {
                let from = scene.buildings.first { $0.plot == origin && !standsAlone($0.id) && $0.state == "working" }
                    ?? scene.buildings.first { $0.plot == origin && !standsAlone($0.id) && $0.art != "dark" }
                let start = from.flatMap { building in scene.plots.firstIndex { $0.id == building.plot } }
                var path: [Spot]
                if let from, let start {
                    path = route(from: from, at: start, to: target, at: into, in: scene)
                } else {
                    let plot = scene.plots[into], y = road(of: target)
                    path = [Spot(x: plot.x - 1.4, y: y), Spot(x: door(of: target).x, y: y), door(of: target)]
                }
                let here = busy.filter { origin.isEmpty || $0.from.contains(origin) }
                let calls = max(1, here.map(\.running).reduce(0, +))
                let away = campus.plots.first { $0.id == origin }?.name ?? ""
                let agents = here.flatMap(\.agents).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                var rows = here.map { ["\($0.running)", "\($0.running == 1 ? "call" : "calls") of \($0.name) running" + ($0.detail.isEmpty ? "" : " · \($0.detail)")] }
                if !agents.isEmpty { rows.append(["by", agents.joined(separator: ", ")]) }
                found.append(Courier(id: "\(target.id)|\(origin)", from: from?.id ?? "", path: tidy(path),
                                     dots: min(12, 3 + 2 * calls), speed: 1.4,
                                     title: calls == 1 ? "A tool call to \(here.first?.name ?? "an MCP server")" : "\(calls) tool calls",
                                     sub: (away.isEmpty || away == host ? "On \(host)" : "\(away) → \(host)"),
                                     rows: rows,
                                     foot: "An agent is waiting on an MCP server here. The tiles show that calls are running, not how much they carry: agents report when a call starts and ends, nothing else.",
                                     tone: "teal", opens: target.id))
            }
        }
        return found
    }

    /// The middle of the road a building's door is on.
    static func road(of building: Building) -> Double { building.labelBelow ? building.lane - 0.2 : building.lane + 0.2 }
    /// Where the tiles go in: beside the stream leaving the door, on the other side from the prompts coming in.
    static func door(of building: Building) -> Spot { Spot(x: building.entry.x + 0.26, y: building.entry.y) }

    /// The middles of a plot's roads across, back to front.
    static func roadsAcross(_ plot: Plot) -> [Double] {
        plot.roads.filter { abs($0.w - plot.width) < 0.01 }.map { $0.y + $0.d / 2 }.sorted()
    }

    /// The plot a plot is linked to: the one it stands behind (odd places) or beside (even places).
    static func linkedTo(_ index: Int) -> Int? { index == 0 ? nil : index % 2 == 1 ? index - 1 : index - 2 }

    /// The way from one building to another: out to its road, along it to the link to the next machine, along
    /// the link, and so on, up to the other building's door.
    static func route(from: Building, at start: Int, to target: Building, at end: Int, in scene: CampusScene) -> [Spot] {
        func chain(_ index: Int) -> [Int] {
            var found = [index]
            while let next = linkedTo(found[found.count - 1]) { found.append(next) }
            return found
        }
        let up = chain(start), down = chain(end)
        guard let common = up.first(where: down.contains), let upTo = up.firstIndex(of: common),
              let downTo = down.firstIndex(of: common) else { return [door(of: from), door(of: target)] }
        let steps = Array(up[...upTo]) + Array(down[..<downTo].reversed())

        var y = road(of: from)
        var path = [door(of: from), Spot(x: door(of: from).x, y: y)]
        for (here, next) in zip(steps, steps.dropFirst()) {
            // The link belongs to whichever of the two stands behind or beside the other.
            let child = linkedTo(here) == next ? here : next
            guard child - 1 < scene.links.count else { continue }
            var points = scene.links[child - 1].points
            if child == here { points.reverse() }
            guard let enter = points.first, let leave = points.last else { continue }
            path.append(Spot(x: enter.x, y: y))
            path += points
            // Where the link meets a road on the far machine: the side road a machine behind is reached by runs
            // down from its last road, the one up the side of the machine in front from its first.
            let far = scene.plots[next], across = roadsAcross(far)
            if child % 2 == 1 {
                y = (child == next ? across.last : across.first) ?? leave.y
            } else {
                y = leave.y
            }
            path.append(Spot(x: leave.x, y: y))
        }
        let goal = door(of: target)
        path.append(Spot(x: goal.x, y: y))
        path.append(Spot(x: goal.x, y: road(of: target)))
        path.append(goal)
        return path
    }

    /// The path without points that repeat the one before.
    static func tidy(_ path: [Spot]) -> [Spot] {
        var kept: [Spot] = []
        for spot in path where kept.last.map({ abs($0.x - spot.x) > 0.001 || abs($0.y - spot.y) > 0.001 }) ?? true {
            kept.append(spot)
        }
        return kept
    }
}

// MARK: - Putting tiles on the screen

/// The isometric view: tiles of the campus to points in the view. Both painters use the same arithmetic, so a
/// building stands in the same place on the Mac and on Linux.
/// How closely the campus is looked at: 1 is the whole campus fitted to the stage, and up to `most` times
/// that. While zoomed in, the campus can be moved (`x`, `y`, in points) as far as keeps the stage covered, so
/// the view never wanders off the edge of the ground. Mac and KDE work it out the same way (CampusPainter.js).
struct CampusZoom: Equatable {
    var scale = 1.0
    var x = 0.0
    var y = 0.0
    static let most = 4.0
    /// One press of a zoom button, and one step of the arrows as a share of the stage.
    static let step = 1.25
    static let nudge = 0.2

    var fitted: Bool { scale <= 1.0001 }

    /// Kept between 1 and `most`, and moved no further than keeps the stage covered by the zoomed campus.
    func clamped(width: Double, height: Double) -> CampusZoom {
        let scale = min(Self.most, max(1, scale))
        let roomX = (scale - 1) * width / 2, roomY = (scale - 1) * height / 2
        return CampusZoom(scale: scale, x: min(roomX, max(-roomX, x)), y: min(roomY, max(-roomY, y)))
    }

    /// Zoomed by a factor about a point of the stage, so what is under the pointer stays under it.
    func zoomed(by factor: Double, around point: (x: Double, y: Double), width: Double, height: Double) -> CampusZoom {
        let to = min(Self.most, max(1, scale * factor))
        let from = (x: point.x - width / 2, y: point.y - height / 2)
        let share = to / scale
        return CampusZoom(scale: to, x: from.x - share * (from.x - x), y: from.y - share * (from.y - y))
            .clamped(width: width, height: height)
    }

    /// Zoomed by a factor about the middle of the stage: the + and − buttons.
    func zoomed(by factor: Double, width: Double, height: Double) -> CampusZoom {
        zoomed(by: factor, around: (width / 2, height / 2), width: width, height: height)
    }

    /// Moved by some points: dragging the ground, or the arrows (a share of the stage each press).
    func panned(_ dx: Double, _ dy: Double, width: Double, height: Double) -> CampusZoom {
        CampusZoom(scale: scale, x: x + dx, y: y + dy).clamped(width: width, height: height)
    }

    /// How far it is zoomed, as the control writes it.
    var words: String { "\(Int((scale * 100).rounded()))%" }
}

struct CampusProjection: Equatable {
    /// How wide one tile is, in points.
    var tile: Double
    var originX: Double
    var originY: Double
    /// The stage the view is drawn on, in points. Labels keep inside it, and keep off `CampusPainter.clear`.
    var width = 0.0
    var height = 0.0
    /// How much of a tile one tile of height is drawn as.
    static let lift = 0.82
    /// A tile is never drawn larger or smaller than this.
    static let most = 40.0
    static let least = 12.0
    /// Room, in tiles, above the highest roof for its label or chip, and below the campus for the plots' names.
    static let above = 1.6
    static let below = 1.6

    /// The view a campus fits into.
    init(scene: CampusScene, width: Double, height: Double, inset: Double = 24) {
        let reach = scene.reach
        let across = max(2, reach.right - reach.left), down = max(1, reach.bottom - reach.top)
        let tall = down + Self.above + Self.below
        let byWidth = (width - inset * 2) / across
        let byHeight = (height - inset * 2) / tall
        tile = max(Self.least, min(Self.most, min(byWidth, byHeight)))
        originX = (width - across * tile) / 2 - reach.left * tile
        originY = max(inset, (height - tall * tile) / 2) + (Self.above - reach.top) * tile
        self.width = width
        self.height = height
    }

    /// The same view looked at through a zoom: everything is `zoom.scale` times larger about the middle of the
    /// stage, then moved by the zoom's pan. The labels and names stay their own size, so zooming in gives them
    /// room. A zoom of 1 with no pan is the view itself.
    func zoomed(_ zoom: CampusZoom) -> CampusProjection {
        var view = self
        let middle = (x: width / 2, y: height / 2)
        view.tile = tile * zoom.scale
        view.originX = middle.x + (originX - middle.x) * zoom.scale + zoom.x
        view.originY = middle.y + (originY - middle.y) * zoom.scale + zoom.y
        return view
    }

    /// How tall the stage should be for a campus this shape at this width, so the view fits the ground
    /// rather than leaving half of it empty.
    static func height(scene: CampusScene, width: Double, inset: Double = 24) -> Double {
        let reach = scene.reach
        let across = max(2, reach.right - reach.left), down = max(1, reach.bottom - reach.top)
        let tile = max(least, min(most, (width - inset * 2) / across))
        return max(320, inset * 2 + (down + above + below) * tile)
    }

    /// The view a stretch of ground fits into, with nothing kept free above or below it: the inside of a
    /// building, whose reach already allows for its walls.
    init(reach: CampusScene.Reach, width: Double, height: Double, inset: Double = 12) {
        let across = max(2, reach.right - reach.left), down = max(1, reach.bottom - reach.top)
        tile = max(Self.least, min((width - inset * 2) / across, (height - inset * 2) / down))
        originX = (width - across * tile) / 2 - reach.left * tile
        originY = (height - down * tile) / 2 - reach.top * tile
        self.width = width
        self.height = height
    }

    func point(_ x: Double, _ y: Double, _ z: Double = 0) -> (x: Double, y: Double) {
        (originX + (x - y) * tile, originY + (x + y) * tile / 2 - z * tile * Self.lift)
    }

    /// The rectangle of the view a box covers, from its lowest corner to its roof (and `extra` above that).
    func bounds(_ block: CampusScene.Block, extra: Double = 0) -> (x0: Double, y0: Double, x1: Double, y1: Double) {
        var found = (x0: Double.infinity, y0: Double.infinity, x1: -Double.infinity, y1: -Double.infinity)
        for z in [0, block.h + extra] {
            for corner in [(block.x, block.y), (block.x + block.w, block.y), (block.x, block.y + block.d),
                           (block.x + block.w, block.y + block.d)] {
                let at = point(corner.0, corner.1, z)
                found = (min(found.x0, at.x), min(found.y0, at.y), max(found.x1, at.x), max(found.y1, at.y))
            }
        }
        return found
    }

    private func holds(_ point: (x: Double, y: Double), _ block: CampusScene.Block, extra: Double = 0) -> Bool {
        let box = bounds(block, extra: extra)
        return point.x >= box.x0 && point.x <= box.x1 && point.y >= box.y0 && point.y <= box.y1
    }

    /// Which building a point in the view is over, nearest the front first, so the hover follows what is drawn
    /// on top.
    func building(at point: (x: Double, y: Double), in scene: CampusScene) -> CampusScene.Building? {
        scene.buildings.sorted { $0.x + $0.y > $1.x + $1.y }.first { building in
            holds(point, building.block, extra: building.art == "desks" ? 0.7 : 0)
        }
    }

    /// The prefill helper's tiles a point in the view is on: within a few points of the road they run along.
    func courier(at point: (x: Double, y: Double), in scene: CampusScene) -> CampusScene.Courier? {
        let reach = max(7, tile * 0.3)
        return scene.couriers.first { courier in
            zip(courier.path, courier.path.dropFirst()).contains { from, to in
                let a = self.point(from.x, from.y), b = self.point(to.x, to.y)
                let dx = b.x - a.x, dy = b.y - a.y, span = dx * dx + dy * dy
                let t = span > 0 ? min(1, max(0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / span)) : 0
                return hypot(point.x - (a.x + t * dx), point.y - (a.y + t * dy)) <= reach
            }
        }
    }

    /// The solar panel or wind turbine a point in the view is over, with what its hover card says: a turbine's
    /// blades or a panel's face, the frontmost first.
    func part(at point: (x: Double, y: Double), in scene: CampusScene) -> (title: String, sub: String)? {
        for plot in scene.plots.reversed() {
            // A coding agent's house, roof and sign included.
            for house in plot.houses.sorted(by: { $0.block.x + $0.block.y > $1.block.x + $1.block.y }) {
                var b = house.glass ?? house.block
                b.h += house.glass == nil ? house.roof : 0
                b.w += house.glass == nil ? 0.5 : 0
                if holds(point, b) { return (house.hover, house.sub) }
            }
            for turbine in plot.turbines.sorted(by: { $0.x + $0.y > $1.x + $1.y }) {
                let hub = self.point(turbine.x, turbine.y, 1.75), foot = self.point(turbine.x, turbine.y)
                let reach = tile * 0.46
                let onBlades = hypot(point.x - hub.x, point.y - hub.y) <= reach
                let onMast = abs(point.x - hub.x) <= 3 && point.y >= hub.y && point.y <= foot.y
                if onBlades || onMast { return (turbine.title, turbine.sub) }
            }
            for panel in plot.panels.sorted(by: { $0.x + $0.y > $1.x + $1.y }) {
                let lift = panel.kind == "V" ? 0.46 : 0.32
                let corners = [self.point(panel.x, panel.y, lift), self.point(panel.x + panel.w, panel.y, lift),
                               self.point(panel.x + panel.w, panel.y + panel.d), self.point(panel.x, panel.y + panel.d)]
                let xs = corners.map(\.x), ys = corners.map(\.y)
                if point.x >= xs.min()!, point.x <= xs.max()!, point.y >= ys.min()!, point.y <= ys.max()! {
                    return (panel.title, panel.sub)
                }
            }
        }
        return nil
    }

    /// Which plot a point in the view is over, when no building is: its tower, or its ground.
    func plot(at point: (x: Double, y: Double), in scene: CampusScene) -> CampusScene.Plot? {
        if let tower = scene.plots.first(where: { plot in plot.towers.contains { holds(point, $0.block) } || holds(point, plot.tower) }) {
            return tower
        }
        return scene.plots.first { plot in
            // The plot's four corners, as a quadrilateral in view points.
            let corners = [self.point(plot.x, plot.y), self.point(plot.x + plot.width, plot.y),
                           self.point(plot.x + plot.width, plot.y + plot.depth), self.point(plot.x, plot.y + plot.depth)]
            var inside = false
            var previous = corners[corners.count - 1]
            for corner in corners {
                if (corner.y > point.y) != (previous.y > point.y) {
                    let across = (previous.x - corner.x) * (point.y - corner.y) / (previous.y - corner.y) + corner.x
                    if point.x < across { inside.toggle() }
                }
                previous = corner
            }
            return inside
        }
    }
}

// MARK: - This machine's scene

extension CampusScene {
    /// The campus as it is now, with Gizmo's line. Built from the store, so the page draws what the recorder
    /// recorded.
    @MainActor static var current: CampusScene { withMechanic(CampusStore.shared.current()) }

    /// The scene for a campus that has already been built, with Gizmo's line on it: the page needs the campus
    /// itself for the drawers, so it builds the scene from the state it already has rather than asking twice.
    @MainActor static func withMechanic(_ campus: CampusState) -> CampusScene {
        let finding = PlacedFinding.all.first { $0.finding.severity >= 2 } ?? PlacedFinding.all.first
        let words: String
        if let finding {
            words = finding.sentence + ". " + finding.finding.fix
        } else if campus.facilities.isEmpty {
            words = "Nobody's home. Start a server and I'll put up a building for it."
        } else if campus.facilities.contains(where: { $0.isWorking }) {
            words = "Everything's running smoothly. I'm just here with my wrench."
        } else {
            words = "All quiet. Nothing to fix."
        }
        return of(campus, mechanic: words)
    }
}
