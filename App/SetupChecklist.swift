import Foundation

/// Welcome: the page a new install opens on. It says what Tokenmeter is for (a service on every machine that
/// runs models or agents, and a window that shows them all) and lists the five things that make it useful, each
/// ticking itself off once it is true, with a button that goes to where it is done. The service answers it as
/// `GET /setup` for the KDE window and the Mac app; a Mac app doing the work itself builds it in process. Gizmo
/// says what to do next. It took over the Getting set up card that was at the top of the Monitor.
///
/// Welcome goes away two ways: Close, which Settings can undo, or by itself once all five are done. It stays
/// gone after that, even if a step comes undone later (a server stopping, say), unless Settings brings it back;
/// brought back by hand, it stays until closed again.
enum SetupChecklist {
    enum Platform { case mac, linux }

    struct Step: Codable, Equatable, Identifiable {
        /// "login", "servers", "machines", "agent" or "alerts".
        let id: String
        /// The part of Welcome it stands under: "This machine", "Your other machines", "Who is calling", "Alerts".
        let section: String
        let title: String
        let detail: String
        let done: Bool
        /// The button's title and what it does: "login", "add-engine", "connect-agent", "page:mesh",
        /// "settings:alerts" (the same actions as the command palette's, see `CommandPalette.Item.action`).
        /// An empty button means none.
        let button: String
        let action: String
        /// Lit in the accent colour: the first open step's button.
        let primary: Bool
    }

    struct Answer: Codable, Equatable {
        /// What Tokenmeter is for, said at the top of Welcome.
        let headline: String
        let intro: String
        let steps: [Step]
        let done: Int
        let total: Int
        let complete: Bool
        /// Closed with its button, gone by itself once complete, and whether it is shown now (neither,
        /// or brought back by hand).
        let hidden: Bool
        let finished: Bool
        let shown: Bool
        /// Gizmo's line under the steps.
        let gizmo: String
    }

    /// What the steps are worked out from.
    struct Inputs {
        var platform: Platform
        /// Whether the service (Linux) or the app (Mac) starts at login.
        var startsAtLogin: Bool
        /// Servers up now: the engine, where it listens, and the machine for another machine's ("" for this one).
        var servers: [(engine: String, port: Int, machine: String)] = []
        /// Engines saved under Engines, for when none is running now.
        var savedEngines: [String] = []
        /// Coding agents with their reporter installed on this machine, and set up elsewhere (with where).
        var reporters: [String] = []
        var elsewhere: [String] = []
        /// Whether any agent report came in, and the proxies' ports.
        var reportsSeen = false
        var proxies: [Int] = []
        /// The other machines of the mesh, by name, and whether each answers.
        var machines: [(name: String, online: Bool)] = []
        /// Machines waiting to be let into the mesh, and Tokenmeter services heard on the network that are in
        /// no mesh with this one, by name.
        var asking: [String] = []
        var found: [String] = []
        /// The alerts switched on, as Settings titles them.
        var alerts: [String] = []
    }

    static let headline = "One Tokenmeter on every machine, one window for all of them"
    static func intro(_ platform: Platform) -> String {
        "Tokenmeter's service runs on each machine that serves models or runs coding agents: it counts tokens, times requests and watches the hardware there. "
            + "The machines form a mesh, and this window, on any of them, shows them all. So put the service on every inference server and wherever agents run, starting with "
            + (platform == .mac ? "this Mac." : "this computer.")
    }

    static let hiddenKey = "setupHidden"
    static let finishedKey = "setupFinished"
    static let keptKey = "setupKept"

    static func steps(_ inputs: Inputs) -> [Step] {
        var steps: [Step] = []
        let mac = inputs.platform == .mac
        let here = mac ? "this Mac" : "this computer"
        func add(_ id: String, _ section: String, _ title: String, _ detail: String, done: Bool, button: String = "", action: String = "") {
            steps.append(Step(id: id, section: section, title: title, detail: detail, done: done, button: button, action: action, primary: false))
        }

        // 1. The watcher keeps watching after a restart.
        let machine = mac ? "This Mac" : "This computer"
        if mac {
            if inputs.startsAtLogin {
                add("login", machine, "Tokenmeter opens at login", "It keeps watching from the menu bar when its window is closed", done: true)
            } else {
                add("login", machine, "Open Tokenmeter at login", "It only watches while it is open, so after a restart nothing is counted until you open it",
                    done: false, button: "Open at Login", action: "login")
            }
        } else if inputs.startsAtLogin {
            add("login", machine, "The service is running and starts at login", "It keeps counting when this window is closed", done: true)
        } else {
            add("login", machine, "The service is running, but not at login", "After a restart nothing is counted until it is started again",
                done: false, button: "Start at Login", action: "login")
        }

        // 2. Servers found.
        if !inputs.servers.isEmpty {
            let count = inputs.servers.count
            let named = inputs.servers.prefix(3).map { server in
                server.machine.isEmpty ? "\(server.engine) on port \(server.port)" : "\(server.engine) on \(server.machine)"
            }
            let more = count > 3 ? ", and \(count - 3) more" : ""
            add("servers", machine, count == 1 ? "1 server found" : "\(count) servers found", named.joined(separator: ", ") + more, done: true,
                button: "Add One on Another Port", action: "add-engine")
        } else if !inputs.savedEngines.isEmpty {
            let count = inputs.savedEngines.count
            add("servers", machine, count == 1 ? "1 server saved" : "\(count) servers saved",
                inputs.savedEngines.prefix(3).joined(separator: ", ") + ", not running now", done: true,
                button: "Add One on Another Port", action: "add-engine")
        } else {
            add("servers", machine, "Find your servers", "Start one on its usual port and it shows up by itself, or add one on another port",
                done: false, button: "Add a Server", action: "add-engine")
        }

        // 3. The other machines: in the mesh, wanting in, heard on the network, or none yet.
        let others = "Your other machines"
        if !inputs.machines.isEmpty {
            let names = inputs.machines.prefix(4).map { $0.online ? $0.name : $0.name + " (not answering)" }
            let more = inputs.machines.count > 4 ? ", and \(inputs.machines.count - 4) more" : ""
            let waiting = inputs.asking.isEmpty ? "" : ". " + list(Array(inputs.asking.prefix(3))) + (inputs.asking.count == 1 ? " wants to join" : " want to join")
            add("machines", others, inputs.machines.count == 1 ? "1 other machine in the mesh" : "\(inputs.machines.count) other machines in the mesh",
                names.joined(separator: ", ") + more + waiting, done: true, button: "Open Mesh", action: "page:mesh")
        } else if !inputs.asking.isEmpty {
            add("machines", others, list(Array(inputs.asking.prefix(3))) + (inputs.asking.count == 1 ? " wants to join" : " want to join"),
                "Allow it once and each machine shows the other's servers", done: false, button: "Open Mesh", action: "page:mesh")
        } else if !inputs.found.isEmpty {
            let count = inputs.found.count
            let more = count > 3 ? ", and \(count - 3) more" : ""
            add("machines", others, count == 1 ? "1 machine running Tokenmeter found on this network" : "\(count) machines running Tokenmeter found on this network",
                inputs.found.prefix(3).joined(separator: ", ") + more + ". Add \(count == 1 ? "it" : "them") and \(count == 1 ? "its" : "their") servers show beside \(here)'s",
                done: false, button: count == 1 ? "Add It" : "Add Them", action: "page:mesh")
        } else {
            add("machines", others, "Put Tokenmeter on your other machines",
                "Install it on every inference server and wherever agents run. On the same network they find each other; elsewhere, add one by its address",
                done: false, button: "Add a Machine", action: "page:mesh")
        }

        // 4. Who is calling them.
        var callers = inputs.reporters.map { $0 + " reports from " + here }
        callers += inputs.elsewhere.map { $0 + " reports" }
        callers += inputs.proxies.prefix(2).map { "the proxy on port \($0) names its clients" }
        if !callers.isEmpty || inputs.reportsSeen {
            add("agent", "Who is calling", "You can see who is calling them",
                callers.isEmpty ? "An agent's reports are coming in" : sentence(Array(callers.prefix(3))), done: true)
        } else {
            add("agent", "Who is calling", "See who is calling them", "Sessions and client names stay empty until an agent reports or requests pass through a proxy",
                done: false, button: "Connect an Agent", action: "connect-agent")
        }

        // 5. Alerts.
        if !inputs.alerts.isEmpty {
            let more = inputs.alerts.count > 3 ? ", and \(inputs.alerts.count - 3) more" : ""
            add("alerts", "Alerts", "Alerts chosen", inputs.alerts.prefix(3).joined(separator: ", ") + more, done: true)
        } else {
            add("alerts", "Alerts", "Choose what to be told about", "A server stopping, a machine running hot, memory pressure",
                done: false, button: "Choose Alerts", action: "settings:alerts")
        }

        // The first open step's button is the one to press next.
        if let next = steps.firstIndex(where: { !$0.done }) {
            let step = steps[next]
            steps[next] = Step(id: step.id, section: step.section, title: step.title, detail: step.detail, done: false,
                               button: step.button, action: step.action, primary: true)
        }
        return steps
    }

    /// Gizmo's line: what was found, and the next thing to do.
    static func gizmoLine(_ steps: [Step], servers: Int) -> String {
        let found = servers == 0 ? "" : (servers == 1 ? "One server found. " : "\(words(servers)) servers found. ")
        guard let next = steps.first(where: { !$0.done }) else { return "All set. You'll find me on the Monitor and in the Machine Room." }
        switch next.id {
        case "login": return found + "Have me start at login and I'll be counting before you even open this window."
        case "servers": return "No servers yet. Start one and I'll spot it on its usual port."
        case "agent": return found + "Tell me who is calling them and I can show you their sessions."
        case "machines": return found + "Got more machines? Put me on each and I'll watch them all from here."
        default: return found + "Pick what I should tap you on the shoulder about, like a server stopping."
        }
    }

    static func answer(_ inputs: Inputs, hidden: Bool, finished: Bool, kept: Bool) -> Answer {
        let steps = steps(inputs)
        let done = steps.filter(\.done).count
        let complete = done == steps.count
        let gone = finished || (complete && !kept)
        return Answer(headline: headline, intro: intro(inputs.platform), steps: steps, done: done, total: steps.count, complete: complete,
                      hidden: hidden, finished: gone, shown: !hidden && !gone, gizmo: gizmoLine(steps, servers: inputs.servers.count))
    }

    /// "a, b and c", as the names are written.
    static func list(_ parts: [String]) -> String {
        parts.count > 1 ? parts.dropLast().joined(separator: ", ") + " and " + parts.last! : parts.first ?? ""
    }

    /// "A, b and c": a list that starts a sentence.
    static func sentence(_ parts: [String]) -> String {
        guard parts.count > 1 else { return parts.first.map(capitalized) ?? "" }
        return capitalized(parts.dropLast().joined(separator: ", ") + " and " + parts.last!)
    }

    private static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    private static func words(_ n: Int) -> String {
        let names = ["Zero", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine"]
        return n < names.count ? names[n] : String(n)
    }
}

// MARK: - From the running app or service

extension SetupChecklist {
    /// The alerts as Settings titles them, by their setting.
    static let alertTitles: [(AlertCenter.Key, String)] = [
        (.serverDown, "A server stopping"), (.memoryPressure, "memory pressure"), (.swapGrowth, "swap growing"),
        (.tooHot, "a machine running hot"), (.diskFull, "a disk nearly full"), (.machineOffline, "a machine not answering"),
        (.insights, "Insights findings"), (.forecasts, "trusted forecasts"),
    ]

    @MainActor static func inputs(platform: Platform, startsAtLogin: Bool, found: [String] = []) -> Inputs {
        var inputs = Inputs(platform: platform, startsAtLogin: startsAtLogin)
        inputs.found = found
        inputs.asking = MeshStore.shared.state.requests.filter { $0.isOpen(at: Date().timeIntervalSince1970) }.map(\.name)
        let monitor = EngineMonitor.shared
        let fleet = FleetStore.shared
        inputs.servers = monitor.servers.filter(\.isUp).map { (engine: $0.engine, port: $0.port, machine: "") }
            + fleet.remoteCards.filter { $0.server.isUp }.map { (engine: $0.server.engine, port: $0.server.port, machine: $0.machineName) }
        inputs.savedEngines = EngineConfigStore.shared.engines.map(\.name)
        let reporters = AgentReporter.all
        let titles = Dictionary(reporters.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        inputs.reporters = reporters.filter { $0.state == .installed || $0.state == .outdated }.map(\.title)
        inputs.elsewhere = ElsewhereStore.shared.agents.map { "\(titles[$0.agent] ?? $0.agent) in \($0.machine)" }
        inputs.reportsSeen = !AgentReportStore.shared.replies.isEmpty || !AgentReportStore.shared.waiting.isEmpty
        inputs.proxies = ProxyStore.shared.routes.map(\.listenPort)
        inputs.machines = fleet.peers.map { (name: $0.report?.host ?? $0.address, online: $0.isOnline) }
        let defaults = Prefs.defaults
        let on = alertTitles.filter { defaults.bool(forKey: $0.0.rawValue) }.map(\.1)
        inputs.alerts = on.enumerated().map { $0.offset == 0 ? $0.element.prefix(1).uppercased() + $0.element.dropFirst() : $0.element }
        return inputs
    }

    /// Welcome as it stands, noting that it finished the first time all five are done. `found` names the
    /// Tokenmeter services heard on the network, which only the service knows.
    @MainActor static func current(platform: Platform, startsAtLogin: Bool, found: [String] = []) -> Answer {
        let defaults = Prefs.defaults
        let kept = defaults.bool(forKey: keptKey)
        var answer = answer(inputs(platform: platform, startsAtLogin: startsAtLogin, found: found), hidden: defaults.bool(forKey: hiddenKey),
                            finished: defaults.bool(forKey: finishedKey), kept: kept)
        if answer.complete && !kept && !defaults.bool(forKey: finishedKey) {
            defaults.set(true, forKey: finishedKey)
            answer = Answer(headline: answer.headline, intro: answer.intro, steps: answer.steps, done: answer.done, total: answer.total, complete: true, hidden: answer.hidden,
                            finished: true, shown: false, gizmo: answer.gizmo)
        }
        return answer
    }

    /// Close it (from its button or Settings) or bring it back (from Settings or the command palette). Brought back,
    /// it stays even once complete, until hidden again.
    static func show(_ on: Bool) {
        let defaults = Prefs.defaults
        defaults.set(!on, forKey: hiddenKey)
        defaults.set(on, forKey: keptKey)
        if on { defaults.set(false, forKey: finishedKey) }
    }
}
