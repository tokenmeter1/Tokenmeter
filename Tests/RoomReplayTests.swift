import Foundation

/// The Machine Room's replay: a recorded frame back into a campus, the moment a scrubber points at, and the
/// marks along the scrubber.
extension Tests {
    static func roomReplay() {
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
        func campus(_ cards: [StatusReport.Server], at: Date, studio: Bool = true, hot: Bool = false) -> CampusState {
            var here = StatusReport(host: "Forge", time: at)
            here.servers = cards
            here.system.gpuPercent = 40
            here.system.powerWatts = 300
            here.system.memoryTotalGB = 64
            here.system.memoryAvailableGB = 16
            var there = StatusReport(host: "Studio", time: at)
            there.servers = [card("Kapitsa", "DeepSeek", port: 8000, tps: 39.5)]
            var state = CampusState(at: at)
            state.plots = [Facility.plot(here, id: "here", remote: false, now: at),
                           Facility.plot(there, id: "studio.local", remote: true, online: studio, now: at)]
            state.plots[1].throttling = hot
            state.facilities = Facility.facilities(here, machineID: "here", now: at)
            if studio { state.facilities += Facility.facilities(there, machineID: "studio.local", now: at) }
            return state
        }
        let busy = [card("llama.cpp", "Qwen", port: 8080, tps: 48, active: 4, waiting: 6, slots: 4, served: 1286, memory: 21.4),
                    card("LM Studio", "Phi", port: 1234, memory: 3.1),
                    card("oMLX", "small", port: 8010, tps: 20, active: 1),
                    card("oMLX", "large", port: 8010, status: "loading")]

        // MARK: A frame back into a campus.
        let live = campus(busy, at: now)
        let back = RoomReplay.state(RoomFrame(live))
        equal(back.at, now, "the campus is of the frame's moment")
        equal(back.facilities.map(\.id), live.facilities.map(\.id), "every facility is back, in its place")
        equal(back.facilities.map(\.machineID), live.facilities.map(\.machineID), "on its machine")
        equal(back.facilities.map(\.endpoint), live.facilities.map(\.endpoint), "at its address")
        equal(back.facilities.map(\.group), live.facilities.map(\.group), "in its server's group")
        equal(back.facilities.map(\.kind), live.facilities.map(\.kind), "with its engine's kind")
        equal(back.facilities.map(\.mode), live.facilities.map(\.mode), "drawn in the same mode")
        for (then, was) in zip(back.facilities, live.facilities) {
            equal(then.active.known ? then.active.value : nil, was.active.known ? was.active.value : nil, "requests: \(was.id)")
            equal(then.desks.known ? then.desks.value : nil, was.desks.known ? was.desks.value : nil, "desks: \(was.id)")
            equal(then.waiting.known ? then.waiting.value : nil, was.waiting.known ? was.waiting.value : nil, "queue: \(was.id)")
            equal(then.served.known ? then.served.value : nil, was.served.known ? was.served.value : nil, "finished: \(was.id)")
            equal(then.throughput.known ? then.throughput.value : nil, was.throughput.known ? was.throughput.value : nil, "speed: \(was.id)")
            equal(then.memoryGB.known ? then.memoryGB.value : nil, was.memoryGB.known ? was.memoryGB.value : nil, "memory: \(was.id)")
            equal(then.modules.map(\.model), was.modules.map(\.model), "models: \(was.id)")
        }
        equal(back.plots.map(\.remote), [false, true], "this machine and a connected one")
        equal(back.plots.map { $0.watts.value ?? -1 }, live.plots.map { $0.watts.value ?? -1 }, "the machines' power")
        equal(back.plots.map { $0.memoryUsedShare.value ?? -1 }, live.plots.map { $0.memoryUsedShare.value ?? -1 }, "and memory")
        expect(!back.facilities[1].active.known && back.facilities[1].active.availability == live.facilities[1].active.availability,
               "a figure the engine never reports is missing for the same reason")
        // The picture is the same: the replay draws what the live room drew.
        let drawn = CampusScene.of(live).buildings, redrawn = CampusScene.of(back).buildings
        equal(redrawn.map(\.id), drawn.map(\.id), "the same buildings")
        equal(redrawn.map(\.art), drawn.map(\.art), "of the same kind")
        equal(redrawn.map(\.desks), drawn.map(\.desks), "with the same desks")
        equal(redrawn.map(\.busy), drawn.map(\.busy), "as many of them lit")
        equal(redrawn.map(\.queue), drawn.map(\.queue), "the same queue at the gate")
        equal(redrawn.map(\.stream), drawn.map(\.stream), "and the same stream of tokens")
        equal(redrawn.map(\.x), drawn.map(\.x), "standing where they stood")

        // An older frame, from before memory was recorded, still loads and says the memory isn't known.
        let old = Data(#"{"at":"2026-11-17T20:00:00Z","plots":[{"id":"here","name":"Forge","online":true,"throttling":false}],"facilities":[{"id":"here|127.0.0.1:8080|llama.cpp","machine":"Forge","engine":"llama.cpp","state":"online","models":["Qwen"],"active":1,"desks":4}]}"#.utf8)
        if let frame = try? StatusReport.decoder.decode(RoomFrame.self, from: old) {
            let state = RoomReplay.state(frame)
            expect(!state.facilities[0].memoryGB.known, "no memory in an older frame")
            equal(state.facilities[0].desks.value ?? 0, 4, "but its desks")
        } else {
            expect(false, "an older frame decodes")
        }

        // MARK: The moment a scrubber points at.
        let start = now.addingTimeInterval(-3_000)
        func qwen(_ active: Int, _ waiting: Int, _ served: Int, tps: Double = 48) -> [StatusReport.Server] {
            [card("llama.cpp", "Qwen", port: 8080, tps: tps, active: active, waiting: waiting, slots: 4, served: served, memory: 21.4)]
        }
        let frames = [RoomFrame(campus(qwen(0, 0, 10, tps: 0), at: start)),
                      RoomFrame(campus(qwen(4, 3, 10), at: start.addingTimeInterval(60))),
                      RoomFrame(campus(qwen(2, 0, 12), at: start.addingTimeInterval(120))),
                      RoomFrame(campus(qwen(2, 0, 12), at: start.addingTimeInterval(400), studio: true, hot: true)),
                      RoomFrame(campus(qwen(1, 0, 13), at: start.addingTimeInterval(500), studio: false))]
        let between = RoomReplay.moment(at: start.addingTimeInterval(90), frames: frames)
        expect(between.recorded, "a moment between two frames is the frame before it")
        equal(between.state.facilities[0].active.value ?? -1, 4, "which stands until the next")
        equal(between.state.facilities[0].waiting.value ?? -1, 3, "with its queue")
        equal(between.frames.count, 2, "and the frames up to it")
        expect(between.feed.contains { $0.kind == "queueFormed" }, "the feed says the queue formed")
        expect(between.feed.contains { $0.kind == "requestStarted" && $0.count == 4 }, "and that four requests started")
        expect(!between.feed.contains { $0.kind == "requestFinished" }, "but nothing that happened later")
        equal(between.state.events.map(\.kind), between.feed.map(\.kind), "the campus carries the last step's events")
        let later = RoomReplay.moment(at: start.addingTimeInterval(130), frames: frames)
        expect(later.feed.contains { $0.kind == "requestFinished" && $0.count == 2 }, "later, two requests have finished")
        expect(later.feed.contains { $0.kind == "queueCleared" }, "and the queue has cleared")
        let gone = RoomReplay.moment(at: start.addingTimeInterval(520), frames: frames)
        expect(gone.state.plots[1].online == false, "a machine that had stopped answering by then")
        equal(gone.state.plots[1].lastSeen ?? .distantPast, start.addingTimeInterval(400), "keeps when the frames last saw it")
        expect(!RoomReplay.moment(at: start.addingTimeInterval(-5), frames: frames).recorded, "before the first frame nothing is recorded")
        let silent = RoomReplay.moment(at: start.addingTimeInterval(500 + RoomReplay.silence + 10), frames: frames)
        expect(!silent.recorded && silent.state.facilities.isEmpty, "nor long after the last, with a server still running")
        expect(RoomReplay.moment(at: start.addingTimeInterval(1_000), frames: frames).recorded, "but within a heartbeat or two it is")
        // Nothing running means nothing is written, so a long quiet is still the room as it was.
        let quiet = [RoomFrame(campus([card("llama.cpp", "Qwen", port: 8080, status: "offline")], at: start, studio: false))]
        expect(RoomReplay.moment(at: start.addingTimeInterval(20_000), frames: quiet).recorded, "an empty room stays recorded")
        expect(RoomReplay.note(silent, now: now).hasPrefix("Nothing was recorded at "), "the scrubber's line says nothing was recorded")
        expect(RoomReplay.words(silent, now: now).hasPrefix("I have no recording of "), "and so does Gizmo")
        expect(RoomReplay.words(between, now: now).hasSuffix("3 requests were waiting in line."), "Gizmo says what the room was like: \(RoomReplay.words(between, now: now))")
        expect(RoomReplay.words(later, now: now).hasSuffix("2 models were at work."), "busy without a queue: \(RoomReplay.words(later, now: now))")
        equal(RoomReplay.label(start, now: now), "Replaying \(RoomReplay.time(start, now: now))", "the label is the moment's time")
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .current
        expect(RoomReplay.time(now.addingTimeInterval(-86_000), now: now, calendar: utc).hasPrefix("yesterday "), "a moment of the day before says so")
        expect(!RoomReplay.time(now.addingTimeInterval(-600), now: now, calendar: utc).hasPrefix("yesterday"), "one of today doesn't")

        // MARK: The scrubber.
        let timeline = RoomReplay.timeline(frames, now: now)
        equal(timeline.to - timeline.from, RoomReplay.span, "the scrubber is the last day")
        equal(timeline.recordedShare, timeline.share(start.timeIntervalSince1970), "the recording starts at its first frame")
        equal(timeline.markers.map(\.tone), ["amber", "red", "grey"], "a queue forming, a machine slowing down, a machine going away")
        equal(timeline.markers[0].text, "\(RoomReplay.time(start.addingTimeInterval(60), now: now)) queue formed on Qwen", "each with its time and what happened")
        equal(timeline.markers[1].text, "\(RoomReplay.time(start.addingTimeInterval(400), now: now)) Studio slowed down to cool off", "the machine by name")
        expect(timeline.markers[2].text.hasSuffix("Studio stopped answering"), "and the one that went away")
        equal(timeline.markers[0].share, timeline.share(start.timeIntervalSince1970 + 60), "placed along the scrubber")
        expect(abs(timeline.moment(timeline.markers[0].share) - (start.timeIntervalSince1970 + 60)) < 0.001, "where its moment is")
        equal(timeline.moment(1), timeline.to, "the end of the scrubber is now")
        equal(RoomReplay.timeline([], now: now).recordedShare, 1, "nothing recorded: nothing to replay")
        // A frame from before the span still stands at its start.
        let early = [RoomFrame(campus(qwen(1, 0, 1), at: now.addingTimeInterval(-90_000)))] + frames
        equal(RoomReplay.timeline(early, now: now).recordedShare, 0, "an older frame covers the start of the scrubber")
        // A queue that keeps forming is one mark, until it has stayed away a quarter of an hour.
        var flapping: [RoomFrame] = []
        for step in 0..<8 {
            flapping.append(RoomFrame(campus(qwen(4, step % 2 == 0 ? 0 : 2, 10), at: start.addingTimeInterval(Double(step) * 60), studio: false)))
        }
        flapping.append(RoomFrame(campus(qwen(4, 0, 10), at: start.addingTimeInterval(1_400), studio: false)))
        flapping.append(RoomFrame(campus(qwen(4, 2, 10), at: start.addingTimeInterval(1_460), studio: false)))
        equal(RoomReplay.timeline(flapping, now: now).markers.count, 2, "the same queue again and again is marked once, then once more later")
        // A server that stopped, on a machine still there, and nothing marked across a stretch without frames.
        let stopping = [RoomFrame(campus(qwen(1, 0, 1), at: start, studio: false)),
                        RoomFrame(campus([card("llama.cpp", "Qwen", port: 8080, status: "offline")], at: start.addingTimeInterval(30), studio: false))]
        equal(RoomReplay.timeline(stopping, now: now).markers.map(\.tone), ["grey"], "a server stopping is a grey mark")
        let restarted = [RoomFrame(campus(qwen(1, 0, 1), at: start, studio: false)),
                         RoomFrame(campus(qwen(4, 5, 1), at: start.addingTimeInterval(RoomReplay.silence + 60), studio: false))]
        expect(RoomReplay.timeline(restarted, now: now).markers.isEmpty, "a difference across a stretch Tokenmeter wasn't running is no mark")
    }
}
