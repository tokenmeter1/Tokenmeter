import Foundation

/// The campus scene: where everything stands, which parts of a building may be drawn, and what the labels say.
extension Tests {
    static func campusScene() {
        let now = Date()
        func card(_ engine: String, model: String = "qwen3", port: Int = 8080, status: String = "online",
                  tps: Double? = nil, active: Int? = nil, waiting: Int? = nil, slots: Int? = nil,
                  memory: Double? = nil) -> StatusReport.Server {
            var card = StatusReport.Server(id: "\(engine):\(port):\(model)", engine: engine, model: model,
                                           host: "127.0.0.1", port: port, status: status)
            card.generationTPS = tps; card.activeRequests = active; card.deferredRequests = waiting
            card.slots = slots; card.memoryUsedGB = memory
            return card
        }
        func campus(_ reports: [(id: String, report: StatusReport, online: Bool)]) -> CampusState {
            var state = CampusState(at: now)
            for (index, entry) in reports.enumerated() {
                state.plots.append(Facility.plot(entry.report, id: entry.id, remote: index > 0, online: entry.online, now: now))
                state.facilities += Facility.facilities(entry.report, machineID: entry.id, now: now)
            }
            return state
        }
        func report(_ host: String, _ cards: [StatusReport.Server], doctor: [DoctorFinding] = []) -> StatusReport {
            var report = StatusReport(host: host, time: now)
            report.servers = cards
            report.system.memoryTotalGB = 64
            report.system.memoryAvailableGB = 32
            report.system.gpuPercent = 40
            if !doctor.isEmpty { report.doctor = doctor }
            return report
        }

        // MARK: Everything reported: desks, a queue, a stream and a caption with the real numbers.
        let busy = CampusScene.of(campus([("here", report("forge", [card("llama.cpp", tps: 48, active: 2, waiting: 3, slots: 4)]), true)]))
        equal(busy.plots.count, 1, "one machine, one plot")
        equal(busy.buildings.count, 1, "one engine, one building")
        let full = busy.buildings[0]
        equal(full.mode, "full", "the room can be drawn in full")
        equal(full.desks, 4, "four desks")
        equal(full.busy, 2, "two of them taken")
        equal(full.queue, 3, "three parcels at the gate")
        expect(full.streamDots > 0 && full.streamSpeed > 0, "and a stream of tokens leaving")
        equal(full.tone, "violet", "a building answering a request is violet")
        equal(full.caption, "2 of 4 desks busy · 3 waiting · 48 tok/s", "the caption says what it is doing")
        expect(busy.moving, "something is happening, so the painter animates")
        expect(full.x > busy.plots[0].x && full.x < busy.plots[0].x + busy.plots[0].width, "the building stands on its plot")
        expect(full.y > busy.plots[0].y && full.y < busy.plots[0].y + busy.plots[0].depth, "well inside it")

        // MARK: An engine that reports no limit has no desks, and one that reports no activity says so.
        let vllm = CampusScene.of(campus([("here", report("forge", [card("vLLM", port: 8000, tps: 20, active: 1)]), true)])).buildings[0]
        equal(vllm.desks, 0, "vLLM never says how many it serves at once, so no desks are drawn")
        equal(vllm.queue, -1, "and nothing is claimed about a queue it didn't report")
        equal(vllm.caption, "1 request being answered · 20 tok/s", "the caption says what it does know")
        let ollama = CampusScene.of(campus([("here", report("forge", [card("Ollama", port: 11434, memory: 7.5)]), true)])).buildings[0]
        equal(ollama.mode, "loaded", "Ollama can only show what it holds")
        expect(ollama.activityUnknown, "so the building says the activity isn't reported")
        equal(ollama.desks, 0, "with no desks")
        equal(ollama.streamDots, 0, "and no stream")
        equal(ollama.tone, "green", "a healthy, quiet building is green")
        equal(ollama.caption, "Loaded · activity not reported", "and it says as much")

        // MARK: A building that isn't answering stays on the campus, grey, and says when it was last seen.
        let dark = CampusScene.of(campus([("here", report("forge", [card("llama.cpp", status: "offline")]), true)])).buildings[0]
        equal(dark.tone, "grey", "a building that isn't running is grey")
        equal(dark.state, "dark", "and dark")
        equal(dark.caption, "Not running", "with nothing claimed about it")
        expect(dark.lit < 0.2, "its windows are nearly out")
        let loading = CampusScene.of(campus([("here", report("forge", [card("llama.cpp", status: "loading")]), true)])).buildings[0]
        equal(loading.tone, "blue", "a model being loaded is blue")
        expect(loading.badges.contains("Loading"), "with a chip above the roof")

        // MARK: Two machines: two plots side by side, the near one's labels in front.
        let two = CampusScene.of(campus([("here", report("forge", [card("llama.cpp", tps: 10, active: 1, slots: 2)]), true),
                                         ("studio.local", report("studio", [card("oMLX", model: "gemma", port: 8000)]), true)]))
        equal(two.plots.count, 2, "a plot each")
        equal(two.plots.map(\.name), ["This machine · forge", "studio"], "this machine first, and named as such")
        expect(two.plots[1].remote, "the other machine is marked")
        let apart = two.plots[0].x + two.plots[0].width <= two.plots[1].x || two.plots[1].y >= two.plots[0].y + two.plots[0].depth
        expect(apart, "the plots don't overlap")
        expect(two.plots.contains { $0.labelAhead } && two.buildings.contains { $0.labelBelow },
               "the near row's labels go in front of what they name")
        equal(two.buildings.count, 2, "one building per engine")
        equal(two.buildings[1].plot, "studio.local", "each building knows its plot")

        // MARK: A machine that stopped answering keeps its plot, with nothing claimed about its figures.
        let away = CampusScene.of(campus([("here", report("forge", []), true),
                                          ("studio.local", report("studio", [card("oMLX", port: 8000)]), false)]))
        equal(away.plots[1].state, "dark", "a machine that isn't answering is dark")
        expect(away.plots[1].meters.allSatisfy { !$0.known }, "and none of its figures are shown")
        expect(!away.moving, "with nothing moving")

        // MARK: What the Doctor found is on the building, and the worst of it on the plot.
        let queue = DoctorFinding(id: "queue:a", kind: "queue", severity: 2, title: "Requests are waiting in line",
                                  evidence: "3 waiting.", advice: "Give it more slots. The model isn't slow.", subject: "qwen3")
        let heat = DoctorFinding(id: "thermal", kind: "thermal", severity: 3, title: "Slowing down to cool off",
                                 evidence: "Hot.", advice: "Let it cool.", subject: nil)
        let trouble = CampusScene.of(campus([("here", report("forge", [card("llama.cpp", tps: 5, active: 2, waiting: 3, slots: 2)],
                                                             doctor: [heat, queue]), true)]))
        equal(trouble.buildings[0].trouble, "Requests are waiting in line", "the building carries its own finding")
        equal(trouble.buildings[0].tone, "amber", "and turns amber")
        equal(trouble.plots[0].trouble, "Slowing down to cool off", "the machine carries its own")
        equal(trouble.plots[0].tone, "red", "and turns red")

        // MARK: The hover panels: a figure or the reason there isn't one.
        let panel = CampusScene.of(campus([("here", report("forge", [card("Ollama", port: 11434, memory: 7.5)]), true)])).buildings[0]
        let answering = panel.meters.first { $0.name == "Answering" }
        equal(answering?.text, "—", "a figure nothing reports is a dash")
        expect(answering?.known == false, "marked as missing")
        expect(answering?.detail.contains("never reports") == true, "with the reason beside it")
        equal(panel.meters.first { $0.name == "Memory" }?.text, "7.5 GB", "and a reported one is the figure")
        expect(panel.meters.first { $0.name == "Memory" }?.detail.contains("api/ps") == true, "naming where it came from")

        // MARK: The stream grows with the engine's speed, but never into a crowd.
        equal(CampusScene.dots(0), 0, "no tokens, no stream")
        expect(CampusScene.dots(20) < CampusScene.dots(200), "a faster engine has more dots")
        expect(CampusScene.dots(100_000) <= 8, "but never more than a handful")
        expect(CampusScene.speed(100_000) <= 1.9, "and they never blur")

        // MARK: Many engines: the campus grows, desks are capped and the caption keeps the real count.
        let crowd = CampusScene.of(campus([("here", report("forge", (0..<7).map {
            card("llama.cpp", model: "model\($0)", port: 8080 + $0, tps: 4, active: 1, slots: 32)
        }), true)]))
        equal(crowd.buildings.count, 7, "a building each")
        equal(crowd.buildings[0].desks, CampusScene.mostDesks, "desks drawn are capped")
        equal(crowd.buildings[0].caption, "1 of 32 desks busy · 4 tok/s", "the caption keeps the real number")
        expect(crowd.tilesWide > busy.tilesWide, "the campus is wider than it was for one engine")

        projection(crowd)
    }

    /// The isometric view: tiles to points, and back again for the hover.
    private static func projection(_ scene: CampusScene) {
        let view = CampusProjection(scene: scene, width: 900, height: 420)
        expect(view.tile >= 16 && view.tile <= 52, "a tile is a sensible size")
        let near = view.point(0, 0), right = view.point(1, 0), down = view.point(0, 1), up = view.point(0, 0, 1)
        expect(right.x > near.x && right.y > near.y, "going along x goes right and down")
        expect(down.x < near.x && down.y > near.y, "going along y goes left and down")
        expect(up.y < near.y, "and height goes up")

        // The hover finds what is under the pointer.
        guard let building = scene.buildings.first else { return expect(false, "the scene has a building") }
        let base = view.point(building.x, building.y)
        let found = view.building(at: (x: base.x, y: base.y - 4), in: scene)
        equal(found?.id, building.id, "the pointer over a building finds it")
        let off = view.building(at: (x: base.x, y: base.y + 400), in: scene)
        expect(off == nil, "and finds none well below the campus")
        guard let plot = scene.plots.first else { return expect(false, "the scene has a plot") }
        let middle = view.point(plot.x + plot.width / 2, plot.y + plot.depth / 2)
        equal(view.plot(at: (x: middle.x, y: middle.y), in: scene)?.id, plot.id, "the pointer over a plot finds it")
        expect(view.plot(at: (x: middle.x, y: middle.y - 4000), in: scene) == nil, "and none above the campus")
    }
}
