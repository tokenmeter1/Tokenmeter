import Foundation

/// The Tuning Lab's batch test: request sizes, the figures each test shows, power over a request, the quiet
/// machine checks, and two runs compared with "no real difference" for gaps inside the runs' own spread.
extension Tests {
    static func lab() {
        // Sizes: fixed, cut to the context; or shaped like the server's own requests.
        equal(LabShape.synthetic(context: nil).longPrompt, 8000, "fixed long prompt")
        equal(LabShape.synthetic(context: 4096).longPrompt, 2867, "long prompt cut to 70% of a small context")
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func row(_ prompt: Int, _ output: Int, requests: Int = 1) -> LoggedRequest {
            LoggedRequest(server: "localhost:8000", engine: "oMLX", model: "qwen3", requests: requests, prompt: prompt, cached: 0,
                          output: output, at: t0)
        }
        expect(LabShape.traffic((0..<9).map { _ in row(1000, 100) }, context: nil) == nil, "too few requests to shape on")
        let rows = (1...20).map { row($0 * 500, $0 * 20) } + [row(20_000, 400, requests: 2)]
        let traffic = LabShape.traffic(rows, context: nil)
        equal(traffic?.basis, "traffic", "shaped on traffic")
        equal(traffic?.shortPrompt, 4000, "middle prompt per request (5,500), held to 4,000 for the short test")
        expect((traffic?.longPrompt ?? 0) >= 9000 && (traffic?.longPrompt ?? 0) <= 10_500, "90th percentile prompt: \(traffic?.longPrompt ?? 0)")
        equal(traffic?.longReply, 360, "90th percentile answer per request")
        equal(LabShape.traffic(rows, context: 8192)?.longPrompt, 5734, "shaped long prompt kept inside the context")

        // The text: the size asked for, the same filler every time, a new tag each request.
        let text = LabPrompt.text(tokens: 1000, tag: "abc-1")
        let words = text.split(separator: " ").count
        expect(words > 780 && words < 880, "about 1000 tokens of words: \(words)")
        equal(LabPrompt.filler(tokens: 300), LabPrompt.filler(tokens: 300), "filler is the same each time")
        expect(text.hasPrefix("Lab run abc-1."), "tag first, so no cache has seen it")
        let body = (try? JSONSerialization.jsonObject(with: LabPrompt.body(model: "m", text: "x", maxTokens: 64))) as? [String: Any]
        equal(body?["stream"] as? Bool, true, "streamed")
        equal(body?["max_tokens"] as? Int, 64, "fixed length")
        equal(body?["temperature"] as? Int, 0, "temperature 0")

        // Figures: from the samples that worked, middle and spread.
        func sample(_ first: Double, _ total: Double, prompt: Int = 200, cached: Int = 0, output: Int = 65, joules: Double? = 20,
                    watts: Double? = 40, error: String? = nil) -> LabSample {
            LabSample(start: t0, firstToken: first, total: total, prompt: prompt, cached: cached, output: output, watts: watts, joules: joules,
                      error: error)
        }
        let short = LabMath.figures(.short, [sample(0.2, 1.2), sample(0.3, 1.3), sample(0.4, 1.4), sample(9, 9, error: "boom")])
        equal(short.first { $0.key == "firstToken" }?.median, 0.3, "middle first token")
        equal(short.first { $0.key == "firstToken" }?.high, 0.4, "failed request left out of the spread")
        equal(short.first { $0.key == "writeSpeed" }?.median, 64, "writing speed after the first token")
        equal(short.first { $0.key == "firstToken" }?.grade, "Timed", "the lab's own clock")
        let cold = LabMath.figures(.cold, [sample(2, 2.1, prompt: 8000, output: 16)])
        equal(cold.first { $0.key == "readSpeed" }?.median, 4000, "reading speed: new prompt tokens over the first token")
        let warm = LabMath.figures(.warm, [sample(0.2, 0.3, prompt: 8000, cached: 7600, output: 16)])
        equal(warm.first { $0.key == "cached" }?.median, 95, "share of the prompt cached")
        expect(warm.first { $0.key == "readSpeed" } == nil, "no reading speed on the warm test")
        let reply = LabMath.figures(.reply, [sample(0.5, 10.5, output: 501, joules: 250)])
        equal(reply.first { $0.key == "writeSpeed" }?.median, 50, "long reply writing speed")
        equal(reply.first { $0.key == "perToken" }?.median, 250.0 / 501, "joules per token")
        expect(LabMath.figures(.short, [sample(1, 1, error: "x")]).isEmpty, "no figures when every repeat failed")

        // Requests sent together count as one: middle first token, the last end, every token.
        let together = LabMath.together([
            LabSample(start: t0, firstToken: 0.5, total: 4, prompt: 200, output: 100),
            LabSample(start: t0.addingTimeInterval(0.1), firstToken: 1.5, total: 5.9, prompt: 200, output: 100),
            LabSample(start: t0, firstToken: 1.0, total: 5, prompt: 200, output: 100),
        ], start: t0)
        equal(together.output, 300, "every request's tokens")
        equal(together.firstToken, 1.0, "middle first token")
        equal(together.total, 6, "until the last one finished")
        equal(LabMath.figures(.two, [together]).first { $0.key == "throughput" }?.median, 50, "throughput all together")
        let halfFailed = LabMath.together([LabSample(start: t0, firstToken: 1, total: 2, output: 10),
                                           LabSample(start: t0, total: 0, error: "refused")], start: t0)
        expect(halfFailed.failed, "a failed request in the group marks it")

        // Power: idle from the minute before, mean over the request, joules above idle.
        let readings = (0..<60).map { MachineSample(time: t0.addingTimeInterval(Double($0) * 2 - 60), watts: $0 < 30 ? 10 : 40) }
        equal(LabMath.idleWatts(readings, before: t0), 10, "idle draw before the run")
        let power = LabMath.power(readings, from: t0.addingTimeInterval(10), seconds: 10, idle: 10)
        equal(power.watts, 40, "mean watts over the request")
        equal(power.joules, 300, "joules above idle")
        let quick = LabMath.power(readings, from: t0.addingTimeInterval(10.5), seconds: 0.2, idle: 10)
        equal(quick.watts, 40, "a request shorter than a refresh takes the next reading")
        equal(LabMath.power([], from: t0, seconds: 5, idle: 10).joules, nil, "no readings, no energy")

        // A quiet machine.
        var stats = MachineStats(time: t0)
        stats.info.battery = MachineStats.Battery(percent: 80, charging: false, pluggedIn: false)
        stats.thermals.throttling = true
        stats.memory.pressure = 2
        var server = ServerSnapshot(id: "omlx:8000", engine: "oMLX", model: "qwen3", port: 8000, status: .online)
        server.activeRequests = 2
        let checks = LabMath.checks(stats, server: server)
        equal(checks.count, 4, "battery, heat, memory, busy server")
        expect(LabMath.checks(MachineStats(time: t0), server: nil).isEmpty, "a quiet machine")
        equal(LabMath.during([MachineSample(time: t0, throttled: 0.5)]).count, 1, "heat during the run")

        // Comparing: a gap inside the spread is no real difference; outside it, better or worse by direction.
        func figure(_ key: String, _ median: Double, _ low: Double, _ high: Double, higher: Bool) -> LabFigure {
            LabFigure(key: key, title: key, unit: "", higherIsBetter: higher, median: median, low: low, high: high, count: 5, grade: "Timed")
        }
        func run(_ model: String, _ figures: [LabFigure], noisy: [String] = []) -> LabRun {
            LabRun(started: t0, finished: t0, server: "localhost:8000", engine: "oMLX", model: model, mode: "full", repeats: 5,
                   shape: .synthetic, noisy: noisy, power: "this machine",
                   results: [LabResult(test: .short, samples: [], figures: figures, failures: 0)])
        }
        let a = run("qwen3-8bit", [figure("firstToken", 1.0, 0.9, 1.1, higher: false), figure("writeSpeed", 50, 48, 52, higher: true),
                                   figure("watts", 40, 39, 41, higher: false)])
        let b = run("qwen3-4bit", [figure("firstToken", 0.6, 0.55, 0.65, higher: false), figure("writeSpeed", 51, 49, 53, higher: true),
                                   figure("watts", 46, 45, 47, higher: false)], noisy: ["Hot."])
        let comparison = LabMath.compare(a, b)
        equal(comparison.rows.first { $0.key == "firstToken" }?.verdict, "better", "faster first token")
        equal(comparison.rows.first { $0.key == "writeSpeed" }?.verdict, "same", "within the spread: no real difference")
        equal(comparison.rows.first { $0.key == "watts" }?.verdict, "worse", "more power")
        expect(abs((comparison.rows.first { $0.key == "firstToken" }?.change ?? 0) + 0.4) < 1e-9, "change as a share of A")
        expect(comparison.warnings.contains { $0.contains("not the answers") }, "model changed: quality warning")
        expect(comparison.warnings.contains { $0.hasPrefix("Run B may be off") }, "noisy run named")
        equal(comparison.headline, "Mixed: B is better on 1 figure and worse on 1.", "headline")
        let same = LabMath.compare(a, a)
        expect(same.warnings.isEmpty && same.headline.hasPrefix("No real difference"), "a run against itself")
    }
}
