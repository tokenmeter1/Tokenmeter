import Foundation
#if canImport(SwiftUI)
import AppKit
import SwiftUI
#endif

/// A coding agent this app can teach to report its requests: the files to put in place and how the agent is told
/// to use them. To support another agent, add its reporter under agents/, embed it with scripts/embed-agents.sh
/// and list it in `all`. An agent without an extension or hook system can still report by writing the lines
/// agents/README.md describes.
struct AgentReporter: Identifiable {
    enum State { case agentMissing, notInstalled, outdated, installed }

    /// One file the reporter needs.
    struct File {
        let url: URL
        let source: String
        /// Used by other reporters too, so removing this one leaves it.
        var shared = false
    }

    /// What switches the reporter on once its files are in place.
    enum Hookup {
        /// Nothing: the agent loads every file in the folder the reporter's file goes to.
        case none
        /// The agent runs agents/hooks/tokenmeter_hook.py on its hooks: `tokenmeter_hook.py install <agent>` adds
        /// them to the agent's settings file, next to the hooks already there, and `remove` takes them out.
        case hookScript(agent: String, settings: URL)
        /// Lines at the end of a settings file, between two marker comments.
        case textBlock(file: URL, lines: String)
    }

    /// The name the agent reports under, such as "oh-my-pi".
    let id: String
    let title: String
    /// The agent's own folder; the agent counts as present on this computer when it exists.
    let home: URL
    let files: [File]
    var hookup: Hookup = .none
    /// What the agent's reports carry, in a sentence: shown under its row in Settings.
    let coverage: String
    /// What is left to do by hand after installing, if anything.
    var afterInstall: String? = nil

    /// The file to show for this reporter: the settings it changes, or its own file.
    var file: URL {
        switch hookup {
        case .none: return files[0].url
        case .hookScript(_, let settings): return settings
        case .textBlock(let file, _): return file
        }
    }

    static let all: [AgentReporter] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let script = File(url: hookScript, source: AgentReporterSources.hookScript + "\n", shared: true)
        func hooked(_ id: String, _ title: String, folder: String, settings: String, coverage: String, after: String) -> AgentReporter {
            AgentReporter(id: id, title: title, home: home.appendingPathComponent(folder), files: [script],
                          hookup: .hookScript(agent: id, settings: home.appendingPathComponent(settings)),
                          coverage: coverage, afterInstall: after)
        }
        return [
            AgentReporter(id: "oh-my-pi", title: "oh-my-pi", home: home.appendingPathComponent(".omp"),
                          files: [File(url: home.appendingPathComponent(".omp/agent/extensions/tokenmeter.ts"),
                                       source: AgentReporterSources.ohMyPi + "\n")],
                          coverage: "Every request: server, tokens, time and the wait for the first token. Tasks, tools, retries and compaction.",
                          afterInstall: "Restart oh-my-pi."),
            hooked("claude-code", "Claude Code", folder: ".claude", settings: ".claude/settings.json",
                   coverage: "Each reply's tokens and time, read from the session's transcript; not the wait for the first token. Tasks, tools and compaction.",
                   after: "Start a new Claude Code session. Requests count when ANTHROPIC_BASE_URL points at a server Tokenmeter watches."),
            hooked("codex", "Codex", folder: ".codex", settings: ".codex/hooks.json",
                   coverage: "Every request: server, tokens and time; not the wait for the first token. Tasks, tools, retries and compaction.",
                   after: "Codex asks you to review the new hooks the next time it starts: approve them."),
            hooked("copilot-cli", "GitHub Copilot CLI", folder: ".copilot", settings: ".copilot/hooks/tokenmeter.json",
                   coverage: "Each model call's tokens and time, read from the session log when the agent stops. Tasks and tools.",
                   after: "Requests count when COPILOT_PROVIDER_BASE_URL points at a server Tokenmeter watches."),
            hooked("mistral-vibe", "Mistral Vibe", folder: ".vibe", settings: ".vibe/hooks.toml",
                   coverage: "Partial: each reply's tokens, read from the session's journal at the end of a turn, without times. Tasks and tools.",
                   after: "Requests count when the active model's provider is a server Tokenmeter watches."),
        ]
    }()

    /// Where the shared hook script goes: Tokenmeter's own folder, next to the reports.
    static var hookScript: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".tokenmeter/agents/tokenmeter_hook.py")
    }

    var state: State {
        let files = FileManager.default
        guard files.fileExists(atPath: home.path) else { return .agentMissing }
        var outdated = false
        for file in self.files {
            guard let installed = try? String(contentsOf: file.url, encoding: .utf8) else { return .notInstalled }
            if installed != file.source { outdated = true }
        }
        switch hookup {
        case .none: break
        case .hookScript(_, let settings):
            guard let text = try? String(contentsOf: settings, encoding: .utf8),
                  text.contains(AgentReporter.hookScript.lastPathComponent) else { return .notInstalled }
        case .textBlock(let file, let lines):
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            guard text.contains(Self.blockStart) else { return .notInstalled }
            if Self.replacingBlock(in: text, with: lines) != text { outdated = true }
        }
        return outdated ? .outdated : .installed
    }

    /// Writes the files and switches the reporter on. Installing again updates both.
    func install() throws {
        for file in files {
            try FileManager.default.createDirectory(at: file.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try file.source.write(to: file.url, atomically: true, encoding: .utf8)
        }
        switch hookup {
        case .none: break
        case .hookScript(let agent, _): try Self.runHookScript("install", agent)
        case .textBlock(let file, let lines): try Self.edit(file) { Self.replacingBlock(in: $0, with: lines) }
        }
    }

    func remove() throws {
        switch hookup {
        case .none: break
        case .hookScript(let agent, _): try Self.runHookScript("remove", agent)
        case .textBlock(let file, _):
            if FileManager.default.fileExists(atPath: file.path) { try Self.edit(file) { Self.replacingBlock(in: $0, with: nil) } }
        }
        for file in files where !file.shared && FileManager.default.fileExists(atPath: file.url.path) {
            try FileManager.default.removeItem(at: file.url)
        }
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Runs `python3 tokenmeter_hook.py <action> <agent>`, which edits the agent's settings.
    private static func runHookScript(_ action: String, _ agent: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", hookScript.path, action, agent]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        do { try process.run() } catch {
            throw Failure(message: "Couldn't run python3, which the hooks need: \(error.localizedDescription)")
        }
        let output = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let said = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw Failure(message: said.isEmpty ? "python3 couldn't change the agent's settings." : said)
        }
    }

    static let blockStart = "# >>> tokenmeter: added by Tokenmeter, removed by its Remove button"
    static let blockEnd = "# <<< tokenmeter"

    /// `text` with the marked block replaced by `lines` (added at the end when there is none), or taken out when
    /// `lines` is nil. Everything outside the markers stays as it was.
    static func replacingBlock(in text: String, with lines: String?) -> String {
        var rest = text
        if let start = rest.range(of: blockStart), let end = rest.range(of: blockEnd, range: start.upperBound..<rest.endIndex) {
            var upper = end.upperBound
            if upper < rest.endIndex, rest[upper] == "\n" { upper = rest.index(after: upper) }
            var lower = start.lowerBound
            while lower > rest.startIndex, rest[rest.index(before: lower)] == "\n" { lower = rest.index(before: lower) }
            rest.replaceSubrange(lower..<upper, with: lower == rest.startIndex ? "" : "\n")
        }
        guard let lines else { return rest }
        let body = lines.hasSuffix("\n") ? lines : lines + "\n"
        let kept = rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : (rest.hasSuffix("\n") ? rest : rest + "\n") + "\n"
        return kept + blockStart + "\n" + body + blockEnd + "\n"
    }

    private static func edit(_ file: URL, _ change: (String) -> String) throws {
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try change(text).write(to: file, atomically: true, encoding: .utf8)
    }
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
                        Text(reporter.coverage).font(.caption).foregroundStyle(.secondary)
                        if state != .agentMissing {
                            Text(reporter.file.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if state == .installed, let after = reporter.afterInstall {
                            Text(after).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.id(refresh)
            } header: {
                Text("Coding Agents")
            } footer: {
                Text("A reporter is a small extension or a set of hooks that tells Tokenmeter about each request the agent makes: the server, the model, the tokens and the time it took. Tokenmeter then counts those tokens under the agent's name and shows its requests on the Monitor and Sessions pages. Prompts and replies are never written. Hooks run python3. Restart the agent after installing.")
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
