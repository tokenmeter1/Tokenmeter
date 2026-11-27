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
            if let problem { Text(problem).font(.sized(.caption)).foregroundStyle(Tone.red) }
            Text((answer.map { $0.priced + " " } ?? "")
                 + "A key is LiteLLM's alias for it, or a fingerprint of it (the Engine Proxy never keeps the key itself); other requests count under their client's name."
                 + ((answer?.priceChanges ?? []).isEmpty ? "" : " Price changes this week: " + (answer?.priceChanges ?? []).joined(separator: "; ") + "."))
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
        guard let reply = ServiceLink.request("POST", "/spend", json: ["action": "name", "key": naming, "name": name]) else {
            problem = "Tokenmeter's background service didn't answer."
            return
        }
        guard reply.code == 200, let next = try? JSONDecoder().decode(SpendAnswer.self, from: reply.body) else {
            problem = String(decoding: reply.body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return
        }
        problem = nil
        name = ""
        if !byModel { answer = next }
    }

    static func tokens(_ count: Int) -> String {
        count >= 1_000_000 ? String(format: "%.1fM", Double(count) / 1_000_000) : count >= 1000 ? String(format: "%.0fK", Double(count) / 1000) : "\(count)"
    }
}
