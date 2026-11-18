import Foundation

/// The Machine Room's Performance lens: what each bar says.
extension Tests {
    static func roomLenses() {
        let now = Date(timeIntervalSince1970: 1_763_410_935)
        func card(_ engine: String, _ model: String, port: Int, status: String = "online", tps: Double? = nil,
                  active: Int? = nil, waiting: Int? = nil, slots: Int? = nil, served: Int? = nil,
                  memory: Double? = nil) -> StatusReport.Server {
            var card = StatusReport.Server(id: "\(engine):\(port):\(model)", engine: engine, model: model,
                                           host: "127.0.0.1", port: port, status: status)
            card.generationTPS = tps; card.activeRequests = active; card.deferredRequests = waiting; card.slots = slots
            card.requestsServed = served; card.memoryUsedGB = memory
            return card
        }
        func report(_ host: String, _ cards: [StatusReport.Server], watts: Double? = nil) -> StatusReport {
            var report = StatusReport(host: host, time: now)
            report.servers = cards
            report.system.gpuPercent = 40
            report.system.powerWatts = watts
            return report
        }
        func campus(_ reports: [(id: String, report: StatusReport, online: Bool)]) -> CampusState {
            var state = CampusState(at: now)
            for (index, entry) in reports.enumerated() {
                state.plots.append(Facility.plot(entry.report, id: entry.id, remote: index > 0, online: entry.online, now: now))
                state.facilities += Facility.facilities(entry.report, machineID: entry.id, now: now)
            }
            return state
        }

        // MARK: Nothing running.
        let empty = CampusState(at: now)
        expect(RoomMeasures.of(empty, scene: CampusScene.of(empty), now: now).panels.allSatisfy { $0.bars.isEmpty },
               "nothing running, no bars")

        // MARK: Three machines, as the concept draws them.
        let state = campus([
            ("here", report("Forge", [card("llama.cpp", "Qwen", port: 8080, tps: 48, active: 4, waiting: 6, slots: 4, served: 1286, memory: 21.4),
                                      card("vLLM", "Gemma", port: 8000, tps: 143, active: 3, waiting: 0, slots: 8, memory: 13.2),
                                      card("LM Studio", "Phi", port: 1234, memory: 3.1)], watts: 412), true),
            ("studio.local", report("Studio", [card("Kapitsa", "DeepSeek", port: 8000, tps: 39.5)]), true),
            ("rack", report("Rack box", [card("llama.cpp", "Coder", port: 8080, status: "offline")]), false)])
        let scene = CampusScene.of(state)

        // MARK: Traffic an agent and the proxy timed.
        var qwenDay = DayUsage()
        var gemmaDay = DayUsage()
        qwenDay.clients = ["oh-my-pi": 9_000, DayUsage.unidentified: 400]
        gemmaDay.clients = ["Open WebUI": 5_000]
        var asked = LoggedRequest(server: "localhost:8080", engine: "llama.cpp", model: "Qwen", requests: 1, prompt: 2_000,
                                  cached: 1_500, output: 300, at: now.addingTimeInterval(-120))
        asked.client = "oh-my-pi"; asked.outsideBy = "oh-my-pi"; asked.session = "s1"
        asked.outsideFirstTokenMs = 2_900; asked.outsideTotalMs = 9_000
        var old = asked
        old.time = now.addingTimeInterval(-7_200).timeIntervalSince1970
        old.session = "s0"
        let seen = RequestNote(server: "localhost:8000", model: "Gemma", client: "Open WebUI", prompt: 800, cached: 0, output: 200,
                               ttftMs: 400, durationMs: 12_600, at: now.addingTimeInterval(-60))
        let traffic = RoomTraffic(usage: ["localhost:8080": qwenDay, "localhost:8000": gemmaDay], requests: [old, asked], notes: [seen])

        // MARK: The Performance lens.
        let measures = RoomMeasures.of(state, scene: scene, traffic: traffic, now: now)
        equal(measures.panels.map(\.id), ["output", "first", "memory", "power", "heat", "efficiency"], "six panels, one measure each")
        func bars(_ id: String) -> [RoomMeasures.Bar] { measures.panels.first { $0.id == id }?.bars ?? [] }
        equal(bars("output").map(\.text), ["48", "143", "not reported", "39.5", "unreachable"], "output, or why there is none")
        equal(bars("output")[0].share, 0.32, "on a scale the fastest sets, rounded up to fifty")
        equal(bars("output")[2].share, -1, "and no bar for a figure that isn't reported")
        equal(bars("first").map(\.text), ["2.9", "none timed", "none timed", "timed on that machine", "unreachable"],
              "the wait for the first token of the last hour")
        equal(bars("first")[0].share, 2.9 / 4, "on a scale of four seconds")
        equal(bars("memory").map(\.text), ["21.4", "13.2", "3.1", "unknown", "unknown"], "memory, where the engine says")
        equal(bars("power").map(\.text), ["412", "not reported", "unreachable"], "power by machine")
        equal(bars("power")[0].share, 412.0 / 500, "on a scale of 500 W")
        equal(bars("heat").map(\.text), ["not reported", "not reported", "unreachable"], "temperature only where a sensor reports it")
        equal(bars("efficiency").map(\.text), ["1669", "power not reported", "unreachable"],
              "tokens for a watt-hour: every building's output over the machine's draw")
        var hot = state
        hot.plots[0].hottestCelsius = .reported(97, from: "sensors", at: now)
        hot.plots[0].throttling = true
        let heated = RoomMeasures.of(hot, scene: scene, now: now).panels.first { $0.id == "heat" }?.bars ?? []
        equal(heated.first?.text ?? "", "97", "a temperature")
        expect(heated.first?.tip.hasSuffix("slowing down") == true, "and that the machine is slowing down, on hover")
        let loading = campus([("here", report("Mac", [card("oMLX", "next", port: 8010, status: "loading")]), true)])
        let waiting = RoomMeasures.of(loading, scene: CampusScene.of(loading), now: now)
        equal(waiting.panels[0].bars.map(\.text), ["loading"], "a model still loading says so")
        var fast = state
        fast.facilities[1].throughput = .reported(412, from: "test", at: now)
        equal(RoomMeasures.of(fast, scene: scene, now: now).panels[0].bars[1].share, 412.0 / 450, "a faster building stretches the scale")

        equal(RoomLenses.figure(40), "40", "a whole figure has no decimal")
        equal(RoomLenses.figure(62.74), "62.7", "another has one")
        equal(RoomLenses.short(1_900_000), "1.9M", "millions")
        equal(RoomLenses.short(212_400), "212k", "hundreds of thousands")
        equal(RoomLenses.middle([3, 1, 2]) ?? 0, 2, "the middle of three")
        expect(RoomLenses.middle([]) == nil, "and of nothing")
    }
}
