import Foundation

/// The Machine Cup: rounds go to the machine that worked better, not the one that worked more.
extension Tests {
    static func battles() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        var economy = GizmoEconomy()
        economy.inputUnit = 10_000
        economy.outputUnit = 1_000
        // Wednesday 2026-11-18, in the week of Monday the 16th.
        let now = Date(timeIntervalSince1970: 1_795_000_000 - 1_795_000_000.truncatingRemainder(dividingBy: 86_400))
        guard let week = GizmoBattles.week(of: now, calendar: calendar) else { expect(false, "a week"); return }
        equal(week.days.count, 7, "seven days in the week")
        let monday = week.days[0], tuesday = week.days[1]
        let mondayNoon = week.interval.start.addingTimeInterval(12 * 3600)

        func usage(prompt: Int, cached: Int, output: Int = 10_000) -> DayUsage {
            var usage = DayUsage()
            usage.requests = 10
            usage.prompt = prompt
            usage.cached = cached
            usage.output = output
            var hours = [Int](repeating: 0, count: 24)
            hours[10] = prompt + output
            usage.hours = hours
            return usage
        }
        func card(up: Double, tokens: Int, wattHours: Double) -> [String: ServerActivity] {
            var activity = ServerActivity()
            activity.up = up; activity.tokens = tokens; activity.wattHours = wattHours
            return ["s": activity]
        }
        func rows(_ model: String, speed: Double, firstToken: Double, count: Int = 6) -> [LoggedRequest] {
            (0..<count).map { index in
                var row = LoggedRequest(server: "s", engine: "e", model: model, requests: 1, prompt: 1000, cached: 0, output: 500,
                                        at: mondayNoon.addingTimeInterval(Double(index) * 60))
                row.tokensPerSecond = speed
                row.firstTokenMs = firstToken * 1000
                return row
            }
        }

        // The small machine: little work, done well. The big one: twenty times the tokens, done wastefully.
        var small = BattleMachine(id: "here", name: "mini")
        small.days = [monday: usage(prompt: 100_000, cached: 80_000)]
        small.activity = [monday: card(up: 2 * 3600, tokens: 10_000, wattHours: 20)]
        small.rows = rows("Qwen3-30B-4bit", speed: 30, firstToken: 1.0)
        var big = BattleMachine(id: "10.0.0.2", name: "tower")
        big.days = [monday: usage(prompt: 2_000_000, cached: 200_000, output: 200_000), tuesday: usage(prompt: 2_000_000, cached: 200_000, output: 200_000)]
        big.activity = [monday: card(up: 20 * 3600, tokens: 200_000, wattHours: 4_000), tuesday: card(up: 20 * 3600, tokens: 200_000, wattHours: 4_000)]
        big.rows = rows("qwen3-30b.Q4_K_M.gguf", speed: 60, firstToken: 0.5) + rows("other-model", speed: 500, firstToken: 0.01)

        guard let battle = GizmoBattles.battle([small, big], on: now, now: now, economy: economy, calendar: calendar) else { expect(false, "a battle"); return }
        func round(_ kind: BattleRound) -> BattleRoundResult { battle.rounds.first { $0.round == kind }! }
        equal(round(.cache).winner, "here", "the cache round goes to the better share, not the bigger input")
        equal(round(.green).winner, "here", "tokens per watt-hour: 500 beats 50")
        equal(round(.idle).winner, "here", "the machine left loaded all day loses the idle round")
        equal(round(.speed).winner, "10.0.0.2", "speed is compared on the model both ran")
        equal(round(.speed).values["10.0.0.2"], 60, "the model only one machine ran is left out")
        equal(round(.firstToken).winner, "10.0.0.2", "the shorter wait wins")
        equal(battle.wins, ["here": 3, "10.0.0.2": 2], "rounds won")
        equal(battle.leader, "here", "three rounds to two")
        equal(battle.finished, false, "the week isn't over")
        equal(GizmoBattles.headline(battle, names: ["here": "mini", "10.0.0.2": "tower"]), "mini leads 3 to 2", "the headline")

        // Without a model in common, speed isn't contested; without enough work, neither is the rest.
        var other = big
        other.rows = rows("llama-70b", speed: 90, firstToken: 0.2)
        let apart = GizmoBattles.battle([small, other], on: now, now: now, economy: economy, calendar: calendar)
        equal(apart?.rounds.first { $0.round == .speed }?.winner, nil, "no common model, no speed round")
        equal(apart?.rounds.first { $0.round == .speed }?.note, "No model in common this week", "and it says why")
        var idle = BattleMachine(id: "10.0.0.3", name: "spare")
        idle.days = [monday: usage(prompt: 500, cached: 500, output: 10)]
        let lone = GizmoBattles.battle([small, idle], on: now, now: now, economy: economy, calendar: calendar)
        equal(lone?.wins, [:], "a machine that did nothing can't win a round by a perfect share of nothing")
        equal(GizmoBattles.battle([small], on: now, now: now, economy: economy, calendar: calendar), nil, "one machine is no battle")

        // Close figures are a draw.
        equal(GizmoBattles.winner(["a": 100, "b": 99], lowerWins: false), nil, "within two percent is a draw")
        equal(GizmoBattles.winner(["a": 100, "b": 90], lowerWins: false), "a", "the higher wins")
        equal(GizmoBattles.winner(["a": 100, "b": 90], lowerWins: true), "b", "or the lower, where less is better")

        // The week after: it is finished, and counts as a cup.
        let later = now.addingTimeInterval(7 * 86_400)
        let past = GizmoBattles.cups([small, big], before: later, economy: economy, calendar: calendar)
        equal(past.cups, ["here": 1], "last week's winner holds one cup")
        equal(past.last?.finished, true, "and that week is over")
        let shown = BattleCard.make(battle, machines: [small, big], past: past)
        equal(shown.machines, ["mini", "tower"], "the card's columns")
        equal(shown.rounds.first?.values, ["80%", "10%"], "each machine's figure")
        equal(shown.rounds.first?.winner, 0, "and who took the round")
        equal(shown.lastWeek, "Last week: mini won 3 to 2", "last week's result")
        equal(shown.cups, "Cups: mini 1", "cups won")
    }
}
