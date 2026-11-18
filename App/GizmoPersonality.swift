import Foundation

/// Gizmo's voice: which line to say, in which humor mode, for what just happened.
enum GizmoPersonality {
    enum HumorMode: String, Codable, CaseIterable, Identifiable {
        case sarcastic, wholesome, unhinged, corporate
        var id: String { rawValue }
        var title: String {
            switch self {
            case .sarcastic: return "Sarcastic"
            case .wholesome: return "Wholesome"
            case .unhinged: return "Unhinged"
            case .corporate: return "Corporate parody"
            }
        }
    }

    /// Rotate through the modes, one a day, or keep one.
    enum HumorSetting: String, Codable, CaseIterable, Identifiable {
        case rotate, sarcastic, wholesome, unhinged, corporate
        var id: String { rawValue }
        var title: String { self == .rotate ? "Rotate daily" : HumorMode(rawValue: rawValue)?.title ?? rawValue }

        /// The mode for `date`: a fixed one, or the next in turn each day.
        func mode(on date: Date = Date()) -> HumorMode {
            if let fixed = HumorMode(rawValue: rawValue) { return fixed }
            let day = Calendar.current.ordinality(of: .day, in: .era, for: date) ?? 0
            return HumorMode.allCases[day % HumorMode.allCases.count]
        }
    }

    /// What Gizmo is reacting to, most important last: a higher priority replaces what Gizmo is saying,
    /// a lower one waits for the next time the page opens.
    enum Trigger: String, Codable, CaseIterable {
        case pageOpen, inactivity, announcement, lateNight, streakKept, returnAfterGap, firstOfDay, streakBroken
        case inputSpike, hugeOutput, softCap, diagnosis, insight, missionDone, boardCleared, recalibration, dailyRecord, specialty, cup, milestone

        var priority: Int { Self.allCases.firstIndex(of: self) ?? 0 }
        /// Event reactions stay up this long before Gizmo goes back to small talk.
        var lifetime: TimeInterval { self == .pageOpen || self == .inactivity ? 0 : 6 * 3600 }
    }

    /// What a line can mention. A line that needs a value the moment lacks is skipped.
    struct Context {
        var tokens: Int?
        var input: Int?
        var output: Int?
        var streak: Int?
        var record: Int?
        var comparison: String?
        var model: String?
        var hours: Int?
        var stars: Int?
        var next: String?
        /// What the Doctor found, as a sentence without its full stop, and what to try.
        var problem: String?
        var fix: String?
        /// A specialty's title just earned, such as "Cache Whisperer".
        var title: String?
        /// The machine that took last week's Machine Cup, and the score, such as "3 to 1".
        var machine: String?
        var score: String?

        func value(_ name: String) -> String? {
            switch name {
            case "tokens": return tokens.map(compactTokens)
            case "input": return input.map(compactTokens)
            case "output": return output.map(compactTokens)
            case "streak": return streak.map { String($0) }
            case "record": return record.map(compactTokens)
            case "comparison": return comparison
            case "model": return model
            case "hours": return hours.map { String($0) }
            case "stars": return stars.map { String($0) }
            case "next": return next
            case "problem": return problem
            case "fix": return fix
            case "title": return title
            case "machine": return machine
            case "score": return score
            default: return nil
            }
        }
    }

    struct Line: Equatable {
        /// "pageOpen.sarcastic.3": stable while lines are only added at the end of their list.
        let id: String
        let text: String
    }

    /// How many recent lines Gizmo avoids repeating.
    static let memory = 50

    /// A line for `trigger` in `mode`, avoiding the `recent` ids (newest last) and lines whose placeholders
    /// `context` can't fill. When every line has been said lately, the one said longest ago comes back.
    static func line(for trigger: Trigger, mode: HumorMode, context: Context, recent: [String],
                     random: () -> Double = { Double.random(in: 0..<1) }) -> Line? {
        func candidates(_ mode: HumorMode) -> [Line] {
            (library[trigger]?[mode] ?? []).enumerated().compactMap { index, template in
                fill(template, context).map { Line(id: "\(trigger.rawValue).\(mode.rawValue).\(index)", text: $0) }
            }
        }
        var pool = candidates(mode)
        // The mode has nothing that fits right now: borrow from the others.
        if pool.isEmpty { pool = HumorMode.allCases.filter { $0 != mode }.flatMap(candidates) }
        guard !pool.isEmpty else { return nil }
        let fresh = pool.filter { !recent.contains($0.id) }
        if !fresh.isEmpty { return fresh[min(fresh.count - 1, Int(random() * Double(fresh.count)))] }
        return pool.min { (recent.firstIndex(of: $0.id) ?? -1) < (recent.firstIndex(of: $1.id) ?? -1) }
    }

    /// The template with its placeholders filled in, or nil when one has no value. In a line written in capitals,
    /// the values are capitalized too.
    static func fill(_ template: String, _ context: Context) -> String? {
        var result = "", rest = Substring(template)
        let letters = template.replacingOccurrences(of: #"\{[a-z]+\}"#, with: "", options: .regularExpression).filter(\.isLetter)
        let shouting = !letters.isEmpty && letters.allSatisfy(\.isUppercase)
        while let open = rest.firstIndex(of: "{") {
            guard let close = rest[open...].firstIndex(of: "}") else { break }
            result += rest[..<open]
            let name = String(rest[rest.index(after: open)..<close])
            guard let value = context.value(name) else { return nil }
            result += shouting ? value.uppercased() : value
            rest = rest[rest.index(after: close)...]
        }
        return result + rest
    }
}

/// How Gizmo feels about today, from today's tokens against a typical day.
enum GizmoMood: String {
    case asleep = "Asleep", bored = "Bored", content = "Content", busy = "Busy"
    case concerned = "Slightly concerned", overwhelmed = "Overwhelmed"

    init(today: Int, typical: Int) {
        guard today > 0 else { self = .bored; return }
        guard typical > 0 else { self = .busy; return }
        let ratio = Double(today) / Double(typical)
        self = ratio < 0.5 ? .content : ratio < 1.5 ? .busy : ratio < 3 ? .concerned : .overwhelmed
    }

    /// A line for the mood, until Gizmo has said something of its own.
    var line: String {
        switch self {
        case .asleep, .bored: return "Hello? Did you abandon me?"
        case .content: return "Look at you go! I'm so proud of our little operation."
        case .busy: return "Oh good. More tokens. I was getting bored."
        case .concerned: return "Your token expenditure has exceeded our quarterly expectations."
        case .overwhelmed: return "THE TOKENS ARE MULTIPLYING. NOBODY PANIC."
        }
    }
}
