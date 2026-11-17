import SwiftUI

/// The Machine Room page: every server as a room, with Gizmo the mechanic saying what it found. What there is to
/// draw comes from `MachineRoom`; this animates it, and only while the page is showing.
struct MachineRoomView: View {
    @State private var scene = RoomScene(floors: [], mechanic: "", note: "")
    /// Requests each room had finished at the last look, and when each newly finished one's parcel set off.
    @State private var served: [String: Int] = [:]
    @State private var leaving: [String: [Date]] = [:]
    @ObservedObject private var gizmo = GizmoStore.shared

    private let refresh = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                mechanic
                ForEach(scene.floors) { floor in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text(floor.remote ? floor.name : "This Mac · \(floor.name)").font(.headline)
                            if floor.remote { Image(systemName: "globe").font(.caption).foregroundStyle(.secondary) }
                            Spacer(minLength: 0)
                            if !floor.trouble.isEmpty { Text(floor.trouble).font(.callout).foregroundStyle(GizmoColors.orange) }
                        }
                        if floor.rooms.isEmpty {
                            Text("No server is set up here yet.").font(.callout).foregroundStyle(.secondary)
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300, maximum: 360), spacing: 8, alignment: .top)], alignment: .leading, spacing: 8) {
                            ForEach(floor.rooms) { room in
                                RoomView(room: room, leaving: leaving["\(floor.id)/\(room.id)"] ?? [])
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card()
                }
                Text(scene.note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: Metrics.column, alignment: .leading)
            .padding(.horizontal, Metrics.gutter)
            .padding(.top, 28)
            .padding(.bottom, 48)
            .frame(maxWidth: .infinity)
        }
        .onReceive(refresh) { _ in look() }
        .onAppear { look() }
    }

    private var mechanic: some View {
        HStack(spacing: 18) {
            GizmoAvatar(stage: gizmo.ledger.stage, mood: GizmoMood(today: gizmo.today.total, typical: gizmo.typicalDay), accessories: gizmo.outfit)
                .frame(width: 72, height: 72)
            VStack(alignment: .leading, spacing: 4) {
                Text("MACHINE ROOM").font(.caption.weight(.bold)).foregroundStyle(GizmoColors.orange)
                Text("“\(scene.mechanic)”").font(.title3).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22).padding(.vertical, 16)
        .background(GizmoColors.night, in: RoundedRectangle(cornerRadius: 16))
    }

    /// Reads the rooms again, and sends a parcel down the belt for each request finished since the last look.
    private func look() {
        let next = MachineRoom.current
        let now = Date()
        for floor in next.floors {
            for room in floor.rooms {
                let key = "\(floor.id)/\(room.id)"
                guard let count = room.served else { continue }
                if let before = served[key], count > before {
                    var parcels = (leaving[key] ?? []).filter { now.timeIntervalSince($0) < 1.6 }
                    for index in 0..<min(count - before, 4) { parcels.append(now.addingTimeInterval(Double(index) * 0.25)) }
                    leaving[key] = parcels
                }
                served[key] = count
            }
        }
        if next != scene { scene = next }
    }
}

/// One server's room.
private struct RoomView: View {
    let room: RoomScene.Room
    let leaving: [Date]

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 2) {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                Canvas { context, size in
                    draw(&context, size: size, date: timeline.date)
                }
            }
            .frame(height: 170)
            Text(room.model.isEmpty ? room.name : room.model).font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(room.state == "dark" ? Color.secondary : Color.primary)
            Text((room.model.isEmpty ? "" : room.name + " · ") + room.caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            if !room.trouble.isEmpty {
                Text(room.trouble).font(.caption).foregroundStyle(GizmoColors.orange).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 8)
    }

    private func ink(_ opacity: Double) -> Color { (scheme == .dark ? Color.white : Color.black).opacity(opacity) }

    /// A parcel: a small box with a band across it.
    private func box(_ context: inout GraphicsContext, x: Double, y: Double, size: Double, color: Color, opacity: Double = 1) {
        let rect = CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size)
        context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(color.opacity(opacity)))
        var band = Path()
        band.move(to: CGPoint(x: rect.minX, y: y))
        band.addLine(to: CGPoint(x: rect.maxX, y: y))
        context.stroke(band, with: .color(Color.black.opacity(0.25 * opacity)), lineWidth: 1)
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize, date: Date) {
        let t = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
        let width = Double(size.width), height = Double(size.height)
        let left = 78.0, right = width - 78, top = 14.0, bottom = height - 24, floor = bottom - 14
        let dark = room.state == "dark", working = room.state == "working", loading = room.state == "loading"

        // The room: walls, a lit or unlit inside, and doors on both sides.
        let walls = Path(roundedRect: CGRect(x: left, y: top, width: right - left, height: bottom - top), cornerRadius: 8)
        context.fill(walls, with: .color(working ? GizmoColors.purple.opacity(0.10) : ink(dark ? 0.02 : 0.05)))
        let outline: Color = loading ? GizmoColors.blue.opacity(0.45 + 0.4 * sin(t * 4)) : ink(dark ? 0.18 : 0.35)
        context.stroke(walls, with: .color(outline), style: StrokeStyle(lineWidth: 1.5, dash: dark ? [4, 4] : []))
        context.blendMode = .clear
        context.fill(Path(CGRect(x: left - 2, y: floor - 26, width: 4, height: 30)), with: .color(.black))
        context.fill(Path(CGRect(x: right - 2, y: floor - 26, width: 4, height: 30)), with: .color(.black))
        context.blendMode = .normal

        // The ground outside, and the belt tokens leave on.
        var ground = Path()
        ground.move(to: CGPoint(x: 4, y: floor + 5))
        ground.addLine(to: CGPoint(x: left, y: floor + 5))
        context.stroke(ground, with: .color(ink(0.18)), lineWidth: 1)
        var belt = Path()
        belt.move(to: CGPoint(x: right, y: floor + 5))
        belt.addLine(to: CGPoint(x: width - 4, y: floor + 5))
        context.stroke(belt, with: .color(ink(0.3)), lineWidth: 2)

        // Desks, four to a row; a busy one has a parcel being worked on.
        let desks = room.desks, perRow = min(desks, 4), rows = (desks + 3) / 4
        let gap = (right - left) / Double(perRow + 1)
        for index in 0..<desks {
            let x = left + gap * Double(index % 4 + 1)
            let y = rows == 1 ? floor - 22 : top + 44 + Double(index / 4) * 52
            let busy = index < room.busy
            let color = busy ? GizmoColors.purple : ink(dark ? 0.08 : 0.16)
            context.fill(Path(roundedRect: CGRect(x: x - 15, y: y, width: 30, height: 6), cornerRadius: 2), with: .color(color))
            context.fill(Path(CGRect(x: x - 12, y: y + 6, width: 3, height: 12)), with: .color(color))
            context.fill(Path(CGRect(x: x + 9, y: y + 6, width: 3, height: 12)), with: .color(color))
            guard busy else { continue }
            box(&context, x: x, y: y - 8 - abs(sin(t * 5 + Double(index))) * 2, size: 13, color: GizmoColors.gold)
            // The words being written rise off it.
            for dot in 0..<3 {
                let rise = (t * 0.9 + Double(dot) / 3 + Double(index) * 0.17).truncatingRemainder(dividingBy: 1)
                let circle = Path(ellipseIn: CGRect(x: x - 5 + Double(dot) * 5 - 1.6, y: y - 18 - rise * 14 - 1.6, width: 3.2, height: 3.2))
                context.fill(circle, with: .color(GizmoColors.blue.opacity(1 - rise)))
            }
        }

        // The line at the door: one parcel a waiting request, the count when they don't all fit.
        let shown = min(room.waiting, 4)
        for place in 0..<shown {
            box(&context, x: left - 14 - Double(place) * 16 + sin(t * 3 + Double(place)) * 1.2, y: floor - 3, size: 12, color: GizmoColors.orange)
        }
        if room.waiting > shown {
            context.draw(Text("+\(room.waiting - shown)").font(.caption.weight(.bold)).foregroundColor(GizmoColors.orange),
                         at: CGPoint(x: 4, y: floor - 20), anchor: .leading)
        }

        // Tokens on the belt: more of them, moving faster, the faster the server writes.
        if room.flow > 0 {
            let dots = max(2, min(7, Int((log(room.flow + 1) * 1.4).rounded())))
            let speed = 0.35 + min(1.2, room.flow / 80), span = width - 6 - right
            for dot in 0..<dots {
                let along = (t * speed + Double(dot) / Double(dots)).truncatingRemainder(dividingBy: 1)
                let circle = Path(ellipseIn: CGRect(x: right + 2 + along * span - 2.2, y: floor - 2.2, width: 4.4, height: 4.4))
                context.fill(circle, with: .color(GizmoColors.blue.opacity(min(1, (1 - along) * 3))))
            }
        }
        // A finished request leaves as a parcel.
        for start in leaving {
            let gone = date.timeIntervalSince(start) / 1.4
            guard gone >= 0, gone <= 1 else { continue }
            box(&context, x: right + 6 + gone * (width - 14 - right), y: floor - 3, size: 12, color: .green, opacity: min(1, (1 - gone) * 4))
        }

        // Gizmo's wrench marks a room the Doctor has something to say about.
        if !room.trouble.isEmpty {
            let x = right - 16, y = top + 16, radius = 10 + sin(t * 4) * 0.8
            context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)), with: .color(GizmoColors.orange))
            context.draw(Text("!").font(.callout.weight(.bold)).foregroundColor(.white), at: CGPoint(x: x, y: y))
        }
        if dark {
            context.draw(Text("lights off").font(.caption).foregroundColor(ink(0.4)), at: CGPoint(x: width / 2, y: top + (bottom - top) / 2))
        }
    }
}
