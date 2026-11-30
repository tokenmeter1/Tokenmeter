import Charts
import SwiftUI

/// The Sessions page: each run of requests told as a story (see `XRay`). A list of the sessions found lately, and
/// the one picked: where its time went, a timeline of requests and the gaps between them, the context growing,
/// what went wrong, and each task's time and energy. The same as the KDE app's Sessions page.
struct SessionsView: View {
    @ObservedObject private var log = RequestLogStore.shared
    @ObservedObject private var agents = AgentHistoryStore.shared
    @ObservedObject private var fleet = FleetStore.shared
    @AppStorage("historyMachine") private var machine = "all"
    /// The days picked last here, and the range picked last on any history page (`SharedRange`), which wins when
    /// this page offers it.
    @AppStorage("sessionsDays") private var ownDays = 1.0
    @AppStorage(SharedRange.key) private var sharedRange = ""
    /// A tool call opened from the Tools view looks back far enough to find its session, for this visit.
    @State private var widened: Double?
    private var days: Double { widened ?? SharedRange.days(sharedRange, offered: [1, 3, 7, 14]) ?? ownDays }
    private func pick(days: Double) {
        widened = nil
        ownDays = days
        sharedRange = SharedRange.name(days: days)
    }
    private var daysPicked: Binding<Double> { Binding(get: { days }, set: { pick(days: $0) }) }
    @State private var picked: String?
    /// "sessions", or "tools": each tool's calls across sessions.
    @State private var view = "sessions"
    /// A task whose trace opens, from a call picked in the Tools view.
    @State private var traceAsked: Int?
    @ObservedObject private var app = AppStore.shared
    /// During one of Gizmo's incident drills the page shows the drill's session, never this Mac's.
    @ObservedObject private var drill = DrillMode.shared

    var body: some View {
        let scope = MachineScope(machine)
        let pack = drill.pack
        let list = pack.map(Drills.list) ?? XRaySource.list(scope, days: days)
        let asked = pack == nil ? app.taskAsked.flatMap { $0.session(in: list.sessions) } : nil
        let chosen = asked ?? list.sessions.first { $0.id == picked }?.id ?? list.sessions.first?.id
        let story: XRay.Story? = pack != nil ? pack.flatMap { Drills.story($0) } : chosen.flatMap { XRaySource.story(scope, id: $0) }
        PageScaffold(title: "Sessions",
                     subtitle: "Each run of requests told as a story: where the time went, how the context grew, what went wrong, and what each task took from your prompt to the final answer.") {
            if pack == nil {
                Picker("View", selection: $view) {
                    Text("Sessions").tag("sessions")
                    Text("Tools").tag("tools")
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 220)
            }
            if let hint = list.hint {
                Label(hint, systemImage: "info.circle").font(.sized(.callout)).frame(maxWidth: .infinity, alignment: .leading).card()
            }
            if view == "tools" && pack == nil {
                ToolStatsView(scope: scope) { ref, toolDays in
                    // The call's task: its session picked (looking back far enough), its trace open.
                    let key = ref.session.split(separator: "|").dropLast().joined(separator: "|")
                    if days < toolDays { widened = min(14, toolDays) }
                    traceAsked = ref.task
                    view = "sessions"
                    app.taskAsked = DoctorFinding.TaskLink(session: key, start: ref.start, end: ref.start.addingTimeInterval(ref.seconds), number: ref.task)
                }
                .card()
            } else {
            sessionList(list, chosen: chosen).card().gizmoFigure("sessions.list")
            if let story {
                tiles(story.session)
                SessionTimeline(story: story).card()
                if story.tasks.contains(where: { $0.breakdown != nil }) { WaitBreakdownCard(tasks: story.tasks, story: story, openTrace: traceAsked).card().gizmoFigure("sessions.wait") }
                if pack == nil { CompareAlikeCard(scope: scope).card() } else { DrillReplies(story: story).card() }
                if !story.tasks.isEmpty { tasksCard(story).card().gizmoFigure("sessions.tasks") }
                if !story.toolServers.isEmpty { toolServersCard(story).card() }
                if !story.toolTotals.isEmpty { toolsCard(story).card().gizmoFigure("sessions.tools") }
                VStack(alignment: .leading, spacing: 6) {
                    Text("How This Is Known").font(.sized(.headline))
                    ForEach(story.notes, id: \.self) { Text("• " + $0).font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).card()
            }
            }
        }
        // A task the Doctor linked to is picked once, then the list is the person's again.
        .onAppear { takeAsked(list, scope: scope) }
        .onChange(of: app.taskAsked) { takeAsked(list, scope: scope) }
    }

    private func takeAsked(_ list: XRay.List, scope: MachineScope) {
        guard let link = app.taskAsked else { return }
        if let id = link.session(in: list.sessions) {
            picked = id
            // From Agents Live (no task number): the trace of the task holding that call opens.
            if link.number == 0, let story = XRaySource.story(scope, id: id),
               // A call still running lies past its task's last request: the last task begun before it.
               let task = story.tasks.last(where: { $0.start.addingTimeInterval(-1) <= link.start && link.start <= $0.end.addingTimeInterval(2) })
                   ?? story.tasks.last(where: { $0.start.addingTimeInterval(-1) <= link.start }) {
                view = "sessions"
                traceAsked = task.id
            }
        }
        DispatchQueue.main.async { app.taskAsked = nil }
    }

    private func sessionList(_ list: XRay.List, chosen: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Recent Sessions").font(.sized(.headline))
                Spacer()
                MachinePicker(selection: $machine)
                Picker("Days", selection: daysPicked) {
                    Text("Today").tag(1.0)
                    Text("3 Days").tag(3.0)
                    Text("7 Days").tag(7.0)
                    Text("14 Days").tag(14.0)
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 280)
            }
            if list.reading == true {
                Text("Reading history: the service is still reading what it has saved, and earlier sessions appear as it does.")
                    .font(.sized(.caption)).foregroundStyle(.secondary)
            } else if list.sessions.isEmpty {
                EmptyPageView(page: .sessions, systemImage: "person.2.wave.2").frame(maxWidth: .infinity).padding(.vertical, 12)
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                if !list.sessions.isEmpty {
                    GridRow {
                        Text("Started"); Text("Session"); Text("Where the time went"); Text("Tasks").gridColumnAlignment(.trailing)
                        Text("Peak Context").gridColumnAlignment(.trailing); Text("Energy").gridColumnAlignment(.trailing)
                    }
                    .font(.sized(.caption)).foregroundStyle(.secondary)
                }
                ForEach(list.sessions) { session in
                    GridRow {
                        Text(Self.when(session.start))
                        HStack(spacing: 6) {
                            Text(session.name + (session.project.map { " · \($0)" } ?? "")).lineLimit(1)
                            Text(Self.sourceLabel(session.source)).font(.sized(.caption2)).foregroundStyle(.secondary)
                                .help(Self.sourceHelp(session.source))
                        }
                        TimeShare(session: session).frame(width: 160, height: 8)
                        Text(session.knowsStops ? "\(session.finishedTasks)/\(session.tasks)" : "\(session.tasks)")
                        Text(compactTokens(session.peakContext))
                        Text(Self.energy(session.energyWh))
                    }
                    .monospacedDigit()
                    .padding(.vertical, 3)
                    .background(session.id == chosen ? Color.accentColor.opacity(0.15) : .clear)
                    .contentShape(Rectangle())
                    .onTapGesture { picked = session.id }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tiles(_ session: XRay.Session) -> some View {
        let figures: [(String, String, Color?)] = [
            ("Wall Time", shortDuration(session.end.timeIntervalSince(session.start)), nil),
            ("Model", shortDuration(session.modelSeconds), Tone.violet),
            (session.toolsMeasured ? "Tools (reported)" : "Tools (inferred)", shortDuration(session.toolSeconds), Tone.blue),
            ("Waiting for You", shortDuration(session.idleSeconds), nil),
            (session.knowsStops ? "Tasks Finished" : "Tasks", session.knowsStops ? "\(session.finishedTasks) of \(session.tasks)" : "\(session.tasks)", nil),
            ("Peak Context", compactTokens(session.peakContext) + " tokens", nil),
            ("Prompt from Cache", session.prompt > 0 ? String(format: "%.0f%%", Double(session.cached) / Double(session.prompt) * 100) : "—", nil),
            ("Energy", Self.energy(session.energyWh), nil),
        ]
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
            ForEach(figures, id: \.0) { title, value, tint in
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.sized(.caption)).foregroundStyle(.secondary)
                    Text(value).font(.sized(.title3).weight(.semibold)).foregroundStyle(tint ?? .primary).monospacedDigit()
                }
                .frame(maxWidth: .infinity, alignment: .leading).card()
            }
        }
    }

    private func tasksCard(_ story: XRay.Story) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tasks").font(.sized(.headline))
            Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 5) {
                GridRow {
                    Text("#").gridColumnAlignment(.leading); Text("Started").gridColumnAlignment(.leading); Text("Took"); Text("Model")
                    Text("Tools"); Text("Can't Tell"); Text("Requests"); Text("Prompt → Reply"); Text("Energy"); Text("Ended")
                }
                .font(.sized(.caption)).foregroundStyle(.secondary)
                ForEach(story.tasks) { task in
                    GridRow {
                        Text("\(task.id)")
                        Text(Self.when(task.start))
                        Text(shortDuration(task.seconds))
                        Text(shortDuration(task.modelSeconds))
                        Text(shortDuration(task.toolSeconds))
                        Text(task.otherSeconds > 0 ? shortDuration(task.otherSeconds) : "—")
                        Text("\(task.calls)")
                        Text("\(compactTokens(task.prompt)) → \(compactTokens(task.output))")
                        Text(Self.energy(task.energyWh))
                        switch task.finished {
                        case true?: Text(task.retries > 0 ? "Answered, \(task.retries) \(task.retries == 1 ? "retry" : "retries")" : "Answered")
                        case false?: Text("Not finished").foregroundStyle(Tone.amber)
                        case nil: Text("Can't tell").foregroundStyle(.secondary)
                        }
                    }
                    .monospacedDigit()
                }
            }
            Text("A task is one prompt from you to the agent's final answer. Prompt is every request's prompt tokens added up, so it grows with each tool call.")
                .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Tool time by MCP server and the machine each runs on.
    private func toolServersCard(_ story: XRay.Story) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tool Time by Server").font(.sized(.headline))
            Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 5) {
                GridRow {
                    Text("MCP Server").gridColumnAlignment(.leading); Text("Runs On").gridColumnAlignment(.leading)
                    Text("Tools").gridColumnAlignment(.leading); Text("Runs"); Text("Time"); Text("Share of Tool Time"); Text("Failed")
                }
                .font(.sized(.caption)).foregroundStyle(.secondary)
                ForEach(story.toolServers, id: \.server) { row in
                    GridRow {
                        Text(row.server.isEmpty ? "The agent's own tools" : row.server)
                        Text(Self.runsOn(row.place))
                        Text(row.tools.joined(separator: ", ")).lineLimit(1).truncationMode(.tail)
                        Text("\(row.runs)")
                        Text(shortDuration(row.seconds))
                        Text(String(format: "%.0f%%", row.seconds / max(0.001, story.session.toolSeconds) * 100))
                        Text(row.failed > 0 ? "\(row.failed)" : "—").foregroundStyle(row.failed > 0 ? Tone.red : Color.secondary)
                    }
                    .monospacedDigit()
                }
            }
            Text("Each tool call is given its MCP server by its name, and the server its machine from the list of servers the agent sent. A program the agent starts runs on the agent's own machine.")
                .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Where an MCP server runs, for a person.
    static func runsOn(_ place: MCPTools.Place) -> String {
        switch place.kind {
        case "here": return "\(place.machine) (this machine)"
        case "member": return place.machine
        case "elsewhere": return "\(place.machine) (in no mesh)"
        case "outside": return "\(place.machine) (outside the mesh)"
        default: return "not in the agent's list"
        }
    }

    private func toolsCard(_ story: XRay.Story) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tools Used").font(.sized(.headline))
            Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 5) {
                GridRow {
                    Text("Tool").gridColumnAlignment(.leading); Text("Runs"); Text("Time"); Text("Share of Tool Time"); Text("Failed")
                }
                .font(.sized(.caption)).foregroundStyle(.secondary)
                ForEach(story.toolTotals, id: \.name) { tool in
                    GridRow {
                        Text(tool.name)
                        Text("\(tool.runs)")
                        Text(shortDuration(tool.seconds))
                        Text(String(format: "%.0f%%", tool.seconds / max(0.001, story.session.toolSeconds) * 100))
                        Text(tool.failed > 0 ? "\(tool.failed)" : "—").foregroundStyle(tool.failed > 0 ? Tone.red : Color.secondary)
                    }
                    .monospacedDigit()
                }
            }
            Text("As the agent reported each tool starting and ending. Tools that ran at the same time count once in the session's tool time, so the shares can add up to more than 100%.")
                .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func when(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? "Today " + date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }

    static func energy(_ wattHours: Double?) -> String {
        guard let wattHours else { return "—" }
        if wattHours < 0.001 { return "<1 mWh" }
        return wattHours < 1 ? String(format: "%.0f mWh", wattHours * 1000) : String(format: "%.2f Wh", wattHours)
    }

    static func sourceLabel(_ source: String) -> String {
        source == "agent" ? "Agent" : source == "engine" ? "Engine" : source == "mcp" ? "MCP Proxy" : "Guessed"
    }

    static func sourceHelp(_ source: String) -> String {
        source == "agent" ? "Found by the agent's own session id" : source == "engine" ? "Found by the engine's conversation id"
            : source == "mcp" ? "Seen only through the MCP Proxy: tool calls, no model requests" : "Guessed from quiet time between requests"
    }
}

/// A session's time as one bar: the model, tools, waiting for you, and what can't be told.
private struct TimeShare: View {
    let session: XRay.Session

    var body: some View {
        let parts: [(Double, Color)] = [(session.modelSeconds, Tone.violet), (session.toolSeconds, Tone.blue),
                                        (session.idleSeconds, Tone.grey), (session.otherSeconds, Tone.grey.opacity(0.35))]
        let whole = max(1e-9, parts.map(\.0).reduce(0, +))
        GeometryReader { proxy in
            HStack(spacing: 0) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    Rectangle().fill(part.1).frame(width: proxy.size.width * part.0 / whole)
                }
            }
        }
    }
}

/// The requests and the gaps between them on a time line, task brackets under them, and the prompt growing below.
private struct SessionTimeline: View {
    let story: XRay.Story

    private static let gapColors: [String: Color] = ["tool": Tone.blue, "idle": Tone.grey, "unknown": Tone.grey.opacity(0.35)]
    private static let markColors: [String: Color] = ["error": Tone.red, "retry": Tone.amber, "switch": Tone.pink, "compaction": Tone.indigo]
    private static let modelColors: [Color] = [Tone.violet, Tone.lilac, Tone.indigo, Tone.rose, Tone.slate]

    private func color(_ model: String) -> Color {
        Self.modelColors[max(0, story.session.models.firstIndex(of: model) ?? 0) % Self.modelColors.count]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Timeline").font(.sized(.headline))
            Chart {
                ForEach(Array(story.gaps.enumerated()), id: \.offset) { _, gap in
                    RectangleMark(xStart: .value("From", gap.start), xEnd: .value("To", gap.end), y: .value("Lane", "Requests"), height: 10)
                        .foregroundStyle(Self.gapColors[gap.kind] ?? Tone.grey)
                }
                ForEach(Array(story.calls.enumerated()), id: \.offset) { _, call in
                    RectangleMark(xStart: .value("From", call.start), xEnd: .value("To", max(call.end, call.start.addingTimeInterval(1))),
                                  y: .value("Lane", "Requests"), height: 18)
                        .foregroundStyle(color(call.model))
                }
                ForEach(Array(story.tools.enumerated()), id: \.offset) { _, run in
                    RectangleMark(xStart: .value("From", run.start), xEnd: .value("To", max(run.end, run.start.addingTimeInterval(0.5))),
                                  y: .value("Lane", "Requests"), height: 14)
                        .foregroundStyle(run.ok ? Tone.blue : Tone.red)
                }
                ForEach(story.tasks) { task in
                    RectangleMark(xStart: .value("From", task.start), xEnd: .value("To", task.end), y: .value("Lane", "Tasks"), height: 4)
                        .foregroundStyle(task.finished == false ? Tone.amber : Color.secondary)
                        .annotation(position: .bottom, alignment: .leading) { Text("\(task.id)").font(.sized(.caption2)).foregroundStyle(.secondary) }
                }
                ForEach(Array(story.marks.enumerated()), id: \.offset) { _, mark in
                    RuleMark(x: .value("When", mark.time))
                        .foregroundStyle(Self.markColors[mark.kind] ?? Tone.grey)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            .chartYScale(domain: ["Requests", "Tasks"])
            .frame(height: 90)
            Chart {
                ForEach(Array(story.calls.enumerated()), id: \.offset) { _, call in
                    BarMark(x: .value("When", call.start), y: .value("Tokens", call.cached))
                        .foregroundStyle(Tone.blue.opacity(0.3))
                    BarMark(x: .value("When", call.start), y: .value("Tokens", call.prompt - call.cached))
                        .foregroundStyle(Tone.blue)
                }
            }
            .chartYAxis { AxisMarks { value in AxisGridLine(); AxisValueLabel { if let n = value.as(Int.self) { Text(compactTokens(n)) } } } }
            .frame(height: 120)
            HStack(spacing: 14) {
                ForEach(story.session.models, id: \.self) { model in
                    Label(model, systemImage: "square.fill").foregroundStyle(color(model)).font(.sized(.caption))
                }
                Label("Tool running", systemImage: "square.fill").foregroundStyle(Tone.blue).font(.sized(.caption))
                Label("Waiting for you", systemImage: "square.fill").foregroundStyle(Tone.grey).font(.sized(.caption))
                Label("Prompt from cache", systemImage: "square.fill").foregroundStyle(Tone.blue.opacity(0.3)).font(.sized(.caption))
            }
            if !story.marks.isEmpty { events }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static let eventCap = 200
    private static let eventsShown = 20
    private static let eventRowHeight: CGFloat = 18

    /// What happened, newest first: at most the 200 most recent, about 20 rows showing and a scroll bar for the rest,
    /// so a long session doesn't stretch the page.
    private var events: some View {
        let latest = Array(story.marks.suffix(Self.eventCap).reversed())
        let total = story.marks.count
        return VStack(alignment: .leading, spacing: 4) {
            Text(total > Self.eventCap ? "Latest \(Self.eventCap) of \(total) events, newest first"
                 : "\(total) \(total == 1 ? "event" : "events"), newest first")
                .font(.sized(.caption)).foregroundStyle(.secondary)
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(latest.enumerated()), id: \.offset) { _, mark in
                        Text("\(mark.time.formatted(date: .omitted, time: .shortened))  \(mark.detail)")
                            .font(.sized(.caption)).foregroundStyle(Self.markColors[mark.kind] ?? .secondary)
                            .lineLimit(1).truncationMode(.tail).help(mark.detail)
                            .frame(maxWidth: .infinity, minHeight: Self.eventRowHeight, maxHeight: Self.eventRowHeight, alignment: .leading)
                    }
                }
                .padding(.trailing, latest.count > Self.eventsShown ? 12 : 0)
            }
            .scrollIndicators(latest.count > Self.eventsShown ? .visible : .hidden)
            .frame(height: CGFloat(min(latest.count, Self.eventsShown)) * Self.eventRowHeight)
        }
    }
}
