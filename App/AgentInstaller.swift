import Foundation
#if canImport(SwiftUI)
import AppKit
import SwiftUI
#endif

/// A coding agent this app can teach to report its requests: where the agent keeps its extensions and the
/// reporter file to put there. To support another agent, add its reporter under agents/, embed it with
/// scripts/embed-agents.sh and list it in `all`. An agent without an extension system can still report by
/// writing the lines agents/README.md describes.
struct AgentReporter: Identifiable {
    enum State { case agentMissing, notInstalled, outdated, installed }

    /// The name the agent reports under, such as "oh-my-pi".
    let id: String
    let title: String
    /// The agent's own folder; the agent counts as present on this Mac when it exists.
    let home: URL
    /// Where the reporter goes.
    let file: URL
    let source: String

    static let all: [AgentReporter] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            AgentReporter(id: "oh-my-pi", title: "oh-my-pi", home: home.appendingPathComponent(".omp"),
                          file: home.appendingPathComponent(".omp/agent/extensions/tokenmeter.ts"),
                          source: AgentReporterSources.ohMyPi + "\n"),
        ]
    }()

    var state: State {
        let files = FileManager.default
        guard files.fileExists(atPath: home.path) else { return .agentMissing }
        guard let installed = try? String(contentsOf: file, encoding: .utf8) else { return .notInstalled }
        return installed == source ? .installed : .outdated
    }

    func install() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try source.write(to: file, atomically: true, encoding: .utf8)
    }

    func remove() throws { try FileManager.default.removeItem(at: file) }
}

#if canImport(SwiftUI)
/// Settings for coding agents: install or remove each agent's reporter, and where reports are written.
struct AgentSettings: View {
    /// Bumped after an install or removal, to read the files' state again.
    @State private var refresh = 0

    var body: some View {
        Form {
            Section {
                ForEach(AgentReporter.all) { reporter in
                    let state = reporter.state
                    LabeledContent {
                        HStack(spacing: 8) {
                            switch state {
                            case .agentMissing:
                                Text("Not found on this Mac").foregroundStyle(.secondary)
                            case .notInstalled:
                                Button("Install") { run { try reporter.install() } }
                            case .outdated:
                                Button("Update") { run { try reporter.install() } }
                                Button("Remove") { run { try reporter.remove() } }
                            case .installed:
                                Label("Reporting", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                                Button("Remove") { run { try reporter.remove() } }
                            }
                        }
                    } label: {
                        Text(reporter.title)
                        Text(reporter.file.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.id(refresh)
            } header: {
                Text("Coding Agents")
            } footer: {
                Text("A reporter is a small extension that tells Tokenmeter about each request the agent makes: the server, the model, the tokens and the wait for the first token. Tokenmeter then counts those tokens under the agent's name and shows its requests on the Monitor page. Prompts and replies are never written. Restart the agent after installing.")
            }
            Section {
                LabeledContent("Reports Folder") {
                    HStack(spacing: 8) {
                        Text(AgentReportStore.folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .foregroundStyle(.secondary).textSelection(.enabled)
                        Button("Show in Finder") {
                            try? FileManager.default.createDirectory(at: AgentReportStore.folder, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(AgentReportStore.folder)
                        }
                    }
                }
            } footer: {
                Text("Any agent or script can report by adding lines to a file in this folder. The format is described in agents/README.md of the Tokenmeter repository.")
            }
        }.formStyle(.grouped)
    }

    private func run(_ action: () throws -> Void) {
        do { try action() } catch { AppStore.shared.errorMessage = error.localizedDescription }
        refresh += 1
    }
}
#endif
