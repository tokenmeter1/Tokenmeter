import Foundation

/// The Machine Room's Topology and Performance lenses: who is drawn to which engine, and what each bar says.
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
        let nothing = RoomTopology.of(empty, scene: CampusScene.of(empty), now: now)
        expect(nothing.engines.isEmpty && nothing.clients.isEmpty && nothing.frames.isEmpty, "no machines, nothing drawn")
        expect(RoomMeasures.of(empty, scene: CampusScene.of(empty), now: now).panels.allSatisfy { $0.bars.isEmpty },
               "and no bars")

        // MARK: Three machines, as the concept draws them.
        let state = campus([
            ("here", report("Forge", [card("llama.cpp", "Qwen", port: 8080, tps: 48, active: 4, waiting: 6, slots: 4, served: 1286, memory: 21.4),
                                      card("vLLM", "Gemma", port: 8000, tps: 143, active: 3, waiting: 0, slots: 8, memory: 13.2),
                                      card("LM Studio", "Phi", port: 1234, memory: 3.1)], watts: 412), true),
            ("studio.local", report("Studio", [card("Kapitsa", "DeepSeek", port: 8000, tps: 39.5)]), true),
            ("rack", report("Rack box", [card("llama.cpp", "Coder", port: 8080, status: "offline")]), false)])
        let scene = CampusScene.of(state)
        let plain = RoomTopology.of(state, scene: scene, now: now)
        equal(plain.engines.map(\.name), ["llama.cpp :8080", "vLLM :8000", "LM Studio :1234", "Kapitsa :8000", "llama.cpp :8080"],
              "an engine box for each building, named by its port")
        equal(plain.engines.map(\.y), [40, 105, 170, 255, 340], "stacked by machine, with a step between machines")
        equal(plain.frames.map(\.name), ["FORGE", "STUDIO", "RACK BOX · UNREACHABLE"], "a frame round each machine's engines")
        equal(plain.frames.map(\.y), [32, 247, 332], "each starting just above its first engine")
        equal(plain.frames.map(\.height), [190, 60, 60], "and as tall as its engines")
        expect(plain.frames[2].dashed && !plain.frames[0].dashed, "a machine that isn't answering has a dashed frame")
        equal(plain.height, 417, "the sheet ends below the last frame's name")
        equal(plain.engines.map(\.status).prefix(4).map { $0 },
              ["Queueing", "Active", "Loaded · activity not visible", "Generating"], "each engine's state in a word or two")
        expect(plain.engines[4].status.hasPrefix("Unreachable"), "one on a machine that isn't answering: \(plain.engines[4].status)")
        expect(plain.engines[4].dim && !plain.engines[0].dim, "which is drawn dim")
        equal(plain.engines.map(\.holds), ["21.4 GB", "13.2 GB", "3.1 GB", "memory not reported", "stale"],
              "a model's memory, or why it isn't known")
        equal(plain.engines[0].tip.rows.first ?? [], ["4 / 4", "Slots answering a request"], "an engine's card starts with its slots")
        expect(plain.engines[0].tip.rows.contains(["6", "Waiting for a slot"]), "then its queue")
        expect(plain.engines[0].tip.rows.contains(["1,286", "Finished since start"]), "and what it has finished")
        expect(plain.engines[0].tip.rows.contains(["–", "Wait for the first token"]), "a wait nobody timed is a dash, not a zero")
        expect(plain.engines[2].tip.rows.contains(["–", "Activity not visible"]), "an engine that only says what it holds says so")
        expect(plain.engines[3].tip.rows.contains(["–", "Requests not reported"]), "one that reports only its speed too")
        equal(plain.engines[1].modelTip.rows.first ?? [], ["13.2 GB", "In memory"], "a model's card says what it holds")

        // Nobody named: every engine that answers hangs on Unknown clients.
        equal(plain.clients.map(\.id), [RoomTopology.unknown], "with no client seen there is only the unknown one")
        equal(plain.clients[0].to, plain.engines.prefix(4).map(\.id), "drawn to every engine that answers, and not to one that doesn't")
        expect(!plain.clients[0].known, "and drawn as not known")
        equal(plain.clients[0].y, 60, "at the top of the left side")

        // MARK: Clients the proxy and an agent named.
        var qwenDay = DayUsage(), gemmaDay = DayUsage()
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
        let named = RoomTopology.of(state, scene: scene, traffic: traffic, now: now)
        equal(named.clients.map(\.name), ["oh-my-pi", "Open WebUI", "Unknown clients"], "the busiest client first, the unknown last")
        equal(named.clients.map(\.via), ["agent report", "through the proxy", "not observed"], "each with how it is known")
        equal(named.clients[0].to, [named.engines[0].id], "the agent is drawn to the engine it asked")
        equal(named.clients[1].to, [named.engines[1].id], "and the proxy's client to its own")
        equal(named.clients[2].to, [named.engines[2].id, named.engines[3].id], "the unknown keeps the engines nobody was named for")
        equal(named.clients.map(\.y), [60, 180, 300], "spread down the left side")
        let agent = named.clients[0].tip.rows
        expect(agent.contains(["1", "Requests in the last hour"]), "the agent's requests of the last hour: \(agent)")
        expect(agent.contains(["4.0k", "Prompt tokens today"]), "its prompt tokens of the day")
        expect(agent.contains(["2.9 s", "Average wait for the first token"]), "its wait for the first token")
        expect(agent.contains(["75%", "Of its prompt tokens came from cache"]), "its cache share")
        expect(agent.contains(["2", "Agent sessions today"]), "and its sessions")
        let proxied = named.clients[1].tip.rows
        expect(proxied.contains(["5.0k", "Tokens today"]), "a client only the proxy saw has its tokens: \(proxied)")
        expect(proxied.contains(["12.6 s", "Average request time"]), "and the proxy's timing")
        expect(named.clients[1].tip.sub.hasSuffix("last request 1 min ago"), "with when it last asked: \(named.clients[1].tip.sub)")
        expect(named.engines[0].tip.foot.contains("oh-my-pi"), "an engine's card names its clients")
        expect(named.engines[0].tip.rows.contains(["2.9 s", "Wait for the first token"]), "and the wait its requests were timed at")
        expect(named.engines[2].tip.foot.contains("not known"), "or says they aren't known")

        // A good part of an engine's tokens without a name keeps it on the unknown client too.
        qwenDay.clients[DayUsage.unidentified] = 4_000
        let partly = RoomTopology.of(state, scene: scene, traffic: RoomTraffic(usage: ["localhost:8080": qwenDay,
                                                                                         "localhost:8000": gemmaDay]), now: now)
        expect(partly.clients.last?.to.contains(partly.engines[0].id) == true, "an engine with many unnamed tokens stays partly unknown")
        expect(partly.clients.last?.tip.rows.contains(["22%", "Of today's tokens here with no client name"]) == true,
               "and the card says how much of the day has no name: \(partly.clients.last?.tip.rows ?? [])")

        // One server holding two models: a client is drawn to the one its requests named.
        let twin = campus([("here", report("Mac", [card("oMLX", "small", port: 8010, tps: 20, active: 1),
                                                   card("oMLX", "large", port: 8010, tps: 0, active: 0)]), true)])
        var twinDay = DayUsage()
        twinDay.clients = ["Zed": 1_000]
        var zed = LoggedRequest(server: "localhost:8010", engine: "oMLX", model: "large", requests: 1, prompt: 100, cached: 0,
                                output: 50, at: now.addingTimeInterval(-30))
        zed.client = "Zed"
        let shared = RoomTopology.of(twin, scene: CampusScene.of(twin),
                                     traffic: RoomTraffic(usage: ["localhost:8010": twinDay], requests: [zed]), now: now)
        if let client = shared.clients.first, let large = shared.engines.first(where: { $0.model == "large" }) {
            equal(client.to, [large.id], "only to the model it asked for")
            equal(client.via, "named by the engine", "and an engine that lists its clients is how it is known")
        } else {
            expect(false, "the shared server has its client and both models")
        }
        // Many clients make the sheet taller rather than crowding it.
        var crowd = DayUsage()
        for index in 0..<9 { crowd.clients["app \(index)"] = 100 + index }
        let crowded = RoomTopology.of(twin, scene: CampusScene.of(twin), traffic: RoomTraffic(usage: ["localhost:8010": crowd]), now: now)
        equal(crowded.clients.count, 9, "nine clients")
        expect(zip(crowded.clients, crowded.clients.dropFirst()).allSatisfy { $1.y - $0.y >= 56 }, "keep their distance")
        expect(crowded.height >= (crowded.clients.last?.y ?? 0) + RoomTopology.box, "on a sheet tall enough for them")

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
        equal(RoomTopology.of(loading, scene: CampusScene.of(loading), now: now).engines.map(\.status), ["Loading the model"],
              "in the topology too")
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
