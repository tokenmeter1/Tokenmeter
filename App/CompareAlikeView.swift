import SwiftUI

/// "Compare Alike Tasks" on the Sessions page: tasks that started alike (the agent, the project, the prompt's length,
/// the context and the first tool), compared by the model that answered them, with one sentence on whether the
/// difference in waiting was more turns or slower ones. The same as the KDE app's card and the web dashboard's.
struct CompareAlikeCard: View {
    let scope: MachineScope
    @State private var answer: TaskCompareSource.Answer?
    @State private var pick: TaskCompareSource.Pair?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Compare Alike Tasks").font(.sized(.headline))
            if let answer {
                if answer.pairs.count > 1 { pairButtons(answer) }
                if let comparison = answer.comparison {
                    Text(comparison.sentence).font(.sized(.body)).fixedSize(horizontal: false, vertical: true)
                    figures(comparison)
                    ForEach(comparison.notes, id: \.self) { note in
                        Text(note).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text(Self.none).font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Reading the last week's tasks…").font(.sized(.callout)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear(perform: load)
        .onChange(of: scope) { load() }
    }

    static let none = "No two models have answered five tasks each that started alike in the last week yet. Tasks are alike when the same agent worked in the same project on a prompt and context of about the same size, starting with the same tool."

    private func load() {
        answer = TaskCompareSource.compare(scope, days: 7, by: "model", a: pick?.a, b: pick?.b, key: nil)
    }

    private func pairButtons(_ answer: TaskCompareSource.Answer) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(answer.pairs.enumerated()), id: \.offset) { _, pair in
                Button("\(pair.a) vs \(pair.b)") {
                    pick = pair
                    load()
                }
                .help(pair.alike)
            }
        }
    }

    private func figures(_ comparison: TaskCompare.Comparison) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 3) {
            GridRow {
                Text("")
                Text("\(comparison.a) (\(comparison.aTasks))").font(.sized(.caption)).bold()
                Text("\(comparison.b) (\(comparison.bTasks))").font(.sized(.caption)).bold()
            }
            ForEach(comparison.figures, id: \.key) { figure in
                figureRow(figure)
            }
        }
    }

    private func figureRow(_ figure: TaskCompare.Figure) -> some View {
        let judged = figure.verdict == "better" || figure.verdict == "worse"
        let tone: Color = figure.verdict == "better" ? Tone.green : figure.verdict == "worse" ? Tone.red : .primary
        return GridRow {
            Text(figure.label).font(.sized(.caption)).foregroundStyle(.secondary)
            Text(Self.value(figure.key, figure.a)).font(.sized(.caption))
            Text(Self.value(figure.key, figure.b) + (judged ? "  " + figure.verdict : "")).font(.sized(.caption)).foregroundStyle(tone)
        }
    }

    static func value(_ key: String, _ value: Double?) -> String {
        guard let value else { return "—" }
        switch key {
        case "turns", "retries": return String(format: "%.1f", value)
        case "toolAnswers": return XRay.tokens(Int(value))
        case "energy": return String(format: "%.2f Wh", value)
        default: return DigDeeper.duration(value)
        }
    }
}
