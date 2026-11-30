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
    /// The member of the mesh it reports to, by that machine's name; nil when it reports to this one. Only an
    /// agent that reports here can be forgotten here.
    var via: String? = nil

    var id: String { agent + "@" + machine + (via.map { "@" + $0 } ?? "") }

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

    /// The agents that report here, then those that report to the other members of the mesh (from the history
    /// they share, so they show within the half minute it is asked for), each marked with that machine. An agent
    /// a member lists that also reports here is listed once, as this machine's.
    static func everywhere() -> [ElsewhereAgent] {
        var list = shared.agents
        let here = Set(list.map(\.id))
        let histories = FleetStore.shared.histories.values.sorted { $0.host.localizedStandardCompare($1.host) == .orderedAscending }
        for history in histories {
            for var agent in history.elsewhere ?? [] where agent.via == nil && !here.contains(agent.id) {
                agent.via = history.host
                if !list.contains(where: { $0.id == agent.id }) { list.append(agent) }
            }
        }
        return list
    }

    func forget(_ id: String) {
        if ServiceLink.isClient {
            ServiceMirror.change("POST", "/agents", json: ["action": "forget", "id": id], refresh: ["elsewhere"])
            return
        }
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

/// Agents on a VM or another computer that report over the network: they post their lines to this machine's
/// status endpoint, with a key only the setup command carries. Reports from this machine need no key.
enum AgentNetwork {
    private static let acceptKey = "agentReportsFromNetwork"
    private static let keyKey = "agentReportKey"

    /// Whether reports from other machines are taken in (with the key).
    static var accepting: Bool {
        get { Prefs.defaults.bool(forKey: acceptKey) }
        set { Prefs.defaults.set(newValue, forKey: acceptKey) }
    }

    /// The key other machines send, made the first time it is asked for.
    static var key: String {
        if let saved = Prefs.defaults.string(forKey: keyKey), saved.count >= 16 { return saved }
        return newKey()
    }

    /// Makes a new key; machines set up with the old one stop being heard until they are set up again.
    @discardableResult
    static func newKey() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        for index in bytes.indices { bytes[index] = UInt8.random(in: 0...255) }
        let key = bytes.map { String(format: "%02x", $0) }.joined()
        Prefs.defaults.set(key, forKey: keyKey)
        return key
    }

    /// The key a request carries: `Authorization: Bearer <key>`, `X-Tokenmeter-Key`, or `?key=`.
    static func key(of request: LocalRequest) -> String? {
        if let authorization = request.headers["authorization"], authorization.lowercased().hasPrefix("bearer ") {
            return String(authorization.dropFirst(7)).trimmingCharacters(in: .whitespaces)
        }
        if let key = request.headers["x-tokenmeter-key"] { return key }
        return request.query.split(separator: "&").first { $0.hasPrefix("key=") }.map { String($0.dropFirst(4)) }
    }

    /// Whether `request` may report or fetch the setup kit: always from this machine, from another only while
    /// reports are accepted and with the key.
    static func allows(_ request: LocalRequest) -> Bool {
        if request.isLocal { return true }
        guard accepting, let sent = key(of: request), !sent.isEmpty else { return false }
        // The same time whatever the key sent, so it can't be guessed a character at a time.
        let want = Array(key.utf8), got = Array(sent.utf8)
        var difference = want.count ^ got.count
        for index in want.indices { difference |= Int(want[index] ^ (index < got.count ? got[index] : 0)) }
        return difference == 0
    }

    static let refusal = LocalResponse.text("Reports from other machines need Tokenmeter's key: set the agent up again from Settings → Agents.\n", code: 403)

    /// The setup script with this machine's address (as the other machine reached it) and the key written in, so
    /// `curl … | python3 - install <agent>` needs nothing else.
    static func setupScript(for request: LocalRequest) -> LocalResponse {
        guard allows(request) else { return refusal }
        let host = request.headers["host"].flatMap { $0.isEmpty ? nil : $0 } ?? "127.0.0.1:\(StatusReport.defaultPort)"
        let server = "http://" + host
        let script = AgentReporterSources.setupScript
            .replacingOccurrences(of: "SERVER = \"\"  # written in when Tokenmeter serves this script", with: "SERVER = \(pythonString(server))")
            .replacingOccurrences(of: "KEY = \"\"  # written in when Tokenmeter serves this script", with: "KEY = \(pythonString(key))")
        return LocalResponse(type: "text/x-python; charset=utf-8", body: Data((script + "\n").utf8))
    }

    /// One file of the kit, by its path in the kit (`?file=hooks/tokenmeter_hook.py`).
    static func kitFile(for request: LocalRequest) -> LocalResponse {
        guard allows(request) else { return refusal }
        let wanted = request.query.split(separator: "&").first { $0.hasPrefix("file=") }
            .map { String($0.dropFirst(5)).removingPercentEncoding ?? "" } ?? ""
        guard let file = AgentKit.files.first(where: { $0.path == wanted }) else { return .text("No such file in the kit.\n", code: 404) }
        return LocalResponse(type: "text/plain; charset=utf-8", body: Data((file.source + "\n").utf8))
    }

    private static func pythonString(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// The command that sets agent `id` up on another machine that reaches this one at `address`.
    static func command(_ id: String, address: String, port: Int, name: String = "") -> String {
        let host = address.contains(":") && !address.hasPrefix("[") ? "[\(address)]" : address
        let label = name.trimmingCharacters(in: .whitespaces)
        return "curl -fsS 'http://\(host):\(port)/agents/setup.py?key=\(key)' | python3 - install \(id)"
            + (label.isEmpty ? "" : " --name \(AgentKit.quoted(label))")
    }

    /// Addresses another machine may reach this one at: its network addresses (a VM's bridge among them), then its name.
    static func addresses() -> [String] {
        var found: [String] = []
        for address in HostCalls.addresses() where !address.isV6 {
            let text = address.text
            if !text.hasPrefix("127.") && !text.hasPrefix("169.254.") && !found.contains(text) { found.append(text) }
        }
        // Wi-Fi and Ethernet's private ranges first; a VM bridge or Docker's network after.
        func rank(_ address: String) -> Int {
            if address.hasPrefix("192.168.") && !address.hasPrefix("192.168.64.") { return 0 }
            if address.hasPrefix("10.") { return 1 }
            if address.hasPrefix("172.17.") || address.hasPrefix("172.18.") { return 3 }
            return 2
        }
        found.sort { (rank($0), $0) < (rank($1), $1) }
        let name = HostCalls.hostName()
        if !name.isEmpty {
            let short = name.split(separator: ".").first.map(String.init) ?? name
            #if os(macOS)
            if !short.isEmpty { found.append(short + ".local") }
            #else
            if !short.isEmpty { found.append(short) }
            #endif
        }
        return found
    }
}

// MARK: Shown from the background service

extension ElsewhereStore: MirroredStore {
    struct Mirror: Codable { var agents: [ElsewhereAgent] }

    func mirror(since: Double?) -> Mirror { Mirror(agents: agents) }

    func adopt(_ mirror: Mirror) -> Double? {
        if agents != mirror.agents { agents = mirror.agents }
        return nil
    }
}
