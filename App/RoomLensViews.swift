import SwiftUI

/// The Machine Room's Topology and Performance lenses on the Mac. Everything they show was worked out by
/// `RoomTopology` and `RoomMeasures` (RoomLenses.swift), which the Linux service sends to the KDE app too, so
/// these only lay it out.

// MARK: - The Topology lens

/// Who sends requests, the engines on each machine and the models they hold. The scene places its boxes on a
/// sheet 860 wide; here the sheet is stretched across the room there is, with the boxes growing a little less
/// than the gaps between them so the words stay a readable size.
struct RoomTopologyView: View {
    let topology: RoomTopology
    /// The room the lens has, across.
    let width: Double
    /// A double-click on an engine goes inside its building.
    var enter: (String) -> Void = { _ in }

    @State private var hover: Hovered?

    /// What the pointer is over, and where it is.
    private struct Hovered: Equatable {
        var kind: String
        var id: String
        var tip: RoomTopology.Tip
        var at: CGPoint
    }

    /// The sheet at the size it is drawn.
    private struct Sheet {
        var width: Double
        var across: Double
        var k: Double
        init(width: Double) {
            self.width = width
            across = width / RoomTopology.width
            k = max(0.7, min(1.3, across))
        }
        var box: Double { RoomTopology.box * k }
        var clientX: Double { RoomTopology.clientX * across }
        var clientWidth: Double { RoomTopology.clientWidth * k }
        var engineWidth: Double { RoomTopology.engineWidth * k }
        var engineX: Double { (RoomTopology.engineX + RoomTopology.engineWidth / 2) * across - engineWidth / 2 }
        var modelWidth: Double { RoomTopology.modelWidth * k }
        var modelX: Double { (RoomTopology.modelX + RoomTopology.modelWidth) * across - modelWidth }
    }

    private static let cardWidth = 280.0
    private static let boxFill = RoomColors.color("#212C42")
    private static let boxLine = RoomColors.color("#2B3751")

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Topology").font(.system(size: 16, weight: .bold)).foregroundStyle(RoomColors.ink).padding(.bottom, 6)
            Text("Machines, endpoints, engines and models as observed. A solid blue line is traffic Tokenmeter has seen, through the proxy, an agent report or the engine's own list. A dashed line means the engine is reachable but its clients are not known. Hover any box for its figures, and double-click an engine to go inside it.")
                .font(.system(size: 13)).foregroundStyle(RoomColors.muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 640, alignment: .leading)
                .padding(.bottom, 14)
            if topology.engines.isEmpty {
                Text("No engine is running yet.").font(.system(size: 12)).foregroundStyle(RoomColors.muted)
            } else {
                diagram(Sheet(width: max(320, width - 32)))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoomColors.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(RoomColors.ink.opacity(0.08)))
    }

    private func diagram(_ sheet: Sheet) -> some View {
        let k = sheet.k, height = topology.height * k
        return ZStack(alignment: .topLeading) {
            Canvas { context, _ in draw(sheet, &context) }
                .frame(width: sheet.width, height: height)
            heading("CLIENTS", size: 11 * k).offset(x: sheet.clientX, y: 12 * k)
            heading("ENGINES BY MACHINE", size: 11 * k).offset(x: sheet.engineX + 10 * k, y: 12 * k)
            heading("MODELS", size: 11 * k).offset(x: sheet.modelX + 10 * k, y: 12 * k)
            ForEach(topology.frames) { frame in
                Text(frame.name).font(.system(size: max(9, 9.5 * k))).kerning(1)
                    .foregroundStyle(RoomColors.color("#6C7892"))
                    .offset(x: sheet.engineX - 16 * k, y: (frame.y + frame.height + 4) * k)
            }
            ForEach(topology.clients) { client in
                node(client.name, client.via, dim: !client.known, lit: lit("client", client.id), width: sheet.clientWidth, k: k)
                    .offset(x: sheet.clientX, y: client.y * k)
            }
            ForEach(topology.engines) { engine in
                node(engine.name, engine.status, dim: engine.dim, lit: lit("engine", engine.id), width: sheet.engineWidth, k: k)
                    .offset(x: sheet.engineX, y: engine.y * k)
                node(engine.model, engine.holds, dim: engine.dim, lit: lit("model", engine.id), width: sheet.modelWidth, k: k)
                    .offset(x: sheet.modelX, y: engine.y * k)
            }
            if let hover { card(hover, sheet: sheet) }
        }
        .frame(width: sheet.width, height: height, alignment: .topLeading)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): hover = found(at: point, sheet)
            case .ended: hover = nil
            }
        }
        .onTapGesture(count: 2) {
            if let hover, hover.kind == "engine" { enter(hover.id) }
        }
        // A refresh while the pointer rests on a box brings that box's new figures to its card.
        .onChange(of: topology) {
            if let at = hover?.at { hover = found(at: at, sheet) }
        }
    }

    private func lit(_ kind: String, _ id: String) -> Bool { hover?.kind == kind && hover?.id == id }

    private func heading(_ words: String, size: Double) -> some View {
        Text(words).font(.system(size: size)).kerning(1).foregroundStyle(RoomColors.muted)
    }

    /// One box: a name, and a quieter line under it.
    private func node(_ title: String, _ sub: String, dim: Bool, lit: Bool, width: Double, k: Double) -> some View {
        VStack(alignment: .leading, spacing: 2 * k) {
            Text(title).font(.system(size: 13 * k, weight: .semibold)).foregroundStyle(RoomColors.ink)
                .lineLimit(1).truncationMode(.middle)
            Text(sub).font(.system(size: 11 * k)).foregroundStyle(RoomColors.muted).lineLimit(1)
        }
        .padding(.horizontal, 12 * k)
        .frame(width: width, height: RoomTopology.box * k, alignment: .leading)
        .background(Self.boxFill, in: RoundedRectangle(cornerRadius: 9 * k))
        .overlay(RoundedRectangle(cornerRadius: 9 * k).stroke(lit ? RoomColors.ink.opacity(0.35) : Self.boxLine))
        .opacity(dim ? 0.5 : 1)
    }

    /// The frames round each machine's engines and the lines between the boxes.
    private func draw(_ sheet: Sheet, _ context: inout GraphicsContext) {
        let k = sheet.k
        for frame in topology.frames {
            let rect = CGRect(x: sheet.engineX - 20 * k, y: frame.y * k, width: RoomTopology.frameWidth * k, height: frame.height * k)
            context.stroke(Path(roundedRect: rect, cornerRadius: 12 * k), with: .color(Self.boxLine),
                           style: StrokeStyle(lineWidth: 1, dash: frame.dashed ? [4, 4] : []))
        }
        // From a client to each engine it asked: solid blue when seen, dashed grey when not known.
        let from = sheet.clientX + sheet.clientWidth, to = sheet.engineX, bend = (to - from) / 2
        for client in topology.clients {
            let y1 = (client.y + RoomTopology.box / 2) * k
            for id in client.to {
                guard let engine = topology.engines.first(where: { $0.id == id }) else { continue }
                let y2 = (engine.y + RoomTopology.box / 2) * k
                var path = Path()
                path.move(to: CGPoint(x: from, y: y1))
                path.addCurve(to: CGPoint(x: to, y: y2), control1: CGPoint(x: from + bend, y: y1),
                              control2: CGPoint(x: from + bend, y: y2))
                context.stroke(path, with: .color(client.known ? RoomColors.blue : RoomColors.grey),
                               style: StrokeStyle(lineWidth: client.known ? 2 : 1.5, lineCap: .round, dash: client.known ? [] : [4, 5]))
            }
        }
        // From an engine to the model it holds.
        for engine in topology.engines {
            let y = (engine.y + RoomTopology.box / 2) * k
            var path = Path()
            path.move(to: CGPoint(x: sheet.engineX + sheet.engineWidth, y: y))
            path.addLine(to: CGPoint(x: sheet.modelX, y: y))
            context.stroke(path, with: .color(engine.dim ? RoomColors.grey : RoomColors.violet),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: engine.dim ? [4, 5] : []))
        }
    }

    /// The box under the pointer, if any.
    private func found(at point: CGPoint, _ sheet: Sheet) -> Hovered? {
        let k = sheet.k
        func inside(_ left: Double, _ top: Double, _ width: Double) -> Bool {
            point.x >= left && point.x <= left + width && point.y >= top && point.y <= top + sheet.box
        }
        for client in topology.clients where inside(sheet.clientX, client.y * k, sheet.clientWidth) {
            return Hovered(kind: "client", id: client.id, tip: client.tip, at: point)
        }
        for engine in topology.engines {
            if inside(sheet.engineX, engine.y * k, sheet.engineWidth) {
                return Hovered(kind: "engine", id: engine.id, tip: engine.tip, at: point)
            }
            if inside(sheet.modelX, engine.y * k, sheet.modelWidth) {
                return Hovered(kind: "model", id: engine.id, tip: engine.modelTip, at: point)
            }
        }
        return nil
    }

    /// The hover card: the box's name, its state, then each figure and what it is. It stands beside the
    /// pointer, never under it, and takes no part in hit-testing, so it cannot take the pointer from the box
    /// it describes.
    private func card(_ hover: Hovered, sheet: Sheet) -> some View {
        let tip = hover.tip, outer = Self.cardWidth + 24
        return VStack(alignment: .leading, spacing: 6) {
            Text(tip.title).font(.callout.weight(.semibold)).foregroundStyle(RoomColors.ink)
            if !tip.status.isEmpty {
                HStack(spacing: 6) {
                    Circle().fill(RoomColors.of(tip.tone)).frame(width: 8, height: 8)
                    Text(tip.status).font(.caption).foregroundStyle(RoomColors.ink)
                }
            }
            if !tip.sub.isEmpty {
                Text(tip.sub).font(.caption).foregroundStyle(RoomColors.ink.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
            }
            if !tip.rows.isEmpty { Divider().overlay(RoomColors.ink.opacity(0.15)) }
            ForEach(Array(tip.rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(row.first ?? "").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(RoomColors.ink)
                        .frame(width: 62, alignment: .trailing)
                    Text(row.count > 1 ? row[1] : "").font(.caption).foregroundStyle(RoomColors.ink.opacity(0.65))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
            if !tip.foot.isEmpty {
                Text(tip.foot).font(.caption).foregroundStyle(RoomColors.ink.opacity(0.55)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: Self.cardWidth, alignment: .leading)
        .padding(12)
        .background(RoomColors.surface.opacity(0.98), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(RoomColors.ink.opacity(0.14)))
        // On the pointer's right, or on its left when there is no room on its right.
        .offset(x: hover.at.x + 16 + outer + 8 <= sheet.width || hover.at.x - 16 - outer < 8
                    ? max(8, hover.at.x + 16) : hover.at.x - 16 - outer,
                y: max(0, hover.at.y - 30))
        .allowsHitTesting(false)
    }
}

// MARK: - The Performance lens

/// One measure per panel, so buildings and machines compare on a shared scale. A figure nobody reports is
/// named where its bar would be.
struct RoomMeasuresView: View {
    let measures: RoomMeasures
    /// The room the lens has, across.
    let width: Double

    private var empty: Bool { measures.panels.allSatisfy { $0.bars.isEmpty } }

    var body: some View {
        let inner = max(280, width - 32)
        let count = inner >= 780 ? 3 : inner >= 500 ? 2 : 1
        return VStack(alignment: .leading, spacing: 0) {
            Text("Performance").font(.system(size: 16, weight: .bold)).foregroundStyle(RoomColors.ink).padding(.bottom, 6)
            Text("One measure per panel, so buildings compare on a shared scale. A figure an engine does not report is named, not drawn as zero.")
                .font(.system(size: 13)).foregroundStyle(RoomColors.muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 620, alignment: .leading)
                .padding(.bottom, 14)
            if empty {
                Text("No engine is running yet.").font(.system(size: 12)).foregroundStyle(RoomColors.muted)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 22, alignment: .top), count: count),
                          alignment: .leading, spacing: 22) {
                    ForEach(measures.panels) { panel in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(panel.title.uppercased()).font(.system(size: 11, weight: .semibold)).kerning(1)
                                .foregroundStyle(RoomColors.muted).padding(.bottom, 8)
                            ForEach(panel.bars) { bar in row(bar) }
                        }
                    }
                }
                Button("These are the figures of this moment and the last hour. Open Performance for the history.") {
                    AppStore.shared.page = .performance
                }
                .buttonStyle(.plain)
                .font(.system(size: 12)).foregroundStyle(RoomColors.muted)
                .padding(.top, 18)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoomColors.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(RoomColors.ink.opacity(0.08)))
    }

    /// A name, then its bar on the panel's scale and the figure, or the reason there is no figure.
    private func row(_ bar: RoomMeasures.Bar) -> some View {
        GeometryReader { geometry in
            let name = (Double(geometry.size.width) * 0.46).rounded(), figure = 58.0
            let track = max(0, Double(geometry.size.width) - name - figure)
            HStack(spacing: 0) {
                Text(bar.name).font(.system(size: 12)).foregroundStyle(RoomColors.ink)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(width: max(0, name - 10), alignment: .leading)
                    .padding(.trailing, 10)
                if bar.share >= 0 {
                    ZStack(alignment: .leading) {
                        Capsule().fill(RoomColors.ink.opacity(0.07))
                        // Never so short that it can't be seen.
                        Capsule().fill(RoomColors.violet).frame(width: max(4, track * max(0.015, bar.share)))
                    }
                    .frame(width: track, height: 8)
                    Text(bar.text).font(.system(size: 12).monospacedDigit()).foregroundStyle(RoomColors.ink)
                        .frame(width: figure, alignment: .trailing)
                } else {
                    Text(bar.text).font(.system(size: 11)).foregroundStyle(RoomColors.muted).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: 23)
        }
        .frame(height: 23)
        .help(bar.tip)
    }
}
