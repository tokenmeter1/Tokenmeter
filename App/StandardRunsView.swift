import SwiftUI

/// Standard runs at the top of the Tuning Lab (App/Bench*.swift): a versioned recipe run the same way on any
/// installation, with prompts fitted to the model's own tokenizer, answers held to their length and repeats until
/// the figures settle. Start When Quiet waits for the machine to settle; Run Anyway starts now and keeps the result
/// as Unofficial. Every run is kept: open one to review it, export its card as a PNG, save its signed result file,
/// add a note, tick two to compare, or delete it. The same as the KDE app's StandardRuns.qml.
struct StandardRunsView: View {
    @ObservedObject private var bench = BenchLab.shared
    @ObservedObject private var lab = TuningLab.shared
    @ObservedObject private var monitor = EngineMonitor.shared
    @AppStorage("benchServer") private var server = ""
    @AppStorage("benchRecipe") private var recipe = BenchRecipe.core.id
    @State private var note = ""
    @State private var problem = ""
    /// The run open for review, with every sample once the service has answered.
    @State private var openID: String?
    @State private var detail: BenchSource.Detail?
    @State private var saved = ""
    /// Up to two runs to compare, the earlier first.
    @State private var picked: [String] = []
    /// The other machines of the mesh and their runs, and where a run starts from: "" for this Tokenmeter, else a
    /// member's id. A member runs it against its own servers, so the times don't include a trip from here.
    @State private var members: [BenchMesh.Remote] = []
    @State private var from = ""

    var body: some View {
        let local = BenchSource.state()
        let member = members.first { $0.id == from && $0.state != nil }
        let all = runs(local)
        VStack(alignment: .leading, spacing: Metrics.section) {
            startCard(member?.state ?? local, member: member).card()
            historyCard(all).card()
            if picked.count == 2, let a = all.first(where: { $0.id == picked[1] }), let b = all.first(where: { $0.id == picked[0] }) {
                compareCard(BenchComparison.make(a, b), runs: all).card()
            }
        }
        // A run just finished: open it.
        .onChange(of: bench.progress == nil) { _, finished in
            if finished, let newest = bench.runs.last { open(newest.id) }
        }
        .task {
            while !Task.isCancelled {
                members = await BenchMesh.others()
                let busy = members.contains { $0.state?.progress != nil }
                try? await Task.sleep(nanoseconds: (busy ? 3 : 20) * 1_000_000_000)
            }
        }
    }

    /// This machine's runs and the other members', newest first.
    private func runs(_ local: BenchState) -> [BenchRun] {
        (local.runs + members.flatMap { $0.state?.runs ?? [] }).sorted { $0.started > $1.started }
    }

    /// The member a run is kept on, when it isn't this machine.
    private func keeper(_ run: BenchRun) -> BenchMesh.Remote? {
        members.first { $0.state?.runs.contains { $0.id == run.id } == true }
    }

    /// Whether a run is stamped: a member's says why not alongside it.
    private func official(_ run: BenchRun) -> Bool {
        keeper(run).map { ($0.state?.unofficial?[run.id] ?? []).isEmpty } ?? run.official
    }

    // MARK: Starting

    private func startCard(_ state: BenchState, member: BenchMesh.Remote?) -> some View {
        let choice = state.servers.first { $0.id == server } ?? state.servers.first
        let info = state.recipes.first { $0.id == recipe } ?? state.recipes.first
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Standard Runs").font(.sized(.headline)).gizmoFigure("lab.standard")
                Spacer()
                if let info { Text("\(info.label) · \(info.minutes)").font(.sized(.caption, design: .monospaced)).foregroundStyle(.secondary) }
            }
            Text("The same recipe on any machine: prompts fitted to the model's own tokenizer, answers held to their length, and repeats until the figures settle. A run on a quiet machine is stamped Standard; anything else is kept as Unofficial.")
                .font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let progress = state.progress {
                Text((member.map { "On \($0.name). " } ?? "") + Self.phase(progress.phase) + ": \(progress.model) on \(progress.engine)" + (progress.step.isEmpty ? "" : " · \(progress.step)"))
                    .font(.sized(.callout))
                HStack {
                    if progress.phase == "waiting" { ProgressView().progressViewStyle(.linear) } else {
                        ProgressView(value: Double(progress.done), total: Double(max(1, progress.total)))
                    }
                    Button("Stop") {
                        if from.isEmpty { bench.cancel() } else { let id = from; Task { problem = await BenchMesh.ask(on: id, start: nil) ?? "" } }
                    }
                }
                if progress.phase == "waiting" {
                    ForEach(progress.checks, id: \.key) { check in
                        Text((check.ok ? "✓ " : "… ") + check.title + (check.detail.map { ": \($0)" } ?? ""))
                            .font(.sized(.callout)).foregroundStyle(check.ok ? Tone.green : Tone.amber)
                    }
                    Text("Stop it and choose Run Anyway to start now; the result is then Unofficial.").font(.sized(.caption)).foregroundStyle(.secondary)
                }
            } else if let choice {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                    GridRow {
                        Text("Recipe").foregroundStyle(.secondary)
                        Picker("Recipe", selection: Binding(get: { info?.id ?? recipe }, set: { recipe = $0 })) {
                            ForEach(state.recipes, id: \.id) { Text($0.label).tag($0.id) }
                        }
                        .labelsHidden()
                        .help(info?.purpose ?? "")
                    }
                    GridRow {
                        Text("Server").foregroundStyle(.secondary)
                        Picker("Server", selection: Binding(get: { choice.id }, set: { server = $0 })) {
                            ForEach(state.servers, id: \.id) { Text($0.title).tag($0.id) }
                        }
                        .labelsHidden()
                    }
                    GridRow {
                        Text("Run from").foregroundStyle(.secondary)
                        HStack {
                            Picker("Run from", selection: $from) {
                                Text("This Tokenmeter").tag("")
                                ForEach(members.filter { $0.state != nil }, id: \.id) { Text($0.name).tag($0.id) }
                            }
                            .labelsHidden().frame(width: 220)
                            .help("Start it from another machine of the mesh, against that machine's servers. It is kept there.")
                            .onChange(of: from) { _, _ in server = "" }
                            if choice.overNetwork { Text("Over the network: times include the trip.").foregroundStyle(Tone.amber) }
                            if from.isEmpty, let machine = choice.machine, let there = members.first(where: { $0.name == machine && $0.state != nil }) {
                                Button("Run From \(there.name)") {
                                    from = there.id
                                    server = there.state?.servers.first { $0.model == choice.model }?.id ?? ""
                                }
                                .help("Started on the engine's own machine, the times don't include the trip from here")
                            }
                        }
                    }
                    GridRow {
                        Text("Answers").foregroundStyle(.secondary)
                        Text(choice.stop == "enforced" ? "Held to their length by the engine"
                             : "Asked for; a request that writes less than 95% of its answer is left out")
                    }
                    GridRow {
                        Text("Note").foregroundStyle(.secondary)
                        TextField("Anything to remember about this run (optional)", text: $note)
                    }
                }
                HStack {
                    Button("Start When Quiet") { start(choice, anyway: false) }
                        .buttonStyle(.borderedProminent)
                        .help("Waits up to 10 minutes for the machine to settle: plugged in, cool, memory free, other programs quiet and the server idle")
                    Button("Run Anyway") { start(choice, anyway: true) }
                        .help("Starts now. The result is kept as Unofficial and never stamped")
                    let shown = problem.isEmpty ? member?.problem ?? state.problem ?? "" : problem
                    if !shown.isEmpty {
                        Text(shown).font(.sized(.callout)).foregroundStyle(problem.isEmpty ? Tone.amber : Tone.red).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .disabled(lab.progress != nil && from.isEmpty)
            } else {
                Text("No server with a model loaded is up on this computer. Start one, or add one under Engines.")
                    .font(.sized(.callout)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func start(_ choice: BenchState.Choice, anyway: Bool) {
        if from.isEmpty {
            problem = bench.start(server: choice.id, recipe: recipe, anyway: anyway, note: note) ?? ""
            if problem.isEmpty { note = "" }
            return
        }
        let id = from, fields: [String: Any] = ["server": choice.id, "recipe": recipe, "anyway": anyway, "note": note]
        note = ""
        Task {
            problem = await BenchMesh.ask(on: id, start: fields) ?? ""
            members = await BenchMesh.others()
        }
    }

    private static func phase(_ phase: String) -> String {
        switch phase {
        case "waiting": return "Waiting for a quiet machine"
        case "fitting": return "Fitting the prompts to the tokenizer"
        case "warming": return "Warming up"
        case "steady": return "Holding steady load"
        default: return "Running"
        }
    }

    // MARK: History

    private func historyCard(_ runs: [BenchRun]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Standard Run History").font(.sized(.headline)).gizmoFigure("lab.standardRuns")
                Spacer()
                if !runs.isEmpty { Text("Open one to review it; tick two to compare.").font(.sized(.caption)).foregroundStyle(.secondary) }
            }
            if runs.isEmpty {
                Text("No standard runs yet. Every run is kept here, stamped or not, so you can come back to it.")
                    .font(.sized(.callout)).foregroundStyle(.secondary)
            }
            ForEach(runs) { run in
                VStack(alignment: .leading, spacing: 0) {
                    row(run)
                    if openID == run.id { review(run).padding(.leading, 40).padding(.vertical, 8) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ run: BenchRun) -> some View {
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(get: { picked.contains(run.id) }, set: { _ in toggle(run.id) }))
                .toggleStyle(.checkbox).labelsHidden().help("Compare with another run")
            stamp(official(run))
            Text(SessionsView.when(run.started)).frame(width: 110, alignment: .leading)
            let onMachine: String = keeper(run).map { " · on \($0.name)" } ?? ""
            let ranFrom: String = run.ranFrom.map { " · from \($0)" } ?? ""
            Text("\(run.model) · \(run.engine)\(onMachine)\(ranFrom)")
                .lineLimit(1).frame(width: 260, alignment: .leading)
            let what = run.stopped != nil ? "Stopped part way" + (run.note.map { " · \($0)" } ?? "") : run.note ?? run.recipe
            Text(what).lineLimit(1).foregroundStyle(run.note == nil && run.stopped == nil ? .secondary : .primary)
            Spacer()
            Text(Self.headline(run)).monospacedDigit()
        }
        .padding(.vertical, 4).padding(.horizontal, 6)
        .background(openID == run.id ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture { open(run.id) }
    }

    private func stamp(_ official: Bool) -> some View {
        Text(official ? "Standard" : "Unofficial")
            .font(.sized(.caption2).bold()).foregroundStyle(Tone.onTone)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(official ? Tone.green : Tone.amber, in: Capsule())
    }

    static func headline(_ run: BenchRun) -> String {
        if run.recipe.hasPrefix("saturation-"), let best = run.headline {
            let count = run.results.first { $0.figures.contains(best) }.map { $0.test == .atOnce ? " at \($0.together) at once" : "" } ?? ""
            return LabView.value(best.median, best.unit) + count
        }
        let write = run.figure("reply", "writeSpeed") ?? run.results.first { $0.test == .reply }?.figures.first { $0.key == "writeSpeed" }
        return [run.figure("short", "firstToken").map { LabView.value($0.median, "s") + " first token" },
                write.map { LabView.value($0.median, "tok/s") }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func open(_ id: String) {
        if openID == id { openID = nil; detail = nil; return }
        openID = id
        detail = nil
        saved = ""
        // Another member's run is reviewed from what it shares; its samples and signature stay there.
        guard !members.contains(where: { $0.state?.runs.contains { $0.id == id } == true }) else { return }
        Task {
            let answer = await BenchLab.detail(id)
            if openID == id { detail = answer }
        }
    }

    private func toggle(_ id: String) {
        var list = picked
        if let at = list.firstIndex(of: id) { list.remove(at: at) } else {
            list.append(id)
            if list.count > 2 { list.removeFirst() }
        }
        let runs = runs(BenchSource.state())
        picked = list.sorted { a, b in
            (runs.first { $0.id == a }?.started ?? .distantPast) < (runs.first { $0.id == b }?.started ?? .distantPast)
        }
    }

    // MARK: One run

    /// Its stamp and why, each figure with its median, middle half and repeats, what was held the same, the
    /// checks before it, its setup, its note, and what can be done with it.
    @ViewBuilder
    private func review(_ shown: BenchRun) -> some View {
        let run = detail?.run ?? shown
        let there = keeper(shown)
        let stamped = official(shown)
        let why = there.map { $0.state?.unofficial?[shown.id] ?? [] } ?? run.unofficialBecause
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("\(stamped ? "Standard" : "Unofficial") · \(run.recipe) · \(String(run.recipeHash.prefix(4)))")
                    .font(.sized(.callout).bold()).foregroundStyle(stamped ? Tone.green : Tone.amber)
                if let detail {
                    Text(detail.signature == "valid" ? "✓ Signed by this installation" : detail.signature == "changed" ? "⚠ Changed since it was signed" : "Not signed")
                        .font(.sized(.caption)).foregroundStyle(.secondary)
                }
                Spacer()
                if let there {
                    Text("Kept on \(there.name): export or delete it there").font(.sized(.caption)).foregroundStyle(.secondary)
                } else {
                    ShareButton(kind: "bench", params: ["run": run.id], title: "Export PNG")
                    Button("Save Result File") { save(run) }.buttonStyle(.borderless)
                    Button("Delete") { bench.remove(run.id); openID = nil }.buttonStyle(.borderless)
                }
            }
            if !saved.isEmpty { Text(saved).font(.sized(.caption)).foregroundStyle(.secondary).textSelection(.enabled) }
            if let saturated = run.saturated { Text(saturated).font(.sized(.callout)).fixedSize(horizontal: false, vertical: true) }
            ForEach(why, id: \.self) { reason in
                Text("⚠ " + reason).font(.sized(.callout)).foregroundStyle(Tone.amber).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(run.results, id: \.slot) { result in
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.title + (result.problem.map { " · \($0)" } ?? "")).font(.sized(.callout).weight(.semibold)).padding(.top, 4)
                    ForEach(result.figures, id: \.key) { figure in
                        figureRow(figure, middle: run.middle[result.slot + "." + figure.key])
                    }
                }
            }
            Text("Held the same").font(.sized(.callout).weight(.semibold)).padding(.top, 6)
            ForEach(run.sizes, id: \.asked) { size in
                // `counted` is nil when the engine reports no prompt tokens (the Lab's guess was sent).
                let counted: String = size.counted.map { "the model counted \($0.formatted())" } ?? "the engine didn't say how many it counted"
                Text("\(size.asked.formatted())-token prompt: \(counted)" + (size.fits ? " ✓" : " ⚠"))
                    .font(.sized(.callout)).foregroundStyle(.secondary)
            }
            let held: String = run.stop == "enforced" ? "held to their length by the engine" : "asked for; short ones left out"
            let leftOut: [String] = run.shortAnswers.sorted { $0.key < $1.key }.map { "\($0.value) left out of \($0.key)" }
            let short: String = leftOut.isEmpty ? "" : " (\(leftOut.joined(separator: ", ")))"
            let trip: String = run.overNetwork ? ". Times include the trip over the network" : ""
            Text("Answers \(held)\(short)\(trip)")
                .font(.sized(.callout)).foregroundStyle(.secondary)
            if !run.gate.isEmpty {
                Text("Before it ran").font(.sized(.callout).weight(.semibold)).padding(.top, 6)
                ForEach(run.gate, id: \.key) { check in
                    Text((check.ok ? "✓ " : "⚠ ") + check.title + (check.detail.map { ": \($0)" } ?? ""))
                        .font(.sized(.callout)).foregroundStyle(check.ok ? Color.secondary : Tone.amber)
                }
            }
            Text("Setup").font(.sized(.callout).weight(.semibold)).padding(.top, 6)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 2) {
                ForEach(run.fingerprint.facts, id: \.key) { fact in
                    GridRow {
                        Text(fact.title).foregroundStyle(.secondary)
                        Text(fact.value + (fact.grade == "stated" ? " (you said)" : "")).textSelection(.enabled)
                    }
                    .font(.sized(.callout))
                }
            }
            Text("Note").font(.sized(.callout).weight(.semibold)).padding(.top, 6)
            if there == nil { NoteField(text: run.note ?? "") { bench.setNote(run.id, $0) } } else { Text(run.note ?? "—").font(.sized(.callout)) }
            Text("Ran \(run.started.formatted(date: .abbreviated, time: .shortened)) with Tokenmeter \(run.tokenmeter). The result file holds no machine name, server, note or addresses, and its times are moved to midnight.")
                .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The median, a bar from lowest to highest with the middle half filled and the median a tick, and the repeats.
    private func figureRow(_ figure: LabFigure, middle: [Double]?) -> some View {
        HStack(spacing: 12) {
            Text(figure.title).foregroundStyle(.secondary).frame(width: 200, alignment: .leading).lineLimit(1)
            Text(LabView.value(figure.median, figure.unit)).monospacedDigit().frame(width: 110, alignment: .trailing)
            GeometryReader { geometry in
                let width = geometry.size.width
                let span = max(1e-9, figure.high - figure.low)
                let at = { (value: Double) -> CGFloat in CGFloat(max(0, min(1, (value - figure.low) / span))) * width }
                ZStack(alignment: .leading) {
                    Rectangle().fill(.secondary.opacity(0.3)).frame(height: 2)
                    if let middle, middle.count == 2 {
                        RoundedRectangle(cornerRadius: 2).fill(Tone.blue.opacity(0.75))
                            .frame(width: max(2, at(middle[1]) - at(middle[0])), height: 8).offset(x: at(middle[0]))
                    }
                    Rectangle().fill(.primary).frame(width: 2, height: 12).offset(x: at(figure.median) - 1)
                }
                .frame(height: 12)
            }
            .frame(width: 160, height: 12)
            .help("Lowest \(LabView.value(figure.low, figure.unit)), highest \(LabView.value(figure.high, figure.unit))"
                  + (middle.flatMap { $0.count == 2 ? "; middle half \(LabView.value($0[0], figure.unit)) – \(LabView.value($0[1], figure.unit))" : nil } ?? ""))
            Text("\(figure.count) repeats").font(.sized(.caption)).foregroundStyle(.secondary)
        }
        .font(.sized(.callout))
    }

    /// The signed file, beside the share cards in Pictures/Tokenmeter.
    private func save(_ run: BenchRun) {
        saved = ""
        Task {
            guard let data = await BenchLab.file(run.id) else { saved = "The file couldn't be made."; return }
            let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
            let folder = pictures.appendingPathComponent("Tokenmeter", isDirectory: true)
            let day = ISO8601DateFormatter.string(from: run.started, timeZone: TimeZone(identifier: "UTC")!, formatOptions: [.withFullDate])
            let base = "tokenmeter-\(run.recipe)-\(day)"
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var url = folder.appendingPathComponent(base + "." + BenchFile.fileExtension)
                var number = 2
                while FileManager.default.fileExists(atPath: url.path) {
                    url = folder.appendingPathComponent("\(base)-\(number).\(BenchFile.fileExtension)")
                    number += 1
                }
                try data.write(to: url)
                saved = "Saved to \(url.path)"
            } catch {
                saved = "It couldn't be saved: \(error.localizedDescription)"
            }
        }
    }

    // MARK: Compared

    private func compareCard(_ comparison: BenchComparison, runs: [BenchRun]) -> some View {
        let a = runs.first { $0.id == comparison.a }, b = runs.first { $0.id == comparison.b }
        return VStack(alignment: .leading, spacing: 8) {
            Text("Compare: " + comparison.match.title).font(.sized(.headline))
            Text([a.map { "A: \(SessionsView.when($0.started)) · \($0.model)" }, b.map { "B: \(SessionsView.when($0.started)) · \($0.model)" }]
                    .compactMap { $0 }.joined(separator: "   "))
                .font(.sized(.callout)).foregroundStyle(.secondary)
            Text(comparison.sentence).font(.sized(.callout)).fixedSize(horizontal: false, vertical: true)
            if !comparison.rows.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                    GridRow {
                        Text("Test"); Text("Figure")
                        Text("A").gridColumnAlignment(.trailing); Text("B").gridColumnAlignment(.trailing); Text("A is").gridColumnAlignment(.trailing)
                    }
                    .font(.sized(.caption)).foregroundStyle(.secondary)
                    ForEach(Array(comparison.rows.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            Text(row.test)
                            Text(row.title)
                            Text(LabView.value(row.a, row.unit)).monospacedDigit()
                            Text(LabView.value(row.b, row.unit)).monospacedDigit()
                            Text(row.words).foregroundStyle(row.side == "better" ? Tone.green : row.side == "worse" ? Tone.red : Color.primary)
                        }
                        .font(.sized(.callout))
                    }
                }
            }
            Text("Setup").font(.sized(.callout).weight(.semibold)).padding(.top, 6)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 2) {
                ForEach(comparison.setup, id: \.key) { row in
                    GridRow {
                        Text(row.same).font(.sized(.callout, design: .monospaced)).foregroundStyle(row.same == "=" ? Tone.green : Tone.amber)
                        Text(row.title).foregroundStyle(.secondary)
                        Text(row.mine ?? "—")
                        Text(row.theirs ?? "—")
                    }
                    .font(.sized(.callout))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A note kept when you press Return or leave the field, not on every key.
private struct NoteField: View {
    let text: String
    let save: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Anything to remember about this run", text: $draft)
            .focused($focused)
            .onAppear { draft = text }
            .onChange(of: text) { _, new in if !focused { draft = new } }
            .onChange(of: focused) { _, now in if !now, draft != text { save(draft) } }
            .onSubmit { if draft != text { save(draft) } }
    }
}
