import Foundation

/// Where a coding agent keeps its folder when it isn't the usual one in the home folder: a folder chosen in
/// Settings, or one the agent's own variable (CLAUDE_CONFIG_DIR and the like) names in the login shell.
enum AgentFolders {
    /// How an agent's folder was found.
    enum Location: String, Equatable {
        /// The usual folder, such as ~/.claude.
        case usual
        /// A folder chosen in Settings.
        case chosen
        /// The folder the agent's own variable names.
        case variable
    }

    /// The variable each agent reads its folder from, for the agents that have one.
    static let variables: [String: String] = [
        "claude-code": "CLAUDE_CONFIG_DIR", "codex": "CODEX_HOME", "copilot-cli": "COPILOT_HOME", "mistral-vibe": "VIBE_HOME",
    ]

    private static let key = "agentFolders"

    /// The folders chosen in Settings, by agent.
    static var chosen: [String: String] {
        (Prefs.defaults.dictionary(forKey: key) as? [String: String]) ?? [:]
    }

    /// Remembers `path` as agent `id`'s folder, or forgets the chosen one when it is nil or empty.
    static func choose(_ path: String?, for id: String) {
        var folders = chosen
        let path = path.map { ($0 as NSString).expandingTildeInPath }.flatMap { $0.isEmpty ? nil : $0 }
        folders[id] = path.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        Prefs.defaults.set(folders, forKey: key)
    }

    /// The folder agent `id` is in: the chosen one, else the one its variable names when that exists, else `usual`.
    static func home(for id: String, usual: URL) -> (URL, Location) {
        if let path = chosen[id] { return (URL(fileURLWithPath: path, isDirectory: true), .chosen) }
        if let name = variables[id], let path = shellValues[name], !path.isEmpty,
           FileManager.default.fileExists(atPath: path) {
            return (URL(fileURLWithPath: path, isDirectory: true), .variable)
        }
        return (usual, .usual)
    }

    // MARK: The login shell's variables

    private static let lock = NSLock()
    private static var read: [String: String] = [:]
    private static var started = false

    /// The agents' variables as this process and, once `readLoginShell` has run, the login shell set them. An app
    /// opened from the Dock or a service started by systemd doesn't get what a shell profile exports.
    static var shellValues: [String: String] {
        lock.lock(); defer { lock.unlock() }
        var values = ProcessInfo.processInfo.environment.filter { variables.values.contains($0.key) }
        values.merge(read) { own, _ in own }
        return values
    }

    /// Asks the login shell for the agents' variables, once, in the background.
    static func readLoginShell() {
        lock.lock()
        if started { lock.unlock(); return }
        started = true
        lock.unlock()
        DispatchQueue.global(qos: .utility).async {
            let found = askLoginShell()
            lock.lock(); read = found; lock.unlock()
        }
    }

    /// Runs the user's shell as an interactive login shell to print its environment, and keeps the agents'
    /// variables from it. `env` prints the same in every shell, fish included.
    private static func askLoginShell() -> [String: String] {
        #if os(macOS)
        let fallback = "/bin/zsh"
        #else
        let fallback = "/bin/bash"
        #endif
        let shell = ProcessInfo.processInfo.environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? fallback
        guard FileManager.default.isExecutableFile(atPath: shell),
              let answer = try? Kapitsa.runSync(shell, ["-ilc", "echo __tokenmeter_env__; env"], timeout: 5) else { return [:] }
        return parseEnvironment(answer.output)
    }

    /// The agents' variables in `env` output that follows the marker line.
    static func parseEnvironment(_ output: String) -> [String: String] {
        guard let marker = output.range(of: "__tokenmeter_env__\n") else { return [:] }
        var values: [String: String] = [:]
        for line in output[marker.upperBound...].split(separator: "\n") {
            guard let equals = line.firstIndex(of: "=") else { continue }
            let name = String(line[..<equals])
            if variables.values.contains(name) { values[name] = String(line[line.index(after: equals)...]) }
        }
        return values
    }
}

/// A coding agent set up somewhere this app can't look: in a Docker container, a VM or on another computer.
/// The setup script says hello when it installs a reporter there, and every report from there carries the
/// machine's name, so Settings can show that it worked.
struct ElsewhereAgent: Codable, Equatable, Identifiable {
    /// The agent's id, such as "claude-code".
    var agent: String
    /// The name the setup script gave the place: the container's or computer's host name, or one chosen.
    var machine: String
    /// "docker", "container", "vm" or "computer".
    var place: String
    var setUp: Date
    /// The last report of any kind, and the last about a model request.
    var lastReport: Date?
    var lastRequest: Date?
    /// Where the hello came from over the network, when it did.
    var address: String?

    var id: String { agent + "@" + machine }

    /// "Docker container", "VM" and so on, for a row.
    var placeTitle: String {
        switch place {
        case "docker": return "Docker container"
        case "container": return "Container"
        case "vm": return "VM"
        default: return "Computer"
        }
    }

    /// The short label of its pill.
    var placePill: String {
        switch place {
        case "docker": return "Docker"
        case "container": return "Container"
        case "vm": return "VM"
        default: return "Remote"
        }
    }

    /// "Waiting for first report", or when the last request was reported.
    func status(now: Date = Date()) -> String {
        guard let lastRequest else {
            return lastReport == nil ? "Set up; waiting for the agent's first request" : "Connected; waiting for the agent's first request"
        }
        return "Last request " + Self.ago(now.timeIntervalSince(lastRequest))
    }

    var reporting: Bool { lastRequest != nil }

    static func ago(_ seconds: TimeInterval) -> String {
        let seconds = max(0, seconds)
        if seconds < 60 { return "\(Int(seconds)) s ago" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        if seconds < 86_400 { return "\(Int(seconds / 3600)) h ago" }
        return "\(Int(seconds / 86_400)) days ago"
    }
}

/// The agents set up elsewhere, kept across restarts.
@MainActor
final class ElsewhereStore: ObservableObject {
    static let shared = ElsewhereStore()

    @Published private(set) var agents: [ElsewhereAgent] = []
    private static let key = "agentsElsewhere"
    private var lastSaved = Date.distantPast

    private init() {
        if let data = Prefs.defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([ElsewhereAgent].self, from: data) {
            agents = saved
        }
    }

    /// Takes note of a report that names its machine: a hello adds the agent, and any other report says it is
    /// still there.
    func note(_ report: AgentReport, address: String? = nil) {
        guard !report.machine.isEmpty else { return }
        var agents = self.agents
        let id = report.agent + "@" + report.machine
        var important = false
        if let index = agents.firstIndex(where: { $0.id == id }) {
            if report.event == .hello {
                agents[index].setUp = report.time
                if !report.place.isEmpty { agents[index].place = report.place }
                important = true
            }
            if report.event != .hello, agents[index].lastReport.map({ $0 < report.time }) ?? true {
                agents[index].lastReport = report.time
            }
            if report.event.isRequest, agents[index].lastRequest.map({ $0 < report.time }) ?? true {
                if agents[index].lastRequest == nil { important = true }
                agents[index].lastRequest = report.time
            }
            if let address { agents[index].address = address }
        } else {
            agents.append(ElsewhereAgent(agent: report.agent, machine: report.machine,
                                         place: report.place.isEmpty ? "computer" : report.place, setUp: report.time,
                                         lastReport: report.event == .hello ? nil : report.time,
                                         lastRequest: report.event.isRequest ? report.time : nil, address: address))
            important = true
        }
        guard agents != self.agents else { return }
        self.agents = agents.sorted { ($0.agent, $0.machine) < ($1.agent, $1.machine) }
        if important || Date().timeIntervalSince(lastSaved) > 60 { save() }
    }

    func forget(_ id: String) {
        agents.removeAll { $0.id == id }
        save()
    }

    private func save() {
        lastSaved = Date()
        if let data = try? JSONEncoder().encode(agents) { Prefs.defaults.set(data, forKey: Self.key) }
    }

    #if TESTING
    func reset() { agents = [] }
    #endif
}

/// The setup kit: every reporter and the script that installs one, kept in ~/.tokenmeter/kit so a Docker
/// container or a VM that shares Tokenmeter's folder can install a reporter for an agent that runs there.
enum AgentKit {
    /// Tokenmeter's own folder, which holds the reports and the kit.
    static var tokenmeterFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".tokenmeter", isDirectory: true)
    }

    static var folder: URL { tokenmeterFolder.appendingPathComponent("kit", isDirectory: true) }

    /// Each file of the kit by its path in the kit, which is its path under agents/ in the repository.
    static let files: [(path: String, source: String)] = [
        ("setup.py", AgentReporterSources.setupScript),
        ("hooks/tokenmeter_hook.py", AgentReporterSources.hookScript),
        ("oh-my-pi/tokenmeter.ts", AgentReporterSources.ohMyPi),
        ("pi/tokenmeter.ts", AgentReporterSources.pi),
        ("opencode/tokenmeter.ts", AgentReporterSources.openCode),
        ("openclaw/index.ts", AgentReporterSources.openClaw),
        ("openclaw/package.json", AgentReporterSources.openClawPackage),
        ("openclaw/openclaw.plugin.json", AgentReporterSources.openClawManifest),
        ("hermes/__init__.py", AgentReporterSources.hermes),
        ("hermes/plugin.yaml", AgentReporterSources.hermesManifest),
        ("deepseek-harness/tokenmeter.mjs", AgentReporterSources.deepSeekHarness),
    ]

    /// Writes the kit where it is missing or differs from this version's, and makes the reports folder, so the
    /// shared folder is ready before a container mounts it.
    static func write(to folder: URL = folder) throws {
        let manager = FileManager.default
        for file in files {
            let url = folder.appendingPathComponent(file.path)
            let text = file.source + "\n"
            if (try? String(contentsOf: url, encoding: .utf8)) == text { continue }
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        try manager.createDirectory(at: folder.deletingLastPathComponent().appendingPathComponent("reports"),
                                    withIntermediateDirectories: true)
    }

    /// Where a container sees Tokenmeter's folder.
    static let mountPoint = "/tokenmeter"

    /// The `docker run` option that shares Tokenmeter's folder.
    static var dockerOption: String { "-v \(quoted(tokenmeterFolder.path)):\(mountPoint)" }

    /// The same, as a line under `volumes:` in a compose file.
    static var composeLine: String { "- \(tokenmeterFolder.path):\(mountPoint)" }

    /// The command that installs agent `id`'s reporter inside a container that shares the folder.
    static func dockerCommand(_ id: String, name: String = "") -> String {
        let label = name.trimmingCharacters(in: .whitespaces)
        return "python3 \(mountPoint)/kit/setup.py install \(id)" + (label.isEmpty ? "" : " --name \(quoted(label))")
    }

    /// `text` quoted for a POSIX shell when it needs to be.
    static func quoted(_ text: String) -> String {
        let plain = text.allSatisfy { $0.isLetter || $0.isNumber || "/._-:@+=,".contains($0) }
        return plain && !text.isEmpty ? text : "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
