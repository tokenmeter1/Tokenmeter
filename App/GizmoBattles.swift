import Foundation

/// The Machine Cup: your own machines against each other, a week at a time, over the histories they already
/// share. Every round is about how well a machine worked, never how much, and each needs real work first, so a
/// machine can't win by burning tokens or by sitting idle. The machine that takes the most rounds takes the cup.
struct BattleMachine {
    /// "here", or the address the machine was added by.
    var id: String
    var name: String
    var days: [String: DayUsage] = [:]
    var activity: [String: [String: ServerActivity]] = [:]
    var rows: [LoggedRequest] = []
}

enum BattleRound: String, CaseIterable, Codable {
    case cache, green, speed, firstToken, idle

    var title: String {
        switch self {
        case .cache: return "Cache"
        case .green: return "Tokens per Watt-Hour"
        case .speed: return "Writing Speed"
        case .firstToken: return "First Token"
        case .idle: return "Idle Time"
        }
    }

    var rule: String {
        switch self {
        case .cache: return "Share of the week's input served from the prompt cache"
        case .green: return "Tokens written per watt-hour drawn while working"
        case .speed: return "Typical writing speed, on the models every contender ran"
        case .firstToken: return "Typical wait for the first token, on the models every contender ran"
        case .idle: return "Hours a day a model sat loaded and unused"
        }
    }

    /// Whether the smaller figure wins.
    var lowerWins: Bool { self == .firstToken || self == .idle }

    func text(_ value: Double) -> String {
        switch self {
        case .cache: return String(format: "%.0f%%", value * 100)
        case .green: return value >= 1000 ? compactTokens(Int(value)) + " tok/Wh" : String(format: "%.0f tok/Wh", value)
        case .speed: return String(format: "%.1f tok/s", value)
        case .firstToken: return shortDuration(value)
        case .idle: return String(format: "%.1f h a day", value)
        }
    }
}

struct BattleRoundResult: Equatable {
    var round: BattleRound
    /// Each machine's figure by its id; a machine without enough work for the round has none.
    var values: [String: Double] = [:]
    /// The machine that took the round; nil when fewer than two had a figure or the best two are within `margin`.
    var winner: String?
    /// Why nobody could contest it, when that is so.
    var note: String?
}

struct Battle: Equatable {
    /// "2026-W46", and whether the week is over.
    var week: String
    var finished: Bool
    var rounds: [BattleRoundResult]
    /// Rounds won by machine id.
    var wins: [String: Int]
    /// The machine ahead (or, once finished, the winner); nil when level or nothing was contested.
    var leader: String?
}

enum GizmoBattles {
    /// Figures closer than this share of the better one are a draw.
    static let margin = 0.02
    /// Requests of a model a machine needs for it to be compared.
    static let fewRequests = 5
    /// Past weeks looked at for the cups won.
    static let weeksKept = 12

    /// The days ("yyyy-MM-dd") of the week holding `date`, and the week's key.
    static func week(of date: Date, calendar: Calendar = .current) -> (key: String, days: [String], interval: DateInterval)? {
        guard let interval = calendar.dateInterval(of: .weekOfYear, for: date) else { return nil }
        var days: [String] = []
        var day = interval.start
        while day < interval.end {
            days.append(UsageStore.dayFormat.string(from: day))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return (GizmoWeekly.key(interval.start), days, interval)
    }

    static func battle(_ machines: [BattleMachine], on date: Date, now: Date = Date(), economy: GizmoEconomy,
                       calendar: Calendar = .current) -> Battle? {
        guard machines.count >= 2, let week = week(of: date, calendar: calendar) else { return nil }
        let start = week.interval.start.timeIntervalSince1970, end = week.interval.end.timeIntervalSince1970
        // The models every machine with requests ran enough this week, so speed is compared like for like.
        var perModel: [String: [String: [LoggedRequest]]] = [:]
        for machine in machines {
            for row in machine.rows where row.time >= start && row.time < end && !row.model.isEmpty {
                perModel[machine.id, default: [:]][ModelNames.normalize(row.model), default: []].append(row)
            }
        }
        let runners = machines.filter { perModel[$0.id] != nil }
        var shared: Set<String> = []
        if runners.count >= 2 {
            for (index, machine) in runners.enumerated() {
                let enough = Set((perModel[machine.id] ?? [:]).filter { $0.value.map(\.requests).reduce(0, +) >= fewRequests }.keys)
                shared = index == 0 ? enough : shared.intersection(enough)
            }
        }

        var rounds: [BattleRoundResult] = []
        for round in BattleRound.allCases {
            var result = BattleRoundResult(round: round)
            for machine in machines {
                let days = week.days.compactMap { day in machine.days[day].map { (day, $0) } }
                switch round {
                case .cache:
                    let prompt = days.map(\.1.prompt).reduce(0, +), cached = days.map(\.1.cached).reduce(0, +)
                    if prompt >= GizmoSpecialties.inputFloor(economy), prompt > 0 { result.values[machine.id] = Double(cached) / Double(prompt) }
                case .green:
                    let cards = week.days.flatMap { machine.activity[$0].map { Array($0.values) } ?? [] }
                    if let value = GizmoSpecialties.tokensPerWattHour(cards, economy) { result.values[machine.id] = value }
                case .speed, .firstToken:
                    guard runners.count >= 2, !shared.isEmpty else { continue }
                    let rows = shared.flatMap { perModel[machine.id]?[$0] ?? [] }
                    let figures = round == .speed ? rows.compactMap(\.writeSpeed) : rows.compactMap(\.firstToken)
                    if figures.count >= fewRequests, let typical = Stats.percentile(figures, 0.5) { result.values[machine.id] = typical }
                case .idle:
                    var hours: [Double] = []
                    for (day, usage) in days {
                        let cards = machine.activity[day].map { Array($0.values) } ?? []
                        guard usage.total >= GizmoSpecialties.workFloor(economy), usage.hours.count == 24,
                              let loaded = cards.map(\.up).max(), loaded >= 600 else { continue }
                        hours.append(max(0, loaded / 3600 - Double(usage.hours.filter { $0 > 0 }.count)))
                    }
                    if !hours.isEmpty { result.values[machine.id] = hours.reduce(0, +) / Double(hours.count) }
                }
            }
            if (round == .speed || round == .firstToken), result.values.count < 2 {
                result.note = shared.isEmpty ? "No model in common this week" : "Not enough timed requests yet"
            } else if result.values.count < 2 {
                result.note = "Needs a day's work on two machines"
            }
            result.winner = winner(result.values, lowerWins: round.lowerWins)
            rounds.append(result)
        }
        var wins: [String: Int] = [:]
        for round in rounds { if let winner = round.winner { wins[winner, default: 0] += 1 } }
        let ranked = wins.sorted { $0.value > $1.value }
        let leader = ranked.first.flatMap { first in ranked.count > 1 && ranked[1].value == first.value ? nil : first.key }
        return Battle(week: week.key, finished: now >= week.interval.end, rounds: rounds, wins: wins, leader: leader)
    }

    /// The machine with the best figure, unless the runner-up is within the margin.
    static func winner(_ values: [String: Double], lowerWins: Bool) -> String? {
        guard values.count >= 2 else { return nil }
        let ranked = values.sorted { lowerWins ? ($0.value, $0.key) < ($1.value, $1.key) : ($0.value, $1.key) > ($1.value, $0.key) }
        let best = ranked[0].value, next = ranked[1].value
        let scale = max(abs(best), abs(next))
        guard scale > 0, abs(best - next) / scale > margin else { return nil }
        return ranked[0].key
    }

    /// Cups won over the finished weeks before `date`'s, by machine id, with the latest finished week's battle.
    static func cups(_ machines: [BattleMachine], before date: Date, economy: GizmoEconomy,
                     calendar: Calendar = .current) -> (cups: [String: Int], last: Battle?) {
        var cups: [String: Int] = [:], last: Battle?
        for back in 1...weeksKept {
            guard let day = calendar.date(byAdding: .weekOfYear, value: -back, to: date),
                  let battle = battle(machines, on: day, now: date, economy: economy, calendar: calendar) else { continue }
            if back == 1 { last = battle }
            if let winner = battle.leader { cups[winner, default: 0] += 1 }
        }
        return (cups, last)
    }

    /// "studio leads 3 to 1", "Level at 2 each", "studio won 3 to 1".
    static func headline(_ battle: Battle, names: [String: String]) -> String {
        let ranked = battle.wins.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        guard let first = ranked.first else { return battle.finished ? "Nothing was contested" : "No round decided yet" }
        let second = ranked.count > 1 ? ranked[1].value : 0
        guard let leader = battle.leader else { return "Level at \(first.value) each" }
        return "\(names[leader] ?? leader) \(battle.finished ? "won" : "leads") \(first.value) to \(second)"
    }
}

/// The contenders: this machine and every connected one that shares its history.
extension GizmoBattles {
    /// This machine's rows from before the ones the request log holds in memory, which the past weeks' cups are
    /// counted from: read from the database every six hours at most, and only on a machine with others to contend.
    @MainActor private static var earlier: (at: Date, until: Double, rows: [LoggedRequest])?

    @MainActor static var machines: [BattleMachine] {
        let fleet = FleetStore.shared
        let log = RequestLogStore.shared, now = Date()
        if earlier.map({ now.timeIntervalSince($0.at) > 6 * 3600 }) ?? true {
            let until = log.windowStart
            let since = now.timeIntervalSince1970 - Double(weeksKept + 1) * 7 * 86_400
            earlier = (now, until, until > 0 ? log.rows(since: since, until: until).filter { $0.time < until } : [])
        }
        var machines = [BattleMachine(id: "here", name: StatusReport.machineName, days: UsageStore.shared.days,
                                      activity: ActivityStore.shared.days,
                                      rows: (earlier?.rows ?? []) + log.rows(since: earlier?.until ?? 0))]
        for sharer in fleet.sharers {
            guard let history = fleet.histories[sharer.address] else { continue }
            machines.append(BattleMachine(id: sharer.address, name: sharer.name, days: history.days, activity: history.activity, rows: history.rows))
        }
        return machines
    }
}

/// The Machine Cup card's contents, the same on the Mac and in the KDE app.
struct BattleCard: Codable, Equatable {
    struct Round: Codable, Equatable {
        let title: String, rule: String
        /// Each machine's figure in the order of `machines`; "—" where it has none.
        let values: [String]
        /// The index of the machine that took it, or -1.
        let winner: Int
        let note: String
    }
    /// Why there is no cup yet; empty when there is one.
    let waiting: String
    let machines: [String]
    let headline: String
    let rounds: [Round]
    /// "Last week: studio won 3 to 1", and "Cups: studio 2 · forge 1"; empty without finished weeks.
    let lastWeek: String
    let cups: String
    let note: String

    static let about = "Rounds are about how well a machine worked, never how much, and each needs a real day's work first. The week is the one in this machine's calendar."

    /// Shown while no connected machine shares its history.
    static let waiting = BattleCard(waiting: "No connected machine shares its history yet. Put the machines in one mesh on the Mesh page to start a cup.",
                                    machines: [], headline: "", rounds: [], lastWeek: "", cups: "", note: about)

    static func make(_ battle: Battle, machines: [BattleMachine], past: (cups: [String: Int], last: Battle?)) -> BattleCard {
        let names = Dictionary(machines.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let rounds = battle.rounds.map { round in
            Round(title: round.round.title, rule: round.round.rule,
                  values: machines.map { round.values[$0.id].map(round.round.text) ?? "—" },
                  winner: round.winner.flatMap { id in machines.firstIndex { $0.id == id } } ?? -1, note: round.note ?? "")
        }
        let last = past.last.map { $0.wins.isEmpty ? "" : "Last week: " + GizmoBattles.headline($0, names: names) } ?? ""
        let cups = past.cups.isEmpty ? "" : "Cups: " + machines.compactMap { machine in past.cups[machine.id].map { "\(machine.name) \($0)" } }.joined(separator: " · ")
        return BattleCard(waiting: "", machines: machines.map(\.name), headline: GizmoBattles.headline(battle, names: names),
                          rounds: rounds, lastWeek: last, cups: cups, note: about)
    }
}
