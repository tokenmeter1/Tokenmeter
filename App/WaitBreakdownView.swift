import SwiftUI

/// "Where the Wait Went" on the Sessions page: for each task, the slowest first, one sentence, a strip whose parts
/// add up to the task, who was watching, and each part opening the evidence it was worked out from. The same as
/// the KDE app's card and the web dashboard's.
struct WaitBreakdownCard: View {
    let tasks: [XRay.Task]
    /// The session the tasks are of, for each task's trace.
    var story: XRay.Story? = nil
    /// A task whose trace to open, from a call picked in the Tools view.
    var openTrace: Int? = nil
    @State private var open: String?
    /// The tasks whose trace is open, by number.
    @State private var traces: Set<Int> = []
    /// During one of Gizmo's incident drills a click on a part also pins it as the evidence.
    @ObservedObject private var drill = DrillMode.shared
    @State private var all = false

    static func color(_ key: String) -> Color {
        switch key {
        case "model": return Tone.violet
        case "server": return Tone.blue
        case "transfer": return Tone.teal
        case "way": return Tone.sky
        case "before": return Tone.amber
        case "proxy": return Tone.lilac
        case "reporter": return Tone.slate
        case "inferred": return Tone.blueSoft
        default: return Tone.grey
        }
    }

    private var shown: [XRay.Task] {
        let slowest = tasks.filter { $0.breakdown != nil }.sorted { ($0.breakdown?.seconds ?? 0) > ($1.breakdown?.seconds ?? 0) }
        return all ? slowest : Array(slowest.prefix(5))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Where the Wait Went").font(.sized(.headline))
            ForEach(shown) { task in
                if let wait = task.breakdown { row(task, wait) }
            }
            let count = tasks.filter { $0.breakdown != nil }.count
            if count > 5 {
                Button(all ? "Show the Five Slowest" : "Show All \(count) Tasks") { all.toggle() }
            }
            Text(Self.footnote).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { takeTrace() }
        .onChange(of: openTrace) { takeTrace() }
    }

    private func takeTrace() {
        guard let number = openTrace else { return }
        traces.insert(number)
        if !shown.contains(where: { $0.id == number }) { all = true }
    }

    static let footnote = "Each second of a task counts once: the model's when a request was running, else a tool's when a call was running, else not seen. A call the agent's reporter sent is reporter-confirmed; one an MCP Proxy timed is proxy-observed, and with a proxy on the server's machine too its time splits into the server and the way there and back. Where the proxy noted when the answer began, the answer coming back is its own part: a slow tool or a large answer. Click a part for what it was worked out from."

    private func heading(_ task: XRay.Task, _ wait: XRay.Breakdown) -> String {
        "Task \(task.id) · \(SessionsView.when(task.start)). \(wait.sentence)"
    }

    private func key(_ task: XRay.Task, _ part: XRay.Breakdown.Part) -> String { "\(task.id):\(part.key)" }

    @ViewBuilder
    private func row(_ task: XRay.Task, _ wait: XRay.Breakdown) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(heading(task, wait)).font(.sized(.body)).fixedSize(horizontal: false, vertical: true)
            strip(task, wait)
            legend(task, wait)
            Text(watching(wait)).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let part = wait.parts.first(where: { open == key(task, $0) }) { evidence(part) }
            if let receipt = task.receipt { receiptLines(task, receipt) }
            if let flow = task.tokens { TokenFlowFold(task: task, flow: flow) }
            if story != nil { traceToggle(task) }
            if traces.contains(task.id), let story, let trace = XRay.trace(story, task: task.id) {
                AgentTraceView(trace: trace)
            }
        }
    }

    /// Opens the task as its agent loop ran it: steps, the tools each asked for, subagents, the time not seen.
    private func traceToggle(_ task: XRay.Task) -> some View {
        let shown = traces.contains(task.id)
        return Text((shown ? "▾ " : "› ") + "Trace")
            .font(.sized(.callout)).bold()
            .foregroundStyle(Tone.blue)
            .contentShape(Rectangle())
            .onTapGesture { if shown { traces.remove(task.id) } else { traces.insert(task.id) } }
            .accessibilityIdentifier("traceToggle_\(task.id)")
            .padding(.top, 4)
    }

    // MARK: The receipt

    private func lineKey(_ task: XRay.Task, _ index: Int, _ line: XRay.Receipt.Line) -> String { "\(task.id):r:\(line.key):\(index)" }

    /// Turns, retries, time on failed attempts, what ran alongside, tokens, tool bytes and energy by meter, each
    /// line opening the rows it was worked out from.
    private func receiptLines(_ task: XRay.Task, _ receipt: XRay.Receipt) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(receipt.lines.enumerated()), id: \.offset) { index, line in
                receiptLine(task, index, line)
            }
        }
        .padding(.top, 4)
    }

    private func receiptLine(_ task: XRay.Task, _ index: Int, _ line: XRay.Receipt.Line) -> some View {
        let id = lineKey(task, index, line)
        let opens = !line.evidence.isEmpty
        let mark: String = opens ? (open == id ? "  ▾" : "  ›") : ""
        return VStack(alignment: .leading, spacing: 2) {
            (Text(line.label).bold() + Text("  " + line.text + mark))
                .font(.sized(.caption))
                .fixedSize(horizontal: false, vertical: true)
                .contentShape(Rectangle())
                .onTapGesture { if opens { open = open == id ? nil : id } }
            if open == id {
                ForEach(Array(line.evidence.enumerated()), id: \.offset) { _, row in
                    Text(row).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 12)
                }
            }
        }
    }

    private func watching(_ wait: XRay.Breakdown) -> String {
        wait.watching + (wait.missing.map { " " + $0 } ?? "")
    }

    private func strip(_ task: XRay.Task, _ wait: XRay.Breakdown) -> some View {
        GeometryReader { geometry in
            HStack(spacing: 1) {
                ForEach(wait.parts, id: \.key) { part in
                    segment(task, part, width: segmentWidth(part, wait, total: geometry.size.width))
                }
            }
        }
        .frame(height: 16)
    }

    private func segmentWidth(_ part: XRay.Breakdown.Part, _ wait: XRay.Breakdown, total: CGFloat) -> CGFloat {
        let room = max(0, total - CGFloat(wait.parts.count - 1))
        return max(3, room * CGFloat(part.seconds / max(0.001, wait.seconds)))
    }

    private func segment(_ task: XRay.Task, _ part: XRay.Breakdown.Part, width: CGFloat) -> some View {
        let id = key(task, part)
        let dimmed = (open?.hasPrefix("\(task.id):") ?? false) && open != id
        let anchor = "waitPart." + part.key
        return RoundedRectangle(cornerRadius: 3)
            .fill(Self.color(part.key).opacity(dimmed ? 0.45 : 1))
            .frame(width: width)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.primary, lineWidth: open == id ? 2 : 0))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(RoomColors.violet, lineWidth: drill.pinned(anchor) ? 2.5 : 0))
            .help("\(part.label): \(shortDuration(part.seconds)) · click for the evidence")
            .onTapGesture { tapped(task, part, id) }
            .accessibilityIdentifier(drill.active ? "anchor:" + anchor : "")
    }

    private func tapped(_ task: XRay.Task, _ part: XRay.Breakdown.Part, _ id: String) {
        open = open == id ? nil : id
        drill.toggle("waitPart." + part.key, "Task \(task.id): \(part.label) \(shortDuration(part.seconds))")
    }

    private func legend(_ task: XRay.Task, _ wait: XRay.Breakdown) -> some View {
        HStack(spacing: 12) {
            ForEach(wait.parts, id: \.key) { part in
                legendItem(task, part)
            }
        }
    }

    private func legendItem(_ task: XRay.Task, _ part: XRay.Breakdown.Part) -> some View {
        let id = key(task, part)
        return HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(Self.color(part.key)).frame(width: 9, height: 9)
            Text("\(part.label) \(shortDuration(part.seconds))").font(.sized(.caption)).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture { tapped(task, part, id) }
    }

    private func evidence(_ part: XRay.Breakdown.Part) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(part.label), \(shortDuration(part.seconds))").font(.sized(.caption)).bold()
            ForEach(Array(part.evidence.enumerated()), id: \.offset) { _, line in
                Text(line).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.03)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12)))
    }
}
