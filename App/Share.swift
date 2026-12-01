import Foundation

// Share a snapshot, not a stream. A share card is a frozen, redacted picture of one thing Tokenmeter shows (the
// Machine Room, a model's speed, a machine, a server…) made to be posted somewhere. Everything on it is copied
// from the answers the pages already read, field by named field: a new figure anywhere in Tokenmeter stays off
// every card until someone adds it here on purpose. Each field the user may leave out is a box (`ShareField`);
// what may never go out (addresses, host names, ports, folders, agent, session, tool and MCP names, prompts,
// single requests, the time of day) has no box at all, and `SharePrivacy.leaks` checks the finished card for
// this machine's own private names before anything is saved. Tokenmeter never posts or uploads a card: the
// apps copy it, save it, or hand it to the system's share sheet.

/// What a card shows.
enum ShareKind: String, CaseIterable, Codable {
    case room, speed, machine, server, usage, cloud, gizmo, topology, performance, doctor, battery, cup, standard, bench, week

    var title: String {
        switch self {
        case .room: return "Machine Room"
        case .speed: return "Speed"
        case .machine: return "Machine"
        case .server: return "Inference Server"
        case .usage: return "Usage"
        case .cloud: return "What the Cloud Would Have Charged"
        case .gizmo: return "Gizmo"
        case .topology: return "Topology"
        case .performance: return "Performance"
        case .doctor: return "Why Was It Slow?"
        case .battery: return "On Battery"
        case .cup: return "Machine Cup"
        case .standard: return "Standard Run v1"
        case .bench: return "Standard Run"
        case .week: return "Week in Review"
        }
    }
}

/// The picture's shape: wide for X, Bluesky and LinkedIn, square for any feed, tall for Instagram and Threads.
enum ShareSize: String, CaseIterable, Codable {
    case wide, square, tall

    var pixels: (width: Int, height: Int) {
        switch self {
        case .wide: return (1600, 900)
        case .square: return (1080, 1080)
        case .tall: return (1080, 1350)
        }
    }
}

/// One thing on a card the user may leave out, with what it holds now so the sheet can show it.
struct ShareField: Codable, Equatable {
    var id: String
    var label: String
    var detail: String
    var on: Bool
}

/// One figure as the card prints it, with how it is known (`Evidence` raw value) when the source says.
struct ShareFigure: Codable, Equatable {
    var id: String
    var label: String
    var value: String
    var unit: String = ""
    var grade: String?
    var detail: String = ""
}

/// A small chart: a line (a speed over days) or bars (tokens by day).
struct ShareSeries: Codable, Equatable {
    var label: String
    var style: String
    var points: [Double]
    var labels: [String] = []
    /// The point to draw brighter, such as the busiest day.
    var highlight: Int?
}

/// A table of plain text, such as models beside their cloud twins.
struct ShareTable: Codable, Equatable {
    var columns: [String]
    var rows: [[String]]
}

/// One measure across items on a shared scale (a Performance panel, a machine's load bars).
struct SharePanel: Codable, Equatable {
    struct Row: Codable, Equatable {
        var label: String
        var value: String?
        var note: String?
        var fraction: Double?
    }
    var id: String
    var title: String
    var rows: [Row]
}

/// Everything a card shows, laid out by kind in the apps' painters. Plain text only: no ids, addresses or paths.
struct ShareCard: Codable, Equatable {
    var version = 1
    var kind: ShareKind
    var title: String
    var subject = ""
    var chips: [String] = []
    var headline: ShareFigure?
    var figures: [ShareFigure] = []
    var tiles: [ShareFigure] = []
    var series: ShareSeries?
    var table: ShareTable?
    var panels: [SharePanel] = []
    var lines: [String] = []
    /// The day it shows ("25 Nov 2026"), or nil when the date is left out; never a time of day.
    var date: String?
    /// What it covers: "This moment", "This month", "Over the last 30 days".
    var span = ""
    var footer = ""
    /// The grades its figures carry, in the app's order, for the footer's legend.
    var marks: [String] = []
    var fields: [ShareField] = []
    var size: ShareSize = .wide
    var width = 1600
    var height = 900
    /// What no card ever holds, for the sheet's locked list.
    var never = SharePrivacy.never
    /// Private names found on the card; a card with any is not given out.
    var leaks: [String] = []
    /// A topology card's map: who talks to what, with names, ports and ids taken out (`ShareCards.topology`).
    var topology: TopologyMap?
    /// A standard run card's signed result file (`.tmbench` JSON), so a friend's Tokenmeter compares the samples
    /// themselves and can tell whether the figures were changed. Nil on every other card.
    var bench: String?
}

/// What the user picked in the share sheet.
struct ShareOptions: Equatable {
    /// The fields left out, by `ShareField.id`.
    var off: Set<String> = []
    /// A Usage page range id ("all", "thisMonth", "last30Days", "last7Days", "last3Days", "today").
    var range = ""
    var size: ShareSize = .wide
    /// Asked by a paired read-only viewer: machine names, own client names and request counts stay off.
    var viewer = false

    /// The fields off unless the user ticks them.
    static let offByDefault: Set<String> = ["machineNames", "gizmo", "clientNames", "requestCounts", "requests", "goldToday",
                                            "panelMemory", "panelHeat"]
    /// What a viewer can never tick.
    static let viewerLocked: Set<String> = ["machineNames", "clientNames", "requestCounts"]

    /// From a query: `off=a,b`, `on=c` (ticks a field that is off by default), `range=`, `size=`.
    init(query: (String) -> String?, viewer: Bool = false) {
        var off = Self.offByDefault
        for id in (query("on") ?? "").split(separator: ",") { off.remove(String(id)) }
        for id in (query("off") ?? "").split(separator: ",") { off.insert(String(id)) }
        if viewer { off.formUnion(Self.viewerLocked) }
        self.off = off
        range = query("range") ?? ""
        size = query("size").flatMap(ShareSize.init(rawValue:)) ?? .wide
        self.viewer = viewer
    }

    init(off: Set<String> = ShareOptions.offByDefault, range: String = "", size: ShareSize = .wide, viewer: Bool = false) {
        self.off = viewer ? off.union(Self.viewerLocked) : off
        self.range = range
        self.size = size
        self.viewer = viewer
    }

    func shows(_ id: String) -> Bool { !off.contains(id) }
}

// MARK: - Privacy

enum SharePrivacy {
    /// What no card holds, whatever the boxes say.
    static let never = ["Addresses, host names and ports", "Folders and file paths", "Agent, session, tool and MCP server names",
                        "Prompts and replies", "Single requests and their times", "The time of day", "Anything live"]

    /// A machine shown by its hardware: "AMD Ryzen 9 7950X · NVIDIA GeForce RTX 4090" → "Ryzen 9 7950X + RTX 4090".
    static func hardware(_ chip: String?) -> String {
        let parts = (chip ?? "").components(separatedBy: " · ").map(shortPart).filter { !$0.isEmpty }
        return parts.isEmpty ? "A machine" : parts.prefix(2).joined(separator: " + ")
    }

    /// One processor or graphics card name without the maker's long words.
    static func shortPart(_ name: String) -> String {
        var text = name
        for word in ["NVIDIA GeForce ", "NVIDIA ", "AMD Radeon ", "AMD ", "Intel(R) Core(TM) ", "Intel(R) ", "Intel ", "Apple ", "(R)", "(TM)"] {
            text = text.replacingOccurrences(of: word, with: "")
        }
        // Memory and core counts stay ("RTX 5090 · 64 GB" arrives split already); CPU suffixes go.
        text = text.replacingOccurrences(of: " CPU", with: "").replacingOccurrences(of: " Processor", with: "")
        if let at = text.range(of: " @ ") { text = String(text[..<at.lowerBound]) }
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// A model without its name: "Qwen3-Coder-30B-A3B" → "a 30B model".
    static func modelAlias(_ name: String) -> String {
        let pattern = try? NSRegularExpression(pattern: "(?i)(?:^|[^a-z0-9.])(\\d+(?:\\.\\d+)?)b(?![a-z])")
        let range = NSRange(name.startIndex..., in: name)
        if let match = pattern?.firstMatch(in: name, range: range), let found = Range(match.range(at: 1), in: name) {
            return "a \(name[found])B model"
        }
        return "a local model"
    }

    /// What may be a person's own: an IPv4 or IPv6 address, a port after a name, a home folder, a ".local" name.
    static let patterns: [(String, NSRegularExpression)] = [
        ("an IP address", #"\b(?:\d{1,3}\.){3}\d{1,3}\b"#),
        ("an IPv6 address", #"\b(?:[0-9a-fA-F]{1,4}:){3,7}[0-9a-fA-F]{1,4}\b"#),
        ("a port", #"[A-Za-z0-9\]]:\d{4,5}\b"#),
        ("a folder", #"(?:/home/|/Users/|/root/|~/|[A-Za-z]:\\)"#),
        ("a local host name", #"\b[A-Za-z0-9-]+\.(?:local|lan|home|internal|ts\.net)\b"#),
        ("localhost", #"\blocalhost\b"#),
    ].compactMap { name, pattern in (try? NSRegularExpression(pattern: pattern)).map { (name, $0) } }

    /// The private names (and private-looking text) in `text`: each one found, once, in the order of `names`.
    /// Names shorter than three letters are skipped, so "pi" doesn't match "pipeline".
    static func leaks(in text: String, names: [String]) -> [String] {
        var found: [String] = []
        // Product names are everyone's: a machine called "studio" is not found in "LM Studio" or "Mac Studio".
        var lower = text.lowercased()
        for phrase in publicPhrases { lower = lower.replacingOccurrences(of: phrase.lowercased(), with: " ") }
        for name in names {
            let trimmed = name.trimmingCharacters(in: .whitespaces)
            guard trimmed.count >= 3, !found.contains(trimmed) else { continue }
            if containsWord(lower, trimmed.lowercased()) { found.append(trimmed) }
        }
        let range = NSRange(text.startIndex..., in: text)
        for (what, pattern) in patterns where pattern.firstMatch(in: text, range: range) != nil {
            found.append(what)
        }
        return found
    }

    /// Engine, app and hardware names that may hold a word someone also uses for a machine.
    static let publicPhrases = ["LM Studio", "Mac Studio", "Mac mini", "MacBook Pro", "MacBook Air", "Mac Pro", "iMac", "llama.cpp", "vLLM",
                                "oMLX", "Ollama", "Kapitsa", "SGLang", "TensorRT-LLM", "MTPLX", "LiteLLM", "Lemonade", "Basalt", "Adamant",
                                "Open WebUI", "Claude Code", "Engine Proxy", "MCP Proxy", "DGX Spark", "Tokenmeter"]

    /// `text` with names put as `map` says, then what still looks private (an address with its port, an IP, a
    /// folder, a local host name) put in plain words, for free text such as the Doctor's evidence.
    static func scrub(_ text: String, _ map: [String: String]) -> String {
        var text = replaceWords(text, map)
        let plain: [(String, String)] = [
            (#"\b(?:localhost|[A-Za-z0-9][A-Za-z0-9.-]*):\d{2,5}\b"#, "a server"),
            (#"\b(?:\d{1,3}\.){3}\d{1,3}\b"#, "a machine"),
            (#"(?:/home/|/Users/|/root/|~/)[^\s,;)]*[^\s,;).]"#, "a folder"),
            (#"\b[A-Za-z0-9-]+\.(?:local|lan|home|internal|ts\.net)\b"#, "a machine"),
            (#"\blocalhost\b"#, "this machine"),
        ]
        for (pattern, stand) in plain {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            text = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: stand)
        }
        return text
    }

    /// `text` with each name (as a whole word, any case) put as `map` says, leaving product names alone.
    static func replaceWords(_ text: String, _ map: [String: String]) -> String {
        guard !map.isEmpty else { return text }
        var text = text
        var kept: [String] = []
        for phrase in publicPhrases {
            while let found = text.range(of: phrase, options: .caseInsensitive) {
                kept.append(String(text[found]))
                text.replaceSubrange(found, with: "\u{1}\(kept.count - 1)\u{2}")
            }
        }
        for (name, stand) in map.sorted(by: { $0.key.count > $1.key.count }) where name.count >= 3 {
            let escaped = NSRegularExpression.escapedPattern(for: name)
            guard let pattern = try? NSRegularExpression(pattern: "(?i)(?<![A-Za-z0-9])" + escaped + "(?![A-Za-z0-9])") else { continue }
            text = pattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                                    withTemplate: NSRegularExpression.escapedTemplate(for: stand))
        }
        for (index, original) in kept.enumerated() { text = text.replacingOccurrences(of: "\u{1}\(index)\u{2}", with: original) }
        // What a removed name leaves: " ·  · ", a leading " · ".
        while text.contains(" ·  · ") { text = text.replacingOccurrences(of: " ·  · ", with: " · ") }
        if text.hasPrefix(" · ") { text = String(text.dropFirst(3)) }
        if text.hasSuffix(" · ") { text = String(text.dropLast(3)) }
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// Whether `needle` stands in `haystack` as a word, not inside a longer one.
    static func containsWord(_ haystack: String, _ needle: String) -> Bool {
        var start = haystack.startIndex
        while let found = haystack.range(of: needle, range: start..<haystack.endIndex) {
            let before = found.lowerBound == haystack.startIndex ? nil : haystack[haystack.index(before: found.lowerBound)]
            let after = found.upperBound == haystack.endIndex ? nil : haystack[found.upperBound]
            func edge(_ c: Character?) -> Bool { c.map { !($0.isLetter || $0.isNumber) } ?? true }
            if edge(before) && edge(after) { return true }
            start = found.upperBound
        }
        return false
    }

    /// Every text in a JSON value, joined, so one check covers the card and anything beside it.
    static func texts(_ value: Any) -> String {
        var out: [String] = []
        func walk(_ v: Any) {
            if let s = v as? String { out.append(s) }
            else if let d = v as? [String: Any] { for (k, x) in d { out.append(k); walk(x) } }
            else if let a = v as? [Any] { a.forEach(walk) }
        }
        walk(value)
        return out.joined(separator: "\n")
    }

    /// The private names a set of answers holds: machine and host names, addresses, server ids and endpoints,
    /// agent and client names, MCP server names, user and folder names. The share route adds this machine's own
    /// host and user name. Product names everyone knows (engines, well-known agents) are not private.
    static func privateNames(status: [String: Any]?, machines: [String: Any]?, campus: [String: Any]?, topology: [String: Any]?,
                             extra: [String] = []) -> [String] {
        var names: [String] = extra
        func add(_ value: Any?) {
            guard let text = value as? String, !text.isEmpty else { return }
            names.append(text)
            // "studio.local" also gives "studio"; "192.168.1.40:8080" gives its host.
            if let host = text.split(separator: ":").first.map(String.init), host != text { names.append(host) }
            if let first = text.split(separator: ".").first.map(String.init), first != text, first.count >= 3,
               !first.allSatisfy(\.isNumber) { names.append(first) }
        }
        if let status {
            add(status["host"])
            for server in status["servers"] as? [[String: Any]] ?? [] {
                add(server["host"]); add(server["id"])
            }
        }
        for machine in machines?["machines"] as? [[String: Any]] ?? [] {
            add(machine["address"]); add(machine["name"])
            if let report = machine["report"] as? [String: Any] { add(report["host"]) }
        }
        if let room = campus?["campus"] as? [String: Any] {
            for plot in room["plots"] as? [[String: Any]] ?? [] { add(plot["name"]) }
            for facility in room["facilities"] as? [[String: Any]] ?? [] { add(facility["endpoint"]); add(facility["machine"]) }
            for tools in room["tools"] as? [[String: Any]] ?? [] {
                for server in tools["servers"] as? [[String: Any]] ?? [] { add(server["name"]) }
            }
        }
        for node in topology?["nodes"] as? [[String: Any]] ?? [] {
            if (node["kind"] as? String) == "client", let name = node["title"] as? String, !knownClients.contains(name.lowercased()) {
                add(name)
            }
        }
        // "Forge · this PC": the machine's name before the dot.
        for frame in topology?["frames"] as? [[String: Any]] ?? [] {
            if let title = frame["title"] as? String, let name = title.components(separatedBy: " · ").first { add(name) }
        }
        let skip = Set(["here", "this machine", "local", "localhost"])
        var seen = Set<String>()
        return names.filter { name in
            let key = name.lowercased()
            guard !skip.contains(key), !ShareCards.publicWords.contains(key), seen.insert(key).inserted else { return false }
            return true
        }
    }

    /// Client apps and agents known by their product name; any other client name is the user's own.
    static let knownClients: Set<String> = [
        "claude-code", "claude code", "codex", "open webui", "openwebui", "zed", "oh-my-pi", "pi", "opencode", "openclaw", "hermes",
        "copilot", "copilot cli", "vibe", "cursor", "continue", "cline", "aider", "librechat", "sillytavern", "jan", "msty",
        "deepseek harness", "openai", "anthropic",
    ]
}

// MARK: - Cards

enum ShareCards {
    /// Words that look like names but are everyone's: engines and fixed labels, never treated as private.
    static let publicWords: Set<String> = ["llama.cpp", "vllm", "omlx", "kapitsa", "lm studio", "ollama", "sglang", "mtplx", "basalt",
                                           "adamant", "litellm", "lemonade", "tensorrt-llm"]

    static func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber { return n.doubleValue }
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        return nil
    }

    static func string(_ value: Any?) -> String? { (value as? String).flatMap { $0.isEmpty ? nil : $0 } }

    /// "1.2M", "412K", "980".
    static func compact(_ value: Double) -> String {
        let a = abs(value)
        if a >= 1e9 { return trim(value / 1e9) + "B" }
        if a >= 1e6 { return trim(value / 1e6) + "M" }
        if a >= 1e3 { return trim(value / 1e3) + "K" }
        return String(Int(value.rounded()))
    }

    private static func trim(_ v: Double) -> String {
        let text = v >= 100 ? String(format: "%.0f", v) : String(format: "%.1f", v)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }

    /// "143", "39.5", "0.41".
    static func fixed(_ value: Double) -> String {
        if value >= 100 { return grouped(value) }
        if value >= 10 { return String(format: "%.1f", value).replacingOccurrences(of: ".0", with: "") }
        return String(format: "%.2f", value)
    }

    /// "1,180".
    static func grouped(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        formatter.locale = Locale(identifier: "en_US")
        return formatter.string(from: NSNumber(value: value.rounded())) ?? String(Int(value.rounded()))
    }

    /// "0.41 s", "1.2 s", "2 m 10 s".
    static func seconds(_ value: Double) -> String {
        if value < 10 { return String(format: value < 1 ? "%.2f s" : "%.1f s", value) }
        if value < 120 { return "\(Int(value.rounded())) s" }
        return "\(Int(value / 60)) m \(Int(value.truncatingRemainder(dividingBy: 60))) s"
    }

    /// "25 Nov 2026" in the machine's own time zone.
    static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "d MMM yyyy"
        return formatter.string(from: date)
    }

    /// The grade of a figure from a `figures` map (`{"generationTPS": {"grade": "measured", …}}`).
    static func grade(_ figures: Any?, _ key: String) -> String? {
        guard let figure = (figures as? [String: Any])?[key] as? [String: Any] else { return nil }
        let grade = figure["grade"] as? String
        return grade == "unknown" ? nil : grade
    }

    static let gradeOrder = ["measured", "timed", "averaged", "calculated", "declared", "inferred"]

    /// Leaves out what the boxes say, works out the legend and the size, and checks for private names.
    static func finish(_ card: ShareCard, _ options: ShareOptions, now: Date, names: [String], extra: Any? = nil) -> ShareCard {
        var card = card
        card.figures = card.figures.filter { options.shows($0.id) }
        card.tiles = card.tiles.filter { options.shows($0.id) }
        if let headline = card.headline, !options.shows(headline.id) { card.headline = nil }
        if !options.shows("chart") { card.series = nil }
        if !options.shows("table") { card.table = nil }
        card.panels = card.panels.filter { options.shows($0.id) }
        card.date = options.shows("date") ? day(now) : nil
        card.fields = card.fields.map { field in
            var field = field
            field.on = options.shows(field.id)
            return field
        }
        let grades = Set((card.figures + card.tiles + [card.headline].compactMap { $0 }).compactMap(\.grade))
        card.marks = gradeOrder.filter(grades.contains)
        card.size = options.size
        (card.width, card.height) = options.size.pixels
        var scanned = card
        scanned.bench = nil
        var text = (try? String(data: JSONEncoder().encode(scanned), encoding: .utf8)) ?? ""
        // The card's kind and a result file's format are words of Tokenmeter's, not the user's: a machine called
        // "bench" isn't found in them. The file itself is scanned like the rest.
        text = text.replacingOccurrences(of: "\"kind\":\"\(card.kind.rawValue)\"", with: "")
        if let file = card.bench { text += "\n" + file.replacingOccurrences(of: "\"tokenmeter-bench\"", with: "\"\"") }
        if let extra { text += "\n" + SharePrivacy.texts(extra) }
        card.leaks = SharePrivacy.leaks(in: text, names: names)
        return card
    }

    // MARK: Machine

    /// A machine card from a status report (this machine's `/status`, or a connected machine's report).
    static func machine(report: [String: Any], name: String?, options: ShareOptions, now: Date = Date(), names: [String]) -> ShareCard {
        let system = report["system"] as? [String: Any] ?? [:]
        let totals = report["totals"] as? [String: Any] ?? [:]
        let servers = report["servers"] as? [[String: Any]] ?? []
        let hardware = SharePrivacy.hardware(report["chip"] as? String)
        var card = ShareCard(kind: .machine, title: ShareKind.machine.title)
        card.subject = options.shows("machineNames") ? (name ?? hardware) : hardware
        card.chips = (report["chip"] as? String ?? "").components(separatedBy: " · ").map(SharePrivacy.shortPart)
            .filter { !$0.isEmpty && $0 != card.subject }
        if let total = number(system["memoryTotalGB"]), total > 0 { card.chips.append("\(Int(total.rounded())) GB memory") }
        var bars: [SharePanel.Row] = []
        if let gpu = number(system["gpuPercent"]) {
            bars.append(.init(label: "GPU", value: "\(Int(gpu.rounded()))%", fraction: min(1, gpu / 100)))
        }
        if let total = number(system["memoryTotalGB"]), total > 0, let free = number(system["memoryAvailableGB"]) {
            let used = max(0, total - free)
            bars.append(.init(label: "Memory", value: "\(Int(used.rounded())) GB", fraction: min(1, used / total)))
        }
        if !bars.isEmpty { card.panels.append(SharePanel(id: "load", title: "Load", rows: bars)) }
        let watts = number(system["powerWatts"])
        let throughput = number(totals["throughput"])
        if let watts {
            card.figures.append(ShareFigure(id: "power", label: "Power", value: grouped(watts), unit: "W", grade: "measured"))
        }
        if let throughput {
            card.figures.append(ShareFigure(id: "throughput", label: "Throughput", value: fixed(throughput), unit: "tok/s",
                                            grade: grade(totals["figures"], "generationTPS") ?? "calculated"))
        }
        if let watts, watts > 0, let throughput, throughput > 0 {
            card.figures.append(ShareFigure(id: "perWattHour", label: "Tokens per watt-hour", value: grouped(throughput * 3600 / watts),
                                            grade: "calculated"))
        }
        let running = servers.filter { ($0["status"] as? String) == "online" && string($0["model"]) != nil }
        card.lines = options.shows("models") && !running.isEmpty
            ? [running.map { model(string($0["model"]) ?? "", options) }.joined(separator: " · ")] : []
        card.span = "This moment"
        card.footer = running.isEmpty ? "No model running" : "\(running.count) \(running.count == 1 ? "model" : "models") running"
        card.fields = [
            ShareField(id: "machineNames", label: "Machine name", detail: "Off: shown as \(hardware)", on: true),
            ShareField(id: "load", label: "GPU and memory bars", detail: bars.map { "\($0.label) \($0.value ?? "")" }.joined(separator: ", "), on: true),
            ShareField(id: "power", label: "Power", detail: watts.map { "\(grouped($0)) W" } ?? "not reported", on: true),
            ShareField(id: "throughput", label: "Throughput", detail: throughput.map { "\(fixed($0)) tok/s" } ?? "not reported", on: true),
            ShareField(id: "perWattHour", label: "Tokens per watt-hour", detail: watts == nil ? "needs the power" : "worked out from the two above", on: true),
            ShareField(id: "models", label: "Models running", detail: "\(running.count)", on: true),
            ShareField(id: "modelNames", label: "Model names",
                       detail: "Off: “\(SharePrivacy.modelAlias(running.first.flatMap { string($0["model"]) } ?? "Qwen3-30B"))”", on: true),
            ShareField(id: "date", label: "Date", detail: "The day only", on: true),
        ]
        return finish(card, options, now: now, names: names)
    }

    /// A model's name, or what it is when names are left out.
    static func model(_ name: String, _ options: ShareOptions) -> String {
        options.shows("modelNames") ? name : SharePrivacy.modelAlias(name)
    }

    // MARK: Server

    /// An inference server card from one entry of a status report's `servers`. The port is never on it.
    static func server(_ server: [String: Any], report: [String: Any], options: ShareOptions, now: Date = Date(),
                       names: [String]) -> ShareCard {
        let figures = server["figures"]
        let extras = server["extras"] as? [String: Any] ?? [:]
        let engine = string(server["engine"]) ?? "Engine"
        var card = ShareCard(kind: .server, title: ShareKind.server.title)
        card.subject = model(string(server["model"]) ?? "No model loaded", options)
        card.chips = [[engine, string(server["version"])].compactMap { $0 }.joined(separator: " "), SharePrivacy.hardware(report["chip"] as? String)]
        if let tps = number(server["generationTPS"]) {
            card.tiles.append(ShareFigure(id: "generation", label: "Generation", value: fixed(tps), unit: "tok/s", grade: grade(figures, "generationTPS")))
        }
        if let tps = number(server["promptTPS"]) {
            card.tiles.append(ShareFigure(id: "prompt", label: "Prompt", value: fixed(tps), unit: "tok/s", grade: grade(figures, "promptTPS")))
        }
        let firstToken = number(extras["firstToken"]) ?? number(server["firstToken"])
        if let firstToken {
            card.figures.append(ShareFigure(id: "firstToken", label: "First token, typical", value: seconds(firstToken),
                                            grade: grade(figures, "firstToken") ?? "measured"))
        }
        if let written = number(server["tokensGenerated"]) {
            card.figures.append(ShareFigure(id: "tokens", label: "Tokens written", value: compact(written), grade: grade(figures, "tokensGenerated")))
        }
        if let cache = number(server["cacheHitRate"]) {
            card.figures.append(ShareFigure(id: "cache", label: "Prompt cache share", value: "\(Int((cache * 100).rounded()))%",
                                            grade: grade(figures, "cacheHitRate")))
        }
        if let served = number(server["requestsServed"]) {
            card.figures.append(ShareFigure(id: "requests", label: "Requests served", value: grouped(served), grade: grade(figures, "requestsServed")))
        }
        if let memory = number(server["memoryUsedGB"]) {
            card.figures.append(ShareFigure(id: "memory", label: "Model memory", value: fixed(memory), unit: "GB", grade: grade(figures, "memoryUsedGB")))
        }
        card.span = "This moment"
        card.footer = "No port, no address"
        card.fields = [
            ShareField(id: "modelNames", label: "Model name", detail: string(server["model"]) ?? "", on: true),
            ShareField(id: "generation", label: "Generation speed", detail: card.tiles.first { $0.id == "generation" }.map { "\($0.value) tok/s" } ?? "not reported", on: true),
            ShareField(id: "prompt", label: "Prompt speed", detail: card.tiles.first { $0.id == "prompt" }.map { "\($0.value) tok/s" } ?? "not reported", on: true),
            ShareField(id: "firstToken", label: "First token", detail: firstToken.map(seconds) ?? "not timed", on: true),
            ShareField(id: "tokens", label: "Tokens written", detail: "", on: true),
            ShareField(id: "cache", label: "Prompt cache share", detail: "", on: true),
            ShareField(id: "requests", label: "Requests served", detail: "Off by default", on: true),
            ShareField(id: "memory", label: "Model memory", detail: "", on: true),
            ShareField(id: "date", label: "Date", detail: "The day only", on: true),
        ]
        return finish(card, options, now: now, names: names)
    }

    // MARK: Speed

    /// One model's speed over a range, from the Performance page's answer (`/performance?range=`).
    static func speed(performance: [String: Any], model name: String?, report: [String: Any], options: ShareOptions,
                      now: Date = Date(), names: [String]) -> ShareCard {
        let models = performance["models"] as? [[String: Any]] ?? []
        let entry = models.first { name != nil && ($0["name"] as? String) == name } ?? models.first ?? performance["all"] as? [String: Any] ?? [:]
        let modelName = string(entry["name"]) ?? "All models"
        var card = ShareCard(kind: .speed, title: ShareKind.speed.title)
        card.subject = modelName == "All" ? "All models" : model(modelName, options)
        // No hardware chip: the models may run on other machines than the one sharing, so this one's
        // hardware would say the wrong thing.
        card.chips = []
        if let write = number(entry["typicalWrite"]) {
            card.headline = ShareFigure(id: "writing", label: "writing, typical", value: fixed(write), unit: "tok/s", grade: "averaged")
        }
        if let first = number(entry["typicalFirstToken"]) {
            let slow = number(entry["slowFirstToken"]).map { " / \(seconds($0))" } ?? ""
            card.figures.append(ShareFigure(id: "firstToken", label: "First token, typical / slow", value: seconds(first) + slow, grade: "timed"))
        }
        if let read = number(entry["typicalRead"]) {
            card.figures.append(ShareFigure(id: "reading", label: "Prompt reading, typical", value: grouped(read), unit: "tok/s", grade: "averaged"))
        }
        if let cache = number(entry["cacheRate"]) {
            card.figures.append(ShareFigure(id: "cache", label: "Prompt cache share", value: "\(Int((cache * 100).rounded()))%", grade: "calculated"))
        }
        if let perWh = number(entry["tokensPerWattHour"]) ?? number(performance["tokensPerWattHour"]) {
            card.figures.append(ShareFigure(id: "perWattHour", label: "Tokens per watt-hour", value: grouped(perWh), grade: "calculated"))
        }
        let trend = (performance["trend"] as? [[String: Any]] ?? []).filter { ($0["model"] as? String) == modelName }
        let points = trend.compactMap { number($0["speed"]) }
        if points.count >= 2 { card.series = ShareSeries(label: "Writing speed by day", style: "line", points: points) }
        card.span = spanText(performance["range"] as? String)
        card.footer = card.span
        card.fields = [
            ShareField(id: "modelNames", label: "Model name", detail: modelName, on: true),
            ShareField(id: "writing", label: "Writing speed", detail: card.headline.map { "\($0.value) tok/s" } ?? "not known", on: true),
            ShareField(id: "firstToken", label: "First token", detail: "", on: true),
            ShareField(id: "reading", label: "Prompt reading", detail: "", on: true),
            ShareField(id: "cache", label: "Prompt cache share", detail: "", on: true),
            ShareField(id: "perWattHour", label: "Tokens per watt-hour", detail: "", on: true),
            ShareField(id: "chart", label: "Speed by day chart", detail: "\(points.count) days", on: true),
            ShareField(id: "date", label: "Date", detail: "The day only", on: true),
        ]
        return finish(card, options, now: now, names: names)
    }

    /// "This month", "Over the last 30 days"… for a Usage page range id.
    static func spanText(_ range: String?) -> String {
        switch range {
        case "all": return "All time"
        case "thisMonth": return "This month"
        case "last30Days": return "Over the last 30 days"
        case "last7Days": return "Over the last 7 days"
        case "last3Days": return "Over the last 3 days"
        case "today": return "Today"
        default: return "Recently"
        }
    }

    // MARK: Usage

    /// "yyyy-MM-dd" in the machine's own time zone, the key `/usage` keeps days under.
    static func dayKey(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// The Usage page's top tiles over a range, from `/usage`: tokens, requests, prompt cache, streak and the busiest
    /// day, with tokens by day and the models that wrote most. Clients are never named.
    static func usage(_ answer: [String: Any], range rangeID: String, report: [String: Any]?, options: ShareOptions,
                      now: Date = Date(), names: [String]) -> ShareCard {
        let range = UsageRange(rawValue: rangeID) ?? .last30Days
        let days = answer["days"] as? [String: [String: Any]] ?? [:]
        let from = range.start(now: now).map(dayKey)
        let kept = days.filter { from == nil || $0.key >= from! }
        func value(_ day: [String: Any], _ key: String) -> Double { number(day[key]) ?? 0 }
        func total(_ day: [String: Any]) -> Double { value(day, "prompt") + value(day, "output") }
        let prompt = kept.values.reduce(0) { $0 + value($1, "prompt") }
        let output = kept.values.reduce(0) { $0 + value($1, "output") }
        let cached = kept.values.reduce(0) { $0 + value($1, "cached") }
        let requests = kept.values.reduce(0) { $0 + value($1, "requests") }
        let busiest = kept.filter { total($0.value) > 0 }.max { total($0.value) < total($1.value) }
        // The longest run of days with use, over every day kept.
        let used = days.filter { total($0.value) > 0 }.keys.sorted()
        var longest = 0, run = 0, previous: Date?
        let calendar = Calendar.current
        let parse = DateFormatter()
        parse.locale = Locale(identifier: "en_US_POSIX")
        parse.dateFormat = "yyyy-MM-dd"
        for key in used {
            guard let date = parse.date(from: key) else { continue }
            run = previous.flatMap { calendar.dateComponents([.day], from: $0, to: date).day } == 1 ? run + 1 : 1
            longest = max(longest, run)
            previous = date
        }
        let streak = Int(number(answer["streak"]) ?? 0)

        var card = ShareCard(kind: .usage, title: ShareKind.usage.title)
        card.subject = "Local AI usage"
        card.chips = [scopeChip(report)]
        card.tiles = [
            ShareFigure(id: "tokens", label: "Tokens", value: compact(prompt + output), grade: "measured",
                        detail: "\(compact(output)) written"),
            ShareFigure(id: "usageRequests", label: "Requests", value: grouped(requests), grade: "measured"),
            ShareFigure(id: "cache", label: "Prompt cache", value: prompt > 0 ? "\(Int((cached / prompt * 100).rounded()))%" : "–",
                        grade: "calculated", detail: "\(compact(cached)) from cache"),
            ShareFigure(id: "streak", label: "Streak", value: "\(streak) \(streak == 1 ? "day" : "days")",
                        detail: "longest \(longest) \(longest == 1 ? "day" : "days")"),
        ]
        if let busiest {
            let shown = parse.date(from: busiest.key).map(day) ?? busiest.key
            card.tiles.append(ShareFigure(id: "busiest", label: "Busiest day", value: compact(total(busiest.value)),
                                          detail: options.shows("date") ? shown : "tokens in one day"))
        }
        // Tokens by day, oldest first; at most the last 60 days so the bars stay readable.
        let keys = kept.keys.sorted().suffix(60)
        if keys.count >= 2 {
            let points = keys.map { total(kept[$0] ?? [:]) }
            card.series = ShareSeries(label: "Tokens by day", style: "bars", points: points,
                                      highlight: busiest.flatMap { keys.firstIndex(of: $0.key).map { $0 - keys.startIndex } })
        }
        var models: [String: Double] = [:]
        for day in kept.values {
            for (name, count) in day["models"] as? [String: Any] ?? [:] { models[name, default: 0] += number(count) ?? 0 }
        }
        let top = models.filter { $0.value > 0 }.sorted { $0.value > $1.value }.prefix(4)
        if !top.isEmpty {
            card.table = ShareTable(columns: ["Model", "Tokens"], rows: top.map { [model($0.key, options), compact($0.value)] })
        }
        card.span = spanText(range.rawValue)
        card.footer = card.span
        card.fields = [
            ShareField(id: "tokens", label: "Tokens", detail: compact(prompt + output), on: true),
            ShareField(id: "usageRequests", label: "Requests", detail: grouped(requests), on: true),
            ShareField(id: "cache", label: "Prompt cache", detail: card.tiles.first { $0.id == "cache" }?.value ?? "", on: true),
            ShareField(id: "streak", label: "Streak", detail: "\(streak) now, \(longest) longest", on: true),
            ShareField(id: "busiest", label: "Busiest day", detail: busiest.map { compact(total($0.value)) } ?? "none yet", on: true),
            ShareField(id: "chart", label: "Tokens by day chart", detail: "\(keys.count) days", on: true),
            ShareField(id: "table", label: "Top models", detail: "\(top.count)", on: true),
            ShareField(id: "modelNames", label: "Model names", detail: top.first.map { "Off: “\(SharePrivacy.modelAlias($0.key))”" } ?? "", on: true),
            ShareField(id: "date", label: "Date", detail: "The day only", on: true),
        ]
        return finish(card, options, now: now, names: names)
    }

    // MARK: Week in review

    /// The last seven days in one picture, made to be posted: tokens, the busiest model, tokens per watt-hour and
    /// Gizmo's level, over a bar for each day. `usage` is `/usage`, `performance` is `/performance?range=last7Days`
    /// and `gizmo` is `/gizmo`; a part that has nothing to say is left off.
    static func week(usage: [String: Any], performance: [String: Any], gizmo: [String: Any], report: [String: Any]?,
                     options: ShareOptions, now: Date = Date(), names: [String]) -> ShareCard {
        let days = usage["days"] as? [String: [String: Any]] ?? [:]
        let calendar = Calendar.current, today = calendar.startOfDay(for: now)
        // Seven keys, oldest first, so a day with no use still gets its (empty) bar.
        let keys = (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }.map(dayKey)
        func value(_ day: [String: Any], _ key: String) -> Double { number(day[key]) ?? 0 }
        func total(_ key: String) -> Double { days[key].map { value($0, "prompt") + value($0, "output") } ?? 0 }
        let tokens = keys.reduce(0) { $0 + total($1) }
        let output = keys.reduce(0) { $0 + (days[$1].map { value($0, "output") } ?? 0) }
        var models: [String: Double] = [:]
        for key in keys {
            for (name, count) in days[key]?["models"] as? [String: Any] ?? [:] { models[name, default: 0] += number(count) ?? 0 }
        }
        // Ties go to the name first in the alphabet, so the card reads the same each time it is made.
        let busiest = models.filter { $0.value > 0 }.min { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        let perWattHour = number(performance["tokensPerWattHour"])
        // "Level 5 · 48M of 60M · …" while there is a next level, "Top level: Name" at the top.
        let levelDetail = string(gizmo["levelDetail"]) ?? "", levelTitle = string(gizmo["levelTitle"]) ?? ""
        let level = levelDetail.components(separatedBy: " · ").first.flatMap { $0.hasPrefix("Level ") ? $0 : nil }
            ?? (levelTitle.hasPrefix("Top level: ") ? "Top level" : nil)
        let hero = (string(gizmo["heroDetail"]) ?? "").components(separatedBy: " · ")
        let levelName = levelTitle.hasPrefix("Top level: ") ? String(levelTitle.dropFirst("Top level: ".count))
            : hero.count > 1 && hero[1] != "Gizmo" ? hero[1] : ""

        var card = ShareCard(kind: .week, title: ShareKind.week.title)
        card.subject = "My week of local AI"
        card.chips = [scopeChip(report)]
        card.tiles = [ShareFigure(id: "tokens", label: "Tokens", value: compact(tokens), grade: "measured",
                                  detail: "\(compact(output)) written")]
        // A model's name can be long, so it gets a line of its own and not a tile made for a number.
        if let busiest, options.shows("busiestModel") {
            let share = tokens > 0 ? Int((busiest.value / tokens * 100).rounded()) : 0
            card.lines = ["Busiest model: \(model(busiest.key, options)), \(compact(busiest.value)) tokens"
                + (share > 0 && share <= 100 ? " (\(share)% of the week)" : "")]
        }
        if let perWattHour, perWattHour > 0 {
            card.tiles.append(ShareFigure(id: "perWattHour", label: "Tokens per watt-hour", value: grouped(perWattHour),
                                          grade: "calculated", detail: "this machine"))
        }
        if let level {
            card.tiles.append(ShareFigure(id: "gizmoLevel", label: "Gizmo", value: level, detail: levelName))
        }
        let points = keys.map(total)
        let top = points.max() ?? 0
        if top > 0 {
            card.series = ShareSeries(label: "Tokens by day", style: "bars", points: points, highlight: points.firstIndex(of: top))
        }
        card.span = "The last 7 days"
        card.footer = string(gizmo["streakTitle"]).flatMap { $0.hasPrefix("0-day") ? nil : $0 } ?? card.span
        card.fields = [
            ShareField(id: "tokens", label: "Tokens", detail: compact(tokens), on: true),
            ShareField(id: "busiestModel", label: "Busiest model", detail: busiest.map { compact($0.value) } ?? "none yet", on: true),
            ShareField(id: "perWattHour", label: "Tokens per watt-hour", detail: perWattHour.map { grouped($0) } ?? "not measured", on: true),
            ShareField(id: "gizmoLevel", label: "Gizmo's level", detail: level ?? "none yet", on: true),
            ShareField(id: "chart", label: "Tokens by day chart", detail: "7 days", on: true),
            ShareField(id: "modelNames", label: "Model names", detail: busiest.map { "Off: “\(SharePrivacy.modelAlias($0.key))”" } ?? "", on: true),
            ShareField(id: "date", label: "Date", detail: "The day only", on: true),
        ]
        return finish(card, options, now: now, names: names)
    }

    /// The machine a count is from, by its hardware, or "Every machine" for the whole mesh's.
    static func scopeChip(_ report: [String: Any]?) -> String {
        report.map { SharePrivacy.hardware($0["chip"] as? String) } ?? "Every machine"
    }

    // MARK: Cloud

    /// What the same tokens would have cost from the cloud, from `/costs?range=`: on a cloud API (the model picked on
    /// the Usage page) and each local model on its cloud twin ("Your Models in the Cloud").
    static func cloud(_ costs: [String: Any], range rangeID: String, report: [String: Any]?, options: ShareOptions,
                      now: Date = Date(), names: [String]) -> ShareCard {
        var card = ShareCard(kind: .cloud, title: ShareKind.cloud.title)
        let cloudModel = (costs["model"] as? [String: Any]).flatMap { string($0["name"]) } ?? "a cloud model"
        func dollars(_ value: Double) -> String { value >= 1000 ? "$" + grouped(value) : String(format: "$%.2f", value) }
        card.subject = "Run locally"
        card.chips = [scopeChip(report)]
        if let cost = number(costs["cost"]) {
            card.headline = ShareFigure(id: "api", label: "on \(cloudModel)", value: dollars(cost), grade: "calculated")
            card.lines = ["What these tokens would have cost on a cloud API"]
        }
        // Only the models that have a cloud twin; the rest have nothing to compare with.
        let twins = (costs["twins"] as? [[String: Any]] ?? []).filter { string($0["twin"]) != nil }
        if let twinsCost = number(costs["twinsCost"]), !twins.isEmpty {
            card.figures.append(ShareFigure(id: "twins", label: "Your models in the cloud", value: dollars(twinsCost), grade: "calculated",
                                            detail: "each model on its cloud twin"))
            card.table = ShareTable(columns: ["Your model", "Cloud twin", "Cost"], rows: twins.prefix(5).map { twin in
                let local = string(twin["local"]) ?? ""
                let estimated = (twin["estimated"] as? Bool) == true ? " est." : ""
                return [model(local, options), string(twin["twin"]) ?? "",
                        number(twin["cost"]).map { dollars($0) + estimated } ?? "–"]
            })
        }
        card.span = spanText(rangeID)
        card.footer = "Prices from OpenRouter"
        card.fields = [
            ShareField(id: "api", label: "On a cloud API", detail: card.headline.map { "\($0.value) on \(cloudModel)" } ?? "not worked out yet", on: true),
            ShareField(id: "twins", label: "Your models in the cloud", detail: card.figures.first?.value ?? "no twins", on: true),
            ShareField(id: "table", label: "Model by model", detail: "\(min(twins.count, 5)) models", on: true),
            ShareField(id: "modelNames", label: "Your model names", detail: twins.first.flatMap { string($0["local"]) }
                .map { "Off: “\(SharePrivacy.modelAlias($0))”" } ?? "", on: true),
            ShareField(id: "date", label: "Date", detail: "The day only", on: true),
        ]
        return finish(card, options, now: now, names: names)
    }

    // MARK: Gizmo

    /// Gizmo's day, from `/gizmo`: input and output today, lifetime tokens, its stage and outfit (drawn beside them).
    static func gizmo(_ answer: [String: Any], options: ShareOptions, now: Date = Date(), names: [String]) -> ShareCard {
        var card = ShareCard(kind: .gizmo, title: ShareKind.gizmo.title)
        let tiles = answer["tiles"] as? [[String: Any]] ?? []
        func tile(_ title: String) -> [String: Any]? { tiles.first { ($0["title"] as? String) == title } }
        let ids = [("INPUT TODAY", "inputToday", "Input today"), ("OUTPUT TODAY", "outputToday", "Output today"),
                   ("GOLD TODAY", "goldToday", "Gold today"), ("LIFETIME", "lifetime", "Lifetime")]
        for (title, id, label) in ids {
            guard let found = tile(title), let value = string(found["value"]) else { continue }
            card.tiles.append(ShareFigure(id: id, label: label, value: value, grade: id == "goldToday" ? nil : "measured",
                                          detail: string(found["detail"]) ?? ""))
        }
        card.subject = "Gizmo"
        card.chips = [string(answer["heroDetail"]).map { $0.replacingOccurrences(of: " · Gizmo", with: "") } ?? "",
                      string(answer["streakTitle"]) ?? ""].filter { !$0.isEmpty && !$0.hasPrefix("0-day") }
        if options.shows("speech"), let speech = string(answer["speech"]) { card.lines = ["“\(speech)”"] }
        card.span = "Today"
        card.footer = string(answer["stars"]) ?? ""
        card.fields = [
            ShareField(id: "inputToday", label: "Input today", detail: string(tile("INPUT TODAY")?["value"]) ?? "", on: true),
            ShareField(id: "outputToday", label: "Output today", detail: string(tile("OUTPUT TODAY")?["value"]) ?? "", on: true),
            ShareField(id: "lifetime", label: "Lifetime", detail: string(tile("LIFETIME")?["value"]) ?? "", on: true),
            ShareField(id: "goldToday", label: "Gold today", detail: string(tile("GOLD TODAY")?["value"]) ?? "", on: true),
            ShareField(id: "speech", label: "What Gizmo says", detail: "", on: true),
            ShareField(id: "date", label: "Date", detail: "The day only", on: true),
        ]
        return finish(card, options, now: now, names: names)
    }

    /// What the picture needs to draw Gizmo: its stage, mood and outfit. Nothing else from the Gizmo page.
    static func gizmoFigure(_ answer: [String: Any]) -> [String: Any] {
        ["stage": number(answer["stage"]) ?? 0, "mood": string(answer["mood"]) ?? "content",
         "wear": answer["wearing"] as? [String] ?? []]
    }

    // MARK: Doctor

    /// One of the Doctor's findings as a verdict: what slowed things down, the figures it rests on, and what to
    /// try. The text is the Doctor's own, with names, addresses and ports put in plain words.
    static func doctor(_ finding: [String: Any], report: [String: Any], machineName: String?, options: ShareOptions,
                       now: Date = Date(), names: [String]) -> ShareCard {
        var card = ShareCard(kind: .doctor, title: ShareKind.doctor.title)
        let hardware = SharePrivacy.hardware(report["chip"] as? String)
        var map: [String: String] = [:]
        for name in names { map[name] = "" }
        if let machineName, !machineName.isEmpty { map[machineName] = options.shows("machineNames") ? machineName : hardware }
        if let host = report["host"] as? String, !host.isEmpty { map[host] = options.shows("machineNames") ? host : hardware }
        let subject = finding["subject"] as? String
        if let subject, !subject.isEmpty, !options.shows("modelNames") { map[subject] = SharePrivacy.modelAlias(subject) }
        func clean(_ text: String) -> String { SharePrivacy.scrub(text, map) }
        card.subject = clean(finding["title"] as? String ?? "")
        let severity = finding["severity"] as? Int ?? 1
        card.chips = [options.shows("machineNames") ? (machineName ?? hardware) : hardware,
                      severity >= 3 ? "Serious" : severity == 2 ? "Slowing things down" : "Worth knowing"]
        if let subject, !subject.isEmpty { card.chips.insert(options.shows("modelNames") ? subject : SharePrivacy.modelAlias(subject), at: 1) }
        let evidence = clean(finding["evidence"] as? String ?? "")
        let advice = clean(finding["advice"] as? String ?? "")
        let fix = advice.range(of: ". ").map { String(advice[..<$0.lowerBound]) + "." } ?? advice
        if options.shows("evidence"), !evidence.isEmpty { card.lines.append(evidence) }
        if options.shows("advice"), !fix.isEmpty { card.lines.append("What to try: " + fix) }
        card.span = "From the Doctor's finding"
        card.footer = "Plain rules over what Tokenmeter measured"
        card.fields = [
            ShareField(id: "machineNames", label: "Machine name", detail: "Off: shown by its hardware", on: true),
            ShareField(id: "modelNames", label: "Model name", detail: subject == nil ? "none" : "Off: by its size", on: true),
            ShareField(id: "evidence", label: "The figures it rests on", detail: evidence.isEmpty ? "none" : "\(evidence.count) letters", on: true),
            ShareField(id: "advice", label: "What to try", detail: fix.isEmpty ? "none" : "the first sentence", on: true),
            ShareField(id: "date", label: "Date", detail: "The day only", on: true),
        ]
        return finish(card, options, now: now, names: names)
    }

    // MARK: Machine Cup

    /// Gizmo's weekly Machine Cup between your own machines: the score, and each round's figures with who took
    /// it. Machines go by their hardware unless their names are ticked.
    static func cup(_ battle: [String: Any], hardware: [String: String], options: ShareOptions, now: Date = Date(), names: [String]) -> ShareCard {
        var card = ShareCard(kind: .cup, title: ShareKind.cup.title)
        let machines = battle["machines"] as? [String] ?? []
        let shown = machines.enumerated().map { index, name in
            options.shows("machineNames") ? name : hardware[name].map { SharePrivacy.hardware($0) } ?? "Machine \(index + 1)"
        }
        let rounds = battle["rounds"] as? [[String: Any]] ?? []
        var wins = Array(repeating: 0, count: machines.count)
        for round in rounds { if let winner = round["winner"] as? Int, winner >= 0, winner < wins.count { wins[winner] += 1 } }
        if machines.isEmpty {
            card.lines = [(battle["waiting"] as? String).map { SharePrivacy.scrub($0, [:]) } ?? "No cup yet."]
        } else {
            card.subject = shown.joined(separator: " vs ")
            card.headline = ShareFigure(id: "score", label: "rounds won", value: wins.map(String.init).joined(separator: " – "))
            var table = ShareTable(columns: [""] + shown, rows: [[""] + shown])
            for round in rounds {
                let values = round["values"] as? [String] ?? []
                let winner = round["winner"] as? Int ?? -1
                table.rows.append([round["title"] as? String ?? ""] + values.enumerated().map { $0.offset == winner ? $0.element + " ✓" : $0.element })
            }
            card.table = table
        }
        card.span = "This week"
        card.footer = "Your own machines, how well they worked, never how much"
        card.fields = [
            ShareField(id: "machineNames", label: "Machine names", detail: "Off: shown by their hardware", on: true),
            ShareField(id: "score", label: "Score", detail: wins.map(String.init).joined(separator: " – "), on: true),
            ShareField(id: "table", label: "The rounds", detail: "\(rounds.count) rounds", on: true),
            ShareField(id: "date", label: "Date", detail: "The day only", on: true),
        ]
        return finish(card, options, now: now, names: names)
    }

    // MARK: On Battery

    /// "2 h 10 min", "45 min", "under a minute".
    static func duration(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded(.down))
        if minutes < 1 { return "under a minute" }
        if minutes < 60 { return "\(minutes) min" }
        let rest = minutes % 60
        return "\(minutes / 60) h" + (rest > 0 ? " \(rest) min" : "")
    }

    /// One stretch on battery (`BatteryLog`): how long, what was written, what it drew, and the charge it used.
    /// Machines go by their hardware unless the name is ticked; the day is the stretch's own.
    static func battery(_ session: BatterySession, live: Bool, hardware chip: String?, machineName: String?, options: ShareOptions,
                        names: [String]) -> ShareCard {
        var card = ShareCard(kind: .battery, title: ShareKind.battery.title)
        let hardware = SharePrivacy.hardware(chip)
        card.subject = options.shows("machineNames") ? (machineName ?? hardware) : hardware
        let perWattHour = session.perWattHour
        let hours = ShareFigure(id: "hours", label: "On battery", value: duration(session.seconds), grade: "timed")
        if let perWattHour {
            card.headline = ShareFigure(id: "perWattHour", label: "tokens written per watt-hour", value: grouped(perWattHour), grade: "calculated")
            card.tiles.append(hours)
        } else {
            card.headline = hours
        }
        card.tiles.append(ShareFigure(id: "tokens", label: "Tokens written", value: compact(Double(session.output)), grade: "measured"))
        let used = session.startPercent - session.endPercent
        card.tiles.append(ShareFigure(id: "charge", label: "Battery used", value: "\(Int(max(0, used).rounded()))%", grade: "measured",
                                      detail: "\(Int(session.startPercent.rounded()))% → \(Int(session.endPercent.rounded()))%"))
        if session.metered {
            card.figures.append(ShareFigure(id: "energy", label: "Energy drawn", value: session.wattHours >= 10 ? grouped(session.wattHours)
                                            : String(format: "%.1f", session.wattHours), unit: "Wh", grade: "measured"))
        }
        card.figures.append(ShareFigure(id: "prompt", label: "Prompt tokens read", value: compact(Double(session.prompt)), grade: "measured"))
        card.figures.append(ShareFigure(id: "requests", label: "Requests answered", value: grouped(Double(session.requests)), grade: "measured"))
        let top = session.models.filter { $0.value > 0 }.sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }.prefix(3)
        if options.shows("models"), !top.isEmpty { card.lines = [top.map { model($0.key, options) }.joined(separator: " · ")] }
        card.span = live ? "Unplugged now" : "Unplugged"
        card.footer = session.metered ? "Power from its own meter" : "No power reading"
        card.fields = [
            ShareField(id: "machineNames", label: "Machine name", detail: "Off: shown as \(hardware)", on: true),
            ShareField(id: "perWattHour", label: "Tokens per watt-hour", detail: perWattHour.map { grouped($0) } ?? "needs a power reading", on: true),
            ShareField(id: "hours", label: "Time on battery", detail: duration(session.seconds), on: true),
            ShareField(id: "tokens", label: "Tokens written", detail: grouped(Double(session.output)), on: true),
            ShareField(id: "charge", label: "Battery used", detail: "\(Int(session.startPercent.rounded()))% to \(Int(session.endPercent.rounded()))%", on: true),
            ShareField(id: "energy", label: "Energy drawn", detail: session.metered ? String(format: "%.1f Wh", session.wattHours) : "not metered", on: true),
            ShareField(id: "prompt", label: "Prompt tokens read", detail: grouped(Double(session.prompt)), on: true),
            ShareField(id: "requests", label: "Requests answered", detail: "Off by default", on: true),
            ShareField(id: "models", label: "Models", detail: "\(top.count)", on: true),
            ShareField(id: "modelNames", label: "Model names", detail: "Off: by their size", on: true),
            ShareField(id: "date", label: "Date", detail: "The day only", on: true),
        ]
        return finish(card, options, now: session.end, names: names)
    }

    // MARK: Standard Run

    /// A Tuning Lab run made as Standard Run v1 (`LabRecipe`): the same five tests on anyone's machine, so the
    /// card says what it is and which recipe, and the figures mean the same thing everywhere.
    static func standard(_ run: LabRun, hardware chip: String?, machineName: String?, options: ShareOptions, names: [String]) -> ShareCard {
        var card = ShareCard(kind: .standard, title: ShareKind.standard.title)
        let hardware = SharePrivacy.hardware(chip)
        card.subject = model(run.model, options)
        card.chips = [options.shows("machineNames") ? (machineName ?? hardware) : hardware, run.engine, "Recipe \(LabRecipe.standard)"]
        func figure(_ test: LabTest, together: Int = 1, _ key: String) -> LabFigure? {
            run.results.first { $0.test == test && $0.together == together }?.figures.first { $0.key == key }
        }
        func value(_ figure: LabFigure) -> String { figure.unit == "s" ? seconds(figure.median) : figure.unit == "%" ? "\(Int(figure.median.rounded()))%" : fixed(figure.median) }
        func grade(_ figure: LabFigure) -> String { figure.grade.lowercased() }
        let rows: [(id: String, label: String, figure: LabFigure?)] = [
            ("writeSpeed", "Writing speed, long reply", figure(.reply, "writeSpeed")),
            ("firstToken", "First token", figure(.short, "firstToken")),
            ("readSpeed", "Reading 8K, cold", figure(.cold, "readSpeed")),
            ("cached", "Prompt cached", figure(.warm, "cached")),
            ("throughput", "Four at once", figure(.atOnce, together: 4, "throughput")),
            ("perToken", "Energy per token, long reply", figure(.reply, "perToken")),
        ]
        for row in rows {
            guard let found = row.figure else { continue }
            let shown = ShareFigure(id: row.id, label: row.label, value: value(found), unit: found.unit == "s" || found.unit == "%" ? "" : found.unit,
                                    grade: grade(found))
            if row.id == "writeSpeed" { card.headline = shown } else if row.id == "perToken" { card.figures.append(shown) } else { card.tiles.append(shown) }
        }
        if options.shows("noisy"), !run.noisy.isEmpty {
            card.lines = ["May be off: " + run.noisy.prefix(2).map { SharePrivacy.scrub($0, [:]) }.joined(separator: " ")]
        }
        card.span = "One run"
        card.footer = "Fixed sizes, five repeats"
        card.fields = [
            ShareField(id: "machineNames", label: "Machine name", detail: "Off: shown as \(hardware)", on: true),
            ShareField(id: "modelNames", label: "Model name", detail: "Off: “\(SharePrivacy.modelAlias(run.model))”", on: true),
        ] + rows.map { ShareField(id: $0.id, label: $0.label, detail: $0.figure.map(value) ?? "not measured", on: true) } + [
            ShareField(id: "noisy", label: "Why it may be off", detail: run.noisy.isEmpty ? "nothing noted" : "\(run.noisy.count) noted", on: true),
            ShareField(id: "date", label: "Date", detail: "The day only", on: true),
        ]
        return finish(card, options, now: run.started, names: names)
    }

    // MARK: Standard runs (core-v2 and later)

    /// A kept standard run (`BenchRun`): stamped Standard only when the recipe ran to the end on a quiet machine,
    /// else Unofficial with the first reason. The chips name the recipe with its short hash, so a friend's card is
    /// compared only with a run of the same recipe.
    static func bench(_ run: BenchRun, hardware chip: String?, machineName: String?, options: ShareOptions, names: [String]) -> ShareCard {
        var card = ShareCard(kind: .bench, title: run.official ? "Standard Run" : "Standard Run · Unofficial")
        let hardware = SharePrivacy.hardware(chip)
        card.subject = model(run.model, options)
        let short = String(run.recipeHash.prefix(4))
        card.chips = [options.shows("machineNames") ? (machineName ?? hardware) : hardware, run.engine, "Recipe \(run.recipe) · \(short)"]
        if options.shows("bits"), let bits = run.fingerprint.value("bits") { card.chips.append(bits) }
        func value(_ figure: LabFigure) -> String {
            figure.unit == "s" ? seconds(figure.median) : figure.unit == "%" ? "\(Int(figure.median.rounded()))%" : fixed(figure.median)
        }
        // Core: the figures Standard Run v1 had. Other recipes: their headline, then each step's main figure.
        let core = run.recipe.hasPrefix("core-")
        var rows: [(id: String, label: String, figure: LabFigure?)] = core ? [
            ("writeSpeed", "Writing speed, long reply", run.figure("reply", "writeSpeed")),
            ("firstToken", "First token, short prompt", run.figure("short", "firstToken")),
            ("readSpeed", "Reading 8,192 tokens, cold", run.figure("cold", "readSpeed")),
            ("cached", "Prompt cached", run.figure("warm", "cached")),
            ("throughput", "Four at once", run.figure("atOnce-4", "throughput")),
            ("perToken", "Energy per token, long reply", run.figure("reply", "perToken")),
        ] : []
        if !core {
            let best = run.headline
            rows.append(("headline", best.map { headline in
                run.results.first { $0.figures.contains(headline) }.map { "\($0.title): \(headline.title.lowercased())" } ?? headline.title } ?? "", best))
            for result in run.results.prefix(6) where !result.skipped {
                let key = result.test == .atOnce ? "throughput" : BenchMath.mainKey(result.test)
                guard let figure = result.figures.first(where: { $0.key == key }), figure != best else { continue }
                rows.append((result.slot, result.title, figure))
            }
        }
        for row in rows {
            guard let found = row.figure else { continue }
            let shown = ShareFigure(id: row.id, label: row.label, value: value(found), unit: found.unit == "s" || found.unit == "%" ? "" : found.unit,
                                    grade: found.grade.lowercased())
            if row.id == "writeSpeed" || row.id == "headline" { card.headline = shown }
            else if row.id == "perToken" { card.figures.append(shown) } else { card.tiles.append(shown) }
        }
        if !run.official, options.shows("unofficial"), let first = run.unofficialBecause.first {
            card.lines = ["Unofficial: " + SharePrivacy.scrub(first, [:])]
        }
        if let saturated = run.saturated { card.lines.append(saturated) }
        // The file names the model, so it goes in only while the model's name does.
        if options.shows("resultFile"), options.shows("modelNames"), !run.results.allSatisfy({ $0.samples.isEmpty }) {
            card.bench = String(decoding: BenchFile.file(run), as: UTF8.self)
        }
        let skipped = run.results.filter(\.skipped).map(\.title)
        if !skipped.isEmpty { card.lines.append("Past this server's context: " + skipped.joined(separator: ", ")) }
        let repeats = run.results.map { $0.samples.count }
        card.span = run.stopped == nil ? "One run" : "Stopped part way"
        card.footer = "Prompts fitted to the tokenizer · \(repeats.min() ?? 0)–\(repeats.max() ?? 0) repeats · signed"
        card.fields = [
            ShareField(id: "machineNames", label: "Machine name", detail: "Off: shown as \(hardware)", on: true),
            ShareField(id: "modelNames", label: "Model name", detail: "Off: “\(SharePrivacy.modelAlias(run.model))”", on: true),
            ShareField(id: "bits", label: "Bits per weight", detail: run.fingerprint.value("bits") ?? "not known", on: true),
        ] + rows.map { ShareField(id: $0.id, label: $0.label, detail: $0.figure.map(value) ?? "not measured", on: true) } + [
            ShareField(id: "unofficial", label: "Why it is Unofficial", detail: run.official ? "it is Standard" : run.unofficialBecause.first ?? "", on: true),
            ShareField(id: "resultFile", label: "Signed result file inside", detail: "Every sample, for a friend's compare. Needs the model name", on: true),
            ShareField(id: "date", label: "Date", detail: "The day only", on: true),
        ]
        return finish(card, options, now: run.started, names: names)
    }

    // MARK: Topology

    /// The Topology lens as a card: clients, the Engine Proxy, engines and models, and the lines between them as
    /// they were seen. Ports, addresses and ids never; known client apps keep their product name, the user's own
    /// client names become "Client 1"…, and machines are "Machine 1"… unless their boxes are ticked.
    static func topology(_ map: [String: Any], options: ShareOptions, now: Date = Date(), names: [String]) -> ShareCard {
        var card = ShareCard(kind: .topology, title: ShareKind.topology.title)
        let nodes = map["nodes"] as? [[String: Any]] ?? []
        let edges = map["edges"] as? [[String: Any]] ?? []
        let frames = map["frames"] as? [[String: Any]] ?? []
        func count(_ kind: String) -> Int { nodes.filter { ($0["kind"] as? String) == kind }.count }
        let clients = count("client"), engines = count("engine"), models = count("model")
        card.subject = [clients > 0 ? "\(clients) \(clients == 1 ? "client" : "clients")" : nil,
                        "\(engines) \(engines == 1 ? "engine" : "engines")",
                        models > 0 ? "\(models) \(models == 1 ? "model" : "models")" : nil].compactMap { $0 }.joined(separator: " · ")
        card.span = "The last 24 hours"
        card.footer = "Only what was seen · ports never"

        // Machines by order, clients by order; ids become plain tokens.
        var replacements: [String: String] = [:]
        for name in names { replacements[name] = "" }
        var machineNumber = 0
        let shownFrames: [[String: Any]] = frames.map { frame in
            var frame = frame
            let parts = (frame["title"] as? String ?? "").components(separatedBy: " · ")
            machineNumber += 1
            let name = parts.first ?? ""
            let stand = options.shows("machineNames") ? name : "Machine \(machineNumber)"
            if !name.isEmpty { replacements[name] = stand }
            frame["title"] = ([stand] + parts.dropFirst()).joined(separator: " · ")
            frame["id"] = "m\(machineNumber)"
            return frame
        }
        var tokens: [String: String] = [:]
        func token(_ id: String) -> String {
            if let known = tokens[id] { return known }
            let made = "n\(tokens.count + 1)"
            tokens[id] = made
            return made
        }
        var clientNumber = 0
        let shownNodes: [[String: Any]] = nodes.map { node in
            var node = node
            let kind = node["kind"] as? String ?? ""
            let title = node["title"] as? String ?? ""
            let detail = node["detail"] as? String ?? ""
            node["id"] = token(node["id"] as? String ?? "")
            switch kind {
            case "client":
                let known = SharePrivacy.knownClients.contains(title.lowercased())
                if !known && !options.shows("clientNames") {
                    clientNumber += 1
                    node["title"] = "Client \(clientNumber)"
                }
                let requests = detail.range(of: #"(\d+) requests?"#, options: .regularExpression).map { String(detail[$0]) }
                node["detail"] = options.shows("requestCounts") ? (requests ?? "") : (known || options.shows("clientNames") ? "" : "name hidden")
            case "proxy":
                node["title"] = "Engine Proxy"
                node["detail"] = ""
            case "engine":
                // "port 8080 · 11 of 14 visible" keeps what follows the port.
                node["detail"] = detail.components(separatedBy: " · ").filter { !$0.hasPrefix("port ") }.joined(separator: " · ")
            case "model":
                if !options.shows("modelNames") { node["title"] = SharePrivacy.modelAlias(title) }
                node["detail"] = detail.components(separatedBy: " · ")
                    .filter { !$0.hasPrefix("prefill via ") && !$0.hasPrefix("helper ") }.joined(separator: " · ")
            default: break
            }
            for key in ["title", "detail"] {
                node[key] = SharePrivacy.replaceWords(node[key] as? String ?? "", replacements)
            }
            return node
        }
        let shownEdges: [[String: Any]] = edges.compactMap { edge in
            guard let from = edge["from"] as? String, let to = edge["to"] as? String, tokens[from] != nil, tokens[to] != nil else { return nil }
            var edge = edge
            edge["from"] = tokens[from]
            edge["to"] = tokens[to]
            if !options.shows("requestCounts") { edge["requests"] = 0 }
            return edge
        }
        var scrubbed = map
        scrubbed["nodes"] = shownNodes
        scrubbed["edges"] = shownEdges
        scrubbed["frames"] = shownFrames
        if let empty = map["empty"] as? String { scrubbed["empty"] = SharePrivacy.replaceWords(empty, replacements) }
        if let data = try? JSONSerialization.data(withJSONObject: scrubbed) {
            card.topology = try? JSONDecoder().decode(TopologyMap.self, from: data)
        }
        let userClients = nodes.filter { ($0["kind"] as? String) == "client"
            && !SharePrivacy.knownClients.contains(($0["title"] as? String ?? "").lowercased()) }.count
        let requests = edges.filter { ($0["requests"] as? Int ?? 0) > 0 }.count
        card.fields = [
            ShareField(id: "machineNames", label: "Machine names", detail: "Off: Machine 1, Machine 2…", on: true),
            ShareField(id: "clientNames", label: "Your own client names", detail: userClients == 0 ? "none" : "Off: Client 1, Client 2…", on: true),
            ShareField(id: "modelNames", label: "Model names", detail: "\(models) \(models == 1 ? "model" : "models")", on: true),
            ShareField(id: "requestCounts", label: "Request counts", detail: requests == 0 ? "none" : "on \(requests) lines", on: true),
            ShareField(id: "date", label: "Date", detail: "The day only", on: true),
        ]
        return finish(card, options, now: now, names: names)
    }

    // MARK: Performance

    /// The Machine Room's Performance lens as a card: each panel a box, every bar as the lens shows it, and a
    /// figure an engine doesn't report still says so, never zero. Machines go by their hardware and models by
    /// their size unless their boxes are ticked.
    static func performance(campus: [String: Any], options: ShareOptions, now: Date = Date(), names: [String]) -> ShareCard {
        var card = ShareCard(kind: .performance, title: ShareKind.performance.title)
        let panels = (campus["measures"] as? [String: Any])?["panels"] as? [[String: Any]] ?? []
        let replacements = RoomScrub.replacements(campus: campus, options: options, names: names)
        let buildings = ((campus["scene"] as? [String: Any])?["buildings"] as? [[String: Any]] ?? []).compactMap { $0["model"] as? String }
        let ids = ["output": "panelOutput", "first": "panelFirst", "memory": "panelMemory", "power": "panelPower",
                   "heat": "panelHeat", "efficiency": "panelEfficiency"]
        var fields: [ShareField] = []
        for panel in panels {
            guard let source = panel["id"] as? String, let id = ids[source] else { continue }
            let title = panel["title"] as? String ?? ""
            let rows: [SharePanel.Row] = (panel["bars"] as? [[String: Any]] ?? []).prefix(6).map { bar in
                var name = bar["name"] as? String ?? ""
                if buildings.contains(name), !options.shows("modelNames") { name = SharePrivacy.modelAlias(name) }
                name = SharePrivacy.replaceWords(name, replacements)
                let share = number(bar["share"]) ?? -1
                let text = bar["text"] as? String ?? ""
                return share < 0 ? SharePanel.Row(label: name, value: nil, note: text, fraction: nil)
                                 : SharePanel.Row(label: name, value: text, note: nil, fraction: share)
            }
            card.panels.append(SharePanel(id: id, title: title, rows: rows))
            let measured = rows.filter { $0.fraction != nil }.count
            fields.append(ShareField(id: id, label: title.components(separatedBy: ",").first ?? title,
                                     detail: rows.isEmpty ? "nothing yet" : "\(measured) of \(rows.count) measured", on: true))
        }
        let plots = ((campus["campus"] as? [String: Any])?["plots"] as? [[String: Any]] ?? []).count
        card.subject = "\(plots) \(plots == 1 ? "machine" : "machines") · \(buildings.count) \(buildings.count == 1 ? "engine" : "engines")"
        card.span = campus["replay"] != nil ? "A replayed moment" : "This moment and the last hour"
        card.footer = "Not reported is never zero"
        card.fields = [ShareField(id: "machineNames", label: "Machine names", detail: "Off: shown by their hardware", on: true),
                       ShareField(id: "modelNames", label: "Model names", detail: "Off: by their size", on: true)]
            + fields + [ShareField(id: "date", label: "Date", detail: "The day only", on: true)]
        return finish(card, options, now: now, names: names)
    }

    // MARK: Machine Room

    /// The Machine Room: totals over the campus picture. The scene itself is `RoomScrub.scene`, sent beside it.
    static func room(campus: [String: Any], options: ShareOptions, now: Date = Date(), names: [String], scene: Any?) -> ShareCard {
        let room = campus["campus"] as? [String: Any] ?? [:]
        let facilities = room["facilities"] as? [[String: Any]] ?? []
        let plots = room["plots"] as? [[String: Any]] ?? []
        var card = ShareCard(kind: .room, title: ShareKind.room.title)
        card.subject = "\(plots.count) \(plots.count == 1 ? "machine" : "machines") · \(facilities.count) \(facilities.count == 1 ? "engine" : "engines")"
        func value(_ figure: Any?) -> Double? { number((figure as? [String: Any])?["value"]) }
        let throughput = facilities.compactMap { value($0["throughput"]) }.reduce(0, +)
        let active = facilities.compactMap { value($0["active"]) }.reduce(0, +)
        let waiting = facilities.compactMap { value($0["waiting"]) }.reduce(0, +)
        let watts = plots.compactMap { value($0["watts"]) }.reduce(0, +)
        if throughput > 0 { card.figures.append(ShareFigure(id: "throughput", label: "out", value: fixed(throughput), unit: "tok/s", grade: "measured")) }
        card.figures.append(ShareFigure(id: "busy", label: "answering", value: grouped(active), grade: "measured"))
        card.figures.append(ShareFigure(id: "waiting", label: "waiting", value: grouped(waiting), grade: "measured"))
        if watts > 0 { card.figures.append(ShareFigure(id: "power", label: "power", value: grouped(watts), unit: "W", grade: "measured")) }
        if campus["replay"] != nil { card.span = "A replayed moment" } else { card.span = "This moment" }
        card.footer = "A frozen snapshot, not live"
        card.fields = [
            ShareField(id: "machineNames", label: "Machine names", detail: "Off: shown by their hardware", on: true),
            ShareField(id: "modelNames", label: "Model names", detail: "\(facilities.count) \(facilities.count == 1 ? "engine" : "engines")", on: true),
            ShareField(id: "throughput", label: "Tokens a second", detail: fixed(throughput), on: true),
            ShareField(id: "busy", label: "Requests being answered", detail: grouped(active), on: true),
            ShareField(id: "waiting", label: "Requests waiting", detail: grouped(waiting), on: true),
            ShareField(id: "power", label: "Power and temperature", detail: watts > 0 ? "\(grouped(watts)) W" : "not reported", on: true),
            ShareField(id: "gizmo", label: "Gizmo", detail: "Off by default", on: true),
            ShareField(id: "date", label: "Date", detail: "The day only", on: true),
        ]
        return finish(card, options, now: now, names: names, extra: scene)
    }
}

/// The campus picture a room card is drawn from: the page's `scene`, with machines named by their hardware,
/// every id replaced by a plain token, and what names requests, tools or agents taken out.
enum RoomScrub {
    /// Keys whose text is an id: replaced by "m1", "b2"…, the same token wherever the same id appears.
    static let idKeys: Set<String> = ["id", "plot", "from", "to", "opens", "group", "facility", "machineID", "about"]
    /// Parts of the scene that name requests, tools, agents or MCP servers, or that only the live page uses. The
    /// roads between machines (`links`) stay, their ends turned into tokens like every other id.
    static let dropKeys: Set<String> = ["couriers", "guide", "mechanic", "tips", "say", "trips", "foot"]

    /// `replacements` maps each private name (machine names, addresses) to what stands for it.
    static func scene(_ campus: [String: Any], options: ShareOptions, replacements: [String: String]) -> [String: Any] {
        guard var scene = campus["scene"] as? [String: Any] else { return [:] }
        // Model names inside captions, when names are left out.
        var models: [String: String] = [:]
        for building in scene["buildings"] as? [[String: Any]] ?? [] {
            if let model = building["model"] as? String, !model.isEmpty { models[model] = SharePrivacy.modelAlias(model) }
        }
        if !options.shows("gizmo") { scene["guide"] = nil }
        var tokens: [String: String] = [:]
        func token(_ id: String) -> String {
            if let known = tokens[id] { return known }
            let made = "x\(tokens.count + 1)"
            tokens[id] = made
            return made
        }
        func clean(_ text: String) -> String {
            var text = text.replacingOccurrences(of: "This machine · ", with: "").replacingOccurrences(of: "This machine", with: "")
            text = SharePrivacy.replaceWords(text, replacements)
            if !options.shows("modelNames") { text = SharePrivacy.replaceWords(text, models) }
            return text
        }
        func walk(_ value: Any, key: String?) -> Any? {
            if let key, dropKeys.contains(key) { return nil }
            if let dict = value as? [String: Any] {
                var out: [String: Any] = [:]
                for (k, v) in dict { if let kept = walk(v, key: k) { out[k] = kept } }
                return out
            }
            if let list = value as? [Any] { return list.compactMap { walk($0, key: key) } }
            if let text = value as? String {
                if let key, idKeys.contains(key) { return token(text) }
                if key == "model", !options.shows("modelNames") { return SharePrivacy.modelAlias(text) }
                return clean(text)
            }
            return value
        }
        var out = walk(scene, key: nil) as? [String: Any] ?? [:]
        // A plot's title is its name in capitals, as the page draws it.
        out["plots"] = (out["plots"] as? [[String: Any]] ?? []).map { plot in
            var plot = plot
            if let name = plot["name"] as? String, !name.isEmpty { plot["title"] = name.uppercased() }
            return plot
        }
        if !options.shows("power") {
            out["plots"] = (out["plots"] as? [[String: Any]] ?? []).map { plot in
                var plot = plot
                plot["sub"] = (plot["sub"] as? String).map { sub in
                    sub.components(separatedBy: " · ").filter { !$0.hasSuffix(" W") && !$0.hasSuffix("°") }.joined(separator: " · ")
                }
                return plot
            }
        }
        return out
    }

    /// What stands for each machine: its name when names are on, its hardware otherwise ("RYZEN 9 7950X3D + RTX
    /// 4090" for the titles in capitals); addresses and host names become nothing.
    static func replacements(campus: [String: Any], options: ShareOptions, names: [String]) -> [String: String] {
        let plots = (campus["campus"] as? [String: Any])?["plots"] as? [[String: Any]] ?? []
        var map: [String: String] = [:]
        for name in names { map[name] = "" }
        for plot in plots {
            guard let name = plot["name"] as? String, !name.isEmpty else { continue }
            let chips = (plot["gpus"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
            let stand = options.shows("machineNames") ? name : SharePrivacy.hardware(([plot["chip"] as? String] + chips.map { Optional($0) })
                .compactMap { $0 }.first)
            map[name] = stand
        }
        return map
    }
}

// MARK: The picture's own copy of the card

/// A saved share picture carries its card as a PNG text chunk ("tokenmeter-share"), so a friend's Tokenmeter can
/// read the figures back. Only the card goes in: the same fields the picture shows. The web sheet and the KDE
/// window (Linux/flatpak/window/sharepicture.cpp) write the same chunk.
enum SharePNG {
    static let keyword = "tokenmeter-share"

    /// The PNG with the card's JSON after its header; the bytes unchanged when they aren't a PNG.
    static func embed(_ png: Data, card: Data) -> Data {
        let bytes = [UInt8](png)
        guard bytes.count >= 33, bytes.starts(with: signature) else { return png }
        // PNG text is Latin-1: anything past ASCII goes as \uXXXX, which JSON reads back the same.
        var text = ""
        for unit in (String(data: card, encoding: .utf8) ?? "{}").utf16 {
            text += unit < 0x80 ? String(UnicodeScalar(UInt8(unit))) : String(format: "\\u%04x", unit)
        }
        let data = [UInt8](keyword.utf8) + [0] + [UInt8](text.utf8)
        let typed = [UInt8]("tEXt".utf8) + data
        let chunk = bigEndian(UInt32(data.count)) + typed + bigEndian(crc32(typed))
        return Data(Array(bytes[0..<33]) + chunk + Array(bytes[33...]))
    }

    /// The card a picture carries, as JSON, or nil when it carries none.
    static func card(in png: Data) -> Data? {
        let bytes = [UInt8](png)
        guard bytes.starts(with: signature) else { return nil }
        var at = 8
        while at + 12 <= bytes.count {
            let length = Int(bytes[at]) << 24 | Int(bytes[at + 1]) << 16 | Int(bytes[at + 2]) << 8 | Int(bytes[at + 3])
            guard at + 12 + length <= bytes.count else { return nil }
            let type = String(decoding: bytes[(at + 4)..<(at + 8)], as: UTF8.self)
            if type == "tEXt" {
                let body = bytes[(at + 8)..<(at + 8 + length)]
                if let zero = body.firstIndex(of: 0), String(decoding: body[body.startIndex..<zero], as: UTF8.self) == keyword {
                    return Data(body[(zero + 1)...])
                }
            }
            if type == "IDAT" || type == "IEND" { return nil }
            at += 12 + length
        }
        return nil
    }

    static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    static func bigEndian(_ value: UInt32) -> [UInt8] {
        [UInt8(value >> 24 & 0xff), UInt8(value >> 16 & 0xff), UInt8(value >> 8 & 0xff), UInt8(value & 0xff)]
    }

    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xffff_ffff
        for byte in bytes {
            c ^= UInt32(byte)
            for _ in 0..<8 { c = c & 1 != 0 ? 0xedb8_8320 ^ (c >> 1) : c >> 1 }
        }
        return c ^ 0xffff_ffff
    }
}
