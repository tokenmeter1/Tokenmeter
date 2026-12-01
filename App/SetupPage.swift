import SwiftUI

// Setup: how the coding agents of this Mac (or of another member of the mesh) reach their models and their tools,
// as Tokenmeter sees it right now, and what would let it see more. Welcome's tour draws the same kind of
// picture in three steps. Both are laid out in App/SetupMap.swift and shared with the KDE window
// (Linux/kde/ui/SetupPage.qml, SetupTourCard.qml); the background service answers them as `GET /setup/map`.

/// Reads the Setup page from the service, or works it out here while the service doesn't answer.
enum SetupLink {
    static func read(machine: String) async -> SetupAnswer {
        let path = machine == "here" ? "/setup/map" : "/setup/map?machine=" + (machine.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? machine)
        let asked = await Task.detached { () -> SetupAnswer? in
            guard let reply = ServiceLink.request("GET", path, timeout: 6), reply.code == 200 else { return nil }
            return try? JSONDecoder().decode(SetupAnswer.self, from: reply.body)
        }.value
        if let asked { return asked }
        return await MainActor.run {
            var answer = SetupMap.current(machine: StatusReport.machineName, servicePort: ServiceLink.port)
            answer.machines = [.init(id: "here", name: StatusReport.machineName)]
            return answer
        }
    }

    /// Does a fix's button (`setup-fix:` actions). Returns what went wrong, or nil.
    static func fix(_ id: String) async -> String? {
        let sent = await Task.detached { ServiceLink.request("POST", "/setup/fix", json: ["fix": id], timeout: 8) }.value
        if let sent {
            return sent.code == 200 ? nil : (String(data: sent.body, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return await MainActor.run { SetupMap.fix(id) }
    }
}

extension RoomColors {
    /// A tone of App/SetupMap.swift ("violet", "amber", "ink"…).
    static func setup(_ tone: String) -> Color {
        switch tone {
        case "violet": return violet
        case "blue": return blue
        case "green": return green
        case "amber": return amber
        case "teal": return of("teal")
        case "ink": return ink
        default: return grey
        }
    }
    static let field = color("#0D1320")
    static let soft = color("#C5CCDB")
    static let faint = color("#5D6A84")
}

/// A `SetupSheet` drawn at the width it is given: lines on a canvas, boxes over them. Drawn again only when the
/// sheet changes; nothing moves.
struct SetupSheetView: View {
    let sheet: SetupSheet

    var body: some View {
        GeometryReader { geometry in
            let scale = min(1.25, geometry.size.width / max(1, sheet.width))
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    context.scaleBy(x: scale, y: scale)
                    for edge in sheet.edges { Self.draw(edge, in: &context) }
                }
                ForEach(sheet.nodes) { node in
                    SetupNodeView(node: node, scale: scale)
                        .frame(width: node.width * scale, height: node.height * scale)
                        .offset(x: node.x * scale, y: node.y * scale)
                }
            }
        }
        .aspectRatio(sheet.width / max(1, sheet.height), contentMode: .fit)
    }

    private static func draw(_ edge: SetupSheet.Edge, in context: inout GraphicsContext) {
        let colour = RoomColors.setup(edge.tone)
        let points = stride(from: 0, to: edge.points.count - 1, by: 2).map { CGPoint(x: edge.points[$0], y: edge.points[$0 + 1]) }
        let alpha = edge.kind == "idle" ? 0.28 : edge.dim ? 0.38 : 1.0
        context.opacity = alpha
        if points.count >= 2 {
            var path = Path()
            path.addLines(points)
            let width: CGFloat = edge.kind == "pipe" ? 3.2 : edge.kind == "direct" ? 2.6 : edge.kind == "idle" ? 3 : 1.8
            let dash: [CGFloat] = edge.kind == "trace" ? [3, 5] : edge.kind == "direct" ? [9, 6] : []
            context.stroke(path, with: .color(colour), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash))
            let end = points[points.count - 1], before = points[points.count - 2]
            head(at: end, angle: atan2(end.y - before.y, end.x - before.x), size: edge.kind == "trace" ? 7 : 9, colour: colour, in: &context)
            if edge.kind == "pipe" || edge.kind == "idle" { packets(from: points[0], to: points[1], colour: colour, in: &context) }
        }
        context.opacity = alpha
        if !edge.tag.isEmpty { tag(edge, in: &context) }
        if !edge.label.isEmpty {
            let text = Text(edge.label).font(.system(size: 11.5, weight: .semibold)).foregroundColor(edge.kind == "note" ? RoomColors.muted : colour)
            context.draw(text, at: CGPoint(x: edge.labelX, y: edge.labelY - 4), anchor: edge.labelAnchor == "start" ? .leading : .center)
        }
        context.opacity = 1
    }

    private static func head(at point: CGPoint, angle: CGFloat, size: CGFloat, colour: Color, in context: inout GraphicsContext) {
        var path = Path()
        path.move(to: point)
        path.addLine(to: CGPoint(x: point.x - size * cos(angle - 0.45), y: point.y - size * sin(angle - 0.45)))
        path.addLine(to: CGPoint(x: point.x - size * cos(angle + 0.45), y: point.y - size * sin(angle + 0.45)))
        path.closeSubpath()
        context.fill(path, with: .color(colour))
    }

    private static func packets(from start: CGPoint, to end: CGPoint, colour: Color, in context: inout GraphicsContext) {
        for step in 1...3 {
            let t = CGFloat(step) / 4
            let centre = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
            let dot = Path(ellipseIn: CGRect(x: centre.x - 4.2, y: centre.y - 4.2, width: 8.4, height: 8.4))
            context.fill(dot, with: .color(colour))
            context.stroke(dot, with: .color(RoomColors.background), lineWidth: 1.5)
        }
    }

    private static func tag(_ edge: SetupSheet.Edge, in context: inout GraphicsContext) {
        let text = Text(edge.tag).font(.system(size: 11, design: .monospaced)).foregroundColor(RoomColors.soft)
        let resolved = context.resolve(text)
        let size = resolved.measure(in: CGSize(width: 400, height: 40))
        let box = CGRect(x: edge.tagX - size.width / 2 - 6, y: edge.tagY - 12, width: size.width + 12, height: 17)
        let shape = Path(roundedRect: box, cornerRadius: 5)
        context.fill(shape, with: .color(RoomColors.field))
        context.stroke(shape, with: .color(RoomColors.line), lineWidth: 1)
        context.draw(resolved, at: CGPoint(x: box.midX, y: box.midY), anchor: .center)
    }
}

/// One box of a sheet: an icon, a title, a second line, a port tag and a pill.
struct SetupNodeView: View {
    let node: SetupSheet.Node
    let scale: CGFloat

    private var ink: Color { RoomColors.setup(node.tone) }
    private var glyph: String {
        switch node.kind {
        case "agent", "app": return "terminal"
        case "service": return "dot.radiowaves.left.and.right"
        case "engineProxy", "mcpProxy": return "arrow.left.arrow.right"
        case "server": return "server.rack"
        case "tool": return "hammer"
        default: return "circle"
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            plate
            HStack(alignment: .top, spacing: 10 * scale) {
                Image(systemName: glyph)
                    .font(.system(size: 12 * scale, weight: .bold))
                    .foregroundStyle(ink)
                    .frame(width: 26 * scale, height: 26 * scale)
                    .background(ink.opacity(0.18), in: RoundedRectangle(cornerRadius: 7 * scale))
                VStack(alignment: .leading, spacing: 2 * scale) {
                    Text(node.title).font(.system(size: max(10, 13.5 * scale), weight: .semibold)).foregroundStyle(RoomColors.ink).lineLimit(1)
                    Text(node.detail).font(.system(size: max(9, 11.5 * scale))).foregroundStyle(RoomColors.muted).lineLimit(1)
                }
            }
            .padding(.leading, 12 * scale).padding(.top, 11 * scale).padding(.trailing, 8 * scale)
            footer
        }
        .opacity(node.state == "dim" ? 0.45 : node.state == "ghost" ? 0.4 : 1)
    }

    @ViewBuilder private var plate: some View {
        let shape = RoundedRectangle(cornerRadius: 11)
        if node.state == "ghost" {
            shape.strokeBorder(RoomColors.muted, style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
        } else if node.state == "new" {
            shape.fill(RoomColors.raised)
                .overlay(shape.strokeBorder(ink, lineWidth: 2))
                .background(RoundedRectangle(cornerRadius: 16).stroke(ink.opacity(0.28), lineWidth: 6).padding(-5))
        } else {
            shape.fill(RoomColors.raised).overlay(shape.strokeBorder(RoomColors.line))
        }
    }

    private var footer: some View {
        VStack {
            Spacer(minLength: 0)
            HStack {
                if !node.port.isEmpty {
                    Text(node.port).font(.system(size: max(9, 11.5 * scale), design: .monospaced)).foregroundStyle(RoomColors.ink)
                        .padding(.horizontal, 7 * scale).padding(.vertical, 1)
                        .background(RoomColors.field, in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(RoomColors.line))
                }
                Spacer(minLength: 4)
                if !node.badge.isEmpty { badge }
            }
            .padding(.horizontal, 10 * scale).padding(.bottom, 7 * scale)
        }
    }

    private var badge: some View {
        let colour = RoomColors.setup(node.badgeTone)
        return Text(node.badge).font(.system(size: max(9, 10.5 * scale), weight: .semibold)).foregroundStyle(colour)
            .padding(.horizontal, 7 * scale).padding(.vertical, 1)
            .background(colour.opacity(0.16), in: Capsule())
    }
}

/// What the two kinds of line are, under every sheet.
struct SetupLegend: View {
    var body: some View {
        HStack(spacing: 24) {
            HStack(spacing: 8) {
                Capsule().fill(RoomColors.violet).frame(width: 26, height: 3)
                Text(SetupSheet.legendPipe)
            }
            HStack(spacing: 8) {
                Line().stroke(RoomColors.blue, style: StrokeStyle(lineWidth: 1.8, dash: [3, 5])).frame(width: 26, height: 2)
                Text(SetupSheet.legendTrace)
            }
        }
        .font(.sized(.caption)).foregroundStyle(RoomColors.muted)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return path
        }
    }
}

/// Gizmo under a speech bubble. Still: a moving Gizmo would redraw the window nonstop while the page shows.
struct GizmoSays: View {
    let text: String
    let mood: String

    private var gizmoMood: GizmoMood {
        switch mood {
        case "bored": return .bored
        case "busy": return .busy
        case "concerned": return .concerned
        case "overwhelmed": return .overwhelmed
        default: return .content
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("GIZMO").font(.system(size: TextLook.pt(10), weight: .bold)).kerning(0.6).foregroundStyle(RoomColors.color("#5D6A84"))
                Text(text).font(.system(size: TextLook.pt(13))).foregroundStyle(RoomColors.color("#1B2336")).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 13).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoomColors.color("#F2F4FB"), in: RoundedRectangle(cornerRadius: 12))
            GizmoAvatar(stage: 0, mood: gizmoMood, accessories: [.vest], still: true)
                .frame(width: 120, height: 120)
        }
        .frame(width: 220)
    }
}

struct SetupPage: View {
    @ObservedObject private var store = AppStore.shared
    @State private var answer: SetupAnswer?
    @State private var machine = "here"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if let answer {
                    counts(answer)
                    stage(answer).card()
                    cards(answer)
                }
                Text("Tokenmeter only reads what already passes by: nothing is sent to test a line. A proxy passes each request and its reply on unchanged and keeps the numbers; a reporter writes events, never what was said.")
                    .font(.sized(.caption)).foregroundStyle(RoomColors.faint).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 24)
            .frame(maxWidth: 1180, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        // Read again every few seconds, and at once after a fix or another machine picked.
        .task(id: "\(machine)|\(store.setupRevision)") {
            while !Task.isCancelled {
                let now = await SetupLink.read(machine: machine)
                answer = now
                if machine == "here" { store.setupImprove = now.improve }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Setup").font(.system(size: TextLook.pt(26), weight: .bold))
                Text("What Tokenmeter sees on \(answer?.machine ?? StatusReport.machineName) right now, and what would let it see more")
                    .font(.system(size: TextLook.pt(15))).foregroundStyle(RoomColors.blue)
            }
            Spacer(minLength: 12)
            if let machines = answer?.machines, machines.count > 1 {
                Picker("Machine", selection: $machine) {
                    ForEach(machines, id: \.id) { choice in Text(choice.name).tag(choice.id) }
                }
                .labelsHidden()
                .frame(width: 180)
            }
            Button("Replay the Tour") { store.perform("tour") }
        }
    }

    private func counts(_ answer: SetupAnswer) -> some View {
        HStack(spacing: 8) {
            if answer.lines > 0 {
                pill("\(answer.seen) of \(answer.lines) lines seen", RoomColors.green)
            }
            if answer.improve > 0 {
                pill("\(answer.improve) to improve", RoomColors.amber)
            }
            Text(answer.remote ? "read from \(answer.machine) through the mesh" : "updates by itself")
                .font(.sized(.caption)).foregroundStyle(RoomColors.muted)
        }
    }

    private func pill(_ text: String, _ colour: Color) -> some View {
        Text(text).font(.sized(.caption)).foregroundStyle(colour)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(colour.opacity(0.14), in: Capsule())
    }

    private func stage(_ answer: SetupAnswer) -> some View {
        HStack(alignment: .top, spacing: 16) {
            GizmoSays(text: answer.gizmo, mood: answer.mood)
            VStack(alignment: .leading, spacing: 10) {
                SetupSheetView(sheet: answer.sheet)
                SetupLegend()
                if let empty = answer.empty {
                    Text(empty).foregroundStyle(RoomColors.soft).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func cards(_ answer: SetupAnswer) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 12, alignment: .top)], spacing: 12) {
            ForEach(answer.cards) { card in SetupCardView(card: card) }
        }
    }
}

/// One of the cards under the Setup page's picture.
struct SetupCardView: View {
    let card: SetupAnswer.Card
    @ObservedObject private var store = AppStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Circle().fill(RoomColors.setup(card.tone)).frame(width: 9, height: 9)
                Text(card.title.uppercased()).font(.system(size: TextLook.pt(11), weight: .bold)).kerning(0.7).foregroundStyle(RoomColors.muted)
            }
            Text(card.detail).foregroundStyle(RoomColors.soft).fixedSize(horizontal: false, vertical: true)
            if !card.ports.isEmpty {
                Text(card.ports).font(.system(size: TextLook.pt(11), design: .monospaced))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(RoomColors.field, in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(RoomColors.line))
            }
            // Its button, or that it works, on a line of its own so a long title never runs out of the card.
            HStack {
                Spacer(minLength: 4)
                action
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    @ViewBuilder private var action: some View {
        if !card.button.isEmpty {
            if card.tone == "amber" {
                Button(card.button) { store.perform(card.action) }.buttonStyle(.borderedProminent)
            } else {
                Button(card.button) { store.perform(card.action) }.buttonStyle(.bordered)
            }
        } else if card.tone == "green" {
            Text("Seen working").font(.sized(.caption)).foregroundStyle(RoomColors.green)
        }
    }
}

/// Welcome's tour: Gizmo builds the picture in three steps, each with why it is done this way, the ports in
/// and out, and what Tokenmeter keeps and never keeps; its button does the step here. The last step's button
/// opens the Setup page.
struct SetupTourCard: View {
    let tour: SetupTour
    @Binding var step: Int
    var skip: () -> Void
    var finish: () -> Void
    @ObservedObject private var store = AppStore.shared

    private var current: SetupTour.Step? { tour.steps.indices.contains(step) ? tour.steps[step] : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            tabs
            if let current {
                HStack(alignment: .top, spacing: 14) {
                    GizmoSays(text: current.bubble, mood: current.mood)
                    VStack(alignment: .leading, spacing: 10) {
                        SetupSheetView(sheet: current.sheet)
                        SetupLegend()
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 12, alignment: .top)], spacing: 12) {
                    why(current)
                    ports(current)
                    kept(current)
                }
                footer(current)
            }
        }
        .card()
    }

    private var tabs: some View {
        HStack(spacing: 8) {
            ForEach(Array(tour.steps.enumerated()), id: \.element.id) { index, item in
                tab(index, item)
                if index < tour.steps.count - 1 { Rectangle().fill(RoomColors.line).frame(width: 22, height: 1) }
            }
            Spacer(minLength: 8)
            Text("Step \(step + 1) of \(tour.steps.count)").font(.sized(.caption)).foregroundStyle(RoomColors.muted)
        }
    }

    private func tab(_ index: Int, _ item: SetupTour.Step) -> some View {
        let on = index == step
        let ticked = item.done && !on
        return Button { step = index } label: {
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(ticked ? RoomColors.green : Color.clear)
                    Circle().strokeBorder(ticked ? RoomColors.green : on ? RoomColors.blue : RoomColors.faint, lineWidth: 1.4)
                    Text(ticked ? "✓" : "\(item.number)").font(.system(size: TextLook.pt(11), weight: .semibold))
                        .foregroundStyle(ticked ? RoomColors.background : on ? RoomColors.blue : RoomColors.muted)
                }
                .frame(width: 22, height: 22)
                Text(item.name).foregroundStyle(on ? RoomColors.ink : RoomColors.muted)
            }
            .padding(.leading, 6).padding(.trailing, 12).padding(.vertical, 5)
            .background(RoomColors.raised, in: Capsule())
            .overlay(Capsule().strokeBorder(on ? RoomColors.blue : RoomColors.line))
        }
        .buttonStyle(.plain)
    }

    private func panel<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: TextLook.pt(11), weight: .bold)).kerning(0.7).foregroundStyle(RoomColors.muted)
            content()
        }
        .padding(13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoomColors.raised, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(RoomColors.line))
    }

    private func why(_ step: SetupTour.Step) -> some View {
        panel("WHY THIS WAY") {
            Text(step.why).foregroundStyle(RoomColors.soft).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func ports(_ step: SetupTour.Step) -> some View {
        panel("PORTS IN / OUT") {
            ForEach(Array(step.ports.enumerated()), id: \.offset) { _, port in
                HStack(alignment: .top, spacing: 8) {
                    Text(port.what).foregroundStyle(RoomColors.muted).frame(width: 110, alignment: .leading)
                    Text(portLine(port)).fixedSize(horizontal: false, vertical: true)
                }
                .font(.sized(.caption))
            }
        }
    }

    private func portLine(_ port: SetupTour.Port) -> AttributedString {
        var line = AttributedString("")
        if !port.direction.isEmpty {
            var way = AttributedString(port.direction.uppercased() + " ")
            way.foregroundColor = port.direction == "in" ? RoomColors.green : RoomColors.violet
            way.font = Font.system(size: TextLook.pt(11), weight: .bold)
            line += way
        }
        if !port.value.isEmpty {
            var value = AttributedString(port.value + " ")
            value.font = Font.system(size: TextLook.pt(11), design: .monospaced)
            value.foregroundColor = RoomColors.ink
            line += value
        }
        var note = AttributedString(port.note)
        note.foregroundColor = RoomColors.soft
        line += note
        return line
    }

    private func kept(_ step: SetupTour.Step) -> some View {
        panel("WHAT TOKENMETER KEEPS") {
            chips(step.keep, colour: RoomColors.blue, struck: false)
            Text("NEVER KEPT").font(.system(size: TextLook.pt(11), weight: .bold)).kerning(0.7).foregroundStyle(RoomColors.muted)
            chips(step.never, colour: RoomColors.red, struck: true)
        }
    }

    private func chips(_ words: [String], colour: Color, struck: Bool) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 5, alignment: .leading)], alignment: .leading, spacing: 5) {
            ForEach(words, id: \.self) { word in
                Text(word).strikethrough(struck).font(.sized(.caption)).foregroundStyle(colour).lineLimit(1)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(colour.opacity(0.13), in: Capsule())
            }
        }
    }

    private func footer(_ current: SetupTour.Step) -> some View {
        HStack(spacing: 10) {
            Button(step > 0 ? "Back" : "Skip the Tour") {
                if step > 0 { step -= 1 } else { skip() }
            }
            Spacer(minLength: 8)
            Text(current.note).font(.sized(.caption)).foregroundStyle(current.done ? RoomColors.green : RoomColors.muted)
                .multilineTextAlignment(.trailing)
            if !current.button.isEmpty {
                Button(current.button) { store.perform(current.action) }
            }
            Button(step < tour.steps.count - 1 ? "Next" : "Show Me My Setup") {
                if step < tour.steps.count - 1 { step += 1 } else { finish() }
            }
            .buttonStyle(.borderedProminent)
        }
    }
}
