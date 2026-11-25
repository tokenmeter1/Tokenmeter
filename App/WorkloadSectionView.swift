import SwiftUI

/// The Tuning Lab's workload tests (App/LabWorkload.swift): a stretch picked on the Machine Room's replay sent again
/// to a server with synthetic text. Set up from "Test a Workload Like This" (what would be sent, the lanes to keep
/// and cap, what can't be copied), then each run with how close it came, and two runs side by side. The same as
/// the KDE app's WorkloadSection.qml.
struct WorkloadSectionView: View {
    @ObservedObject private var lab = TuningLab.shared
    @ObservedObject private var app = AppStore.shared
    let state: LabState
    @AppStorage("labWorkloadServer") private var server = ""
    /// Lanes left out, and the most at once for capped lanes, by lane id.
    @State private var skipped: Set<String> = []
    @State private var caps: [String: Int] = [:]
    @State private var note = ""
    @State private var problem = ""
    @State private var picked: [String] = []
    /// What the stretch would send to the server picked, and what could make it unreliable: worked out when the
    /// stretch or the server changes, not on every redraw.
    @State private var plan: WorkloadPlan?
    @State private var checks: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.section) {
            if let range = app.workloadAsked { setUpCard(range).card() }
            if !state.workloads.isEmpty || app.workloadAsked != nil { runsCard.card() }
            let chosen = picked.compactMap { id in state.workloads.first { $0.id == id } }.sorted { $0.started < $1.started }
            if chosen.count == 2 {
                compareCard(WorkloadComparison.make(chosen[0], chosen[1])).card()
            } else if chosen.count == 1 {
                runCard(chosen[0]).card()
            }
        }
        .onAppear { work() }
        .onChange(of: app.workloadAsked) { _, _ in skipped = []; caps = [:]; problem = ""; work() }
        .onChange(of: server) { _, _ in work() }
        // A slots question just answered: its two runs side by side.
        .onChange(of: state.workloads.first?.id) { _, _ in
            let runs = state.workloads
            if runs.count > 1, let pair = runs[0].pair, runs[1].pair == pair { picked = [runs[1].id, runs[0].id] }
        }
    }

    private func work() {
        guard let range = app.workloadAsked, let choice = state.servers.first(where: { $0.id == server }) ?? state.servers.first,
              let made = lab.workloadPlan(server: choice.id, from: range.lowerBound, to: range.upperBound) else {
            plan = nil
            checks = []
            return
        }
        plan = made.plan.summary
        checks = lab.checks(made.server)
    }

    // MARK: Setting up

    private func setUpCard(_ range: ClosedRange<Date>) -> some View {
        let choice = state.servers.first { $0.id == server } ?? state.servers.first
        let lanes = plan?.lanes ?? []
        let kept = lanes.filter { !skipped.contains($0.id) }.map(\.requests).reduce(0, +)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Test a Workload Like This").font(.sized(.headline))
                Spacer()
                Button("Cancel") { app.workloadAsked = nil }.buttonStyle(.borderless)
            }
            Text("The stretch from \(Stretch.clock(range.lowerBound)) to \(Stretch.clock(range.upperBound)), sent again with synthetic text: when each request came, how big it was and how much was cached, and how many ran at once. Chats go turn by turn, after each reply and the pause that followed it; batches go on their clock. No text of yours and no tool is sent.")
                .font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if plan == nil, !state.servers.isEmpty {
                Text("Working out what would be sent…").font(.sized(.callout)).foregroundStyle(.secondary)
            }
            if state.servers.isEmpty {
                Text("No server with a model loaded is up to send it to.").font(.sized(.callout)).foregroundStyle(.secondary)
            } else {
                Picker("Send to", selection: Binding(get: { choice?.id ?? "" }, set: { server = $0 })) {
                    ForEach(state.servers, id: \.id) { Text($0.label).tag($0.id) }
                }
                .frame(maxWidth: 520)
            }
            ForEach(lanes, id: \.id) { lane in laneRow(lane) }
            if let plan {
                ForEach(plan.notes, id: \.self) { Text($0).font(.sized(.callout)).fixedSize(horizontal: false, vertical: true) }
                ForEach(checks, id: \.self) { check in
                    Label(check, systemImage: "exclamationmark.triangle").font(.sized(.callout)).foregroundStyle(Tone.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
                cannotList(plan.cannot, title: "What It Can't Reproduce")
                HStack(spacing: 10) {
                    TextField("Note (what you changed, optional)", text: $note).textFieldStyle(.roundedBorder)
                    if canAskSlots(lanes) {
                        Button("Would Fewer Slots Protect the Chats?") { start(range, choice: choice, lanes: lanes, slots: true) }
                            .disabled(state.progress != nil)
                            .help("Runs the stretch twice: as the server is now, then with each batch held to the cap above (half its most at once where none is set). The two are compared and the question answered.")
                    }
                    Button("Start the Test") { start(range, choice: choice, lanes: lanes) }
                        .buttonStyle(.borderedProminent)
                        .disabled(state.progress != nil || kept == 0)
                }
                Text((state.progress != nil ? "A run is going; start this once it's done. " : "")
                     + "\(kept.formatted()) requests over \(DigDeeper.duration(plan.seconds)). It waits for two quiet minutes on the server first and stops if requests of yours arrive."
                     + (canAskSlots(lanes) ? " To try fewer slots on the server itself instead, run it, change the server's parallel slots, and run it again: any two runs compare." : ""))
                    .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !problem.isEmpty { Text(problem).font(.sized(.callout)).foregroundStyle(Tone.red) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func laneRow(_ lane: WorkloadPlan.Lane) -> some View {
        let batch = lane.kind == "batch"
        var detail = "\(lane.requests.formatted()) requests"
        if lane.sessions > 1 { detail += " in \(lane.sessions) sessions" }
        if lane.peak > 1 { detail += ", up to \(lane.peak) at once" }
        if let share = lane.cachedShare { detail += ", \(Int((share * 100).rounded()))% of the prompt cached" }
        return HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { !skipped.contains(lane.id) },
                                     set: { keep in if keep { skipped.remove(lane.id) } else { skipped.insert(lane.id) } }))
                .labelsHidden()
            Text(lane.name).font(.sized(.body).weight(.semibold))
            Text(batch ? "Batch" : "Chat").font(.sized(.caption).weight(.semibold)).foregroundStyle(batch ? Tone.amber : Tone.blue)
            Text(detail).font(.sized(.callout)).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            if batch {
                Text("At most at once").font(.sized(.callout)).foregroundStyle(.secondary)
                Stepper(value: Binding(get: { caps[lane.id] ?? 0 }, set: { caps[lane.id] = $0 > 0 ? $0 : nil }), in: 0...LabMath.mostAtOnce) {
                    Text((caps[lane.id] ?? 0) == 0 ? "No cap" : "\(caps[lane.id] ?? 0)").monospacedDigit().frame(minWidth: 50, alignment: .trailing)
                }
                .fixedSize()
                .help("The lab sends at most this many of the batch's requests at once: fewer parallel slots for the batch, without restarting the server.")
            }
        }
    }

    private func canAskSlots(_ lanes: [WorkloadPlan.Lane]) -> Bool {
        let kept = lanes.filter { !skipped.contains($0.id) && $0.requests > 0 }
        return kept.contains { $0.kind == "batch" } && kept.contains { $0.kind != "batch" }
    }

    private func start(_ range: ClosedRange<Date>, choice: LabState.Choice?, lanes: [WorkloadPlan.Lane], slots: Bool = false) {
        guard let choice else { return }
        let keep = lanes.map(\.id).filter { !skipped.contains($0) }
        if let failed = lab.startWorkload(server: choice.id, from: range.lowerBound, to: range.upperBound, lanes: keep,
                                          caps: caps.filter { keep.contains($0.key) }, note: note, slots: slots) {
            problem = failed
        } else {
            problem = ""
            note = ""
            app.workloadAsked = nil
        }
    }

    private func cannotList(_ lines: [String], title: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.sized(.callout).weight(.semibold))
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                Text("• " + line).font(.sized(.callout)).foregroundStyle(index < 2 ? .primary : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: The runs

    private var runsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Workload Tests").font(.sized(.headline))
                Spacer()
                if state.workloads.count > 1 { Text("Pick two to compare; A is the earlier.").font(.sized(.caption)).foregroundStyle(.secondary) }
            }
            if state.workloads.isEmpty {
                Text("None yet. Run it once as the server is now, change one thing (or cap the batch), and run it again.")
                    .font(.sized(.callout)).foregroundStyle(.secondary)
            }
            let order = picked.sorted { a, b in
                (state.workloads.first { $0.id == a }?.started ?? .distantPast) < (state.workloads.first { $0.id == b }?.started ?? .distantPast)
            }
            ForEach(state.workloads) { run in
                let slot = picked.count == 2 ? order.firstIndex(of: run.id) : picked.contains(run.id) ? 0 : nil
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(slot == 0 ? Tone.blue : slot == 1 ? Tone.pink : .clear)
                        Circle().strokeBorder(.secondary.opacity(slot == nil ? 0.5 : 0))
                        Text(slot == 0 ? "A" : slot == 1 ? "B" : "").font(.sized(.caption).bold()).foregroundStyle(Tone.onTone)
                    }
                    .frame(width: 20, height: 20)
                    Text(SessionsView.when(run.started)).frame(width: 110, alignment: .leading)
                    Text(run.model + " · " + run.engine + (run.machine.map { " · \($0)" } ?? "")).lineLimit(1).frame(width: 220, alignment: .leading)
                    let what = [run.note, capsText(run), run.stopped == nil ? nil : "stopped early"].compactMap { $0 }.filter { !$0.isEmpty }
                    Text(what.isEmpty ? "—" : what.joined(separator: " · ")).lineLimit(2)
                        .foregroundStyle(run.stopped != nil ? Tone.amber : what.isEmpty ? .secondary : .primary)
                    Spacer()
                    Button { lab.removeWorkload(run.id); picked.removeAll { $0 == run.id } } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless).help("Delete this test")
                }
                .padding(.vertical, 4).padding(.horizontal, 6)
                .background(slot != nil ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
                .onTapGesture { toggle(run.id) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toggle(_ id: String) {
        if let at = picked.firstIndex(of: id) { picked.remove(at: at) } else {
            picked.append(id)
            if picked.count > 2 { picked.removeFirst() }
        }
    }

    private func capsText(_ run: WorkloadRun) -> String? {
        guard let caps = run.caps, !caps.isEmpty else { return nil }
        return caps.sorted { $0.key < $1.key }.map { id, most in
            (run.lanes.first { $0.id == id }?.name ?? id) + " capped at \(most)"
        }.joined(separator: ", ")
    }

    private static func color(_ verdict: String) -> Color {
        switch verdict {
        case "close", "better": return Tone.green
        case "off": return Tone.amber
        case "worse": return Tone.red
        default: return Tone.grey
        }
    }

    private func compareCard(_ comparison: WorkloadComparison) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("A Against B").font(.sized(.headline))
            if let answer = comparison.answer {
                Text(answer).font(.sized(.body).weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            }
            Text(comparison.headline).font(.sized(.body)).fixedSize(horizontal: false, vertical: true)
            ForEach(comparison.warnings, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(Tone.amber) }
            ForEach(Array(comparison.rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 12) {
                    Text(row.lane + ": " + row.label).frame(width: 280, alignment: .leading).lineLimit(1)
                    Text(DigDeeper.duration(row.a)).monospacedDigit().frame(width: 110, alignment: .trailing)
                    Text(DigDeeper.duration(row.b)).monospacedDigit().frame(width: 110, alignment: .trailing)
                    Text(row.verdict == "same" ? "No real difference" : row.verdict == "better" ? "Better" : "Worse")
                        .foregroundStyle(Self.color(row.verdict))
                    Spacer()
                }
                .font(.sized(.callout))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func runCard(_ run: WorkloadRun) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Workload Test").font(.sized(.headline))
            if let stopped = run.stopped { Text("Stopped early: " + stopped).font(.sized(.callout)).foregroundStyle(Tone.amber) }
            ForEach(Array(run.lanes.enumerated()), id: \.offset) { _, lane in
                Text(lane.sentence).font(.sized(.body)).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                Text("Against the Stretch").font(.sized(.callout).weight(.semibold)).frame(width: 260, alignment: .leading)
                Text("In the stretch").font(.sized(.caption)).foregroundStyle(.secondary).frame(width: 150, alignment: .trailing)
                Text("In the test").font(.sized(.caption)).foregroundStyle(.secondary).frame(width: 110, alignment: .trailing)
                Spacer()
            }
            .padding(.top, 4)
            ForEach(Array(run.fidelity.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 12) {
                    Text(row.label).frame(width: 260, alignment: .leading).lineLimit(1)
                    Text(row.stretch).monospacedDigit().frame(width: 150, alignment: .trailing)
                    Text(row.test).monospacedDigit().frame(width: 110, alignment: .trailing)
                    Text(row.verdict == "close" ? "Close" : row.verdict == "off" ? "Off" : "Unknown").foregroundStyle(Self.color(row.verdict))
                    Spacer()
                }
                .font(.sized(.callout))
            }
            cannotList(run.plan.cannot, title: "What It Couldn't Reproduce").padding(.top, 4)
            ForEach(run.noisy, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.sized(.callout)).foregroundStyle(Tone.amber) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
