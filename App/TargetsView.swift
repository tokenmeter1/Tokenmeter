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
            ForEach(answer.targets) { row in TargetCard(row: row) { change($0) } }
            AddTargetCard(servers: answer.servers) { change($0) }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(40)
        }
        if let problem {
            Text(problem).font(.sized(.caption)).foregroundStyle(Tone.red)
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

    /// A change passed to the service; the list as it now stands, or why not.
    private func change(_ body: [String: Any]) {
        guard let reply = ServiceLink.request("POST", "/targets", json: body) else {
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

/// The service's answers to a GET, off the main thread.
enum TargetsLink {
    static func get(_ path: String) async -> Data? {
        guard let url = ServiceLink.url(path) else { return nil }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        guard let (data, response) = try? await ServiceLink.session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}

/// One target: its sentence and scope, the budget left, how fast it burns, the latest misses, and its switches.
struct TargetCard: View {
    let row: TargetsAnswer.Row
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
            Text(row.scope + " · over " + (row.target.days == 1 ? "1 day" : "\(Int(row.target.days)) days"))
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
                Toggle("Alert", isOn: Binding(get: { row.target.alert }, set: { change(["action": "update", "id": row.id, "alert": $0]) }))
                    .toggleStyle(.switch).fixedSize()
                Spacer()
                Button("Remove", role: .destructive) { change(["action": "remove", "id": row.id]) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).card()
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
    let servers: [TargetsAnswer.Server]
    let change: ([String: Any]) -> Void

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
                    ForEach(servers, id: \.server) { Text($0.server).tag($0.server) }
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
        .onAppear { if server.isEmpty { server = servers.first?.server ?? "" } }
        .onChange(of: servers) { _, next in if !next.contains(where: { $0.server == server }) { server = next.first?.server ?? "" } }
    }

    private var models: [String] { servers.first { $0.server == server }?.models ?? [] }

    private var input: [String: Any] {
        var body: [String: Any] = ["server": server, "figure": figure.rawValue, "days": days]
        if let share = Double(percent) { body["percent"] = share }
        if figure != .up, !model.isEmpty { body["model"] = model }
        if figure.hasThreshold, let threshold = Double(value) { body["threshold"] = threshold }
        return body
    }

    private func startFromNormal() async {
        var path = "/targets/normal?server=" + (server.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? server) + "&figure=" + figure.rawValue
        if figure != .up, !model.isEmpty { path += "&model=" + (model.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? model) }
        guard let data = await TargetsLink.get(path), let normal = try? JSONDecoder().decode(TargetsAnswer.Normal.self, from: data) else {
            note = "Tokenmeter's background service didn't answer."
            return
        }
        if let suggested = normal.value { value = ServiceTarget.number(suggested) }
        note = normal.why
    }

    private func check() {
        guard let reply = ServiceLink.request("POST", "/targets/check", json: input) else {
            note = "Tokenmeter's background service didn't answer."
            return
        }
        if reply.code == 200, let replay = try? JSONDecoder().decode(TargetJudge.Replay.self, from: reply.body) {
            note = replay.sentence
        } else {
            note = String(decoding: reply.body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}
