import Foundation

/// The inside of a building: desks, the couriers' errands, what is written on the walls, and the Activity lens.
extension Tests {
    static func roomInside() {
        let now = Date(timeIntervalSince1970: 1_763_410_935)
        func card(_ engine: String, model: String = "qwen3", port: Int = 8080, status: String = "online",
                  tps: Double? = nil, active: Int? = nil, waiting: Int? = nil, slots: Int? = nil,
                  served: Int? = nil, memory: Double? = nil, context: Int? = nil, cache: Double? = nil) -> StatusReport.Server {
            var card = StatusReport.Server(id: "\(engine):\(port):\(model)", engine: engine, model: model,
                                           host: "127.0.0.1", port: port, status: status)
            card.generationTPS = tps; card.activeRequests = active; card.deferredRequests = waiting
            card.slots = slots; card.requestsServed = served; card.memoryUsedGB = memory
            card.usableContext = context; card.cacheHitRate = cache
            return card
        }
        func campus(_ cards: [StatusReport.Server], at: Date = now) -> CampusState {
            var report = StatusReport(host: "forge", time: at)
            report.servers = cards
            report.system.memoryTotalGB = 64
            report.system.memoryAvailableGB = 32
            report.system.gpuPercent = 40
            var state = CampusState(at: at)
            state.plots = [Facility.plot(report, id: "here", remote: false, now: at)]
            state.facilities = Facility.facilities(report, machineID: "here", now: at)
            return state
        }
        func rooms(_ state: CampusState, events: [RoomEvent] = [], frames: [RoomFrame] = [], at: Date = now) -> [RoomInside] {
            RoomInside.all(state, scene: CampusScene.of(state), events: events, frames: frames, now: at)
        }

        // MARK: Everything reported: desks, a queue, the walls' writing.
        let busy = campus([card("llama.cpp", tps: 48, active: 2, waiting: 3, slots: 4, served: 1_286, memory: 21.4,
                                context: 32_768, cache: 0.5)])
        let room = rooms(busy)[0]
        equal(room.mode, "full", "an engine that counts its requests against its slots has a room that can be seen into")
        expect(room.visible && room.online, "its desks can be lit or idle")
        equal(room.stations.count, 4, "a desk for each slot")
        equal(room.stations.map(\.busy), [true, true, false, false], "the busy desks fill from the first")
        equal(room.stations[0].x, 3.3, "the first desk stands where the rendering puts it")
        equal(room.stations[0].y, 3, "in the back row")
        equal(room.queue, 3, "three parcels wait on the way in")
        equal(room.inLabel, "In · 3 waiting", "and the way in says so")
        equal(room.outLabel, "Out · 1,286 finished", "the way out counts what has left")
        equal(room.board[0], "QWEN3", "the board carries the model's name")
        equal(room.board[1], "llama.cpp · 48.0 tok/s out", "what it is doing")
        equal(room.board[2], "21.4 GB in memory · context 32k", "and what it holds")
        expect(room.concurrency.hasPrefix("4 slots"), "the plaque says how many it serves at once: \(room.concurrency)")
        equal(room.cache, "50% of prompts reused", "the cache plaque says what the engine reports")
        equal(room.cacheFill, 0.5, "and the shelves are half full")
        equal(room.vault, 21.4 / 32, "the racks stand for the next eight gigabytes above the model")
        expect(room.stations[0].say.contains("Slot 1 is answering a request"), "Gizmo explains a busy desk")
        expect(room.stations[0].say.contains("no percentage"), "and says why it gives no share: \(room.stations[0].say)")
        expect(room.stations[3].say.contains("3 parcels are waiting"), "at a free desk it says what is waiting")
        expect(room.trips.isEmpty && room.belt.isEmpty, "nothing was reported starting or finishing, so no courier is out")
        expect(room.streamDots > 0, "tokens stream out")

        // The light from the vault to a writing desk follows the tokens a second.
        let slow = RoomInside.feed(8, desks: 4, known: true), brisk = RoomInside.feed(64, desks: 4, known: true)
        let racing = RoomInside.feed(120, desks: 1, known: true)
        expect(slow.dots < brisk.dots && brisk.dots < racing.dots, "more dots the faster it writes: \(slow.dots), \(brisk.dots), \(racing.dots)")
        expect(slow.speed < brisk.speed && brisk.speed < racing.speed, "and they move faster")
        expect(RoomInside.feed(64, desks: 1, known: true).speed > brisk.speed, "one desk writing it all is busier than four sharing it")
        expect(RoomInside.feed(5_000, desks: 1, known: true).dots <= 7, "with a ceiling, so a conduit is never a solid line")
        equal(RoomInside.feed(0, desks: 2, known: false).dots, 1, "an engine that reports no speed gets one dot")
        expect(RoomInside.feed(0, desks: 2, known: true).speed < slow.speed, "and one that reports none being written an unhurried one")
        equal(room.feedDots, RoomInside.feed(room.stream, desks: room.stations.filter(\.busy).count, known: true).dots,
              "the room carries it for both painters")
        for id in ["busy", "idle", "awaiting", "ready", "hidden", "courier", "gizmo", "parcel", "vault", "cache", "core", "cool", "in", "out"] {
            expect(room.tip(id) != nil, "there is a hover card for \(id)")
        }
        equal(room.tip("out")?.rows.first, ["1,286", "Finished since start"], "the way out's card has its figure")

        // More slots than the room holds: two rows of four, and the plaque gives the real number.
        let wide = rooms(campus([card("llama.cpp", tps: 10, active: 5, waiting: 0, slots: 16)]))[0]
        equal(wide.stations.count, RoomInside.mostStations, "eight desks at most")
        equal(wide.stations[4].y, 6, "the fifth starts the front row")
        equal(wide.stations.filter(\.busy).count, 5, "five of them lit")
        expect(wide.concurrency.contains("16 slots") && wide.concurrency.contains("8 shown"), "the plaque says so: \(wide.concurrency)")

        // An engine with no limit has a desk for each request it is running.
        let loose = rooms(campus([card("vLLM", port: 8000, tps: 20, active: 3)]))[0]
        expect(loose.visible, "vLLM counts its requests")
        equal(loose.stations.count, 3, "so there is a desk for each")
        equal(loose.concurrency, "no limit reported", "and the plaque doesn't make one up")

        // MARK: Couriers: an errand for each request the engine says started or finished.
        let earlier = campus([card("llama.cpp", tps: 30, active: 1, waiting: 0, slots: 4, served: 10, cache: 0.5)],
                             at: now.addingTimeInterval(-2))
        let later = campus([card("llama.cpp", tps: 48, active: 2, waiting: 0, slots: 4, served: 11, cache: 0.5)])
        let events = RoomEvents.between(earlier, later)
        let finished = events.first { $0.kind == "requestFinished" }, started = events.first { $0.kind == "requestStarted" }
        equal(finished?.count, 1, "one request finished")
        equal(finished?.level, 2, "and the event says how many were running afterwards")
        equal(started?.count, 2, "two started: the one that took its place, and one more")
        equal(started?.level, 2, "with the same count")
        let errands = rooms(later, events: events)[0]
        equal(errands.trips.count, 3, "three errands")
        equal(Set(errands.trips.map(\.courier)).count, 3, "a courier each")
        let ship = errands.trips.first { $0.kind == "ship" }
        equal(ship?.station, 2, "the finished answer leaves the first desk that went dark")
        equal(errands.trips.filter { $0.kind == "deliver" }.map(\.station).sorted(), [0, 1], "the new requests go to the lit desks")
        equal(errands.belt.count, 1, "the finished answer rides out once it is put down")
        if let ship {
            expect(ship.handover > 0 && ship.handover < ship.length, "it is lifted off the desk partway through the errand")
            equal(errands.belt[0], ship.start + RoomInside.drop(ship), "and reaches the way out when the courier does")
            equal(ship.legs.map(\.carry), ["", "green", ""], "empty hands, then the answer, then empty hands")
        }
        if let deliver = errands.trips.first(where: { $0.kind == "deliver" }) {
            expect(deliver.legs.contains { $0.sparks && $0.pause == RoomInside.cachePause },
                   "the engine reuses prompts, so the courier stops at the cache")
            equal(deliver.legs.map(\.carry), ["", "amber", "amber", "blue", ""], "the parcel is marked once the cached part is on board")
            let setOff = CampusPainter.place(on: deliver, elapsed: 0)
            equal(setOff.x, RoomInside.homes[deliver.courier], "it sets off from its pad")
            expect(setOff.walking && setOff.carry.isEmpty, "walking, with empty hands")
            let after = CampusPainter.place(on: deliver, elapsed: deliver.handover + 0.01)
            expect(after.carry.isEmpty, "after the desk it carries nothing")
            let done = CampusPainter.place(on: deliver, elapsed: deliver.length + 1)
            expect(done.x == RoomInside.homes[deliver.courier] && done.y == RoomInside.front && !done.walking, "and it ends on its pad")
            let clock = deliver.start
            equal(CampusPainter.state(errands, station: deliver.station, now: clock + 0.1), "awaiting",
                  "the desk waits for its parcel while the courier is on the way")
            equal(CampusPainter.state(errands, station: deliver.station, now: clock + deliver.handover + 0.1), "writing",
                  "and lights once it is put down")
            expect(CampusPainter.errand(errands, courier: deliver.courier, now: clock + 1) != nil, "the courier is out meanwhile")
            expect(CampusPainter.errand(errands, courier: deliver.courier, now: clock + deliver.length + 1) == nil, "and back afterwards")
        }
        if let ship {
            equal(CampusPainter.state(errands, station: ship.station, now: ship.start + 0.1), "ready",
                  "a finished answer waits on its desk for a courier")
            equal(CampusPainter.state(errands, station: ship.station, now: ship.start + ship.handover + 0.1), "idle",
                  "and the desk is free once it is collected")
        }
        let plain = rooms(campus([card("llama.cpp", tps: 48, active: 2, waiting: 0, slots: 4, served: 11)]), events: events)[0]
        expect(!plain.trips.contains { trip in trip.legs.contains { $0.sparks } }, "with no cache reported no courier stops at it")
        expect(rooms(later, events: events, at: now.addingTimeInterval(30))[0].trips.isEmpty, "an errand that is over isn't kept")
        expect(rooms(later, events: events, at: now.addingTimeInterval(90))[0].belt.isEmpty, "nor is an old event")
        // All three couriers out: a request that starts then has none.
        var crowd = events.filter { $0.kind == "requestStarted" }
        crowd[0].count = 3
        crowd[0].level = 3
        var late = crowd[0]
        late.at = now.addingTimeInterval(0.5)
        late.count = 1
        late.level = 4
        equal(rooms(later, events: crowd + [late], at: now.addingTimeInterval(1))[0].trips.count, 3,
              "three couriers, three errands, however many requests start")

        // MARK: Rooms that can't be seen into say so.
        let flow = rooms(campus([card("Kapitsa", port: 8000, tps: 39.5, memory: 44.1)]))[0]
        equal(flow.mode, "flow", "an engine that reports only its speed")
        expect(!flow.visible && flow.stations.count == 2 && !flow.stations.contains { $0.busy }, "has desks marked as not visible")
        expect(flow.say.contains("only reports the speed"), "and Gizmo says why: \(flow.say)")
        equal(CampusPainter.state(flow, station: 0, now: now.timeIntervalSince1970), "hidden", "a desk there is neither lit nor idle")
        expect(flow.concurrency.contains("not reported"), "the plaque doesn't guess a number")
        equal(flow.inLabel, "In", "nor does the way in claim a queue")
        expect(flow.coreActive, "the core works while tokens flow")
        let loaded = rooms(campus([card("LM Studio", port: 1234, memory: 3.1)]))[0]
        equal(loaded.mode, "loaded", "an engine that says only what it holds")
        expect(loaded.say.contains("doesn't say whether any are running"), "Gizmo says the couriers stay parked")
        expect(loaded.spark.isEmpty && loaded.sparkNote.contains("not reported"), "and the line of tokens a second says it isn't reported")
        let loading = rooms(campus([card("oMLX", port: 8010, status: "loading")]))[0]
        equal(loading.mode, "loading", "a model being loaded")
        expect(loading.say.contains("still being loaded") && loading.coreActive, "the core works, the desks wait")
        let dark = rooms(campus([card("llama.cpp", status: "offline")]))[0]
        expect(!dark.online && dark.vault == 0 && dark.cache == "unknown", "a room nobody is answering in has nothing lit")
        expect(dark.say.contains("as it was last seen"), "and Gizmo says so")

        // MARK: The last ten minutes of tokens a second.
        var frames: [RoomFrame] = []
        for step in 0..<10 {
            var frame = RoomFrame(campus([card("llama.cpp", tps: Double(step) * 10, active: 2, waiting: 0, slots: 4)]))
            frame.at = now.addingTimeInterval(-540 + Double(step) * 60)
            frames.append(frame)
        }
        let traced = rooms(busy, frames: frames)[0]
        equal(traced.spark.count, 41, "forty steps")
        expect(traced.spark.allSatisfy { $0 >= 0 && $0 <= 1 }, "each a share of the highest")
        equal(traced.spark.max(), 1, "the highest is the top of the panel")
        equal(traced.spark.last, 48.0 / 80, "the line ends at what it writes now, in place of the newest frame")
        expect(room.spark.isEmpty && room.sparkNote == "nothing recorded yet", "with nothing recorded there is no line")

        // MARK: Figures in words.
        equal(RoomInside.grouped(1_286), "1,286", "thousands are grouped")
        equal(RoomInside.grouped(12), "12", "small numbers are left alone")
        equal(RoomInside.grouped(1_234_567), "1,234,567", "millions too")
        equal(RoomInside.short(32_768), "32k", "a context window in thousands")
        equal(RoomInside.short(131_072), "128k", "counted in 1024s when it is a power of two")
        equal(RoomInside.short(4_000), "4k", "and in 1000s when it isn't")
        equal(RoomInside.short(512), "512", "small ones in full")

        // MARK: The painter: the room as strokes.
        let view = CampusProjection(reach: RoomInside.reach, width: 1114, height: 646)
        for corner in [view.point(0, 0, 3), view.point(12, 8, 0), view.point(RoomInside.beltEnd, RoomInside.aisle, 0),
                       view.point(1.95, 12.9, 0), view.point(0, 8, 3)] {
            expect(corner.x >= 0 && corner.x <= 1114 && corner.y >= 0 && corner.y <= 646, "the whole room fits the view")
        }
        var painter = CampusPainter(view: view, clock: 12.5)
        let inks = painter.paint(inside: errands, now: now.timeIntervalSince1970 + 2.4)
        expect(inks.count > 200, "a room is a few hundred strokes")
        var written: [String] = [], tags: [String] = []
        for ink in inks {
            switch ink {
            case .slant(let at, let words, let size, _, _, _):
                written.append(words)
                expect(at.x.isFinite && at.y.isFinite && size > 0, "wall writing has a place and a size")
            case .tag(_, _, let words, _, _): tags.append(words)
            case .shape(let points, _, _, _, _, _, _): expect(points.allSatisfy { $0.x.isFinite && $0.y.isFinite }, "every stroke is somewhere")
            default: break
            }
        }
        expect(written.contains("QWEN3") && written.contains("CONCURRENCY") && written.contains("PROMPT CACHE"),
               "the board and the plaques are written on the walls")
        equal(tags.count, 4, "a tag for each desk")
        expect(tags.allSatisfy { $0.hasPrefix("Slot ") }, "naming its slot")
        let hit = Set(painter.hits.map(\.id))
        for id in ["vault", "cache", "core", "cool", "in", "out", "gizmo", "slot0", "slot3", "courier0", "courier1", "courier2"] {
            expect(hit.contains(id), "\(id) can be hovered")
        }
        expect(painter.hits.allSatisfy { errands.tip($0.tip) != nil }, "and each has a card to show")
        expect(painter.hits.contains { $0.id.hasPrefix("courier") && !$0.sub.isEmpty }, "a courier on an errand says what it is doing")
        var queued = CampusPainter(view: view, clock: 0)
        _ = queued.paint(inside: room, now: 0)
        equal(queued.hits.filter { $0.id.hasPrefix("parcel") }.count, 3, "a parcel for each request waiting")
        var hidden = CampusPainter(view: view, clock: 0)
        let unseen = hidden.paint(inside: flow, now: 0)
        expect(unseen.contains { if case .tag(_, _, let words, _, _) = $0 { return words.contains("not visible") } else { return false } },
               "desks that can't be seen are tagged as not visible")

        // Gizmo goes round the busy desks, and to the one it is sent to.
        equal(CampusPainter.focus(room, clock: 0), 0, "it starts at the first busy desk")
        equal(CampusPainter.focus(room, clock: RoomInside.attention + 0.1), 1, "moves to the next")
        equal(CampusPainter.focus(room, clock: RoomInside.attention * 2 + 0.1), 0, "and back round")
        equal(CampusPainter.focus(room, clock: 3, pinned: 3), 3, "a desk it is sent to keeps it")
        equal(CampusPainter.focus(flow, clock: 40), 0, "in a room it can't see into it stays put")
        expect(CampusPainter.guide(room, clock: RoomInside.attention + 0.1).walking, "it walks between desks")
        expect(!CampusPainter.guide(room, clock: RoomInside.attention + 4).walking, "and stands once it is there")

        // MARK: The Activity lens.
        let lanes = RoomLane.all(busy, scene: CampusScene.of(busy))
        equal(lanes.count, 1, "a lane for each building")
        equal(lanes[0].waiting, 3, "its queue as cells")
        equal(lanes[0].desks, 4, "its desks")
        equal(lanes[0].busy, 2, "two of them lit")
        equal(lanes[0].outputHead, "Output · 48.0 tok/s", "its speed")
        equal(lanes[0].output, 0.15, "against a scale that leaves room above an ordinary speed")
        equal(lanes[0].desksHead, "Workstations", "an engine with a limit has workstations")
        let crowded = campus([card("llama.cpp", tps: 480, active: 4, waiting: 12, slots: 4)])
        let long = RoomLane.all(crowded, scene: CampusScene.of(crowded))[0]
        equal(long.waiting, RoomLane.mostWaiting, "nine cells at most")
        equal(long.waitingMore, "+3", "and the rest as a number")
        equal(long.output, 0.96, "the scale grows with the fastest building")
        let mixed = campus([card("Kapitsa", port: 8000, tps: 39.5), card("vLLM", model: "gemma", port: 8001, tps: 20, active: 1),
                            card("oMLX", model: "flash", port: 8010, status: "loading"),
                            card("llama.cpp", model: "coder", port: 8081, status: "offline")])
        let others = RoomLane.all(mixed, scene: CampusScene.of(mixed))
        equal(others.count, 4, "four buildings, four lanes")
        equal(others[0].waitingText, "not reported", "an engine that reports only speed has no queue to show")
        equal(others[0].desksText, "not reported", "nor desks")
        expect(others[0].output >= 0, "but its speed is a bar")
        equal(others[1].desksHead, "Requests running", "an engine with no limit shows what is running")
        equal(others[1].waitingText, "not reported", "vLLM here reports no queue")
        equal(others[2].outputText, "loading the model", "a model being loaded writes nothing yet")
        equal(others[3].waitingText, "unknown", "a building nobody answers in is unknown")
        equal(others[3].outputText, "unreachable", "and unreachable")
    }
}
