import SwiftUI

/// The Machine Room's Topology lens: who talks to what, as observed in the last day. Clients, Tokenmeter's proxies,
/// the engines on this Mac and the connected machines, and the models they hold; each line says how it is known.
/// `Topology.map` (Topology.swift) lays it out on a sheet 900 wide, as the Linux service does for the KDE app; this
/// stretches the sheet across the room there is, the boxes growing a little less than the gaps so the words stay
/// readable.
struct TopologyView: View {
    /// The room the lens has, across.
    let width: Double
    @State private var map: TopologyMap?
    @State private var hovered: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Topology").font(.system(size: 16, weight: .bold)).foregroundStyle(RoomColors.ink).padding(.bottom, 6)
            Text("Who sends requests, through what, to which engine and model, as observed in the last 24 hours. Each line says how Tokenmeter knows it. Click an engine to open its machine.")
                .font(.system(size: 13)).foregroundStyle(RoomColors.muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 680, alignment: .leading)
                .padding(.bottom, 12)
            legend.padding(.bottom, 12)
            if let map {
                if let empty = map.empty {
                    Text(empty).font(.system(size: 12)).foregroundStyle(RoomColors.muted)
                } else {
                    let sheet = max(320, width - 32)
                    diagram(map, width: sheet)
                    Text(TopologyMap.footnote).font(.system(size: 12)).foregroundStyle(RoomColors.muted).padding(.top, 12)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(40)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoomColors.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(RoomColors.ink.opacity(0.08)))
        .task {
            while !Task.isCancelled {
                let next = Topology.current()
                if next != map { map = next }
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    private func scale(for width: Double) -> Double { max(0.75, min(1.25, width / TopologyMap.width)) }

    /// A line's colour, as the grade dots have it: the engine's or agent's own word in the text colour, what
    /// Tokenmeter's proxy timed in blue, and what you declared dashed.
    private func ink(_ grade: String) -> Color { grade == "timed" ? RoomColors.blue : RoomColors.ink }

    private var legend: some View {
        HStack(spacing: 18) {
            ForEach([("reported", "Measured or reported"), ("timed", "Timed by the Engine Proxy"), ("declared", "Declared by you")], id: \.0) { item in
                HStack(spacing: 8) {
                    Canvas { context, size in
                        var path = Path()
                        path.move(to: CGPoint(x: 1, y: size.height / 2))
                        path.addLine(to: CGPoint(x: size.width - 1, y: size.height / 2))
                        context.stroke(path, with: .color(ink(item.0)), style: StrokeStyle(lineWidth: 2, dash: item.0 == "declared" ? [2, 2] : []))
                    }
                    .frame(width: 28, height: 10)
                    Text(item.1).font(.system(size: 12)).foregroundStyle(RoomColors.muted)
                }
            }
        }
    }

    private func diagram(_ map: TopologyMap, width: Double) -> some View {
        let across = width / TopologyMap.width, k = scale(for: width)
        let byID = Dictionary(map.nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func left(_ node: TopologyMap.Node) -> Double { node.x * across }
        let frameX = TopologyMap.engineX * across - 15 * k
        let frameWidth = TopologyMap.modelX * across + (TopologyMap.modelWidth + 15) * k - frameX
        return ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                for frame in map.frames {
                    let rect = CGRect(x: frameX, y: frame.y * k, width: frameWidth, height: frame.height * k)
                    context.stroke(Path(roundedRect: rect, cornerRadius: 12 * k), with: .color(RoomColors.ink.opacity(0.18)),
                                   style: StrokeStyle(lineWidth: 1, dash: frame.dashed ? [4, 4] : []))
                }
                for edge in map.edges {
                    guard let a = byID[edge.from], let b = byID[edge.to] else { continue }
                    let x1 = left(a) + a.width * k, y1 = (a.y + TopologyMap.box / 2) * k
                    let x2 = left(b), y2 = (b.y + TopologyMap.box / 2) * k, bend = (x2 - x1) / 2
                    var path = Path()
                    path.move(to: CGPoint(x: x1, y: y1))
                    path.addCurve(to: CGPoint(x: x2, y: y2), control1: CGPoint(x: x1 + bend, y: y1), control2: CGPoint(x: x1 + bend, y: y2))
                    let strength = a.dim || b.dim ? 0.35 : edge.label == "loaded" ? 0.45 : 0.85
                    context.stroke(path, with: .color(ink(edge.grade).opacity(strength)),
                                   style: StrokeStyle(lineWidth: edge.grade == "declared" ? 1.5 : 2, lineCap: .round,
                                                      dash: edge.grade == "declared" ? [3, 3] : []))
                }
            }
            .frame(width: width, height: map.height * k)

            ForEach([("CLIENTS", TopologyMap.clientX), ("ENGINE PROXY", TopologyMap.proxyX), ("ENGINES", TopologyMap.engineX), ("MODELS", TopologyMap.modelX)],
                    id: \.0) { heading in
                Text(heading.0).font(.system(size: 10 * k, weight: .semibold)).kerning(1).foregroundStyle(RoomColors.muted)
                    .offset(x: heading.1 * across, y: 2)
            }
            ForEach(map.frames) { frame in
                Text(frame.title).font(.system(size: 11 * k, weight: .semibold)).foregroundStyle(RoomColors.muted)
                    .opacity(frame.dashed ? 0.7 : 1)
                    .offset(x: TopologyMap.engineX * across, y: (frame.y + 6) * k)
            }
            // How each line to an engine is known, half way along it. A line to the proxy is short and its colour
            // says it; an engine's model needs no words.
            ForEach(map.edges.filter { $0.to.hasPrefix("engine|") }) { edge in
                if let a = byID[edge.from], let b = byID[edge.to] {
                    Text(edge.label + (edge.requests > 0 ? " · \(edge.requests)" : ""))
                        .font(.system(size: 10 * k))
                        .foregroundStyle(edge.grade == "timed" ? RoomColors.blue : RoomColors.muted)
                        .padding(.horizontal, 4)
                        .background(RoomColors.surface, in: RoundedRectangle(cornerRadius: 3))
                        .fixedSize()
                        .position(x: (left(a) + a.width * k + left(b)) / 2, y: ((a.y + b.y) / 2 + TopologyMap.box / 2) * k)
                }
            }
            ForEach(map.nodes) { node in
                box(node, k: k).offset(x: left(node), y: node.y * k)
            }
        }
        .frame(width: width, height: map.height * k, alignment: .topLeading)
    }

    // In steps with their types written out: as one expression the Mac compiler ran out of time checking it.
    private func box(_ node: TopologyMap.Node, k: Double) -> some View {
        let engine: Bool = node.kind == "engine", proxy: Bool = node.kind == "proxy"
        let lit: Bool = hovered == node.id && engine
        let fill: Color = (proxy ? RoomColors.blue : RoomColors.ink).opacity(lit ? 0.1 : 0.05)
        let edge: Color = proxy ? RoomColors.blue.opacity(0.6) : RoomColors.ink.opacity(0.16)
        let shape = RoundedRectangle(cornerRadius: 8)
        let width: CGFloat = CGFloat(node.width * k), height: CGFloat = CGFloat(TopologyMap.box * k)
        let tip: String = node.title + "\n" + node.detail
        return boxContent(node, k: k, engine: engine)
            .padding(.horizontal, CGFloat(10 * k))
            .frame(width: width, height: height)
            .background(fill, in: shape)
            .overlay(shape.stroke(edge))
            .opacity(node.dim ? 0.55 : 1)
            .help(tip)
            .onHover { inside in hover(node.id, inside) }
            .onTapGesture { if engine { open(node.id) } }
    }

    private func boxContent(_ node: TopologyMap.Node, k: Double, engine: Bool) -> some View {
        HStack(spacing: CGFloat(8 * k)) {
            if engine { Circle().fill(color(node.tone)).frame(width: 8, height: 8) }
            VStack(alignment: .leading, spacing: 1) {
                Text(node.title).font(.system(size: CGFloat(12 * k), weight: .semibold)).foregroundStyle(RoomColors.ink).lineLimit(1).truncationMode(.middle)
                Text(node.detail).font(.system(size: CGFloat(10 * k))).foregroundStyle(RoomColors.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private func hover(_ id: String, _ inside: Bool) {
        if inside { hovered = id } else if hovered == id { hovered = nil }
    }

    /// An engine's box opens its server's page: the id is "engine|<server>|…".
    private func open(_ id: String) {
        let parts: [Substring] = id.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count > 1 else { return }
        let server: String = String(parts[1])
        AppStore.shared.server = server
    }

    private func color(_ tone: String) -> Color { RoomColors.of(tone) }
}
