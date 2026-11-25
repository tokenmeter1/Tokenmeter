import SwiftUI

/// A task as its agent loop ran it (`XRay.trace`): each model step with the tools it asked for under it, a subagent's
/// steps under the tool call that started it, and each stretch nothing was seen running as its own row; a bar per
/// row on one time axis, and a row opening the evidence it was worked out from. The same as the KDE app's and the
/// web dashboard's Trace.
struct AgentTraceView: View {
    let trace: XRay.Trace
    @State private var slowestFirst = false
    @State private var open: Int?

    private static let labelShare: CGFloat = 0.46

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            axis
            ForEach(rows, id: \.id) { row in
                rowView(row)
            }
            Text(Self.footnote).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    static let footnote = "Darker violet: waiting for the first token. Faded bars ran inside another row's time, off the critical path. Tokens back are inferred from how much the next prompt grew. Click a row for what it was worked out from."

    private var header: some View {
        HStack(spacing: 10) {
            Picker("", selection: $slowestFirst) {
                Text("In Order").tag(false)
                Text("Slowest First").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 220)
            Text(linksNote).font(.sized(.caption)).foregroundStyle(.secondary)
        }
    }

    private var linksNote: String {
        switch trace.links {
        case "exact": return "Each tool is under the step that asked for it (by call id)."
        case "none": return "No tools ran in this task."
        default: return "Tools marked inferred were placed under the last step that ended before them."
        }
    }

    /// The rows in reading order, or each level sorted by its time, the slowest first.
    private var rows: [XRay.Trace.Row] {
        guard slowestFirst else { return trace.rows }
        var under: [Int: [XRay.Trace.Row]] = [:]
        for row in trace.rows { under[row.parent ?? 0, default: []].append(row) }
        var out: [XRay.Trace.Row] = []
        func walk(_ parent: Int) {
            for row in (under[parent] ?? []).sorted(by: { $0.seconds > $1.seconds }) {
                out.append(row)
                walk(row.id)
            }
        }
        walk(0)
        return out
    }

    /// An axis label: "0 s", "10 s", "1:10".
    static func tick(_ value: Double) -> String {
        if value < 60 { return "\(Int(value.rounded())) s" }
        let rest = Int(value.rounded()) % 60
        return "\(Int(value) / 60):" + (rest < 10 ? "0" : "") + "\(rest)"
    }

    private var whole: Double { max(0.001, trace.seconds) }

    private var ticks: [Double] {
        let step: Double = whole > 600 ? 120 : whole > 120 ? 30 : whole > 40 ? 10 : whole > 12 ? 2 : 1
        return Array(stride(from: 0, through: whole, by: step))
    }

    private var axis: some View {
        GeometryReader { geometry in
            let left = geometry.size.width * Self.labelShare
            let lane = max(1, geometry.size.width - left - 56)
            ForEach(ticks, id: \.self) { tick in
                Text(Self.tick(tick)).font(.sized(.caption2)).foregroundStyle(.secondary)
                    .fixedSize()
                    .position(x: left + lane * CGFloat(tick / whole), y: 7)
            }
        }
        .frame(height: 14)
    }

    @ViewBuilder
    private func rowView(_ row: XRay.Trace.Row) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            GeometryReader { geometry in
                rowLine(row, width: geometry.size.width)
            }
            .frame(height: 24)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(open == row.id ? 0.07 : 0)))
            .onTapGesture { open = open == row.id ? nil : row.id }
            if open == row.id { evidence(row) }
        }
    }

    private func rowLine(_ row: XRay.Trace.Row, width: CGFloat) -> some View {
        let left = width * Self.labelShare
        let lane = max(1, width - left - 56)
        let start = CGFloat(row.start.timeIntervalSince(trace.start) / whole) * lane
        let length = max(2, CGFloat(row.seconds / whole) * lane)
        return ZStack(alignment: .leading) {
            label(row).frame(width: left, alignment: .leading)
            bar(row).frame(width: length, height: 12).opacity(row.alongside == true ? 0.4 : 1)
                .offset(x: left + start)
            if row.seconds >= 0.5 {
                Text(shortDuration(row.seconds)).font(.sized(.caption2)).foregroundStyle(.secondary).fixedSize()
                    .offset(x: left + start + length + 4)
            }
        }
        .frame(width: width, height: 24, alignment: .leading)
    }

    private func label(_ row: XRay.Trace.Row) -> some View {
        HStack(spacing: 6) {
            Circle().fill(dot(row)).frame(width: 8, height: 8)
            Text(title(row)).font(.sized(.callout)).fontWeight(row.kind == "step" && row.depth == 0 ? .semibold : .regular)
                .foregroundStyle(row.kind == "unseen" ? Color.secondary : Color.primary)
            if row.link == "inferred" { Text("inferred").font(.sized(.caption2)).foregroundStyle(.secondary) }
            Text(meta(row)).font(.sized(.caption)).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .padding(.leading, 6 + CGFloat(row.depth) * 16)
        .clipped()
    }

    private func title(_ row: XRay.Trace.Row) -> String {
        row.kind == "step" ? "\(row.label)  \(row.name)" : row.label
    }

    private func dot(_ row: XRay.Trace.Row) -> Color {
        switch row.kind {
        case "step": return Tone.violet
        case "unseen": return Tone.grey
        default: return row.ok == false ? Tone.red : Tone.blue
        }
    }

    private func meta(_ row: XRay.Trace.Row) -> String {
        var parts: [String] = []
        switch row.kind {
        case "step":
            if let first = row.firstToken { parts.append("first token \(shortDuration(first))") }
            var tokens = "\(XRay.tokens(row.prompt ?? 0)) in"
            if let cached = row.cached, cached > 0 { tokens += " (\(XRay.tokens(cached)) cached)" }
            parts.append(tokens + " / \(XRay.tokens(row.output ?? 0)) out")
            if let asked = row.asked { parts.append(asked == 1 ? "1 tool" : "\(asked) tools") }
            if row.final == true { parts.append("final answer") }
            if row.ok == false { parts.append("failed") }
        case "tool":
            if let server = row.server { parts.append(server + (row.machine.map { "@" + $0 } ?? "")) }
            if let back = row.tokensBack { parts.append("~\(XRay.tokens(back)) back") }
            if row.running == true { parts.append("running") }
            if row.ok == false { parts.append("failed") }
        default:
            let first = row.evidence.first ?? ""
            parts.append(first.components(separatedBy: ": ").dropFirst().joined(separator: ": "))
        }
        return parts.joined(separator: " · ")
    }

    /// The bar's pieces: a step waiting for its first token then writing; a tool before the server, on the way, then
    /// the rest; a stretch not seen.
    private func bar(_ row: XRay.Trace.Row) -> some View {
        let pieces = Self.pieces(row)
        let total = max(0.0001, pieces.map(\.1).reduce(0, +))
        return GeometryReader { geometry in
            HStack(spacing: 0) {
                ForEach(Array(pieces.enumerated()), id: \.offset) { _, piece in
                    Rectangle().fill(piece.0).frame(width: geometry.size.width * CGFloat(piece.1 / total))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 2))
    }

    static func pieces(_ row: XRay.Trace.Row) -> [(Color, Double)] {
        switch row.kind {
        case "unseen":
            return [(Tone.grey, row.seconds)]
        case "step":
            let first = min(row.firstToken ?? 0, row.seconds)
            return [(Tone.violet.opacity(0.55), first), (row.ok == false ? Tone.red : Tone.violet, row.seconds - first)]
        default:
            if row.ok == false { return [(Tone.red, row.seconds)] }
            var out: [(Color, Double)] = []
            if let before = row.beforeServer { out.append((Tone.amber, before)) }
            if let way = row.onTheWay { out.append((Tone.sky, way)) }
            let rest = max(0, row.seconds - (row.beforeServer ?? 0) - (row.onTheWay ?? 0))
            out.append((row.subagent == true || row.label == "Task" ? Tone.teal : Tone.blue, rest))
            return out
        }
    }

    private func evidence(_ row: XRay.Trace.Row) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(row.evidence.enumerated()), id: \.offset) { _, line in
                Text(line).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.03)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12)))
        .padding(.leading, 6 + CGFloat(row.depth) * 16)
    }
}
