import Foundation

/// The campus's telemetry: a figure is drawn only when an engine reported it, each missing one says why, and
/// the events are the difference between two polls.
extension Tests {
    static func facilities() {
        func card(_ engine: String, model: String = "qwen3", port: Int = 8080, status: String = "online",
                  tps: Double? = nil, active: Int? = nil, waiting: Int? = nil, slots: Int? = nil,
                  served: Int? = nil, memory: Double? = nil) -> StatusReport.Server {
            var card = StatusReport.Server(id: "\(engine):\(port):\(model)", engine: engine, model: model,
                                           host: "127.0.0.1", port: port, status: status)
            card.generationTPS = tps; card.activeRequests = active; card.deferredRequests = waiting
            card.slots = slots; card.requestsServed = served; card.memoryUsedGB = memory
            return card
        }
        let now = Date()
        func facility(_ cards: [StatusReport.Server], findings: [DoctorFinding] = [], previous: FacilityState? = nil,
                      peak: Int = 0, configured: Int? = nil, at time: Date = now) -> FacilityState {
            Facility.facility(cards, machineID: "here", machine: "forge", findings: findings, previous: previous,
                              peakActive: peak, configuredDesks: configured, now: time)!
        }

        // MARK: Everything reported: desks, queue and flow, so the room can be drawn in full.
        let full = facility([card("llama.cpp", tps: 48, active: 2, waiting: 3, slots: 4)])
        equal(full.mode, "full", "an engine that counts requests and slots fills the room")
        equal(full.active.value, 2, "requests being answered")
        equal(full.desks.value, 4, "desks are the engine's slot limit")
        equal(full.desks.source, "llama.cpp /props", "the desks name their source")
        equal(full.waiting.value, 3, "requests waiting")
        equal(full.throughput.availability, .reported, "the speed was reported")
        equal(full.active.grade, .measured, "a reported figure is measured")
        expect(full.isWorking, "it is working")

        // MARK: An engine that reports nothing about requests: the facility shows what it holds, not what it does.
        let ollama = facility([card("Ollama", status: "online", memory: 7.5)])
        equal(ollama.mode, "loaded", "Ollama can only show what is loaded")
        equal(ollama.active.availability, .notSupported, "Ollama never counts requests")
        expect(!ollama.active.known, "so no desk is filled")
        equal(ollama.desks.availability, .notSupported, "and it reports no slot limit")
        equal(ollama.memoryGB.value, 7.5, "the model's memory is reported")
        expect(EngineCapabilities.of(.ollama).active.note.contains("Engine Proxy"), "the note points at the Engine Proxy")

        // MARK: A figure the engine could report once something is switched on.
        let quiet = facility([card("llama.cpp", active: 1, slots: 4)])
        if case .notEnabled(let hint) = quiet.waiting.availability {
            expect(hint.contains("--metrics"), "the hint says what to switch on")
        } else {
            expect(false, "llama.cpp without --metrics reports no queue yet")
        }
        equal(quiet.throughput.availability, .notEnabled(hint: "Start llama-server with --metrics and it reports this."), "nor the speed")
        equal(quiet.mode, "full", "it still has desks and a request count")

        // MARK: A figure that stops being reported stays as the last known one for a while, then goes.
        let was = facility([card("vLLM", tps: 30, active: 2)])
        let soon = facility([card("vLLM", tps: 30)], previous: was, at: now.addingTimeInterval(4))
        if case .stale(let since) = soon.active.availability {
            equal(since, was.active.asOf, "the last answer keeps its time")
        } else {
            expect(false, "a figure missing for one poll is the last known one")
        }
        equal(soon.active.value, 2, "with its last value")
        let later = facility([card("vLLM", tps: 30)], previous: was, at: now.addingTimeInterval(Facility.staleAfter + 1))
        equal(later.active.availability, .unavailable, "after a while it is simply unavailable")
        expect(later.active.value == nil, "and nothing is drawn for it")

        // MARK: Desks never disappear: the engine's limit, else what the user configured, else what was seen.
        let seen = facility([card("vLLM", active: 1)], peak: 3)
        equal(seen.desks.value, 3, "the most requests seen at once stand in for the limit")
        equal(seen.desks.source, "the most requests seen at once", "and say so")
        equal(seen.desks.grade, .inferred, "which is an inference, not a measurement")
        equal(facility([card("vLLM", active: 1)], peak: 3, configured: 6).desks.value, 6, "what the user configured wins over what was seen")
        equal(facility([card("llama.cpp", active: 1, slots: 2)], peak: 5, configured: 6).desks.value, 2, "the engine's own limit wins over both")
        equal(facility([card("vLLM", active: 5)], peak: 3).desks.value, 5, "desks are never fewer than the requests being answered")

        // MARK: A facility that stopped answering stays on the campus, dark, with its desks.
        let dark = facility([card("vLLM", status: "offline")], previous: was, peak: 3)
        equal(dark.mode, "dark", "an engine that isn't answering is dark")
        equal(dark.desks.value, 3, "its desks are still there")
        equal(dark.active.availability, .notApplicable, "nothing is claimed about its requests")
        equal(dark.lastSeen, was.lastSeen, "it remembers when it was last seen")
        equal(facility([card("llama.cpp", status: "loading")]).mode, "loading", "a loading engine says so")

        // MARK: One engine holding several models: a facility for each model, which the room draws as a building
        // each, sharing the server's group so they stand together.
        let several: StatusReport = {
            var report = StatusReport(host: "forge", time: now)
            report.servers = [card("oMLX", model: "qwen3", port: 8000, tps: 20, active: 1),
                              card("oMLX", model: "gemma", port: 8000, active: 0),
                              card("llama.cpp", model: "phi", port: 8080, active: 0, slots: 2)]
            return report
        }()
        let omlx = Facility.facilities(several, machineID: "here", now: now)
        equal(omlx.count, 3, "a facility per loaded model")
        equal(omlx.map { $0.modules.map(\.model) }, [["qwen3"], ["gemma"], ["phi"]], "each with its own model")
        equal(omlx[0].id, Facility.id(machine: "here", host: "127.0.0.1", port: 8000, engine: "oMLX"),
              "the server's first model keeps the server's id, so what was recorded about it still fits")
        expect(omlx[1].id != omlx[0].id && omlx[1].id.hasSuffix("|gemma"), "the next is named for its model")
        equal(omlx[1].group, omlx[0].group, "both belong to the one server")
        expect(omlx[2].group != omlx[0].group, "and another server is another group")
        equal(omlx[0].active.value, 1, "each model's requests are its own")
        equal(omlx[1].active.value, 0, "so a quiet model beside a busy one is quiet")
        equal(omlx[0].modules[0].state, "serving", "the model being asked is serving")
        equal(omlx[1].modules[0].state, "loaded", "the other is only loaded")
        equal(omlx[0].desks.availability, .notSupported, "oMLX has no slot limit to report")
        // The same report as one facility per server, for anything that wants the server whole.
        let whole = Facility.facilities(several, machineID: "here", perModel: false, now: now)
        equal(whole.count, 2, "one facility per engine and address")
        equal(whole[0].modules.map(\.model), ["qwen3", "gemma"], "a module per loaded model")
        equal(whole[0].active.value, 1, "the facility's requests are its models' together")

        // MARK: The Doctor's finding stands at the facility it is about.
        let slow = DoctorFinding(id: "queue:a", kind: "queue", severity: 2, title: "Requests are waiting in line",
                                 evidence: "3 waiting.", advice: "Give it more slots.", subject: "qwen3")
        equal(facility([card("llama.cpp", active: 2, waiting: 3, slots: 2)], findings: [slow]).trouble,
              "Requests are waiting in line", "the finding is the facility's trouble")
        equal(facility([card("llama.cpp", model: "gemma", active: 1, slots: 2)], findings: [slow]).trouble, "",
              "and nobody else's")

        // MARK: The plot is the machine itself.
        var report = StatusReport(host: "forge", time: now)
        report.system.memoryTotalGB = 64
        report.system.memoryAvailableGB = 16
        report.system.gpuPercent = 72
        report.doctor = [DoctorFinding(id: "thermal", kind: "thermal", severity: 3, title: "Slowing down to cool off",
                                       evidence: "Hot.", advice: "Let it cool.", subject: nil)]
        let plot = Facility.plot(report, id: "here", remote: false, now: now)
        equal(plot.gpuPercent.value, 72, "the GPU load")
        equal(plot.memoryUsedShare.value, 0.75, "the share of memory in use")
        equal(plot.watts.availability, .notSupported, "a machine without power sensors says so")
        equal(plot.trouble, "Slowing down to cool off", "trouble with the machine as a whole is the plot's")
        let away = Facility.plot(report, id: "studio.local", remote: true, online: false, now: now)
        expect(away.remote && !away.online, "a connected machine that stopped answering stays on the campus")
        equal(away.gpuPercent.availability, .notApplicable, "nothing is claimed about a machine that isn't answering")

        // MARK: Every engine has a row in the table, so a new one can't quietly report nothing.
        for kind in EngineKind.allCases {
            let table = EngineCapabilities.of(kind)
            let figures = [table.active, table.desks, table.waiting, table.throughput, table.served,
                           table.memory, table.context, table.cache]
            expect(figures.contains { $0.source != "" }, "\(kind.displayName) says where at least one figure comes from")
            expect(figures.allSatisfy { $0.note != "" || $0.source != "" },
                   "\(kind.displayName) says something about every figure")
        }
        let sglang = facility([card("SGLang", port: 30000, tps: 90, active: 3, waiting: 1)])
        equal(sglang.mode, "flow", "SGLang reports its requests but no slot limit")
        equal(sglang.desks.availability, .notSupported, "so it has no desks of its own")
        if case .notEnabled(let hint) = facility([card("TensorRT-LLM", port: 8355)]).active.availability {
            expect(hint.contains("return_perf_metrics"), "TensorRT-LLM needs its performance metrics switched on")
        } else {
            expect(false, "TensorRT-LLM without performance metrics reports no requests")
        }

        // MARK: Availability survives the trip to the KDE app.
        let states: [Availability] = [.reported, .notSupported, .notEnabled(hint: "switch it on"), .unavailable,
                                      .stale(since: Date(timeIntervalSince1970: 1_700_000_000)), .notApplicable]
        for state in states {
            guard let data = try? StatusReport.encode(state),
                  let back = try? StatusReport.decoder.decode(Availability.self, from: data) else {
                expect(false, "availability \(state.state) encodes")
                continue
            }
            equal(back, state, "availability \(state.state) survives JSON")
        }

        events()
        recorder()
    }

    /// What the campus raises between two polls.
    private static func events() {
        func campus(_ facilities: [FacilityState], plots: [PlotState] = [], at: Date) -> CampusState {
            var state = CampusState(at: at)
            state.facilities = facilities
            state.plots = plots.isEmpty ? [PlotState(id: "here", name: "forge", remote: false, online: true, chip: nil,
                                                     gpuPercent: .missing(.notSupported, at: at),
                                                     memoryUsedShare: .missing(.notSupported, at: at),
                                                     watts: .missing(.notSupported, at: at),
                                                     hottestCelsius: .missing(.notSupported, at: at))] : plots
            return state
        }
        func card(_ status: String = "online", tps: Double? = nil, active: Int? = nil, waiting: Int? = nil,
                  slots: Int? = 4, served: Int? = nil, model: String = "qwen3") -> StatusReport.Server {
            var card = StatusReport.Server(id: "llama.cpp:8080:\(model)", engine: "llama.cpp", model: model,
                                           host: "127.0.0.1", port: 8080, status: status)
            card.generationTPS = tps; card.activeRequests = active; card.deferredRequests = waiting
            card.slots = slots; card.requestsServed = served
            return card
        }
        let first = Date()
        let second = first.addingTimeInterval(2)
        func facility(_ cards: [StatusReport.Server], previous: FacilityState? = nil, at: Date) -> FacilityState {
            Facility.facility(cards, machineID: "here", machine: "forge", findings: [], previous: previous, now: at)!
        }

        let idle = facility([card(active: 0, waiting: 0)], at: first)
        equal(RoomEvents.between(nil, campus([idle], at: first)).count, 0, "the first poll raises nothing")

        // Two requests started.
        let busy = facility([card(tps: 40, active: 2, waiting: 0)], previous: idle, at: second)
        let started = RoomEvents.between(campus([idle], at: first), campus([busy], at: second))
        equal(started.count, 1, "one event for the requests that started")
        equal(started[0].kind, "requestStarted", "a request started")
        equal(started[0].count, 2, "two of them")
        equal(RoomEvents.line(started[0]), "2 requests started · qwen3 · forge", "the feed's line")

        // One finished while another started: the finished count comes from the engine's own counter.
        let one = facility([card(tps: 40, active: 2, waiting: 0, served: 10)], at: second)
        let next = facility([card(tps: 40, active: 2, waiting: 0, served: 12)], previous: one,
                            at: second.addingTimeInterval(2))
        let kinds = RoomEvents.between(campus([one], at: second), campus([next], at: second.addingTimeInterval(2)))
        equal(kinds.filter { $0.kind == "requestFinished" }.first?.count, 2, "two parcels left")
        equal(kinds.filter { $0.kind == "requestStarted" }.first?.count, 2, "and two more arrived to keep the desks full")

        // A queue forming and clearing.
        let queued = facility([card(tps: 40, active: 4, waiting: 3)], previous: busy, at: second)
        let formed = RoomEvents.between(campus([busy], at: first), campus([queued], at: second))
        equal(formed.filter { $0.kind == "queueFormed" }.first?.severity, 1, "a queue is worth knowing about")
        let cleared = RoomEvents.between(campus([queued], at: first), campus([busy], at: second))
        expect(cleared.contains { $0.kind == "queueCleared" }, "and the queue clearing is an event too")

        // Going dark, and coming back.
        let gone = facility([card("offline")], previous: busy, at: second)
        let offline = RoomEvents.between(campus([busy], at: first), campus([gone], at: second))
        equal(offline.first?.kind, "wentOffline", "an engine that stops answering says so once")
        expect(RoomEvents.between(campus([gone], at: first), campus([busy], at: second)).contains { $0.kind == "cameOnline" },
               "and again when it comes back")
        equal(RoomEvents.between(campus([busy], at: first), campus([facility([card("failed")], previous: busy, at: second)], at: second)).first?.kind,
              "failed", "a failed engine is its own event")

        // A model loaded beside the first.
        let two = facility([card(active: 1), card(active: 0, model: "gemma")], previous: busy, at: second)
        let loaded = RoomEvents.between(campus([busy], at: first), campus([two], at: second))
        expect(loaded.contains { $0.kind == "modelLoaded" && $0.subject == "gemma" }, "a model that loaded is an event")
        expect(RoomEvents.between(campus([two], at: first), campus([busy], at: second)).contains {
            $0.kind == "modelUnloaded" && $0.subject == "gemma"
        }, "and so is one that was unloaded")

        // An engine that counts nothing raises nothing, however the tokens flow.
        func plain(_ tps: Double?, at: Date, previous: FacilityState? = nil) -> FacilityState {
            var card = StatusReport.Server(id: "ollama:11434", engine: "Ollama", model: "qwen3", host: "127.0.0.1",
                                           port: 11434, status: "online")
            card.generationTPS = tps
            return Facility.facility([card], machineID: "here", machine: "forge", findings: [], previous: previous, now: at)!
        }
        let quiet = plain(nil, at: first)
        equal(RoomEvents.between(campus([quiet], at: first), campus([plain(nil, at: second, previous: quiet)], at: second)).count, 0,
              "no counts, no made-up requests")

        // The machine itself getting hot.
        var hotPlot = PlotState(id: "here", name: "forge", remote: false, online: true, chip: nil,
                                gpuPercent: .missing(.notSupported, at: second), memoryUsedShare: .missing(.notSupported, at: second),
                                watts: .missing(.notSupported, at: second), hottestCelsius: .missing(.notSupported, at: second))
        hotPlot.throttling = true
        let hot = RoomEvents.between(campus([idle], at: first), campus([idle], plots: [hotPlot], at: second))
        equal(hot.first?.kind, "throttling", "a machine slowing down to cool off is an event")
        equal(hot.first?.severity, 2, "and it matters")
    }

    /// The recorder: a frame when something changed, and nothing when only the speed wobbled.
    private static func recorder() {
        let now = Date()
        func frame(active: Int?, tps: Double?, slots: Int? = 4, status: String = "online", at: Date = now) -> RoomFrame {
            var card = StatusReport.Server(id: "llama.cpp:8080", engine: "llama.cpp", model: "qwen3",
                                           host: "127.0.0.1", port: 8080, status: status)
            card.activeRequests = active; card.generationTPS = tps; card.slots = slots
            var state = CampusState(at: at)
            state.facilities = [Facility.facility([card], machineID: "here", machine: "forge", findings: [], now: at)!]
            return RoomFrame(state)
        }
        let busy = frame(active: 2, tps: 40)
        equal(busy.facilities.count, 1, "a frame holds the facilities")
        equal(busy.facilities[0].active, 2, "with what the engine reported")
        equal(busy.facilities[0].desks, 4, "and its desks")
        expect(busy.anythingOnline, "something is running")

        expect(!frame(active: 2, tps: 41).differs(from: busy), "a token or two a second isn't a change")
        expect(frame(active: 2, tps: 70).differs(from: busy), "a real change in speed is")
        expect(frame(active: 3, tps: 40).differs(from: busy), "a request starting is")
        expect(frame(active: 2, tps: 40, status: "offline").differs(from: busy), "going dark is")
        expect(frame(active: nil, tps: 40).differs(from: busy), "losing the request count is")

        // A figure the engine didn't report is left out of the frame, so a replay shows the same gaps.
        let unknown = frame(active: nil, tps: nil, slots: nil)
        expect(unknown.facilities[0].active == nil && unknown.facilities[0].tps == nil, "nothing is invented for the replay")

        guard let data = try? StatusReport.encode(busy),
              let back = try? StatusReport.decoder.decode(RoomFrame.self, from: data) else {
            return expect(false, "a frame can be written and read back")
        }
        equal(back.facilities[0].active, 2, "a frame survives the trip to disk")
    }
}
