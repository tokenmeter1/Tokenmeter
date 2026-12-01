import Foundation

/// The command palette (Ctrl K on Linux, ⌘K on the Mac, or the search glass at the bottom of the sidebar): one
/// field that finds any model, machine, page, setting or action and goes there. The catalog and the matching
/// live here so both windows find the same things the same way: the Mac app asks in process, the KDE window
/// asks the Linux service (`GET /palette?q=`).
enum CommandPalette {
    enum Platform { case mac, linux }

    /// The sections, in the order results are listed.
    enum Group: String, Encodable, CaseIterable {
        case models, machines, actions, pages, figures
        var title: String {
            switch self {
            case .models: return "Models"
            case .machines: return "Machines"
            case .actions: return "Actions"
            case .pages: return "Pages and Settings"
            case .figures: return "On the Pages"
            }
        }
    }

    struct Item: Encodable, Equatable, Identifiable {
        let id: String
        let group: Group
        let title: String
        var detail = ""
        /// Words that find it besides its title and detail.
        var keywords = ""
        /// The page's number for Ctrl (⌘) 1 to 9.
        var key: Int?
        /// The dot's colour: "green" (a model answering), "blue" (loading), "grey" (stopped, a page or setting)
        /// or "violet" (an action).
        var tone = "grey"
        /// What choosing it does:
        /// - "page:<page>": a page by its id (monitor, insights, usage, performance, sessions, lab, room, gizmo,
        ///   settings, agents, engines on Linux);
        /// - "server:<machine>": a machine's server page, with its Doctor ("here", or the address it was added by);
        /// - "engine:<id>": a saved engine's Usage;
        /// - "settings:<part>": Settings, on the section that holds the part (see SettingsIndex) and scrolled to it;
        ///   "settings:agents" opens the Agents page;
        /// - "copy:<text>": copies the text;
        /// - "lab:<place>": the Tuning Lab on that server (its place key);
        /// - "drill:<id>": plays one of Gizmo's incident drills (App/Drills.swift);
        /// - "gizmo-presence:<level>": how often Gizmo speaks up on the pages (chatty, helpful, quiet, off);
        /// - "figure:<id>": a figure of App/GizmoGlossary.swift, its page opened with Gizmo pointing at it and saying what it is;
        /// - "gizmo-explain": Explain mode on the page showing (Gizmo explains whatever the pointer is on);
        /// - "setup-fix:<fix>": a button of the Setup page or of Welcome's tour (App/SetupMap.swift, `SetupMap.fix`);
        /// - "tour": Welcome, on the first step of Gizmo's tour;
        /// - "connect-agent", "add-engine", "pin-strip" (the pinned strip, shown or put away), "watch-live" (Performance with Watch live on), "login" (start at login), "setup:show" (Welcome).
        let action: String
    }

    /// A page of the sidebar, its id and its Ctrl number.
    struct Page { let id: String, title: String, keywords: String, key: Int? }

    static func pages(_ platform: Platform) -> [Page] {
        var pages = [
            Page(id: "monitor", title: "Monitor", keywords: "home live servers charts throughput", key: 1),
            Page(id: "insights", title: "Insights", keywords: "findings anomalies forecasts history visibility", key: 2),
            Page(id: "usage", title: "Usage", keywords: "tokens clients cost days", key: 3),
            Page(id: "performance", title: "Performance", keywords: "speed first token latency", key: 4),
            Page(id: "sessions", title: "Sessions", keywords: "agents timeline x-ray", key: 5),
            Page(id: "lab", title: "Tuning Lab", keywords: "experiment benchmark test settings", key: 6),
            Page(id: "room", title: "Machine Room", keywords: "campus replay topology", key: 7),
            Page(id: "gizmo", title: "Gizmo", keywords: "mascot rewards stars missions", key: 8),
            Page(id: "settings", title: "Settings", keywords: "preferences options", key: 9),
        ]
        if platform == .linux { pages.append(Page(id: "engines", title: "Engines", keywords: "saved servers ports add", key: nil)) }
        pages.append(Page(id: "agents", title: "Agents", keywords: "coding agents reporters claude codex hooks docker vm", key: nil))
        pages.append(Page(id: "models", title: "Models", keywords: "model files disk downloaded unused will it fit memory context ollama lm studio hugging face gguf", key: nil))
        pages.append(Page(id: "setup", title: "Setup", keywords: "how agents reach models tools engine proxy mcp proxy reporter ports lines improve tour", key: nil))
        pages.append(Page(id: "mesh", title: "Mesh", keywords: "other machines add machine join allow wants to join found network fleet share usage history ignore", key: nil))
        return pages
    }

    /// What the catalog is made from.
    struct Sources {
        var platform: Platform
        var models: [Model] = []
        var machines: [Machine] = []
        var engines: [Engine] = []

        struct Model {
            var model: String, engine: String
            /// "here" or the machine's address as added, and its name ("This PC", "studio").
            var machine: String, machineName: String
            /// "online", "loading" and so on.
            var status: String
            var active: Int?, slots: Int?, tps: Double?
            var apiURL: String?
            /// The Tuning Lab's id for it: this machine's servers only.
            var labPlace: String?
        }
        struct Machine { var address: String, name: String, online: Bool, servers: Int }
        struct Engine { var id: String, name: String, kind: String, address: String }
    }

    static func items(_ sources: Sources) -> [Item] {
        let mac = sources.platform == .mac
        let here = mac ? "This Mac" : "This PC"
        var items: [Item] = []

        for model in sources.models {
            var parts = ["\(model.engine) on \(model.machineName)"]
            if model.status == "online" {
                if let slots = model.slots, slots > 0 { parts.append("\(min(model.active ?? 0, slots)) of \(slots) busy") }
                if let tps = model.tps, tps >= 0.5 { parts.append(String(format: "%.0f tok/s", tps)) }
            } else {
                parts.append(model.status)
            }
            let tone = model.status == "online" ? "green" : model.status == "loading" ? "blue" : "grey"
            items.append(Item(id: "model:\(model.machine)/\(model.model)", group: .models, title: model.model,
                              detail: parts.joined(separator: " · "), keywords: model.engine, tone: tone,
                              action: "server:\(model.machine)"))
        }

        // The actions that are always there come first, so they head the list before anything is typed.
        items += [
            Item(id: "connect-agent", group: .actions, title: "Connect an Agent", detail: "see who is calling your servers",
                 keywords: "claude codex reporter docker vm sessions clients", tone: "violet", action: "connect-agent"),
            Item(id: "add-machine", group: .actions, title: "Add a Machine", detail: "Mesh", keywords: "other machines computer network fleet join",
                 tone: "violet", action: "page:mesh"),
            Item(id: "add-engine", group: .actions, title: "Add a Server on Another Port", detail: mac ? "saved engine" : "Engines",
                 keywords: "engine port address", tone: "violet", action: "add-engine"),
            Item(id: "pin-strip", group: .actions, title: "Pin a Strip Above Other Windows", detail: "speed, queue, GPU and power while you work elsewhere",
                 keywords: "pinned strip always on top float mini small window overlay hud", tone: "violet", action: "pin-strip"),
            Item(id: "watch-live", group: .actions, title: "Watch Live", detail: "answers streaming through an Engine Proxy, piece by piece",
                 keywords: "waterfall stream streaming tokens pieces live proxy", tone: "violet", action: "watch-live"),
            Item(id: "setup", group: .actions, title: "Show Welcome", detail: "what Tokenmeter is for, and getting set up",
                 keywords: "welcome getting set up setup checklist start onboarding", tone: "violet", action: "setup:show"),
            Item(id: "tour", group: .actions, title: "Take Gizmo's Tour", detail: "the reporter, the Engine Proxy and the MCP Proxy, and why",
                 keywords: "tour walkthrough how it works ports proxy reporter mcp privacy", tone: "violet", action: "tour"),
        ]
        // How often Gizmo speaks up on the pages.
        items += GizmoPresence.allCases.map { presence in
            Item(id: "gizmo-presence:\(presence.rawValue)", group: .actions, title: "Gizmo on Pages: \(presence.title)",
                 detail: presence.detail, keywords: "gizmo quiet mode mute silence popups guide mascot", tone: "violet",
                 action: "gizmo-presence:\(presence.rawValue)")
        }
        // Explain mode: Gizmo says what the figure under the pointer is (the ? key does the same).
        do {
            items.append(Item(id: "gizmo-explain", group: .actions, title: "Explain This Page",
                              detail: "Gizmo explains whatever you point at · ?",
                              keywords: "gizmo explain help what is this meaning figure point hover guide", tone: "violet", action: "gizmo-explain"))
        }
        // Gizmo's incident drills: a slow agent task on made-up machines to solve.
        items += Drills.packs.map { pack in
            Item(id: "drill:\(pack.drill.id)", group: .actions, title: "Play Drill \(pack.drill.number): \(pack.drill.title)",
                 detail: "Gizmo's incident drill · where did the time go?",
                 keywords: "drill incident practice demo tutorial gizmo slow where time went", tone: "violet", action: "drill:\(pack.drill.id)")
        }

        for model in sources.models where model.status == "online" {
            items.append(Item(id: "doctor:\(model.machine)/\(model.model)", group: .actions, title: "Why is \(model.model) slow?",
                              detail: "opens the Doctor on \(model.machineName)", keywords: "doctor diagnose", tone: "violet",
                              action: "server:\(model.machine)"))
            if let url = model.apiURL {
                items.append(Item(id: "copy:\(model.machine)/\(model.model)", group: .actions, title: "Copy the API address of \(model.model)",
                                  detail: url, keywords: "url endpoint", tone: "violet", action: "copy:\(url)"))
            }
            if let place = model.labPlace {
                items.append(Item(id: "lab:\(place)", group: .actions, title: "Test \(model.model) in the Tuning Lab",
                                  keywords: "experiment benchmark", tone: "violet", action: "lab:\(place)"))
            }
        }

        items.append(Item(id: "machine:here", group: .machines, title: here, detail: "this computer", keywords: "local",
                          tone: "green", action: "server:here"))
        for machine in sources.machines {
            let state = machine.online ? (machine.servers == 1 ? "1 server" : "\(machine.servers) servers") : "not answering"
            items.append(Item(id: "machine:\(machine.address)", group: .machines, title: machine.name,
                              detail: machine.name == machine.address ? state : "\(machine.address) · \(state)",
                              tone: machine.online ? "green" : "grey", action: "server:\(machine.address)"))
        }


        for page in pages(sources.platform) {
            items.append(Item(id: "page:\(page.id)", group: .pages, title: page.title, detail: "page", keywords: page.keywords,
                              key: page.key, action: "page:\(page.id)"))
        }
        for engine in sources.engines {
            items.append(Item(id: "engine:\(engine.id)", group: .pages, title: "Usage of \(engine.name)",
                              detail: "saved engine · \(engine.kind) at \(engine.address)", keywords: engine.name, action: "engine:\(engine.id)"))
        }
        // Every figure Gizmo can point at, found by its words ("where is first token").
        do {
            for figure in GizmoGlossary.all where !(mac && figure.page == "engines") {
                items.append(Item(id: "figure:\(figure.id)", group: .figures, title: figure.title,
                                  detail: "\(GizmoGuide.title(figure.page)) · Gizmo points at it",
                                  keywords: figure.keywords, action: "figure:\(figure.id)"))
            }
        }
        // Every setting, from the same list Settings' own search uses (SettingsIndex).
        for entry in SettingsIndex.entries(sources.platform) {
            items.append(Item(id: "settings:\(entry.part)", group: .pages, title: entry.title, detail: "Settings · \(entry.section.title)",
                              keywords: entry.keywords, action: entry.part == "login" ? "login" : "settings:\(entry.part)"))
        }
        // The KDE window has no switch for it in Settings, but can start the service at login itself.
        if !mac {
            items.append(Item(id: "settings:login", group: .pages, title: "Start the Service at Login", detail: "Settings",
                              keywords: "startup boot autostart systemd", action: "login"))
        }
        return items
    }

    /// The items that match every word typed, best first within each section, at most `perGroup` a section.
    /// Nothing typed lists a few of each in the catalog's order, and the nine numbered pages.
    static func search(_ query: String, in items: [Item], perGroup: Int = 6) -> [Item] {
        // "where is first token" looks for "first token".
        let words = Self.words(GizmoGlossary.asked(query))
        var scored: [(item: Item, score: Int, order: Int)] = []
        for (order, item) in items.enumerated() {
            if words.isEmpty {
                scored.append((item, 0, order))
            } else if let score = score(words, item) {
                scored.append((item, score, order))
            }
        }
        var results: [Item] = []
        for group in Group.allCases {
            let members = scored.filter { $0.item.group == group }
                .sorted { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
            // Before anything is typed: a few of each, and every page with its number.
            // The figures only once something is typed: there are too many to browse.
            let cap = words.isEmpty ? (group == .pages ? 9 : group == .figures ? 0 : min(perGroup, 4)) : perGroup
            results += members.prefix(cap).map(\.item)
        }
        return results
    }

    /// How well every word matches: the start of the title best, then the start of a word in it, anywhere in it,
    /// the title's initials ("mr" for Machine Room), then the detail and keywords, and last two or three letters in
    /// order in the title. Nil when a word matches nowhere.
    static func score(_ words: [String], _ item: Item) -> Int? {
        let title = item.title.lowercased()
        let titleWords = Self.words(item.title)
        let rest = (item.detail + " " + item.keywords).lowercased()
        let restWords = Self.words(item.detail + " " + item.keywords)
        var total = 0
        for word in words {
            if title.hasPrefix(word) { total += 100 }
            else if titleWords.contains(where: { $0.hasPrefix(word) }) { total += 70 }
            else if title.contains(word) { total += 50 }
            else if word.count >= 2, String(titleWords.compactMap(\.first)).hasPrefix(word) { total += 40 }
            else if restWords.contains(where: { $0.hasPrefix(word) }) { total += 25 }
            else if rest.contains(word) { total += 15 }
            else if (2...3).contains(word.count), inOrder(word, in: title) { total += 5 }
            else { return nil }
        }
        return total
    }

    /// Lowercased words: letters and digits, so "Qwen3-Coder" is "qwen3" and "coder".
    static func words(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "." }).map(String.init)
    }

    private static func inOrder(_ word: String, in text: String) -> Bool {
        var rest = Substring(text)
        for character in word {
            guard let found = rest.firstIndex(of: character) else { return false }
            rest = rest[rest.index(after: found)...]
        }
        return true
    }
}

// MARK: - From the running app or service

extension CommandPalette {
    /// The catalog from what this machine knows now.
    @MainActor static func sources(platform: Platform) -> Sources {
        var sources = Sources(platform: platform)
        let here = platform == .mac ? "This Mac" : "This PC"
        sources.models = EngineMonitor.shared.servers.filter(\.hasModel).map { server in
            Sources.Model(model: server.model, engine: server.engine, machine: "here", machineName: here,
                          status: StatusReport.server(server).status, active: server.activeRequests, slots: server.slots, tps: server.generationTPS,
                          apiURL: server.isUp ? server.apiURL : nil, labPlace: server.placeKey)
        }
        let fleet = FleetStore.shared
        sources.models += fleet.remoteCards.filter { ServerSnapshot.hasModel($0.server.model) }.map { card in
            let server = card.server
            let host = FleetStore.hostOnly(card.machine)
            let address = OMLX.isLoopback(server.host) ? host : server.host
            let bracketed = address.contains(":") ? "[\(address)]" : address
            return Sources.Model(model: server.model, engine: server.engine, machine: card.machine, machineName: card.machineName,
                                 status: server.status, active: server.activeRequests, slots: server.slots, tps: server.generationTPS,
                                 apiURL: "http://\(bracketed):\(server.port)/v1", labPlace: nil)
        }
        sources.machines = fleet.peers.map { peer in
            Sources.Machine(address: peer.address, name: peer.report?.host ?? peer.address, online: peer.isOnline,
                            servers: peer.report?.servers.count ?? 0)
        }
        sources.engines = EngineConfigStore.shared.engines.map {
            Sources.Engine(id: $0.id.uuidString, name: $0.name, kind: $0.kind.displayName, address: $0.address)
        }
        return sources
    }

    @MainActor static func search(_ query: String, platform: Platform) -> [Item] {
        search(query, in: items(sources(platform: platform)))
    }
}
