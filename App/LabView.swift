import SwiftUI

/// The Tuning Lab page: run the batch test against a server (see `TuningLab`), and put two runs side by side.
/// Tokenmeter never changes the server: you change one thing, run it again and compare. The same as the KDE app's
/// Tuning Lab page.
struct LabView: View {
    @ObservedObject private var lab = TuningLab.shared
    @ObservedObject private var monitor = EngineMonitor.shared
    @ObservedObject private var fleet = FleetStore.shared
    @AppStorage("historyMachine") private var machine = "all"
    @AppStorage("labServer") private var server = ""
    @State private var basis = "synthetic"
    @State private var mode = "full"
    @State private var note = ""
    /// A setting Tokenmeter can't read that you changed, and its new value.
    @State private var stated = ""
    @State private var statedValue = ""
    @State private var problem = ""
    /// Up to two runs; A is the earlier.
    @State private var picked: [String] = []

    var body: some View {
        let state = LabSource.state(MachineScope(machine))
        let runs = state.runs
        let chosen = Self.picked(picked, runs: runs)
        PageScaffold(title: "Tuning Lab",
                     subtitle: "The same batch of requests every time, so you can change one thing on your server, run it again and see what it did. Tokenmeter never changes the server itself.") {
            testCard(state).card()
            if state.progress == nil, let choice = state.servers.first(where: { $0.id == server }) ?? state.servers.first,
               !choice.suggestions.isEmpty {
                suggestionsCard(choice).card()
            }
            runsCard(runs, chosen: chosen).card()
            if chosen.count == 2, let a = runs.first(where: { $0.id == chosen[0] }), let b = runs.first(where: { $0.id == chosen[1] }) {
                compareCard(LabMath.compare(a, b), b: b).card()
            } else if chosen.count == 1, let run = runs.first(where: { $0.id == chosen[0] }) {
                figuresCard(run, recipe: state.recipes[run.id]).card()
            }
        }
    }

    /// The runs picked, or the latest two when none are, earliest first.
    private static func picked(_ picked: [String], runs: [LabRun]) -> [String] {
        let kept = picked.filter { id in runs.contains { $0.id == id } }
        let ids = kept.isEmpty ? Array(runs.prefix(2).map(\.id)) : kept
        return ids.sorted { a, b in
            (runs.first { $0.id == a }?.started ?? .distantPast) < (runs.first { $0.id == b }?.started ?? .distantPast)
        }
    }

    // MARK: The test

    private func testCard(_ state: LabState) -> some View {
        let choice = state.servers.first { $0.id == server } ?? state.servers.first
        return VStack(alignment: .leading, spacing: 10) {
            Text("Batch Test").font(.headline)
            if let progress = state.progress {
                Text("Testing \(progress.model) on \(progress.engine): \(progress.step)").font(.callout)
                HStack {
                    ProgressView(value: Double(progress.done), total: Double(max(1, progress.total)))
                    Button("Stop") { lab.cancel() }
                }
                ForEach(progress.checks, id: \.self) { warning($0) }
            } else if let choice {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                    GridRow {
                        Text("Server").foregroundStyle(.secondary)
                        Picker("Server", selection: Binding(get: { choice.id }, set: { server = $0 })) {
                            ForEach(state.servers, id: \.id) { Text($0.title).tag($0.id) }
                        }
                        .labelsHidden()
                    }
                    GridRow {
                        Text("Request sizes").foregroundStyle(.secondary)
                        HStack {
                            Picker("Sizes", selection: $basis) {
                                Text("Fixed").tag("synthetic")
                                Text("Like Your Traffic").tag("traffic")
                            }
                            .pickerStyle(.segmented).labelsHidden().frame(width: 260)
                            Text(basis == "synthetic" ? "200 and 8,000 prompt tokens, 64 and 512 written"
                                 : choice.traffic >= state.minimumTraffic ? "Sized like \(choice.traffic) recent requests; no prompt text is kept"
                                 : "Needs at least \(state.minimumTraffic) logged requests for this model")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    GridRow {
                        Text("Length").foregroundStyle(.secondary)
                        HStack {
                            Picker("Length", selection: $mode) {
                                Text("Full").tag("full")
                                Text("Quick").tag("quick")
                            }
                            .pickerStyle(.segmented).labelsHidden().frame(width: 160)
                            Text(mode == "full" ? "Six tests, five repeats each after a warm-up. A few minutes of full load."
                                 : "Five tests, three repeats each, without Four at Once.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    GridRow {
                        Text("Settings").foregroundStyle(.secondary)
                        Text(preview(choice).settings.map(Self.setting).joined(separator: "  ·  ")).font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    GridRow {
                        Text("You changed").foregroundStyle(.secondary)
                        HStack {
                            let read = Set(choice.preview.settings.filter { $0.source == "read" }.map(\.key))
                            Picker("You changed", selection: $stated) {
                                Text("Nothing else").tag("")
                                ForEach(LabSettings.stated.map { $0.key }.filter { !read.contains($0) }, id: \.self) { key in
                                    Text(LabSettings.title(key)).tag(key)
                                }
                            }
                            .labelsHidden().frame(width: 180)
                            .help("A setting Tokenmeter can't read from this server. It's kept with this run and the ones after, until you name it again.")
                            TextField(stated.isEmpty ? "Settings Tokenmeter reads are noticed by themselves" : "Its new value, such as \"on\" or \"q8_0\"",
                                      text: $statedValue)
                                .disabled(stated.isEmpty)
                        }
                    }
                    GridRow {
                        Text("Note").foregroundStyle(.secondary)
                        TextField("Anything to remember about this run (optional)", text: $note)
                    }
                }
                let check = preview(choice)
                Text((check.verdict == "one" ? "✓ " : check.verdict == "first" ? "" : "⚠ ") + check.message)
                    .font(.callout).foregroundStyle(check.verdict == "one" ? .green : check.verdict == "first" ? .blue : .orange)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(choice.checks, id: \.self) { warning($0) }
                HStack {
                    Button("Run Test") {
                        problem = lab.start(server: choice.id, basis: basis, mode: mode, note: note, setting: stated, value: statedValue) ?? ""
                        if problem.isEmpty { note = ""; stated = ""; statedValue = "" }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(basis == "traffic" && choice.traffic < state.minimumTraffic)
                    let shown = problem.isEmpty ? state.problem ?? "" : problem
                    if !shown.isEmpty { Text(shown).font(.callout).foregroundStyle(.red) }
                }
            } else {
                Text("No server with a model loaded is up on this Mac. Start one, or add one under Engines.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Text("Temperature 0 and fixed answer lengths. The lab's requests are kept out of Usage, Gizmo and the Performance history. It measures speed and energy only, not how good the answers are.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What a run started now would record, with the setting you name.
    private func preview(_ choice: LabState.Choice) -> LabPreview {
        guard !stated.isEmpty, !statedValue.trimmingCharacters(in: .whitespaces).isEmpty,
              let server = lab.choices.first(where: { $0.placeKey == choice.id }) else { return choice.preview }
        return lab.preview(server, setting: stated, value: statedValue)
    }

    static func setting(_ setting: LabSetting) -> String {
        "\(setting.title) \(setting.value)" + (setting.source == "stated" ? " (you said)" : "")
    }

    private func suggestionsCard(_ choice: LabState.Choice) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Try Next").font(.headline)
            Text("From the last run on \(choice.title). Change one of these, then run the test again.").font(.callout).foregroundStyle(.secondary)
            ForEach(choice.suggestions, id: \.setting) { suggestion in
                VStack(alignment: .leading, spacing: 2) {
                    Text(suggestion.title).bold()
                    Text(suggestion.why).font(.callout).fixedSize(horizontal: false, vertical: true)
                    if let term = suggestion.term {
                        Text("In \(choice.title.components(separatedBy: " · ").last ?? ""): \(term)").font(.callout.monospaced()).foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
    }

    // MARK: Runs

    private func runsCard(_ runs: [LabRun], chosen: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Runs").font(.headline)
                Spacer()
                if runs.count > 1 { Text("Pick two to compare; A is the earlier.").font(.caption).foregroundStyle(.secondary) }
                MachinePicker(selection: $machine)
            }
            if runs.isEmpty {
                Text("No runs yet. Run the test once before you change anything, so later runs have something to compare with.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(runs) { run in
                let slot = chosen.firstIndex(of: run.id)
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(slot == 0 ? Color.blue : slot == 1 ? Color.purple : .clear)
                        Circle().strokeBorder(.secondary.opacity(slot == nil ? 0.5 : 0))
                        Text(slot == 0 ? "A" : slot == 1 ? "B" : "").font(.caption.bold()).foregroundStyle(.white)
                    }
                    .frame(width: 20, height: 20)
                    Text(SessionsView.when(run.started)).frame(width: 110, alignment: .leading)
                    Text(run.model + " · " + run.engine + (run.machine.map { " · \($0)" } ?? "")).lineLimit(1).frame(width: 220, alignment: .leading)
                    HStack(spacing: 4) {
                        if !run.noisy.isEmpty { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                        let what = run.note ?? (run.changes ?? []).map(\.sentence).joined(separator: "; ")
                        Text(what.isEmpty ? "—" : what).foregroundStyle(what.isEmpty ? .secondary : .primary).lineLimit(1)
                    }
                    .help(run.noisy.joined(separator: "\n"))
                    Spacer()
                    Text(Self.headline(run) + (run.mode == "quick" ? " (quick)" : "")).monospacedDigit()
                    if run.machine == nil {
                        Button { lab.remove(run.id) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Delete this run")
                    }
                }
                .padding(.vertical, 4).padding(.horizontal, 6)
                .background(slot != nil ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
                .onTapGesture { toggle(run.id, chosen: chosen, runs: runs) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toggle(_ id: String, chosen: [String], runs: [LabRun]) {
        var list = chosen
        if let at = list.firstIndex(of: id) { list.remove(at: at) } else {
            list.append(id)
            if list.count > 2 { list.removeFirst() }
        }
        picked = Self.picked(list, runs: runs)
    }

    private static func headline(_ run: LabRun) -> String {
        let first = run.results.first { $0.test == .short }?.figures.first { $0.key == "firstToken" }
        let speed = run.results.first { $0.test == .reply }?.figures.first { $0.key == "writeSpeed" }
        return [first.map { value($0.median, "s") + " first token" }, speed.map { value($0.median, "tok/s") }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    static func value(_ number: Double?, _ unit: String) -> String {
        guard let number, number.isFinite else { return "—" }
        switch unit {
        case "s": return number < 1 ? "\(Int((number * 1000).rounded())) ms" : String(format: number < 10 ? "%.2f s" : "%.1f s", number)
        case "tok/s": return number < 100 ? String(format: "%.1f tok/s", number) : "\(Int(number.rounded())) tok/s"
        case "%": return "\(Int(number.rounded()))%"
        case "J": return number < 1 ? String(format: "%.3f J", number) : number < 10 ? String(format: "%.1f J", number) : "\(Int(number.rounded())) J"
        case "W": return "\(Int(number.rounded())) W"
        default: return String(format: "%.1f %@", number, unit)
        }
    }

    // MARK: Compared

    private func compareCard(_ comparison: LabComparison, b: LabRun) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("A Against B").font(.headline)
            Text(comparison.headline)
            if let note = b.note { Text("B's note: " + note).font(.callout).foregroundStyle(.secondary) }
            if !comparison.changes.isEmpty {
                Text("Settings from A to B: " + comparison.changes.map(\.sentence).joined(separator: "; ")).font(.callout)
            }
            ForEach(comparison.warnings, id: \.self) { warning($0) }
            ForEach(LabTest.allCases, id: \.self) { test in
                let rows = comparison.rows.filter { $0.test == test }
                if !rows.isEmpty {
                    Text(test.title).font(.subheadline.bold()).padding(.top, 4)
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 3) {
                        ForEach(rows, id: \.key) { row in
                            GridRow {
                                Text(row.title).frame(width: 210, alignment: .leading)
                                Text(Self.value(row.a, row.unit)).monospacedDigit().gridColumnAlignment(.trailing)
                                    .help(row.aLow.map { "A's repeats: \(Self.value($0, row.unit)) – \(Self.value(row.aHigh, row.unit))" } ?? "")
                                Text(Self.value(row.b, row.unit)).monospacedDigit().gridColumnAlignment(.trailing)
                                    .help(row.bLow.map { "B's repeats: \(Self.value($0, row.unit)) – \(Self.value(row.bHigh, row.unit))" } ?? "")
                                Text(Self.verdict(row)).foregroundStyle(row.verdict == "better" ? .green : row.verdict == "worse" ? .red : .secondary)
                                Text(row.grade).font(.caption).foregroundStyle(.secondary)
                            }
                            .font(.callout)
                        }
                    }
                }
            }
            Text("Medians of the repeats. A gap no wider than the two runs' own spread (hover a figure for it), or under 3%, is no real difference. Energy is the whole machine's draw above its idle before the run.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func verdict(_ row: LabComparison.Row) -> String {
        switch row.verdict {
        case "same": return "No real difference"
        case "better", "worse":
            let change = row.change.map { abs($0 * 100) }
            let amount = change.map { $0 < 10 ? String(format: " by %.1f%%", $0) : " by \(Int($0.rounded()))%" } ?? ""
            return (row.verdict == "better" ? "Better" : "Worse") + amount
        default: return "—"
        }
    }

    // MARK: One run

    private func figuresCard(_ run: LabRun, recipe: [LabChange]?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Run Figures").font(.headline)
            Text("\(run.model) on \(run.engine), \(run.repeats) repeats per test. " + (run.shape.note ?? "")
                 + (run.idleWatts.map { " Idle draw \(Int($0.rounded())) W." } ?? ""))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let settings = run.settings, !settings.isEmpty {
                Text("Settings: " + settings.map(Self.setting).joined(separator: "  ·  ")).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if let recipe {
                Text("To Get Back Here").font(.subheadline.bold()).padding(.top, 4)
                if recipe.isEmpty { Text("The server is set as it was for this run.").font(.callout).foregroundStyle(.secondary) }
                ForEach(recipe, id: \.key) { change in
                    Text("Set \(change.title) to \(change.after ?? "")" + (change.before.map { " (now \($0))" } ?? " (now unknown)")
                         + (change.source == "stated" ? "  · as you said" : ""))
                        .font(.callout.monospaced())
                }
            }
            ForEach(run.results, id: \.test) { result in
                Text(result.test.title).font(.subheadline.bold()).padding(.top, 4)
                if let problem = result.problem { Text(problem).font(.callout).foregroundStyle(.red) }
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 3) {
                    ForEach(result.figures, id: \.key) { figure in
                        GridRow {
                            Text(figure.title).frame(width: 210, alignment: .leading)
                            Text(Self.value(figure.median, figure.unit)).monospacedDigit().gridColumnAlignment(.trailing)
                            Text(Self.value(figure.low, figure.unit) + " – " + Self.value(figure.high, figure.unit)).foregroundStyle(.secondary)
                            Text(figure.grade).font(.caption).foregroundStyle(.secondary)
                        }
                        .font(.callout)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
