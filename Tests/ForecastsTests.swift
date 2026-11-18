import Foundation

/// Forecasts: ranges not dates, only when steady, scored when due, and a track record that decides trust.
extension Tests {
    static func forecasts() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func minutes(_ count: Int, from: Double, step: Double, total: Double = 64, swap: Double = 0) -> [MachineSample] {
            (0..<count).map { i in
                MachineSample(time: now.addingTimeInterval(Double(i - count + 1) * 60), memory: (from + step * Double(i)) / total * 100, swap: swap)
            }
        }

        // MARK: Fit
        let line = Forecasts.fit((0..<10).map { ForecastPoint(time: now.addingTimeInterval(Double($0) * 60), value: 2 * Double($0) + 1) })
        equal(line.map { ($0.slope * 100).rounded() / 100 }, 2, "a straight line's slope, per minute")
        equal(line.map { ($0.r2 * 100).rounded() / 100 }, 1, "fits perfectly")

        // MARK: Memory growing steadily: a range, not a time.
        let growing = minutes(22, from: 45.2, step: 0.5)   // 55.7 GB now of 64, +0.5 GB a minute
        let memory = Forecasts.memory(growing, totalGB: 64, machine: "here", now: now)
        let forecast = memory.forecast
        expect(forecast != nil, "steady growth toward the limit within the hour is forecast")
        equal(forecast?.family, "deadline", "with a deadline")
        expect((forecast?.earliest ?? now) < (forecast?.latest ?? now), "as a range")
        let soonest = (forecast?.earliest ?? now).timeIntervalSince(now) / 60, latest = (forecast?.latest ?? now).timeIntervalSince(now) / 60
        expect(soonest >= 11 && soonest <= 17, "8.3 GB at 0.5 GB a minute: the fast end near 16 minutes (got \(soonest))")
        expect(latest >= 17 && latest <= 30, "the slow end later (got \(latest))")
        equal(forecast?.gauge?.state, "Approaching limit · 87%", "the gauge says how close")
        equal(forecast?.gauge?.detail, "Estimated memory budget consumed: 55.7 of 64.0 GB", "in GB")
        expect(forecast?.summary.hasPrefix("Based on recent memory growth") == true, "worded as a prediction")
        equal(forecast?.scoreAt, forecast?.latest, "scored at the slow end")
        equal(memory.outlook?.forecast, forecast?.id, "the Capacity outlook shows it")
        equal(forecast?.chart?.fast.last?.value, 64, "the chart projects to the limit")

        // Steady: nothing to forecast, but an outlook all the same.
        let steady = Forecasts.memory(minutes(30, from: 40, step: 0), totalGB: 64, machine: "here", now: now)
        expect(steady.forecast == nil, "steady memory forecasts nothing")
        equal(steady.outlook?.text, "Steady over the last 29 minutes, with 24.0 GB free.", "the outlook says it is steady")
        // Slow growth: the limit is beyond the horizon.
        let slow = Forecasts.memory(minutes(30, from: 30, step: 0.05), totalGB: 64, machine: "here", now: now)
        expect(slow.forecast == nil, "a limit hours away isn't forecast")
        expect(slow.outlook?.text.contains("more than an hour away") == true, "but the outlook says where it is heading")
        // Noisy: no steady growth, no forecast.
        let noisy = (0..<30).map { i in MachineSample(time: now.addingTimeInterval(Double(i - 29) * 60), memory: (i % 2 == 0 ? 60.0 : 85.0)) }
        expect(Forecasts.memory(noisy, totalGB: 64, machine: "here", now: now).forecast == nil, "jumping up and down isn't steady growth")
        // Too little history.
        let young = Forecasts.memory(minutes(5, from: 50, step: 1), totalGB: 64, machine: "here", now: now)
        expect(young.forecast == nil, "five readings aren't enough")
        expect(young.outlook?.text.hasPrefix("Learning") == true, "it says it is learning")

        // MARK: Scoring a memory forecast.
        if var made = forecast {
            let after = (1...30).map { i in MachineSample(time: now.addingTimeInterval(Double(i) * 60), memory: min(100, 87 + Double(i) * 0.6), swap: 0) }
            equal(Forecasts.scoreMemory(made, samples: after), "held", "memory reached 95%: it held")
            let flat = (1...30).map { i in MachineSample(time: now.addingTimeInterval(Double(i) * 60), memory: 87, swap: 0) }
            equal(Forecasts.scoreMemory(made, samples: flat), "missed", "memory stayed put: it missed")
            let swapped = (1...30).map { i in MachineSample(time: now.addingTimeInterval(Double(i) * 60), memory: 88, swap: i > 10 ? 1 : 0) }
            equal(Forecasts.scoreMemory(made, samples: swapped), "held", "swap began: it held")
            equal(Forecasts.scoreMemory(made, samples: []), "unscored", "Tokenmeter wasn't watching: unscored")
            made.scoreAt = nil
            equal(Forecasts.scoreMemory(made, samples: after), "unscored", "no deadline, no score")
        }

        // MARK: Queue.
        func queue(_ counts: [Int]) -> [Forecasts.QueueSample] {
            counts.enumerated().map { i, n in
                Forecasts.QueueSample(time: now.addingTimeInterval(Double(i - counts.count + 1) * 15), server: "localhost:8080",
                                      engine: "llama.cpp", model: "qwen3", waiting: n)
            }
        }
        let building = Forecasts.queue(queue([0, 0, 1, 1, 1, 2, 2, 2, 3, 3, 3, 4, 4, 4, 5, 5]), now: now)
        equal(building.count, 1, "a queue growing for four minutes is forecast")
        expect(building.first?.summary.hasPrefix("5 requests wait now. At this rate, about ") == true, "with a range in ten minutes")
        equal(building.first?.key, "queue|localhost:8080|qwen3", "keyed by server and model")
        equal(Forecasts.queue(queue([3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3]), now: now).count, 0, "a steady queue isn't growing")
        equal(Forecasts.queue(queue([0, 0, 1, 1, 1]), now: now).count, 0, "a minute of readings isn't enough")
        if let made = building.first {
            let later = [Forecasts.QueueSample(time: now.addingTimeInterval(600), server: "localhost:8080", engine: "llama.cpp", model: "qwen3", waiting: 9)]
            equal(Forecasts.scoreQueue(made, samples: later), "held", "more waiting at its time: held")
            var cleared = later
            cleared[0].waiting = 1
            equal(Forecasts.scoreQueue(made, samples: cleared), "missed", "it cleared: missed")
            equal(Forecasts.scoreQueue(made, samples: []), "unscored", "no reading: unscored")
        }

        // MARK: Track record.
        func past(_ kind: String, _ outcome: String?, daysAgo: Double = 1) -> Forecast {
            Forecast(id: UUID().uuidString, key: kind, kind: kind, family: "deadline", title: "", subject: "", summary: "",
                     made: now.addingTimeInterval(-daysAgo * 86_400), assumes: "", restsOn: "", scoring: "", outcome: outcome)
        }
        let history = Array(repeating: past("memory", "held"), count: 7) + Array(repeating: past("memory", "missed"), count: 2)
            + Array(repeating: past("queue", "held"), count: 5) + Array(repeating: past("queue", "missed"), count: 6)
            + [past("memory", "unscored"), past("memory", nil), past("memory", "missed", daysAgo: 40)]
        let record = Forecasts.record(history, now: now)
        equal(record.map(\.label), ["Memory headroom", "Queue building up"], "one row per kind made")
        equal(record.first.map { "\($0.held) of \($0.scored) held" }, "7 of 9 held", "unscored, waiting and older than 30 days don't count")
        equal(record.first?.note, "Notifies", "trusted enough to notify")
        equal(record.first?.tone, "green", "in green")
        equal(record.last?.note, "Low confidence, never notifies", "5 of 11 isn't")
        equal(Forecasts.record([past("memory", "held"), past("memory", "held")], now: now).first?.note, "Too few to judge yet", "two scored are too few")

        // MARK: Slow trends.
        var heat: [MachineSample] = []
        for day in 0..<14 {
            for minute in 0..<90 {
                let time = now.addingTimeInterval(Double(-13 + day) * 86_400 + Double(minute - 90) * 60)
                heat.append(MachineSample(time: time, watts: 85, cpuTemp: day >= 12 ? 78 : 72, throttled: day >= 12 && minute % 25 == 0 ? 1 : 0))
            }
        }
        let thermal = Forecasts.thermal(heat, machine: "studio", now: now)
        equal(thermal?.title, "studio runs hotter for the same work", "6 °C hotter at the same power is a trend")
        equal(thermal?.family, "trend", "a trend, not a deadline")
        expect(thermal?.summary.hasPrefix("At about 85 W, the hottest sensor reads 6 °C higher than 13 days ago") == true, "it says how much: \(thermal?.summary ?? "")")
        expect(thermal?.scoreAt == nil, "never scored")
        let cool = heat.map { s -> MachineSample in var s = s; s.cpuTemp = 72; s.throttled = 0; return s }
        expect(Forecasts.thermal(cool, machine: "studio", now: now) == nil, "the same heat as before is no trend")
        expect(Forecasts.thermal(Array(heat.suffix(300)), machine: "studio", now: now) == nil, "it needs a week of history")

        func request(_ daysAgo: Double, speed: Double, prompt: Int = 2000) -> LoggedRequest {
            var r = LoggedRequest(server: "localhost:8080", engine: "llama.cpp", model: "qwen3", requests: 1, prompt: prompt, cached: 0, output: 200,
                                  at: now.addingTimeInterval(-daysAgo * 86_400))
            r.tokensPerSecond = speed
            r.perRequest = true
            return r
        }
        let then = (0..<20).map { request(12 - Double($0) * 0.1, speed: 40) }
        let lately = (0..<20).map { request(2 - Double($0) * 0.1, speed: 34) }
        let slowing = Forecasts.slowing(then + lately, open: [], now: now)
        equal(slowing.first?.title, "Writes 15% slower than 12 days ago", "a model 15% slower than at the start of its history")
        equal(Forecasts.slowing(then + lately, open: ["slower|localhost:8080|qwen3"], now: now).count, 0, "not while the anomaly is open")
        let longer = (0..<20).map { request(2 - Double($0) * 0.1, speed: 34, prompt: 4000) }
        equal(Forecasts.slowing(then + longer, open: [], now: now).count, 0, "longer prompts now: not like for like")

        // MARK: The report travels.
        let report = ForecastsReport(forecasts: [forecast].compactMap { $0 } + [thermal].compactMap { $0 }, record: record, outlook: memory.outlook,
                                     notForecast: ["queue build-up on LM Studio and Ollama, because their queues are not visible"])
        let data = try? StatusReport.encode(report)
        equal(data.flatMap { try? StatusReport.decoder.decode(ForecastsReport.self, from: $0) }, report, "the report survives JSON")
        equal(ForecastStore.list(["LM Studio", "Ollama", "oMLX"]), "LM Studio, Ollama and oMLX", "names listed in words")
    }
}
