import SwiftUI

/// Each tool's calls across sessions (`ToolStats`): how often it worked, median and p90, the time on the critical
/// path, retries, where its time went, the tokens its answers added and how many prompts carried them, against the
/// window before. A row opens its slowest and failed calls; each opens its task's trace on the Sessions page. The
/// same as the KDE app's and the web dashboard's Tools view.
struct ToolStatsView: View {
    let scope: MachineScope
    /// A call picked, and the days the stats look back (to find its session).
    let openCall: (ToolStats.Ref, Double) -> Void
    @State private var days = 7.0
    @State private var agent = ""
    @State private var open: String?
    @State private var answer: ToolStats.Answer?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Tools Across All Sessions").font(.sized(.headline))
                Spacer()
                Picker("Days", selection: $days) {
                    Text("1 Day").tag(1.0)
                    Text("7 Days").tag(7.0)
                    Text("30 Days").tag(30.0)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 220)
                if let agents = answer?.agents, agents.count > 1 {
                    Picker("Agent", selection: $agent) {
                        Text("All Agents").tag("")
                        ForEach(agents, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().frame(width: 160)
                }
            }
            if let answer {
                if answer.tools.isEmpty {
                    Text("No tool calls reported in this time. Connect a coding agent on the Agents page to see its tools here.")
                        .font(.sized(.callout)).foregroundStyle(.secondary)
                } else {
                    Text("\(answer.calls) calls in \(answer.tasks) \(answer.tasks == 1 ? "task" : "tasks")")
                        .font(.sized(.caption)).foregroundStyle(.secondary)
                    table(answer)
                    Text(footnote(answer)).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Reading every task's tools…").font(.sized(.callout)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { load() }
        .onChange(of: days) { load() }
        .onChange(of: agent) { load() }
    }

    private func load() {
        answer = ToolStatsSource.answer(scope, days: days, agent: agent.isEmpty ? nil : agent)
    }

    private func footnote(_ answer: ToolStats.Answer) -> String {
        var text = "On critical path: the tool's time no longer call of the same step covered, and its share of the tasks' time. Tokens back are inferred from how much the next prompt grew, split between a step's tools by answer size. Carried: how many prompts sent those tokens, on average, before a compaction. Click a row for its slowest and failed calls."
        if answer.links != "exact" && answer.links != "none" { text += " Some tools were placed under their step by time: the agent's reporter sent no call ids." }
        return text
    }

    /// The tools by where they run: each MCP server, then the agent's own tools.
    private func groups(_ answer: ToolStats.Answer) -> [(title: String, tools: [ToolStats.Tool])] {
        var out: [(title: String, tools: [ToolStats.Tool])] = []
        for tool in answer.tools {
            let title = tool.server.map { "\($0) · MCP server" + (tool.machine.map { " on \($0)" } ?? "") } ?? "Agent's own tools"
            if let index = out.firstIndex(where: { $0.title == title }) { out[index].tools.append(tool) } else { out.append((title, [tool])) }
        }
        return out.filter { $0.title != "Agent's own tools" } + out.filter { $0.title == "Agent's own tools" }
    }

    private func key(_ tool: ToolStats.Tool) -> String { tool.name + "|" + (tool.server ?? "") }

    private func table(_ answer: ToolStats.Answer) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 4) {
            GridRow {
                Text("Tool").gridColumnAlignment(.leading); Text("Calls"); Text("Success"); Text("Median"); Text("p90")
                Text("On Critical Path"); Text("Retries"); Text("Where Its Time Goes").gridColumnAlignment(.leading)
                Text("Tokens Back / Call"); Text("Carried"); Text("vs Before")
            }
            .font(.sized(.caption)).foregroundStyle(.secondary)
            ForEach(groups(answer), id: \.title) { group in
                GridRow {
                    Text(group.title.uppercased()).font(.sized(.caption2)).foregroundStyle(.secondary).gridCellColumns(11)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                }
                ForEach(group.tools, id: \.name) { tool in
                    row(tool, answer: answer)
                    if open == key(tool) {
                        GridRow { calls(tool).gridCellColumns(11) }
                    }
                }
            }
        }
        .monospacedDigit()
    }

    @ViewBuilder
    private func row(_ tool: ToolStats.Tool, answer: ToolStats.Answer) -> some View {
        let share = answer.taskSeconds > 0 ? " · \(Int((100 * tool.critical / answer.taskSeconds).rounded()))%" : ""
        GridRow {
            HStack(spacing: 6) {
                Text(tool.name).fontWeight(tool.critical >= 60 ? .semibold : .regular).lineLimit(1)
                if tool.subagent == true { Text("subagent").font(.sized(.caption)).foregroundStyle(.secondary) }
            }
            Text("\(tool.calls)")
            Text("\(Int((100 * tool.success).rounded()))%").foregroundStyle(tool.success < 0.8 ? Tone.red : Color.primary)
            Text(Self.seconds(tool.median))
            Text(Self.seconds(tool.p90))
            Text(Self.seconds(tool.critical) + share)
            Text("\(tool.retries)").foregroundStyle(tool.retries >= 5 ? Tone.amber : Color.primary)
            split(tool)
            Text(tool.tokensBack.map(XRay.tokens) ?? "—").foregroundStyle((tool.tokensBack ?? 0) >= 4_000 ? Tone.amber : Color.primary)
            Text(tool.rereads.map { String(format: "%.1f×", $0) } ?? "—")
            versus(tool)
        }
        .font(.sized(.callout))
        .padding(.vertical, 3)
        .background(open == key(tool) ? Color.primary.opacity(0.07) : .clear)
        .contentShape(Rectangle())
        .onTapGesture { open = open == key(tool) ? nil : key(tool) }
    }

    @ViewBuilder
    private func split(_ tool: ToolStats.Tool) -> some View {
        if let split = tool.split, split.beforeServer + split.onTheWay + split.inServer > 0 {
            let whole = split.beforeServer + split.onTheWay + split.inServer
            HStack(spacing: 0) {
                Rectangle().fill(Tone.amber).frame(width: 140 * CGFloat(split.beforeServer / whole))
                Rectangle().fill(Tone.sky).frame(width: 140 * CGFloat(split.onTheWay / whole))
                Rectangle().fill(tool.subagent == true ? Tone.teal : Tone.blue).frame(width: 140 * CGFloat(split.inServer / whole))
            }
            .frame(width: 140, height: 10, alignment: .leading)
            .clipShape(RoundedRectangle(cornerRadius: 2))
        } else {
            Text(tool.server == nil ? "agent's own, no split" : "not timed by a proxy").font(.sized(.caption)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func versus(_ tool: ToolStats.Tool) -> some View {
        if let before = tool.before, before.calls >= 5 {
            let ended = tool.calls - tool.running
            let points = Int((100 * ((ended > 0 ? Double(tool.failed) / Double(ended) : 0) - Double(before.failed) / Double(before.calls))).rounded())
            let change = before.p90 > 0 ? Int((100 * (tool.p90 / before.p90 - 1)).rounded()) : 0
            if points >= 10 {
                Text("fails ▲ \(points) pts").foregroundStyle(Tone.red)
            } else if change >= 25 {
                Text("p90 ▲ \(change)%").foregroundStyle(Tone.red)
            } else if change <= -25 {
                Text("p90 ▼ \(-change)%").foregroundStyle(Tone.green)
            } else {
                Text("\(change >= 0 ? "▲" : "▼") \(abs(change))%").foregroundStyle(.secondary)
            }
        } else {
            Text("—").foregroundStyle(.secondary)
        }
    }

    private func calls(_ tool: ToolStats.Tool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Used by \(tool.agents.joined(separator: ", ")). Its slowest and failed calls; click one for its task's trace.")
                .font(.sized(.caption)).foregroundStyle(.secondary)
            ForEach(Array(tool.examples.enumerated()), id: \.offset) { _, call in
                Button {
                    openCall(call, days)
                } label: {
                    Text("\(SessionsView.when(call.start)) · \(Self.seconds(call.seconds))\(call.ok == false ? " · failed" : "") · task \(call.task) ›")
                        .font(.sized(.callout))
                }
                .buttonStyle(.link)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.03)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12)))
        .padding(.leading, 16)
    }

    static func seconds(_ value: Double) -> String {
        if value < 1 { return "\(Int((value * 1000).rounded())) ms" }
        if value < 60 { return String(format: "%.1f s", value) }
        return shortDuration(value)
    }
}
