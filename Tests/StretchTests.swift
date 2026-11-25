import Foundation

/// A stretch picked on the replay scrubber: lanes by agent or client, each request graded by how it was timed,
/// rows of totals spread across their reading, chats told apart from a batch, busy counts against the room's,
/// and the tasks that ran in it with their breakdowns.
extension Tests {
    static func stretch() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

        // A chat: oh-my-pi asks, calls a tool, asks again, answers. Timed by its reporter.
        func reply(_ start: Double, _ seconds: Double, stop: String) -> SavedReply {
            SavedReply(time: at(start + seconds).timeIntervalSince1970, agent: "oh-my-pi", session: "s1", project: "/p",
                       server: "localhost:8000", model: "qwen3", prompt: 12_000, cached: 10_000, output: 200,
                       durationMs: seconds * 1000, ttftMs: 2000, stop: stop, error: nil)
        }
        let replies = [reply(100, 10, stop: "toolUse"), reply(125, 10, stop: "toolUse"), reply(150, 12, stop: "stop")]

        // A batch: four at a time on llama.cpp, back to back, each measured by the engine.
        var rows: [LoggedRequest] = []
        for wave in 0..<3 {
            for _ in 0..<4 {
                var row = LoggedRequest(server: "localhost:8080", engine: "llama.cpp", model: "gemma", requests: 1, prompt: 2000, cached: 0,
                                        output: 800, at: at(60 + Double(wave) * 40 + 40))
                row.perRequest = true
                row.totalMs = 40_000
                row.firstTokenMs = 900
                row.finish = "stop"
                rows.append(row)
            }
        }
        // oMLX totals: a reading at 200 s, then three requests reported together at 230 s, nothing timed.
        rows.append(LoggedRequest(server: "localhost:8090", engine: "oMLX", model: "mlx", requests: 1, prompt: 100, cached: 0, output: 10, at: at(200)))
        rows.append(LoggedRequest(server: "localhost:8090", engine: "oMLX", model: "mlx", requests: 3, prompt: 3001, cached: 0, output: 300, at: at(230)))

        let groups = XRay.groups(replies: replies, rows: rows, since: at(0))
        let sessions = groups.map { (group: $0, story: XRay.story($0)) }

        // The room counted four running on llama.cpp, then one more waiting at the busiest.
        func frame(_ seconds: Double, active: Int?, waiting: Int? = nil) -> RoomFrame {
            var frame = RoomFrame(CampusState(at: at(seconds)))
            frame.facilities = [RoomFrame.Facility(id: "here|127.0.0.1:8080|llama.cpp", machine: "Forge", engine: "llama.cpp",
                                                   state: "online", models: ["gemma"], active: active, waiting: waiting)]
            return frame
        }
        let frames = [frame(0, active: 0), frame(60, active: 4), frame(100, active: 4, waiting: 1), frame(180, active: 0)]

        let window = Stretch.window(from: at(50), to: at(300), sessions: sessions, rows: rows, frames: frames)
        equal(window.count, 3 + 12 + 1 + 3, "three turns, twelve batch requests, oMLX's single reading and three from one row of totals")
        let chat = window.lanes.first { $0.name == "oh-my-pi" }
        equal(chat?.kind, "interactive", "the agent's turns with tool pauses are a chat")
        equal(chat?.grades.timed, 3, "timed by its reporter")
        equal(chat?.requests.first?.gapAfter, 15, "the pause after the first reply, before the next turn")
        equal(chat?.firstTokenMiddle, 2, "first token from the reporter")
        expect(chat?.breakdown != nil, "the chat's task has a breakdown")
        expect(chat?.sentence.contains("1 task took") == true, "lane sentence says how many tasks: \(chat?.sentence ?? "")")

        let batch = window.lanes.first { $0.servers == ["localhost:8080"] }
        equal(batch?.kind, "batch", "four at once with no pause is a batch")
        equal(batch?.peak, 4, "four at once")
        equal(batch?.grades.measured, 12, "measured by the engine")
        equal(batch?.firstTokenMiddle, 0.9, "the engine's first token")

        let omlx = window.lanes.first { $0.servers == ["localhost:8090"] }
        equal(omlx?.grades.inferred, 4, "one row of one and a row of three, untimed: four inferred requests")
        equal(omlx?.requests.map(\.prompt), [100, 1001, 1000, 1000], "sizes shared out, the remainder first")
        equal(omlx?.requests.map { ($0.offset * 10).rounded() / 10 }, [145, 155, 165, 175], "spread across each reading: 190 to 200 s (no reading before, 10 s), then 200 to 230 s")
        expect(window.notes.contains { $0.contains("no timing of their own") }, "the untimed lane is named")

        equal(window.busy.recordedPeak, 5, "the room counted four running and one waiting")
        equal(window.busy.rebuiltPeak, 5, "the second batch wave and the chat's first turn overlap")
        equal(window.busy.agrees, true, "within a quarter")
        expect(!window.slowest.isEmpty, "the slowest tasks are listed")
        expect(window.slowest.allSatisfy { $0.lane != "llama.cpp" }, "a batch's requests aren't listed as tasks to open")
        equal(batch?.breakdown?.seconds, 120, "the batch's overlapping requests count each second once: 60 s to 180 s")
        expect(batch?.sentence.contains("12 tasks kept it busy for 2 min 0 s") == true, "batch sentence: \(batch?.sentence ?? "")")
        expect(window.slowest.first?.link.session.hasPrefix("agent|") == true || window.slowest.first?.link.session.hasPrefix("quiet|") == true
               || window.slowest.first?.link.session.hasPrefix("engine|") == true, "a task links to its session by source and key")
        expect(window.sentence.contains("19 requests in 3 lanes"), "window sentence: \(window.sentence)")
        equal(window.summary.lanes.allSatisfy { $0.requests.isEmpty }, true, "pages get no request lists")
        // `TOKENMETER_STRETCH_SAMPLE=<file>` writes this stretch as GET /room/stretch answers it: the KDE sample answer.
        if let path = ProcessInfo.processInfo.environment["TOKENMETER_STRETCH_SAMPLE"], let data = try? StatusReport.encode(window.summary) {
            try? data.write(to: URL(fileURLWithPath: path))
        }

        // Outside the stretch nothing counts.
        let early = Stretch.window(from: at(0), to: at(50), sessions: sessions, rows: rows, frames: frames)
        equal(early.count, 0, "nothing ran before 50 s")
        expect(early.notes.contains { $0.contains("No request") }, "says so")

        // The classifier on its own.
        equal(Stretch.classify(source: "engine", count: 30, peak: 1, middleGap: 0.2, toolTurns: false).0, "batch", "back to back")
        equal(Stretch.classify(source: "agent", count: 30, peak: 1, middleGap: 0.2, toolTurns: true).0, "interactive", "an agent's turns")
        equal(Stretch.share(10, 0, 3), 4, "first share takes the remainder")
        equal(Stretch.linkSession("agent|oh-my-pi|s1|1800000100"), "agent|oh-my-pi|s1", "link session drops the start")
        equal(Stretch.overlap([Stretch.Request(offset: 0, seconds: 10, firstToken: nil, prompt: 0, cached: 0, output: 0, server: "", model: "",
                                               session: "", grade: "timed", gapAfter: nil),
                               Stretch.Request(offset: 10, seconds: 10, firstToken: nil, prompt: 0, cached: 0, output: 0, server: "", model: "",
                                               session: "", grade: "timed", gapAfter: nil)]).peak, 1, "back to back isn't overlapping")
    }
}
