import Foundation

/// What Gizmo's rewards cost, in tokens. Every threshold is a multiple of these three units, so one setting
/// rescales the whole economy: a few thousand tokens a day and a few million a day earn rewards at the same pace.
struct GizmoEconomy: Codable, Equatable {
    enum Preset: String, Codable, CaseIterable, Identifiable {
        /// Units set from this Mac's own history, once, then kept.
        case auto, light, regular, heavy, firehose
        var id: String { rawValue }
        var title: String {
            switch self {
            case .auto: return "Auto (from your history)"
            case .light: return "Light: 1K tokens a star"
            case .regular: return "Regular: 10K tokens a star"
            case .heavy: return "Heavy: 100K tokens a star"
            case .firehose: return "Firehose: 1M tokens a star"
            }
        }
        /// Tokens a star for the fixed presets.
        var unit: Int? {
            switch self {
            case .auto: return nil
            case .light: return 1_000
            case .regular: return 10_000
            case .heavy: return 100_000
            case .firehose: return 1_000_000
            }
        }
    }

    var preset = Preset.auto
    /// Input tokens per blue star.
    var inputUnit = 10_000
    /// Output tokens per purple star.
    var outputUnit = 10_000
    /// Lifetime tokens for the first level; the later levels are multiples of it.
    var lifetimeUnit = 1_000_000
    /// When Auto last set the units from history; nil while there was too little history and a preset stood in.
    var calibratedAt: Date?

    /// Gold stars come one for every this many blue and purple stars.
    static let starsPerGold = 10
    /// Past this many stars in a day, stars come at a quarter of the rate, so one huge day can't flood the economy.
    static let dailySoftCap = 120
    /// Auto calibration aims for about this many blue, and as many purple, stars on a typical day.
    static let starsPerTypicalDay = 20
    /// Active days Auto needs before it trusts the history.
    static let daysToCalibrate = 7

    init() {}

    init(preset: Preset, unit: Int) {
        self.preset = preset
        inputUnit = unit
        outputUnit = unit
        lifetimeUnit = unit * 100
    }

    /// The fixed preset's units, or for Auto the units calibrated from `days`, falling back to Regular while
    /// there are fewer than a week of active days.
    static func make(_ preset: Preset, from days: [String: DayUsage], now: Date = Date()) -> GizmoEconomy {
        if let unit = preset.unit { return GizmoEconomy(preset: preset, unit: unit) }
        let active = days.filter { $0.value.total > 0 }.sorted { $0.key < $1.key }.suffix(30).map(\.value)
        var economy = GizmoEconomy(preset: .regular, unit: 10_000)
        economy.preset = .auto
        guard active.count >= daysToCalibrate else { return economy }
        economy.inputUnit = nice(median(active.map(\.prompt)) / starsPerTypicalDay)
        economy.outputUnit = nice(median(active.map(\.output)) / starsPerTypicalDay)
        // About three typical days to the first level, as the original 100,000 was to 1,000 tokens a star.
        economy.lifetimeUnit = nice(median(active.map(\.total)) * 3)
        economy.calibratedAt = now
        return economy
    }

    /// The nearest of 1, 2 or 5 times a power of ten, at least 100.
    static func nice(_ value: Int) -> Int {
        guard value > 100 else { return 100 }
        let x = Double(value), power = pow(10, floor(log10(x)))
        let steps = [1.0, 2.0, 5.0, 10.0].map { $0 * power }
        let best = steps.min { abs(log10($0 / x)) < abs(log10($1 / x)) } ?? power
        return Int(best)
    }

    static func median(_ values: [Int]) -> Int {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        return sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
    }

    // Tolerates missing fields, so a file from an older or newer version still loads.
    private enum CodingKeys: String, CodingKey { case preset, inputUnit, outputUnit, lifetimeUnit, calibratedAt }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        preset = (try? c.decodeIfPresent(Preset.self, forKey: .preset)) ?? .auto
        inputUnit = max(1, (try? c.decodeIfPresent(Int.self, forKey: .inputUnit)) ?? 10_000)
        outputUnit = max(1, (try? c.decodeIfPresent(Int.self, forKey: .outputUnit)) ?? 10_000)
        lifetimeUnit = max(1, (try? c.decodeIfPresent(Int.self, forKey: .lifetimeUnit)) ?? 1_000_000)
        calibratedAt = try? c.decodeIfPresent(Date.self, forKey: .calibratedAt)
    }
}

/// Gizmo's levels: lifetime tokens on a 1-2-5 ladder of lifetime units. Every level unlocks an accessory, except
/// every third (10, 100 and 1,000 units), where Gizmo evolves instead; the first evolution also hands out the
/// Hi-Vis Vest.
enum GizmoLevels {
    struct Level {
        let multiple: Int
        let name: String
        /// The accessory this level unlocks; nil for an evolution that brings none.
        let accessory: String?
        /// The stage Gizmo evolves into here, 1 to 3; nil for an accessory level.
        let evolution: Int?

        /// What reaching it brings: "evolves into Gizmo Mk II and unlocks the Hi-Vis Vest", "unlocks the Monocle".
        var reward: String {
            let item = accessory.map { "unlocks the \($0)" }
            guard let evolution else { return item ?? "" }
            return "evolves into \(GizmoLevels.stages[evolution])" + (item.map { " and \($0)" } ?? "")
        }

        /// Its row among the rewards still to come: "Evolve into Gizmo Mk II + Hi-Vis Vest", "Monocle".
        var lockedTitle: String {
            guard let evolution else { return accessory ?? name }
            return "Evolve into \(GizmoLevels.stages[evolution])" + (accessory.map { " + \($0)" } ?? "")
        }
    }

    static let levels: [Level] = [
        Level(multiple: 1, name: "Prompt Goblin", accessory: "Spare Antenna", evolution: nil),
        Level(multiple: 2, name: "Context Cadet", accessory: "Tiny Hard Hat", evolution: nil),
        Level(multiple: 5, name: "Token Inferno", accessory: "Studio Headphones", evolution: nil),
        Level(multiple: 10, name: "Cache Wrangler", accessory: "Hi-Vis Vest", evolution: 1),
        Level(multiple: 20, name: "Throughput Baron", accessory: "Racing Scarf", evolution: nil),
        Level(multiple: 50, name: "Token Overlord", accessory: "Monocle", evolution: nil),
        Level(multiple: 100, name: "KV Cache Sorcerer", accessory: nil, evolution: 2),
        Level(multiple: 200, name: "Prefill Pharaoh", accessory: "Cape", evolution: nil),
        Level(multiple: 500, name: "Context Emperor", accessory: "Tiny Crown", evolution: nil),
        Level(multiple: 1_000, name: "Token Singularity", accessory: nil, evolution: 3),
        Level(multiple: 2_000, name: "Galactic Tokenarch", accessory: "Jetpack", evolution: nil),
        Level(multiple: 5_000, name: "Heat Death of the GPU", accessory: "Halo", evolution: nil),
        Level(multiple: 10_000, name: "Beyond Measure", accessory: "Second Halo", evolution: nil),
    ]

    /// The name before the first level.
    static let startName = "Fresh Spark"

    static let stages = ["Gizmo", "Gizmo Mk II", "Turbo Gizmo", "Gizmo Prime"]

    static func name(_ level: Int) -> String { level == 0 ? startName : levels[min(level, levels.count) - 1].name }

    /// Lifetime tokens to reach `level` (1-based).
    static func threshold(_ level: Int, _ economy: GizmoEconomy) -> Int {
        level <= 0 ? 0 : levels[min(level, levels.count) - 1].multiple * economy.lifetimeUnit
    }
}

/// One thing Gizmo gave out, on the day it was earned.
struct GizmoAward: Identifiable, Equatable, Codable {
    enum Kind: Int, Codable { case trophy = 0, streak = 1, level = 2, evolution = 3 }
    /// Stable across recalculations, so "seen" survives: "level-3", "streak-7", "trophy-2026-11-08".
    let id: String
    let kind: Kind
    let title: String
    let detail: String
    /// "yyyy-MM-dd".
    let day: String

    var symbol: String {
        switch kind {
        case .trophy: return "trophy.fill"
        case .streak: return "flame.fill"
        case .level: return "gift.fill"
        case .evolution: return "sparkles"
        }
    }
}

/// Everything Gizmo has given out, worked out from the usage history alone. Nothing earned is stored: the same
/// calculation fills in the past on first launch, keeps today current, and reprices everything when the
/// economy changes, so the three can never disagree.
struct GizmoLedger: Equatable, Codable {
    struct Day: Equatable, Codable {
        var blue = 0, purple = 0, gold = 0
        /// Past the daily soft cap, stars came slower.
        var capped = false
        /// Earned at least one star, which is what keeps a streak going.
        var active: Bool { blue + purple > 0 }
    }

    static let streakBadges = [7, 14, 30, 60, 100, 365]
    /// A day becomes a record only after this many earlier active days, so the first week isn't all trophies.
    static let daysBeforeRecords = 7
    /// A record has to beat the best day by this share.
    static let recordMargin = 1.05

    var economy = GizmoEconomy()
    var days: [String: Day] = [:]
    var blue = 0, purple = 0, gold = 0
    var lifetime = 0
    var trophies = 0
    var bestDay = 0
    var currentStreak = 0, longestStreak = 0
    var level = 0
    /// Newest first.
    var awards: [GizmoAward] = []

    var stage: Int { GizmoLevels.levels.prefix(level).compactMap(\.evolution).max() ?? 0 }
    var stageName: String { GizmoLevels.stages[stage] }
    var accessories: [String] { GizmoLevels.levels.prefix(level).compactMap(\.accessory) }
    var levelName: String { GizmoLevels.name(level) }
    var nextLevel: GizmoLevels.Level? { level < GizmoLevels.levels.count ? GizmoLevels.levels[level] : nil }
    var levelStart: Int { GizmoLevels.threshold(level, economy) }
    var levelEnd: Int? { nextLevel.map { $0.multiple * economy.lifetimeUnit } }
    var levelProgress: Double {
        guard let end = levelEnd, end > levelStart else { return 1 }
        return min(1, max(0, Double(lifetime - levelStart) / Double(end - levelStart)))
    }
    var nextStreakBadge: Int? { Self.streakBadges.first { $0 > currentStreak } }

    /// Stars for one day's use, the soft cap applied.
    static func stars(_ day: DayUsage, _ economy: GizmoEconomy) -> Day {
        let rawBlue = max(0, day.prompt) / max(1, economy.inputUnit)
        let rawPurple = max(0, day.output) / max(1, economy.outputUnit)
        let raw = rawBlue + rawPurple, cap = GizmoEconomy.dailySoftCap
        var result = Day(blue: rawBlue, purple: rawPurple)
        if raw > cap {
            let earned = cap + (raw - cap) / 4
            result.blue = Int((Double(rawBlue) * Double(earned) / Double(raw)).rounded())
            result.purple = earned - result.blue
            result.capped = true
        }
        result.gold = (result.blue + result.purple) / GizmoEconomy.starsPerGold
        return result
    }

    static func compute(_ history: [String: DayUsage], economy: GizmoEconomy, today: Date = Date()) -> GizmoLedger {
        var ledger = GizmoLedger()
        ledger.economy = economy
        let calendar = Calendar.current
        let todayKey = UsageStore.dayFormat.string(from: today)
        var priorActive = 0, run = 0
        var previousActive: Date?
        var lastActiveKey: String?
        var badgesEarned = Set<Int>()

        for (key, usage) in history.sorted(by: { $0.key < $1.key }) where usage.total > 0 && key <= todayKey {
            let day = stars(usage, economy)
            ledger.days[key] = day
            ledger.blue += day.blue; ledger.purple += day.purple; ledger.gold += day.gold

            // Daily record.
            if priorActive >= daysBeforeRecords, Double(usage.total) >= Double(ledger.bestDay) * recordMargin {
                ledger.trophies += 1
                ledger.awards.append(GizmoAward(id: "trophy-\(key)", kind: .trophy, title: "Daily record",
                                                detail: "\(compactTokens(usage.total)) tokens, beating \(compactTokens(ledger.bestDay))", day: key))
            }
            ledger.bestDay = max(ledger.bestDay, usage.total)
            priorActive += 1

            // Levels crossed today.
            ledger.lifetime += usage.total
            while ledger.level < GizmoLevels.levels.count,
                  ledger.lifetime >= GizmoLevels.threshold(ledger.level + 1, economy) {
                ledger.level += 1
                let level = GizmoLevels.levels[ledger.level - 1]
                if let stage = level.evolution {
                    ledger.awards.append(GizmoAward(id: "level-\(ledger.level)", kind: .evolution,
                                                    title: "Evolved into \(GizmoLevels.stages[stage])",
                                                    detail: "Level \(ledger.level), \(level.name), at \(compactTokens(GizmoLevels.threshold(ledger.level, economy))) lifetime tokens"
                                                        + (level.accessory.map { ", with the \($0)" } ?? ""), day: key))
                } else {
                    ledger.awards.append(GizmoAward(id: "level-\(ledger.level)", kind: .level,
                                                    title: "Level \(ledger.level): \(level.name)",
                                                    detail: "Unlocked the \(level.accessory ?? "") at \(compactTokens(GizmoLevels.threshold(ledger.level, economy))) lifetime tokens", day: key))
                }
            }

            // Streaks count days that earned a star.
            guard day.active, let date = UsageStore.dayFormat.date(from: key) else { continue }
            if let previousActive, calendar.dateComponents([.day], from: previousActive, to: date).day == 1 { run += 1 } else { run = 1 }
            previousActive = date
            lastActiveKey = key
            ledger.longestStreak = max(ledger.longestStreak, run)
            for badge in streakBadges where run == badge && !badgesEarned.contains(badge) {
                badgesEarned.insert(badge)
                ledger.awards.append(GizmoAward(id: "streak-\(badge)", kind: .streak, title: "\(badge)-day streak",
                                                detail: "\(badge) days in a row with at least one star", day: key))
            }
        }

        // The streak survives until today is over.
        let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: today)).map { UsageStore.dayFormat.string(from: $0) }
        ledger.currentStreak = (lastActiveKey == todayKey || lastActiveKey == yesterday) ? run : 0
        ledger.awards.reverse()
        return ledger
    }

    /// The median day of the last two weeks of active days before today, for Gizmo's mood.
    static func typicalDay(_ history: [String: DayUsage], today: Date = Date()) -> Int {
        let todayKey = UsageStore.dayFormat.string(from: today)
        let recent = history.filter { $0.key < todayKey && $0.value.total > 0 }.sorted { $0.key < $1.key }.suffix(14)
        return GizmoEconomy.median(recent.map(\.value.total))
    }
}

/// Something Gizmo can wear, unlocked by levels (see `GizmoLevels`). Each sits in a slot; one per slot is worn.
enum GizmoAccessory: String, CaseIterable, Identifiable {
    case spareAntenna = "Spare Antenna"
    case hardHat = "Tiny Hard Hat"
    case headphones = "Studio Headphones"
    case scarf = "Racing Scarf"
    case vest = "Hi-Vis Vest"
    case monocle = "Monocle"
    case cape = "Cape"
    case crown = "Tiny Crown"
    case jetpack = "Jetpack"
    case halo = "Halo"
    case secondHalo = "Second Halo"
    // Earned by a specialty's second title, not by a level.
    case wizardHat = "Wizard Hat"
    case leafSprout = "Leaf Sprout"
    case slayerSword = "Slayer's Sword"
    case lantern = "Night Lantern"
    case wrench = "Trusty Wrench"
    // Earned by solving every one of the incident drills with the evidence pinned (`Drills.investigator`).
    case magnifyingGlass = "Magnifying Glass"
    // Earned by having figures explained in Explain mode or on tours (`GizmoGuide.tourGuide`).
    case laserPointer = "Laser Pointer"

    enum Slot: String, CaseIterable { case antenna, head, ears, face, neck, body, back, above, hand }

    var id: String { rawValue }

    var slot: Slot {
        switch self {
        case .spareAntenna, .leafSprout: return .antenna
        case .hardHat, .crown, .wizardHat: return .head
        case .lantern, .wrench, .magnifyingGlass, .laserPointer: return .hand
        case .headphones: return .ears
        case .monocle: return .face
        case .scarf: return .neck
        case .vest: return .body
        case .cape, .jetpack, .slayerSword: return .back
        case .halo, .secondHalo: return .above
        }
    }

    var symbol: String {
        switch self {
        case .spareAntenna: return "antenna.radiowaves.left.and.right"
        case .hardHat: return "helmet"
        case .headphones: return "headphones"
        case .scarf: return "wind"
        case .vest: return "figure.stand"
        case .monocle: return "eyeglasses"
        case .cape: return "theatermasks"
        case .crown: return "crown"
        case .jetpack: return "flame"
        case .halo, .secondHalo: return "circle.dashed"
        case .wizardHat: return "wand.and.stars"
        case .leafSprout: return "leaf"
        case .slayerSword: return "moon.zzz"
        case .lantern: return "lightbulb"
        case .wrench: return "wrench.adjustable"
        case .magnifyingGlass: return "magnifyingglass"
        case .laserPointer: return "rays"
        }
    }

    /// The level that unlocks it, 1-based; meaningless for one a specialty unlocks.
    var level: Int { (GizmoLevels.levels.firstIndex { $0.accessory == rawValue } ?? 0) + 1 }

    /// The specialty whose second title unlocks it, for the ones no level does.
    var specialty: GizmoSpecialty? { GizmoSpecialty.allCases.first { $0.accessory == self } }

    /// What unlocks it: "Level 4", or a specialty's title such as "Cache Whisperer".
    var unlockedBy: String {
        if self == .magnifyingGlass { return Drills.investigator }
        if self == .laserPointer { return GizmoGuide.tourGuide }
        return specialty.map { $0.titles[GizmoSpecialty.accessoryTier - 1] } ?? "Level \(level)"
    }

    /// What Gizmo wears: in each slot the chosen accessory, else the newest one unlocked, unless the slot is
    /// set to "none".
    static func outfit(unlocked: [String], choices: [String: String]) -> [GizmoAccessory] {
        let owned = unlocked.compactMap(GizmoAccessory.init(rawValue:))
        return Slot.allCases.compactMap { slot in
            let mine = owned.filter { $0.slot == slot }
            if let choice = choices[slot.rawValue] {
                return mine.first { $0.rawValue == choice }
            }
            return mine.last
        }
    }
}
