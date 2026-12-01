import SwiftUI

/// Spend by Key on the Usage page: the last 24 hours' Spent (reported by an engine such as LiteLLM) and Would
/// Cost (the cloud twin's price) by key or by model, side by side and never added together, with a way to name
/// a key. The same card as the KDE app's and the web dashboard's; the service keeps the ledger (`GET /spend`).
struct SpendByKeyCard: View {
    @State private var answer: SpendAnswer?
    @State private var byModel = false
    @State private var naming = ""
    @State private var name = ""
    @State private var problem: String?
    @State private var capKey = ""
    @State private var capDollars = ""

    /// Under the table: how the prices are known, what a key is, and this week's price changes. Put together in
    /// steps, since as one expression the compiler gave up on it.
    private var footnote: String {
        var text = answer.map { $0.priced + " " } ?? ""
        text += "A key is LiteLLM's alias for it, or a fingerprint of it (the Engine Proxy never keeps the key itself); other requests count under their client's name."
        let changes = answer?.priceChanges ?? []
        if !changes.isEmpty { text += " Price changes this week: " + changes.joined(separator: "; ") + "." }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(byModel ? "Spend by Model" : "Spend by Key", systemImage: "dollarsign.circle").font(.sized(.headline))
                Spacer()
                Text("Last 24 hours" + (answer.map { " on " + $0.machine } ?? "")).font(.sized(.caption)).foregroundStyle(.secondary)
                Picker("By", selection: $byModel) {
                    Text("By Key").tag(false)
                    Text("By Model").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            HStack(alignment: .top, spacing: 36) {
                figure(answer?.spent, "Spent, reported", tint: .primary,
                       help: "Money an engine says each request cost: LiteLLM's spend for cloud models behind it.")
                figure(answer?.wouldCost, "Would cost, calculated", tint: Tone.blue,
                       help: "Your local models' tokens at their cloud twin's price. Nothing was paid; this is what the same work would cost from an API.")
            }
            ForEach(answer?.notices ?? []) { notice in
                VStack(alignment: .leading, spacing: 4) {
                    Text(notice.title).font(.sized(.callout).weight(.semibold))
                    Text(notice.text).font(.sized(.callout)).fixedSize(horizontal: false, vertical: true)
                    if !notice.factors.isEmpty {
                        Text(notice.factors.map { String(format: "%@ %.1f×", $0.name, $0.factor) }.joined(separator: "  ·  "))
                            .font(.sized(.caption).monospaced())
                    }
                    let more = notice.details + [notice.who].compactMap { $0 }
                    if !more.isEmpty { Text(more.joined(separator: "; ")).font(.sized(.caption)).foregroundStyle(.secondary) }
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(notice.severity == .critical ? Tone.red : Tone.amber, lineWidth: 1))
            }
            let rows = answer?.rows ?? []
            if rows.isEmpty {
                Text("Nothing in the last 24 hours. Keys show once requests come through LiteLLM or the Engine Proxy; other requests count under their client's name.")
                    .font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                    GridRow {
                        Text(byModel ? "Model" : "Key")
                        Text("Requests").gridColumnAlignment(.trailing)
                        Text("Tokens").gridColumnAlignment(.trailing)
                        Text("Spent").gridColumnAlignment(.trailing)
                        Text("Would Cost").gridColumnAlignment(.trailing)
                        Text(byModel ? "Keys" : "Models")
                    }.font(.sized(.caption)).foregroundStyle(.secondary)
                    ForEach(rows.prefix(15)) { row in
                        GridRow {
                            HStack(spacing: 4) {
                                Text(row.name).lineLimit(1)
                                if let key = row.key, key != row.name { Text(key).foregroundStyle(.secondary).lineLimit(1) }
                            }
                            Text("\(row.requests)").monospacedDigit()
                            Text(Self.tokens(row.prompt + row.output)).monospacedDigit()
                            Text(row.spent.map(dollars) ?? "–").monospacedDigit()
                            Text(row.wouldCost.map(dollars) ?? "–").monospacedDigit().foregroundStyle(row.wouldCost == nil ? Color.secondary : Tone.blue)
                            Text(row.with.prefix(3).joined(separator: ", ")).foregroundStyle(.secondary).lineLimit(1)
                        }.font(.sized(.callout))
                    }
                }
            }
            let keys = byModel ? [] : rows.compactMap(\.key)
            if !keys.isEmpty {
                HStack(spacing: 8) {
                    Picker("Name a Key", selection: $naming) {
                        ForEach(keys, id: \.self) { Text($0).tag($0) }
                    }
                    .fixedSize()
                    TextField("CI bot", text: $name).textFieldStyle(.roundedBorder)
                    Button("Save Name") { save() }.disabled(naming.isEmpty)
                }
                .onAppear { if naming.isEmpty { naming = keys.first ?? "" } }
            }
            if !keys.isEmpty {
                HStack(spacing: 8) {
                    Picker("Daily Cap", selection: $capKey) {
                        ForEach(keys, id: \.self) { Text($0).tag($0) }
                    }
                    .fixedSize()
                    TextField("$20", text: $capDollars).textFieldStyle(.roundedBorder).frame(width: 80)
                    Button("Set Cap") {
                        post(["action": "cap", "key": capKey, "dollars": Double(capDollars.replacingOccurrences(of: "$", with: "")) ?? 0])
                        capDollars = ""
                    }
                    .disabled(capKey.isEmpty || capDollars.isEmpty)
                    let caps = (answer?.settings?.caps ?? [:]).sorted { $0.key < $1.key }
                    Text(caps.isEmpty ? "No caps. A cap warns at 80% and 100%; it can't stop spending." : caps.map { "\($0.key) \(dollars($0.value))" }.joined(separator: ", "))
                        .font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
                .onAppear { if capKey.isEmpty { capKey = keys.first ?? "" } }
            }
            if let rules = answer?.settings {
                HStack(spacing: 8) {
                    Picker("A Spike Is", selection: Binding(get: { rules.factor }, set: { post(["action": "rules", "factor": $0]) })) {
                        ForEach(SpendSettings.factors, id: \.self) { Text(String(format: "%.0f×", $0)).tag($0) }
                    }
                    .fixedSize()
                    Text("the usual and \(dollars(rules.floor)) above it, over \(rules.fewest) requests; a new key over \(dollars(rules.newKey)) in its first hour.")
                        .font(.sized(.caption)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Toggle("Alert", isOn: Binding(get: { rules.alert }, set: { post(["action": "rules", "alert": $0]) })).toggleStyle(.switch).fixedSize()
                }
            }
            if let problem { Text(problem).font(.sized(.caption)).foregroundStyle(Tone.red) }
            Text(footnote)
                .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: byModel) {
            while !Task.isCancelled {
                if let data = await TargetsLink.get("/spend?hours=24&by=" + (byModel ? "model" : "key")),
                   let next = try? JSONDecoder().decode(SpendAnswer.self, from: data) { answer = next }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func figure(_ value: Double?, _ title: String, tint: Color, help: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value.map(dollars) ?? "–").font(.sized(.title2).weight(.semibold)).foregroundStyle(tint)
            Text(title).font(.sized(.caption)).foregroundStyle(.secondary)
        }
        .help(help)
    }

    private func save() {
        post(["action": "name", "key": naming, "name": name])
        name = ""
    }

    /// A change passed to the service: a key's name, its cap, or the rules.
    private func post(_ body: [String: Any]) {
        guard let reply = ServiceLink.request("POST", "/spend", json: body) else {
            problem = "Tokenmeter's background service didn't answer."
            return
        }
        guard reply.code == 200, let next = try? JSONDecoder().decode(SpendAnswer.self, from: reply.body) else {
            problem = String(decoding: reply.body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return
        }
        problem = nil
        if !byModel { answer = next }
    }

    static func tokens(_ count: Int) -> String {
        count >= 1_000_000 ? String(format: "%.1fM", Double(count) / 1_000_000) : count >= 1000 ? String(format: "%.0fK", Double(count) / 1000) : "\(count)"
    }
}
