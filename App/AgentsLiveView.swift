import SwiftUI

/// The Agents Live card on the Mac: asks for `GET /agents/live` every second while the card is on screen (from the
/// background service, or this app's own store when it does the work itself).
@MainActor
final class AgentsLiveWatch: ObservableObject {
    static let shared = AgentsLiveWatch()
    @Published private(set) var answer: AgentLive.Answer?
    private var watchers = 0
    private var task: Task<Void, Never>?

    func appear() {
        watchers += 1
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    func disappear() {
        watchers = max(0, watchers - 1)
        if watchers == 0 { task?.cancel(); task = nil }
    }

    private func refresh() async {
        guard ServiceLink.isClient else {
            let next = AgentLiveSource.answer()
            if next != answer { answer = next }
            return
        }
        guard let url = ServiceLink.url("/agents/live") else { return }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        request.httpMethod = "GET"
        guard let (data, response) = try? await ServiceLink.session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let next = try? StatusReport.decoder.decode(AgentLive.Answer.self, from: data) else { return }
        if next != answer { answer = next }
    }
}

/// What coding agents are doing now: the tool calls and model requests running, on top with their time ticking
/// (amber past the tool's own p90), then the latest that ended. A row opens its task's trace on the Sessions page.
/// The same as the KDE app's and the web dashboard's Agents Live card; it replaces the Coding Agents card.
struct AgentsLiveCard: View {
    @ObservedObject private var watch = AgentsLiveWatch.shared
    @State private var agent = ""
    @State private var failuresOnly = false
    /// The answer as it was when paused.
    @State private var paused: AgentLive.Answer?

    var body: some View {
        let shown = paused ?? watch.answer
        Group {
            if let shown, !(shown.running.isEmpty && shown.recent.isEmpty) {
                content(shown)
            }
        }
        .onAppear { watch.appear() }
        .onDisappear { watch.disappear() }
    }

    private func content(_ shown: AgentLive.Answer) -> some View {
        let agents = Array(Set((shown.running + shown.recent).map(\.agent))).sorted()
        let rows = shown.running.filter(keep).map { ($0, true) } + shown.recent.filter(keep).prefix(12).map { ($0, false) }
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Agents Live", detail: "Model requests and tool calls as they happen on every machine, as the agents and the MCP Proxy saw them") {
                HStack(spacing: 8) {
                    if agents.count > 1 {
                        Picker("Agent", selection: $agent) {
                            Text("All Agents").tag("")
                            ForEach(agents, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden().frame(width: 150)
                    }
                    Toggle("Failures Only", isOn: $failuresOnly).toggleStyle(.button)
                    Button(paused == nil ? "Pause" : "Resume") { paused = paused == nil ? watch.answer : nil }
                }
            }
            if rows.isEmpty {
                Text(failuresOnly ? "No failed or late calls lately." : "Nothing from this agent lately.")
                    .font(.sized(.callout)).foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                    GridRow {
                        Text("Time"); Text("Agent"); Text("Machine"); Text("Project"); Text(""); Text("Name"); Text("Where")
                        Text("Time Taken").gridColumnAlignment(.trailing); Text("Status"); Text("Seen By")
                    }
                    .font(.sized(.caption)).foregroundStyle(.secondary)
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        line(row.0, running: row.1)
                    }
                }
                .monospacedDigit()
            }
            Text("Running rows stay on top with their time ticking. Amber: past that tool's own p90 this week (10 calls or more), else past 30 s. Click a row to open its task's trace on the Sessions page.")
                .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func keep(_ item: AgentLive.Item) -> Bool {
        (agent.isEmpty || item.agent == agent) && (!failuresOnly || item.ok == false || item.late == true)
    }

    @ViewBuilder
    private func line(_ item: AgentLive.Item, running: Bool) -> some View {
        let state = Self.status(item, running: running)
        let late = running && item.late == true
        GridRow {
            Text(item.start.formatted(date: .omitted, time: .standard))
            Text(item.agent).lineLimit(1)
            Text(item.machine ?? StatusReport.machineName).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(item.machine == nil ? Color.secondary : Color.primary)
            Text(item.project ?? "—").lineLimit(1)
            Text(item.kind == "step" ? "model" : item.kind).font(.sized(.caption2))
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill((item.kind == "tool" ? Tone.blue : item.kind == "step" ? Tone.violet : Color.primary).opacity(0.18)))
            Text(item.name + (item.subagent == true ? "  (subagent)" : "")).fontWeight(running ? .semibold : .regular)
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 260, alignment: .leading)
            Text(Self.place(item)).lineLimit(1).foregroundStyle(.secondary)
            Text(ToolStatsView.seconds(item.seconds)).fontWeight(late ? .semibold : .regular)
                .foregroundStyle(late ? Tone.amber : Color.primary).gridColumnAlignment(.trailing)
            Text(state.text).lineLimit(1).foregroundStyle(state.color)
            Text(Self.seen(item.via)).font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(1)
        }
        .font(.sized(.callout))
        .padding(.vertical, 2)
        .background(late ? Tone.amber.opacity(0.14) : running ? Tone.blue.opacity(0.07) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            guard let link = item.link else { return }
            AppStore.shared.taskAsked = link
            AppStore.shared.page = .sessions
        }
        .help(item.link == nil ? "" : "Open its task's trace on the Sessions page")
    }

    static func status(_ item: AgentLive.Item, running: Bool) -> (text: String, color: Color) {
        let seconds = ToolStatsView.seconds
        if running {
            if item.kind == "tool" {
                if item.late == true {
                    return ("running · past " + (item.lateBasis == "30 s" ? "30 s" : "its p90 " + seconds(item.lateAfter ?? 0)), Tone.amber)
                }
                return ("running" + (item.usual.map { " · usually " + seconds($0) } ?? ""), Tone.blue)
            }
            return (item.kind == "step" ? "waiting on the model" : "working", Tone.blue)
        }
        if item.ok == false { return ("failed", Tone.red) }
        if item.kind == "step" {
            var parts = [item.asked.map { $0 == 1 ? "asked for 1 tool" : "asked for \($0) tools" } ?? "answered"]
            if let first = item.firstToken { parts.append("first token " + seconds(first)) }
            return (parts.joined(separator: " · "), .secondary)
        }
        return (item.kind == "task" ? "done" : "ok", Tone.green)
    }

    /// ":8080" for a server on this Mac, a tool's MCP server, or "agent's own".
    static func place(_ item: AgentLive.Item) -> String {
        if item.kind == "task" { return "" }
        if item.kind == "step" {
            guard let server = item.server else { return "" }
            return server.hasPrefix("localhost:") ? ":" + server.dropFirst(10) : server
        }
        return item.server ?? "agent's own"
    }

    static func seen(_ via: String) -> String {
        ["reporter": "reporter", "mcp-proxy": "MCP Proxy only", "mcp-wrap": "mcp-wrap only",
         "reporter+mcp-proxy": "reporter + MCP Proxy", "reporter+mcp-wrap": "reporter + mcp-wrap"][via] ?? via
    }
}
