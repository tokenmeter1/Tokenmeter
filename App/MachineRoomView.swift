import SwiftUI

/// The Machine Room: an isometric campus. A plot is a machine, a building is an engine and the modules inside
/// are its models. What there is to draw comes from `CampusScene`, which decides which parts of a building may
/// be shown; this paints it, animates only what is really happening, and draws nothing while the page is shut.
struct MachineRoomView: View {
    @State private var scene = CampusScene()
    /// Everything there is to say about each building and plot, for the drawer.
    @State private var drawers: [RoomDrawer] = []
    /// The activity feed, newest first.
    @State private var entries: [RoomEvents.Entry] = []
    /// The building or plot whose drawer is open; empty for none.
    @State private var opened = ""
    @State private var hover: Hovered?
    /// Whether the page is the one showing. Nothing is drawn or polled while it isn't.
    @State private var showing = false
    @State private var motion = !Prefs.defaults.bool(forKey: MachineRoomView.stillKey)
    @ObservedObject private var gizmo = GizmoStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let stillKey = "machineRoomStill"
    /// Where the pointer is, and what it is over.
    private enum Hovered: Equatable {
        case building(CampusScene.Building, at: CGPoint)
        case plot(CampusScene.Plot, at: CGPoint)
    }

    private let refresh = Timer.publish(every: 2, on: .main, in: .common).autoconnect()
    private var moving: Bool { motion && !reduceMotion && scene.moving }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                mechanic
                stage
                legend
                feed
                Text(scene.note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: Metrics.column, alignment: .leading)
            .padding(.horizontal, Metrics.gutter)
            .padding(.top, 28)
            .padding(.bottom, 48)
            .frame(maxWidth: .infinity)
        }
        .onReceive(refresh) { _ in if showing { look() } }
        .onAppear { showing = true; look() }
        .onDisappear { showing = false }
    }

    // MARK: The stage

    private var stage: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 18).fill(RoomColors.background)
            GeometryReader { geometry in
                let size = geometry.size
                Group {
                    if moving {
                        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                            canvas(size: size, date: timeline.date)
                        }
                    } else {
                        canvas(size: size, date: Date(timeIntervalSinceReferenceDate: 0))
                    }
                }
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point): follow(point, size: size)
                    case .ended: hover = nil
                    }
                }
                // A click opens the drawer for whatever the pointer is over, and clicking the ground shuts it.
                .onTapGesture { open(what: hover) }
            }
            if scene.buildings.isEmpty {
                Text("No engine is running yet. Add one under Engines and a building goes up for it.")
                    .font(.callout).foregroundStyle(RoomColors.ink.opacity(0.7))
                    .padding(22)
            }
            if opened.isEmpty { hoverCard }
            drawer
            motionButton
        }
        .frame(height: stageHeight)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    /// Tall enough for the campus it holds, so the ground fills the stage instead of floating in it.
    private var stageHeight: Double { CampusProjection.height(scene: scene, width: Metrics.column) }

    private func canvas(size: CGSize, date: Date) -> some View {
        Canvas { context, _ in
            let view = CampusProjection(scene: scene, width: size.width, height: size.height)
            let clock = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
            draw(&context, view: view, clock: moving ? clock : 0)
        }
    }

    private func follow(_ point: CGPoint, size: CGSize) {
        let view = CampusProjection(scene: scene, width: size.width, height: size.height)
        let at = (x: Double(point.x), y: Double(point.y))
        if let building = view.building(at: at, in: scene) {
            hover = .building(building, at: point)
        } else if let plot = view.plot(at: at, in: scene) {
            hover = .plot(plot, at: point)
        } else {
            hover = nil
        }
    }

    private var motionButton: some View {
        VStack {
            HStack {
                Spacer(minLength: 0)
                Button(motion ? "Motion on" : "Motion off") {
                    motion.toggle()
                    Prefs.defaults.set(!motion, forKey: Self.stillKey)
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(RoomColors.surface, in: Capsule())
                .foregroundStyle(RoomColors.ink.opacity(motion ? 0.9 : 0.55))
                .help(reduceMotion ? "Reduce Motion is on in System Settings, so the campus is still." : "Stop everything moving.")
            }
            Spacer(minLength: 0)
        }
        .padding(12)
    }

    // MARK: Gizmo's line, the legend and the hover card

    private var mechanic: some View {
        HStack(spacing: 18) {
            GizmoAvatar(stage: gizmo.ledger.stage, mood: GizmoMood(today: gizmo.today.total, typical: gizmo.typicalDay), accessories: gizmo.outfit)
                .frame(width: 72, height: 72)
            VStack(alignment: .leading, spacing: 4) {
                Text("MACHINE ROOM").font(.caption.weight(.bold)).foregroundStyle(RoomColors.amber)
                Text("“\(scene.mechanic)”").font(.title3).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22).padding(.vertical, 16)
        .background(RoomColors.background, in: RoundedRectangle(cornerRadius: 16))
    }

    private var legend: some View {
        HStack(spacing: 14) {
            ForEach(scene.legend, id: \.label) { item in
                HStack(spacing: 6) {
                    Circle().fill(RoomColors.of(item.tone)).frame(width: 8, height: 8)
                    Text(item.label).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var hoverCard: some View {
        switch hover {
        case .building(let building, let point):
            card(title: building.model, subtitle: "\(building.engine) · \(building.caption)",
                 trouble: building.trouble, meters: building.meters, at: point)
        case .plot(let plot, let point):
            card(title: plot.name, subtitle: plot.detail, trouble: plot.trouble, meters: plot.meters, at: point)
        case nil:
            EmptyView()
        }
    }

    private func card(title: String, subtitle: String, trouble: String, meters: [CampusScene.Meter], at point: CGPoint) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.callout.weight(.semibold)).foregroundStyle(RoomColors.ink)
            if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(RoomColors.ink.opacity(0.7)) }
            if !trouble.isEmpty { Text(trouble).font(.caption.weight(.medium)).foregroundStyle(RoomColors.amber) }
            Divider().overlay(RoomColors.ink.opacity(0.15))
            ForEach(meters, id: \.name) { meter in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(meter.name).font(.caption).foregroundStyle(RoomColors.ink.opacity(0.6))
                        .frame(width: 104, alignment: .leading)
                    Text(meter.text).font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(meter.known ? RoomColors.of(meter.tone) : RoomColors.grey)
                    Spacer(minLength: 0)
                }
                .help(meter.detail)
            }
        }
        .frame(width: 280, alignment: .leading)
        .padding(12)
        .background(RoomColors.surface.opacity(0.97), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(RoomColors.ink.opacity(0.12)))
        .offset(x: min(max(8, point.x + 16), 420), y: max(8, point.y - 40))
        .allowsHitTesting(false)
    }

    private func look() {
        let campus = CampusStore.shared.current()
        let next = CampusScene.withMechanic(campus)
        if next != scene { scene = next }
        let found = RoomDrawers.current(campus)
        if found != drawers { drawers = found }
        let lines = RoomEvents.entries(CampusStore.shared.feed)
        if lines != entries { entries = lines }
        // A building that has gone leaves no drawer behind.
        if !opened.isEmpty, !found.contains(where: { $0.id == opened }) { opened = "" }
    }

    /// Opens the drawer for what the pointer is over, or shuts the open one when the click was on the ground.
    private func open(what: Hovered?) {
        switch what {
        case .building(let building, _): opened = opened == building.id ? "" : building.id
        case .plot(let plot, _): opened = opened == plot.id ? "" : plot.id
        case nil: opened = ""
        }
    }

    // MARK: The drawer

    /// The open drawer, over the right of the stage: everything Tokenmeter knows about one building or one
    /// machine, in the eight sections, each figure with where it came from or why it is missing.
    @ViewBuilder private var drawer: some View {
        if let drawer = drawers.first(where: { $0.id == opened }) {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 0) {
                    drawerHead(drawer)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(drawer.sections) { section in
                                drawerSection(section)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 16)
                    }
                }
                .frame(width: 360)
                .background(RoomColors.surface.opacity(0.98))
                .overlay(alignment: .leading) { Rectangle().fill(RoomColors.ink.opacity(0.12)).frame(width: 1) }
            }
            .padding(.top, 44)
            .transition(.move(edge: .trailing))
        }
    }

    private func drawerHead(_ drawer: RoomDrawer) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().fill(RoomColors.of(drawer.tone)).frame(width: 9, height: 9)
                Text(drawer.title).font(.headline).foregroundStyle(RoomColors.ink)
                Spacer(minLength: 0)
                Button {
                    opened = ""
                } label: {
                    Image(systemName: "xmark").font(.caption.weight(.bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(RoomColors.ink.opacity(0.6))
                .help("Shut the drawer")
            }
            if !drawer.subtitle.isEmpty {
                Text(drawer.subtitle).font(.caption).foregroundStyle(RoomColors.ink.opacity(0.6))
            }
            Text(drawer.state).font(.caption.weight(.medium)).foregroundStyle(RoomColors.of(drawer.tone))
            if !drawer.badges.isEmpty {
                HStack(spacing: 6) {
                    ForEach(drawer.badges, id: \.self) { badge in
                        Text(badge).font(.caption2.weight(.medium))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(RoomColors.blue.opacity(0.18), in: Capsule())
                            .foregroundStyle(RoomColors.blue)
                    }
                }
            }
            if !drawer.trouble.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(drawer.trouble).font(.caption.weight(.semibold)).foregroundStyle(RoomColors.amber)
                    if !drawer.advice.isEmpty {
                        Text(drawer.advice).font(.caption2).foregroundStyle(RoomColors.ink.opacity(0.75))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoomColors.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(14)
    }

    private func drawerSection(_ section: DrawerSection) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(section.title.uppercased()).font(.caption2.weight(.bold))
                .foregroundStyle(RoomColors.ink.opacity(0.45))
            if !section.note.isEmpty {
                Text(section.note).font(.caption2).foregroundStyle(RoomColors.ink.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if section.rows.isEmpty {
                Text(section.empty).font(.caption2).foregroundStyle(RoomColors.grey)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(section.rows.enumerated()), id: \.offset) { _, row in
                drawerRow(row)
            }
        }
    }

    private func drawerRow(_ row: DrawerRow) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(row.name).font(.caption).foregroundStyle(RoomColors.ink.opacity(0.6))
                .frame(width: 128, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(row.text).font(.caption.weight(.medium))
                        .foregroundStyle(row.known ? RoomColors.of(row.tone) : RoomColors.grey)
                        .fixedSize(horizontal: false, vertical: true)
                    if !row.pill.isEmpty {
                        Text(row.pill).font(.caption2)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(RoomColors.of(row.tone).opacity(0.16), in: Capsule())
                            .foregroundStyle(RoomColors.of(row.tone))
                    }
                }
                if !row.detail.isEmpty {
                    Text(row.detail).font(.caption2).foregroundStyle(RoomColors.ink.opacity(0.42))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { if !row.opens.isEmpty { opened = row.opens } }
    }

    // MARK: The activity feed

    /// What just happened, newest first: the same events that move the campus, in words. Clicking a line opens
    /// the drawer of the building it happened at.
    @ViewBuilder private var feed: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("WHAT JUST HAPPENED").font(.caption.weight(.bold)).foregroundStyle(RoomColors.ink.opacity(0.5))
            if entries.isEmpty {
                Text("Nothing yet. A request starting, a queue forming, a model loading or a server going quiet all turn up here.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(entries) { entry in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(entry.time).font(.caption2.monospacedDigit()).foregroundStyle(RoomColors.ink.opacity(0.4))
                    Circle().fill(RoomColors.of(entry.tone)).frame(width: 7, height: 7)
                    Text(entry.text).font(.caption).foregroundStyle(RoomColors.ink.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    let id = entry.facility.isEmpty ? entry.machineID : entry.facility
                    if drawers.contains(where: { $0.id == id }) { opened = id }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoomColors.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: Painting the campus

    /// The building the pointer is over, if any.
    private var hoveredID: String {
        if case .building(let building, _) = hover { return building.id }
        return ""
    }

    private func draw(_ context: inout GraphicsContext, view: CampusProjection, clock: Double) {
        for plot in scene.plots.sorted(by: { $0.x + $0.y < $1.x + $1.y }) {
            draw(plot: plot, &context, view: view)
        }
        let order = scene.buildings.sorted { $0.x + $0.y < $1.x + $1.y }
        for building in order { draw(building: building, &context, view: view, clock: clock) }
        // Every label after every building, so a name is never hidden behind the roof in front of it.
        for plot in scene.plots { label(plot: plot, &context, view: view) }
        for building in order { label(building: building, &context, view: view, clock: clock) }
    }

    private func point(_ view: CampusProjection, _ x: Double, _ y: Double, _ z: Double = 0) -> CGPoint {
        let found = view.point(x, y, z)
        return CGPoint(x: found.x, y: found.y)
    }

    /// One machine's ground.
    private func draw(plot: CampusScene.Plot, _ context: inout GraphicsContext, view: CampusProjection) {
        var ground = Path()
        ground.move(to: point(view, plot.x, plot.y))
        ground.addLine(to: point(view, plot.x + plot.width, plot.y))
        ground.addLine(to: point(view, plot.x + plot.width, plot.y + plot.depth))
        ground.addLine(to: point(view, plot.x, plot.y + plot.depth))
        ground.closeSubpath()
        let tone = RoomColors.of(plot.tone)
        context.fill(ground, with: .color(RoomColors.surface.opacity(plot.online ? 0.9 : 0.55)))
        context.stroke(ground, with: .color(tone.opacity(plot.online ? 0.55 : 0.3)),
                       style: StrokeStyle(lineWidth: 1.5, dash: plot.online ? [] : [5, 4]))
        // The machine whose drawer is open.
        if plot.id == opened {
            context.stroke(ground, with: .color(RoomColors.ink.opacity(0.6)), lineWidth: 2.5)
        }
    }

    /// A machine's name and figures, on the ground in front of its plot (or behind it, for a plot in the far
    /// row), where no building stands.
    private func label(plot: CampusScene.Plot, _ context: inout GraphicsContext, view: CampusProjection) {
        // Under the plot's lowest corner for a near plot, above its highest for a far one: the one piece of
        // ground outside the plot where nothing is ever built.
        let corner = plot.labelAhead ? point(view, plot.x + plot.width, plot.y + plot.depth)
            : point(view, plot.x, plot.y)
        var lines: [(String, Color)] = []
        var name = plot.name
        if !plot.detail.isEmpty { name += " · \(plot.detail)" }
        lines.append((name, RoomColors.ink.opacity(0.85)))
        var figures = plot.meters.filter(\.known).map { "\($0.name) \($0.text)" }.joined(separator: "  ·  ")
        if !plot.online { figures = "Not answering" }
        if !figures.isEmpty { lines.append((figures, RoomColors.ink.opacity(0.5))) }
        if !plot.trouble.isEmpty { lines.append((plot.trouble, RoomColors.of(plot.tone))) }
        for (index, line) in (plot.labelAhead ? lines : lines.reversed()).enumerated() {
            let step = Double(index) * 15 + 8
            let at = CGPoint(x: corner.x, y: plot.labelAhead ? corner.y + step : corner.y - step)
            let text = Text(line.0).font(index == 0 ? .caption.weight(.semibold) : .caption2).foregroundColor(line.1)
            context.draw(text, at: at, anchor: plot.labelAhead ? .top : .bottom)
        }
    }

    /// One engine's building: a block as tall as the requests it serves at once, its desks in front of it, the
    /// queue at the gate and the tokens it writes leaving along the ground.
    private func draw(building: CampusScene.Building, _ context: inout GraphicsContext, view: CampusProjection, clock: Double) {
        let tone = RoomColors.of(building.tone)
        let half = building.footprint / 2
        let height = Double(building.storeys) * CampusProjection.storey
        let x = building.x, y = building.y

        func corner(_ dx: Double, _ dy: Double, _ z: Double = 0) -> CGPoint { point(view, x + dx, y + dy, z) }

        // The two walls that face the viewer, then the roof.
        var right = Path()
        right.move(to: corner(half, -half))
        right.addLine(to: corner(half, half))
        right.addLine(to: corner(half, half, height))
        right.addLine(to: corner(half, -half, height))
        right.closeSubpath()
        var left = Path()
        left.move(to: corner(-half, half))
        left.addLine(to: corner(half, half))
        left.addLine(to: corner(half, half, height))
        left.addLine(to: corner(-half, half, height))
        left.closeSubpath()
        var roof = Path()
        roof.move(to: corner(-half, -half, height))
        roof.addLine(to: corner(half, -half, height))
        roof.addLine(to: corner(half, half, height))
        roof.addLine(to: corner(-half, half, height))
        roof.closeSubpath()

        // The building whose drawer is open stands in a ring on the ground, so the drawer is clearly about it.
        if building.id == opened {
            var ring = Path()
            let edge = half + 0.55
            ring.move(to: corner(-edge, -edge))
            ring.addLine(to: corner(edge, -edge))
            ring.addLine(to: corner(edge, edge))
            ring.addLine(to: corner(-edge, edge))
            ring.closeSubpath()
            context.fill(ring, with: .color(RoomColors.ink.opacity(0.07)))
            context.stroke(ring, with: .color(RoomColors.ink.opacity(0.55)),
                           style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        }

        let lit = building.state == "loading" && clock > 0
            ? 0.4 + 0.35 * (0.5 + 0.5 * sin(clock * 3)) : building.lit
        context.fill(left, with: .color(RoomColors.surface.opacity(0.95)))
        context.fill(right, with: .color(RoomColors.surface.opacity(0.78)))
        context.fill(roof, with: .color(tone.opacity(0.18 + 0.5 * lit)))
        for wall in [left, right] {
            context.stroke(wall, with: .color(tone.opacity(building.state == "dark" ? 0.35 : 0.8)), lineWidth: 1.2)
        }
        context.stroke(roof, with: .color(tone.opacity(0.9)), lineWidth: 1.2)

        // Windows: one row per storey, lit as much as the building is working.
        for storey in 0..<building.storeys {
            let z = height * (Double(storey) + 0.55) / Double(building.storeys)
            for across in stride(from: -half + 0.25, through: half - 0.25, by: 0.45) {
                let at = corner(half, across, z)
                let rect = CGRect(x: at.x - 2, y: at.y - 3.4, width: 4, height: 5)
                context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(tone.opacity(0.25 + 0.6 * lit)))
            }
        }

        // The desks, in front of the building: a filled pip for each request being answered, an outlined one
        // for a desk standing empty. A building whose engine never says how many it serves at once has none.
        if building.desks > 0 {
            let start = -half + 0.1, step = min(0.34, (building.footprint - 0.2) / Double(max(1, building.desks)))
            for desk in 0..<building.desks {
                let at = corner(start + Double(desk) * step, half + 0.45)
                let busy = desk < building.busy
                let rect = CGRect(x: at.x - 4, y: at.y - 2.8, width: 8, height: 5.6)
                let shape = Path(roundedRect: rect, cornerRadius: 1.5)
                if busy {
                    context.fill(shape, with: .color(RoomColors.violet))
                } else {
                    context.fill(shape, with: .color(RoomColors.ink.opacity(0.10)))
                    context.stroke(shape, with: .color(RoomColors.ink.opacity(0.42)), lineWidth: 1)
                }
            }
        } else if building.activityUnknown {
            // The engine says a model is loaded and nothing about the work on it: say so rather than draw
            // empty desks that would read as "nothing is happening".
            let at = corner(0, half + 0.5)
            context.draw(Text("activity not reported").font(.caption2).foregroundColor(RoomColors.grey),
                         at: at, anchor: .top)
        }

        // The queue at the gate: a parcel for each request waiting, and a count when they don't all fit.
        if building.queue > 0 {
            let shown = min(building.queue, CampusScene.mostParcels)
            for place in 0..<shown {
                let wobble = clock > 0 ? sin(clock * 2.5 + Double(place)) * 0.02 : 0
                let at = corner(-half - 0.35 - Double(place) * 0.3 + wobble, half + 0.1)
                parcel(&context, at: at, color: RoomColors.amber)
            }
            if building.queue > shown {
                let at = corner(-half - 0.35 - Double(shown) * 0.3, half + 0.1)
                context.draw(Text("+\(building.queue - shown)").font(.caption2.weight(.bold)).foregroundColor(RoomColors.amber),
                             at: CGPoint(x: at.x - 6, y: at.y), anchor: .trailing)
            }
        }

        // The tokens being written: dots leaving along the ground to the right.
        if building.streamDots > 0 {
            let span = 1.9
            for dot in 0..<building.streamDots {
                let along = clock > 0
                    ? (clock * building.streamSpeed / span + Double(dot) / Double(building.streamDots)).truncatingRemainder(dividingBy: 1)
                    : Double(dot) / Double(building.streamDots)
                let at = corner(half + 0.25 + along * span, -half + 0.3)
                let fade = min(1, (1 - along) * 2.5)
                context.fill(Path(ellipseIn: CGRect(x: at.x - 2.2, y: at.y - 2.2, width: 4.4, height: 4.4)),
                             with: .color(RoomColors.blue.opacity(fade)))
            }
        }

    }

    /// A building's name, its one line, its chips and the Doctor's mark, painted after every building.
    private func label(building: CampusScene.Building, _ context: inout GraphicsContext, view: CampusProjection, clock: Double) {
        let half = building.footprint / 2
        let height = Double(building.storeys) * CampusProjection.storey
        func corner(_ dx: Double, _ dy: Double, _ z: Double = 0) -> CGPoint { point(view, building.x + dx, building.y + dy, z) }

        // Above the roof: the ground in front of a building holds its desks, its queue and often the roof of
        // the building in front, while the air above it is almost always empty.
        let at = corner(0, 0, height + 0.3)
        let name = context.resolve(Text(building.model).font(.caption.weight(.semibold))
            .foregroundColor(building.state == "dark" ? RoomColors.grey : RoomColors.ink))
        let size = name.measure(in: CGSize(width: 260, height: 40))
        // A plate behind the name, so a label that lands on a roof is still readable.
        let plate = CGRect(x: at.x - size.width / 2 - 5, y: at.y - size.height - 3, width: size.width + 10, height: size.height + 3)
        context.fill(Path(roundedRect: plate, cornerRadius: 4), with: .color(RoomColors.background.opacity(0.82)))
        context.draw(name, at: at, anchor: .bottom)
        // The figures belong to the pointer, and to the building whose drawer is open: spelling them out under
        // every building at once would bury the campus in text.
        let spelled = building.id == hoveredID || building.id == opened
        if spelled {
            let caption = context.resolve(Text("\(building.engine) · \(building.caption)").font(.caption2)
                .foregroundColor(RoomColors.ink.opacity(0.75)))
            let captionSize = caption.measure(in: CGSize(width: 320, height: 40))
            let over = CGPoint(x: at.x, y: at.y - size.height - 5)
            let back = CGRect(x: over.x - captionSize.width / 2 - 5, y: over.y - captionSize.height - 3,
                              width: captionSize.width + 10, height: captionSize.height + 3)
            context.fill(Path(roundedRect: back, cornerRadius: 4), with: .color(RoomColors.background.opacity(0.82)))
            context.draw(caption, at: over, anchor: .bottom)
        }

        var above = CGPoint(x: at.x, y: at.y - size.height - (spelled ? 34 : 14))
        for badge in building.badges {
            context.draw(Text(badge).font(.caption2.weight(.medium)).foregroundColor(RoomColors.blue),
                         at: above, anchor: .center)
            above.y -= 13
        }
        if !building.trouble.isEmpty {
            let radius = 8 + (clock > 0 ? sin(clock * 4) * 0.7 : 0)
            let mark = corner(-half, -half, height + 0.2)
            context.fill(Path(ellipseIn: CGRect(x: mark.x - radius, y: mark.y - radius, width: radius * 2, height: radius * 2)),
                         with: .color(RoomColors.of(building.tone)))
            context.draw(Text("!").font(.caption.weight(.bold)).foregroundColor(RoomColors.background), at: mark)
        }
    }

    /// A parcel: a small box with a band across it.
    private func parcel(_ context: inout GraphicsContext, at point: CGPoint, color: Color) {
        let rect = CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10)
        context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(color))
        var band = Path()
        band.move(to: CGPoint(x: rect.minX, y: point.y))
        band.addLine(to: CGPoint(x: rect.maxX, y: point.y))
        context.stroke(band, with: .color(RoomColors.background.opacity(0.5)), lineWidth: 1)
    }
}

/// The Machine Room's palette as SwiftUI colours. The room is always dark, whatever the system theme, because
/// the campus is lit from inside.
enum RoomColors {
    static let background = color(RoomPalette.background)
    static let surface = color(RoomPalette.surface)
    static let violet = color(RoomPalette.violet)
    static let blue = color(RoomPalette.blue)
    static let green = color(RoomPalette.green)
    static let amber = color(RoomPalette.amber)
    static let red = color(RoomPalette.red)
    static let grey = color(RoomPalette.grey)
    static let ink = color(RoomPalette.ink)

    /// The colour a tone name stands for, as the scene names it.
    static func of(_ tone: String) -> Color { color(RoomPalette.color(tone)) }

    /// A "#rrggbb" string as a colour.
    static func color(_ hex: String) -> Color {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        let value = UInt32(digits, radix: 16) ?? 0
        return Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }
}
