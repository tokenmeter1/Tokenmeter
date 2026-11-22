import Foundation

/// "Getting set up": the card at the top of the Monitor with the five things that make Tokenmeter useful, each
/// ticking itself off once it is true, and a button that goes to where it is done. The Mac app builds it in
/// process; the Linux service answers it as `GET /setup` for the KDE window. Gizmo says what to do next.
///
/// The card goes away two ways: Hide, which Settings can undo, or by itself once all five are done. It stays
/// gone after that, even if a step comes undone later (a server stopping, say), unless Settings brings it back;
/// brought back by hand, it stays until hidden again.
enum SetupChecklist {
    enum Platform { case mac, linux }

    struct Step: Encodable, Equatable, Identifiable {
        /// "login", "servers", "agent", "machines" or "alerts".
        let id: String
        let title: String
        let detail: String
        let done: Bool
        /// The button's title and what it does: "login", "add-engine", "connect-agent", "settings:machines",
        /// "settings:alerts" (the same actions as the command palette's, see `CommandPalette.Item.action`).
        /// An empty button means none.
        let button: String
        let action: String
        /// Lit in the accent colour: the first open step's button.
        let primary: Bool
    }

    struct Answer: Encodable, Equatable {
        let steps: [Step]
        let done: Int
        let total: Int
        let complete: Bool
        /// Hidden with its Hide button, gone by itself once complete, and whether it is shown now (neither,
        /// or brought back by hand).
        let hidden: Bool
        let finished: Bool
        let shown: Bool
        /// Gizmo's line under the card.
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
        /// Machines added under Other Machines, by name, and whether each answers.
        var machines: [(name: String, online: Bool)] = []
        /// The alerts switched on, as Settings titles them.
        var alerts: [String] = []
    }

    static let hiddenKey = "setupHidden"
    static let finishedKey = "setupFinished"
    static let keptKey = "setupKept"

    static func steps(_ inputs: Inputs) -> [Step] {
        var steps: [Step] = []
        let mac = inputs.platform == .mac
        let here = mac ? "this Mac" : "this computer"

        // 1. The watcher keeps watching after a restart.
        if mac {
            steps.append(inputs.startsAtLogin
                ? Step(id: "login", title: "Tokenmeter opens at login", detail: "It keeps watching from the menu bar when its window is closed",
                       done: true, button: "", action: "", primary: false)
                : Step(id: "login", title: "Open Tokenmeter at login",
                       detail: "It only watches while it is open, so after a restart nothing is counted until you open it",
                       done: false, button: "Open at Login", action: "login", primary: false))
        } else {
            steps.append(inputs.startsAtLogin
                ? Step(id: "login", title: "The service is running and starts at login", detail: "It keeps counting when this window is closed",
                       done: true, button: "", action: "", primary: false)
                : Step(id: "login", title: "The service is running, but not at login",
                       detail: "After a restart nothing is counted until it is started again",
                       done: false, button: "Start at Login", action: "login", primary: false))
        }

        // 2. Servers found.
        if !inputs.servers.isEmpty {
            let count = inputs.servers.count
            let named = inputs.servers.prefix(3).map { server in
                server.machine.isEmpty ? "\(server.engine) on port \(server.port)" : "\(server.engine) on \(server.machine)"
            }
            let more = count > 3 ? ", and \(count - 3) more" : ""
            steps.append(Step(id: "servers", title: count == 1 ? "1 server found" : "\(count) servers found",
                              detail: named.joined(separator: ", ") + more, done: true,
                              button: "Add One on Another Port", action: "add-engine", primary: false))
        } else if !inputs.savedEngines.isEmpty {
            let count = inputs.savedEngines.count
            steps.append(Step(id: "servers", title: count == 1 ? "1 server saved" : "\(count) servers saved",
                              detail: inputs.savedEngines.prefix(3).joined(separator: ", ") + ", not running now", done: true,
                              button: "Add One on Another Port", action: "add-engine", primary: false))
        } else {
            steps.append(Step(id: "servers", title: "Find your servers",
                              detail: "Start one on its usual port and it shows up by itself, or add one on another port or machine",
                              done: false, button: "Add a Server", action: "add-engine", primary: false))
        }

        // 3. Who is calling them.
        var callers = inputs.reporters.map { $0 + " reports from " + here }
        callers += inputs.elsewhere.map { $0 + " reports" }
        callers += inputs.proxies.prefix(2).map { "the proxy on port \($0) names its clients" }
        if !callers.isEmpty || inputs.reportsSeen {
            let detail = callers.isEmpty ? "An agent's reports are coming in" : sentence(Array(callers.prefix(3)))
            steps.append(Step(id: "agent", title: "You can see who is calling them", detail: detail, done: true,
                              button: "", action: "", primary: false))
        } else {
            steps.append(Step(id: "agent", title: "See who is calling them",
                              detail: "Sessions and client names stay empty until an agent reports or requests pass through a proxy",
                              done: false, button: "Connect an Agent", action: "connect-agent", primary: false))
        }

        // 4. Other machines.
        if !inputs.machines.isEmpty {
            let names = inputs.machines.prefix(4).map { $0.online ? $0.name : $0.name + " (not answering)" }
            steps.append(Step(id: "machines", title: inputs.machines.count == 1 ? "1 other machine added" : "\(inputs.machines.count) other machines added",
                              detail: names.joined(separator: ", "), done: true, button: "", action: "", primary: false))
        } else {
            steps.append(Step(id: "machines", title: "Add your other machines",
                              detail: "Their servers show beside \(here)'s", done: false,
                              button: "Add a Machine", action: "settings:machines", primary: false))
        }

        // 5. Alerts.
        if !inputs.alerts.isEmpty {
            let more = inputs.alerts.count > 3 ? ", and \(inputs.alerts.count - 3) more" : ""
            steps.append(Step(id: "alerts", title: "Alerts chosen", detail: inputs.alerts.prefix(3).joined(separator: ", ") + more,
                              done: true, button: "", action: "", primary: false))
        } else {
            steps.append(Step(id: "alerts", title: "Choose what to be told about",
                              detail: "A server stopping, a machine running hot, memory pressure", done: false,
                              button: "Choose Alerts", action: "settings:alerts", primary: false))
        }

        // The first open step's button is the one to press next.
        if let next = steps.firstIndex(where: { !$0.done }) {
            let step = steps[next]
            steps[next] = Step(id: step.id, title: step.title, detail: step.detail, done: false,
                               button: step.button, action: step.action, primary: true)
        }
        return steps
    }

    /// Gizmo's line: what was found, and the next thing to do.
    static func gizmoLine(_ steps: [Step], servers: Int) -> String {
        let found = servers == 0 ? "" : (servers == 1 ? "One server found. " : "\(words(servers)) servers found. ")
        guard let next = steps.first(where: { !$0.done }) else { return "All set. I'll tuck this card away now." }
        switch next.id {
        case "login": return found + "Have me start at login and I'll be counting before you even open this window."
        case "servers": return "No servers yet. Start one and I'll spot it on its usual port."
        case "agent": return found + "Tell me who is calling them and I can show you their sessions."
        case "machines": return found + "Got more machines? Add them and I'll watch their servers too."
        default: return found + "Pick what I should tap you on the shoulder about, like a server stopping."
        }
    }

    static func answer(_ inputs: Inputs, hidden: Bool, finished: Bool, kept: Bool) -> Answer {
        let steps = steps(inputs)
        let done = steps.filter(\.done).count
        let complete = done == steps.count
        let gone = finished || (complete && !kept)
        return Answer(steps: steps, done: done, total: steps.count, complete: complete, hidden: hidden, finished: gone,
                      shown: !hidden && !gone, gizmo: gizmoLine(steps, servers: inputs.servers.count))
    }

    /// "a, b and c".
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

    @MainActor static func inputs(platform: Platform, startsAtLogin: Bool) -> Inputs {
        var inputs = Inputs(platform: platform, startsAtLogin: startsAtLogin)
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

    /// The card as it stands, noting that it finished the first time all five are done.
    @MainActor static func current(platform: Platform, startsAtLogin: Bool) -> Answer {
        let defaults = Prefs.defaults
        let kept = defaults.bool(forKey: keptKey)
        var answer = answer(inputs(platform: platform, startsAtLogin: startsAtLogin), hidden: defaults.bool(forKey: hiddenKey),
                            finished: defaults.bool(forKey: finishedKey), kept: kept)
        if answer.complete && !kept && !defaults.bool(forKey: finishedKey) {
            defaults.set(true, forKey: finishedKey)
            answer = Answer(steps: answer.steps, done: answer.done, total: answer.total, complete: true, hidden: answer.hidden,
                            finished: true, shown: false, gizmo: answer.gizmo)
        }
        return answer
    }

    /// Hide (from its button or Settings) or bring it back (from Settings or the command palette). Brought back,
    /// it stays even once complete, until hidden again.
    static func show(_ on: Bool) {
        let defaults = Prefs.defaults
        defaults.set(!on, forKey: hiddenKey)
        defaults.set(on, forKey: keptKey)
        if on { defaults.set(false, forKey: finishedKey) }
    }
}
