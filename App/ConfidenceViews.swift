import SwiftUI

/// How a figure is known, drawn the same on every page: a dot says how a figure is known, a dash says it is
/// not known and why, and a figure never shows both. White stands for the engine or the machine, blue for
/// Tokenmeter itself, violet for a judgment; a solid mark is direct, a ring is derived and a dotted ring is a
/// guess. The same colours as `Format.grades` in the KDE app; the light set is deeper so it reads on white.
enum GradeStyle {
    enum Shape { case dot, ring, dotted, square, dash }

    static let ink = Tone.pair("#E8ECF5", "#2B3140")
    static let blue = Tone.pair("#48B8FF", "#1F6FB2")
    static let blueWord = Tone.pair("#8FD3FF", "#1F6FB2")
    static let violet = Tone.pair("#B9A6FF", "#6B4FD8")
    static let violetWord = Tone.pair("#C4B3FF", "#6B4FD8")
    static let grey = Tone.pair("#A3AEC6", "#6B7385")
    static let green = Tone.pair("#7FE8C4", "#0A8560")
    static let amber = Tone.pair("#FFB45C", "#A86200")

    static func shape(_ grade: Evidence) -> Shape {
        switch grade {
        case .measured, .timed: return .dot
        case .averaged, .calculated: return .ring
        case .inferred: return .dotted
        case .declared: return .square
        case .unknown: return .dash
        }
    }

    /// The mark's colour.
    static func mark(_ grade: Evidence) -> Color {
        switch grade {
        case .measured, .averaged, .declared: return ink
        case .timed, .calculated: return blue
        case .inferred: return violet
        case .unknown: return grey
        }
    }

    /// The grade's name in text.
    static func word(_ grade: Evidence) -> Color {
        switch grade {
        case .measured, .averaged, .declared: return ink
        case .timed, .calculated: return blueWord
        case .inferred: return violetWord
        case .unknown: return grey
        }
    }

    /// A missing figure's dash colour and its word.
    static func dash(_ availability: Availability) -> (color: Color, label: String) {
        switch availability {
        case .reported: return (green, "Reported")
        case .stale: return (amber, "Last known")
        case .unavailable: return (amber, "Didn't answer")
        case .notEnabled: return (blueWord, "Can be switched on")
        case .notSupported: return (grey, "Not supported")
        case .notApplicable: return (grey, "Not applicable")
        }
    }
}

/// A grade's mark: a dot, a ring, a dotted ring or a square ring.
struct GradeMark: View {
    let grade: Evidence
    var size: CGFloat = 7

    var body: some View {
        let color = GradeStyle.mark(grade)
        let line = max(1.2, size / 6)
        Group {
            switch GradeStyle.shape(grade) {
            case .dot: Circle().fill(color)
            case .ring: Circle().strokeBorder(color, lineWidth: line)
            case .dotted: Circle().strokeBorder(color, style: StrokeStyle(lineWidth: line, dash: [line, line * 1.4]))
            case .square: Rectangle().strokeBorder(color, lineWidth: line)
            case .dash: Capsule().fill(color).frame(height: line)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(grade.label)
    }
}

/// The mark beside a figure that opens its provenance card: the grade's dot when there is a value, nothing
/// when nothing says how it is known.
struct FigureMark: View {
    let name: String
    let figure: Provenance?
    var size: CGFloat = 7
    @State private var open = false

    var body: some View {
        if let figure, figure.known {
            Button { open.toggle() } label: { GradeMark(grade: figure.grade, size: size).padding(4).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .padding(-4)
                .help("\(figure.grade.label). \(figure.grade.meaning)")
                .popover(isPresented: $open, arrowEdge: .bottom) { ProvenanceCard(name: name, figure: figure) }
        }
    }
}

/// A missing figure: a dash in the colour of why it is missing, which opens the reason.
struct FigureDash: View {
    let name: String
    let figure: Provenance?
    var font: Font = .system(.callout, design: .monospaced).weight(.semibold)
    @State private var open = false

    var body: some View {
        if let figure {
            let dash = GradeStyle.dash(figure.availability)
            Button { open.toggle() } label: { Text("—").font(font).foregroundStyle(dash.color) }
                .buttonStyle(.plain)
                .help(dash.label)
                .popover(isPresented: $open, arrowEdge: .bottom) { ProvenanceCard(name: name, figure: figure) }
        } else {
            Text("—").font(font)
        }
    }
}

/// How one figure is known, or why it isn't: the grade or the reason, where it came from, how Tokenmeter got
/// to it and anything to keep in mind.
struct ProvenanceCard: View {
    let name: String
    let figure: Provenance

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name).font(.headline)
            if figure.known {
                HStack(spacing: 7) {
                    GradeMark(grade: figure.grade, size: 9)
                    Text(figure.grade.label).font(.callout.weight(.semibold)).foregroundStyle(GradeStyle.word(figure.grade))
                }
                Text(figure.grade.meaning).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                    GridRow {
                        Text("Source").foregroundStyle(.secondary)
                        Text(figure.source.isEmpty ? "—" : figure.source).fixedSize(horizontal: false, vertical: true)
                    }
                    GridRow(alignment: .top) {
                        Text("How").foregroundStyle(.secondary)
                        Text(figure.method).fixedSize(horizontal: false, vertical: true)
                    }
                }.font(.caption)
                if let caveat = figure.caveat {
                    Text(caveat).font(.caption).foregroundStyle(GradeStyle.amber).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                let dash = GradeStyle.dash(figure.availability)
                HStack(spacing: 7) {
                    Capsule().fill(dash.color).frame(width: 12, height: 2.5)
                    Text(dash.label).underline(figure.availability.state == "notEnabled")
                        .font(.callout.weight(.semibold)).foregroundStyle(dash.color)
                }
                let note = { () -> String in
                    if case .notEnabled(let hint) = figure.availability, !hint.isEmpty { return hint }
                    return figure.method
                }()
                if !note.isEmpty { Text(note).font(.caption).fixedSize(horizontal: false, vertical: true) }
                Text("A dash is never zero: it means the figure isn't known.").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
    }
}

extension MonitorTotals {
    /// How a total is known, for the summary bar's mark or dash.
    func figure(_ name: String) -> Provenance {
        if online == 0 { return .missing(.notApplicable, note: "No server is online.") }
        if unknown.contains(name) { return .missing(.unavailable, note: "Not every online server reports it, so the sum would leave some out.") }
        return Provenance(grade: .calculated, availability: .reported, source: "every online server",
                          method: "The sum over \(online) online server\(online == 1 ? "" : "s").")
    }
}

// MARK: - Telemetry coverage

/// How much of a server Tokenmeter can see, as a row of segments: one per figure that applies, in its grade's
/// colour when known and its reason's colour when not, with "11 of 14 visible" beside it. Clicking it lists the
/// figures when `details` is on.
struct TelemetryMeter: View {
    let rows: [TelemetryRow]
    var title = "Telemetry"
    var details = true
    @State private var open = false

    private var shown: [TelemetryRow] { rows.filter { $0.provenance.availability != .notApplicable } }

    var body: some View {
        let coverage = TelemetryCoverage(rows)
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(title).font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(coverage.summary + (coverage.switchable > 0 ? "  ·  \(coverage.switchable) can be switched on" : ""))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                HStack(spacing: 2) {
                    ForEach(shown) { row in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Self.color(row.provenance).opacity(row.provenance.known ? 0.9 : 0.55))
                            .frame(height: 6)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { if details { open.toggle() } }
                .help("What Tokenmeter can see of this server. Click for each figure.")
                .popover(isPresented: $open, arrowEdge: .bottom) {
                    // Short lines that stay inside the popover: each figure's explanation is a tooltip on it.
                    VStack(alignment: .leading, spacing: 6) {
                        TelemetryList(rows: rows, compact: true)
                        Text("Hover a figure for why it's missing or where it comes from.")
                            .font(.caption2).foregroundStyle(.secondary).padding(.horizontal, 6)
                    }
                    .padding(8).frame(width: 360)
                }
            }
        }
    }

    static func color(_ provenance: Provenance) -> Color {
        provenance.known ? GradeStyle.mark(provenance.grade) : GradeStyle.dash(provenance.availability).color
    }
}

/// An engine's figures one per line: the grade's dot or the reason's dash, the figure, the grade or reason in its
/// colour, and where it comes from or what to switch on. Figures with nothing to report are left out. `compact`
/// (the Monitor card's popover) leaves the explanation out of the line and shows it as a tooltip on hovering it.
struct TelemetryList: View {
    let rows: [TelemetryRow]
    var compact = false

    var body: some View {
        if compact {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows.filter { $0.provenance.availability != .notApplicable }) { row in
                    CompactTelemetryLine(row: row)
                }
            }
        } else {
            grid
        }
    }

    private var grid: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 9) {
            ForEach(rows.filter { $0.provenance.availability != .notApplicable }) { row in
                let p = row.provenance
                let dash = GradeStyle.dash(p.availability)
                GridRow {
                    Group {
                        if p.known { FigureMark(name: row.label, figure: p, size: 8) } else {
                            Capsule().fill(dash.color).frame(width: 10, height: 2.5)
                        }
                    }.frame(width: 12)
                    Text(row.label).font(.callout)
                    Text(p.known ? p.grade.label : dash.label).underline(!p.known && p.availability.state == "notEnabled")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(p.known ? GradeStyle.word(p.grade) : dash.color)
                    Text(p.known ? p.source : Self.note(p)).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    static func note(_ p: Provenance) -> String {
        if case .notEnabled(let hint) = p.availability, !hint.isEmpty { return hint }
        return p.method
    }
}

/// One figure in the compact list: its mark or dash, its name and its grade or reason, lit while hovered, with
/// where it comes from (or why it is missing) as the tooltip.
private struct CompactTelemetryLine: View {
    let row: TelemetryRow
    @State private var hovered = false

    var body: some View {
        let p = row.provenance
        let dash = GradeStyle.dash(p.availability)
        let note = p.known ? p.source : TelemetryList.note(p)
        HStack(spacing: 10) {
            Group {
                if p.known { FigureMark(name: row.label, figure: p, size: 8) } else {
                    Capsule().fill(dash.color).frame(width: 10, height: 2.5)
                }
            }.frame(width: 12)
            Text(row.label).font(.callout).lineLimit(1).frame(width: 150, alignment: .leading)
            Text(p.known ? p.grade.label : dash.label).underline(!p.known && p.availability.state == "notEnabled")
                .font(.callout.weight(.semibold)).lineLimit(1)
                .foregroundStyle(p.known ? GradeStyle.word(p.grade) : dash.color)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hovered && !note.isEmpty ? 0.07 : 0)))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .help(note)
    }
}

/// A saved engine's Telemetry tab: what Tokenmeter can and cannot see of it, figure by figure. Each server the
/// engine runs gets its coverage and figures; while none answers, the engine kind's table says what it can
/// report at all.
struct TelemetryView: View {
    let engine: EngineConfig
    @ObservedObject var monitor = EngineMonitor.shared

    private var servers: [ServerSnapshot] {
        monitor.servers.filter { server in
            server.port == engine.port && (server.host == engine.server || (OMLX.isLoopback(server.host) && OMLX.isLoopback(engine.server)))
        }.filter(\.isUp)
    }

    var body: some View {
        let servers = self.servers
        VStack(alignment: .leading, spacing: Metrics.section) {
            ForEach(servers) { server in
                let rows = Confidence.telemetry(kind: engine.kind, figures: Confidence.figures(of: server))
                VStack(alignment: .leading, spacing: 12) {
                    Text(server.model).font(.headline).lineLimit(1).truncationMode(.middle)
                    TelemetryMeter(rows: rows, title: "Telemetry coverage", details: false)
                    TelemetryList(rows: rows)
                }.card()
            }
            if servers.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Not Answering Now").font(.headline)
                    Text("Nothing answers at \(engine.address) right now, so no figure is known. Below is what \(engine.kind.displayName) can report once it does, and what it never can.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    TelemetryList(rows: Confidence.telemetry(kind: engine.kind))
                }.card()
            }
            legend.card()
        }
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("The Dots").font(.headline)
            Text("A dot says how a figure is known; a dash says it isn't known, and its colour says why. A dash is never zero. White stands for the engine or the machine, blue for Tokenmeter itself, violet for a judgment.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach([Evidence.measured, .timed, .averaged, .calculated, .declared, .inferred], id: \.self) { grade in
                HStack(spacing: 6) {
                    GradeMark(grade: grade, size: 8)
                    Text(grade.label).font(.caption.weight(.semibold)).foregroundStyle(GradeStyle.word(grade))
                    Text(grade.meaning).font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 16) {
                ForEach([Availability.unavailable, .notEnabled(hint: ""), .notSupported], id: \.state) { state in
                    let dash = GradeStyle.dash(state)
                    HStack(spacing: 6) {
                        Capsule().fill(dash.color).frame(width: 10, height: 2.5)
                        Text(dash.label).font(.caption.weight(.semibold)).foregroundStyle(dash.color)
                    }
                }
            }
        }
    }
}

/// A saved engine's page: its Usage, or its Telemetry.
struct EngineView: View {
    let engine: EngineConfig
    @AppStorage("engineTab") private var tab = "usage"

    var body: some View {
        Group {
            if tab == "telemetry" {
                PageScaffold(title: engine.name, subtitle: "\(engine.kind.displayName) · \(engine.address). What Tokenmeter can and cannot see of this engine.") {
                    TelemetryView(engine: engine)
                }
            } else {
                UsageView(engine: engine)
            }
        }
        .overlay(alignment: .topTrailing) {
            Picker("View", selection: $tab) {
                Text("Usage").tag("usage")
                Text("Telemetry").tag("telemetry")
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .padding(.top, 28).padding(.trailing, Metrics.gutter)
        }
    }
}
