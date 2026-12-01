import SwiftUI

/// The Insights section: what Tokenmeter noticed on its own. Overview leads with what needs attention and the
/// models still learning their normal; Anomalies lists every drift from normal and engine-reported fact with its
/// evidence; History keeps every finding's moments and every change seen (restarts, new versions and context sizes,
/// models loaded for the first time, machines that stopped answering). Insights notice; the Doctor investigates.
struct InsightsView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case overview, anomalies, forecasts, targets, history, visibility
        var id: String { rawValue }
        var title: String {
            switch self {
            case .overview: return "Overview"
            case .anomalies: return "Anomalies"
            case .forecasts: return "Forecasts"
            case .targets: return "Targets"
            case .history: return "History"
            case .visibility: return "Visibility"
            }
        }
    }

    @AppStorage("insightsTab") private var tab = Tab.overview
    @AppStorage(InsightSensitivity.key, store: Prefs.defaults) private var sensitivity = InsightSensitivity.normal
    @State private var report: InsightsReport?
    @State private var history: InsightsHistory?
    @State private var visibility: VisibilityReport?
    @AppStorage("insightsHistoryFilter") private var filter = "all"
    @AppStorage(InsightRetention.key, store: Prefs.defaults) private var keepDays = InsightRetention.standard

    var body: some View {
        let report = self.report
        PageScaffold(title: "Insights", subtitle: "What Tokenmeter noticed on its own: each model against its own normal, and what the engines report. Insights notice; the Doctor investigates.") {
            HStack(spacing: 12) {
                Picker("Section", selection: $tab) {
                    ForEach(Tab.allCases) { Text(title($0, report)).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                // Gizmo points at a tab when its content isn't showing.
                .gizmoFigure("insights.anomalies").gizmoFigure("insights.forecasts")
                .gizmoFigure("insights.history").gizmoFigure("insights.visibility").gizmoFigure("insights.targets")
                Spacer(minLength: 0)
                Picker("Sensitivity", selection: $sensitivity) {
                    ForEach(InsightSensitivity.allCases) { Text($0.label).tag($0) }
                }
                .fixedSize()
                .help("Conservative finds less than Normal; Aggressive finds more. " + sensitivity.summary)
                .gizmoFigure("insights.sensitivity")
            }
            if let report {
                Group {
                    switch tab {
                    case .overview: overview(report)
                    case .anomalies: anomalies(report)
                    case .forecasts: forecastsTab(report.forecasts)
                    case .targets: TargetsTab()
                    case .history: historyTab()
                    case .visibility: visibilityTab()
                    }
                }
                .gizmoFigure(tab == .overview ? "insights.attention" : "insights." + tab.rawValue)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(40)
            }
        }
        .task(id: sensitivity) {
            while !Task.isCancelled {
                self.report = InsightsReport.current()
                if tab == .history { self.history = InsightsHistory.current() }
                if tab == .visibility { self.visibility = Visibility.current() }
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    private func title(_ tab: Tab, _ report: InsightsReport?) -> String {
        let count: Int
        switch tab {
        case .anomalies: count = report?.open.count ?? 0
        case .forecasts: count = report?.forecasts?.forecasts.count ?? 0
        default: count = 0
        }
        return count > 0 ? "\(tab.title) · \(count)" : tab.title
    }

    @ViewBuilder private func overview(_ report: InsightsReport) -> some View {
        let high = report.open.filter { $0.priority >= 2 }.count
        HStack(alignment: .top, spacing: 28) {
            figure("Need Attention", "\(report.open.count)", tint: report.open.isEmpty ? Tone.green : Tone.amber)
            figure("High Priority", "\(high)", tint: high > 0 ? Tone.amber : .primary)
            figure("Still Learning", "\(report.learning.count)", tint: .primary)
            figure("Resolved Today", "\(report.recent.filter { $0.state == "resolved" }.count)", tint: .primary)
            Spacer(minLength: 0)
        }.card(padding: 22)
        ForEach(Self.outlooks(report.forecasts), id: \.machine) { outlook in OutlookCard(outlook: outlook) { tab = .forecasts } }
        if report.open.isEmpty {
            ContentUnavailableView("Nothing Needs Attention", systemImage: "checkmark.circle",
                                   description: Text("Every model with enough history is within its normal, and no engine reports trouble."))
                .frame(maxWidth: .infinity).padding(.vertical, 20).card()
        } else {
            ForEach(report.open) { InsightCard(insight: $0, doctor: doctor(for: $0, report), expanded: false) }
        }
        fleet(report)
        if !report.learning.isEmpty { learning(report.learning) }
    }

    @ViewBuilder private func anomalies(_ report: InsightsReport) -> some View {
        if report.open.isEmpty {
            ContentUnavailableView("No Anomalies", systemImage: "waveform.path.ecg",
                                   description: Text("Nothing has drifted from its normal for long enough to count, at \(sensitivity.label) sensitivity."))
                .frame(maxWidth: .infinity).padding(.vertical, 20).card()
        }
        ForEach(report.open) { InsightCard(insight: $0, doctor: doctor(for: $0, report), expanded: true) }
        fleet(report)
        if !report.recent.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Earlier Today").font(.sized(.headline))
                ForEach(report.recent) { insight in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(insight.state == "normal" ? "Marked normal" : "Resolved")
                            .font(.sized(.caption).weight(.semibold)).foregroundStyle(insight.state == "normal" ? Color.secondary : Tone.green)
                            .frame(width: 100, alignment: .leading)
                        Text(insight.title).font(.sized(.callout))
                        Text(insight.subject).font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(Self.lasted(insight)).font(.sized(.caption)).foregroundStyle(.secondary)
                    }
                }
            }.card()
        }
    }

    /// Which connected machines are put together with this one, and which keep theirs to themselves.
    @ViewBuilder private func fleet(_ report: InsightsReport) -> some View {
        let machines = report.fleet ?? []
        let silent = report.notSharing ?? []
        if !machines.isEmpty || !silent.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Across the Fleet").font(.sized(.headline))
                if !machines.isEmpty {
                    Text("This Mac's findings, forecasts and history, with \(ForecastStore.list(machines.map(\.name)))'s. Each one from another machine says where it is; it is marked normal there.")
                        .font(.sized(.callout)).fixedSize(horizontal: false, vertical: true)
                }
                if !silent.isEmpty {
                    Text(silent.count == 1
                         ? "\(silent[0]) doesn't share its usage history, so its findings stay there. Add it to the mesh, or switch on Share Usage History Outside the Mesh on its Mesh page, to see them here."
                         : "\(ForecastStore.list(silent)) don't share their usage history, so their findings stay there. Add them to the mesh, or switch on Share Usage History Outside the Mesh on their Mesh pages, to see them here.")
                        .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).card()
        }
    }

    @ViewBuilder private func visibilityTab() -> some View {
        let report = visibility
        Text("How much of each engine Tokenmeter can actually see, and what would let it see more.").font(.sized(.callout)).foregroundStyle(.secondary)
            .onAppear { visibility = Visibility.current() }
        VStack(alignment: .leading, spacing: 10) {
            Text("Telemetry Coverage Across the Fleet").font(.sized(.headline))
            Text("\(report?.engines ?? 0) engine\(report?.engines == 1 ? "" : "s") on \(report?.machines ?? 0) machine\(report?.machines == 1 ? "" : "s")")
                .font(.sized(.caption)).foregroundStyle(.secondary)
            if (report?.rows ?? []).isEmpty {
                Text("No engine is running. Each one shows here once it answers.").font(.sized(.callout)).foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        Text("Engine")
                        ForEach(Visibility.columns, id: \.self) { Text($0).frame(width: 78, alignment: .leading) }
                        Text("Visible").gridColumnAlignment(.trailing)
                    }.font(.sized(.caption)).foregroundStyle(.secondary)
                    ForEach(report?.rows ?? []) { row in
                        GridRow {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(row.engine).font(.sized(.callout).weight(.semibold))
                                Text(row.place).font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            ForEach(row.cells, id: \.group) { cell in
                                Text(cell.label).font(.sized(.caption).weight(cell.state == "none" || cell.state == "notApplicable" ? .regular : .semibold))
                                    .underline(cell.state == "switchable")
                                    .foregroundStyle(Self.cellColor(cell.state))
                                    .frame(width: 78, alignment: .leading)
                                    .help("\(cell.group): \(cell.detail)")
                            }
                            Text(row.count).font(.sized(.callout).monospacedDigit())
                        }
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).card()
        if let unlocks = report?.unlocks, !unlocks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Unlock More").font(.sized(.headline))
                Text("A step for each engine in the table, on every machine, ordered by how much each one shows. Tokenmeter does not take them for you.").font(.sized(.caption)).foregroundStyle(.secondary)
                ForEach(unlocks) { unlock in
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 1) {
                            if !unlock.engine.isEmpty {
                                Text("\(unlock.engine) · \(unlock.place)").font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Text(unlock.step).font(.sized(.callout).weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                            Text(unlock.gain).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Text(unlock.enables).font(.sized(.caption)).foregroundStyle(unlock.weight > 0 || unlock.engine.isEmpty ? Tone.blue : GradeStyle.grey)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).card()
        }
        if let never = report?.never, !never.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Never Visible").font(.sized(.headline))
                ForEach(never, id: \.self) { line in
                    Text("•  " + line + ".").font(.sized(.callout)).fixedSize(horizontal: false, vertical: true)
                }
                Text("No setting changes that. Findings that need them stay off for those engines and are never shown as zero.")
                    .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading).card()
        }
    }

    static func cellColor(_ state: String) -> Color {
        switch state {
        case "good": return Tone.green
        case "partial": return Tone.amber
        case "timed", "switchable": return Tone.blue
        default: return GradeStyle.grey
        }
    }

    @ViewBuilder private func forecastsTab(_ report: ForecastsReport?) -> some View {
        Text("What is likely to happen next. Every item here is a prediction, not an engine-reported fact.")
            .font(.sized(.callout)).foregroundStyle(.secondary)
        VStack(alignment: .leading, spacing: 8) {
            Text("Track Record").font(.sized(.headline))
            Text("How past forecasts turned out on each machine, last 30 days").font(.sized(.caption)).foregroundStyle(.secondary)
            if let record = report?.record, !record.isEmpty {
                ForEach(record) { row in
                    HStack(spacing: 12) {
                        Text(row.label + (row.machine.map { " · \($0)" } ?? "")).font(.sized(.callout)).lineLimit(1).frame(width: 260, alignment: .leading)
                        Text("\(row.held) of \(row.scored) held").font(.sized(.callout).monospacedDigit()).frame(width: 130, alignment: .leading)
                        Text(row.note).font(.sized(.caption)).foregroundStyle(row.tone == "green" ? Tone.green : row.tone == "amber" ? Tone.amber : GradeStyle.grey)
                        Spacer(minLength: 0)
                    }
                }
            } else {
                Text("No forecast has come due yet. Each is scored when its time comes, and a kind notifies only once most of its forecasts held.")
                    .font(.sized(.caption)).fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).card()
        if (report?.forecasts ?? []).isEmpty {
            ContentUnavailableView("Nothing Forecast", systemImage: "chart.line.uptrend.xyaxis",
                                   description: Text("Nothing is heading for a limit within the hour, and no slow trend stands out over the last two weeks."))
                .frame(maxWidth: .infinity).padding(.vertical, 20).card()
        }
        ForEach(report?.forecasts ?? []) { ForecastCard(forecast: $0) }
        if let blind = report?.notForecast, !blind.isEmpty {
            Text("Not forecast: " + blind.joined(separator: "; ") + ".").font(.sized(.caption)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func historyTab() -> some View {
        HStack(spacing: 12) {
            Picker("Show", selection: $filter) {
                Text("All").tag("all")
                Text("Findings").tag("findings")
                Text("Changes").tag("changes")
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Spacer(minLength: 0)
            Picker("Keep", selection: Binding(get: { keepDays }, set: { days in
                _ = InsightStore.shared.setRetention(days)
                history = InsightsHistory.current()
            })) {
                ForEach(InsightRetention.choices, id: \.self) { Text(InsightRetention.label($0)).tag($0) }
            }
            .fixedSize()
            .help("How long findings and changes are kept on this Mac. A shorter time forgets what is older at once. Each connected machine keeps its own for as long as it is set to.")
        }
        .onAppear { history = InsightsHistory.current() }
        let events = (history?.events ?? []).filter { filter == "all" || (filter == "changes" ? $0.type == "change" : $0.type == "finding") }
        if events.isEmpty {
            ContentUnavailableView("Nothing Yet", systemImage: "clock.arrow.circlepath",
                                   description: Text("Findings and changes (restarts, new versions and context sizes, models loaded for the first time, machines that stop answering) show here as they happen."))
                .frame(maxWidth: .infinity).padding(.vertical, 20).card()
        }
        ForEach(Self.byDay(events)) { day in
            VStack(alignment: .leading, spacing: 10) {
                Text(day.title).font(.sized(.headline))
                ForEach(day.events) { HistoryRow(event: $0) }
            }.card()
        }
    }

    /// The events under "Today", "Yesterday", a weekday this week, or a date, newest first.
    struct HistoryDay: Identifiable {
        var title: String
        var events: [HistoryEvent]
        var id: String { title }
    }

    static func byDay(_ events: [HistoryEvent], now: Date = Date()) -> [HistoryDay] {
        let calendar = Calendar.current
        var days: [HistoryDay] = []
        for event in events {
            let ago = calendar.dateComponents([.day], from: calendar.startOfDay(for: event.time), to: calendar.startOfDay(for: now)).day ?? 0
            let title = ago == 0 ? "Today" : ago == 1 ? "Yesterday"
                : event.time.formatted(ago < 7 ? Date.FormatStyle.dateTime.weekday(.wide) : Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated))
            if days.last?.title == title { days[days.count - 1].events.append(event) } else { days.append(HistoryDay(title: title, events: [event])) }
        }
        return days
    }

    private func learning(_ rows: [InsightLearning]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Still Learning Their Normal").font(.sized(.headline))
            Text("A model is judged only against its own history. Until it has enough, nothing about it is called unusual.")
                .font(.sized(.caption)).foregroundStyle(.secondary)
            ForEach(rows) { row in
                HStack(spacing: 10) {
                    Text(row.model).font(.sized(.callout)).lineLimit(1)
                    Text("\(row.engine) · \(row.server)" + (row.machine.map { " · on \($0)" } ?? "")).font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 8)
                    Text("\(row.requests) of \(row.needRequests) requests · \(String(format: "%.1f", row.days)) of \(String(format: "%.0f", row.needDays)) days")
                        .font(.sized(.caption).monospacedDigit()).foregroundStyle(.secondary)
                    ProgressView(value: min(1, min(Double(row.requests) / Double(max(1, row.needRequests)), row.days / max(0.1, row.needDays))))
                        .frame(width: 80).tint(Tone.blue)
                }
            }
        }.card()
    }

    private func figure(_ title: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.sized(.caption)).foregroundStyle(.secondary)
            Text(value).font(.system(size: TextLook.pt(22), weight: .semibold, design: .monospaced)).foregroundStyle(tint)
        }
    }

    /// The Doctor's finding about the same model or server, if it has one now.
    /// This Mac's Capacity outlook and the connected machines', each named once there is more than one.
    static func outlooks(_ report: ForecastsReport?) -> [CapacityOutlook] {
        let others = report?.outlooks ?? []
        guard var here = report?.outlook else { return others }
        if !others.isEmpty { here.machine = "this Mac" }
        return [here] + others
    }

    private func doctor(for insight: Insight, _ report: InsightsReport) -> DoctorFinding? {
        guard insight.machine == nil else { return nil }
        return report.doctor.first { $0.subject == insight.model || $0.subject == insight.server } ?? report.doctor.first { $0.subject == nil && insight.kind == "slower" }
    }

    static func lasted(_ insight: Insight) -> String {
        let end = insight.resolved ?? insight.updated
        let minutes = max(1, Int(end.timeIntervalSince(insight.opened) / 60))
        return minutes < 120 ? "lasted \(minutes) min" : "lasted \(minutes / 60) h"
    }
}

/// What Insights noticed, in one line, while anything needs attention: on the Monitor and in the menu bar.
struct InsightsBanner: View {
    var compact = false
    var open: () -> Void
    @State private var headline: String?

    var body: some View {
        // A stack rather than a Group, so it exists (and its task runs) while there is nothing to show.
        VStack(alignment: .leading, spacing: 0) {
            if let headline {
                if compact {
                    Button(action: open) {
                        Label(headline, systemImage: "lightbulb").font(.sized(.caption)).foregroundStyle(Tone.amber).lineLimit(2).multilineTextAlignment(.leading)
                    }.buttonStyle(.plain)
                } else {
                    HStack(spacing: 12) {
                        Text(headline).font(.sized(.callout)).lineLimit(1)
                        Spacer(minLength: 8)
                        Button("Open Insights", action: open).controlSize(.small)
                    }
                    .card(padding: 14)
                    .overlay(alignment: .leading) { UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 14).fill(Tone.amber).frame(width: 3) }
                }
            }
        }
        .task {
            while !Task.isCancelled {
                headline = InsightOutlet.headline(InsightStore.shared.insights.filter(\.isOpen))
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }
}

/// Capacity outlook: memory now and where it is heading, on the Overview.
struct OutlookCard: View {
    let outlook: CapacityOutlook
    var open: () -> Void

    var body: some View {
        let close = outlook.gauge.fraction >= 0.85
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Capacity Outlook" + (outlook.machine.map { " · \($0)" } ?? "")).font(.sized(.headline))
                Spacer()
                Text(outlook.gauge.state).font(.sized(.caption).weight(.semibold)).foregroundStyle(close ? Tone.amber : .primary)
            }
            ProgressView(value: outlook.gauge.fraction).tint(close ? Tone.amber : Tone.blue)
            Text(outlook.gauge.detail).font(.sized(.caption)).foregroundStyle(.secondary)
            Text(outlook.text).font(.sized(.callout)).fixedSize(horizontal: false, vertical: true)
            if outlook.forecast != nil {
                HStack {
                    Text("Prediction, not an engine-reported fact.").font(.sized(.caption).italic()).foregroundStyle(Tone.violet)
                    Spacer()
                    Button("Forecast", action: open).controlSize(.small)
                }
            }
        }.card()
    }
}

/// One forecast: a prediction, never a fact. A deadline gives a range, what it assumes, what it rests on and when
/// it will be scored; a slow trend says it isn't scored. Violet, the colour of what is judged.
struct ForecastCard: View {
    let forecast: Forecast

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(forecast.isDeadline ? "Forecast" : "Slow trend")
                    .font(.sized(.caption2).weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(Tone.violet.opacity(0.18))).foregroundStyle(Tone.violet)
                Text(forecast.title).font(.sized(.headline))
            }
            Text(forecast.subject + (forecast.isDeadline ? " · made " + forecast.made.formatted(.relative(presentation: .named)) : ""))
                .font(.sized(.caption)).foregroundStyle(.secondary)
            if let gauge = forecast.gauge {
                let close = gauge.fraction >= 0.85
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(gauge.label).font(.sized(.caption)).foregroundStyle(.secondary)
                        Spacer()
                        Text(gauge.state).font(.sized(.caption).weight(.semibold)).foregroundStyle(close ? Tone.amber : .primary)
                    }
                    ProgressView(value: gauge.fraction).tint(close ? Tone.amber : Tone.blue)
                    Text(gauge.detail).font(.sized(.caption)).foregroundStyle(.secondary)
                }
            }
            Text(forecast.summary).font(.sized(.callout)).fixedSize(horizontal: false, vertical: true)
            Text("Prediction, not an engine-reported fact.").font(.sized(.caption).italic()).foregroundStyle(Tone.violet)
            if let chart = forecast.chart {
                ForecastChartView(chart: chart).frame(height: 150)
                Text(chart.unit == "GB" ? "Memory in use, GB. The shaded area is the range of the forecast." : "Requests waiting. The shaded area is the range of the forecast.")
                    .font(.sized(.caption2)).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 18) {
                part("It assumes", forecast.assumes)
                part("It rests on", forecast.restsOn)
                part(forecast.isDeadline ? "It will be scored" : "Scoring", forecast.scoring)
            }
            if !forecast.alternatives.isEmpty {
                Text("Other explanations: " + forecast.alternatives.map { $0.prefix(1).lowercased() + $0.dropFirst() }.joined(separator: ", ") + ".")
                    .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .card()
        .overlay(alignment: .leading) { UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 14).fill(Tone.violet).frame(width: 3) }
    }

    private func part(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.sized(.caption).weight(.semibold)).foregroundStyle(.secondary)
            Text(text).font(.sized(.caption)).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What was read (a line), the limit it is heading for (dashed), and the range it projects to (shaded).
struct ForecastChartView: View {
    let chart: ForecastChart

    var body: some View {
        GeometryReader { proxy in
            let all = chart.points + chart.fast + chart.slow
            let t0 = all.map(\.time).min() ?? Date(), t1 = max((all.map(\.time).max() ?? Date()).timeIntervalSince(t0), 1)
            let top = max(all.map(\.value).max() ?? 1, chart.limit ?? 0)
            let floor = max(0, (all.map(\.value).min() ?? 0) - (top - (all.map(\.value).min() ?? 0)) * 0.25)
            let span = max(top * 1.04 - floor, 0.001)
            let left: CGFloat = 36, bottom: CGFloat = 18
            let width = proxy.size.width - left - 4, height = proxy.size.height - bottom
            let at = { (p: ForecastPoint) -> CGPoint in
                CGPoint(x: left + CGFloat(p.time.timeIntervalSince(t0) / t1) * width, y: height * (1 - CGFloat((p.value - floor) / span)))
            }
            ZStack(alignment: .topLeading) {
                if chart.fast.count == 2, chart.slow.count == 2 {
                    Path { path in
                        path.move(to: at(chart.fast[0])); path.addLine(to: at(chart.fast[1])); path.addLine(to: at(chart.slow[1])); path.closeSubpath()
                    }.fill(Tone.violet.opacity(0.2))
                    Path { path in
                        for end in [chart.fast, chart.slow] {
                            path.move(to: at(end[0]))
                            path.addLine(to: at(end[1]))
                        }
                    }.stroke(Tone.violet, style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                }
                if let limit = chart.limit {
                    let y = height * (1 - CGFloat((limit - floor) / span))
                    Path { path in path.move(to: CGPoint(x: left, y: y)); path.addLine(to: CGPoint(x: proxy.size.width - 4, y: y)) }
                        .stroke(Tone.amber, style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    Text(chart.limitLabel ?? "").font(.sized(.caption2)).foregroundStyle(Tone.amber).offset(x: left + 4, y: y - 14)
                }
                Path { path in
                    for (index, point) in chart.points.enumerated() {
                        if index == 0 { path.move(to: at(point)) } else { path.addLine(to: at(point)) }
                    }
                }.stroke(Tone.blue, lineWidth: 2)
                if let last = chart.points.last {
                    Text(String(format: "%.1f", last.value)).font(.sized(.caption2)).foregroundStyle(.secondary)
                        .frame(width: left - 6, alignment: .trailing).offset(y: at(last).y - 7)
                }
                Text(String(format: "%.0f", floor)).font(.sized(.caption2)).foregroundStyle(.secondary)
                    .frame(width: left - 6, alignment: .trailing).offset(y: height - 7)
                ForEach(marks, id: \.self) { time in
                    Text(label(time)).font(.sized(.caption2)).foregroundStyle(.secondary)
                        .fixedSize()
                        .position(x: min(proxy.size.width - 24, max(left + 24, at(ForecastPoint(time: time, value: floor)).x)), y: height + 10)
                }
            }
        }
    }

    private var marks: [Date] {
        var times = [chart.points.first?.time, chart.points.last?.time, chart.fast.last?.time].compactMap { $0 }
        if let slow = chart.slow.last?.time, slow != chart.fast.last?.time { times.append(slow) }
        return times
    }

    private func label(_ time: Date) -> String {
        let minutes = Int((time.timeIntervalSince(chart.points.last?.time ?? time) / 60).rounded())
        return minutes == 0 ? "now" : minutes > 0 ? "+\(minutes) min" : "\(-minutes) min ago"
    }
}

/// A line of History: when, a tag in its state colour that never wraps, what and about what, and for a change how
/// it is known.
struct HistoryRow: View {
    let event: HistoryEvent

    private var tint: Color {
        switch event.tone {
        case "amber": return Tone.amber
        case "green": return Tone.green
        case "grey": return GradeStyle.grey
        default: return Tone.blue
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(event.time.formatted(date: .omitted, time: .shortened)).font(.sized(.caption).monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 48, alignment: .leading)
            Text(event.tag).font(.sized(.caption2).weight(.semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Capsule().fill(tint.opacity(0.18))).foregroundStyle(tint)
                .frame(width: 104, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(event.title).font(.sized(.callout).weight(.medium)).lineLimit(1)
                    Text(event.subject).font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
                if !event.detail.isEmpty {
                    Text(event.detail).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if let grade = event.grade {
                GradeMark(grade: grade, size: 7).help("\(grade.label). \(grade.meaning)")
            }
        }
    }
}

/// One finding: what changed, about what, since when, with its evidence, a way to call it normal, and a way to
/// the Doctor when it has something to say about the same model.
struct InsightCard: View {
    let insight: Insight
    let doctor: DoctorFinding?
    @State var expanded: Bool
    @State private var marked = false

    private var tint: Color { insight.priority >= 2 ? Tone.amber : Tone.blue }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(insight.kind == "unnamed" ? "The proxy saw" : insight.source == "engine" ? "Engine reports" : "Anomaly")
                    .font(.sized(.caption2).weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(tint.opacity(0.18))).foregroundStyle(tint)
                Text(insight.priority >= 2 ? "High priority" : "Worth knowing").font(.sized(.caption)).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text("since " + insight.opened.formatted(date: .omitted, time: .shortened)).font(.sized(.caption)).foregroundStyle(.secondary)
            }
            Text(insight.title).font(.sized(.headline))
            Text(insight.subject).font(.sized(.caption)).foregroundStyle(.secondary)
            Text(insight.summary).font(.sized(.callout)).fixedSize(horizontal: false, vertical: true)
            if expanded { EvidencePanel(evidence: insight.evidence) }
            HStack(spacing: 10) {
                Button(expanded ? "Hide Evidence" : "Evidence") { withAnimation(.snappy) { expanded.toggle() } }
                if insight.source == "anomaly", let machine = insight.machine {
                    Text("Found on \(machine): mark it normal there.").font(.sized(.caption)).foregroundStyle(.secondary)
                } else if insight.source == "anomaly" {
                    Button(marked ? "Marked Normal" : "Mark as Normal") {
                        marked = InsightStore.shared.markNormal(insight.id)
                    }
                    .disabled(marked)
                    .help("Says this is normal for it: the finding closes and this rule needs twice the gap before it opens again.")
                }
                if doctor != nil {
                    Button("Investigate in Doctor") { AppStore.shared.server = "here" }
                        .help(doctor.map { "The Doctor: \($0.title)" } ?? "")
                }
                if let action = insight.action, insight.machine == nil, insight.isOpen {
                    Button(action.hasPrefix("connect-agent") ? "Connect the Agent…" : "Open") { AppStore.shared.perform(action) }
                        .buttonStyle(.borderedProminent)
                }
            }.controlSize(.small)
        }
        .card()
        .overlay(alignment: .leading) { UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 14).fill(tint).frame(width: 3) }
    }
}

/// Why Tokenmeter thinks what it thinks: observed, worked out, judged, missing, and what else could explain it.
struct EvidencePanel: View {
    let evidence: InsightEvidence

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            section("Observed", evidence.observed)
            section("Worked Out", evidence.calculated)
            section("Judged (Could Be Wrong)", evidence.inferred)
            if !evidence.missing.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Missing").font(.sized(.caption).weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(evidence.missing, id: \.self) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Capsule().fill(GradeStyle.grey).frame(width: 10, height: 2.5)
                            Text(line).font(.sized(.caption)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if !evidence.alternatives.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Could Also Be").font(.sized(.caption).weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(evidence.alternatives, id: \.self) { Text("· " + $0).font(.sized(.caption)) }
                }
            }
            Text("As of " + evidence.asOf.formatted(date: .omitted, time: .standard)).font(.sized(.caption2)).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
    }

    @ViewBuilder private func section(_ title: String, _ lines: [InsightLine]) -> some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.sized(.caption).weight(.semibold)).foregroundStyle(.secondary)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        GradeMark(grade: line.grade, size: 7)
                        Text(line.label).font(.sized(.caption))
                        Spacer(minLength: 8)
                        Text(line.value).font(.sized(.caption).monospacedDigit().weight(.semibold))
                    }
                    .help("\(line.grade.label). \(line.grade.meaning)")
                }
            }
        }
    }
}
