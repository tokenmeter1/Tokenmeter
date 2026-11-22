import Foundation

/// What Gizmo can become good at. Unlike stars, a specialty isn't earned by volume: a day counts for it when
/// the work was done well (from the cache, on little energy, without leaving models idle, overnight), and the
/// Mechanic's by making a recurring slowdown go away. Stars and missions are unchanged beside them.
enum GizmoSpecialty: String, CaseIterable, Identifiable, Codable {
    case cache, green, idle, night, fixer

    var id: String { rawValue }

    /// Days (or fixes) that earn each of the three titles.
    var thresholds: [Int] { self == .fixer ? [1, 3, 10] : [3, 10, 30] }
    /// Gold for reaching each title.
    static let gold = [2, 5, 10]

    var titles: [String] {
        switch self {
        case .cache: return ["Cache Apprentice", "Cache Whisperer", "Cache Wizard"]
        case .green: return ["Green Thumb", "Green Knight", "Green Baron"]
        case .idle: return ["Idle Spotter", "Idle Hunter", "Idle Slayer"]
        case .night: return ["Late Shift", "Night Watch", "Night Shift Operator"]
        case .fixer: return ["Tinkerer", "Mechanic", "Master Mechanic"]
        }
    }

    /// What a day (or a fix) takes, for the card.
    var rule: String {
        switch self {
        case .cache: return "A day with at least half of the input served from the prompt cache"
        case .green: return "A day with 10% more tokens per watt-hour than your last two weeks"
        case .idle: return "A day's work with models sitting loaded and unused for under two hours"
        case .night: return "A day with at least half of the work done between 22:00 and 06:00"
        case .fixer: return "A slowdown the Doctor saw on three days, gone for a week of work"
        }
    }

    var unit: String { self == .fixer ? "fixes" : "days" }

    /// Worn from the second title on.
    var accessory: GizmoAccessory {
        switch self {
        case .cache: return .wizardHat
        case .green: return .leafSprout
        case .idle: return .slayerSword
        case .night: return .lantern
        case .fixer: return .wrench
        }
    }
    static let accessoryTier = 2
}

/// How far one specialty has come.
struct GizmoSpecialtyProgress: Equatable, Identifiable, Codable {
    let specialty: GizmoSpecialty
    /// Finished days that counted, or slowdowns fixed.
    var count = 0
    /// Whether today would count as it stands; nil where that can't be told yet (or for the Mechanic).
    var today: Bool?

    var id: String { specialty.rawValue }
    /// Titles earned, 0 to 3.
    var tier: Int { specialty.thresholds.filter { count >= $0 }.count }
    var title: String? { tier > 0 ? specialty.titles[tier - 1] : nil }
    var nextTitle: String? { tier < specialty.titles.count ? specialty.titles[tier] : nil }
    var nextAt: Int? { tier < specialty.thresholds.count ? specialty.thresholds[tier] : nil }
    /// Progress from the last title to the next, 0 to 1.
    var fraction: Double {
        guard let next = nextAt else { return 1 }
        let from = tier > 0 ? specialty.thresholds[tier - 1] : 0
        return min(1, max(0, Double(count - from) / Double(next - from)))
    }
    var gold: Int { GizmoSpecialty.gold.prefix(tier).reduce(0, +) }
    /// "specialty-cache-2": stable, for "already announced".
    static func awardID(_ specialty: GizmoSpecialty, tier: Int) -> String { "specialty-\(specialty.rawValue)-\(tier)" }
}

/// Counts each specialty from the histories. Only finished days count, so a title never flickers during a day,
/// and every rule needs a real day's work first, so an idle day or one tiny request earns nothing.
enum GizmoSpecialties {
    struct Inputs {
        var history: [String: DayUsage] = [:]
        var activity: [String: [String: ServerActivity]] = [:]
        /// Kinds of slowdown the Doctor saw, by day.
        var troubles: [String: [String]] = [:]
        var economy = GizmoEconomy()
        /// "yyyy-MM-dd"; days before it are finished.
        var today = ""
    }

    static let cachedShare = 0.5
    static let nightShare = 0.5
    static let greener = 1.1
    static let idleHours = 2.0
    /// Days of measured energy needed before a day can beat them, and how many are compared against.
    static let greenDaysNeeded = 3
    static let greenDaysCompared = 14
    /// A slowdown must show on this many days to count as recurring, and stay away for this many days of work.
    static let troubleDays = 3
    static let cleanDays = 7

    /// A real day's work: a quarter of a typical day, in the economy's own units (which don't move once set).
    static func inputFloor(_ economy: GizmoEconomy) -> Int { economy.inputUnit * GizmoEconomy.starsPerTypicalDay / 4 }
    static func outputFloor(_ economy: GizmoEconomy) -> Int { economy.outputUnit * GizmoEconomy.starsPerTypicalDay / 4 }
    static func workFloor(_ economy: GizmoEconomy) -> Int { inputFloor(economy) + outputFloor(economy) }

    static func progress(_ inputs: Inputs) -> [GizmoSpecialtyProgress] {
        let days = inputs.history.keys.sorted()
        var counts: [GizmoSpecialty: Int] = [:], today: [GizmoSpecialty: Bool] = [:]
        var perWattHour: [Double] = []
        for day in days {
            guard let usage = inputs.history[day], day <= inputs.today else { continue }
            let finished = day < inputs.today
            func note(_ specialty: GizmoSpecialty, _ counts_: Bool?) {
                guard let counts_ else { return }
                if finished { if counts_ { counts[specialty, default: 0] += 1 } } else { today[specialty] = counts_ }
            }
            note(.cache, cacheDay(usage, inputs.economy))
            note(.night, nightDay(usage, inputs.economy))
            let cards = inputs.activity[day].map { Array($0.values) } ?? []
            note(.idle, idleDay(usage, cards, inputs.economy))
            if let measured = tokensPerWattHour(cards, inputs.economy) {
                let before = perWattHour.suffix(greenDaysCompared)
                if before.count >= greenDaysNeeded, let usual = Stats.percentile(Array(before), 0.5) {
                    note(.green, measured >= usual * greener)
                }
                if finished { perWattHour.append(measured) }
            }
        }
        counts[.fixer] = fixes(troubles: inputs.troubles, worked: days.filter { $0 < inputs.today && (inputs.history[$0]?.total ?? 0) > 0 })
        return GizmoSpecialty.allCases.map { GizmoSpecialtyProgress(specialty: $0, count: counts[$0] ?? 0, today: today[$0]) }
    }

    /// Nil when the day had too little input to say.
    static func cacheDay(_ usage: DayUsage, _ economy: GizmoEconomy) -> Bool? {
        guard usage.prompt >= inputFloor(economy), usage.prompt > 0 else { return nil }
        return Double(usage.cached) / Double(usage.prompt) >= cachedShare
    }

    static func nightDay(_ usage: DayUsage, _ economy: GizmoEconomy) -> Bool? {
        guard usage.total >= workFloor(economy), usage.hours.count == 24 else { return nil }
        let all = usage.hours.reduce(0, +)
        guard all > 0 else { return nil }
        let night = usage.hours.enumerated().filter { $0.offset >= 22 || $0.offset < 6 }.map(\.element).reduce(0, +)
        return Double(night) / Double(all) >= nightShare
    }

    /// Hours a model sat loaded beyond the hours anything was asked of it. The longest-loaded server stands for
    /// the machine, so two models side by side don't count twice.
    static func idleDay(_ usage: DayUsage, _ cards: [ServerActivity], _ economy: GizmoEconomy) -> Bool? {
        guard usage.total >= workFloor(economy), usage.hours.count == 24, let loaded = cards.map(\.up).max(), loaded >= 600 else { return nil }
        let active = Double(usage.hours.filter { $0 > 0 }.count)
        return loaded / 3600 - active <= idleHours
    }

    /// Tokens written per watt-hour over the day's measured work; nil without energy readings or real work.
    static func tokensPerWattHour(_ cards: [ServerActivity], _ economy: GizmoEconomy) -> Double? {
        let tokens = cards.map(\.tokens).reduce(0, +), energy = cards.map(\.wattHours).reduce(0, +)
        guard tokens >= outputFloor(economy), energy > 0.05 else { return nil }
        return Double(tokens) / energy
    }

    /// Slowdowns that came back on `troubleDays` days and then stayed away for `cleanDays` days of work.
    static func fixes(troubles: [String: [String]], worked: [String]) -> Int {
        let kinds = Set(troubles.values.flatMap { $0 })
        let days = Set(worked).union(troubles.keys).sorted()
        var fixed = 0
        for kind in kinds {
            var seen = 0, clean = 0
            for day in days {
                if troubles[day]?.contains(kind) == true {
                    seen += 1
                    clean = 0
                } else if seen >= troubleDays, worked.contains(day) {
                    clean += 1
                    if clean >= cleanDays {
                        fixed += 1
                        seen = 0
                        clean = 0
                    }
                }
            }
        }
        return fixed
    }
}

/// The specialties card's words, the same on the Mac and in the KDE app.
enum GizmoSpecialtyText {
    static let note = "Titles for working well, not for working more. Only finished days count, and each needs a real day's work first. Stars and missions are unchanged."

    /// "4 of 10 days · next: Cache Whisperer (+5 gold, unlocks the Wizard Hat)".
    static func detail(_ progress: GizmoSpecialtyProgress) -> String {
        let specialty = progress.specialty
        guard let next = progress.nextTitle, let at = progress.nextAt else {
            return "\(progress.count) \(specialty.unit) · every title earned"
        }
        var reward = "+\(GizmoSpecialty.gold[progress.tier]) gold"
        if progress.tier + 1 == GizmoSpecialty.accessoryTier { reward += ", unlocks the \(specialty.accessory.rawValue)" }
        return "\(progress.count) of \(at) \(specialty.unit) · next: \(next) (\(reward))"
    }

    static func today(_ progress: GizmoSpecialtyProgress) -> String {
        progress.today.map { $0 ? "Today counts so far" : "Today doesn’t count yet" } ?? ""
    }
}

/// The kinds of slowdown the Doctor saw on this machine each day, for the Mechanic's specialty. A kind is
/// written down once it has lasted about five minutes of a day, so a blip isn't a slowdown. Kept in
/// `doctor-days.json` for as long as the request log.
@MainActor
final class DoctorLog {
    static let shared = DoctorLog()
    /// Sightings in a day before a kind counts: the Doctor looks every 20 seconds.
    static let sightings = 15

    private(set) var days: [String: [String: Int]] = [:]
    private var unsaved = 0

    private static var url: URL { AppPaths.support.appendingPathComponent("doctor-days.json") }
    private static let writer = DispatchQueue(label: "tokenmeter.doctor.save", qos: .utility)

    private init() {
        guard let data = try? Data(contentsOf: Self.url), let saved = try? JSONDecoder().decode([String: [String: Int]].self, from: data) else { return }
        let earliest = UsageStore.dayFormat.string(from: Date().addingTimeInterval(-Double(RequestLogStore.keepDays) * 86_400))
        days = saved.filter { $0.key >= earliest }
    }

    /// The kinds that lasted, by day.
    var troubles: [String: [String]] {
        days.compactMapValues { kinds in
            let lasting = kinds.filter { $0.value >= Self.sightings }.keys.sorted()
            return lasting.isEmpty ? nil : lasting
        }
    }

    /// Notes what the Doctor found just now; only what is slowing things down counts.
    func note(_ findings: [DoctorFinding], at date: Date = Date()) {
        let kinds = Set(findings.filter { $0.severity >= 2 }.map(\.kind))
        guard !kinds.isEmpty else { return }
        let day = UsageStore.dayFormat.string(from: date)
        for kind in kinds { days[day, default: [:]][kind, default: 0] += 1 }
        unsaved += 1
        if unsaved >= Self.sightings { save(wait: false) }
    }

    func save(wait: Bool) {
        // The app showing the background service's figures leaves its files to the service.
        guard !ServiceLink.isClient else { return }
        guard unsaved > 0, let data = try? JSONEncoder().encode(days) else { return }
        unsaved = 0
        let url = Self.url
        let write: @Sendable () -> Void = { _ = try? data.write(to: url, options: .atomic) }
        if wait { Self.writer.sync(execute: write) } else { Self.writer.async(execute: write) }
    }
}

// MARK: Shown from the background service

extension DoctorLog: MirroredStore {
    struct Mirror: Codable { var days: [String: [String: Int]] }

    func mirror(since: Double?) -> Mirror { Mirror(days: days) }

    func adopt(_ mirror: Mirror) -> Double? {
        days = mirror.days
        return nil
    }
}
