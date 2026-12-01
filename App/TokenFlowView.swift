import SwiftUI

/// "Where the Tokens Went" under a task on the Sessions page: one sentence, then a flow from what went into the
/// prompts, through how they were read (from the cache, read new, read again after the cache was lost), to what came
/// out and what was thrown away; then each band, opening the rows it was worked out from. The same as the KDE app's
/// fold and the web dashboard's.
struct TokenFlowFold: View {
    let task: XRay.Task
    let flow: XRay.TokenFlow
    @State private var shown = false
    @State private var open: String?

    static func color(_ key: String) -> Color {
        switch key {
        case "hit": return Tone.green
        case "new": return Tone.blue
        case "lost": return Tone.red
        case "thinking": return Tone.violet
        case "answer": return Tone.teal
        case "tool": return Tone.sky
        case "cancelled", "failed", "cut": return Tone.amber
        default: return Tone.slate
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { shown.toggle() } label: {
                Text((shown ? "▾ " : "› ") + "Where the Tokens Went").font(.sized(.caption)).bold()
            }
            .buttonStyle(.plain)
            Text(flow.sentence).font(.sized(.caption)).fixedSize(horizontal: false, vertical: true)
            if shown {
                TokenFlowChart(flow: flow).frame(height: 230)
                bands
                ForEach(flow.notes, id: \.self) { note in
                    Text(note).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Text(Self.footnote).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 4)
    }

    static let footnote = "Inputs and reads each add up to every prompt token read; outputs and what was thrown away to every token written. Estimated bands (hatched) are inferred: tool answers from how the prompt grew, a lost cache from a prompt that grew but found less than half of it cached, an output split from the streamed pieces. Seconds are each call's wait for its first token, shared over the tokens it read new."

    private var bands: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(flow.all, id: \.key) { band in bandLine(band) }
        }
    }

    private func bandLine(_ band: XRay.TokenFlow.Band) -> some View {
        let id = "\(task.id):\(band.key)"
        let opens = !band.evidence.isEmpty
        let mark: String = opens ? (open == id ? "  ▾" : "  ›") : ""
        let tail: String = "  " + XRay.TokenFlow.figure(band) + " · " + band.witness + (band.estimated ? " · estimated" : "") + mark
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(Self.color(band.key)).frame(width: 9, height: 9)
                (Text(band.label).bold() + Text(tail))
                    .font(.sized(.caption))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .contentShape(Rectangle())
            .onTapGesture { if opens { open = open == id ? nil : id } }
            if open == id {
                ForEach(Array(band.evidence.enumerated()), id: \.offset) { _, row in
                    Text(row).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 15)
                }
            }
        }
    }
}

/// The flow itself, drawn from `TokenFlow.layout` so it matches the KDE app and the web dashboard.
struct TokenFlowChart: View {
    let flow: XRay.TokenFlow

    var body: some View {
        Canvas { context, size in draw(&context, size) }
            .accessibilityLabel("Where the task's tokens went: what went in, how it was read, and what came out")
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize) {
        let top: CGFloat = 18, bar: CGFloat = 10
        let layout = flow.layout(height: Double(max(20, size.height - top - 4)))
        let xs: [CGFloat] = [size.width * 0.22, size.width * 0.55, size.width * 0.78]
        header(&context, "What went in", at: xs[0], size: size)
        header(&context, "How it was read", at: xs[1], size: size)
        header(&context, layout.outScale > 1 ? "What came out (\(layout.outScale)× scale)" : "What came out", at: xs[2], size: size)
        for ribbon in layout.ribbons {
            ribbonPath(&context, ribbon, from: xs[0] + bar, to: xs[1], top: top)
        }
        for node in layout.nodes {
            let rect = CGRect(x: xs[node.column], y: top + CGFloat(node.y), width: bar, height: CGFloat(node.height))
            context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(TokenFlowFold.color(node.key)))
            if flow.band(node.key)?.estimated == true { hatch(&context, rect) }
            label(&context, node, rect: rect)
        }
    }

    private func header(_ context: inout GraphicsContext, _ text: String, at x: CGFloat, size: CGSize) {
        context.draw(Text(text).font(.sized(.caption2)).foregroundColor(.secondary), at: CGPoint(x: x + 5, y: 6), anchor: .center)
    }

    private func ribbonPath(_ context: inout GraphicsContext, _ ribbon: XRay.TokenFlow.Layout.Ribbon, from x0: CGFloat, to x1: CGFloat, top: CGFloat) {
        let y0 = top + CGFloat(ribbon.y0), y1 = top + CGFloat(ribbon.y1), h = CGFloat(ribbon.height), mid = (x0 + x1) / 2
        var path = Path()
        path.move(to: CGPoint(x: x0, y: y0))
        path.addCurve(to: CGPoint(x: x1, y: y1), control1: CGPoint(x: mid, y: y0), control2: CGPoint(x: mid, y: y1))
        path.addLine(to: CGPoint(x: x1, y: y1 + h))
        path.addCurve(to: CGPoint(x: x0, y: y0 + h), control1: CGPoint(x: mid, y: y1 + h), control2: CGPoint(x: mid, y: y0 + h))
        path.closeSubpath()
        let opacity: Double = ribbon.to == "lost" ? 0.42 : 0.24
        context.fill(path, with: .color(TokenFlowFold.color(ribbon.to).opacity(opacity)))
    }

    private func hatch(_ context: inout GraphicsContext, _ rect: CGRect) {
        var lines = Path()
        var x = rect.minX - rect.height
        while x < rect.maxX {
            lines.move(to: CGPoint(x: x, y: rect.maxY))
            lines.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += 4
        }
        context.drawLayer { layer in
            layer.clip(to: Path(rect))
            layer.stroke(lines, with: .color(.white.opacity(0.45)), lineWidth: 1)
        }
    }

    private func label(_ context: inout GraphicsContext, _ node: XRay.TokenFlow.Layout.Node, rect: CGRect) {
        guard let band = flow.band(node.key) else { return }
        let words: String = band.label + " " + XRay.kTokens(band.tokens)
        let left = node.column == 0
        let point = CGPoint(x: left ? rect.minX - 6 : rect.maxX + 6, y: rect.midY)
        let bold = node.key == "lost"
        let text = Text(words).font(.sized(.caption)).fontWeight(bold ? .semibold : .regular)
            .foregroundColor(bold ? Tone.red : .primary)
        context.draw(text, at: point, anchor: left ? .trailing : .leading)
    }
}
