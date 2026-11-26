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
    @AppStorage(LabProfiles.shareKey, store: Prefs.defaults) private var quietShare = LabProfiles.defaultShare
    @State private var basis = "synthetic"
    @State private var mode = "full"
    /// The long prompt's size for fixed sizes, in tokens, and the most requests sent at once (0: none).
    @AppStorage("labPrompt") private var promptTokens = LabShape.synthetic.longPrompt
    @AppStorage("labConcurrency") private var concurrency = LabMath.defaultConcurrency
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
            WorkloadSectionView(state: state)
            if state.progress == nil, let choice = state.servers.first(where: { $0.id == server }) ?? state.servers.first {
                if !choice.suggestions.isEmpty { suggestionsCard(choice).card() }
                if runs.contains(where: { $0.machine == nil && $0.server == choice.server }) { profilesCard(choice, state: state).card() }
            }
            runsCard(runs, chosen: chosen).card()
            if state.progress == nil { FriendCardView().card() }
            if chosen.count == 2, let a = runs.first(where: { $0.id == chosen[0] }), let b = runs.first(where: { $0.id == chosen[1] }) {
                compareCard(LabMath.compare(a, b), b: b).card()
            } else if chosen.count == 1, let run = runs.first(where: { $0.id == chosen[0] }) {
                figuresCard(run, recipe: state.recipes[run.id]).card()
            }
        }
        .onAppear { take(lab.asked, state: state) }
        .onChange(of: lab.asked) { _, finding in take(finding, state: state) }
    }

    /// A Doctor finding sent here: the server whose model it is about, and the setting to state, when it can be stated.
    private func take(_ finding: DoctorFinding?, state: LabState) {
        guard let finding, let setting = finding.lab else { return }
        if let subject = finding.subject, let match = state.servers.first(where: { $0.title.hasPrefix(subject) }) { server = match.id }
        let choice = state.servers.first { $0.id == server } ?? state.servers.first
        let read = Set((choice?.preview.settings ?? []).filter { $0.source == "read" }.map(\.key))
        stated = LabSettings.stated.contains { $0.key == setting } && !read.contains(setting) ? setting : ""
        statedValue = ""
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
            Text("Batch Test").font(.sized(.headline)).gizmoFigure("lab.run")
            if let finding = lab.asked, let setting = finding.lab, state.progress == nil {
                HStack(alignment: .top, spacing: 8) {
                    Circle().fill(Tone.amber).frame(width: 8, height: 8).padding(.top, 5)
                    Text("From the Doctor: \(finding.title). Run the test once as the server is now, then change "
                         + (setting == "other" ? "one thing" : LabSettings.title(setting)) + " on the server and run it again"
                         + (stated.isEmpty ? "." : ", naming its new value below."))
                        .font(.sized(.callout)).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Dismiss") { lab.asked = nil }.buttonStyle(.borderless).font(.sized(.caption))
                }
            }
            if let progress = state.progress {
                Text("Testing \(progress.model) on \(progress.engine): \(progress.step)").font(.sized(.callout))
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
                            ForEach(state.servers, id: \.id) { Text($0.label).tag($0.id) }
                        }
                        .labelsHidden()
                        .gizmoFigure("lab.server")
                    }
                    GridRow {
                        Text("Request sizes").foregroundStyle(.secondary)
                        HStack {
                            Picker("Sizes", selection: $basis) {
                                Text("Fixed").tag("synthetic")
                                Text("Like Your Traffic").tag("traffic")
                            }
                            .pickerStyle(.segmented).labelsHidden().frame(width: 260)
                            Text(basis == "synthetic" ? "200 and \(Self.tokens(sentPrompt(choice))) prompt tokens, 64 and 512 written"
                                 : choice.traffic >= state.minimumTraffic ? "Sized like \(choice.traffic) recent requests; no prompt text is kept"
                                 : "Needs at least \(state.minimumTraffic) logged requests for this model")
                                .font(.sized(.caption)).foregroundStyle(.secondary)
                        }
                    }
                    // The long prompt's size: only for fixed sizes; sizes like your traffic take theirs from your requests.
                    GridRow {
                        Text("Long prompt").foregroundStyle(basis == "synthetic" ? .secondary : .tertiary)
                        HStack(spacing: 6) {
                            TextField("Tokens", value: $promptTokens, format: .number)
                                .multilineTextAlignment(.trailing).frame(width: 90)
                                .help("Tokens in the long prompt the Long Prompt tests send. 8,000 is the usual size.")
                            Text("tokens").font(.sized(.caption)).foregroundStyle(.secondary)
                            ForEach(state.promptChoices, id: \.self) { size in
                                Button(Self.tokens(size)) { promptTokens = size }
                                    .buttonStyle(.bordered).controlSize(.small)
                                    .tint(promptTokens == size ? Color.accentColor : nil)
                                    .help(choice.context.map { size > $0 ? "Larger than this server's context; it will be cut to fit." : "" } ?? "")
                            }
                            let sent = sentPrompt(choice)
                            Text(basis != "synthetic" ? "Taken from your traffic"
                                 : sent < promptTokens ? "Cut to \(Self.tokens(sent)) to fit this server's \(Self.tokens(choice.context ?? 0)) context"
                                 : choice.context.map { "This server's context: \(Self.tokens($0))" } ?? "")
                                .font(.sized(.caption)).foregroundStyle(basis == "synthetic" && sent < promptTokens ? Tone.amber : .secondary)
                        }
                        .disabled(basis != "synthetic")
                        .opacity(basis == "synthetic" ? 1 : 0.45)
                    }
                    GridRow {
                        Text("At once").foregroundStyle(.secondary)
                        HStack {
                            Picker("At once", selection: $concurrency) {
                                Text("Off").tag(0)
                                ForEach(state.concurrencyChoices, id: \.self) { Text("\($0)").tag($0) }
                            }
                            .pickerStyle(.segmented).labelsHidden().frame(width: 300)
                            let levels = LabMath.levels(mode: mode, concurrency: concurrency)
                            Text(levels.isEmpty ? "No requests sent together"
                                 : levels.count == 1 ? "\(levels[0]) requests sent together"
                                 : levels.map(String.init).joined(separator: ", ") + " requests sent together, to see where more stops paying")
                                .font(.sized(.caption)).foregroundStyle(.secondary)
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
                            let count = LabMath.singleTests.count + LabMath.levels(mode: mode, concurrency: concurrency).count
                            Text("\(count) tests, " + (mode == "full" ? "five repeats each after a warm-up. A few minutes of full load."
                                                       : "three repeats each after a warm-up."))
                                .font(.sized(.caption)).foregroundStyle(.secondary)
                        }
                    }
                    GridRow {
                        Text("Settings").foregroundStyle(.secondary)
                        Text(preview(choice).settings.map(Self.setting).joined(separator: "  ·  ")).font(.sized(.callout))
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
                    .font(.sized(.callout)).foregroundStyle(check.verdict == "one" ? Tone.green : check.verdict == "first" ? Tone.blue : Tone.amber)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(choice.checks, id: \.self) { warning($0) }
                HStack {
                    Button("Run Test") {
                        problem = lab.start(server: choice.id, basis: basis, mode: mode, note: note, setting: stated, value: statedValue,
                                            prompt: basis == "synthetic" ? promptTokens : nil, concurrency: concurrency) ?? ""
                        if problem.isEmpty { note = ""; stated = ""; statedValue = "" }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(basis == "traffic" && choice.traffic < state.minimumTraffic)
                    Button(LabRecipe.standardTitle) {
                        // The full test at its fixed sizes, the same on anyone's machine (`LabRecipe`).
                        basis = "synthetic"; mode = LabRecipe.mode; promptTokens = LabShape.synthetic.longPrompt
                        concurrency = LabRecipe.concurrency; stated = ""; statedValue = ""
                        problem = lab.start(server: choice.id, basis: basis, mode: mode, note: note, setting: nil, value: nil,
                                            prompt: promptTokens, concurrency: concurrency) ?? ""
                        if problem.isEmpty { note = "" }
                    }
                    .help("The full test at its fixed sizes, the same on anyone's machine, so its card can be set beside theirs")
                    let shown = problem.isEmpty ? state.problem ?? "" : problem
                    if !shown.isEmpty { Text(shown).font(.sized(.callout)).foregroundStyle(Tone.red) }
                }
            } else {
                Text(Self.nothingUp(MachineScope(machine)))
                    .font(.sized(.callout)).foregroundStyle(.secondary)
            }
            Text("Temperature 0 and fixed answer lengths. The lab's requests are kept out of Usage, Gizmo and the Performance history. It measures speed and energy only, not how good the answers are.")
                .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Why there is no server to pick, for the machines the page shows.
    @MainActor static func nothingUp(_ scope: MachineScope) -> String {
        let where_: String
        switch scope {
        case .here: where_ = "this Mac"
        case .all: where_ = FleetStore.shared.peers.isEmpty ? "this Mac" : "this Mac or the connected machines"
        case .machine(let address):
            where_ = FleetStore.shared.peers.first { $0.address == address }?.report?.host ?? address
        }
        return "No server with a model loaded is up on \(where_). Start one, or add one under Engines."
    }

    /// The long prompt a run would send with the fixed sizes: the size picked, cut to fit the server's context.
    private func sentPrompt(_ choice: LabState.Choice) -> Int {
        LabShape.synthetic(context: choice.context, prompt: promptTokens).longPrompt
    }

    /// "4k", "512k" for the quick sizes; other sizes in full.
    static func tokens(_ count: Int) -> String {
        count >= 1024 && count % 1024 == 0 ? "\(count / 1024)k" : count.formatted()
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
            Text("Try Next").font(.sized(.headline))
            Text("From the last run on \(choice.title). Change one of these, then run the test again.").font(.sized(.callout)).foregroundStyle(.secondary)
            ForEach(choice.suggestions, id: \.setting) { suggestion in
                VStack(alignment: .leading, spacing: 2) {
                    Text(suggestion.title).bold()
                    Text(suggestion.why).font(.sized(.callout)).fixedSize(horizontal: false, vertical: true)
                    if let term = suggestion.term {
                        Text("In \(choice.title.components(separatedBy: " · ").last ?? ""): \(term)").font(.sized(.callout).monospaced()).foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The best of the server's runs for three goals, and what to set to return to each.
    private func profilesCard(_ choice: LabState.Choice, state: LabState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Profiles").font(.sized(.headline)).gizmoFigure("lab.profiles")
                Spacer()
                Text("Quietest keeps").font(.sized(.caption)).foregroundStyle(.secondary)
                Picker("Quietest keeps", selection: $quietShare) {
                    ForEach([0.5, 0.6, 0.7, 0.8, 0.9, 1.0], id: \.self) { Text("\(Int(($0 * 100).rounded()))%").tag($0) }
                }
                .labelsHidden().fixedSize()
                .help("How much of the fastest writing speed the quietest profile must keep.")
                Text("of the fastest").font(.sized(.caption)).foregroundStyle(.secondary)
            }
            Text(choice.profiles.isEmpty
                 ? "Once \(choice.title) has \(state.minimumRuns) runs, the lab picks the one with the fastest response, the best throughput and the quietest acceptable speed, with what to set to return to it."
                 : "The best of the runs on \(choice.title) for each goal. Clean runs are preferred.")
                .font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(choice.profiles, id: \.key) { profile in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(profile.title).bold()
                        let note = state.runs.first { $0.id == profile.run }?.note
                        Text("Run of \(SessionsView.when(profile.started))" + (note.map { " · \($0)" } ?? "")).font(.sized(.caption)).foregroundStyle(.secondary)
                        if profile.noisy { Label("noisy", systemImage: "exclamationmark.triangle").font(.sized(.caption)).foregroundStyle(Tone.amber) }
                        Button("Show Run") { picked = [profile.run] }.buttonStyle(.link).font(.sized(.caption))
                    }
                    Text(profile.why).font(.sized(.callout)).fixedSize(horizontal: false, vertical: true)
                    if let recipe = profile.recipe {
                        Text(recipe.isEmpty ? "The server is set this way now."
                             : recipe.map { "Set \($0.title) to \($0.after ?? "")" + ($0.before.map { " (now \($0))" } ?? "") }.joined(separator: "\n"))
                            .font(.sized(.callout).monospaced()).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").font(.sized(.callout)).foregroundStyle(Tone.amber)
    }

    // MARK: Runs

    private func runsCard(_ runs: [LabRun], chosen: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Runs").font(.sized(.headline))
                Spacer()
                if runs.count > 1 { Text("Pick two to compare; A is the earlier.").font(.sized(.caption)).foregroundStyle(.secondary) }
                MachinePicker(selection: $machine)
            }
            if runs.isEmpty {
                Text("No runs yet. Run the test once before you change anything, so later runs have something to compare with.")
                    .font(.sized(.callout)).foregroundStyle(.secondary)
            }
            ForEach(runs) { run in
                let slot = chosen.firstIndex(of: run.id)
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(slot == 0 ? Tone.blue : slot == 1 ? Tone.pink : .clear)
                        Circle().strokeBorder(.secondary.opacity(slot == nil ? 0.5 : 0))
                        Text(slot == 0 ? "A" : slot == 1 ? "B" : "").font(.sized(.caption).bold()).foregroundStyle(Tone.onTone)
                    }
                    .frame(width: 20, height: 20)
                    Text(SessionsView.when(run.started)).frame(width: 110, alignment: .leading)
                    Text(run.model + " · " + run.engine + (run.machine.map { " · \($0)" } ?? "")).lineLimit(1).frame(width: 220, alignment: .leading)
                    HStack(spacing: 4) {
                        if !run.noisy.isEmpty { Image(systemName: "exclamationmark.triangle").foregroundStyle(Tone.amber) }
                        let what = run.note ?? (run.changes ?? []).map(\.sentence).joined(separator: "; ")
                        Text(what.isEmpty ? "—" : what).foregroundStyle(what.isEmpty ? .secondary : .primary).lineLimit(1)
                    }
                    .help(run.noisy.joined(separator: "\n"))
                    Spacer()
                    Text(Self.headline(run) + (run.mode == "quick" ? " (quick)" : "")).monospacedDigit()
                    if run.machine == nil, LabRecipe.of(run) != nil { ShareButton(kind: "standard", params: ["run": run.id]) }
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
            Text("A Against B").font(.sized(.headline))
            Text(comparison.headline)
            if let note = b.note { Text("B's note: " + note).font(.sized(.callout)).foregroundStyle(.secondary) }
            if !comparison.changes.isEmpty {
                Text("Settings from A to B: " + comparison.changes.map(\.sentence).joined(separator: "; ")).font(.sized(.callout))
            }
            ForEach(comparison.warnings, id: \.self) { warning($0) }
            ForEach(Self.groups(comparison.rows), id: \.self) { group in
                let rows = comparison.rows.filter { $0.testTitle == group }
                if !rows.isEmpty {
                    Text(group).font(.sized(.subheadline).bold()).padding(.top, 4)
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 3) {
                        ForEach(rows, id: \.key) { row in
                            GridRow {
                                Text(row.title).frame(width: 210, alignment: .leading)
                                Text(Self.value(row.a, row.unit)).monospacedDigit().gridColumnAlignment(.trailing)
                                    .help(row.aLow.map { "A's repeats: \(Self.value($0, row.unit)) – \(Self.value(row.aHigh, row.unit))" } ?? "")
                                Text(Self.value(row.b, row.unit)).monospacedDigit().gridColumnAlignment(.trailing)
                                    .help(row.bLow.map { "B's repeats: \(Self.value($0, row.unit)) – \(Self.value(row.bHigh, row.unit))" } ?? "")
                                Text(Self.verdict(row)).foregroundStyle(row.verdict == "better" ? Tone.green : row.verdict == "worse" ? Tone.red : .secondary)
                                Text(row.grade).font(.sized(.caption)).foregroundStyle(.secondary)
                            }
                            .font(.sized(.callout))
                        }
                    }
                }
            }
            Text("Medians of the repeats. A gap no wider than the two runs' own spread (hover a figure for it), or under 3%, is no real difference. Energy is what the machine's power meter covers (the chip on a Mac; CPU packages and GPU cards on Linux) above its idle before the run.")
                .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The tests the rows belong to, in their order (the at-once ones by how many were sent).
    private static func groups(_ rows: [LabComparison.Row]) -> [String] {
        var groups: [String] = []
        for row in rows where !groups.contains(row.testTitle) { groups.append(row.testTitle) }
        return groups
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
            Text("Run Figures").font(.sized(.headline))
            Text("\(run.model) on \(run.engine), \(run.repeats) repeats per test. " + (run.shape.note ?? "")
                 + (run.idleWatts.map { " Idle draw \(Int($0.rounded())) W." } ?? ""))
                .font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let settings = run.settings, !settings.isEmpty {
                Text("Settings: " + settings.map(Self.setting).joined(separator: "  ·  ")).font(.sized(.callout)).fixedSize(horizontal: false, vertical: true)
            }
            if let recipe {
                Text("To Get Back Here").font(.sized(.subheadline).bold()).padding(.top, 4)
                if recipe.isEmpty { Text("The server is set as it was for this run.").font(.sized(.callout)).foregroundStyle(.secondary) }
                ForEach(recipe, id: \.key) { change in
                    Text("Set \(change.title) to \(change.after ?? "")" + (change.before.map { " (now \($0))" } ?? " (now unknown)")
                         + (change.source == "stated" ? "  · as you said" : ""))
                        .font(.sized(.callout).monospaced())
                }
            }
            ForEach(run.results, id: \.slot) { result in
                Text(result.title).font(.sized(.subheadline).bold()).padding(.top, 4)
                if let problem = result.problem { Text(problem).font(.sized(.callout)).foregroundStyle(Tone.red) }
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 3) {
                    ForEach(result.figures, id: \.key) { figure in
                        GridRow {
                            Text(figure.title).frame(width: 210, alignment: .leading)
                            Text(Self.value(figure.median, figure.unit)).monospacedDigit().gridColumnAlignment(.trailing)
                            Text(Self.value(figure.low, figure.unit) + " – " + Self.value(figure.high, figure.unit)).foregroundStyle(.secondary)
                            Text(figure.grade).font(.sized(.caption)).foregroundStyle(.secondary)
                        }
                        .font(.sized(.callout))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
