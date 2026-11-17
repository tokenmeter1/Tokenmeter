import Foundation

/// History and compare: requests bucketed phase by phase beside the machine, and two spans judged figure by figure
/// only where the gap is bigger than the requests' own spread.
extension Tests {
    static func phaseHistory() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func request(_ id: Int, end: Date, prefill: Double, decode: Double, queue: Double = 0.1, cached: Int = 0,
                     model: String = "qwen3", server: String = "localhost:8090") -> LoggedRequest {
            var stat = RequestStat(id: id, prompt: 2000, cached: cached, prefillMs: prefill * 1000, output: 200,
                                   decodeMs: decode * 1000, tokensPerSecond: 0, finish: "stop", draftYield: nil)
            stat.time = end
            stat.queueMs = queue * 1000
            stat.totalMs = (queue + prefill + decode) * 1000
            return LoggedRequest(stat, server: server, engine: "MTPLX", model: model)
        }

        // Bucket sizes follow the span.
        equal(PhaseHistory.bucketSeconds(days: 1), 3600, "an hour a bar for a day")
        equal(PhaseHistory.bucketSeconds(days: 7), 6 * 3600, "six hours a bar for a week")
        equal(PhaseHistory.bucketSeconds(days: 14), 12 * 3600, "twelve hours a bar for two weeks")
        equal(PhaseHistory.bucketSeconds(days: 30), 86_400, "a day a bar for a month")

        // Last week: 20 requests reading 2,000 new tokens in about 2 s and writing in about 4 s. This week, after the
        // change, half the prompt comes from cache and is read at the same speed; writing takes about 3 s.
        let jitter: [Double] = [-0.06, 0.04, -0.02, 0.05, 0, -0.04, 0.03, -0.05, 0.02, 0.06]
        var rows: [LoggedRequest] = []
        for i in 0..<20 {
            rows.append(request(i, end: now.addingTimeInterval(-13 * 86_400 + Double(i) * 20_000), prefill: 2 + jitter[i % 10], decode: 4 + jitter[(i + 3) % 10]))
        }
        for i in 0..<20 {
            rows.append(request(100 + i, end: now.addingTimeInterval(-6 * 86_400 + Double(i) * 20_000), prefill: 1 + jitter[(i + 5) % 10] / 2,
                                decode: 3 + jitter[(i + 7) % 10], cached: 1000))
        }
        // An averaged row (totals between polls over several requests) never counts.
        var averaged = request(500, end: now.addingTimeInterval(-3 * 86_400), prefill: 50, decode: 50)
        averaged.requests = 4
        averaged.perRequest = false
        rows.append(averaged)
        // Another model on the same server, left out when one model is picked.
        rows.append(request(600, end: now.addingTimeInterval(-2 * 86_400), prefill: 9, decode: 9, model: "llama"))

        let marker = ChangeMarker(time: now.addingTimeInterval(-7 * 86_400), server: "localhost:8090", note: "Switched to Q4")
        let other = ChangeMarker(time: now.addingTimeInterval(-86_400), server: "localhost:9999", note: "Other server")
        let machineWide = ChangeMarker(time: now.addingTimeInterval(-3600), note: "Closed the browser")

        let week = PhaseHistory.spans("week", markers: [], now: now)!
        let compared = PhaseHistory.compare(PhaseHistory.rows(rows, server: "localhost:8090", model: "qwen3"), a: week.0, b: week.1,
                                            markers: [marker])
        func figure(_ id: String) -> PhaseHistory.Figure? { compared.figures.first { $0.id == id } }
        equal(compared.aRequests, 20, "last week's 20 own-timed qwen3 requests")
        equal(compared.bRequests, 20, "this week's 20, without the averaged row or the other model")
        equal(figure("writeSpeed")?.verdict, "better", "writing went from 4 s to 3 s: clearly better")
        expect(abs((figure("writeSpeed")?.change ?? 0) - 1.0 / 3) < 0.03, "about a third faster, got \(figure("writeSpeed")?.change ?? -1)")
        equal(figure("readSpeed")?.verdict, "same", "reading moved only within its own noise")
        equal(figure("total")?.verdict, "better", "the whole request is shorter")
        equal(figure("cache")?.verdict, "shown", "the cache share is shown, not judged")
        equal(figure("cache")?.b, 50, "half of this week's prompt came from cache")
        equal(compared.markers, [marker], "the marker between the spans is named")
        expect(compared.summary.contains("reply writing better"), "the summary names what changed: \(compared.summary)")

        // Too few requests on a side: no verdict.
        let few = PhaseHistory.compare(Array(rows.prefix(3)) + rows[20..<40], a: week.0, b: week.1)
        expect(few.figures.filter { $0.id != "cache" }.allSatisfy { $0.verdict == "few" }, "three requests are too few to judge")

        // The same spans twice: no difference.
        let same = PhaseHistory.verdict([1, 2, 3, 4, 5, 6], [1, 2, 3, 4, 5, 6], lowerIsBetter: true)
        equal(same, "same", "identical spans are the same")
        equal(PhaseHistory.verdict([10, 10, 10, 10, 10], [5, 5, 5, 5, 5], lowerIsBetter: true), "better", "no spread, halved: better")
        equal(PhaseHistory.verdict([10, 10, 10, 10, 10], [5, 5, 5, 5, 5], lowerIsBetter: false), "worse", "a speed halved: worse")
        equal(PhaseHistory.verdict([100, 100, 100, 100, 100], [101, 101, 101, 101, 101], lowerIsBetter: true), "same", "1% is below the 3% floor")

        // Since a marker: as long before it as after, at most 14 days a side.
        let since = PhaseHistory.spans("marker:" + marker.id, markers: [marker], now: now)!
        equal(since.1.0, marker.time, "after starts at the marker")
        equal(since.0.0, marker.time.addingTimeInterval(-7 * 86_400), "before is as long as after")
        equal(PhaseHistory.spans("marker:nope", markers: [marker], now: now) == nil, true, "an unknown marker has no spans")
        let answer = PhaseHistory.compareAnswer(rows: rows, markers: [marker, other, machineWide], server: "localhost:8090", model: nil,
                                                preset: "marker:nope", now: now)
        equal(answer.preset, "week", "an unknown preset falls back to the week")
        equal(answer.presets.map(\.id), ["day", "week", "marker:" + machineWide.id, "marker:" + marker.id],
              "markers for this server and the machine, newest first; not another server's")

        // The chart: a week in six-hour bars, the machine beside each.
        let minutes = (0..<120).map { MachineSample(time: now.addingTimeInterval(-6 * 86_400 + Double($0) * 60), cpuTemp: 80, pressure: $0 == 5 ? 3 : 1,
                                                    swap: 0, throttled: $0 < 60 ? 1 : 0, otherCPU: 10) }
        let chart = PhaseHistory.chart(rows: rows, history: MachineHistory(recent: [], minutes: minutes), machine: "box",
                                       markers: [marker, other, machineWide], server: "localhost:8090", model: "qwen3", days: 7, now: now)
        equal(chart.bucketSeconds, 6 * 3600, "six-hour bars")
        expect((28...29).contains(chart.buckets.count), "a week of six-hour bars, got \(chart.buckets.count)")
        equal(chart.buckets.map(\.requests).reduce(0, +), 20, "only this week's own-timed qwen3 requests")
        equal(chart.counted, 20, "20 counted")
        equal(chart.leftOut, 1, "the averaged row is left out and said so")
        equal(chart.models, ["qwen3", "llama"], "models busiest first")
        let first = chart.buckets.first { $0.requests > 0 }
        expect(abs((first?.decode ?? 0) - 3) < 0.1, "a bar's middle reply time is about 3 s")
        let withMachine = chart.buckets.first { $0.pressure != nil }
        equal(withMachine?.pressure, 3, "the worst pressure in the bar")
        expect(abs((withMachine?.throttled ?? 0) - 0.5) < 0.01, "throttled half the time")
        equal(chart.markers.map(\.note), ["Switched to Q4", "Closed the browser"], "this server's and machine-wide markers inside the week")
    }
}
