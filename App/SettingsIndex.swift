import Foundation

/// Settings' six sections and every setting in them, the one list both windows and the command palette use: the
/// Mac's buttons across the top and the KDE window's rail on the left show the same sections in the same order,
/// Settings' search field and the palette find the same settings (the KDE window asks the Linux service,
/// `GET /settings/search?q=`). Coding agents are not here: they have their own page (Agents).
enum SettingsIndex {
    enum Section: String, CaseIterable, Encodable {
        case general, alerts, machines, proxy, gizmo, about
        var title: String {
            switch self {
            case .general: return "General"
            case .alerts: return "Alerts"
            case .machines: return "Network"
            case .proxy: return "Proxies"
            case .gizmo: return "Gizmo"
            case .about: return "About"
            }
        }
        /// The Mac's SF Symbol for its button.
        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .alerts: return "bell"
            case .machines: return "network"
            case .proxy: return "arrow.left.arrow.right"
            case .gizmo: return "star.circle"
            case .about: return "info.circle"
            }
        }
    }

    /// One setting, or a group of them that sits together on the page. `part` is what the page scrolls to
    /// (`.id(part)` on the Mac, a card's `part` on KDE) and what "settings:<part>" opens.
    struct Entry: Encodable, Equatable {
        let part: String
        let section: Section
        let title: String
        /// Words that find it besides its title.
        let keywords: String
        var sectionTitle: String { section.title }

        enum CodingKeys: String, CodingKey { case part, section, title, keywords, sectionTitle }
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(part, forKey: .part)
            try c.encode(section, forKey: .section)
            try c.encode(title, forKey: .title)
            try c.encode(keywords, forKey: .keywords)
            try c.encode(sectionTitle, forKey: .sectionTitle)
        }
    }

    /// Every setting of a platform's Settings, in the order the page shows them.
    static func entries(_ platform: CommandPalette.Platform) -> [Entry] {
        let mac = platform == .mac
        var entries: [Entry] = []
        func add(_ part: String, _ section: Section, _ title: String, _ keywords: String) {
            entries.append(Entry(part: part, section: section, title: title, keywords: keywords))
        }
        if mac { add("login", .general, "Open at Login", "startup boot autostart menu bar") }
        if mac { add("service", .general, "Start the Service at Login", "background service daemon launchd login restart proxy reports keep running window closed quit") }
        add("monitor", .general, "Show Welcome", "welcome getting set up setup checklist onboarding first start")
        if mac { add("menubar", .general, "Show Speed in the Menu Bar", "tokens per second gauge menu bar") }
        add("text", .general, "Text Size and Contrast", "font bigger smaller larger small large readable legibility contrast accessibility")
        add("history", .general, "Storage", "keep history days disk space size export csv json copy move another machine database requests agent reports memory swap heat power processor")
        add("updates", .general, "Updates", "update new version release check download install every machine mesh upgrade go back rollback updates folder")
        add("alerts", .alerts, "Alerts", "notifications notify server stops memory pressure swap hot throttles disk full machine offline insights forecasts")
        add("rate", .alerts, "Alert Rate Limit and Recent Alerts", "rate limit throttle how many alerts per minute summary held log recent sent sender mesh")
        add("phone", .alerts, "Alerts on Your Phone", "phone ntfy iphone android push topic notification mobile")
        add("channels", .alerts, "Where Alerts Go", "email mail smtp webhook slack discord pushover gotify channel quiet hours lowest severity unattended headless")
        add("heartbeat", .alerts, "Heartbeat", "heartbeat healthchecks uptime kuma better stack dead man switch power lost machine down ping")
        add("everyMachine", .alerts, "Alerts on Other Machines", "other machines mesh every machine copy channels use these channels remote another machine alerts settings for")
        add("status", .machines, "Status Endpoint", "keep this machine to itself metrics prometheus json let other machines read address port network")
        add("otlp", .machines, "OpenTelemetry Export", "otlp opentelemetry otel collector grafana alloy datadog honeycomb metrics export send push prometheus dashboard")
        add("machines", .machines, "Other Machines", "add machine fleet remote computer mesh page")
        add("proxy", .proxy, "Engine Proxy", "proxy clients docker vm port forward listen open to network inference model requests")
        add("mcpProxy", .proxy, "MCP Proxy", "proxy mcp server tool calls agent time wrap mcp-wrap local command")
        add("gizmo", .gizmo, "Gizmo Rewards", "star economy stars blue purple gold level recalibrate")
        add("humor", .gizmo, "Gizmo's Humor", "personality sarcastic wholesome unhinged corporate rotate")
        add("gizmoPresence", .gizmo, "Gizmo on Pages", "quiet mode chatty helpful off pop up popups guide mascot corner explain mute snooze")
        add("gizmoNotify", .gizmo, "Notify Me of Trophies, Levels and Evolutions", "gizmo notifications")
        add("gizmoReset", .gizmo, "Reset Gizmo", "forget rewards recount")
        add("about", .about, "About Tokenmeter", "version github")
        add("footprint", .about, "Its Own Footprint", "cpu memory files open slowest refresh")
        return entries
    }

    static func section(of part: String, _ platform: CommandPalette.Platform) -> Section? {
        entries(platform).first { $0.part == part }?.section
    }

    /// The settings matching every word typed, best first (scored as the command palette scores); a section's
    /// name finds all of its settings. Nothing typed finds nothing.
    static func search(_ query: String, platform: CommandPalette.Platform) -> [Entry] {
        let words = CommandPalette.words(query)
        guard !words.isEmpty else { return [] }
        return entries(platform).enumerated().compactMap { order, entry -> (Entry, Int, Int)? in
            let item = CommandPalette.Item(id: entry.part, group: .pages, title: entry.title, detail: entry.section.title,
                                           keywords: entry.keywords, action: "")
            return CommandPalette.score(words, item).map { (entry, $0, order) }
        }
        .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 < $1.2 }
        .map(\.0)
    }
}
