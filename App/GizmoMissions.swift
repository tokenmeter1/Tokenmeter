import Foundation

/// One of the day's missions. Targets are set from your own recent days and frozen for the day.
struct GizmoMission: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        case warmUp, chattyHuman, bigBrain, consistencyClub, tokenMarathon, modelHopper, cacheWhisperer, nightOwl, multiEngine
    }

    /// Gold for finishing: 1, 2 or 3.
    enum Tier: Int, Codable, Comparable {
        case easy = 1, medium = 2, stretch = 3
        static func < (a: Tier, b: Tier) -> Bool { a.rawValue < b.rawValue }
        var title: String { self == .easy ? "Easy" : self == .medium ? "Medium" : "Stretch" }
    }

    let kind: Kind
    let tier: Tier
    let target: Int
    var completedAt: Date?

    var id: String { kind.rawValue }
    var gold: Int { tier.rawValue }

    var title: String {
        switch kind {
        case .warmUp: return "Warm-up"
        case .chattyHuman: return "Chatty Human"
        case .bigBrain: return "Big Brain"
        case .consistencyClub: return "Consistency Club"
        case .tokenMarathon: return "Token Marathon"
        case .modelHopper: return "Model Hopper"
        case .cacheWhisperer: return "Cache Whisperer"
        case .nightOwl: return "Night Owl"
        case .multiEngine: return "Multi-Engine"
        }
    }

    var goal: String {
        switch kind {
        case .warmUp: return "Put \(compactTokens(target)) tokens through today"
        case .chattyHuman: return "Reach \(compactTokens(target)) output tokens"
        case .bigBrain: return "Send \(compactTokens(target)) input tokens"
        case .consistencyClub: return "Earn a star \(target) days in a row"
        case .tokenMarathon: return "Beat your best day, \(compactTokens(target - 1)) tokens"
        case .modelHopper: return "Use \(target) different models today"
        case .cacheWhisperer: return "Serve \(target)% of today’s input from cache"
        case .nightOwl: return "Put \(compactTokens(target)) tokens through after 22:00"
        case .multiEngine: return "Use \(target) servers today"
        }
    }

    /// How far today has come toward `target`, in the same units.
    func progress(_ inputs: GizmoMissionInputs) -> Int {
        let today = inputs.today
        switch kind {
        case .warmUp, .tokenMarathon: return today.total
        case .chattyHuman: return today.output
        case .bigBrain: return today.prompt
        case .consistencyClub: return inputs.starStreak
        case .modelHopper: return today.models.filter { $0.value > 0 }.count
        case .cacheWhisperer: return today.prompt > 0 ? today.cached * 100 / today.prompt : 0
        case .nightOwl: return today.hours.count == 24 ? today.hours.enumerated().filter { $0.offset >= 22 || $0.offset < 4 }.map(\.element).reduce(0, +) : 0
        case .multiEngine: return inputs.serversToday
        }
    }

    func fraction(_ inputs: GizmoMissionInputs) -> Double {
        target > 0 ? min(1, Double(progress(inputs)) / Double(target)) : 1
    }

    /// "3.4M of 4.5M", "2 of 3 days".
    func status(_ inputs: GizmoMissionInputs) -> String {
        let value = min(progress(inputs), target)
        switch kind {
        case .consistencyClub: return "\(value) of \(target) days"
        case .modelHopper: return "\(value) of \(target) models"
        case .multiEngine: return "\(value) of \(target) servers"
        case .cacheWhisperer: return "\(progress(inputs))% of \(target)%"
        default: return "\(compactTokens(value)) of \(compactTokens(target))"
        }
    }
}

/// What missions are measured against.
struct GizmoMissionInputs {
    var today = DayUsage()
    /// Days in a row with a star, today included.
    var starStreak = 0
    var serversToday = 0
}

/// The day's three missions: one easy, one medium, one stretch.
struct GizmoBoard: Codable, Equatable {
    var day: String
    var missions: [GizmoMission]
    var clearedAt: Date?

    /// Gold for clearing the whole board.
    static let clearBonus = 2

    var done: Int { missions.filter { $0.completedAt != nil }.count }
    var gold: Int { missions.filter { $0.completedAt != nil }.map(\.gold).reduce(0, +) + (clearedAt == nil ? 0 : Self.clearBonus) }

    /// A board for `day`, the same every time for the same history: the day seeds the draw, and targets come from
    /// the median of the last 14 active days before it (or the economy's units while history is short).
    static func make(day: String, history: [String: DayUsage], servers: Int, economy: GizmoEconomy) -> GizmoBoard {
        let recent = history.filter { $0.key < day && $0.value.total > 0 }.sorted { $0.key < $1.key }.suffix(14).map(\.value)
        let enough = recent.count >= 3
        let typicalIn = enough ? GizmoEconomy.median(recent.map(\.prompt)) : economy.inputUnit * GizmoEconomy.starsPerTypicalDay
        let typicalOut = enough ? GizmoEconomy.median(recent.map(\.output)) : economy.outputUnit * GizmoEconomy.starsPerTypicalDay
        let typical = typicalIn + typicalOut
        let best = history.filter { $0.key < day }.map(\.value.total).max() ?? 0
        let usedModels = Set(recent.flatMap { $0.models.keys }).count
        let usesCache = recent.contains { $0.cached > 0 }
        let hasHours = recent.contains { $0.hours.count == 24 && $0.hours.enumerated().contains { ($0.offset >= 22 || $0.offset < 4) && $0.element > 0 } }

        var random = SeededRandom(seed: day)
        func pick(_ pool: [GizmoMission], excluding used: Set<GizmoMission.Kind>) -> GizmoMission? {
            let open = pool.filter { !used.contains($0.kind) }
            return open.isEmpty ? nil : open[random.next(open.count)]
        }

        var easy = [GizmoMission(kind: .warmUp, tier: .easy, target: round2(typical / 4))]
        if usedModels >= 2 { easy.append(GizmoMission(kind: .modelHopper, tier: .easy, target: 2)) }
        var medium = [
            GizmoMission(kind: .chattyHuman, tier: .medium, target: round2(typicalOut)),
            GizmoMission(kind: .bigBrain, tier: .medium, target: round2(typicalIn)),
            GizmoMission(kind: .consistencyClub, tier: .medium, target: 3),
        ]
        if usesCache { medium.append(GizmoMission(kind: .cacheWhisperer, tier: .medium, target: 50)) }
        if servers >= 2 { medium.append(GizmoMission(kind: .multiEngine, tier: .medium, target: 2)) }
        var stretch = [
            GizmoMission(kind: .chattyHuman, tier: .stretch, target: round2(typicalOut * 3 / 2)),
            GizmoMission(kind: .bigBrain, tier: .stretch, target: round2(typicalIn * 3 / 2)),
        ]
        // Only once there's a best day worth chasing.
        if recent.count >= 7, best > 0 { stretch.append(GizmoMission(kind: .tokenMarathon, tier: .stretch, target: best + 1)) }
        if hasHours { stretch.append(GizmoMission(kind: .nightOwl, tier: .stretch, target: round2(max(1, typical / 10)))) }

        var used = Set<GizmoMission.Kind>(), missions: [GizmoMission] = []
        for pool in [easy, medium, stretch] {
            if let mission = pick(pool, excluding: used) { missions.append(mission); used.insert(mission.kind) }
        }
        return GizmoBoard(day: day, missions: missions)
    }

    /// Two significant figures, so targets read as round numbers.
    static func round2(_ value: Int) -> Int {
        guard value >= 100 else { return max(1, value) }
        let power = Int(pow(10, floor(log10(Double(value))) - 1))
        return Int((Double(value) / Double(power)).rounded()) * power
    }
}

/// The weekly mission: active days in the calendar week.
enum GizmoWeekly {
    static let target = 5
    static let gold = 3
    static let title = "Five active days this week"

    /// "2026-W45".
    static func key(_ date: Date = Date()) -> String {
        let parts = Calendar.current.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return "\(parts.yearForWeekOfYear ?? 0)-W\(parts.weekOfYear ?? 0)"
    }

    /// Days this week that earned a star.
    static func activeDays(_ ledger: GizmoLedger, now: Date = Date()) -> Int {
        guard let week = Calendar.current.dateInterval(of: .weekOfYear, for: now) else { return 0 }
        let first = UsageStore.dayFormat.string(from: week.start), last = UsageStore.dayFormat.string(from: now)
        return ledger.days.filter { $0.key >= first && $0.key <= last && $0.value.active }.count
    }
}

/// A small repeatable random source, so a day's board is the same however often it's drawn.
struct SeededRandom {
    private var state: UInt64

    init(seed: String) {
        // FNV-1a over the seed's bytes.
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in seed.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        state = hash == 0 ? 1 : hash
    }

    /// 0 ..< bound.
    mutating func next(_ bound: Int) -> Int {
        // xorshift64*
        state ^= state >> 12; state ^= state << 25; state ^= state >> 27
        return Int((state &* 2685821657736338717) % UInt64(max(1, bound)))
    }
}
