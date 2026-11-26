import Foundation

/// Gizmo as a guide on every page: he stands in the corner, says the one thing worth knowing about the page in
/// front of you, points at the figure it rests on, and explains any figure you ask about (Explain mode, see
/// `GizmoGlossary`). What he says is worked out here from what the pages already show (the Doctor's findings,
/// Insights, forecasts, agents that went quiet, machines on an older version), so he claims nothing a page
/// doesn't. Both windows and the web viewer ask the service (`POST /gizmo/guide`, `GET /gizmo/notes`), so one
/// machine decides, once, whether Gizmo pops up.

/// How often Gizmo speaks up on the pages ("Gizmo on Pages" in Settings › Gizmo).
enum GizmoPresence: String, Codable, CaseIterable, Identifiable {
    case chatty, helpful, quiet, off
    var id: String { rawValue }
    var title: String {
        switch self {
        case .chatty: return "Chatty"
        case .helpful: return "Helpful"
        case .quiet: return "Quiet"
        case .off: return "Off"
        }
    }
    var detail: String {
        switch self {
        case .chatty: return "Says something each time a page opens: what's worth knowing there, or small talk."
        case .helpful: return "Speaks up only for a problem, something that changed, something new or a first visit, at most \(GizmoGuide.popsPerHour) times an hour."
        case .quiet: return "Never pops up. A count on him shows when he has something; click him to hear it."
        case .off: return "Not on the pages. Press ? or ask the command palette to explain a page, and he still comes."
        }
    }
}

/// What Gizmo remembers about guiding. Chosen things (the presence, muted pages and kinds, the snooze) sync with
/// the other machines like the humor does; what he said lately stays on each machine.
struct GizmoGuideState: Codable, Equatable {
    var presence = GizmoPresence.helpful
    /// Pages where he never pops up ("Not on This Page"), by page id.
    var mutedPages: Set<String> = []
    /// Kinds of note dismissed three times, and until when they stay quiet.
    var mutedKinds: [String: Date] = [:]
    /// How often each kind was dismissed since it was last muted.
    var dismissals: [String: Int] = [:]
    /// "Quiet Until Tomorrow": no pop-ups before this.
    var snoozedUntil: Date?
    /// Pages whose tour was taken or turned down, and pages opened at least once.
    var toursDone: Set<String> = []
    var visited: Set<String> = []
    /// The What's New last shown (`GizmoGuide.news`, its id).
    var newsSeen: String?
    /// Figures asked about in Explain mode, by figure id (for the Laser Pointer).
    var explained: Set<String> = []
    /// Ask Gizmo: questions in your own words answered by a model on this machine's servers. Off until switched on.
    var ask = false
    /// This machine's own: the notes already said, by key, with the day ("yyyy-MM-dd"), and when he last popped up.
    var said: [String: String] = [:]
    var pops: [Date] = []

    init() {}

    private enum CodingKeys: String, CodingKey {
        case presence, mutedPages, mutedKinds, dismissals, snoozedUntil, toursDone, visited, newsSeen, explained, ask, said, pops
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        presence = (try? c.decodeIfPresent(GizmoPresence.self, forKey: .presence)) ?? .helpful
        mutedPages = (try? c.decodeIfPresent(Set<String>.self, forKey: .mutedPages)) ?? []
        mutedKinds = (try? c.decodeIfPresent([String: Date].self, forKey: .mutedKinds)) ?? [:]
        dismissals = (try? c.decodeIfPresent([String: Int].self, forKey: .dismissals)) ?? [:]
        snoozedUntil = try? c.decodeIfPresent(Date.self, forKey: .snoozedUntil)
        toursDone = (try? c.decodeIfPresent(Set<String>.self, forKey: .toursDone)) ?? []
        visited = (try? c.decodeIfPresent(Set<String>.self, forKey: .visited)) ?? []
        newsSeen = try? c.decodeIfPresent(String.self, forKey: .newsSeen)
        explained = (try? c.decodeIfPresent(Set<String>.self, forKey: .explained)) ?? []
        ask = (try? c.decodeIfPresent(Bool.self, forKey: .ask)) ?? false
        said = (try? c.decodeIfPresent([String: String].self, forKey: .said)) ?? [:]
        pops = (try? c.decodeIfPresent([Date].self, forKey: .pops)) ?? []
    }

    func snoozed(_ now: Date) -> Bool { snoozedUntil.map { now < $0 } ?? false }
    func kindMuted(_ kind: String, _ now: Date) -> Bool { mutedKinds[kind].map { now < $0 } ?? false }

    /// What another machine sent, taken in: chosen things by the latest choice (`newer`), the rest added up.
    mutating func merge(_ other: GizmoGuideState, newer: Bool) {
        if newer {
            presence = other.presence
            mutedPages = other.mutedPages
            mutedKinds = other.mutedKinds
            snoozedUntil = other.snoozedUntil
        }
        toursDone.formUnion(other.toursDone)
        visited.formUnion(other.visited)
        explained.formUnion(other.explained)
        if let theirs = other.newsSeen, newsSeen.map({ MacService.newer(theirs, than: $0) }) ?? true { newsSeen = theirs }
    }

    /// What goes to the other machines: not what this one said lately.
    var shared: GizmoGuideState {
        var copy = self
        copy.said = [:]
        copy.pops = []
        copy.dismissals = [:]
        return copy
    }
}

/// One thing Gizmo can say about a page.
struct GizmoNote: Codable, Equatable {
    /// Stable while the thing lasts, so it is said once a day: its kind and what it is about.
    var key: String
    /// "finding", "anomaly", "forecast", "agent", "mesh", "lab", "record", "firstVisit", "news" or "smallTalk".
    var kind: String
    var page: String
    /// The figure it is about (`GizmoGlossary`), where Gizmo points; nil when it is about the page as a whole.
    var figure: String?
    /// The plain fact, a full sentence.
    var text: String
    /// A short second sentence in the humor mode; may be empty.
    var flourish: String
    /// 3 serious, 2 worth a pop-up, 1 there when asked.
    var weight: Int
    /// Whether it may pop up by itself in Helpful.
    var pops: Bool { weight >= 2 }
}

enum GizmoGuide {
    /// The pages Gizmo stands on, by the command palette's page ids. The Machine Room and his own page have him
    /// already, so no dock there.
    static let pages = ["monitor", "insights", "usage", "performance", "sessions", "lab", "agents", "mesh", "settings", "engines"]
    static let popsPerHour = 6
    /// Dismissed this many times, a kind of note goes quiet for a week.
    static let dismissLimit = 3
    static let muteDays = 7.0
    /// An agent that reported before and hasn't for this long has gone quiet.
    static let agentQuiet: TimeInterval = 86_400

    /// A page's name as the sidebar shows it.
    static func title(_ page: String) -> String {
        CommandPalette.pages(.linux).first { $0.id == page }?.title ?? page.capitalized
    }

    /// The page ids the Mac's sidebar and the palette use differ in one place: the Mac's Monitor is "home".
    static func page(_ id: String) -> String { id == "home" ? "monitor" : id }

    // MARK: What Gizmo knows

    /// Everything the notes are made from, gathered from the stores (`Facts.current`) or written out in a test.
    struct Facts {
        var findings: [PlacedFinding] = []
        var insights: [Insight] = []
        var forecasts: [Forecast] = []
        /// Each coding agent's last report, by agent name.
        var agents: [String: Date] = [:]
        struct Peer: Equatable { var name: String; var version: String?; var online: Bool }
        var peers: [Peer] = []
        var version = StatusReport.appVersion
        /// Models answering on this machine's servers that the Tuning Lab never ran, with the server's name.
        var untested: [(model: String, server: String)] = []
        /// Today's tokens and the best day before it, when today beats it.
        var record: (today: Int, best: Int)?
        var mode = GizmoPersonality.HumorMode.sarcastic
        var now = Date()
    }

    // MARK: The notes

    /// What Gizmo could say on `page`, most important first.
    static func notes(_ page: String, _ facts: Facts) -> [GizmoNote] {
        var notes: [GizmoNote] = []
        func add(_ key: String, _ kind: String, _ figure: String?, _ text: String, weight: Int) {
            notes.append(GizmoNote(key: key, kind: kind, page: page, figure: figure, text: text,
                                   flourish: flourish(kind, key: key, mode: facts.mode, now: facts.now), weight: weight))
        }
        switch page {
        case "monitor", "performance", "sessions", "lab":
            for placed in facts.findings where findingPage(placed.finding) == page || (page == "lab" && placed.finding.lab != nil) {
                let finding = placed.finding
                let place = placed.machine.map { " on \($0)" } ?? ""
                let about = finding.subject.map { $0.isEmpty || finding.title.contains($0) ? "" : " (\($0))" } ?? ""
                let text = sentence(finding.title + about + place) + " " + sentence(finding.evidence)
                let weight = page == "lab" ? 1 : min(3, max(1, finding.severity))
                add("finding|\(placed.machine ?? "here")|\(finding.id)", "finding", findingFigure(finding, page: page), text, weight: weight)
            }
        default: break
        }
        switch page {
        case "insights":
            for insight in facts.insights where insight.isOpen {
                let on = insight.subject.isEmpty ? "" : " (\(insight.subject))"
                add("anomaly|\(insight.id)", "anomaly", "insights.anomalies", sentence(insight.title + on) + " " + sentence(insight.summary),
                    weight: insight.priority >= 2 ? 2 : 1)
            }
            for forecast in facts.forecasts where forecast.family == "deadline" {
                add("forecast|\(forecast.key)", "forecast", "insights.forecasts", sentence("\(forecast.subject): \(forecast.title)") + " " + sentence(forecast.summary),
                    weight: 2)
            }
        case "usage":
            if let record = facts.record, record.today > record.best, record.best > 0 {
                add("record|\(day(facts.now))", "record", "usage.busiest",
                    "Today is your busiest day yet: \(compact(record.today)) tokens against \(compact(record.best)) before.", weight: 1)
            }
        case "lab":
            for untested in facts.untested {
                add("lab|\(untested.server)|\(untested.model)", "lab", "lab.server",
                    "\(untested.model) on \(untested.server) has never been tested here. A quick run tells you its best settings on this machine.", weight: 2)
            }
        case "agents":
            for (agent, last) in facts.agents.sorted(by: { $0.key < $1.key }) where facts.now.timeIntervalSince(last) >= agentQuiet {
                let days = Int(facts.now.timeIntervalSince(last) / 86_400)
                add("agent|\(agent)|\(day(last))", "agent", "agents.here",
                    "\(agent) hasn't reported for \(days == 1 ? "a day" : "\(days) days"). An update may have replaced its hook; Set Up puts it back.", weight: 2)
            }
        case "mesh":
            for peer in facts.peers {
                if !peer.online {
                    add("mesh|offline|\(peer.name)", "mesh", "mesh.members", "\(peer.name) isn't answering.", weight: 1)
                } else if let version = peer.version, MacService.newer(facts.version, than: version) {
                    add("mesh|\(peer.name)|\(version)", "mesh", "mesh.members",
                        "\(peer.name) runs \(version), older than this machine's \(facts.version). Replay and receipts match best when every machine runs the same one.", weight: 2)
                }
            }
        default: break
        }
        // Most serious first, the order found otherwise.
        return notes.enumerated().sorted { ($1.element.weight, $0.offset) < ($0.element.weight, $1.offset) }.map(\.element)
    }

    /// Which page a Doctor finding belongs to.
    static func findingPage(_ finding: DoctorFinding) -> String {
        switch finding.kind {
        case "slowTask", "toolHost", "toolWay", "fasterSlower", "toolSlower", "toolFails", "toolContext": return "sessions"
        case "slower", "context", "draft", "prompts", "cache", "freezes": return "performance"
        default: return "monitor"
        }
    }

    /// The figure a finding points at on its page.
    static func findingFigure(_ finding: DoctorFinding, page: String) -> String {
        switch page {
        case "sessions": return finding.kind == "slowTask" || finding.kind == "fasterSlower" ? "sessions.wait" : "sessions.tools"
        case "performance": return finding.kind == "freezes" ? "performance.live" : "performance.models"
        case "lab": return "lab.server"
        default:
            switch finding.kind {
            // One server's card, by its model, where the finding names one.
            case "queue", "busy", "helper", "paging": return "monitor.servers" + (finding.subject.map { ":" + $0 } ?? "")
            case "thermal", "clock", "gpuPower", "gpuSlot", "gpuErrors", "gpuMemory": return "monitor.gpu"
            default: return "monitor.machines"
            }
        }
    }

    /// The first-visit note: what the page is for, and how to have Gizmo explain it.
    static func welcome(_ page: String, mode: GizmoPersonality.HumorMode, now: Date) -> GizmoNote? {
        guard let purpose = purposes[page] else { return nil }
        return GizmoNote(key: "firstVisit|\(page)", kind: "firstVisit", page: page, figure: nil,
                         text: purpose + " Press ? and point at anything you want explained.",
                         flourish: flourish("firstVisit", key: page, mode: mode, now: now), weight: 2)
    }

    static let purposes: [String: String] = [
        "monitor": "This is Monitor: every server and machine right now, and how busy each is.",
        "insights": "This is Insights: what changed against each server's own normal, and what is coming.",
        "usage": "This is Usage: every token in and out, by day, model and client.",
        "performance": "This is Performance: how fast each model reads and writes, and what slows it.",
        "sessions": "This is Sessions: your coding agents' tasks, and where each one's time went.",
        "lab": "This is the Tuning Lab: short tests that find the best settings for a model on this machine.",
        "agents": "This is Agents: the coding agents that report their tasks, and how to connect more.",
        "mesh": "This is Mesh: your machines, how they find each other, and who can view them.",
        "settings": "These are the Settings. Type in the search field to find any of them.",
        "engines": "This is Engines: servers on other ports or machines that Tokenmeter watches.",
    ]

    // MARK: Popping up

    /// What happens when `page` opens: the note Gizmo pops up with, if any, and his state after it. In Chatty he
    /// always has something (a note, else small talk); in Helpful only a note that pops, a first visit, at most
    /// `popsPerHour` an hour and never the same note twice a day; in Quiet and Off never.
    static func open(_ page: String, notes: [GizmoNote], state: GizmoGuideState, mode: GizmoPersonality.HumorMode,
                     smallTalk: String?, now: Date) -> (pop: GizmoNote?, state: GizmoGuideState) {
        var state = state
        let firstVisit = !state.visited.contains(page)
        // A first launch has nothing new to tell: what is there now is all new.
        let firstEver = state.visited.isEmpty
        if firstEver, let latest = news.last { state.newsSeen = latest.id }
        state.visited.insert(page)
        state.pops = state.pops.filter { now.timeIntervalSince($0) < 3600 }
        guard state.presence == .chatty || state.presence == .helpful, !state.snoozed(now), !state.mutedPages.contains(page),
              pages.contains(page) else { return (nil, state) }
        let today = day(now)
        let fresh = notes.filter { state.said[$0.key] != today && !state.kindMuted($0.kind, now) }
        var pop: GizmoNote?
        if let new = whatsNew(state, page: page, mode: mode, now: now),
           state.presence == .chatty || state.pops.count < popsPerHour {
            // What's New, once, before anything else.
            state.newsSeen = news.last?.id
            pop = new
        } else if state.presence == .chatty {
            pop = fresh.first ?? (firstVisit ? welcome(page, mode: mode, now: now) : nil)
            if pop == nil, let smallTalk {
                pop = GizmoNote(key: "smallTalk|\(page)", kind: "smallTalk", page: page, figure: nil, text: smallTalk, flourish: "", weight: 1)
            }
        } else if state.pops.count < popsPerHour {
            pop = fresh.first(where: \.pops) ?? (firstVisit ? welcome(page, mode: mode, now: now) : nil)
        }
        if let pop {
            state.said[pop.key] = today
            state.pops.append(now)
            // Only the last few weeks of what was said are kept.
            let cutoff = day(now.addingTimeInterval(-14 * 86_400))
            state.said = state.said.filter { $0.value >= cutoff }
        }
        return (pop, state)
    }

    /// A note waved away: three of a kind and that kind goes quiet for a week.
    static func dismiss(_ kind: String, state: GizmoGuideState, now: Date) -> GizmoGuideState {
        var state = state
        let count = (state.dismissals[kind] ?? 0) + 1
        if count >= dismissLimit {
            state.mutedKinds[kind] = now.addingTimeInterval(muteDays * 86_400)
            state.dismissals[kind] = 0
        } else {
            state.dismissals[kind] = count
        }
        return state
    }

    /// The start of the next day, for "Quiet Until Tomorrow".
    static func tomorrow(_ now: Date) -> Date {
        let calendar = Calendar.current
        return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
    }

    // MARK: Words

    static func day(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return format.string(from: date)
    }

    /// The text with a full stop at the end.
    static func sentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last else { return "" }
        return ".!?".contains(last) ? trimmed : trimmed + "."
    }

    static func compact(_ tokens: Int) -> String {
        if tokens >= 1_000_000 { return String(format: "%.1fM", Double(tokens) / 1_000_000) }
        if tokens >= 1_000 { return String(format: "%.0fK", Double(tokens) / 1_000) }
        return "\(tokens)"
    }

    /// The flourish for a note: one of its kind's lines in the mode, the same one all day for the same note.
    static func flourish(_ kind: String, key: String, mode: GizmoPersonality.HumorMode, now: Date) -> String {
        guard let lines = flourishes[kind]?[mode], !lines.isEmpty else { return "" }
        let seed = (key + day(now)).unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7fff_ffff }
        return lines[seed % lines.count]
    }

    static let flourishes: [String: [GizmoPersonality.HumorMode: [String]]] = [
        "finding": [
            .sarcastic: ["I'd look into that. Or not. I'm a gauge, not your boss.", "The GPU is fine. Probably.", "Shocking, I know."],
            .wholesome: ["We can fix this together!", "One small change and we're back to cruising.", "Nothing a little tuning can't help."],
            .unhinged: ["THE MACHINE IS TELLING US THINGS. LISTEN TO IT.", "I saw it. I can't unsee it.", "Something in there is wheezing."],
            .corporate: ["Flagging for visibility.", "Let's action this before the next sprint.", "Circling back on performance KPIs."],
        ],
        "anomaly": [
            .sarcastic: ["Normal was nice while it lasted.", "Something changed, and it wasn't me."],
            .wholesome: ["Good to catch it early!", "Worth a gentle look."],
            .unhinged: ["THE NUMBERS HAVE LEFT THEIR LANE.", "It's never done that before. NEVER."],
            .corporate: ["A deviation from baseline has been identified.", "Please review at your earliest convenience."],
        ],
        "forecast": [
            .sarcastic: ["Future you says hi. Future you is annoyed.", "I've seen the future. It's a full disk."],
            .wholesome: ["Plenty of time to get ahead of it!", "A little heads-up never hurts."],
            .unhinged: ["I HAVE SEEN WHAT COMES. IT IS NOT GOOD.", "The trend line points at doom. Small doom."],
            .corporate: ["Proactive capacity planning recommended.", "Adding this to the risk register."],
        ],
        "agent": [
            .sarcastic: ["Ghosted. By a command-line tool.", "It used to write every day."],
            .wholesome: ["Let's make sure it's okay!", "A quick Set Up and it'll be chatting again."],
            .unhinged: ["WHERE DID IT GO. WHO TOOK IT.", "The silence is LOUD."],
            .corporate: ["Reporter engagement has declined.", "Re-onboarding is recommended."],
        ],
        "mesh": [
            .sarcastic: ["Somebody skipped an update.", "It'll get there. Eventually."],
            .wholesome: ["One quick update and everyone's together.", "Let's bring everyone up to date!"],
            .unhinged: ["THE MACHINES ARE OUT OF SYNC. THE MACHINES ARE OUT OF SYNC.", "It lives in the past."],
            .corporate: ["Version alignment drives synergy.", "Please align on a single release."],
        ],
        "lab": [
            .sarcastic: ["Two minutes. I'll hold the stopwatch.", "Guessing is also an option. A bad one."],
            .wholesome: ["Let's see what it can do!", "A quick test and you'll know for sure."],
            .unhinged: ["UNTESTED. UNMEASURED. UNKNOWABLE.", "Let's poke it and see what it does."],
            .corporate: ["Benchmarking unlocks data-driven decisions.", "Let's baseline this asset."],
        ],
        "record": [
            .sarcastic: ["Someone's shipping. Or arguing with a model.", "New record. Your GPU fan sends regards."],
            .wholesome: ["What a day! Proud of us.", "Look at you go!"],
            .unhinged: ["MORE. MORE TOKENS.", "The counter is getting dizzy."],
            .corporate: ["Record throughput achieved this period.", "Exceeding quarterly expectations."],
        ],
        "news": [
            .sarcastic: ["You didn't read the release notes. I know.", "Yes, more features. Try to keep up."],
            .wholesome: ["I'm so glad to be on every page with you!", "I hope it helps!"],
            .unhinged: ["I HAVE BEEN PROMOTED TO EVERYWHERE.", "Corner acquired."],
            .corporate: ["This enhancement drives page-level engagement.", "Release highlights, delivered."],
        ],
        "firstVisit": [
            .sarcastic: ["I'll be in the corner. Judging quietly.", "Don't worry, I won't explain the obvious. Much."],
            .wholesome: ["Happy to show you around!", "I'll be right here if you need me."],
            .unhinged: ["NEW PAGE. NEW FRIENDS.", "I live in this corner now."],
            .corporate: ["Welcome to the onboarding journey.", "Your guide is available for questions."],
        ],
    ]
}

// MARK: From the stores

extension GizmoGuide.Facts {
    /// What the pages show right now, on this machine and the connected ones.
    @MainActor static func current(now: Date = Date()) -> GizmoGuide.Facts {
        var facts = GizmoGuide.Facts()
        facts.now = now
        facts.mode = GizmoStore.shared.mode
        facts.findings = PlacedFinding.all
        let report = InsightsReport.current(now: now)
        facts.insights = report.open
        facts.forecasts = report.forecasts?.forecasts ?? []
        for reply in AgentHistoryStore.shared.replies {
            let time = Date(timeIntervalSince1970: reply.time)
            if facts.agents[reply.agent].map({ $0 < time }) ?? true { facts.agents[reply.agent] = time }
        }
        facts.peers = FleetStore.shared.peers.map { peer in
            Peer(name: peer.report?.host ?? peer.address, version: peer.report?.version, online: peer.isOnline)
        }
        let tested = Set(TuningLab.shared.runs.map(\.model))
        var seen: Set<String> = []
        for server in EngineMonitor.shared.servers.map(StatusReport.server) where server.status == "online" && !server.model.isEmpty {
            guard !tested.contains(server.model), seen.insert(server.model).inserted else { continue }
            facts.untested.append((server.model, server.engine))
        }
        let gizmo = GizmoStore.shared
        let history = gizmo.history, todayKey = UsageStore.dayFormat.string(from: now)
        let best = history.filter { $0.key < todayKey }.map(\.value.total).max() ?? 0
        if history.count > GizmoLedger.daysBeforeRecords, let today = history[todayKey]?.total, today > best { facts.record = (today, best) }
        return facts
    }
}
