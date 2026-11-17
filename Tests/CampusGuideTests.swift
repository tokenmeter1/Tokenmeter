import Foundation

/// Gizmo's rounds on the campus: where it walks, where it stops and what it says there.
extension Tests {
    static func campusGuide() {
        let now = Date()
        func card(_ engine: String, model: String = "qwen3", port: Int = 8080, status: String = "online",
                  tps: Double? = nil, active: Int? = nil, waiting: Int? = nil, slots: Int? = nil) -> StatusReport.Server {
            var card = StatusReport.Server(id: "\(engine):\(port):\(model)", engine: engine, model: model,
                                           host: "127.0.0.1", port: port, status: status)
            card.generationTPS = tps; card.activeRequests = active; card.deferredRequests = waiting; card.slots = slots
            return card
        }
        func report(_ host: String, _ cards: [StatusReport.Server]) -> StatusReport {
            var report = StatusReport(host: host, time: now)
            report.servers = cards
            report.system.gpuPercent = 40
            return report
        }
        func scene(_ reports: [(id: String, report: StatusReport, online: Bool)]) -> CampusScene {
            var state = CampusState(at: now)
            for (index, entry) in reports.enumerated() {
                state.plots.append(Facility.plot(entry.report, id: entry.id, remote: index > 0, online: entry.online, now: now))
                state.facilities += Facility.facilities(entry.report, machineID: entry.id, now: now)
            }
            return CampusScene.of(state)
        }
        /// Whether a point is on a road of some plot or on a link between two.
        func onRoad(_ x: Double, _ y: Double, in scene: CampusScene) -> Bool {
            let slack = 0.45
            for plot in scene.plots {
                for road in plot.roads where x >= road.x - slack && x <= road.x + road.w + slack
                    && y >= road.y - slack && y <= road.y + road.d + slack { return true }
            }
            for link in scene.links {
                for index in link.points.indices.dropLast() {
                    let from = link.points[index], to = link.points[index + 1]
                    if x >= min(from.x, to.x) - slack, x <= max(from.x, to.x) + slack,
                       y >= min(from.y, to.y) - slack, y <= max(from.y, to.y) + slack { return true }
                }
            }
            return false
        }

        // MARK: Nothing to walk, and nothing to say.
        equal(CampusGuide.of(CampusScene()).route.count, 0, "no machines, no round")
        expect(CampusGuide().place(3) == nil, "and no Gizmo")
        let silent = scene([("here", report("forge", [card("llama.cpp", status: "offline")]), false)])
        equal(silent.guide.route.count, 1, "a machine that isn't answering has one place for Gizmo to wait")
        expect(silent.guide.route[0].say.isEmpty, "with nothing to say there")
        if let waiting = silent.guide.place(40) {
            expect(!waiting.walking && waiting.stop == -1, "so it stands still")
        }

        // MARK: One machine: its tower, then each building on the road.
        let one = scene([("here", report("forge", [card("llama.cpp", tps: 48, active: 4, waiting: 6, slots: 4),
                                                    card("vLLM", model: "gemma", port: 8000, tps: 143, active: 3, waiting: 0),
                                                    card("llama.cpp", model: "old", port: 8090, status: "offline")]), true)])
        let guide = one.guide
        let stops = guide.route.filter { !$0.say.isEmpty }
        equal(stops.count, 3, "the tower and the two buildings that are running; nothing to say at one that isn't")
        equal(stops[0].about, "here", "it starts at the machine's tower")
        equal(stops[0].say, "forge's graphics card is 40% busy.", "and says how hard the machine works")
        let said = { (model: String) in stops.first { stop in one.buildings.contains { $0.id == stop.about && $0.model == model } } }
        let crowded = said("qwen3")?.say ?? "", cruising = said("gemma")?.say ?? ""
        expect(crowded.contains("every desk busy and 6 requests in line"), "a full building with a queue: \(crowded)")
        expect(crowded.contains("More slots would help"), "with what would help")
        equal(cruising, "gemma is cruising. 143 tokens a second and nobody waiting.", "a busy one with no queue")
        expect(stops[1].x < stops[2].x, "from left to right along the road")
        for stop in stops { expect(onRoad(stop.x, stop.y, in: one), "it stands on the road: \(stop.x), \(stop.y)") }
        if let stop = said("qwen3"), let building = one.buildings.first(where: { $0.id == stop.about }) {
            equal(stop.x, building.entry.x, "in front of the building's door")
        }

        // Where it is follows from the clock alone.
        if let start = guide.place(0), let later = guide.place(CampusGuide.pause - 0.1) {
            expect(!start.walking && start.stop >= 0, "it begins standing at its first stop")
            equal(guide.route[start.stop].about, "here", "the tower")
            equal(later, start, "and stays for the whole pause")
        }
        if let walking = guide.place(CampusGuide.pause + 0.2) {
            expect(walking.walking && walking.stop == -1, "then it walks, saying nothing")
            equal(walking.facing, 1, "to the right along the road, so it faces right")
            expect(abs(walking.spot.x - (stops[0].x + 0.2 * CampusGuide.pace)) < 0.001, "at its pace")
        }
        let round = guide.round
        expect(round > 3 * CampusGuide.pause, "a round is the pauses and the walking: \(round)")
        equal(guide.place(round + 1.25), guide.place(1.25), "and then it starts again")
        expect(guide.place(-5) == guide.place(0), "a clock that hasn't started is the start")
        var onTheRoad = true, clearOfBuildings = true, standing = 0.0
        var clock = 0.0
        while clock < round {
            if let place = guide.place(clock) {
                if !onRoad(place.spot.x, place.spot.y, in: one) { onTheRoad = false }
                let blocks = one.buildings.map(\.block) + one.plots.map(\.tower)
                if blocks.contains(where: { $0.holds(place.spot, pad: 0) }) { clearOfBuildings = false }
                if !place.walking { standing += 0.25 }
            }
            clock += 0.25
        }
        expect(onTheRoad, "it keeps to the roads all the way round")
        expect(clearOfBuildings, "and never walks through a building or a tower")
        expect(abs(standing - 3 * CampusGuide.pause) < 1, "it stands for its three pauses and walks the rest: \(standing)")
        if let back = guide.place(round - 0.2) {
            equal(back.facing, -1, "on the way home it faces left")
        }

        // MARK: What it says about the other kinds of building.
        func line(_ card: StatusReport.Server) -> String {
            let found = scene([("here", report("forge", [card]), true)])
            return found.guide.route.first { $0.about == found.buildings[0].id }?.say ?? ""
        }
        equal(line(card("Kapitsa", port: 8000, tps: 39.5)), "qwen3 is writing, but Kapitsa only tells me how fast, not how many.",
              "an engine that reports only its speed")
        equal(line(card("Kapitsa", port: 8000, tps: 0)), "qwen3 is quiet. Kapitsa tells me its speed, not its requests.", "and a quiet one")
        equal(line(card("LM Studio", port: 1234)), "qwen3 is loaded. LM Studio doesn't say what it is working on.",
              "an engine that says only what it holds")
        equal(line(card("oMLX", port: 8010, status: "loading")), "qwen3 is still being loaded into memory.", "a model loading")
        equal(line(card("llama.cpp", tps: 0, active: 0, waiting: 0, slots: 4)), "qwen3 is ready and quiet.", "an idle one")
        equal(line(card("llama.cpp", active: 1, waiting: 0, slots: 4)), "qwen3 is answering one request and nobody waiting.",
              "one that counts requests and reports no speed")
        equal(line(card("llama.cpp", tps: 8, active: 1, waiting: 1, slots: 4)), "qwen3 has one request in line.",
              "a queue with a desk still free claims no shortage of slots")
        equal(CampusGuide.speed(143.4), "143", "a speed is said in whole tokens")
        equal(CampusGuide.speed(7.25), "7.2", "with a decimal under ten")
        var plot = one.plots[0]
        plot.hot = true
        equal(CampusGuide.line(about: plot), "forge is running hot and slowing itself down. I would give it some air.", "a hot machine")
        plot.hot = false
        plot.chip = "Memory is nearly full"
        equal(CampusGuide.line(about: plot), "forge wants a look: Memory is nearly full.", "a machine with trouble")
        plot.chip = ""
        plot.load = -1
        expect(CampusGuide.line(about: plot).contains("doesn't say how hard"), "a machine that reports no load says so")
        plot.load = 0.02
        expect(CampusGuide.line(about: plot).contains("taking it easy"), "an idle machine")

        // MARK: Connected machines: across the link and back.
        let two = scene([("here", report("forge", [card("llama.cpp", tps: 10, active: 1, slots: 2)]), true),
                         ("studio.local", report("studio", [card("Kapitsa", port: 8000, tps: 39.5)]), true)])
        let both = Set(two.guide.route.filter { !$0.say.isEmpty }.map(\.about))
        expect(both.contains("here") && both.contains("studio.local"), "it visits both towers")
        equal(both.count, 4, "and both buildings")
        var kept = true
        clock = 0
        while clock < two.guide.round {
            if let place = two.guide.place(clock), !onRoad(place.spot.x, place.spot.y, in: two) { kept = false }
            clock += 0.25
        }
        expect(kept, "by the road up the side and the link between the plots")
        let away = scene([("here", report("forge", [card("llama.cpp", tps: 10, active: 1, slots: 2)]), true),
                          ("studio.local", report("studio", [card("Kapitsa", port: 8000, tps: 39.5)]), false)])
        let behind = away.plots[1]
        expect(!away.guide.route.contains { $0.y < behind.y + behind.depth }, "it doesn't walk to a machine that isn't answering")
        let three = scene([("here", report("forge", [card("llama.cpp", tps: 10, active: 1, slots: 2)]), true),
                           ("studio.local", report("studio", [card("Kapitsa", port: 8000, tps: 39.5)]), true),
                           ("rack", report("rack", [card("vLLM", port: 8000, tps: 20, active: 1)]), true)])
        let all = Set(three.guide.route.filter { !$0.say.isEmpty }.map(\.about))
        expect(all.contains("rack"), "a third machine, beside the first, is on the round too")
        kept = true
        clock = 0
        while clock < three.guide.round {
            if let place = three.guide.place(clock), !onRoad(place.spot.x, place.spot.y, in: three) { kept = false }
            clock += 0.25
        }
        expect(kept, "still by the roads")
        equal(three.guide.route.filter { !$0.say.isEmpty }.count, 6, "three towers and three buildings, each once a round")

        // MARK: The painter draws it, and the pointer finds it.
        let view = CampusProjection(scene: one, width: 1100, height: 640)
        var plain = CampusPainter(scene: one, view: view, clock: 2)
        let without = plain.paint().count
        var guided = CampusPainter(scene: one, view: view, clock: 2)
        guided.guide = guide.place(2)
        let quiet = guided.paint().count
        guided.speaking = true
        let speaking = guided.paint().count
        expect(quiet > without, "Gizmo is drawn when it has a place")
        expect(speaking > quiet, "with its speech dots while it speaks")
        if let place = guide.place(2) {
            let box = CampusGuide.bounds(place, view: view), foot = view.point(place.spot.x, place.spot.y)
            expect(foot.x > box.x0 && foot.x < box.x1 && foot.y > box.y0 && foot.y <= box.y1, "its feet are inside its outline")
            expect(box.y1 - box.y0 > view.tile, "which is as tall as it is")
        }
    }
}
