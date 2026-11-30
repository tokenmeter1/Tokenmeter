import Foundation

/// How often the monitor refreshes: quickly while someone looks or a server is up, slowly otherwise.
extension Tests {
    @MainActor static func pace() {
        func asked(_ method: String, _ path: String, _ query: String = "") -> LocalRequest {
            LocalRequest(method: method, path: path, query: query, headers: [:], body: Data())
        }
        let monitor = EngineMonitor()
        expect(!monitor.watched, "nobody looks at a monitor nothing has asked")
        equal(monitor.currentInterval, EngineMonitor.idleInterval, "so it rests")

        monitor.noteAsked(asked("GET", "/status", "history=1&watch=0"))
        expect(!monitor.watched, "a reader that says nobody is looking (the tray icon, a folded widget) doesn't wake it")
        monitor.noteAsked(asked("GET", "/metrics"))
        monitor.noteAsked(asked("GET", "/usage"))
        monitor.noteAsked(asked("POST", "/v1/agent-reports"))
        expect(!monitor.watched, "nor does a scrape, another page's read or an agent's report")

        monitor.noteAsked(asked("GET", "/status", "history=1"))
        expect(monitor.watched, "the app asking for the status report is someone looking")
        equal(monitor.currentInterval, EngineMonitor.interval, "so it refreshes at the quick pace")

        let window = EngineMonitor()
        window.isWatched = { true }
        expect(window.watched, "a window on screen counts by itself")
    }

    /// The time range that follows from one history page to the next.
    static func sharedRange() {
        equal(SharedRange.name(days: 7), UsageRange.last7Days.rawValue, "seven days is the Usage page's Last 7 Days")
        equal(SharedRange.name(days: 1), UsageRange.today.rawValue, "and a day its Today")
        equal(SharedRange.name(days: 1.0 / 24), "hour", "Dig Deeper's last hour has a name of its own")
        equal(SharedRange.name(days: 5), "", "a span no page offers has none")
        equal(SharedRange.days("last7Days", offered: [1, 3, 7, 14]), 7, "Sessions opens on the seven days picked on Usage")
        equal(SharedRange.days("days14", offered: [1.0 / 24, 1, 3, 7]), nil, "Dig Deeper has no 14 days and keeps its own")
        equal(SharedRange.days("all", offered: [1, 3, 7, 14]), nil, "nor has Sessions an All")
        equal(SharedRange.days("last30Days", offered: [1, 3, 7, 14]), nil, "or 30 days")
        expect(UsageRange(rawValue: "days14") == nil && UsageRange(rawValue: "hour") == nil, "which Usage in turn doesn't offer")
    }

    /// Which ports on this machine an engine asks, and which it leaves alone for a while.
    static func ports() {
        let start = Date(timeIntervalSince1970: 3_000_000)
        func later(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

        // A Mac doesn't say which ports are listened on: a silent port is asked every time, as before.
        var mac = PortMemory()
        mac.see(listening: nil)
        mac.note(8080, reachable: false, identified: false, now: start)
        expect(mac.isDue(8080, now: start), "with no list of listening ports a silent port is asked again at once")

        // Another engine's server answers there: two answers are free, then it is left alone for a minute.
        mac.note(8000, reachable: true, identified: false, now: start)
        mac.note(8000, reachable: true, identified: false, now: start)
        expect(mac.isDue(8000, now: start), "a server that is starting may answer oddly twice")
        mac.note(8000, reachable: true, identified: false, now: start)
        expect(!mac.isDue(8000, now: later(59)), "a port that answers as something else is left alone")
        expect(mac.isDue(8000, now: later(60)), "for a minute")
        mac.note(8000, reachable: true, identified: true, now: later(60))
        expect(mac.isDue(8000, now: later(60)), "its own server is asked every time")

        // Linux lists the listening ports: one nothing listens on is asked every half minute only.
        var linux = PortMemory()
        linux.see(listening: [22, 8000])
        linux.note(8080, reachable: false, identified: false, now: start)
        expect(!linux.isDue(8080, now: later(29)), "a port nothing listens on waits")
        expect(linux.isDue(8080, now: later(30)), "half a minute, in case it is forwarded into a container")
        linux.see(listening: [22, 8000, 8080])
        expect(linux.isDue(8080, now: later(1)), "a port that starts being listened on is asked at once")
        // A listening port that doesn't answer in time is a busy server, not an empty port.
        linux.note(8080, reachable: false, identified: false, now: later(1))
        expect(linux.isDue(8080, now: later(1)), "a listening port that is slow to answer is asked again")
        for _ in 0..<3 { linux.note(8000, reachable: true, identified: false, now: start) }
        expect(!linux.isDue(8000, now: later(10)), "another engine's server is left alone")
        linux.see(listening: [22, 8080])
        linux.see(listening: [22, 8000, 8080])
        expect(linux.isDue(8000, now: later(10)), "until the port is taken anew")
        // A server reached through a forwarded port answers without being listed, and is never taken for an empty port.
        linux.note(9000, reachable: true, identified: true, now: start)
        linux.note(9000, reachable: false, identified: false, now: later(2))
        expect(linux.isDue(9000, now: later(2)), "a forwarded port that went quiet is asked every time")
        linux.keep([8080])
        expect(linux.isDue(8000, now: start), "ports no longer looked at are forgotten")
    }

    /// The usage journal: what was counted since the last save comes back after a crash, once.
    static func journal() {
        var days: [String: DayUsage] = [:], servers: [String: [String: DayUsage]] = [:]
        let request = UsageEntry(day: "2026-11-20", hour: 9, server: "localhost:8080", requests: 1, prompt: 1000, cached: 400,
                                 output: 200, model: "qwen", shares: [DayUsage.unidentified: 1200])
        request.apply(to: &days, servers: &servers)
        equal(days["2026-11-20"]?.prompt, 1000, "a request is counted into the day")
        equal(days["2026-11-20"]?.cached, 400, "with its cached tokens")
        equal(servers["localhost:8080"]?["2026-11-20"]?.output, 200, "and into its server's day")
        equal(days["2026-11-20"]?.clients[DayUsage.unidentified], 1200, "under whoever sent it")
        let credit = UsageEntry(day: "2026-11-20", server: "localhost:8080", moved: 500, client: "opencode")
        credit.apply(to: &days, servers: &servers)
        equal(days["2026-11-20"]?.clients["opencode"], 500, "tokens are credited to the client found later")
        equal(days["2026-11-20"]?.clients[DayUsage.unidentified], 700, "and leave the unidentified ones")
        equal(days["2026-11-20"]?.requests, 1, "a credit isn't a request")

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tokenmeter-journal-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        let journal = UsageJournal(url: url)
        expect(journal.read().isEmpty, "no journal reads as nothing counted")
        journal.append(request)
        journal.append(credit)
        journal.settle()
        // Tokenmeter stops here without saving. The next launch reads the journal and counts the same again.
        if let handle = try? FileHandle(forWritingTo: url) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data("{\"day\":\"2026-11-20\",\"serv".utf8))   // a line cut short by the crash
            try? handle.close()
        }
        let left = UsageJournal(url: url).read()
        equal(left.count, 2, "both entries come back; a line cut short is left out")
        var again: [String: DayUsage] = [:], againServers: [String: [String: DayUsage]] = [:]
        for entry in left { entry.apply(to: &again, servers: &againServers) }
        expect(again == days && againServers == servers, "replayed, they give the same history")
        Saver.queue.sync { journal.clear() }
        expect(UsageJournal(url: url).read().isEmpty, "after a save the journal starts again empty")
        journal.append(request)
        journal.settle()
        equal(UsageJournal(url: url).read().count, 1, "and takes what is counted next")
    }

    /// The shared saver: the newest state, once, when asked.
    @MainActor static func saver() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tokenmeter-saver-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var value = ["a": 1]
        Saver.shared.schedule(url) { value }
        expect(!FileManager.default.fileExists(atPath: url.path), "nothing is written before its time")
        value = ["a": 2]
        Saver.shared.schedule(url) { value }
        let before = Saver.shared.rounds
        Saver.shared.flush(wait: true)
        let saved = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String: Int].self, from: $0) }
        equal(saved?["a"], 2, "the newest state is what is written")
        equal(Saver.shared.rounds, before + 1, "in one round")
        Saver.shared.flush(wait: true)
        equal(Saver.shared.rounds, before + 1, "and nothing more until something changes")
    }

    /// What Tokenmeter says about its own footprint.
    static func footprint() {
        let start = Date(timeIntervalSince1970: 4_000_000)
        func sample(_ minute: Int, cpu: Double = 0.2, memory: Double = 60, files: Int = 40, limit: Int = 65_536, busy: Bool = false) -> FootprintSample {
            FootprintSample(at: start.addingTimeInterval(Double(minute) * 60), cpuPercent: cpu, memoryMB: memory, openFiles: files, fileLimit: limit, busy: busy)
        }
        expect(FootprintRules.check([]).isEmpty, "no readings, nothing to say")
        expect(FootprintRules.check((0..<180).map { sample($0) }).isEmpty, "three quiet hours are fine")

        // The leak fixed in 0.6.11: one more open file every few seconds, towards a limit of 1024.
        let leak = (0..<60).map { sample($0, files: 40 + $0 * 8, limit: 1024) }
        equal(FootprintRules.check(Array(leak.prefix(20))).count, 0, "twenty minutes are too few to call it")
        equal(FootprintRules.check(Array(leak.prefix(45))).first?.title, "Tokenmeter's open files keep climbing", "a steady climb is found before the limit")
        equal(FootprintRules.check(Array(leak.prefix(45))).first?.priority, 1, "as worth knowing")
        equal(FootprintRules.check(leak).first?.priority, 2, "and as high priority from half the limit")
        // Files that went up and came down again (a burst of requests) aren't a leak.
        let burst = (0..<60).map { sample($0, files: $0 > 20 && $0 < 40 ? 400 : 40) }
        expect(FootprintRules.check(burst).isEmpty, "a burst that came down isn't a climb")

        let growing = (0..<180).map { sample($0, memory: 60 + Double($0) * 3) }
        equal(FootprintRules.check(growing).map(\.id), ["memory"], "memory that keeps growing is found")
        expect(FootprintRules.check((0..<180).map { sample($0, memory: 400) }).isEmpty, "memory that is large but steady isn't")

        let spinning = (0..<20).map { sample($0, cpu: 12) }
        equal(FootprintRules.check(spinning).map(\.id), ["processor"], "a busy quarter of an hour with nothing to do is found")
        expect(FootprintRules.check((0..<20).map { sample($0, cpu: 12, busy: true) }).isEmpty, "the same while a server works is expected")

        let insights = FootprintRules.insights(FootprintRules.check(leak), now: start)
        equal(insights.first?.rule, "footprint|files", "a finding becomes an insight about Tokenmeter")
        equal(insights.first?.engine, "Tokenmeter", "named as such")
        expect(SelfWatch.openFiles() > 0 && SelfWatch.fileLimit() >= SelfWatch.openFiles(), "its own open files are counted, under the limit")
        expect(SelfWatch.processorSeconds() > 0, "and its processor time")
    }

    #if os(Linux)
    /// The feed's answer: only what the reader doesn't have yet.
    static func feedAnswers() {
        let status = Data("{\"host\":\"tower\"}".utf8), agents = Data("{\"waiting\":[]}".utf8)
        let first = StatusEndpoint.feedBody([status, agents], have: [], revision: 7)
        let parsed = first.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        equal(parsed?["revision"] as? Int, 7, "the answer says which revision it is")
        let answers = parsed?["answers"] as? [[String: Any]] ?? []
        equal(answers.count, 2, "a reader with nothing gets every answer")
        equal((answers.first?["body"] as? [String: Any])?["host"] as? String, "tower", "each as its own route gives it")
        let hashes = answers.compactMap { $0["hash"] as? String }
        expect(StatusEndpoint.feedBody([status, agents], have: hashes, revision: 8) == nil, "a reader that has both gets nothing")
        let changed = Data("{\"host\":\"forge\"}".utf8)
        let second = StatusEndpoint.feedBody([changed, agents], have: hashes, revision: 9)
        let again = (second.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["answers"] as? [[String: Any]] ?? []
        equal(again.map { $0["index"] as? Int ?? -1 }, [0], "and only the answer that changed after that")
        expect(StatusEndpoint.feedBody([nil, agents], have: ["", hashes[1]], revision: 9) == nil, "a path that isn't answered is left out")
        expect(StatusEndpoint.feedHash(status) != StatusEndpoint.feedHash(changed), "different answers have different hashes")
    }

    /// The kernel's TCP table: only the listening rows are read, whatever else it holds.
    static func listenRows() {
        let table = Data("""
          sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
           0: 0100007F:1F90 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 41234 1 0000000000000000 100 0 0 10 0
           1: 0100007F:1E75 0100007F:B1C2 06 00000000:00000000 03:00000A1C 00000000     0        0 0 3 0000000000000000
           2: 00000000:1E35 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 5678 1 0000000000000000 100 0 0 10 0
           3: 0100007F:B1C2 0100007F:1F90 01 00000000:00000000 00:00000000 00000000  1000        0 99 1 0000000000000000 20 4 30 10 -1

        """.utf8)
        let rows = LinuxSystem.listenRows(table)
        equal(rows.map(\.port), [8080, 7733], "the two listening rows, closing and open connections left out")
        equal(rows.map(\.inode), ["41234", "5678"], "with their inodes")
        equal(rows.map(\.address), ["0100007F", "00000000"], "and their addresses")
        equal(LinuxSystem.listenRows(Data()).count, 0, "an empty table")
        equal(LinuxSystem.listenRows(Data("header only".utf8)).count, 0, "a header alone")
    }

    /// The feed works out the live pages at every sample and the slower ones every few seconds.
    static func feedKeep() {
        equal(StatusEndpoint.feedKeep("/status?history=1&since=12"), 0, "the status is live, whatever its query")
        equal(StatusEndpoint.feedKeep(ServiceMirror.path + "monitor"), 0, "the app's monitor part is live")
        equal(StatusEndpoint.feedKeep("/gpu?span=minutes"), 0, "the GPU chart is live")
        equal(StatusEndpoint.feedKeep(ServiceMirror.path + "insights"), StatusEndpoint.feedSlowEvery, "insights change slowly")
        equal(StatusEndpoint.feedKeep("/usage?machine="), StatusEndpoint.feedSlowEvery, "so does the usage")
        equal(StatusEndpoint.feedKeep("/mesh"), StatusEndpoint.feedSlowEvery, "and the mesh")
    }
    #endif
}
