import SwiftUI

/// Settings → General → Storage: what Tokenmeter keeps on disk, kind by kind, with its size and days, and the
/// ways out of it: an export of the requests or the agent reports, and a copy of the whole history for another
/// machine. The service holds the history, so this asks it (`GET /storage`, `POST /storage`, see App/Storage.swift).
struct StorageSettings: View {
    struct Answer: Decodable {
        struct Kind: Decodable, Identifiable {
            let id: String
            let title: String
            let holds: String
            let bytes: Int?
            let days: Int?
            let least: Int?
            let most: Int?
            let setting: String?
        }
        struct Aside: Decodable {
            let files: [String]
            let bytes: Int
        }
        struct Export: Decodable {
            let kind: String
            let format: String
            let path: String
            let rows: Int
            let bytes: Int
            let done: Bool
            let problem: String?
        }
        let problem: String?
        let aside: Aside
        let unread: [String: String]
        let kinds: [Kind]
        let bytes: Int
        let exportsTo: String
        let export: Export?
    }

    @State private var storage: Answer?
    @State private var problem: String?
    @AppStorage(MachineHistoryLength.key, store: Prefs.defaults) private var machineHistoryDays = MachineHistoryLength.standard

    private var exporting: Bool { storage?.export.map { !$0.done && $0.problem == nil } ?? false }

    var body: some View {
        Section {
            if let storage {
                ForEach(storage.kinds) { kind in
                    row(kind)
                }
                if let said = storage.problem, !said.isEmpty {
                    Text("The history database couldn't be opened, so what is counted now is gone when the service stops: \(said)")
                        .font(.sized(.caption)).foregroundStyle(Tone.red)
                }
                ForEach(storage.unread.keys.sorted(), id: \.self) { file in
                    Text("\(file) couldn't be moved into the database and stays where it is: \(storage.unread[file] ?? "")")
                        .font(.sized(.caption)).foregroundStyle(Tone.red)
                }
                if !storage.aside.files.isEmpty {
                    HStack {
                        Text("Set aside when the history moved into the database: \(storage.aside.files.joined(separator: ", ")), \(Self.megabytes(storage.aside.bytes)). Nothing reads them any more; delete them once Performance and Sessions show what they did before.")
                            .font(.sized(.caption)).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Button("Delete Them") { ask(["remove": "before-sqlite"]) }.buttonStyle(.borderless)
                    }
                }
                HStack {
                    Text("Export")
                    Spacer(minLength: 8)
                    Button("Requests (CSV)") { ask(["export": ["kind": "requests", "format": "csv"]]) }.disabled(exporting)
                    Button("Requests (JSON)") { ask(["export": ["kind": "requests", "format": "json"]]) }.disabled(exporting)
                    Button("Agent Reports (CSV)") { ask(["export": ["kind": "replies", "format": "csv"]]) }.disabled(exporting)
                }
                HStack {
                    Text("Move to Another Machine")
                    Spacer(minLength: 8)
                    Button("Copy the History to a Folder") { ask(["export": ["kind": "everything"]]) }.disabled(exporting)
                }
                if let said = problem ?? storage.export?.problem {
                    Text(said).font(.sized(.caption)).foregroundStyle(Tone.red)
                } else if let export = storage.export {
                    HStack {
                        Text(Self.said(export)).font(.sized(.caption)).foregroundStyle(.secondary).textSelection(.enabled)
                        Spacer(minLength: 8)
                        if export.done {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: export.path)]) }.buttonStyle(.borderless)
                        }
                    }
                }
            } else {
                Text(ServiceLink.isClient ? "Asking Tokenmeter's background service…" : "Tokenmeter's background service keeps the history, and it isn't answering.")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(storage.map { "Storage · \(Self.megabytes($0.bytes))" } ?? "Storage")
        } footer: {
            Text("What Tokenmeter keeps in its folder on this Mac, and for how long. Machine history is a point a minute of memory pressure, swap, heat, power and processor use, so a slow request can be set against what the machine was doing at the time. What is older than the days set is deleted within the hour, and setting more days later doesn't bring it back. Files go to \(storage?.exportsTo ?? "your Downloads folder"). The copy holds the history only: no settings, keys or mesh membership. On the other machine, stop the service and run tokenmeter storage take with the folder.")
        }
        .task {
            while !Task.isCancelled {
                await reload()
                try? await Task.sleep(nanoseconds: exporting ? 700_000_000 : 10_000_000_000)
            }
        }
    }

    @ViewBuilder private func row(_ kind: Answer.Kind) -> some View {
        let size = kind.bytes.map { Self.megabytes($0) }
        let label = VStack(alignment: .leading, spacing: 2) {
            Text(kind.title)
            Text([kind.holds, size].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.sized(.caption)).foregroundStyle(.secondary)
        }
        if let setting = kind.setting, let days = kind.days, let least = kind.least, let most = kind.most, least < most {
            Stepper(value: Binding(get: { setting == MachineHistoryLength.key ? machineHistoryDays : days }, set: { keep(setting, $0) }), in: least...most) {
                HStack {
                    label
                    Spacer(minLength: 8)
                    let shown = setting == MachineHistoryLength.key ? machineHistoryDays : days
                    Text(shown == 1 ? "1 day" : "\(shown) days").foregroundStyle(.secondary)
                }
            }
        } else {
            HStack {
                label
                Spacer(minLength: 8)
                Text(kind.days.map { $0 == 1 ? "1 day" : "\($0) days" } ?? "kept").foregroundStyle(.secondary)
            }
        }
    }

    static func megabytes(_ bytes: Int) -> String {
        if bytes >= 1_000_000_000 { return String(format: "%.1f GB", Double(bytes) / 1e9) }
        if bytes >= 1_000_000 { return String(format: "%.0f MB", Double(bytes) / 1e6) }
        if bytes >= 1000 { return String(format: "%.0f KB", Double(bytes) / 1e3) }
        return "\(bytes) bytes"
    }

    private static func said(_ export: Answer.Export) -> String {
        let what = export.kind == "everything" ? "The copy of the history" : "The export"
        guard export.done else { return "\(what) is being written: \(export.rows) rows so far…" }
        return "\(what) is at \(export.path), \(megabytes(export.bytes))."
    }

    private func keep(_ setting: String, _ days: Int) {
        // Machine history is this Mac's own preference, as before; the other two are the service's.
        if setting == MachineHistoryLength.key {
            machineHistoryDays = days
            return
        }
        ask(["keep": [setting: days]])
    }

    private func reload() async {
        let answer = await Task.detached { () -> Answer? in
            guard ServiceLink.isClient, let answer = ServiceLink.request("GET", "/storage"), answer.code == 200 else { return nil }
            return try? JSONDecoder().decode(Answer.self, from: answer.body)
        }.value
        if answer != nil || !ServiceLink.isClient { storage = answer }
    }

    private func ask(_ change: [String: Any]) {
        problem = ServiceLink.isClient ? ServiceLink.change("POST", "/storage", json: change) : "Tokenmeter's background service keeps the history, and it isn't running."
        Task { await reload() }
    }
}
