import SwiftUI

/// Insights › Targets on the Mac: each target with its budget, burn rates and latest misses, and Add Target with
/// Start From Normal and Check Against Last Week. The service judges and alerts; this shows `GET /targets` and
/// changes them through `POST /targets`, as the KDE app's Targets tab and the web dashboard do.
struct TargetsTab: View {
    @State private var answer: TargetsAnswer?
    @State private var problem: String?

    var body: some View {
        Text("Insights say what is unusual; a target says what is acceptable. Each is judged on requests that already happened, by the service of the machine that serves the model, and alerts when it burns its budget: Critical when fast (14× over the last hour), Warning when steady (3× over 6 hours) or used up.")
            .font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if let answer {
            if answer.targets.isEmpty {
                ContentUnavailableView("No Targets Yet", systemImage: "scope",
                                       description: Text("Add one below: Start From Normal fills in what the last week's requests suggest."))
                    .frame(maxWidth: .infinity).padding(.vertical, 20).card()
            }
            ForEach(answer.targets) { row in TargetCard(row: row, canChange: Self.canChange(row, in: answer)) { change($0) } }
            AddTargetCard(choices: answer.choices, change: change)
            ForEach(Self.notes(answer), id: \.self) { note in
                Text(note).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(40)
        }
        if let problem {
            Text(problem).font(.sized(.caption)).foregroundStyle(Tone.red)
        }
        if let results = answer?.results, !results.isEmpty {
            Text(results.joined(separator: "\n")).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Color.clear.frame(height: 0)
            .task {
                while !Task.isCancelled {
                    if let next = await Self.load() { answer = next }
                    try? await Task.sleep(for: .seconds(30))
                }
            }
    }

    /// The targets as the service has them.
    static func load() async -> TargetsAnswer? {
        guard let data = await TargetsLink.get("/targets") else { return nil }
        return try? JSONDecoder().decode(TargetsAnswer.self, from: data)
    }

    /// A change passed to the service; the list as it now stands, or why not. One for another machine (or
    /// every machine) waits for those, so it is sent off the main thread.
    private func change(_ body: [String: Any]) {
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        Task { @MainActor in
            guard let reply = await TargetsLink.post("/targets", data) else {
                problem = "Tokenmeter's background service didn't answer."
                return
            }
            guard reply.code == 200, let next = try? JSONDecoder().decode(TargetsAnswer.self, from: reply.body) else {
                problem = String(decoding: reply.body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                return
            }
            problem = nil
            answer = next
        }
    }

    /// Whether a row's machine can be changed from here now (this machine's own always can).
    static func canChange(_ row: TargetsAnswer.Row, in answer: TargetsAnswer) -> Bool {
        guard let id = row.machineID else { return true }
        return answer.machines?.first { $0.id == id }?.canSet ?? false
    }

    /// What the other machines of the fleet say about setting their targets from here.
    static func notes(_ answer: TargetsAnswer) -> [String] {
        (answer.machines ?? []).compactMap { machine in machine.note.map { machine.name + ": " + $0 } }
    }

    /// The colour and word for a target's state.
    static func tag(_ state: TargetStatus.State?) -> (String, Color) {
        switch state {
        case .burningFast: return ("Burning Fast", Tone.red)
        case .burningSteadily: return ("Burning", Tone.amber)
        case .usedUp: return ("Budget Used Up", Tone.amber)
        case .ok: return ("Within Budget", Tone.green)
        case .tooFew: return ("Too Few Requests", Tone.grey)
        case .nothing, nil: return ("Not Judged Yet", Tone.grey)
        }
    }

    static func burn(_ value: Double?) -> String {
        guard let value else { return "–" }
        return (value >= 10 ? String(format: "%.0f", value) : String(format: "%.1f", value)) + "×"
    }
}

/// The service's answers, off the main thread.
enum TargetsLink {
    /// A POST of `body` (JSON), waiting long enough for the machines of the mesh to answer.
    static func post(_ path: String, _ body: Data) async -> (code: Int, body: Data)? {
        await Task.detached { () -> (code: Int, body: Data)? in
            let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
            return ServiceLink.request("POST", path, json: json, timeout: 45)
        }.value
    }

    static func get(_ path: String) async -> Data? {
        guard let url = ServiceLink.url(path) else { return nil }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        guard let (data, response) = try? await ServiceLink.session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}

/// One target: its sentence and scope, the budget left, how fast it burns, the latest misses, and its switches.
struct TargetCard: View {
    let row: TargetsAnswer.Row
    var canChange = true
    let change: ([String: Any]) -> Void

    var body: some View {
        let status = row.status
        let (word, tint) = TargetsTab.tag(status?.state)
        let left = max(0, min(1, status?.budgetLeft ?? 0))
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.sentence).font(.sized(.headline))
                Spacer(minLength: 8)
                Text(word).font(.sized(.caption).weight(.semibold)).foregroundStyle(tint)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(tint, lineWidth: 1))
            }
            Text(scopeLine)
                .font(.sized(.caption)).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                ProgressView(value: left).tint(left > 0.5 ? Tone.green : left > 0 ? Tone.amber : Tone.red)
                Text("\(Int((left * 100).rounded()))% of budget left").font(.sized(.caption).monospacedDigit())
                if status?.burn1h != nil || status?.burn6h != nil {
                    Text("Burn \(TargetsTab.burn(status?.burn1h)) 1 h · \(TargetsTab.burn(status?.burn6h)) 6 h")
                        .font(.sized(.caption).monospacedDigit()).foregroundStyle(.secondary)
                        .help("How fast the budget is spent: 1× spends it exactly by the window's end. 14× over an hour (and still over the last 5 minutes) is Critical; 3× over 6 hours (and the last 30 minutes) a Warning.")
                }
            }
            Text(row.text).font(.sized(.callout)).fixedSize(horizontal: false, vertical: true)
            ForEach(Array((status?.misses ?? []).enumerated()), id: \.offset) { _, miss in
                Text(missLine(miss)).font(.sized(.caption).monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
            HStack {
                Toggle("Alert", isOn: Binding(get: { row.target.alert }, set: { change(asked(["action": "update", "alert": $0])) }))
                    .toggleStyle(.switch).fixedSize().disabled(!canChange)
                Spacer()
                Button("Remove", role: .destructive) { change(asked(["action": "remove"])) }.disabled(!canChange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).card()
    }

    /// "qwen on localhost:8080 on studio · over 7 days".
    private var scopeLine: String {
        let place = row.machine.map { " on " + $0 } ?? ""
        return row.scope + place + " · over " + (row.target.days == 1 ? "1 day" : "\(Int(row.target.days)) days")
    }

    /// A change to this target, sent to the machine it is set on.
    private func asked(_ body: [String: Any]) -> [String: Any] {
        var body = body
        body["id"] = row.target.id
        if let machine = row.machineID { body["machine"] = machine }
        return body
    }

    private func missLine(_ miss: TargetStatus.Miss) -> String {
        let time = Date(timeIntervalSince1970: miss.time).formatted(.dateTime.month(.abbreviated).day().hour().minute())
        let unit = row.target.figure == .up ? "min down" : row.target.figure.unit
        let value = miss.value.map { String(format: row.target.figure == .up || $0 >= 10 ? "%.0f" : "%.2f", $0) + (unit.isEmpty ? "" : " " + unit) } ?? "failed"
        return [time, value, miss.model, miss.client ?? ""].filter { !$0.isEmpty }.joined(separator: "  ")
    }
}

/// Add Target: server, model, figure, value and share. Start From Normal and Check Against Last Week only read.
struct AddTargetCard: View {
    let choices: [TargetsAnswer.Choice]
    let change: ([String: Any]) -> Void

    /// The picked choice's id ("machine|server").
    @State private var server = ""
    @State private var model = ""
    @State private var figure = ServiceTarget.Figure.firstToken
    @State private var value = "2"
    @State private var percent = "95"
    @State private var days = 7
    @State private var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add Target").font(.sized(.headline))
            HStack(spacing: 10) {
                Picker("Server", selection: $server) {
                    ForEach(choices) { Text($0.label).tag($0.id) }
                }
                Picker("Model", selection: $model) {
                    Text("Every Model").tag("")
                    ForEach(models, id: \.self) { Text($0).tag($0) }
                }
                .disabled(figure == .up)
            }
            HStack(spacing: 8) {
                Picker("Figure", selection: $figure) {
                    ForEach([ServiceTarget.Figure.firstToken, .writeSpeed, .wholeRequest, .success, .up], id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().fixedSize()
                .onChange(of: figure) { _, next in
                    percent = next == .writeSpeed ? "90" : next == .success ? "99" : next == .up ? "99.5" : "95"
                    note = nil
                }
                if figure.hasThreshold {
                    Text(figure.under ? "Under" : "At Least")
                    TextField("", text: $value).frame(width: 60)
                    Text(figure.unit)
                }
                Text("For")
                TextField("", text: $percent).frame(width: 56)
                Text(figure == .up ? "% of the Time, Over" : "% of Requests, Over")
                Picker("Days", selection: $days) {
                    Text("1 Day").tag(1)
                    Text("7 Days").tag(7)
                    Text("30 Days").tag(30)
                }
                .labelsHidden().fixedSize()
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                if figure.hasThreshold {
                    Button("Start From Normal") { Task { await startFromNormal() } }.disabled(server.isEmpty)
                }
                Button("Check Against Last Week") { check() }.disabled(server.isEmpty)
                Spacer()
                Button("Add Target") { change(["action": "add"].merging(input) { a, _ in a }) }
                    .buttonStyle(.borderedProminent).disabled(server.isEmpty)
            }
            if let note {
                Text(note).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).card()
        .onAppear { if server.isEmpty { server = choices.first?.id ?? "" } }
        .onChange(of: choices) { _, next in if !next.contains(where: { $0.id == server }) { server = next.first?.id ?? "" } }
    }

    private var picked: TargetsAnswer.Choice? { choices.first { $0.id == server } }
    private var models: [String] { picked?.models ?? [] }

    private var input: [String: Any] {
        var body: [String: Any] = ["server": picked?.server ?? "", "figure": figure.rawValue, "days": days]
        if let machine = picked?.machine, !machine.isEmpty { body["machine"] = machine }
        if let share = Double(percent) { body["percent"] = share }
        if figure != .up, !model.isEmpty { body["model"] = model }
        if figure.hasThreshold, let threshold = Double(value) { body["threshold"] = threshold }
        return body
    }

    private func startFromNormal() async {
        let name = picked?.server ?? ""
        var path = "/targets/normal?server=" + Self.escaped(name) + "&figure=" + figure.rawValue
        if figure != .up, !model.isEmpty { path += "&model=" + Self.escaped(model) }
        if let machine = picked?.machine, !machine.isEmpty { path += "&machine=" + Self.escaped(machine) }
        guard let data = await TargetsLink.get(path), let normal = try? JSONDecoder().decode(TargetsAnswer.Normal.self, from: data) else {
            note = "Tokenmeter's background service didn't answer."
            return
        }
        if let suggested = normal.value { value = ServiceTarget.number(suggested) }
        note = normal.why
    }

    /// A query value, with "&", "=", "+" and "*" escaped too.
    private static func escaped(_ text: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+*")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    /// What Check Against Last Week says: one machine's replay, or a line per machine for every machine.
    private struct Said: Decodable { let sentence: String }

    private func check() {
        let data = (try? JSONSerialization.data(withJSONObject: input)) ?? Data()
        Task { @MainActor in
            guard let reply = await TargetsLink.post("/targets/check", data) else {
                note = "Tokenmeter's background service didn't answer."
                return
            }
            if reply.code == 200, let said = try? JSONDecoder().decode(Said.self, from: reply.body) {
                note = said.sentence
            } else {
                note = String(decoding: reply.body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }
}
