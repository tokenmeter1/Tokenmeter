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
