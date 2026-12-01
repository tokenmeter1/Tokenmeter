import Foundation
#if canImport(SwiftUI) && !TOKENMETER_SERVICE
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
        case hookScript(agent: String, settings: URL, env: [String: String])
        /// Lines at the end of a settings file, between two marker comments.
        case textBlock(file: URL, lines: String)
        /// A marked block of loader patch entries in every profile's cordis.patch.yml under `profiles` (DeepSeek
        /// Harness keeps one patch layer per profile).
        case profilePatches(profiles: URL, lines: String)
    }

    /// The name the agent reports under, such as "oh-my-pi".
    let id: String
    let title: String
    /// The agent's own folder; the agent counts as present on this computer when it exists. The usual one in the
    /// home folder, unless a folder was chosen for it in Settings or its own variable names another.
    let home: URL
    let files: [File]
    var hookup: Hookup = .none
    /// What the agent's reports carry, in a sentence: shown under its row in Settings.
    let coverage: String
    /// What is left to do by hand after installing, if anything.
    var afterInstall: String? = nil
    /// Where the agent's folder usually is, and how `home` was found.
    var usualHome: URL? = nil
    var location: AgentFolders.Location = .usual

    /// The file to show for this reporter: the settings it changes, or its own file.
    var file: URL {
        switch hookup {
        case .none: return files[0].url
        case .hookScript(_, let settings, _): return settings
        case .textBlock(let file, _): return file
        case .profilePatches(let profiles, _): return profiles
        }
    }

    /// Each agent and its usual folder in the home folder, in the order Settings lists them.
    static let usualFolders: [(id: String, folder: String)] = [
        ("oh-my-pi", ".omp"), ("claude-code", ".claude"), ("codex", ".codex"), ("copilot-cli", ".copilot"),
        ("mistral-vibe", ".vibe"), ("pi", ".pi"), ("opencode", ".config/opencode"), ("openclaw", ".openclaw"),
        ("hermes", ".hermes"), ("deepseek-harness", ".dsh"),
    ]

    /// Every agent, each at the folder it is in on this computer.
    static var all: [AgentReporter] {
        let user = FileManager.default.homeDirectoryForCurrentUser
        return usualFolders.compactMap { entry in
            let usual = user.appendingPathComponent(entry.folder, isDirectory: true)
            let (home, location) = AgentFolders.home(for: entry.id, usual: usual)
            guard var reporter = make(entry.id, home: home, custom: location != .usual) else { return nil }
            reporter.usualHome = usual
            reporter.location = location
            return reporter
        }
    }

    /// The reporter for agent `id` whose folder is `home`. `custom` says it isn't the usual folder, which the hook
    /// script is then told through the agent's own variable.
    static func make(_ id: String, home: URL, custom: Bool = false) -> AgentReporter? {
        let script = File(url: hookScript, source: AgentReporterSources.hookScript + "\n", shared: true)
        func hooked(_ title: String, settings: String, coverage: String, after: String) -> AgentReporter {
            let variable = AgentFolders.variables[id]
            let env = custom && variable != nil ? [variable!: home.path] : [:]
            return AgentReporter(id: id, title: title, home: home, files: [script],
                                 hookup: .hookScript(agent: id, settings: home.appendingPathComponent(settings), env: env),
                                 coverage: coverage, afterInstall: after)
        }
        switch id {
        case "oh-my-pi":
            return AgentReporter(id: id, title: "oh-my-pi", home: home,
                                 files: [File(url: home.appendingPathComponent("agent/extensions/tokenmeter.ts"),
                                              source: AgentReporterSources.ohMyPi + "\n")],
                                 coverage: "Every request: server, tokens, time and the wait for the first token. Tasks, tools, retries and compaction.",
                                 afterInstall: "Restart oh-my-pi.")
        case "claude-code":
            return hooked("Claude Code", settings: "settings.json",
                          coverage: "Each reply's tokens and time, read from the session's transcript; not the wait for the first token. Tasks, tools and compaction.",
                          after: "Start a new Claude Code session. Requests count when ANTHROPIC_BASE_URL points at a server Tokenmeter watches.")
        case "codex":
            return hooked("Codex", settings: "hooks.json",
                          coverage: "Every request: server, tokens and time; not the wait for the first token. Tasks, tools, retries and compaction.",
                          after: "Codex asks you to review the new hooks the next time it starts: approve them.")
        case "copilot-cli":
            return hooked("GitHub Copilot CLI", settings: "hooks/tokenmeter.json",
                          coverage: "Each model call's tokens and time, read from the session log when the agent stops. Tasks and tools.",
                          after: "Requests count when COPILOT_PROVIDER_BASE_URL points at a server Tokenmeter watches.")
        case "mistral-vibe":
            return hooked("Mistral Vibe", settings: "hooks.toml",
                          coverage: "Partial: each reply's tokens, read from the session's journal at the end of a turn, without times. Tasks and tools.",
                          after: "Requests count when the active model's provider is a server Tokenmeter watches.")
        case "pi":
            return AgentReporter(id: id, title: "Pi", home: home,
                                 files: [File(url: home.appendingPathComponent("agent/extensions/tokenmeter.ts"),
                                              source: AgentReporterSources.pi + "\n")],
                                 coverage: "Every request: server, tokens, time and the wait for the first token. Tasks, tools and compaction.",
                                 afterInstall: "Restart Pi.")
        case "opencode":
            return AgentReporter(id: id, title: "OpenCode", home: home,
                                 files: [File(url: home.appendingPathComponent("plugins/tokenmeter.ts"),
                                              source: AgentReporterSources.openCode + "\n")],
                                 coverage: "Every request: server, tokens, time and the wait for the first token. Tasks, tools, retries and compaction. OpenCode 2 only.",
                                 afterInstall: "Restart OpenCode.")
        case "openclaw":
            return AgentReporter(id: id, title: "OpenClaw", home: home,
                                 files: [
                                     File(url: home.appendingPathComponent("extensions/tokenmeter/index.ts"),
                                          source: AgentReporterSources.openClaw + "\n"),
                                     File(url: home.appendingPathComponent("extensions/tokenmeter/package.json"),
                                          source: AgentReporterSources.openClawPackage + "\n"),
                                     File(url: home.appendingPathComponent("extensions/tokenmeter/openclaw.plugin.json"),
                                          source: AgentReporterSources.openClawManifest + "\n"),
                                 ],
                                 coverage: "Every request: server, tokens, time and the wait for the first byte; tokens arrive when a run ends. Tasks, tools and compaction.",
                                 afterInstall: "Run `openclaw plugins enable tokenmeter` and `openclaw config set plugins.entries.tokenmeter.hooks.allowConversationAccess true` (the tokens are read from the run's messages), then restart the gateway.")
        case "hermes":
            return AgentReporter(id: id, title: "Hermes Agent", home: home,
                                 files: [
                                     File(url: home.appendingPathComponent("plugins/tokenmeter/__init__.py"),
                                          source: AgentReporterSources.hermes + "\n"),
                                     File(url: home.appendingPathComponent("plugins/tokenmeter/plugin.yaml"),
                                          source: AgentReporterSources.hermesManifest + "\n"),
                                 ],
                                 coverage: "Every request: server, tokens, time and the wait for the first token. Tasks, tools, retries and compaction.",
                                 afterInstall: "Run `hermes plugins enable tokenmeter`, then restart Hermes.")
        case "deepseek-harness":
            // DeepSeek Harness loads its plugin by path, from its own folder.
            let plugin = home.appendingPathComponent("tokenmeter/tokenmeter.mjs")
            return AgentReporter(id: id, title: "DeepSeek Harness", home: home,
                                 files: [File(url: plugin, source: AgentReporterSources.deepSeekHarness + "\n")],
                                 hookup: .profilePatches(profiles: home.appendingPathComponent("profiles"), lines: """
                                     - insert:
                                         - id: tokenmeter
                                           name: '\(plugin.path)'
                                           config: {}
                                     """),
                                 coverage: "Every request to a server through its OpenAI-compatible providers: server, tokens, time and the wait for the first token. Turns, tools, retries and compaction.",
                                 afterInstall: "Restart dsh. A profile made after installing needs Install again.")
        default:
            return nil
        }
    }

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
        case .hookScript(_, let settings, _):
            guard let text = try? String(contentsOf: settings, encoding: .utf8),
                  text.contains(AgentReporter.hookScript.lastPathComponent) else { return .notInstalled }
        case .textBlock(let file, let lines):
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            guard text.contains(Self.blockStart) else { return .notInstalled }
            if Self.replacingBlock(in: text, with: lines) != text { outdated = true }
        case .profilePatches(let profiles, let lines):
            let texts = Self.profilePatchFiles(in: profiles).map { (try? String(contentsOf: $0, encoding: .utf8)) ?? "" }
            guard texts.contains(where: { $0.contains(Self.blockStart) }) else { return .notInstalled }
            if texts.contains(where: { Self.addingPatch(in: $0, lines: lines) != $0 }) { outdated = true }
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
        case .hookScript(let agent, _, let env): try Self.runHookScript("install", agent, env: env)
        case .textBlock(let file, let lines): try Self.edit(file) { Self.replacingBlock(in: $0, with: lines) }
        case .profilePatches(let profiles, let lines):
            let patches = Self.profilePatchFiles(in: profiles)
            guard !patches.isEmpty else {
                throw Failure(message: "DeepSeek Harness has no profile yet: run dsh once, then install again.")
            }
            for patch in patches { try Self.edit(patch) { Self.addingPatch(in: $0, lines: lines) } }
        }
    }

    func remove() throws {
        switch hookup {
        case .none: break
        case .hookScript(let agent, _, let env): try Self.runHookScript("remove", agent, env: env)
        case .textBlock(let file, _):
            if FileManager.default.fileExists(atPath: file.path) { try Self.edit(file) { Self.replacingBlock(in: $0, with: nil) } }
        case .profilePatches(let profiles, _):
            for patch in Self.profilePatchFiles(in: profiles) { try Self.edit(patch) { Self.removingPatch(in: $0) } }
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
    private static func runHookScript(_ action: String, _ agent: String, env: [String: String]) throws {
        let process = Process()
        // The agent's own variable, when its folder isn't the usual one, so the script edits the right settings.
        if !env.isEmpty { process.environment = ProcessInfo.processInfo.environment.merging(env) { _, new in new } }
        #if os(Windows) && TOKENMETER_SERVICE
        // Python's launcher on Windows is `py`, found the way a console would find it.
        process.executableURL = URL(fileURLWithPath: LinuxSystem.command("cmd.exe"))
        process.arguments = ["/d", "/c", "py", "-3", hookScript.path, action, agent]
        #else
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", hookScript.path, action, agent]
        #endif
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        do { try process.run() } catch {
            throw Failure(message: "Couldn't run python3, which the hooks need: \(error.localizedDescription)")
        }
        let output = errors.fileHandleForReading.readDataToEndOfFile()
        try? errors.fileHandleForReading.close()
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

    /// The patch file of each profile folder under `profiles`: those dsh has made, and so will read.
    static func profilePatchFiles(in profiles: URL) -> [URL] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: profiles, includingPropertiesForKeys: nil)) ?? []
        return folders.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("package.json").path) }
            .map { $0.appendingPathComponent("cordis.patch.yml") }
            .sorted { $0.path < $1.path }
    }

    /// A patch list with the marked entries in it. dsh writes a new profile's list as `[]`, which can't take more
    /// entries below it, so an empty list loses that line.
    static func addingPatch(in text: String, lines: String) -> String {
        let rest = replacingBlock(in: text, with: nil)
        let entries = rest.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
        var base = rest
        if entries.count == 1, entries[0].trimmingCharacters(in: .whitespaces) == "[]" {
            base = rest.split(separator: "\n", omittingEmptySubsequences: false)
                .filter { $0.trimmingCharacters(in: .whitespaces) != "[]" }.joined(separator: "\n")
        }
        return replacingBlock(in: base, with: lines)
    }

    /// The patch list without the marked entries; an empty list goes back to `[]`.
    static func removingPatch(in text: String) -> String {
        let rest = replacingBlock(in: text, with: nil)
        let entries = rest.split(separator: "\n").filter {
            let line = $0.trimmingCharacters(in: .whitespaces)
            return !line.isEmpty && !line.hasPrefix("#")
        }
        guard entries.isEmpty, text.contains(blockStart) else { return rest }
        return (rest.hasSuffix("\n") || rest.isEmpty ? rest : rest + "\n") + "[]\n"
    }

    private static func edit(_ file: URL, _ change: (String) -> String) throws {
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try change(text).write(to: file, atomically: true, encoding: .utf8)
    }
}

#if canImport(SwiftUI) && !TOKENMETER_SERVICE
/// Settings for coding agents: install or remove each agent's reporter, set up an agent this Mac can't find (in
/// another folder, a Docker container, a VM or on another computer), and where reports are written.
struct AgentSettings: View {
    /// Bumped after an install or removal, to read the files' state again.
    @State private var refresh = 0
    @State private var setup: AgentSetupTarget?
    @State private var showMissing = false
    @ObservedObject private var elsewhere = ElsewhereStore.shared
    @ObservedObject private var fleet = FleetStore.shared
    @ObservedObject private var store = AppStore.shared

    var body: some View {
        let reporters = AgentReporter.all
        let here = reporters.filter { $0.state != .agentMissing }
        let missing = reporters.filter { $0.state == .agentMissing }
        let titles = Dictionary(reporters.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        Form {
            Section {
                if here.isEmpty {
                    Text("No coding agent was found in its usual folder. Set one up below.").foregroundStyle(.secondary)
                }
                ForEach(here) { reporter in hereRow(reporter) }
                Button("Connect an Agent…") {
                    setup = AgentSetupTarget(agent: here.first?.id ?? reporters.first?.id ?? "claude-code", place: .here)
                }
                .buttonStyle(.borderedProminent)
            } header: {
                Text("On This Mac")
            } footer: {
                Text("A reporter is a small extension or a set of hooks that tells Tokenmeter about each request the agent makes: the server, the model, the tokens and the time it took. Tokenmeter then counts those tokens under the agent's name and shows its requests on the Monitor and Sessions pages. Prompts and replies are never written. Hooks run python3. Restart the agent after installing.")
            }
            Section {
                TimelineView(.periodic(from: .now, by: 5)) { context in
                    VStack(alignment: .leading, spacing: 10) {
                        let everywhere = ElsewhereStore.everywhere()
                        if everywhere.isEmpty {
                            Text("Agents in a Docker container, a VM or on another computer show here once they are set up, with those that report to the other machines of the mesh.")
                                .font(.sized(.caption)).foregroundStyle(.secondary)
                        }
                        ForEach(everywhere) { agent in
                            elsewhereRow(agent, title: titles[agent.agent] ?? agent.agent, now: context.date)
                        }
                    }
                }
                Button("Connect an Agent Elsewhere…") {
                    setup = AgentSetupTarget(agent: here.first?.id ?? reporters.first?.id ?? "claude-code", place: .docker)
                }
            } header: {
                Text("Elsewhere")
            }
            if !missing.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $showMissing) {
                        ForEach(missing) { reporter in
                            LabeledContent {
                                Button("Set Up…") { setup = AgentSetupTarget(agent: reporter.id, place: .folder) }
                            } label: {
                                Text(reporter.title)
                                Text("Looked in " + tilde(reporter.home.path)).font(.sized(.caption)).foregroundStyle(.secondary)
                            }
                        }
                    } label: {
                        Text("Not Found on This Mac · \(missing.count)")
                    }
                } footer: {
                    Text("An agent counts as found when its usual folder is there. Set Up… points Tokenmeter at another folder, or installs the reporter in a Docker container or a VM.")
                }
            }
            Section {
                LabeledContent("Reports Folder") {
                    HStack(spacing: 8) {
                        Text(tilde(AgentReportStore.folder.path)).foregroundStyle(.secondary).textSelection(.enabled)
                        Button("Show in Finder") {
                            try? FileManager.default.createDirectory(at: AgentReportStore.folder, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(AgentReportStore.folder)
                        }
                    }
                }
            } footer: {
                Text("Any agent or script can report by adding lines to a file in this folder. The format is described in agents/README.md of the Tokenmeter repository.")
            }
        }
        .formStyle(.grouped).scrollContentBackground(.hidden)
        .id(refresh)
        .sheet(item: $setup) { target in
            AgentSetupSheet(target: target) { refresh += 1 }
        }
        // Connect an Agent asked for from Welcome or the command palette.
        .onAppear(perform: takeConnectAsk)
        .onChange(of: store.connectAgentAsked) { takeConnectAsk() }
    }

    private func takeConnectAsk() {
        guard store.connectAgentAsked else { return }
        store.connectAgentAsked = false
        let place: AgentSetupTarget.Place = store.connectAgentPlace == "docker" ? .docker : store.connectAgentPlace == "remote" ? .remote : .here
        store.connectAgentPlace = ""
        let reporters = AgentReporter.all
        let here = reporters.filter { $0.state != .agentMissing }
        setup = AgentSetupTarget(agent: here.first?.id ?? reporters.first?.id ?? "claude-code", place: place)
    }

    @ViewBuilder private func hereRow(_ reporter: AgentReporter) -> some View {
        let state = reporter.state
        LabeledContent {
            HStack(spacing: 8) {
                switch state {
                case .agentMissing:
                    EmptyView()
                case .notInstalled:
                    Button("Install") { run { try reporter.install() } }
                case .outdated:
                    Button("Update") { run { try reporter.install() } }
                    Button("Remove") { run { try reporter.remove() } }
                case .installed:
                    Label("Reporting", systemImage: "checkmark.circle.fill").foregroundStyle(Tone.green)
                    Button("Remove") { run { try reporter.remove() } }
                }
                Menu {
                    Button("Choose Another Folder…") { setup = AgentSetupTarget(agent: reporter.id, place: .folder) }
                    if reporter.location == .chosen {
                        Button("Use the Usual Folder") { AgentFolders.choose(nil, for: reporter.id); refresh += 1 }
                    }
                    Button("Set Up in a Docker Container…") { setup = AgentSetupTarget(agent: reporter.id, place: .docker) }
                    Button("Set Up on a VM or Another Computer…") { setup = AgentSetupTarget(agent: reporter.id, place: .remote) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
        } label: {
            Text(reporter.title)
            Text(reporter.coverage).font(.sized(.caption)).foregroundStyle(.secondary)
            Text(tilde(reporter.file.path)).font(.sized(.caption)).foregroundStyle(.secondary)
            switch reporter.location {
            case .chosen: Text("In the folder you chose").font(.sized(.caption)).foregroundStyle(.secondary)
            case .variable: Text("Found through \(AgentFolders.variables[reporter.id] ?? "its variable")").font(.sized(.caption)).foregroundStyle(.secondary)
            case .usual: EmptyView()
            }
            if state == .installed, let after = reporter.afterInstall {
                Text(after).font(.sized(.caption)).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func elsewhereRow(_ agent: ElsewhereAgent, title: String, now: Date) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text("\(agent.placeTitle) \(agent.machine)\(agent.via.map { " · reports to \($0)" } ?? "") · \(agent.status(now: now))")
                    .font(.sized(.caption)).foregroundStyle(.secondary)
            }
            Spacer()
            AgentPill(text: agent.placePill, color: Tone.violet)
            if agent.reporting {
                AgentPill(text: "Reporting", color: Tone.green)
            } else {
                AgentPill(text: "Waiting", color: Tone.amber)
            }
            if agent.via == nil {
                Button("Forget") { elsewhere.forget(agent.id) }
                    .help("Takes it off this list. Run setup.py remove there to stop it reporting.")
            }
        }
    }

    private func tilde(_ path: String) -> String { path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }

    private func run(_ action: () throws -> Void) {
        do { try action() } catch { AppStore.shared.errorMessage = error.localizedDescription }
        refresh += 1
    }
}

/// A small coloured label, such as "Docker" or "Reporting".
private struct AgentPill: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.sized(.caption))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }
}

/// Which agent the Set Up sheet opens on, and where it says the agent runs.
struct AgentSetupTarget: Identifiable {
    enum Place: String, CaseIterable, Identifiable {
        case here, folder, docker, remote
        var id: String { rawValue }
        var title: String {
            switch self {
            case .here: return "On This Mac"
            case .folder: return "In Another Folder"
            case .docker: return "In a Docker Container"
            case .remote: return "In a VM or on Another Computer"
            }
        }
        /// Where the agent calls the model from: another folder is still this Mac.
        var connect: AgentConnect.Place {
            switch self {
            case .here, .folder: return .here
            case .docker: return .docker
            case .remote: return .remote
            }
        }
    }
    var agent: String
    var place: Place
    var id: String { agent + "/" + place.rawValue }
}

/// Connect an Agent: the model's address from where the agent runs (inside a container 127.0.0.1 is the container
/// itself), the reporter that tells Tokenmeter who is calling (on this Mac, in another folder, in a Docker container
/// that shares Tokenmeter's folder, or over the network from a VM), and live checks that turn green as each part
/// arrives. Nothing is sent to test it.
struct AgentSetupSheet: View {
    @State private var agentID: String
    @State private var place: AgentSetupTarget.Place
    @State private var folder = ""
    @State private var name = ""
    @State private var message = ""
    @State private var failed = false
    @State private var opened = Date()
    @State private var accepting = false
    @State private var addresses: [String] = []
    @State private var address = ""
    @State private var key = ""
    @State private var serverID = ""
    @State private var watch = AgentConnect.Watch(opened: Date())
    @State private var openedProxy: (id: String, created: Bool)?
    @State private var proxyProblem = ""
    @ObservedObject private var elsewhere = ElsewhereStore.shared
    @ObservedObject private var endpoint = StatusEndpoint.shared
    @ObservedObject private var monitor = EngineMonitor.shared
    @ObservedObject private var proxies = ProxyStore.shared
    @Environment(\.dismiss) private var dismiss
    let changed: () -> Void

    init(target: AgentSetupTarget, changed: @escaping () -> Void) {
        _agentID = State(initialValue: target.agent)
        _place = State(initialValue: target.place)
        self.changed = changed
    }

    private var reporter: AgentReporter? { AgentReporter.all.first { $0.id == agentID } }
    private var title: String { reporter?.title ?? agentID }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Connect an Agent").font(.sized(.title3).bold())
                Picker("", selection: $agentID) {
                    ForEach(AgentReporter.all) { Text($0.title).tag($0.id) }
                }
                .labelsHidden().fixedSize()
            }
            Text("One place for everything an agent needs: an address to call the model at, and a way to tell Tokenmeter who is calling.")
                .font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("Where does \(title) run?").font(.sized(.headline))
            Picker("", selection: $place) {
                ForEach(AgentSetupTarget.Place.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 16) {
                    modelStep
                    Divider()
                    Text("Let it report who is calling").font(.sized(.headline))
                    placeSteps
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                liveCheck.frame(width: 290)
            }
            Divider()
            HStack {
                Text("Can't install anything there? An agent can also write the report lines itself; agents/README.md describes them.")
                    .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 940)
        // The sheet's window is sized once, from the size the view asks for when it is first shown. Without a
        // definite height the wrapping lines asked for less than they need, and on a Mac the first sheet came
        // up narrower than its content, cutting both edges off. Fixing the height to what the lines need at
        // this width gives the window one exact size from the start.
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            load()
            try? AgentKit.write()
            accepting = AgentNetwork.accepting && endpointOpen
            addresses = AgentNetwork.addresses()
            if address.isEmpty || !addresses.contains(address) { address = addresses.first ?? "" }
        }
        .onChange(of: agentID) { load() }
    }

    @ViewBuilder private var placeSteps: some View {
        switch place {
        case .here: hereSteps
        case .folder: folderSteps
        case .docker: dockerSteps
        case .remote: remoteSteps
        }
    }

    // MARK: The model's address

    private var servers: [AgentConnect.Server] {
        _ = monitor.servers
        return AgentConnect.servers()
    }

    private var server: AgentConnect.Server? {
        let list: [AgentConnect.Server] = servers
        return list.first { $0.id == serverID } ?? list.first
    }

    private var modelAddress: AgentConnect.Address? {
        guard let server else { return nil }
        return AgentConnect.address(place: place.connect, port: server.port, reach: server.reach, proxyPort: server.proxyPort,
                                    proxyOpen: server.proxyOpen, addresses: AgentNetwork.addresses().filter { $0.first?.isNumber ?? false }, mac: true)
    }

    @ViewBuilder private var modelStep: some View {
        Text("Point the agent at the model").font(.sized(.headline))
        if servers.isEmpty {
            Text("No model server is running on this Mac. Start one, and its address shows here.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            if servers.count > 1 {
                Picker("Model", selection: Binding(get: { server?.id ?? "" }, set: { serverID = $0 })) {
                    ForEach(servers, id: \.id) { Text($0.title).tag($0.id) }
                }
            }
            if let address = modelAddress {
                addressLines(address)
            }
            if place == .remote, let server, !server.proxyOpen {
                Button("Open an Engine Proxy to Other Computers") { openToGuests(server.port) }
                    .help("Tokenmeter's Engine Proxy passes requests on to the model and answers the network, for a model that answers this Mac only.")
            }
            if openedProxy != nil {
                HStack {
                    Text("Tokenmeter's Engine Proxy now passes requests on to the model and answers other computers (it was this Mac only).")
                        .font(.sized(.caption)).foregroundStyle(Tone.green).fixedSize(horizontal: false, vertical: true)
                    Button("Undo") { undoOpen() }
                }
            }
            if !proxyProblem.isEmpty {
                Text(proxyProblem).font(.sized(.caption)).foregroundStyle(Tone.red)
            }
        }
    }

    @ViewBuilder private func addressLines(_ address: AgentConnect.Address) -> some View {
        if !address.url.isEmpty {
            Text(place == .docker ? "In the container, use this as the model's address:" : place == .remote ? "There, use this as the model's address:" : "Use this as the model's address (the base URL):")
            CopyLine(text: address.url)
        }
        ForEach(address.alternatives, id: \.self) { CopyLine(text: $0) }
        Text(address.note).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func openToGuests(_ port: Int) {
        if let opened = AgentConnect.openToGuests(port: port) {
            openedProxy = opened
            proxyProblem = ""
        } else {
            proxyProblem = "No free port was found for an Engine Proxy in front of that model."
        }
    }

    private func undoOpen() {
        guard let openedProxy else { return }
        AgentConnect.undoOpen(id: openedProxy.id, created: openedProxy.created)
        self.openedProxy = nil
    }

    // MARK: Live checks

    private func checks(now: Date) -> [AgentConnect.Check] {
        guard let server else { return [] }
        let connect: AgentConnect.Place = place.connect
        let snapshot: ServerSnapshot? = monitor.servers.first { $0.id == server.id }
        let reached: Bool = snapshot.map { watch.reached($0) } ?? false
        var peer: (address: String, time: Date)?
        if connect != .here, let proxyPort = server.proxyPort, let heard = proxies.peers[proxyPort], heard.time >= watch.opened { peer = heard }
        let installed: Bool = reporter.map { $0.state == .installed || $0.state == .outdated } ?? false
        var hello: (machine: String, time: Date)?
        if connect != .here {
            let recent: [ElsewhereAgent] = elsewhere.agents.filter { $0.agent == agentID && $0.setUp >= watch.opened.addingTimeInterval(-600) }
            if let latest = recent.max(by: { $0.setUp < $1.setUp }) { hello = (latest.machine, latest.setUp) }
        }
        let named: Date? = AgentReportStore.shared.replies.last { $0.agent == agentID && $0.time >= watch.opened }?.time
        return AgentConnect.checks(place: connect, agentTitle: title, port: server.port, reached: reached || peer != nil, peer: peer,
                                   reporterInstalled: installed, hello: hello, named: named, now: now)
    }

    @ViewBuilder private var liveCheck: some View {
        TimelineView(.periodic(from: .now, by: 2)) { context in
            let list: [AgentConnect.Check] = checks(now: context.date)
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Live Check").font(.sized(.headline))
                    if list.isEmpty {
                        Text("Starts once a model is running.").foregroundStyle(.secondary)
                    }
                    ForEach(list.indices, id: \.self) { index in
                        checkRow(list[index])
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                if let hint = AgentConnect.hint(place: place.connect, checks: list) {
                    hintBox(title: hint.title, text: hint.text)
                }
            }
        }
    }

    private func checkRow(_ check: AgentConnect.Check) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: check.done ? "checkmark" : "circle.dotted")
                .foregroundStyle(check.done ? Tone.green : Tone.amber)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(check.title).fixedSize(horizontal: false, vertical: true)
                Text(check.detail).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func hintBox(title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.sized(.headline)).foregroundStyle(Tone.amber)
            Text(text).font(.sized(.callout)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Tone.amber.opacity(0.45)))
    }

    // MARK: On this Mac

    @ViewBuilder private var hereSteps: some View {
        if let reporter, reporter.state != .agentMissing {
            switch reporter.state {
            case .installed:
                Text("The reporter is installed in \(tilde(reporter.home.path)).")
            case .outdated:
                Text("The reporter in \(tilde(reporter.home.path)) is from an older Tokenmeter.")
                Button("Update the Reporter") { installHere(reporter) }.buttonStyle(.borderedProminent)
            default:
                Text("Install the reporter in \(tilde(reporter.home.path)).")
                Button("Install the Reporter") { installHere(reporter) }.buttonStyle(.borderedProminent)
            }
            Button("It Uses Another Folder…") { place = .folder }.buttonStyle(.link)
        } else {
            Text("\(title) isn't in its usual folder on this Mac.").fixedSize(horizontal: false, vertical: true)
            Button("Choose Its Folder…") { place = .folder }
        }
        if !message.isEmpty {
            Text(message).font(.sized(.caption)).foregroundStyle(failed ? Tone.red : Tone.green).fixedSize(horizontal: false, vertical: true)
        }
        Text("Then restart \(title) and send it one prompt.").foregroundStyle(.secondary)
    }

    private func installHere(_ reporter: AgentReporter) {
        do {
            try reporter.install()
            failed = false
            message = "Installed. " + (reporter.afterInstall ?? "")
        } catch {
            failed = true
            message = error.localizedDescription
        }
        changed()
    }

    private func tilde(_ path: String) -> String { path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }

    private func load() {
        folder = reporter.map { $0.location == .usual && $0.state == .agentMissing ? "" : $0.home.path } ?? ""
        message = ""
        failed = false
    }

    // MARK: Another folder

    @ViewBuilder private var folderSteps: some View {
        SetupStep(number: 1) {
            Text(folderPrompt)
            HStack {
                TextField("Folder", text: $folder).textFieldStyle(.roundedBorder)
                    .font(.sized(.body, design: .monospaced))
                Button("Choose…") { chooseFolder() }
            }
            if let hint = folderHint {
                Text(hint).font(.sized(.caption)).foregroundStyle(.secondary)
            }
        }
        SetupStep(number: 2) {
            Text("Install the reporter there.")
            HStack {
                Button("Use This Folder and Install") { install() }
                    .buttonStyle(.borderedProminent).disabled(folder.trimmingCharacters(in: .whitespaces).isEmpty)
                if reporter?.location == .chosen {
                    Button("Use the Usual Folder") {
                        AgentFolders.choose(nil, for: agentID)
                        changed()
                        load()
                    }
                }
            }
            if !message.isEmpty {
                Text(message).font(.sized(.caption)).foregroundStyle(failed ? Tone.red : Tone.green)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        Text("Tokenmeter remembers this folder for \(title) and looks there from now on. Reports still go to ~/.tokenmeter/reports, so nothing else changes.")
            .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private var folderPrompt: String {
        let variable = AgentFolders.variables[agentID].map { " (what \($0) names)" } ?? ""
        let usual = reporter?.usualHome.map { $0.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") } ?? "its usual folder"
        return "Choose \(title)'s own folder\(variable): the one it uses instead of \(usual)."
    }

    /// What is in the folder typed, so a wrong pick shows before installing.
    private var folderHint: String? {
        let path = (folder.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        guard !path.isEmpty else { return nil }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else {
            return "There is no folder there."
        }
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
        if names.isEmpty { return "The folder is empty." }
        return "Holds " + names.prefix(4).joined(separator: ", ") + (names.count > 4 ? " and \(names.count - 4) more." : ".")
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.showsHiddenFiles = true
        panel.prompt = "Choose"
        panel.message = "Choose \(title)'s folder"
        if panel.runModal() == .OK, let url = panel.url { folder = url.path }
    }

    private func install() {
        let path = (folder.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else {
            failed = true
            message = "There is no folder at \(folder)."
            return
        }
        AgentFolders.choose(path, for: agentID)
        do {
            guard let reporter else { return }
            try reporter.install()
            failed = false
            message = "Installed. " + (reporter.afterInstall ?? "")
        } catch {
            failed = true
            message = error.localizedDescription
        }
        changed()
    }

    // MARK: Docker

    @ViewBuilder private var dockerSteps: some View {
        SetupStep(number: 1) {
            Text("Share Tokenmeter's folder with the container. Add this to `docker run`:")
            CopyLine(text: AgentKit.dockerOption)
            Text("or, in a compose file, under the service's `volumes:`")
            CopyLine(text: AgentKit.composeLine)
        }
        SetupStep(number: 2) {
            Text("Inside the container, install the reporter. It is already in the shared folder:")
            CopyLine(text: AgentKit.dockerCommand(agentID, name: name))
            HStack {
                Text("Name it").font(.sized(.caption)).foregroundStyle(.secondary)
                TextField("the container's host name", text: $name).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
            }
        }
        SetupStep(number: 3) {
            Text("Restart \(title) in the container. It shows under Elsewhere when the command has run, and turns green on its first request.")
            setupStatus
        }
        Text("No network and no port to open: the container writes to the same reports folder this app reads. Requests to host.docker.internal count as this Mac's servers. The container needs python3; run the command again when the container is made anew, or add it to the image.")
            .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: A VM or another computer

    private var endpointOpen: Bool {
        Prefs.defaults.bool(forKey: StatusEndpoint.Key.enabled) && Prefs.defaults.bool(forKey: StatusEndpoint.Key.network)
    }

    /// Takes reports from other machines (with the key), opening the status endpoint to the network for them.
    private func setAccepting(_ on: Bool) {
        AgentNetwork.accepting = on
        if on && !endpointOpen {
            Prefs.defaults.set(true, forKey: StatusEndpoint.Key.enabled)
            Prefs.defaults.set(true, forKey: StatusEndpoint.Key.network)
            endpoint.apply()
        }
        accepting = on
    }

    @ViewBuilder private var remoteSteps: some View {
        SetupStep(number: 1) {
            Toggle("Accept Agent Reports From Other Machines", isOn: Binding(get: { accepting }, set: { setAccepting($0) }))
            Text("Opens the status endpoint (port \(String(StatusEndpoint.port))) to your network. Other machines can then read its figures, and post reports only with the key in the command below.")
                .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let problem = endpoint.problem {
                PortProblemRow(problem: problem) { endpoint.use(port: $0) }
            }
        }
        SetupStep(number: 2) {
            HStack {
                Text("On the VM or computer, run this. It reaches this Mac at")
                Picker("", selection: $address) {
                    ForEach(addresses, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
            CopyLine(text: AgentNetwork.command(agentID, address: address, port: StatusEndpoint.port, name: name)).id(key)
            HStack {
                Text("Name it").font(.sized(.caption)).foregroundStyle(.secondary)
                TextField("its host name", text: $name).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                Spacer()
                Button("New Key") { key = AgentNetwork.newKey() }
                    .help("Machines set up with the old key stop being heard until they are set up again.")
            }
            Text("It downloads the reporter from this Mac, installs it, and has it send reports here instead of writing a file. Nothing else to install there; it needs python3 and curl. A VM in UTM or Parallels usually reaches the Mac at its bridge address, such as 192.168.64.1.")
                .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .disabled(!accepting)
        SetupStep(number: 3) {
            Text("Restart \(title) there. It shows under Elsewhere when the command has run, and turns green on its first request.")
            setupStatus
        }
    }

    /// Whether the setup command has run since the sheet opened, and whether the agent has reported since.
    @ViewBuilder private var setupStatus: some View {
        TimelineView(.periodic(from: .now, by: 2)) { context in
            if let agent = elsewhere.agents.filter({ $0.agent == agentID && $0.setUp >= opened.addingTimeInterval(-600) })
                .max(by: { $0.setUp < $1.setUp }) {
                AgentPill(text: "\(agent.machine): \(agent.status(now: context.date))", color: agent.reporting ? Tone.green : Tone.amber)
            } else {
                AgentPill(text: "Waiting for the setup command to run", color: Tone.amber)
            }
        }
    }
}

/// One numbered step of the Set Up sheet.
private struct SetupStep<Content: View>: View {
    let number: Int
    @ViewBuilder let content: Content
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)").font(.sized(.caption).bold())
                .frame(width: 20, height: 20)
                .background(Color.secondary.opacity(0.2), in: Circle())
            VStack(alignment: .leading, spacing: 6) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A command or line to paste somewhere else, with a Copy button.
private struct CopyLine: View {
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(text).font(.sized(.caption, design: .monospaced)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            Button("Copy") { AppStore.shared.copy(text, "Copied") }
        }
        .padding(8)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
    }
}
#endif
