import Foundation

/// The drawer and the activity feed: what a building's own page says about it, and what the lines under the
/// campus say happened. A figure the engine never reports has a row with the reason, never a blank.
extension Tests {
    static func roomDrawer() {
        let now = Date()
        func card(_ engine: String, model: String = "qwen3", port: Int = 8080, status: String = "online",
                  tps: Double? = nil, active: Int? = nil, waiting: Int? = nil, slots: Int? = nil,
                  served: Int? = nil, memory: Double? = nil) -> StatusReport.Server {
            var card = StatusReport.Server(id: "\(engine):\(port):\(model)", engine: engine, model: model,
                                           host: "127.0.0.1", port: port, status: status)
            card.generationTPS = tps; card.activeRequests = active; card.deferredRequests = waiting
            card.slots = slots; card.requestsServed = served; card.memoryUsedGB = memory
            return card
        }
        func facility(_ cards: [StatusReport.Server], findings: [DoctorFinding] = []) -> FacilityState {
            Facility.facility(cards, machineID: "here", machine: "forge", findings: findings, now: now)!
        }
        func plot(_ cards: [StatusReport.Server], throttling: Bool = false) -> PlotState {
            var report = StatusReport(host: "forge", time: now)
            report.servers = cards
            report.system.memoryTotalGB = 64
            report.system.memoryAvailableGB = 32
            report.system.gpuPercent = 40
            report.system.powerWatts = 85
            var state = Facility.plot(report, id: "here", remote: false, now: now)
            state.throttling = throttling
            return state
        }
        func section(_ drawer: RoomDrawer, _ id: String) -> DrawerSection {
            drawer.sections.first { $0.id == id } ?? DrawerSection(id: "missing", title: "missing")
        }
        func row(_ section: DrawerSection, _ name: String) -> DrawerRow? {
            section.rows.first { $0.name == name }
        }

        // MARK: An engine that reports everything: the drawer's eight sections, filled from the poll.
        let cards = [card("llama.cpp", tps: 48, active: 2, waiting: 3, slots: 4)]
        let busy = RoomDrawers.facility(facility(cards), on: plot(cards), now: now)
        equal(busy.sections.map(\.id),
              ["overview", "activity", "models", "performance", "resources", "requests", "telemetry", "trends"],
              "the drawer has its eight sections, in order")
        equal(busy.title, "qwen3", "it is named after the model it runs")
        equal(busy.subtitle, "llama.cpp · 127.0.0.1:8080 · forge", "with the engine, the address and the machine")
        equal(busy.state, "2 of 4 desks busy · 3 waiting · 48 tok/s", "and the same line as the building's caption")
        equal(busy.tone, "violet", "a building answering a request is violet")
        equal(row(section(busy, "activity"), "Answering")?.text, "2", "the figures are the engine's own")
        equal(row(section(busy, "activity"), "Serves at once")?.text, "4", "including the desks")
        expect(row(section(busy, "activity"), "Serves at once")?.detail.contains("/props") == true,
               "each one saying where it came from")
        equal(row(section(busy, "overview"), "The room can show")?.text, "desks, the queue and the tokens leaving",
              "the overview says how much of the building can be drawn")
        equal(section(busy, "models").rows.count, 1, "one row per model loaded")
        expect(section(busy, "models").rows[0].text.contains("answering"), "and it says what the model is doing")
        equal(row(section(busy, "resources"), "Graphics card")?.text, "40%", "the machine's figures are here too")

        // MARK: A figure nothing reports keeps its row, with the reason and what to switch on.
        let waiting = row(section(busy, "activity"), "Reading the prompt")
        equal(waiting?.text, "—", "a figure the engine doesn't report is a dash")
        expect(waiting?.known == false, "marked as missing")
        expect(waiting?.detail.contains("--metrics") == true, "with what to switch on beside it")

        // MARK: The telemetry section is the whole list for the engine, whatever it reported this time.
        let telemetry = section(busy, "telemetry")
        equal(telemetry.rows.count, 9, "every figure the room could want is listed")
        equal(row(telemetry, "Requests being answered")?.pill, "Reported", "a reported one says so")
        equal(row(telemetry, "Requests waiting")?.pill, "Reported", "and so does the queue it did report")
        equal(row(telemetry, "Requests finished")?.pill, "Not supported", "and one llama.cpp never counts")
        // The same engine without --metrics: the figure it could report says what to switch on.
        let flagless = RoomDrawers.facility(facility([card("llama.cpp", active: 1, slots: 4)]), on: nil, now: now)
        equal(row(section(flagless, "telemetry"), "Requests waiting")?.pill, "Not switched on", "one behind a flag says so")
        expect(row(section(flagless, "telemetry"), "Requests waiting")?.detail.contains("--metrics") == true,
               "naming the flag")
        expect(row(telemetry, "Requests finished")?.detail.contains("no request counter") == true,
               "with the reason, not a blank")
        expect(telemetry.note.contains("llama.cpp"), "and the section names the engine it is about")

        // MARK: An engine that reports only what it holds says so, rather than showing an empty room.
        let ollama = RoomDrawers.facility(facility([card("Ollama", port: 11434, memory: 7.5)]), on: nil, now: now)
        equal(ollama.state, "loaded · activity not reported", "the state says what little is known")
        expect(section(ollama, "activity").note.contains("no desks"), "and the activity section says why")
        equal(row(section(ollama, "activity"), "Answering")?.text, "—", "with no request count")
        equal(row(section(ollama, "telemetry"), "Requests being answered")?.pill, "Not supported", "because it never says")
        expect(row(section(ollama, "telemetry"), "Requests being answered")?.detail.contains("Engine Proxy") == true,
               "and the way to get it anyway is named")

        // MARK: A building that isn't running: nothing is claimed about it.
        let dark = RoomDrawers.facility(facility([card("llama.cpp", status: "offline")]), on: nil, now: now)
        equal(dark.state, "Not running", "a stopped engine says so")
        equal(dark.tone, "grey", "and is grey")
        expect(section(dark, "models").empty.contains("isn't running"), "its models section says why it is empty")

        // MARK: What the Doctor found is at the top of the drawer, with the advice behind the title.
        let finding = DoctorFinding(id: "queue:a", kind: "queue", severity: 2, title: "Requests are waiting in line",
                                    evidence: "3 waiting.", advice: "Give it more slots. The model isn't slow.",
                                    subject: "qwen3", lab: "slots")
        let trouble = RoomDrawers.facility(facility(cards, findings: [finding]), on: nil, findings: [finding], now: now)
        equal(trouble.trouble, "Requests are waiting in line", "the finding is on the drawer")
        equal(trouble.advice, "Give it more slots. The model isn't slow.", "with the whole advice")
        equal(trouble.lab, "slots", "and the Lab setting it can be tested against")
        equal(trouble.tone, "amber", "and the drawer turns amber")

        // MARK: The requests Tokenmeter timed, not the live poll: the performance and recent sections.
        var logged: [LoggedRequest] = []
        for index in 0..<3 {
            var request = LoggedRequest(server: "localhost:8080", engine: "llama.cpp", model: "qwen3", requests: 1,
                                        prompt: 1_200, cached: 200, output: 400, at: now.addingTimeInterval(-60 * Double(index + 1)))
            request.tokensPerSecond = 40 + Double(index) * 5
            request.firstTokenMs = 300
            request.queueMs = 120
            logged.append(request)
        }
        let timed = RoomDrawers.facility(facility(cards), on: nil, requests: logged, now: now)
        let performance = section(timed, "performance")
        equal(row(performance, "Requests")?.text, "3", "the requests of the last hour are counted")
        equal(row(performance, "Tokens written")?.text, "1.2k", "with the tokens they wrote")
        equal(row(performance, "Typical speed")?.text, "45 tok/s", "the middle speed, not the fastest")
        equal(row(performance, "First token")?.text, "0.30 s", "and the usual wait for the first token")
        equal(section(timed, "requests").rows.count, 3, "the recent requests are listed")
        expect(section(timed, "requests").rows[0].text.contains("tok/s"), "each with its own speed")
        expect(section(timed, "performance").rows.count > 1, "and the live counter stays underneath")
        expect(section(busy, "performance").empty.contains("proxy"), "with no requests, it says how they get timed")

        // MARK: The recorder's frames: the figures nothing else in Tokenmeter keeps.
        var earlier = CampusState(at: now.addingTimeInterval(-600))
        earlier.plots = [plot(cards)]
        earlier.facilities = [facility([card("llama.cpp", tps: 60, active: 4, waiting: 5, slots: 4)])]
        var later = CampusState(at: now.addingTimeInterval(-300))
        later.plots = [plot(cards)]
        later.facilities = [facility(cards)]
        let frames = [RoomFrame(earlier), RoomFrame(later)]
        let history = section(RoomDrawers.facility(facility(cards), on: nil, frames: frames, now: now), "trends")
        expect(row(history, "Busiest")?.text.contains("4 at once") == true, "the busiest moment is kept")
        equal(row(history, "Longest queue")?.text, "5 waiting", "and the longest queue")
        equal(row(history, "Fastest")?.text, "60 tok/s", "and the fastest it wrote")
        equal(row(history, "Answering")?.text, "2 of the 2 moments recorded", "and how much of the time it was up")

        // MARK: A machine's drawer: its engines, what it is doing and what the hour looked like.
        let machine = RoomDrawers.machine(plot(cards, throttling: true), facilities: [facility(cards)], frames: frames, now: now)
        equal(machine.kind, "machine", "a plot's drawer is about the machine")
        equal(machine.title, "This machine · forge", "named as such")
        equal(machine.state, "1 engine here", "with what stands on it")
        equal(machine.tone, "red", "a machine cooling itself off is red")
        expect(machine.badges.contains("Cooling off"), "and says so above the title")
        equal(section(machine, "engines").rows.count, 1, "its engines are listed")
        equal(section(machine, "engines").rows[0].opens, facility(cards).id, "and each one opens its own drawer")
        equal(row(section(machine, "resources"), "Power")?.text, "85 W", "the machine's figures are here")
        equal(row(section(machine, "resources"), "Cooling off")?.text, "yes", "including whether it is throttling")
        expect(section(machine, "trends").rows.count > 0, "and the hour is summed up from the recorded frames")

        // MARK: Every drawer at once: one per building, one per machine.
        var campus = CampusState(at: now)
        campus.plots = [plot(cards)]
        campus.facilities = [facility(cards), facility([card("Ollama", port: 11434, memory: 7.5)])]
        let all = RoomDrawers.all(campus, now: now)
        equal(all.count, 3, "two buildings and a plot")
        equal(all.filter { $0.kind == "machine" }.count, 1, "the machine among them")
        expect(all.allSatisfy { !$0.sections.isEmpty }, "and none of them empty")

        // MARK: A server holding two models: a drawer each, each naming the other and counting only its own requests.
        var report = StatusReport(host: "forge", time: now)
        report.servers = [card("oMLX", model: "gemma", port: 8000, tps: 20, active: 1),
                          card("oMLX", model: "bge-m3", port: 8000, active: 0)]
        var shared = CampusState(at: now)
        shared.plots = [plot(report.servers)]
        shared.facilities = Facility.facilities(report, machineID: "here", now: now)
        var asked: [LoggedRequest] = []
        for (index, model) in ["gemma", "gemma", "bge-m3"].enumerated() {
            asked.append(LoggedRequest(server: "localhost:8000", engine: "oMLX", model: model, requests: 1, prompt: 900,
                                       cached: 0, output: 300, at: now.addingTimeInterval(-30 * Double(index + 1))))
        }
        let pair = RoomDrawers.all(shared, requests: asked, now: now).filter { $0.kind == "facility" }
        equal(pair.map(\.title), ["gemma", "bge-m3"], "a drawer for each model")
        equal(section(pair[0], "server").rows.map(\.name), ["bge-m3"], "each names the other model on its server")
        equal(section(pair[0], "server").rows.first?.opens, pair[1].id, "and a click on it opens that building")
        equal(section(pair[1], "server").rows.first?.opens, pair[0].id, "both ways")
        equal(section(pair[0], "requests").rows.count, 2, "a building's recent requests are its own model's")
        equal(section(pair[1], "requests").rows.count, 1, "not its neighbour's")
        expect(!all.contains { $0.sections.contains { $0.id == "server" } }, "a server with one model has no such section")

        feed()
    }

    /// The activity feed: the events of the campus as the page shows them.
    private static func feed() {
        let now = Date()
        func event(_ kind: String, _ text: String, severity: Int = 0, facility: String = "here|127.0.0.1:8080|llama.cpp",
                   at: Date = Date()) -> RoomEvent {
            RoomEvent(kind: kind, at: at, facility: facility, machineID: "here", machine: "forge",
                      subject: "qwen3", count: 1, text: text, severity: severity)
        }
        let events = [event("requestStarted", "2 requests started", at: now.addingTimeInterval(-20)),
                      event("queueFormed", "3 requests are waiting for a desk", severity: 1, at: now.addingTimeInterval(-10)),
                      event("wentOffline", "llama.cpp stopped answering", severity: 1, facility: "", at: now)]
        let lines = RoomEvents.entries(events)
        equal(lines.count, 3, "a line per event")
        equal(lines[0].text, "llama.cpp stopped answering · qwen3 · forge", "the newest first, with what it happened to")
        equal(lines[0].tone, "grey", "a server going quiet is grey")
        equal(lines[1].tone, "amber", "a queue forming wants attention")
        equal(lines[2].tone, "violet", "a request being answered is violet")
        equal(lines[2].facility, "here|127.0.0.1:8080|llama.cpp", "a line knows the building it opens")
        equal(lines[0].facility, "", "and a machine-wide line names no building")
        equal(lines[0].time.count, 8, "the time is shown to the second")
        equal(RoomEvents.tone(event("trouble", "Hot", severity: 3)), "red", "something serious is red")
        equal(RoomEvents.entries(events, limit: 2).count, 2, "the feed can be cut to the newest few")
    }
}
