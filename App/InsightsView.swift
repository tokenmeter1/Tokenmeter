import SwiftUI

/// The Insights section: what Tokenmeter noticed on its own. Overview leads with what needs attention and the
/// models still learning their normal; Anomalies lists every drift from normal and engine-reported fact with its
/// evidence; History keeps every finding's moments and every change seen (restarts, new versions and context sizes,
/// models loaded for the first time, machines that stopped answering). Insights notice; the Doctor investigates.
struct InsightsView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case overview, anomalies, history
        var id: String { rawValue }
        var title: String {
            switch self {
            case .overview: return "Overview"
            case .anomalies: return "Anomalies"
            case .history: return "History"
            }
        }
    }

    @AppStorage("insightsTab") private var tab = Tab.overview
    @AppStorage(InsightSensitivity.key, store: Prefs.defaults) private var sensitivity = InsightSensitivity.normal
    @State private var report: InsightsReport?
    @State private var history: InsightsHistory?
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
                Spacer(minLength: 0)
                Picker("Sensitivity", selection: $sensitivity) {
                    ForEach(InsightSensitivity.allCases) { Text($0.label).tag($0) }
                }
                .fixedSize()
                .help("Conservative finds less than Normal; Aggressive finds more. " + sensitivity.summary)
            }
            if let report {
                switch tab {
                case .overview: overview(report)
                case .anomalies: anomalies(report)
                case .history: historyTab()
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(40)
            }
        }
        .task(id: sensitivity) {
            while !Task.isCancelled {
                self.report = InsightsReport.current()
                if tab == .history { self.history = InsightStore.shared.history() }
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    private func title(_ tab: Tab, _ report: InsightsReport?) -> String {
        guard tab == .anomalies, let count = report?.open.count, count > 0 else { return tab.title }
        return "\(tab.title) · \(count)"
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
        if report.open.isEmpty {
            ContentUnavailableView("Nothing Needs Attention", systemImage: "checkmark.circle",
                                   description: Text("Every model with enough history is within its normal, and no engine reports trouble."))
                .frame(maxWidth: .infinity).padding(.vertical, 20).card()
        } else {
            ForEach(report.open) { InsightCard(insight: $0, doctor: doctor(for: $0, report), expanded: false) }
        }
        if !report.learning.isEmpty { learning(report.learning) }
    }

    @ViewBuilder private func anomalies(_ report: InsightsReport) -> some View {
        if report.open.isEmpty {
            ContentUnavailableView("No Anomalies", systemImage: "waveform.path.ecg",
                                   description: Text("Nothing has drifted from its normal for long enough to count, at \(sensitivity.label) sensitivity."))
                .frame(maxWidth: .infinity).padding(.vertical, 20).card()
        }
        ForEach(report.open) { InsightCard(insight: $0, doctor: doctor(for: $0, report), expanded: true) }
        if !report.recent.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Earlier Today").font(.headline)
                ForEach(report.recent) { insight in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(insight.state == "normal" ? "Marked normal" : "Resolved")
                            .font(.caption.weight(.semibold)).foregroundStyle(insight.state == "normal" ? Color.secondary : Tone.green)
                            .frame(width: 100, alignment: .leading)
                        Text(insight.title).font(.callout)
                        Text(insight.subject).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(Self.lasted(insight)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.card()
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
                history = InsightStore.shared.history()
            })) {
                ForEach(InsightRetention.choices, id: \.self) { Text(InsightRetention.label($0)).tag($0) }
            }
            .fixedSize()
            .help("How long findings and changes are kept on this Mac. A shorter time forgets what is older at once.")
        }
        .onAppear { history = InsightStore.shared.history() }
        let events = (history?.events ?? []).filter { filter == "all" || (filter == "changes" ? $0.type == "change" : $0.type == "finding") }
        if events.isEmpty {
            ContentUnavailableView("Nothing Yet", systemImage: "clock.arrow.circlepath",
                                   description: Text("Findings and changes (restarts, new versions and context sizes, models loaded for the first time, machines that stop answering) show here as they happen."))
                .frame(maxWidth: .infinity).padding(.vertical, 20).card()
        }
        ForEach(Self.byDay(events)) { day in
            VStack(alignment: .leading, spacing: 10) {
                Text(day.title).font(.headline)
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
            Text("Still Learning Their Normal").font(.headline)
            Text("A model is judged only against its own history. Until it has enough, nothing about it is called unusual.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(rows) { row in
                HStack(spacing: 10) {
                    Text(row.model).font(.callout).lineLimit(1)
                    Text("\(row.engine) · \(row.server)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 8)
                    Text("\(row.requests) of \(row.needRequests) requests · \(String(format: "%.1f", row.days)) of \(String(format: "%.0f", row.needDays)) days")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    ProgressView(value: min(1, min(Double(row.requests) / Double(max(1, row.needRequests)), row.days / max(0.1, row.needDays))))
                        .frame(width: 80).tint(Tone.blue)
                }
            }
        }.card()
    }

    private func figure(_ title: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 22, weight: .semibold, design: .monospaced)).foregroundStyle(tint)
        }
    }

    /// The Doctor's finding about the same model or server, if it has one now.
    private func doctor(for insight: Insight, _ report: InsightsReport) -> DoctorFinding? {
        report.doctor.first { $0.subject == insight.model || $0.subject == insight.server } ?? report.doctor.first { $0.subject == nil && insight.kind == "slower" }
    }

    static func lasted(_ insight: Insight) -> String {
        let end = insight.resolved ?? insight.updated
        let minutes = max(1, Int(end.timeIntervalSince(insight.opened) / 60))
        return minutes < 120 ? "lasted \(minutes) min" : "lasted \(minutes / 60) h"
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
            Text(event.time.formatted(date: .omitted, time: .shortened)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 48, alignment: .leading)
            Text(event.tag).font(.caption2.weight(.semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Capsule().fill(tint.opacity(0.18))).foregroundStyle(tint)
                .frame(width: 104, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(event.title).font(.callout.weight(.medium)).lineLimit(1)
                    Text(event.subject).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if !event.detail.isEmpty {
                    Text(event.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
                Text(insight.source == "engine" ? "Engine reports" : "Anomaly")
                    .font(.caption2.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(tint.opacity(0.18))).foregroundStyle(tint)
                Text(insight.priority >= 2 ? "High priority" : "Worth knowing").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text("since " + insight.opened.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary)
            }
            Text(insight.title).font(.headline)
            Text(insight.subject).font(.caption).foregroundStyle(.secondary)
            Text(insight.summary).font(.callout).fixedSize(horizontal: false, vertical: true)
            if expanded { EvidencePanel(evidence: insight.evidence) }
            HStack(spacing: 10) {
                Button(expanded ? "Hide Evidence" : "Evidence") { withAnimation(.snappy) { expanded.toggle() } }
                if insight.source == "anomaly" {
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
                    Text("Missing").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(evidence.missing, id: \.self) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Capsule().fill(GradeStyle.grey).frame(width: 10, height: 2.5)
                            Text(line).font(.caption).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if !evidence.alternatives.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Could Also Be").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(evidence.alternatives, id: \.self) { Text("· " + $0).font(.caption) }
                }
            }
            Text("As of " + evidence.asOf.formatted(date: .omitted, time: .standard)).font(.caption2).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
    }

    @ViewBuilder private func section(_ title: String, _ lines: [InsightLine]) -> some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        GradeMark(grade: line.grade, size: 7)
                        Text(line.label).font(.caption)
                        Spacer(minLength: 8)
                        Text(line.value).font(.caption.monospacedDigit().weight(.semibold))
                    }
                    .help("\(line.grade.label). \(line.grade.meaning)")
                }
            }
        }
    }
}
