import SwiftUI

/// Settings › General › Updates: how this Mac's service and the machines of its mesh stand to the latest
/// version, the buttons to look and install, and the mesh's three update settings. The background service does
/// all of it; this shows its `GET /updates` and asks with `POST /updates` (see Linux/MeshUpdates.swift).
struct UpdatesSettings: View {
    struct Answer: Decodable {
        struct Member: Decodable, Identifiable {
            let name: String
            let version: String
            let me: Bool
            let standing: String
            let phase: String
            let problem: String
            var id: String { name + (me ? " (me)" : "") }
        }
        let version: String
        let check: String
        let source: String
        let action: String
        let lastCheck: Double
        let state: String
        let available: String
        let from: String
        let problem: String
        let managed: String
        let previous: String
        let folder: String
        let members: [Member]
    }

    @State private var updates: Answer?
    @State private var problem: String?

    private var busy: Bool { ["checking", "downloading", "installing"].contains(updates?.state ?? "") }

    var body: some View {
        Section {
            if let updates {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Service \(updates.version)" + (updates.state == "current" ? " is the latest version known" : ""))
                        Text("App \(StatusReport.appVersion)").font(.sized(.caption)).foregroundStyle(.secondary)
                        Text(line(updates)).font(.sized(.caption)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button("Check Now") { ask(["check": true]) }.disabled(busy)
                }
                if let said = problem ?? (updates.problem.isEmpty ? (updates.managed.isEmpty ? nil : updates.managed) : updates.problem) {
                    Text(said).font(.sized(.caption)).foregroundStyle(Tone.red)
                }
                if ["available", "downloaded"].contains(updates.state), updates.managed.isEmpty {
                    HStack {
                        Spacer()
                        Button("Install on This Mac") { ask(["install": "here"]) }
                        if updates.members.count > 1 { Button("Install on Every Machine") { ask(["install": "all"]) }.buttonStyle(.borderedProminent) }
                    }
                }
                if !updates.previous.isEmpty, !busy {
                    HStack {
                        Text("Tokenmeter \(updates.previous) ran here before and is kept.").font(.sized(.caption)).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Button("Go Back to \(updates.previous)") { ask(["back": true]) }.buttonStyle(.borderless)
                    }
                }
                if updates.members.count > 1 {
                    ForEach(updates.members) { member in
                        HStack(spacing: 6) {
                            Circle().fill(member.standing == "older" ? Tone.amber : Tone.green).frame(width: 7, height: 7)
                            Text(member.name + (member.me ? "  (this Mac)" : "")).lineLimit(1)
                            Spacer(minLength: 8)
                            Text([member.version, member.phase == "idle" ? "" : member.phase, member.problem].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    if updates.state == "current", updates.members.contains(where: { !$0.me && $0.standing == "older" }) {
                        HStack {
                            Text("Some machines run an earlier version than this Mac.").font(.sized(.caption)).foregroundStyle(.secondary)
                            Spacer(minLength: 8)
                            Button("Update the Others") { ask(["install": "all"]) }
                        }
                    }
                }
                choice("Look for Updates", "updateCheck", updates.check, [("off", "Never"), ("daily", "Every Day"), ("twoDays", "Every Two Days")])
                choice("Look In", "updateSource", updates.source, [("releases", "Releases"), ("folder", "Updates Folder"), ("both", "Both")])
                choice("When One Is Found", "updateAction", updates.action, [("tell", "Tell Me"), ("download", "Download and Tell Me"), ("install", "Install It")])
            } else {
                Text(ServiceLink.isClient ? "Asking Tokenmeter's background service…" : "Tokenmeter's background service does the updating, and it isn't answering.")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Updates")
        } footer: {
            Text("These three settings are the mesh's: changed here, they reach every machine, and with Install It each machine installs a later version when it finds one. Besides where you say, a machine always asks the others of the mesh, so one without a way out gets its update from one that has it. Your own builds and downloaded service packages go in \(updates?.folder ?? "~/.tokenmeter/updates"). Updating replaces the background service, and Tokenmeter.app too when the package carries it (scripts/package.sh packs it in); the window then opens again as the new version.")
        }
        // Read again every few seconds while Settings shows, for the service starting again and the other machines.
        .task {
            while !Task.isCancelled {
                await reload()
                try? await Task.sleep(nanoseconds: busy ? 1_500_000_000 : 5_000_000_000)
            }
        }
    }

    private func line(_ updates: Answer) -> String {
        switch updates.state {
        case "available": return "Tokenmeter \(updates.available) is available from \(updates.from)."
        case "downloaded": return "Tokenmeter \(updates.available) is here, from \(updates.from), ready to install."
        case "checking": return "Looking for a later version…"
        case "downloading": return "Fetching Tokenmeter \(updates.available)…"
        case "installing": return "Installing Tokenmeter \(updates.available); the service starts again in a moment…"
        default:
            guard updates.lastCheck > 0 else { return "Not looked yet." }
            let formatter = RelativeDateTimeFormatter()
            return "Last looked \(formatter.localizedString(for: Date(timeIntervalSince1970: updates.lastCheck), relativeTo: Date()))."
        }
    }

    private func choice(_ title: String, _ key: String, _ now: String, _ values: [(String, String)]) -> some View {
        Picker(title, selection: Binding(get: { now }, set: { ask([key: $0]) })) {
            ForEach(values, id: \.0) { Text($0.1).tag($0.0) }
        }
    }

    private func reload() async {
        let answer = await Task.detached { () -> Answer? in
            guard ServiceLink.isClient, let answer = ServiceLink.request("GET", "/updates"), answer.code == 200 else { return nil }
            return try? JSONDecoder().decode(Answer.self, from: answer.body)
        }.value
        // While the service starts again it doesn't answer: what was shown stays.
        if answer != nil || !ServiceLink.isClient { updates = answer }
    }

    private func ask(_ change: [String: Any]) {
        problem = ServiceLink.isClient ? ServiceLink.change("POST", "/updates", json: change) : "Tokenmeter's background service does the updating, and it isn't running."
        Task { await reload() }
    }
}
