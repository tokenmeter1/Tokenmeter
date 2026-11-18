import Foundation

/// Efficiency specialties: a day counts for doing the work well, never for doing more of it.
extension Tests {
    static func specialties() {
        var economy = GizmoEconomy()
        economy.inputUnit = 10_000
        economy.outputUnit = 1_000
        // A real day's work here: 50K input, 5K output.
        func day(prompt: Int = 100_000, cached: Int = 0, output: Int = 10_000, night: Double = 0) -> DayUsage {
            var usage = DayUsage()
            usage.requests = 20
            usage.prompt = prompt
            usage.cached = cached
            usage.output = output
            var hours = [Int](repeating: 0, count: 24)
            let total = prompt + output
            hours[23] = Int(Double(total) * night)
            hours[10] = total - hours[23]
            usage.hours = hours
            return usage
        }
        func card(up: Double, tokens: Int = 10_000, wattHours: Double = 0) -> [String: ServerActivity] {
            var activity = ServerActivity()
            activity.up = up
            activity.tokens = tokens
            activity.wattHours = wattHours
            return ["llama:8080": activity]
        }
        func name(_ index: Int) -> String { String(format: "2026-10-%02d", index) }
        func count(_ inputs: GizmoSpecialties.Inputs, _ specialty: GizmoSpecialty) -> Int {
            GizmoSpecialties.progress(inputs).first { $0.specialty == specialty }?.count ?? -1
        }

        // The cache: half the input cached counts, a big day without the cache doesn't, and a tiny cached one doesn't.
        var inputs = GizmoSpecialties.Inputs(economy: economy, today: "2026-11-01")
        inputs.history = [name(1): day(cached: 60_000), name(2): day(cached: 10_000), name(3): day(prompt: 1_000, cached: 1_000, output: 100),
                          name(4): day(prompt: 5_000_000, cached: 0, output: 900_000), name(5): day(cached: 50_000)]
        equal(count(inputs, .cache), 2, "cache days")
        equal(GizmoSpecialties.cacheDay(day(prompt: 5_000_000, cached: 0), economy), false, "a huge day with no cache earns nothing")
        equal(GizmoSpecialties.cacheDay(day(prompt: 1_000, cached: 1_000), economy), nil, "one small cached request is not a day's work")

        // Today shows where it stands but isn't counted until it is over.
        inputs.history["2026-11-01"] = day(cached: 90_000)
        equal(count(inputs, .cache), 2, "today isn't counted yet")
        equal(GizmoSpecialties.progress(inputs).first { $0.specialty == .cache }?.today, true, "but it shows as counting so far")

        // Night shift: where the work happened, not how much.
        inputs.history = [name(1): day(night: 0.8), name(2): day(night: 0.2), name(3): day(prompt: 2_000_000, night: 0.1)]
        equal(count(inputs, .night), 1, "night days")

        // Idle: a model left loaded all day around one hour of work doesn't count; one unloaded after does.
        inputs.history = [name(1): day(), name(2): day(), name(3): day()]
        inputs.activity = [name(1): card(up: 20 * 3600), name(2): card(up: 2.5 * 3600), name(3): card(up: 60)]
        equal(count(inputs, .idle), 1, "idle days")

        // Green: beating your own last two weeks by a tenth, once there are three measured days.
        inputs.history = [:]
        inputs.activity = [:]
        for index in 1...6 {
            inputs.history[name(index)] = day()
            // 100 tokens per watt-hour for four days, then a 20% better day, then a 5% better one.
            let perWattHour = index == 5 ? 120.0 : index == 6 ? 105.0 : 100.0
            inputs.activity[name(index)] = card(up: 3600, wattHours: 10_000 / perWattHour)
        }
        equal(count(inputs, .green), 1, "green days")
        inputs.activity[name(5)] = card(up: 3600, tokens: 100, wattHours: 0.5)
        equal(count(inputs, .green), 0, "a sliver of work at a good rate is not a green day")
        // More tokens at the same rate earn nothing.
        inputs.activity[name(5)] = card(up: 3600, tokens: 1_000_000, wattHours: 10_000)
        equal(count(inputs, .green), 0, "burning more tokens at the usual rate is not greener")

        // The Mechanic: a slowdown on three days, then a week of work without it.
        let worked = (1...20).map(name)
        var troubles = [name(1): ["thermal"], name(2): ["thermal"], name(4): ["thermal", "queue"]]
        equal(GizmoSpecialties.fixes(troubles: troubles, worked: worked), 1, "a recurring slowdown that stayed away is a fix")
        equal(GizmoSpecialties.fixes(troubles: troubles, worked: Array(worked.prefix(9))), 0, "not until a week of work has passed")
        troubles[name(8)] = ["thermal"]
        equal(GizmoSpecialties.fixes(troubles: troubles, worked: Array(worked.prefix(12))), 0, "coming back starts the week again")
        equal(GizmoSpecialties.fixes(troubles: [name(1): ["queue"]], worked: worked), 0, "a one-off isn't a recurring slowdown")

        // Titles, gold and the accessory.
        var progress = GizmoSpecialtyProgress(specialty: .cache, count: 2)
        equal(progress.tier, 0, "no title before three days")
        equal(progress.title, nil, "none held")
        expect(GizmoSpecialtyText.detail(progress).hasPrefix("2 of 3 days · next: Cache Apprentice (+2 gold)"), GizmoSpecialtyText.detail(progress))
        progress.count = 12
        equal(progress.title, "Cache Whisperer", "the second title at ten days")
        equal(progress.gold, 7, "gold for both titles")
        equal(progress.fraction, 0.1, "a tenth of the way from 10 to 30")
        progress.count = 30
        equal(progress.title, "Cache Wizard", "the third at thirty")
        equal(GizmoSpecialty.cache.accessory.unlockedBy, "Cache Whisperer", "the Wizard Hat comes with the second title")
        equal(GizmoAccessory.hardHat.unlockedBy.hasPrefix("Level "), true, "level accessories still say their level")
        equal(GizmoAccessory.outfit(unlocked: ["Tiny Hard Hat", "Night Lantern"], choices: [:]).map(\.rawValue), ["Tiny Hard Hat", "Night Lantern"],
              "a specialty's accessory is worn in its own slot")
        equal(GizmoAccessory.vest.unlockedBy, "Level 4", "the Hi-Vis Vest comes with the first evolution")
        equal(GizmoAccessory.vest.slot, .body, "the vest has a slot of its own")
        equal(GizmoAccessory.outfit(unlocked: ["Racing Scarf", "Hi-Vis Vest"], choices: [:]).map(\.rawValue), ["Racing Scarf", "Hi-Vis Vest"],
              "the vest is worn with the scarf")
        equal(GizmoLevels.levels[3].reward, "evolves into Gizmo Mk II and unlocks the Hi-Vis Vest", "the first evolution brings the vest")
        equal(GizmoLevels.levels[3].lockedTitle, "Evolve into Gizmo Mk II + Hi-Vis Vest", "and says so before it comes")
        equal(GizmoLevels.levels[6].reward, "evolves into Turbo Gizmo", "later evolutions bring none")
        equal(GizmoLevels.levels[4].lockedTitle, "Racing Scarf", "an accessory level names its accessory")

        var context = GizmoPersonality.Context()
        context.title = "Green Baron"
        for mode in GizmoPersonality.HumorMode.allCases {
            let line = GizmoPersonality.line(for: .specialty, mode: mode, context: context, recent: [])
            expect(line?.text.localizedCaseInsensitiveContains("green baron") == true, "\(mode.rawValue) Gizmo names the title")
        }
    }
}
