import SwiftUI

/// Topology: who talks to what, as observed in the last day. Clients, Tokenmeter's proxies, the engines on this
/// Mac and the connected machines, and the models they hold; each line says how it is known. `Topology.map`
/// (Topology.swift) lays it out on a sheet 900 wide, as the Linux service does for the KDE app; this stretches the
/// sheet across the room there is, the boxes growing a little less than the gaps so the words stay readable.
struct TopologyView: View {
    @State private var map: TopologyMap?
    @State private var hovered: String?

    var body: some View {
        PageScaffold(title: "Topology", subtitle: "Who sends requests, through what, to which engine and model, as observed in the last 24 hours. Each line says how Tokenmeter knows it. Click an engine to open its machine.") {
            legend
            if let map {
                if let empty = map.empty {
                    Text(empty).foregroundStyle(.secondary).padding(.top, 12)
                } else {
                    GeometryReader { proxy in
                        diagram(map, width: proxy.size.width)
                    }
                    .frame(height: map.height * scale(for: lastWidth))
                    .background(GeometryReader { proxy in
                        Color.clear.task(id: proxy.size.width) { lastWidth = proxy.size.width }
                    })
                    Text(TopologyMap.footnote).font(.caption).foregroundStyle(.secondary)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(40)
            }
        }
        .task {
            while !Task.isCancelled {
                let next = Topology.current()
                if next != map { map = next }
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    @State private var lastWidth = 900.0
    private func scale(for width: Double) -> Double { max(0.75, min(1.25, width / TopologyMap.width)) }

    /// A line's colour, as the grade dots have it: the engine's or agent's own word in the text colour, what
    /// Tokenmeter's proxy timed in blue, and what you declared dashed.
    private func ink(_ grade: String) -> Color { grade == "timed" ? Tone.blue : .primary }

    private var legend: some View {
        HStack(spacing: 18) {
            ForEach([("reported", "Measured or reported"), ("timed", "Timed by the proxy"), ("declared", "Declared by you")], id: \.0) { item in
                HStack(spacing: 8) {
                    Canvas { context, size in
                        var path = Path()
                        path.move(to: CGPoint(x: 1, y: size.height / 2))
                        path.addLine(to: CGPoint(x: size.width - 1, y: size.height / 2))
                        context.stroke(path, with: .color(ink(item.0)), style: StrokeStyle(lineWidth: 2, dash: item.0 == "declared" ? [2, 2] : []))
                    }
                    .frame(width: 28, height: 10)
                    Text(item.1).font(.caption).foregroundStyle(.secondary)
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
                    context.stroke(Path(roundedRect: rect, cornerRadius: 12 * k), with: .color(.primary.opacity(0.18)),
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

            ForEach([("CLIENTS", TopologyMap.clientX), ("PROXY", TopologyMap.proxyX), ("ENGINES", TopologyMap.engineX), ("MODELS", TopologyMap.modelX)],
                    id: \.0) { heading in
                Text(heading.0).font(.system(size: 10 * k, weight: .semibold)).kerning(1).foregroundStyle(.secondary)
                    .offset(x: heading.1 * across, y: 2)
            }
            ForEach(map.frames) { frame in
                Text(frame.title).font(.system(size: 11 * k, weight: .semibold)).foregroundStyle(.secondary)
                    .opacity(frame.dashed ? 0.7 : 1)
                    .offset(x: TopologyMap.engineX * across, y: (frame.y + 6) * k)
            }
            // How each line to an engine is known, half way along it. A line to the proxy is short and its colour
            // says it; an engine's model needs no words.
            ForEach(map.edges.filter { $0.to.hasPrefix("engine|") }) { edge in
                if let a = byID[edge.from], let b = byID[edge.to] {
                    Text(edge.label + (edge.requests > 0 ? " · \(edge.requests)" : ""))
                        .font(.system(size: 10 * k))
                        .foregroundStyle(edge.grade == "timed" ? Tone.blue : .secondary)
                        .padding(.horizontal, 4)
                        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 3))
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

    private func box(_ node: TopologyMap.Node, k: Double) -> some View {
        let engine = node.kind == "engine", proxy = node.kind == "proxy"
        return HStack(spacing: 8 * k) {
            if engine { Circle().fill(color(node.tone)).frame(width: 8, height: 8) }
            VStack(alignment: .leading, spacing: 1) {
                Text(node.title).font(.system(size: 12 * k, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(node.detail).font(.system(size: 10 * k)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10 * k)
        .frame(width: node.width * k, height: TopologyMap.box * k)
        .background((proxy ? Tone.blue : Color.primary).opacity(hovered == node.id && engine ? 0.1 : 0.05), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(proxy ? Tone.blue.opacity(0.6) : Color.primary.opacity(0.16)))
        .opacity(node.dim ? 0.55 : 1)
        .help(node.title + "\n" + node.detail)
        .onHover { inside in hovered = inside ? node.id : (hovered == node.id ? nil : hovered) }
        .onTapGesture {
            guard engine else { return }
            let parts = node.id.split(separator: "|", omittingEmptySubsequences: false)
            if parts.count > 1 { AppStore.shared.server = String(parts[1]) }
        }
    }

    private func color(_ tone: String) -> Color {
        switch tone {
        case "green": return Tone.green
        case "amber": return Tone.amber
        case "red": return Tone.red
        default: return Tone.grey
        }
    }
}
