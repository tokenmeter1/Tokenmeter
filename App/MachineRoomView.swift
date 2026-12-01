import SwiftUI
import Combine

/// The Machine Room: an isometric campus. A plot is a machine, with a tower that is the machine itself; a
/// building is one model on one engine. What there is to draw comes from `CampusScene`, which decides which
/// parts of a building may be shown, and `CampusPainter` turns it into strokes; this lays the room out around
/// the campus, carries the strokes out, and draws nothing while the page is shut. A double-click on a building
/// goes inside it (`RoomInside`), and the Activity lens shows the same state as lanes (`RoomLane`). The Topology
/// lens is in TopologyView.swift and the Performance lens in RoomLensViews.swift.
struct MachineRoomView: View {
    @State private var scene = CampusScene()
    /// Everything there is to say about each building and plot, for the drawer.
    @State private var drawers: [RoomDrawer] = []
    /// The activity feed, newest first.
    @State private var entries: [RoomEvents.Entry] = []
    /// The building or plot whose drawer is open; empty for none.
    @State private var opened = ""
    @State private var hover: Hovered?
    /// The inside of every building, and the Activity lens's lanes.
    @State private var insides: [RoomInside] = []
    @State private var lanes: [RoomLane] = []
    /// The Performance lens.
    @State private var measures = RoomMeasures()
    /// Which lens is showing: "campus", "activity", "topology" or "performance".
    @State private var lens = "campus"
    /// The campus as Work (requests, prompts, generation, tool waits) or as Wire (what the network carried).
    @State private var wire = false
    /// The building whose inside is showing; empty for the campus.
    @State private var inside = ""
    /// The desk Gizmo was sent to inside a building; nil while it makes its own rounds.
    @State private var pinned: Int?
    /// Gizmo's rounds on the campus. A click on Gizmo stops it for a moment while it gives the Doctor's
    /// finding: `guideHeld` is when it stopped, `guideUntil` when it walks on, and `guideLag` how long it has
    /// stood still before, so it carries on from where it was. All on the page's clock.
    @State private var guideHeld = 0.0
    @State private var guideUntil = 0.0
    @State private var guideLag = 0.0
    /// The replay: the scrubber's track, the moment being replayed (nil while the room is live), when the
    /// scrubber was put there, and what there is to say about that moment.
    @State private var timeline = RoomReplay.Timeline()
    @State private var replayAt: Date?
    @State private var replaySet = Date()
    @State private var replayNote = ""
    @State private var replayRecorded = true
    /// A stretch picked on the scrubber, and what it holds (`Stretch.Window`); nil while none is picked.
    @State private var stretch: ClosedRange<Date>?
    @State private var stretchWindow: Stretch.Window?
    /// The owner's own layout: the campus as the monitor lists it (what an arrangement is worked out from),
    /// whether anything was arranged, and while something is dragged what was picked up, what it would trade
    /// places with and where the pointer is.
    @State private var plain = CampusState(at: .distantPast)
    @State private var arranged = false
    @State private var lifted: Lifted?
    @State private var dropOn: Lifted?
    @State private var dragAt = CGPoint.zero
    /// Whether the page is the one showing. Nothing is drawn or polled while it isn't.
    @State private var showing = false
    @State private var motion = !Prefs.defaults.bool(forKey: MachineRoomView.stillKey)
    /// When the page opened: everything that moves is timed from here.
    @State private var began = Date()
    /// When a finished request left each building, in seconds since the page opened: a parcel rides out along
    /// its stream.
    @State private var leaving: [String: [Double]] = [:]
    /// The feed lines already seen, so only a new one launches a parcel. Nil until the first look.
    @State private var heard: Set<String>?
    @ObservedObject private var gizmo = GizmoStore.shared
    /// One of Gizmo's incident drills, when one is played: the room is its recording, never this Mac's.
    @ObservedObject private var drill = DrillMode.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How closely the campus is looked at (`CampusZoom`): the whole campus, or closer and moved about. While
    /// the ground is dragged or pinched, what it was when that began.
    @State private var zoom = CampusZoom()
    @State private var panFrom: CampusZoom?
    @State private var pinchFrom: CampusZoom?
    /// The size of the stage, for the zoom buttons and keys.
    @State private var stageSize = CGSize.zero
    @FocusState private var stageFocused: Bool
    /// The legend under the campus is folded behind the ? button until it is opened, and stays as it was left.
    @State private var legendShown = Prefs.defaults.bool(forKey: MachineRoomView.legendKey)

    /// Beside the campus the activity list is a narrow rail of dots unless it is opened: "rail" or "open" once
    /// chosen, and until then the rail unless the page is wide enough for both (`roomyFrom`).
    @AppStorage("machineRoomActivity", store: Prefs.defaults) private var activityChoice = ""

    static let stillKey = "machineRoomStill"
    static let legendKey = "machineRoomLegendShown"
    /// Where the pointer is, and what it is over.
    private enum Hovered: Equatable {
        case building(CampusScene.Building, at: CGPoint)
        case plot(CampusScene.Plot, at: CGPoint)
        /// Gizmo, on its rounds, and the size of the stage the pointer found it on.
        case guide(at: CGPoint, stage: CGSize)
        /// Inside a building: a desk, a courier or a piece of equipment. `desk` is the desk's number when it
        /// is one Gizmo can be sent to, else -1.
        case part(title: String, sub: String, rows: [[String]], foot: String, desk: Int, at: CGPoint)
        /// A prefill helper's lime tiles on the road.
        case tiles(CampusScene.Courier, at: CGPoint)
    }

    /// A building or a connected machine picked up to be moved, or the one it would trade places with.
    private struct Lifted: Equatable {
        var id: String
        var name: String
        /// A building; else a machine.
        var building: Bool
        /// The machine it stands on (itself, for a machine).
        var plot: String
    }

    /// The room being looked into, if any.
    private var room: RoomInside? { inside.isEmpty ? nil : insides.first { $0.id == inside } }

    private let refresh = Timer.publish(every: 2, on: .main, in: .common).autoconnect()
    private var moving: Bool { motion && !reduceMotion && lens == "campus" && (scene.moving || room != nil) }
    /// At rest: no work is in flight on the campus and the pointer hasn't moved over it for a few seconds. Only the
    /// fans, the flags and Gizmo's walk are left to move, and those are drawn four times a second, not thirty. A
    /// request arriving, or the pointer, brings the full pace back at once.
    private var resting: Bool { room == nil && !scene.busy && !stirred }
    @State private var stirred = false
    @State private var pointerMoved = PointerMoved()
    /// When the pointer last moved over the stage: kept out of the view's state, so a move draws nothing by itself.
    private final class PointerMoved { var at = Date.distantPast }

    /// The page is as wide as the window lets it be, up to this.
    private static let widest = 1500.0
    private static let feedWidth = 280.0
    private static let railWidth = 44.0
    /// From this page width on the campus and the open activity list both have room.
    private static let roomyFrom = 1250.0
    private static let gap = 12.0

    var body: some View {
        GeometryReader { page in
            let column = max(320, min(Self.widest, Double(page.size.width) - 48))
            // The feed stands beside the campus when there is room, and under it when there isn't. The Topology
            // lens takes the whole width, so its four columns stay readable, and the feed goes under it.
            let wide = column >= 900 && lens != "topology"
            let rail = wide && (activityChoice == "rail" || (activityChoice.isEmpty && column < Self.roomyFrom))
            let stageWidth = wide ? column - (rail ? Self.railWidth : Self.feedWidth) - Self.gap : column
            // Beside the feed the stage is as tall as the window allows, so a large window gives the campus
            // and the drawer its whole height. What is kept back is the row of lenses, the line of totals, the
            // legend, the replay scrubber and the space around them.
            let spare = wide ? Double(page.size.height) - 324 - (replayAt == nil ? 0 : 64) : 0
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switches
                    summary
                    if wide {
                        HStack(alignment: .top, spacing: Self.gap) {
                            shown(width: stageWidth, spare: spare).frame(width: stageWidth)
                            if rail {
                                activityRail.frame(width: Self.railWidth).frame(maxHeight: .infinity)
                            } else {
                                feed(lines: 9, folds: true).frame(width: Self.feedWidth)
                            }
                        }
                        // As tall as the lens, so the rail runs down its whole side.
                        .fixedSize(horizontal: false, vertical: true)
                    } else {
                        shown(width: stageWidth, spare: spare)
                        feed(lines: 6, folds: false)
                    }
                }
                .frame(width: column, alignment: .leading)
                .padding(.top, 20)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity)
            }
            // While a moment is replayed, an orange bar pinned across the top says at a glance that what is shown
            // isn't live, on every lens and inside a building alike. Like the scrubber, it never moves.
            .safeAreaInset(edge: .top, spacing: 0) {
                if let at = replayAt, !drill.active {
                    replayFlag(at)
                        .frame(width: column)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity)
                        .background(RoomColors.background)
                }
            }
            // The replay scrubber is docked to the bottom of the window rather than laid out with the page, so it
            // never moves while its handle is dragged, however much a replayed moment changes what is above it.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 10) {
                    if stretch != nil {
                        ScrollView {
                            StretchCardView(window: stretchWindow) { pickStretch(nil) }
                        }
                        .frame(maxHeight: 380)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    RoomReplayBar(timeline: timeline, at: replayAt, note: replayNote, drill: drill.active, stretch: stretch,
                                  pick: { pickStretch($0) }) { seek($0) }
                }
                    .frame(width: column)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                    .background(RoomColors.background)
                    .overlay(alignment: .top) { Rectangle().fill(RoomColors.ink.opacity(0.06)).frame(height: 1) }
            }
        }
        .background(RoomColors.background)
        .onReceive(refresh) { _ in if showing { look() } }
        .onAppear {
            showing = true
            // Opened during a drill: at the drill's moment.
            if let pack = drill.pack, replayAt == nil { seek(pack.moment) } else { look() }
        }
        // A drill started or left: its moment, or back to this Mac's live room.
        .onChange(of: drill.pack?.drill.id) {
            opened = ""
            inside = ""
            seek(drill.pack?.moment)
        }
        // Play It Again: back to the drill's moment.
        .onChange(of: drill.started) { if let pack = drill.pack { seek(pack.moment) } }
        .onDisappear { showing = false }
    }

    // MARK: The lenses and switches, and what is running in one line

    /// The lenses and switches in a row of their own, so what is running keeps to one line under it.
    private var switches: some View {
        HStack(alignment: .center, spacing: 12) {
            if lens == "campus" && room == nil { workOrWire }
            lenses
            Spacer(minLength: 0)
            if !drill.active {
                // What the lens shows: the campus, the topology or the performance panels.
                ShareButton(kind: lens == "topology" ? "topology" : lens == "performance" ? "performance" : "room",
                            params: lens == "topology" ? [:] : replayAt.map { ["at": String(Int($0.timeIntervalSince1970.rounded()))] } ?? [:])
            }
            Button(motion ? "Motion: on" : "Motion: off") {
                motion.toggle()
                Prefs.defaults.set(!motion, forKey: Self.stillKey)
            }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(RoomColors.ink.opacity(0.16)))
            .foregroundStyle(RoomColors.ink.opacity(motion ? 0.85 : 0.55))
            .help(reduceMotion ? "Reduce Motion is on in System Settings, so the campus is still." : "Stop everything moving.")
        }
    }

    /// What is running, in one line. In a window too narrow for all of it the end is cut, and the whole line is
    /// said on hover and to a screen reader.
    private var summary: some View {
        let said = scene.totals.map { ($0.figure.isEmpty ? "" : $0.figure + " ") + $0.text }.joined(separator: ", ")
        return HStack(spacing: 20) {
            ForEach(Array(scene.totals.enumerated()), id: \.offset) { _, total in
                HStack(spacing: 6) {
                    if !total.tone.isEmpty {
                        Circle().fill(RoomColors.of(total.tone)).frame(width: 8, height: 8)
                    }
                    if !total.figure.isEmpty {
                        Text(total.figure).font(.system(size: 13, weight: .bold)).foregroundStyle(RoomColors.ink)
                    }
                    Text(total.text).font(.system(size: 13)).foregroundStyle(RoomColors.muted)
                }
                .lineLimit(1)
                .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .help(said)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(said)
    }

    /// Work or Wire: the same campus, its buildings' work or the network's figures.
    private var workOrWire: some View {
        HStack(spacing: 2) {
            ForEach([(false, "Work", "Requests, prompt processing, generation and tool waits."),
                     (true, "Wire", "Bytes, round trips, jitter and resends Tokenmeter already saw. Nothing is sent to measure them.")],
                    id: \.1) { item in
                Button(item.1) {
                    wire = item.0
                    show(replayAt)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(RoomColors.ink.opacity(wire == item.0 ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 7))
                .foregroundStyle(wire == item.0 ? RoomColors.ink : RoomColors.muted)
                .help(item.2)
            }
        }
        .padding(4)
        .background(RoomColors.surface, in: RoundedRectangle(cornerRadius: 10))
    }

    /// The lenses: the same campus, looked at another way.
    private var lenses: some View {
        HStack(spacing: 2) {
            ForEach([("campus", "Campus"), ("activity", "Activity"), ("topology", "Topology"), ("performance", "Performance")],
                    id: \.0) { item in
                Button(item.1) { lens = item.0 }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(RoomColors.ink.opacity(lens == item.0 ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 7))
                    .foregroundStyle(lens == item.0 ? RoomColors.ink : RoomColors.muted)
            }
        }
        .padding(4)
        .background(RoomColors.surface, in: RoundedRectangle(cornerRadius: 10))
    }

    /// The lens that is showing. The campus is as tall as the window allows; the others are as tall as what
    /// they hold, as in the concept.
    @ViewBuilder private func shown(width: Double, spare: Double) -> some View {
        switch lens {
        case "activity":
            activity
        case "topology":
            TopologyView(width: width)
        case "performance":
            RoomMeasuresView(measures: measures, width: width)
        default:
            stage(width: width, spare: spare)
        }
    }

    // MARK: The stage

    private func stage(width: Double, spare: Double) -> some View {
        let height = max(min(720, CampusProjection.height(scene: scene, width: width)), spare)
        return VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                // The stage is lit from above and behind, as in the rendering.
                RadialGradient(colors: [RoomColors.color("#182139"), RoomColors.background],
                               center: UnitPoint(x: 0.6, y: 0.2), startRadius: 0, endRadius: width * 0.7)
                GeometryReader { geometry in
                    let size = geometry.size
                    Group {
                        if moving {
                            TimelineView(.animation(minimumInterval: resting ? 1.0 / 4 : 1.0 / 30)) { timeline in
                                canvas(size: size, clock: timeline.date.timeIntervalSince(began),
                                       now: timeline.date.timeIntervalSince1970 + replayShift)
                            }
                        } else {
                            canvas(size: size, clock: 0, now: 0)
                        }
                    }
                    // The names and labels don't move, and placing them is half the work of a frame: they are on a
                    // layer of their own, drawn when the scene changes and not thirty times a second.
                    .overlay {
                        if room == nil { writing(size: size).allowsHitTesting(false) }
                    }
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point):
                            pointerMoved.at = Date()
                            if !stirred { stirred = true }
                            follow(point, size: size)
                        case .ended: hover = nil
                        }
                    }
                    // Back to the resting pace once the pointer has been still for a few seconds.
                    .task(id: stirred) {
                        while stirred, !Task.isCancelled {
                            try? await Task.sleep(nanoseconds: 1_000_000_000)
                            if Date().timeIntervalSince(pointerMoved.at) > 4 { stirred = false }
                        }
                    }
                    // A double-click on a building goes inside it. A click opens the drawer for whatever the
                    // pointer is over, and clicking the ground shuts it; inside a building it sends Gizmo to a desk.
                    .onTapGesture(count: 2) {
                        if room == nil, case .building(let building, _) = hover { enter(building.id) }
                    }
                    .onTapGesture {
                        stageFocused = true
                        open(what: hover)
                    }
                    // Dragging a building onto another of its machine, or a connected machine onto another,
                    // makes the two trade places. While zoomed in, dragging the ground moves about the campus.
                    .gesture(
                        DragGesture(minimumDistance: 8)
                            .onChanged { value in carry(from: value.startLocation, to: value.location, size: size) }
                            .onEnded { _ in drop() }
                    )
                    // Pinching on the trackpad zooms about where the fingers are.
                    .simultaneousGesture(
                        MagnifyGesture()
                            .onChanged { value in pinch(value.magnification, at: value.startLocation, size: size) }
                            .onEnded { _ in pinchFrom = nil }
                    )
                    .onAppear { stageSize = size }
                    .onChange(of: size) { _, new in
                        stageSize = new
                        zoom = zoom.clamped(width: Double(new.width), height: Double(new.height))
                    }
                }
                if scene.buildings.isEmpty, room == nil {
                    Text(replayAt == nil ? "No engine is running yet. Add one under Engines and a building goes up for it."
                         : replayRecorded ? "Nothing was running at this moment." : "There is no recording of this moment.")
                        .font(.callout).foregroundStyle(RoomColors.muted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.horizontal, 60)
                        .allowsHitTesting(false)
                }
                bubble
                if room == nil { controls }
                if let room { roomNote(room) }
                if opened.isEmpty, lifted == nil { hoverCard(stageWidth: width) }
                if let lifted { carried(lifted, stageWidth: width, stageHeight: height) }
                drawer
                if room != nil { back }
            }
            .frame(width: width, height: height)
            .focusable()
            .focusEffectDisabled()
            .focused($stageFocused)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, "+", "=", "-", "0"]) { press in
                key(press.key) ? .handled : .ignored
            }
            // Inside a building the note says what the room shows, so the legend steps aside. On the campus it is
            // folded behind the ? button until it is opened.
            if room == nil, legendShown { legend }
        }
        .frame(width: width)
        .background(RoomColors.background)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(RoomColors.ink.opacity(0.08)))
    }

    private func canvas(size: CGSize, clock: Double, now: Double) -> some View {
        Canvas { context, _ in
            if let room {
                let view = CampusProjection(reach: RoomInside.reach, width: Double(size.width), height: Double(size.height))
                var painter = CampusPainter(view: view, clock: clock)
                for ink in painter.paint(inside: room, now: now, pinned: pinned) { carry(ink, &context) }
                return
            }
            let view = campusView(size)
            // While something is dragged, the outlines are for it and for what it would trade places with.
            var marked = opened, pointed = hoveredID
            if let lifted {
                pointed = lifted.building ? dropOn?.id ?? "" : ""
                marked = lifted.building ? lifted.id : dropOn?.id ?? lifted.id
            }
            var painter = CampusPainter(scene: scene, view: view, clock: clock, hovered: pointed, opened: marked,
                                        leaving: leaving)
            painter.guide = scene.guide.place(guideClock(clock))
            painter.speaking = !guideSays(clock).isEmpty
            for ink in painter.paint(.scene) { carry(ink, &context) }
        }
        // The drawing in words, for a screen reader.
        .accessibilityLabel(room.map { "Inside \($0.model)" } ?? "The Machine Room campus")
        .accessibilityValue(room == nil ? Said.campus(scene) : "")
    }

    /// The campus's names and labels, over everything else (see `CampusPainter.Layer`).
    private func writing(size: CGSize) -> some View {
        Canvas { context, _ in
            var painter = CampusPainter(scene: scene, view: campusView(size), clock: 0)
            painter.clear = keptClear(size)
            for ink in painter.paint(.writing) { carry(ink, &context) }
        }
    }

    /// Tiles of the campus to points of a stage this size, looked at through the zoom.
    private func campusView(_ size: CGSize) -> CampusProjection {
        CampusProjection(scene: scene, width: Double(size.width), height: Double(size.height)).zoomed(zoom)
    }

    /// What the labels and the machines' names keep off: Gizmo's bubble in the top left corner (it comes and
    /// goes, so its corner is always kept) and the zoom buttons in the bottom right one.
    private func keptClear(_ size: CGSize) -> [(x0: Double, y0: Double, x1: Double, y1: Double)] {
        let right = Double(size.width) - (opened.isEmpty || drawers.first(where: { $0.id == opened }) == nil ? 0 : 360) - 6
        let bottom = Double(size.height) - 6
        return [(14, 12, 314, 80), (right - controlsWidth, bottom - 36, right, bottom)]
    }

    /// About how wide the zoom buttons are, as laid out in `controls`.
    private var controlsWidth: Double {
        (zoom.fitted ? 0 : 4 * 32 + 8 + 48) + 3 * 32 + 22 + 8 + 32 + (arranged ? 100 : 0)
    }

    /// What the pointer is over inside a building: the painter says where everything is at this moment.
    private func follow(_ point: CGPoint, size: CGSize, in room: RoomInside) {
        let view = CampusProjection(reach: RoomInside.reach, width: Double(size.width), height: Double(size.height))
        var painter = CampusPainter(view: view, clock: moving ? Date().timeIntervalSince(began) : 0)
        _ = painter.paint(inside: room, now: moving ? Date().timeIntervalSince1970 + replayShift : 0, pinned: pinned)
        guard let hit = painter.hits.last(where: { $0.holds(Double(point.x), Double(point.y)) }),
              let tip = room.tip(hit.tip) else {
            hover = nil
            return
        }
        let desk = hit.id.hasPrefix("slot") && room.visible ? Int(hit.id.dropFirst(4)) ?? -1 : -1
        hover = .part(title: hit.title.isEmpty ? tip.title : hit.title, sub: hit.sub.isEmpty ? tip.sub : hit.sub,
                      rows: tip.rows, foot: tip.foot, desk: desk, at: point)
    }

    private func follow(_ point: CGPoint, size: CGSize) {
        if let room {
            follow(point, size: size, in: room)
            return
        }
        let view = campusView(size)
        let at = (x: Double(point.x), y: Double(point.y))
        // Gizmo stands in front of whatever is behind it.
        if guideUnder(point, stage: size, clock: Date().timeIntervalSince(began)) {
            hover = .guide(at: point, stage: size)
            return
        }
        if let building = view.building(at: at, in: scene) {
            hover = .building(building, at: point)
        } else if let courier = view.courier(at: at, in: scene) {
            hover = .tiles(courier, at: point)
        } else if let part = view.part(at: at, in: scene) {
            // A solar panel or a wind turbine in the machine's power yard.
            hover = .part(title: part.title, sub: part.sub, rows: [], foot: "", desk: -1, at: point)
        } else if let plot = view.plot(at: at, in: scene) {
            hover = .plot(plot, at: point)
        } else {
            hover = nil
        }
    }

    // MARK: Gizmo's line, the legend and the hover card

    /// Where Gizmo is on its rounds at a moment of the page's clock: it stands still while it gives the
    /// Doctor's finding, and with motion off or over a replayed moment it stays at its first stop.
    private func guideClock(_ clock: Double) -> Double {
        guard moving, replayAt == nil else { return 0 }
        return clock < guideUntil ? guideHeld - guideLag : clock - guideLag - (guideUntil - guideHeld)
    }

    /// What Gizmo is saying on the campus: the Doctor's finding when it is asked or stands still, else what it
    /// finds at the stop it has reached, and nothing while it walks. Over a replayed moment it doesn't make its
    /// rounds: it says which moment this is.
    private func guideSays(_ clock: Double) -> String {
        let route = scene.guide.route
        guard moving, replayAt == nil, clock >= guideUntil, route.count > 1, let place = scene.guide.place(guideClock(clock)) else {
            return scene.mechanic
        }
        return route.indices.contains(place.stop) ? route[place.stop].say : ""
    }

    /// Whether Gizmo is under a point of the stage at a moment. It walks, so a pointer that rests where it
    /// stood is no longer over it.
    private func guideUnder(_ point: CGPoint, stage: CGSize, clock: Double) -> Bool {
        guard room == nil, let place = scene.guide.place(guideClock(clock)) else { return false }
        let box = CampusGuide.bounds(place, view: campusView(stage))
        return Double(point.x) >= box.x0 && Double(point.x) <= box.x1 && Double(point.y) >= box.y0 && Double(point.y) <= box.y1
    }

    /// A click on Gizmo: it stops and gives the Doctor's latest finding.
    private func tell() {
        let clock = Date().timeIntervalSince(began)
        if clock >= guideUntil {
            guideLag += guideUntil - guideHeld
            guideHeld = clock
        }
        guideUntil = clock + CampusGuide.hold
    }

    /// What Gizmo says, in a corner of the stage: on the campus what it finds at the stop it has reached
    /// (nothing while it walks) or the Doctor's finding when it is asked, in the top corner; inside a building
    /// the desk it is standing at, in the bottom corner.
    @ViewBuilder private var bubble: some View {
        if room != nil {
            plate { said }
        } else if moving {
            TimelineView(.periodic(from: began, by: 0.25)) { timeline in
                let words = guideSays(timeline.date.timeIntervalSince(began))
                if !words.isEmpty { plate { line(words) } }
            }
            .allowsHitTesting(false)
        } else {
            plate { line(scene.mechanic) }
        }
    }

    private func plate<Words: View>(@ViewBuilder _ words: () -> Words) -> some View {
        HStack(alignment: .top, spacing: 9) {
            GizmoAvatar(stage: gizmo.ledger.stage, mood: GizmoMood(today: gizmo.today.total, typical: gizmo.typicalDay),
                        accessories: gizmo.outfit)
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text("GIZMO").font(.system(size: 10, weight: .bold)).kerning(0.8).foregroundStyle(RoomColors.green)
                words()
            }
            Spacer(minLength: 0)
        }
        .padding(9)
        .frame(width: room == nil ? 300 : 330, alignment: .leading)
        .background(RoomColors.plate.opacity(0.9), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(RoomColors.ink.opacity(0.1)))
        .padding(.leading, 14).padding(.top, 12).padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: room == nil ? .topLeading : .bottomLeading)
        .allowsHitTesting(false)
    }

    /// Gizmo's line. Inside a building it follows the desk Gizmo stands at, which changes as it walks.
    @ViewBuilder private var said: some View {
        if let room, room.visible, !room.stations.isEmpty {
            TimelineView(.periodic(from: began, by: 0.5)) { timeline in
                let desk = CampusPainter.focus(room, clock: moving ? timeline.date.timeIntervalSince(began) : 0, pinned: pinned)
                line(room.stations[min(desk, room.stations.count - 1)].say)
            }
        } else {
            line(room?.say ?? scene.mechanic)
        }
    }

    private func line(_ words: String) -> some View {
        Text(words).font(.system(size: 13)).foregroundStyle(RoomColors.ink).fixedSize(horizontal: false, vertical: true)
    }

    /// Inside a building: what the room shows, in the stage's top right corner.
    private func roomNote(_ room: RoomInside) -> some View {
        Text(room.note).font(.system(size: 12)).foregroundStyle(RoomColors.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 11).padding(.vertical, 9)
            .frame(width: 330, alignment: .leading)
            .background(RoomColors.plate.opacity(0.9), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(RoomColors.ink.opacity(0.1)))
            .padding(.trailing, 14).padding(.top, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .allowsHitTesting(false)
    }

    /// The way back out of a building.
    private var back: some View {
        Button("← Back to campus") {
            inside = ""
            pinned = nil
            hover = nil
        }
        .buttonStyle(.plain)
        .font(.system(size: 12))
        .padding(.horizontal, 13).padding(.vertical, 8)
        .background(RoomColors.plate.opacity(0.9), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(RoomColors.ink.opacity(0.16)))
        .foregroundStyle(RoomColors.ink.opacity(0.85))
        .padding(.leading, 14).padding(.top, 12)
    }

    /// Goes inside a building, if there is a room for it.
    private func enter(_ id: String) {
        guard insides.contains(where: { $0.id == id }) else { return }
        opened = ""
        pinned = nil
        hover = nil
        inside = id
    }

    // MARK: Zoom

    /// The campus's own buttons, bottom right: while zoomed in the arrows look around, − and + zoom about the
    /// middle, Fit shows the whole campus again, ? opens the legend, and Reset layout (once something was moved)
    /// puts the campus back as the Monitor lists it. The labels keep off them (`keptClear`).
    private var controls: some View {
        HStack(spacing: 4) {
            if !zoom.fitted {
                stageButton("←", help: "Look further left") { nudge(1, 0) }
                stageButton("↑", help: "Look further up") { nudge(0, 1) }
                stageButton("↓", help: "Look further down") { nudge(0, -1) }
                stageButton("→", help: "Look further right") { nudge(-1, 0) }
                Spacer().frame(width: 4)
            }
            stageButton("−", help: "Zoom out", enabled: !zoom.fitted) { zoomBy(1 / CampusZoom.step) }
            if !zoom.fitted {
                Text(zoom.words).font(.system(size: 12)).foregroundStyle(RoomColors.muted).frame(width: 44)
            }
            stageButton("+", help: "Zoom in (or pinch on the trackpad)", enabled: zoom.scale < CampusZoom.most - 0.001) {
                zoomBy(CampusZoom.step)
            }
            stageButton("Fit", help: "Show the whole campus", enabled: !zoom.fitted) { zoom = CampusZoom() }
            Spacer().frame(width: 4)
            stageButton("?", help: legendShown ? "Fold the legend away" : "What the drawing stands for, what is exact on it, and how to move around it",
                        on: legendShown) {
                legendShown.toggle()
                Prefs.defaults.set(legendShown, forKey: Self.legendKey)
            }
            if arranged && !drill.active {
                stageButton("Reset layout", help: "Put the campus back as the Monitor lists it") {
                    RoomLayoutStore.shared.reset()
                    look()
                }
            }
        }
        .padding(.trailing, (drawers.first(where: { $0.id == opened }) == nil ? 0 : 360) + 10)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }

    private func stageButton(_ words: String, help: String, enabled: Bool = true, on: Bool = false,
                             action: @escaping () -> Void) -> some View {
        let fill: Color = on ? RoomColors.blue.opacity(0.22) : RoomColors.plate.opacity(0.9)
        let edge: Color = on ? RoomColors.blue.opacity(0.6) : RoomColors.ink.opacity(0.16)
        return Button(action: action) {
            Text(words)
                .font(.system(size: 13))
                .foregroundStyle(RoomColors.ink.opacity(0.88))
                .padding(.horizontal, 8)
                .frame(minWidth: 28, minHeight: 28)
                .background(fill, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(edge))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .help(help)
    }

    private func zoomBy(_ factor: Double) {
        zoom = zoom.zoomed(by: factor, width: Double(stageSize.width), height: Double(stageSize.height))
    }

    /// The arrows: a fifth of the stage each press. (1, 0) looks further left: the campus moves right.
    private func nudge(_ across: Double, _ down: Double) {
        let width = Double(stageSize.width), height = Double(stageSize.height)
        zoom = zoom.panned(across * width * CampusZoom.nudge, down * height * CampusZoom.nudge, width: width, height: height)
    }

    private func pinch(_ magnification: Double, at point: CGPoint, size: CGSize) {
        guard room == nil else { return }
        if pinchFrom == nil { pinchFrom = zoom }
        guard let from = pinchFrom else { return }
        zoom = from.zoomed(by: magnification, around: (Double(point.x), Double(point.y)),
                           width: Double(size.width), height: Double(size.height))
    }

    /// After a click on the campus: + and − zoom, 0 fits the whole campus, and the arrows look around.
    private func key(_ key: KeyEquivalent) -> Bool {
        guard room == nil else { return false }
        switch key {
        case "+", "=": zoomBy(CampusZoom.step)
        case "-": zoomBy(1 / CampusZoom.step)
        case "0": zoom = CampusZoom()
        case .leftArrow where !zoom.fitted: nudge(1, 0)
        case .rightArrow where !zoom.fitted: nudge(-1, 0)
        case .upArrow where !zoom.fitted: nudge(0, 1)
        case .downArrow where !zoom.fitted: nudge(0, -1)
        default: return false
        }
        return true
    }

    /// What is exact on the campus, along the bottom of the stage.
    private var legend: some View {
        VStack(alignment: .leading, spacing: 6) {
            LegendFlow(spacing: 18, lineSpacing: 6) {
                Text("What is exact").font(.system(size: 12, weight: .semibold)).foregroundStyle(RoomColors.ink)
                ForEach(scene.legend, id: \.label) { item in
                    HStack(spacing: 6) {
                        Circle().fill(RoomColors.of(item.tone)).frame(width: 8, height: 8)
                        Text(item.label).font(.system(size: 12)).foregroundStyle(RoomColors.muted)
                    }
                }
            }
            Text("Hover a building for its figures, click it or a machine's tower for the details, double-click it to go inside. Drag a building onto another of its machine, or a connected machine onto another, and they trade places. Click Gizmo for the Doctor's latest finding. Zoom with + and − (or pinch on the trackpad); while zoomed in, drag the ground or use the arrows to look around, and Fit shows the whole campus again.")
                .font(.system(size: 12)).foregroundStyle(RoomColors.muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            // What the drawing stands for.
            Text(scene.note)
                .font(.system(size: 12)).foregroundStyle(RoomColors.muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(RoomColors.ink.opacity(0.08)).frame(height: 1) }
    }

    // MARK: The owner's own layout

    /// What could be picked up at a point of the stage: a building with another on its machine to trade places
    /// with, or a connected machine with another connected machine. This machine stays in front.
    private func liftable(at point: CGPoint, size: CGSize) -> Lifted? {
        // A drill's made-up machines aren't the owner's to arrange.
        guard !drill.active else { return nil }
        let view = campusView(size)
        let at = (x: Double(point.x), y: Double(point.y))
        if let building = view.building(at: at, in: scene) {
            // A prefill helper stands where its machine has room; it isn't one of the owner's buildings to move.
            guard !CampusScene.standsAlone(building.id),
                  scene.buildings.contains(where: { $0.plot == building.plot && $0.id != building.id && !CampusScene.standsAlone($0.id) })
            else { return nil }
            return Lifted(id: building.id, name: building.model, building: true, plot: building.plot)
        }
        guard let plot = view.plot(at: at, in: scene), plot.remote,
              scene.plots.contains(where: { $0.remote && $0.id != plot.id }) else { return nil }
        return Lifted(id: plot.id, name: plot.name, building: false, plot: plot.id)
    }

    /// What the thing picked up would trade places with at a point, if anything.
    private func target(of lifted: Lifted, at point: CGPoint, size: CGSize) -> Lifted? {
        let view = campusView(size)
        let at = (x: Double(point.x), y: Double(point.y))
        let building = view.building(at: at, in: scene)
        if lifted.building {
            guard let building, building.plot == lifted.plot, building.id != lifted.id, !CampusScene.standsAlone(building.id) else { return nil }
            return Lifted(id: building.id, name: building.model, building: true, plot: building.plot)
        }
        let plot = building.flatMap { found in scene.plots.first { $0.id == found.plot } } ?? view.plot(at: at, in: scene)
        guard let plot, plot.remote, plot.id != lifted.id else { return nil }
        return Lifted(id: plot.id, name: plot.name, building: false, plot: plot.id)
    }

    /// A drag across the campus: what was under the pointer when it started is picked up, if it can be.
    private func carry(from start: CGPoint, to point: CGPoint, size: CGSize) {
        guard room == nil else { return }
        if let panFrom {
            zoom = panFrom.panned(Double(point.x - start.x), Double(point.y - start.y),
                                  width: Double(size.width), height: Double(size.height))
            return
        }
        if lifted == nil {
            guard !guideUnder(start, stage: size, clock: Date().timeIntervalSince(began)) else { return }
            guard let found = liftable(at: start, size: size) else {
                // Nothing to pick up: while zoomed in, the ground is dragged to look around.
                if !zoom.fitted {
                    panFrom = zoom
                    hover = nil
                }
                return
            }
            lifted = found
            hover = nil
        }
        guard let lifted else { return }
        let onto = target(of: lifted, at: point, size: size)
        if onto != dropOn { dropOn = onto }
        dragAt = point
    }

    /// Letting go: the two trade places, and the arrangement is kept.
    private func drop() {
        panFrom = nil
        if let lifted, let dropOn, RoomLayoutStore.shared.move(lifted.id, onto: dropOn.id, in: plain) { look() }
        lifted = nil
        dropOn = nil
    }

    /// What is being dragged, beside the pointer, and what letting go would do.
    private func carried(_ lifted: Lifted, stageWidth: Double, stageHeight: Double) -> some View {
        let words = dropOn.map { "\(lifted.name) trades places with \($0.name)" }
            ?? (lifted.building ? "Drop \(lifted.name) on another building of this machine"
                : "Drop \(lifted.name) on another connected machine")
        return Text(words)
            .font(.system(size: 12))
            .foregroundStyle(dropOn == nil ? RoomColors.muted : RoomColors.ink)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 11).padding(.vertical, 6)
            .background(RoomColors.color("#0C111D").opacity(0.94), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(dropOn == nil ? RoomColors.ink.opacity(0.2) : RoomColors.blue))
            .offset(x: min(max(8, Double(dragAt.x) + 14), max(8, stageWidth - 330)),
                    y: min(max(8, Double(dragAt.y) + 16), max(8, stageHeight - 36)))
            .allowsHitTesting(false)
    }

    @ViewBuilder private func hoverCard(stageWidth: Double) -> some View {
        switch hover {
        case .building(let building, let point):
            card(title: building.model, subtitle: "\(building.engine) · \(building.caption)",
                 trouble: building.trouble, meters: building.meters, at: point, stageWidth: stageWidth)
        case .plot(let plot, let point):
            card(title: plot.name, subtitle: plot.detail, trouble: plot.trouble, meters: plot.meters, at: point,
                 stageWidth: stageWidth)
        case .part(let title, let sub, let rows, let foot, _, let point):
            partCard(title: title, sub: sub, rows: rows, foot: foot, at: point, stageWidth: stageWidth)
        case .tiles(let courier, let point):
            partCard(title: courier.title, sub: courier.sub, rows: courier.rows, foot: courier.foot, at: point,
                     stageWidth: stageWidth)
        case .guide(let point, let stage):
            // Its card goes when it has walked on from under the pointer.
            TimelineView(.periodic(from: began, by: 0.25)) { timeline in
                if guideUnder(point, stage: stage, clock: timeline.date.timeIntervalSince(began)) {
                    partCard(title: "Gizmo", sub: "Click for the Doctor's latest finding.", rows: [], foot: "", at: point,
                             stageWidth: stageWidth)
                }
            }
            .allowsHitTesting(false)
        case nil:
            EmptyView()
        }
    }

    /// The hover card inside a building: what the pointer is over, then each figure and what it is.
    private func partCard(title: String, sub: String, rows: [[String]], foot: String, at point: CGPoint,
                          stageWidth: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.callout.weight(.semibold)).foregroundStyle(RoomColors.ink)
            if !sub.isEmpty {
                Text(sub).font(.caption).foregroundStyle(RoomColors.ink.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
            }
            if !rows.isEmpty { Divider().overlay(RoomColors.ink.opacity(0.15)) }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(row.first ?? "").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(RoomColors.ink)
                        .frame(width: 62, alignment: .trailing)
                    Text(row.count > 1 ? row[1] : "").font(.caption).foregroundStyle(RoomColors.ink.opacity(0.65))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
            if !foot.isEmpty {
                Text(foot).font(.caption).foregroundStyle(RoomColors.ink.opacity(0.55)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: 280, alignment: .leading)
        .padding(12)
        .background(RoomColors.surface.opacity(0.97), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(RoomColors.ink.opacity(0.12)))
        // Beside the pointer, never under it: on its left when there is no room on its right.
        .offset(x: point.x + 16 + 312 <= CGFloat(stageWidth) || point.x - 16 - 304 < 8 ? max(8, point.x + 16) : point.x - 16 - 304,
                y: max(8, point.y - 40))
        .allowsHitTesting(false)
    }

    private func card(title: String, subtitle: String, trouble: String, meters: [CampusScene.Meter], at point: CGPoint,
                      stageWidth: Double) -> some View {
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
        // Beside the pointer, never under it: on its left when there is no room on its right.
        .offset(x: point.x + 16 + 312 <= CGFloat(stageWidth) || point.x - 16 - 304 < 8 ? max(8, point.x + 16) : point.x - 16 - 304,
                y: max(8, point.y - 40))
        .allowsHitTesting(false)
    }

    private func look() {
        show(replayAt)
    }

    /// How far the couriers' clock is from this Mac's while a moment is replayed: their errands are timed on
    /// the recording's clock, which runs on from the moment the scrubber was put there.
    private var replayShift: Double { replayAt.map { $0.timeIntervalSince(replaySet) } ?? 0 }

    /// The orange "not live" bar over a replayed moment.
    private func replayFlag(_ at: Date) -> some View {
        let ink = RoomColors.background
        let when = RoomReplay.time(at, now: Date())
        return HStack(spacing: 10) {
            Circle().fill(ink).frame(width: 9, height: 9)
            Text("REPLAY").font(.system(size: 13, weight: .black)).tracking(1.2).foregroundStyle(ink).fixedSize()
            Text(replayRecorded ? "Not live. This is the room as it was at \(when)." : "Not live. There is no recording of \(when).")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(ink)
                .lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Back to live") { seek(nil) }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(ink, in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(RoomColors.amber)
        }
        .padding(.leading, 14).padding(.trailing, 6)
        .frame(height: 40)
        .background(RoomColors.amber, in: RoundedRectangle(cornerRadius: 10))
    }

    /// Looks into a stretch picked on the scrubber, or puts it away with nil.
    private func pickStretch(_ range: ClosedRange<Date>?) {
        stretch = range
        stretchWindow = nil
        guard let range else { return }
        // Worked out after the band is drawn, so the drag lets go at once.
        DispatchQueue.main.async {
            guard stretch == range else { return }
            stretchWindow = StretchSource.window(from: range.lowerBound, to: range.upperBound).summary
        }
    }

    /// Goes to a recorded moment, or back to the live room with nil.
    private func seek(_ moment: Date?) {
        guard moment != replayAt else { return }
        replayAt = moment
        replaySet = Date()
        // What had happened by then is history: it launches no parcels.
        heard = nil
        leaving = [:]
        show(moment)
    }

    /// Builds everything the page shows: the room as it is now, or as it was recorded at `moment`. The same
    /// scene, drawers, rooms and lenses either way, so a replay shows what the live room showed.
    private func show(_ moment: Date?) {
        let now = Date()
        let pack = drill.pack
        let track = pack.map(Drills.timeline) ?? RoomReplayStore.shared.timeline(now: now)
        if track != timeline { timeline = track }
        let campus: CampusState, next: CampusScene, events: [RoomEvent], frames: [RoomFrame], found: [RoomDrawer]
        let traffic: RoomTraffic, at: Date
        // The campus stands as its owner arranged it, now and in a replay.
        let layout = RoomLayoutStore.shared
        if layout.isArranged != arranged { arranged = layout.isArranged }
        if let pack {
            // A drill: its recording at the moment asked for, kept inside it, as GET /drill/room/campus gives it.
            let then = Drills.moment(pack, at: moment)
            if then.state != plain { plain = then.state }
            campus = then.state
            next = CampusScene.of(campus, mechanic: Drills.words(pack, then))
            events = then.feed
            frames = then.frames
            at = then.at
            traffic = Drills.traffic(pack, until: at)
            found = RoomDrawers.all(campus, requests: traffic.requests, frames: frames, now: at)
            let note = "A drill: a sample recording on made-up machines, not yours. The figures are the ones its engines reported then."
            if note != replayNote { replayNote = note }
            if then.recorded != replayRecorded { replayRecorded = then.recorded }
        } else if let moment {
            let then = RoomReplayStore.shared.moment(at: moment, now: now)
            if then.state != plain { plain = then.state }
            campus = layout.arranged(then.state)
            next = CampusScene.of(campus, mechanic: RoomReplay.words(then, now: now))
            events = then.feed
            frames = then.frames
            at = then.at
            traffic = RoomTraffic.replayed(at: at, now: now)
            found = RoomDrawers.all(campus, requests: traffic.requests, frames: frames, now: at)
            let note = RoomReplay.note(then, now: now)
            if note != replayNote { replayNote = note }
            if then.recorded != replayRecorded { replayRecorded = then.recorded }
        } else {
            let current = CampusStore.shared.current()
            if current != plain { plain = current }
            campus = layout.arranged(current)
            next = CampusScene.withMechanic(campus)
            events = CampusStore.shared.feed
            frames = RoomRecorder.shared.recent
            at = now
            traffic = RoomTraffic.current()
            found = RoomDrawers.current(campus)
        }
        // Wire is painted from the same campus; the rooms, lanes and measures below stay Work's.
        let painted = wire ? next.wired(campus, live: moment == nil && pack == nil) : next
        if painted != scene { scene = painted }
        if found != drawers { drawers = found }
        let lines = RoomEvents.entries(events)
        depart(lines)
        if lines != entries { entries = lines }
        let rooms = RoomInside.all(campus, scene: next, events: events, frames: frames, now: at)
        if rooms != insides { insides = rooms }
        let rows = RoomLane.all(campus, scene: next)
        if rows != lanes { lanes = rows }
        let bars = RoomMeasures.of(campus, scene: next, traffic: traffic, now: at)
        if bars != measures { measures = bars }
        // A building that has gone leaves no drawer behind, and nobody stays inside it.
        if !opened.isEmpty, !found.contains(where: { $0.id == opened }) { opened = "" }
        if !inside.isEmpty, !rooms.contains(where: { $0.id == inside }) { inside = "" }
    }

    /// A parcel for each request the feed says has just finished. The lines already there when the page opens
    /// are history, so they launch nothing.
    private func depart(_ lines: [RoomEvents.Entry]) {
        let clock = Date().timeIntervalSince(began)
        guard var known = heard else {
            heard = Set(lines.map(\.id))
            return
        }
        // A parcel that has left the plot is forgotten.
        var gone = leaving.mapValues { times in times.filter { clock - $0 < 12 } }.filter { !$0.value.isEmpty }
        for entry in lines where !known.contains(entry.id) {
            known.insert(entry.id)
            guard entry.kind == "requestFinished", !entry.facility.isEmpty else { continue }
            for parcel in 0..<min(3, max(1, entry.count)) {
                gone[entry.facility, default: []].append(clock + Double(parcel) * 0.35)
            }
        }
        heard = known
        if gone != leaving { leaving = gone }
    }

    /// Opens the drawer for what the pointer is over, or shuts the open one when the click was on the ground.
    private func open(what: Hovered?) {
        switch what {
        case .building(let building, _): opened = opened == building.id ? "" : building.id
        case .plot(let plot, _): opened = opened == plot.id ? "" : plot.id
        // Inside a building a click on a desk sends Gizmo there, and a second one lets it go.
        case .part(_, _, _, _, let desk, _): if desk >= 0 { pinned = pinned == desk ? nil : desk }
        // The tiles open the helper's drawer, or the model's when the helper's machine isn't on the campus.
        case .tiles(let courier, _):
            let wanted = !courier.opens.isEmpty ? courier.opens : courier.from.isEmpty ? courier.id : courier.from
            opened = opened == wanted ? "" : wanted
        // A click on Gizmo asks it for the Doctor's finding.
        case .guide(let point, let stage):
            if guideUnder(point, stage: stage, clock: Date().timeIntervalSince(began)) {
                tell()
            } else {
                // It has walked on: the click is for what stands there now.
                follow(point, size: stage)
                if case .guide = hover { return }
                open(what: hover)
            }
        case nil: if room == nil { opened = "" }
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
                                drawerSection(section, kind: drawer.kind)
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
            // A building can be entered: the same as a double-click on it.
            if insides.contains(where: { $0.id == drawer.id }) {
                // The one thing to do from here, so it is the one filled button in the drawer.
                Button("Go inside  →") { enter(drawer.id) }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(RoomColors.blue, in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(RoomColors.color("#0B111E"))
            }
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

    private func drawerSection(_ section: DrawerSection, kind: String) -> some View {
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
                drawerRow(row, anchor: Drills.anchor(kind, section.id, row.name))
            }
        }
    }

    /// A row of a drawer. During a drill a row with a figure is pinned as the evidence when clicked, by the name
    /// the drill gives it (`anchor`).
    private func drawerRow(_ row: DrawerRow, anchor: String) -> some View {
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
        .padding(drill.active ? 3 : 0)
        .background(RoomColors.violet.opacity(drill.pinned(anchor) ? 0.18 : 0), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(RoomColors.violet, lineWidth: drill.pinned(anchor) ? 1.5 : 0))
        .contentShape(Rectangle())
        .onTapGesture {
            if drill.active, row.known {
                drill.toggle(anchor, "\(row.name): \(row.text)")
            } else if !row.opens.isEmpty {
                opened = row.opens
            }
        }
        .help(drill.active && row.known ? "Pin as your evidence" : "")
        .accessibilityIdentifier(drill.active && row.known ? "anchor:" + anchor : "")
    }

    // MARK: The activity feed

    /// Live activity, newest first: the same events that move the campus, in words. Clicking a line opens the
    /// drawer of the building it happened at.
    private func feed(lines: Int, folds: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text(replayAt.map { "ACTIVITY UP TO \(RoomReplay.time($0, now: Date()).uppercased())" } ?? "LIVE ACTIVITY").font(.system(size: 11, weight: .bold)).kerning(0.9)
                    .foregroundStyle(RoomColors.muted)
                Spacer(minLength: 4)
                if folds {
                    stageButton("›", help: "Fold the list to a rail, so the campus has the width") { activityChoice = "rail" }
                        .accessibilityLabel("Fold the activity list")
                }
            }
            .padding(.bottom, 8)
            if entries.isEmpty {
                Text("Nothing yet. A request starting, a queue forming, a model loading or a server going quiet all turn up here.")
                    .font(.system(size: 12)).foregroundStyle(RoomColors.muted).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(entries.prefix(lines))) { entry in
                HStack(alignment: .top, spacing: 14) {
                    Circle().fill(RoomColors.of(entry.tone)).frame(width: 8, height: 8).padding(.top, 5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.text).font(.system(size: 12.5)).foregroundStyle(RoomColors.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(entry.time).font(.system(size: 11).monospacedDigit()).foregroundStyle(RoomColors.muted)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 8)
                .overlay(alignment: .bottom) { Rectangle().fill(RoomColors.ink.opacity(0.06)).frame(height: 1) }
                .contentShape(Rectangle())
                .onTapGesture {
                    let id = entry.facility.isEmpty ? entry.machineID : entry.facility
                    if drawers.contains(where: { $0.id == id }) { opened = id }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoomColors.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(RoomColors.ink.opacity(0.08)))
    }

    /// The same list as a rail: a dot for each of the latest things that happened, newest on top, which says what
    /// and when on hover and opens the building's drawer on a click.
    private var activityRail: some View {
        VStack(spacing: 4) {
            stageButton("‹", help: replayAt == nil ? "Show the live activity list" : "Show the activity list up to this moment") { activityChoice = "open" }
                .accessibilityLabel("Show the activity list")
                .padding(.bottom, 4)
            ForEach(Array(entries.prefix(14))) { entry in
                Circle().fill(RoomColors.of(entry.tone)).frame(width: 8, height: 8)
                    .frame(width: 28, height: 20)
                    .contentShape(Rectangle())
                    .help("\(entry.text)\n\(entry.time)")
                    .accessibilityLabel("\(entry.text), \(entry.time)")
                    .onTapGesture {
                        let id = entry.facility.isEmpty ? entry.machineID : entry.facility
                        if drawers.contains(where: { $0.id == id }) { opened = id }
                    }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(RoomColors.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(RoomColors.ink.opacity(0.08)))
    }

    // MARK: The Activity lens

    /// The same state as lanes, one per building: who is waiting, which workstations are busy and how fast
    /// tokens leave, each only when the engine reports it.
    private var activity: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Activity").font(.system(size: 16, weight: .bold)).foregroundStyle(RoomColors.ink).padding(.bottom, 6)
            Text("The same state as lanes: who is waiting, which workstations are busy, and how fast tokens leave. A building only shows the parts its engine reports.")
                .font(.system(size: 13)).foregroundStyle(RoomColors.muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 620, alignment: .leading)
                .padding(.bottom, 14)
            if lanes.isEmpty {
                Text("No engine is running yet.").font(.system(size: 12)).foregroundStyle(RoomColors.muted)
            }
            ForEach(lanes) { lane in
                laneRow(lane)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoomColors.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(RoomColors.ink.opacity(0.08)))
    }

    private func laneRow(_ lane: RoomLane) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(lane.model).font(.system(size: 13, weight: .semibold)).foregroundStyle(RoomColors.ink)
                    .lineLimit(1).truncationMode(.middle)
                Text(lane.sub).font(.system(size: 11)).foregroundStyle(RoomColors.muted).lineLimit(1)
                HStack(spacing: 6) {
                    Circle().fill(RoomColors.of(lane.tone)).frame(width: 8, height: 8)
                    Text(lane.status).font(.system(size: 11)).foregroundStyle(RoomColors.muted).lineLimit(1)
                }
            }
            .frame(width: 210, alignment: .leading)
            laneColumn("Waiting", words: lane.waitingText) {
                HStack(spacing: 4) {
                    ForEach(0..<max(0, lane.waiting), id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 3).fill(RoomColors.amber).frame(width: 13, height: 13)
                    }
                    if !lane.waitingMore.isEmpty {
                        Text(lane.waitingMore).font(.system(size: 11)).foregroundStyle(RoomColors.amber)
                    }
                }
            }
            .frame(width: 150, alignment: .leading)
            laneColumn(lane.desksHead, words: lane.desksText) {
                LegendFlow(spacing: 4, lineSpacing: 4) {
                    ForEach(0..<max(0, lane.desks), id: \.self) { desk in
                        RoundedRectangle(cornerRadius: 5)
                            .fill(desk < lane.busy ? RoomColors.violet : RoomColors.ink.opacity(0.1))
                            .frame(width: 26, height: 18)
                    }
                }
            }
            .frame(width: 280, alignment: .leading)
            laneColumn(lane.outputHead, words: lane.outputText) {
                if lane.output >= 0 {
                    GeometryReader { bar in
                        ZStack(alignment: .leading) {
                            Capsule().fill(RoomColors.ink.opacity(0.08))
                            Capsule().fill(RoomColors.blue)
                                .frame(width: lane.output > 0 ? max(6, bar.size.width * CGFloat(lane.output)) : 0)
                        }
                    }
                    .frame(height: 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(RoomColors.ink.opacity(0.08)).frame(height: 1) }
        .contentShape(Rectangle())
        // A lane opens its building's drawer on the campus.
        .onTapGesture {
            lens = "campus"
            inside = ""
            if drawers.contains(where: { $0.id == lane.id }) { opened = lane.id }
        }
    }

    /// One part of a lane: a quiet heading, then its cells or bar, then the words when there is nothing to draw.
    private func laneColumn<Cells: View>(_ head: String, words: String, @ViewBuilder cells: () -> Cells) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(head).font(.system(size: 11)).foregroundStyle(RoomColors.muted)
            cells()
            if !words.isEmpty {
                Text(words).font(.system(size: 11)).foregroundStyle(RoomColors.ink.opacity(0.75))
            }
        }
    }

    // MARK: Painting the campus

    /// The building the pointer is over, if any.
    private var hoveredID: String {
        if case .building(let building, _) = hover { return building.id }
        return ""
    }

    private func spot(_ point: RoomPoint) -> CGPoint { CGPoint(x: point.x, y: point.y) }

    /// Carries out one stroke of the campus. Every decision about what to draw was made by `CampusPainter`;
    /// this only knows how SwiftUI draws a shape, an oval, a glow and a line of text.
    private func carry(_ ink: RoomInk, _ context: inout GraphicsContext) {
        switch ink {
        case .shape(let points, let closed, let fill, let stroke, let width, let dash, let phase):
            guard let first = points.first else { return }
            var path = Path()
            path.move(to: spot(first))
            for point in points.dropFirst() { path.addLine(to: spot(point)) }
            if closed { path.closeSubpath() }
            if let fill { context.fill(path, with: .color(RoomColors.color(fill))) }
            if let stroke {
                let style = StrokeStyle(lineWidth: CGFloat(width), lineCap: closed ? .butt : .round, lineJoin: .round,
                                        dash: dash.map { CGFloat($0) }, dashPhase: CGFloat(phase))
                context.stroke(path, with: .color(RoomColors.color(stroke)), style: style)
            }

        case .oval(let center, let rx, let ry, let fill, let stroke, let width):
            let path = Path(ellipseIn: CGRect(x: center.x - rx, y: center.y - ry, width: rx * 2, height: ry * 2))
            if let fill { context.fill(path, with: .color(RoomColors.color(fill))) }
            if let stroke { context.stroke(path, with: .color(RoomColors.color(stroke)), lineWidth: CGFloat(width)) }

        case .glow(let center, let radius, let color):
            let path = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            let faded = RoomColor(r: color.r, g: color.g, b: color.b, a: 0)
            let light = Gradient(colors: [RoomColors.color(color), RoomColors.color(faded)])
            context.fill(path, with: .radialGradient(light, center: spot(center), startRadius: 0, endRadius: CGFloat(radius)))

        case .text(let at, let words, let size, let face, let color, let align):
            let weight: Font.Weight = face == "title" ? .bold : face == "bold" ? .semibold : .regular
            let text = Text(words).font(.system(size: CGFloat(size), weight: weight)).foregroundColor(RoomColors.color(color))
            let anchor: UnitPoint = align == "center" ? .bottom : align == "right" ? .bottomTrailing : .bottomLeading
            // The point is the baseline; the letters' tails hang a little below it.
            context.draw(text, at: CGPoint(x: at.x, y: at.y + size * 0.26), anchor: anchor)

        case .pill(let left, let y, let title, let line, let tone, let below):
            let first = context.resolve(Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundColor(RoomColors.ink))
            let second = context.resolve(Text(line).font(.system(size: 11)).foregroundColor(RoomColors.muted))
            let room = CGSize(width: 640, height: 40)
            let width = max(first.measure(in: room).width + 14, second.measure(in: room).width) + 18
            // The plate starts at `left`, so its state dot sits over the leader to its building.
            let x = CGFloat(left).rounded()
            let top = CGFloat(below ? y : y - CampusPainter.plateHeight).rounded()
            let plate = Path(roundedRect: CGRect(x: x, y: top, width: width, height: CGFloat(CampusPainter.plateHeight)),
                             cornerRadius: 8)
            context.fill(plate, with: .color(RoomColors.plate.opacity(0.86)))
            context.stroke(plate, with: .color(Color.white.opacity(0.09)), lineWidth: 1)
            context.fill(Path(ellipseIn: CGRect(x: x + 9, y: top + 9, width: 8, height: 8)), with: .color(RoomColors.color(tone)))
            context.draw(first, at: CGPoint(x: x + 23, y: top + 13.5), anchor: .leading)
            context.draw(second, at: CGPoint(x: x + 9, y: top + 27.5), anchor: .leading)

        case .chip(let at, let words):
            let text = context.resolve(Text(words).font(.system(size: 11, weight: .semibold))
                .foregroundColor(RoomColors.color("#FFE3BD")))
            let width = text.measure(in: CGSize(width: 480, height: 30)).width + 30
            let x = CGFloat(at.x) - width / 2, y = CGFloat(at.y) - 22
            let plate = Path(roundedRect: CGRect(x: x, y: y, width: width, height: 22), cornerRadius: 11)
            context.fill(plate, with: .color(Color(.sRGB, red: 40.0 / 255, green: 28.0 / 255, blue: 12.0 / 255, opacity: 0.92)))
            context.stroke(plate, with: .color(RoomColors.amber.opacity(0.7)), lineWidth: 1)
            var mark = Path()
            mark.move(to: CGPoint(x: x + 14, y: y + 5.5))
            mark.addLine(to: CGPoint(x: x + 19.5, y: y + 15.5))
            mark.addLine(to: CGPoint(x: x + 8.5, y: y + 15.5))
            mark.closeSubpath()
            context.fill(mark, with: .color(RoomColors.amber))
            context.draw(text, at: CGPoint(x: x + 24, y: y + 11), anchor: .leading)

        case .slant(let at, let words, let size, let face, let color, let rise):
            // Writing on a wall: the same line of text, sheared so its baseline follows the wall.
            let weight: Font.Weight = face == "title" ? .bold : face == "bold" ? .semibold : .medium
            let text = Text(words).font(.system(size: CGFloat(size), weight: weight)).foregroundColor(RoomColors.color(color))
            var wall = context
            wall.concatenate(CGAffineTransform(a: 1, b: CGFloat(rise), c: 0, d: 1, tx: CGFloat(at.x), ty: CGFloat(at.y)))
            wall.draw(text, at: CGPoint(x: 0, y: size * 0.26), anchor: .bottomLeading)

        case .tag(let center, let y, let words, let tone, let dim):
            let text = context.resolve(Text(words).font(.system(size: 11, weight: .semibold))
                .foregroundColor(dim ? RoomColors.muted : RoomColors.ink))
            let width = text.measure(in: CGSize(width: 480, height: 30)).width + 26
            let x = (CGFloat(center) - width / 2).rounded(), top = CGFloat(y).rounded()
            let plate = Path(roundedRect: CGRect(x: x, y: top, width: width, height: 22), cornerRadius: 7)
            context.fill(plate, with: .color(RoomColors.plate.opacity(0.88)))
            context.stroke(plate, with: .color(Color.white.opacity(0.09)), lineWidth: 1)
            context.fill(Path(ellipseIn: CGRect(x: x + 7.5, y: top + 7.5, width: 7, height: 7)), with: .color(RoomColors.color(tone)))
            context.draw(text, at: CGPoint(x: x + 19, y: top + 11), anchor: .leading)
        }
    }
}

/// The Machine Room's palette as SwiftUI colours. The room is always dark, whatever the system theme, because
/// the campus is lit from inside, and every other page wears the same colours (see `View.roomPage()`).
enum RoomColors {
    static let background = color(RoomPalette.background)
    static let surface = color(RoomPalette.surface)
    /// The sidebar: a shade darker than the ground, like the Room's floating plates.
    static let sidebar = color("#0C111D")
    /// A panel raised above a surface: menus, pop-overs, a sheet's fields.
    static let raised = color("#222D42")
    /// The faint edge of a panel.
    static let line = color("#263045")
    static let violet = color(RoomPalette.violet)
    static let blue = color(RoomPalette.blue)
    static let green = color(RoomPalette.green)
    static let amber = color(RoomPalette.amber)
    static let red = color(RoomPalette.red)
    static let grey = color(RoomPalette.grey)
    static let ink = color(RoomPalette.ink)
    static let muted = color(RoomPalette.muted)
    /// The dark plate behind a label and behind Gizmo's line.
    static let plate = Color(.sRGB, red: 12.0 / 255, green: 17.0 / 255, blue: 29.0 / 255, opacity: 1)

    /// The colour a tone name stands for, as the scene names it.
    static func of(_ tone: String) -> Color { color(RoomPalette.color(tone)) }

    /// A "#rrggbb" string as a colour.
    static func color(_ hex: String) -> Color {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        let value = UInt32(digits, radix: 16) ?? 0
        return Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }

    /// A draw-list colour as a SwiftUI one.
    static func color(_ ink: RoomColor) -> Color {
        Color(.sRGB, red: ink.r, green: ink.g, blue: ink.b, opacity: ink.a)
    }
}
