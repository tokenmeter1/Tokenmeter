import Foundation

/// The Machine Room's colours. State, never engine kind: violet is a request being answered, blue is data or a
/// model loading, green is healthy and quiet, amber wants attention, red is serious, grey is not running. Hex
/// strings, because the same scene is drawn by SwiftUI on the Mac and by a QML canvas on Linux.
enum RoomPalette {
    static let background = "#101522"
    static let surface = "#1A2334"
    static let violet = "#9675FF"
    static let blue = "#48B8FF"
    static let green = "#42D6A4"
    static let amber = "#FFB45C"
    static let red = "#FF6378"
    static let grey = "#6C7A94"
    static let ink = "#E8EDF7"

    /// The colour a tone name stands for.
    static func color(_ tone: String) -> String {
        switch tone {
        case "violet": return violet
        case "blue": return blue
        case "green": return green
        case "amber": return amber
        case "red": return red
        case "ink": return ink
        case "surface": return surface
        default: return grey
        }
    }
}

/// Everything the Machine Room has to draw, with nothing left to either painter to decide: where each plot and
/// building stands (in tiles of the isometric grid), which parts of a building may be shown, what each label
/// says and where it goes. The Mac app reads it in process; the KDE app gets it as JSON. Neither invents a
/// part: a building without a desk count simply has no desks.
struct CampusScene: Encodable, Equatable {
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

    /// One machine: the ground its engines stand on.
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
        /// Whether the plot's name goes in front of it (a plot in the near row) or behind it.
        var labelAhead: Bool
        var meters: [Meter]
    }

    /// One engine: a facility on its machine's plot.
    struct Building: Encodable, Equatable, Identifiable {
        var id: String
        var plot: String
        var engine: String
        /// The model it runs, or the models when it holds several ("qwen3 +2").
        var model: String
        /// "2 of 4 desks · 3 waiting · 48 tok/s", with only the parts the engine reports.
        var caption: String
        /// Where it stands, in tiles: the middle of its footprint.
        var x: Double
        var y: Double
        var footprint: Double
        /// How tall it is drawn, 1 to 4, by how many requests the engine serves at once.
        var storeys: Int
        /// "working", "idle", "loading", "dark" or "failed".
        var state: String
        /// How much of the concept's four modes can be drawn: "full", "flow", "loaded", "loading" or "dark".
        var mode: String
        var tone: String
        /// Desks to draw, and how many are taken. Zero desks means the engine never says how many it serves at
        /// once, so no desks are drawn at all.
        var desks: Int
        var busy: Int
        /// Requests waiting at the gate; -1 when the engine doesn't report a queue, so none is drawn.
        var queue: Int
        /// Tokens per second leaving the building; 0 draws no stream.
        var stream: Double
        /// How many dots the stream has, and how fast they move (tiles a second).
        var streamDots: Int
        var streamSpeed: Double
        /// How lit the windows are, 0 to 1.
        var lit: Double
        /// True when the engine says a model is loaded but nothing about the work on it: the building shows a
        /// "can't see inside" mark instead of empty desks.
        var activityUnknown: Bool
        /// Whether the building's label goes below it (near row) or above it.
        var labelBelow: Bool
        var trouble: String
        /// Short chips above the roof: "Loading", "Hot", "Needs a key".
        var badges: [String]
        /// The lines the hover card shows, after the name and caption.
        var meters: [Meter]
    }

    struct LegendItem: Encodable, Equatable {
        var tone: String
        var label: String
    }

    var plots: [Plot] = []
    var buildings: [Building] = []
    var legend: [LegendItem] = []
    /// What Gizmo says: the most serious finding and its fix, or that all is well.
    var mechanic = ""
    var note = Facility.about
    /// The campus's size in tiles, so a painter can fit it to the view.
    var tilesWide = 1.0
    var tilesDeep = 1.0
    /// Whether anything is moving: a painter with nothing to animate can stop its clock.
    var moving = false

    static let legendItems = [LegendItem(tone: "violet", label: "Answering now"),
                              LegendItem(tone: "green", label: "Healthy, nothing asked"),
                              LegendItem(tone: "blue", label: "Loading a model"),
                              LegendItem(tone: "amber", label: "Wants attention"),
                              LegendItem(tone: "red", label: "Serious"),
                              LegendItem(tone: "grey", label: "Not running")]

    /// Desks drawn at most; a building with more says the real number in its caption.
    static let mostDesks = 12
    /// Parcels drawn at the gate at most; the rest are a "+3".
    static let mostParcels = 5
}

// MARK: - Laying the campus out

extension CampusScene {
    /// The scene for a campus. The layout is worked out here, once, so both painters draw the same place and a
    /// building keeps its spot between polls.
    static func of(_ campus: CampusState, mechanic: String = "") -> CampusScene {
        var scene = CampusScene()
        scene.mechanic = mechanic
        scene.legend = legendItems

        // Each plot is as big as it needs to be for its buildings: three to a row, three tiles each.
        let spacing = 3.4, margin = 1.6
        var sizes: [(plot: PlotState, facilities: [FacilityState], columns: Int, rows: Int, width: Double, depth: Double)] = []
        for plot in campus.plots {
            let facilities = campus.facilities(on: plot.id)
            let columns = max(1, min(3, Int(Double(facilities.count).squareRoot().rounded(.up))))
            let rows = max(1, (facilities.count + columns - 1) / columns)
            sizes.append((plot, facilities, columns, rows,
                          Double(columns) * spacing + margin * 2, Double(rows) * spacing + margin * 2))
        }

        // Plots stand two to a row, so there is a near row whose labels go in front and a far row whose labels
        // go behind. The machine itself is always first.
        let perRow = sizes.count > 4 ? 3 : 2
        var rowDepths: [Double] = []
        for (index, size) in sizes.enumerated() {
            let row = index / perRow
            if rowDepths.count <= row { rowDepths.append(0) }
            rowDepths[row] = max(rowDepths[row], size.depth)
        }
        var rowOrigins: [Double] = []
        var depthSoFar = 0.0
        for depth in rowDepths {
            rowOrigins.append(depthSoFar)
            depthSoFar += depth + 2
        }

        var widthSoFar: [Int: Double] = [:]
        for (index, size) in sizes.enumerated() {
            let row = index / perRow
            let x = widthSoFar[row] ?? 0
            widthSoFar[row] = x + size.width + 2
            let y = rowOrigins[row]
            let nearRow = row == rowDepths.count - 1

            var plot = Plot(id: size.plot.id, name: size.plot.remote ? size.plot.name : "This machine · \(size.plot.name)",
                            detail: size.plot.chip ?? "", x: x, y: y, width: size.width, depth: size.depth,
                            remote: size.plot.remote, online: size.plot.online,
                            state: state(of: size.plot), tone: "grey", trouble: size.plot.trouble,
                            labelAhead: nearRow, meters: meters(of: size.plot))
            plot.tone = tone(forState: plot.state)
            scene.plots.append(plot)

            for (place, facility) in size.facilities.enumerated() {
                let column = place % size.columns, buildingRow = place / size.columns
                let bx = x + margin + Double(column) * spacing + spacing / 2
                let by = y + margin + Double(buildingRow) * spacing + spacing / 2
                scene.buildings.append(building(facility, at: (bx, by), labelBelow: true))
            }
            scene.tilesWide = max(scene.tilesWide, x + size.width)
            scene.tilesDeep = max(scene.tilesDeep, y + size.depth)
        }
        scene.moving = scene.buildings.contains { $0.state == "working" || $0.state == "loading" || $0.queue > 0 }
        return scene
    }

    private static func state(of plot: PlotState) -> String {
        guard plot.online else { return "dark" }
        if plot.severity >= 3 || plot.throttling { return "critical" }
        return plot.severity >= 2 ? "warning" : plot.severity >= 1 ? "warning" : "healthy"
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

    /// A machine's panel: load, memory, power and heat, each with the dash where the machine says nothing.
    private static func meters(of plot: PlotState) -> [Meter] {
        [meter("GPU", plot.gpuPercent, tone: "blue", fill: { $0 / 100 }) { percent in "\(Int(percent.rounded()))%" },
         meter("Memory", plot.memoryUsedShare, tone: "violet", fill: { $0 }) { share in "\(Int((share * 100).rounded()))% in use" },
         meter("Power", plot.watts, tone: "amber", fill: nil) { watts in "\(Int(watts.rounded())) W" },
         meter("Hottest", plot.hottestCelsius, tone: "red", fill: nil) { degrees in "\(Int(degrees.rounded()))°C" }]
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

    /// One engine's building: how tall it stands, which parts it may show and what its label says.
    private static func building(_ facility: FacilityState, at place: (x: Double, y: Double), labelBelow: Bool) -> Building {
        let mode = facility.mode
        let desks = facility.desks.known ? min(facility.desks.value ?? 0, mostDesks) : 0
        let active = facility.active.known ? max(0, facility.active.value ?? 0) : 0
        let flow = facility.throughput.known ? max(0, facility.throughput.value ?? 0) : 0
        // An engine that counts nothing is working whenever tokens flow, and that is all the room claims.
        let working = facility.isUp && (active > 0 || flow > 0.05)
        let state = !facility.isUp ? (facility.connection == "failed" ? "failed" : facility.connection == "loading" ? "loading" : "dark")
            : facility.severity >= 3 ? "failed" : working ? "working" : "idle"
        var tone = tone(forState: state)
        if facility.isUp, facility.severity >= 2 { tone = "amber" }
        if facility.severity >= 3 { tone = "red" }

        let models = facility.modules.map(\.model)
        let model = models.isEmpty ? facility.engine
            : models.count == 1 ? models[0] : "\(models[0]) +\(models.count - 1)"

        var badges: [String] = []
        if facility.connection == "loading" { badges.append("Loading") }
        if facility.connection == "failed" { badges.append("Failed") }
        if let warning = facility.warning, warning.lowercased().contains("key") { badges.append("Wants a key") }

        return Building(id: facility.id, plot: facility.machineID, engine: facility.engine, model: model,
                        caption: caption(facility, desks: desks, active: active, flow: flow),
                        x: place.x, y: place.y, footprint: 1.6,
                        storeys: max(1, min(4, 1 + (desks > 0 ? (desks - 1) / 3 : models.count - 1))),
                        state: state, mode: mode, tone: tone,
                        desks: desks, busy: min(active, max(desks, active)),
                        queue: facility.waiting.known ? max(0, facility.waiting.value ?? 0) : -1,
                        stream: flow, streamDots: dots(flow), streamSpeed: speed(flow),
                        lit: state == "working" ? 1 : state == "idle" ? 0.45 : state == "loading" ? 0.6 : 0.12,
                        activityUnknown: mode == "loaded" && facility.isUp, labelBelow: labelBelow,
                        trouble: facility.trouble, badges: badges, meters: meters(of: facility))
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
        return found
    }

    /// Dots on the stream: more of them the faster the engine writes, but never a crowd.
    static func dots(_ flow: Double) -> Int {
        guard flow > 0.05 else { return 0 }
        return max(2, min(8, Int((log(flow + 1) * 1.6).rounded())))
    }

    /// How fast the stream moves, in tiles a second: it speeds up with the engine but settles, so a fast server
    /// doesn't flicker.
    static func speed(_ flow: Double) -> Double {
        guard flow > 0.05 else { return 0 }
        return 0.5 + min(1.4, flow / 70)
    }
}

// MARK: - Putting tiles on the screen

/// The isometric view: tiles of the campus to points in the view. Both painters use the same arithmetic, so a
/// building stands in the same place on the Mac and on Linux.
struct CampusProjection: Equatable {
    /// How wide one tile is, in points.
    var tile: Double
    var originX: Double
    var originY: Double
    /// How tall one storey stands, as a share of a tile.
    static let storey = 0.62
    /// The height of the flat ground, so a tile's top face is drawn a little above its plot.
    static let lift = 0.82

    /// The view a campus fits into, with room for labels at the top and bottom.
    init(scene: CampusScene, width: Double, height: Double, inset: Double = 30) {
        let wide = max(1, scene.tilesWide), deep = max(1, scene.tilesDeep)
        // The widest point is the far corner; the tallest is the ground's depth plus the tallest building.
        let spanX = wide + deep, spanY = (wide + deep) / 2 + 3.6
        let byWidth = (width - inset * 2) / max(1, spanX)
        let byHeight = (height - inset * 2) / max(1, spanY)
        tile = max(16, min(52, min(byWidth, byHeight)))
        originX = width / 2 + (deep - wide) * tile / 2
        originY = inset + 1.8 * tile
    }

    /// How tall the stage should be for a campus this shape at this width, so the view fits the ground
    /// rather than leaving half of it empty.
    static func height(scene: CampusScene, width: Double, inset: Double = 30) -> Double {
        let wide = max(1, scene.tilesWide), deep = max(1, scene.tilesDeep)
        let tile = max(16, min(52, (width - inset * 2) / max(1, wide + deep)))
        return min(640, max(280, inset * 2 + ((wide + deep) / 2 + 3.6) * tile))
    }

    func point(_ x: Double, _ y: Double, _ z: Double = 0) -> (x: Double, y: Double) {
        (originX + (x - y) * tile, originY + (x + y) * tile / 2 - z * tile * Self.lift)
    }

    /// Which building a point in the view is over, nearest the front first, so the hover follows what is drawn
    /// on top.
    func building(at point: (x: Double, y: Double), in scene: CampusScene) -> CampusScene.Building? {
        scene.buildings.sorted { $0.x + $0.y > $1.x + $1.y }.first { building in
            let base = self.point(building.x, building.y)
            let half = building.footprint * tile
            let top = Double(building.storeys) * Self.storey * tile * Self.lift
            return abs(point.x - base.x) <= half && point.y <= base.y + half / 2 && point.y >= base.y - top - half / 2
        }
    }

    /// Which plot a point in the view is over, when no building is.
    func plot(at point: (x: Double, y: Double), in scene: CampusScene) -> CampusScene.Plot? {
        scene.plots.first { plot in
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
