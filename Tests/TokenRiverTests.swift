import Foundation

/// The Token river: written above, read below (new and cached), grouped four ways, agents named from the request
/// log with the rest "Not named", surges found against the usual flow, and quiet when nothing flows.
extension Tests {
    @MainActor static func tokenRiver() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func sample(_ at: Double, _ out: [String: Double], input: [String: Double]? = nil, cached: [String: Double]? = nil) -> EngineMonitor.Sample {
            EngineMonitor.Sample(id: t0.addingTimeInterval(at), gpuPercent: nil, gpuMemoryGB: nil, memoryPercent: 0,
                                 throughput: out, input: input, cached: cached)
        }
        let series: [String: EngineMonitor.Series] = [
            "a": .init(model: "qwen3", port: 8000, place: "pa", machine: "studio"),
            "b": .init(model: "qwen3", port: 8001, place: "pb", machine: "studio"),
            "mini/c": .init(model: "gemma", port: 8080, place: "mini/c", machine: "mini"),
        ]
        let samples = (0..<10).map { i in
            sample(Double(i) * 2, ["a": 10, "b": 20, "mini/c": 5], input: ["a": 100, "b": 0, "mini/c": 50], cached: ["a": 300, "mini/c": 0])
        }
        let byServer = TokenRiver.build(samples: samples, series: series, requests: [], by: .server, here: "studio")
        equal(byServer.bands.map(\.key), ["a", "mini/c", "b"], "servers, biggest flow first")
        equal(byServer.bands.first { $0.key == "mini/c" }?.name, "gemma (mini)", "another machine's server is named with it")
        equal(byServer.bands.first { $0.key == "a" }?.name, "qwen3 :8000", "two servers of one model get their ports")
        equal(byServer.bands.first?.place, "pa", "a server band keeps its card's place for the colour")
        equal(byServer.peakOutput, 35, "written stacks up")
        equal(byServer.peakInput, 450, "read stacks up, new and cached")
        expect(byServer.inputKnown, "prompt counters known")
        expect(byServer.surges.isEmpty, "a steady flow has no surge")
        expect(!byServer.quiet, "a flowing river isn't quiet")

        let byMachine = TokenRiver.build(samples: samples, series: series, requests: [], by: .machine, here: "studio")
        equal(byMachine.bands.map(\.name), ["studio", "mini"], "by machine")
        equal(byMachine.bands[0].output[0], 30, "a machine adds up its servers")
        let byModel = TokenRiver.build(samples: samples, series: series, requests: [], by: .model, here: "studio")
        equal(byModel.bands.map(\.name), ["qwen3", "gemma"], "by model")
        let one = TokenRiver.build(samples: samples, series: series, requests: [], by: .server, only: ["b"], here: "studio")
        equal(one.bands.map(\.key), ["b"], "one picked server")

        // Agents: a pi request ending at 10 s that took 4 s, its first token at 1 s: 400 new + 200 cached prompt
        // tokens over 6..7 s, 300 written over 7..10 s. The rest of the flow is Not named.
        var row = LoggedRequest(server: "127.0.0.1:8000", engine: "llama.cpp", model: "qwen3", requests: 1, prompt: 600, cached: 200,
                                output: 300, at: t0.addingTimeInterval(10))
        row.client = "pi"; row.totalMs = 4000; row.firstTokenMs = 1000
        var unnamed = row
        unnamed.client = nil
        let byAgent = TokenRiver.build(samples: samples, series: series, requests: [row, unnamed], by: .agent, here: "studio")
        equal(byAgent.bands.map(\.key), ["pi", TokenRiver.notNamed], "an agent, then Not named last")
        let pi = byAgent.bands[0]
        equal(pi.input.reduce(0, +), 200, "400 new prompt tokens over a 2 s sample read as 200 tok/s")
        equal(pi.cached.reduce(0, +), 100, "200 cached over the same second")
        equal((pi.output.reduce(0, +) * 2).rounded(), 300, "every written token lands somewhere")
        let rest = byAgent.bands[1]
        for index in 0..<samples.count {
            equal(rest.output[index], max(0, 35 - pi.output[index]), "Not named is what the servers counted beyond the named (\(index))")
        }

        // A surge: quiet at 30 tok/s, then 200.
        let surging = (0..<20).map { i in sample(Double(i) * 2, ["a": i == 15 || i == 16 ? 200 : 30]) }
        let surged = TokenRiver.build(samples: surging, series: series, requests: [], by: .server, here: "studio")
        equal(surged.surges.count, 1, "one rise, one surge")
        equal(surged.surges.first?.time, t0.addingTimeInterval(30).timeIntervalSince1970, "marked where it rose")
        equal(surged.surges.first.map { ($0.ratio * 10).rounded() / 10 }, 6.7, "200 over the usual 30")
        expect(!surged.inputKnown, "no prompt counters, no read half")
        equal(TokenRiver.surges(times: [0, 1, 2, 3, 4, 5, 6], totals: [0, 0, 0, 0, 0, 0, 50]).count, 0,
              "a quiet machine waking up below the floor is no surge")

        // Quiet: nothing in the last two samples.
        let ending = (0..<6).map { i in sample(Double(i) * 2, ["a": i < 4 ? 30 : 0]) }
        expect(TokenRiver.build(samples: ending, series: series, requests: [], by: .server, here: "studio").quiet, "quiet once it stops")
        expect(TokenRiver.build(samples: [], series: series, requests: [], by: .agent, here: "studio").bands.isEmpty, "nothing, nothing")
        let idle = (0..<5).map { i in sample(Double(i) * 2, ["a": 0]) }
        let still = TokenRiver.build(samples: idle, series: series, requests: [], by: .server, here: "studio")
        expect(still.bands.isEmpty && still.times.isEmpty, "an idle river leaves out its times, so its answer doesn't change")

        // Minutes average the read rates; history saved before the river has none.
        let minute = EngineMonitor.average([sample(0, ["a": 10], input: ["a": 100]), sample(2, ["a": 30], input: ["a": 300])], at: t0)
        equal(minute.input?["a"], 200, "read rates averaged over the minute")
        expect(EngineMonitor.average([sample(0, ["a": 10])], at: t0).input == nil, "old samples keep no read rates")
        let old = #"{"id":0,"memoryPercent":1,"throughput":{"a":2}}"#
        expect((try? JSONDecoder().decode(EngineMonitor.Sample.self, from: Data(old.utf8)))?.input == nil, "old history still reads")
        let oldSeries = #"{"model":"m","port":1,"place":"p"}"#
        expect((try? JSONDecoder().decode(EngineMonitor.Series.self, from: Data(oldSeries.utf8)))?.machine == nil, "old series still reads")

        // Surge labels share one line and never overlap: close surges share a label, the edge pulls one left.
        let seven: (String) -> Double = { text in Double(text.count) * 7 }
        let apart = TokenRiver.surgeLabels([(x: 100, ratio: 4), (x: 400, ratio: 5)], left: 40, right: 700, width: seven)
        equal(apart.map(\.text), ["Surge 4.0×", "Surge 5.0×"], "surges far apart keep their own labels")
        equal(apart.first?.start, 104, "a label starts just right of its mark")
        let close = TokenRiver.surgeLabels([(x: 130, ratio: 12.5), (x: 100, ratio: 3.2), (x: 160, ratio: 8.1), (x: 500, ratio: 9.9),
                                            (x: 510, ratio: 4)], left: 40, right: 700, width: seven)
        equal(close.map(\.text), ["3 surges, up to 12.5×", "2 surges, up to 9.9×"], "close surges share a label, with the biggest")
        equal(close.map(\.count), [3, 2], "and how many")
        equal(close.first?.start, 104, "a shared label starts at its first surge")
        let edge = TokenRiver.surgeLabels([(x: 600, ratio: 3), (x: 695, ratio: 4)], left: 40, right: 700, width: seven)
        expect(edge.allSatisfy { $0.start + seven($0.text) <= 700 }, "no label runs past the right edge")
        for set in [apart, close, edge] {
            for (a, b) in zip(set, set.dropFirst()) { expect(a.start + seven(a.text) + 8 <= b.start, "labels never touch") }
        }
        var many: [(x: Double, ratio: Double)] = []
        for i in 0..<40 { many.append((x: 40 + Double(i) * 16, ratio: 3 + Double(i) / 10)) }
        let crowd = TokenRiver.surgeLabels(many, left: 40, right: 700, width: seven)
        for (a, b) in zip(crowd, crowd.dropFirst()) { expect(a.start + seven(a.text) + 8 <= b.start, "even forty surges never overlap") }
        equal(crowd.reduce(0) { $0 + $1.count }, 40, "every surge is in a label")
    }
}
