import Foundation

/// Changes: restarts, new versions and context sizes, models loaded for the first time, servers and machines
/// that stop answering; how they become evidence; and the History tab's lines.
extension Tests {
    static func changes() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }
        func server(model: String = "qwen3", status: String = "online", started: Double? = -600, version: String? = "b5000",
                    context: Int? = 32_768) -> StatusReport.Server {
            var s = StatusReport.Server(id: "llamacpp:127.0.0.1:8080", engine: "llama.cpp", model: model, host: "127.0.0.1", port: 8080, status: status)
            s.startedAt = started.map { start.addingTimeInterval($0 * 60) }
            s.version = version
            s.usableContext = context
            return s
        }
        var watch = ChangeWatch()

        // MARK: The first reading only learns.
        equal(watch.observe(servers: [server()], peers: [], knownModels: ["qwen3"], now: at(0)).count, 0,
              "the first reading records nothing, and a model with history isn't new")
        equal(watch.observe(servers: [server()], peers: [], knownModels: [], now: at(1)).count, 0, "nothing changed, nothing to say")

        // MARK: Restart, version, context.
        let restarted = watch.observe(servers: [server(started: 1.5, version: "b5100", context: 65_536)], peers: [], knownModels: [], now: at(2))
        equal(restarted.map(\.kind).sorted(), ["context", "restart", "version"], "a restart with a new build and a bigger context is three changes")
        equal(restarted.first { $0.kind == "restart" }?.grade, .measured, "the engine reported its start time")
        equal(restarted.first { $0.kind == "version" }?.detail, "Version b5100, after b5000.", "it says before and after")
        equal(restarted.first { $0.kind == "context" }?.title, "Context size grew", "context grew")
        equal(restarted.first { $0.kind == "context" }?.after, "64K", "in K tokens")
        equal(restarted.first?.server, "localhost:8080", "named like the request log names it")
        let running = server(started: 1.55, version: "b5100", context: 65_536)
        equal(watch.observe(servers: [running], peers: [], knownModels: [], now: at(3)).count, 0,
              "a start time that moves by seconds is rounding, not a restart")
        equal(watch.observe(servers: [server(started: nil, version: nil, context: nil)], peers: [], knownModels: [], now: at(4)).count, 0,
              "a reading without those figures is a gap, not a change")

        // MARK: Stopping must last a minute; coming back is recorded.
        equal(watch.observe(servers: [server(status: "offline")], peers: [], knownModels: [], now: at(5)).count, 0, "one missed reading isn't a stop")
        equal(watch.observe(servers: [running], peers: [], knownModels: [], now: at(5.25)).count, 0, "and its return is quiet too")
        _ = watch.observe(servers: [server(status: "offline")], peers: [], knownModels: [], now: at(6))
        let stopped = watch.observe(servers: [server(status: "offline")], peers: [], knownModels: [], now: at(7.5))
        equal(stopped.map(\.kind), ["stopped"], "a stop that lasts a minute is a change")
        equal(stopped.first?.time, at(6), "dated from when it went quiet")
        equal(watch.observe(servers: [server(status: "offline")], peers: [], knownModels: [], now: at(9)).count, 0, "and only once")
        let back = watch.observe(servers: [server(model: "gemma3", started: 9.5, version: "b5100", context: 65_536)], peers: [], knownModels: [], now: at(10))
        equal(back.map(\.kind).sorted(), ["firstModel", "model", "started"], "back, with another model, never loaded before")
        equal(back.first { $0.kind == "started" }?.detail, "Back after 4 minutes without answering.", "it says how long it was away")
        equal(back.first { $0.kind == "firstModel" }?.grade, .calculated, "new is worked out against the history")
        equal(watch.observe(servers: [], peers: [], knownModels: [], now: at(11)).count, 0, "leaving the list waits a minute too")
        equal(watch.observe(servers: [], peers: [], knownModels: [], now: at(12.5)).map(\.kind), ["stopped"], "then it stopped")
        equal(watch.observe(servers: [], peers: [], knownModels: [], now: at(1_600)).count, 0, "a day on it is forgotten")
        equal(watch.servers.count, 0, "and dropped from the watch")

        // MARK: Machines.
        let peer = { (online: Bool) in ChangeWatch.Peer(address: "studio.local", name: "studio", online: online, problem: online ? nil : "No answer in 6 seconds") }
        equal(watch.observe(servers: [], peers: [peer(true)], knownModels: [], now: at(20)).count, 0, "a machine answering is quiet")
        _ = watch.observe(servers: [], peers: [peer(false)], knownModels: [], now: at(21))
        let lost = watch.observe(servers: [], peers: [peer(false)], knownModels: [], now: at(22.5))
        equal(lost.map(\.kind), ["unreachable"], "a machine silent for a minute is unreachable")
        equal(lost.first?.title, "studio stopped answering", "named by its name")
        expect(lost.first?.detail.hasSuffix(". Last try: No answer in 6 seconds.") == true, "with why")
        equal(watch.observe(servers: [], peers: [peer(true)], knownModels: [], now: at(30)).map(\.kind), ["reachable"], "and its return")

        // MARK: Saved and read back.
        let data = try? StatusReport.encode(watch)
        let read = data.flatMap { try? StatusReport.decoder.decode(ChangeWatch.self, from: $0) }
        equal(read, watch, "the watch survives a restart of Tokenmeter")

        // MARK: As evidence for a finding.
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func row(_ minutesAgo: Double, speed: Double, cached: Int) -> LoggedRequest {
            var r = LoggedRequest(server: "localhost:8080", engine: "llama.cpp", model: "qwen3", requests: 1, prompt: 2000,
                                  cached: cached, output: 200, at: now.addingTimeInterval(-minutesAgo * 60))
            r.tokensPerSecond = speed
            r.firstTokenMs = 300
            r.perRequest = true
            return r
        }
        let history = (0..<64).map { row(Double(7_680 - $0 * 120), speed: 40, cached: 1500) }
        let cold = (0..<12).map { row(Double(12 - $0), speed: 40, cached: 0) }
        let restart = Change(id: "restart|localhost:8080|qwen3@1", kind: "restart", time: now.addingTimeInterval(-13 * 60), title: "Engine restarted",
                             detail: "", server: "localhost:8080", engine: "llama.cpp", model: "qwen3", grade: .measured)
        let elsewhere = Change(id: "restart|localhost:9090|other@1", kind: "restart", time: now.addingTimeInterval(-13 * 60), title: "Engine restarted",
                               detail: "", server: "localhost:9090", engine: "llama.cpp", model: "other", grade: .measured)
        let withChange = Insights.detect(Insights.Input(rows: history + cold, servers: [], now: now, sensitivity: .normal, changes: [restart, elsewhere]))
        let cache = withChange.found.first { $0.kind == "cache" }
        expect(cache != nil, "the cache stopping is still found")
        equal(cache?.evidence.observed.filter { $0.label == "Engine restarted" }.count, 1, "the restart on its server is observed, the other server's isn't")
        equal(cache?.evidence.observed.last?.grade, .measured, "graded as the engine reported it")
        expect(cache?.evidence.inferred.first?.value.hasPrefix("Engine restarted at ") == true, "and judged the likely factor")
        equal(cache?.evidence.missing, [], "nothing missing: the restart is known")
        let without = Insights.detect(Insights.Input(rows: history + cold, servers: [], now: now, sensitivity: .normal))
        equal(without.found.first { $0.kind == "cache" }?.evidence.missing.count, 1, "without a reading of the start time, that is missing")
        let old = Change(id: "restart|localhost:8080|qwen3@0", kind: "restart", time: now.addingTimeInterval(-5 * 86_400), title: "Engine restarted",
                         detail: "", server: "localhost:8080", engine: "llama.cpp", model: "qwen3", grade: .measured)
        // Five days back is before the drift began.
        let stale = Insights.detect(Insights.Input(rows: history + cold, servers: [], now: now, sensitivity: .normal, changes: [old]))
        equal(stale.found.first { $0.kind == "cache" }?.evidence.observed.count, 1, "a restart before its normal was learned isn't evidence")

        // MARK: History lines.
        var finding = cache!
        finding.id = "f1"
        finding.opened = now.addingTimeInterval(-3_600)
        var closed = finding
        closed.id = "f2"; closed.state = "resolved"; closed.opened = now.addingTimeInterval(-7_200); closed.resolved = now.addingTimeInterval(-5_400)
        var normal = finding
        normal.id = "f3"; normal.state = "normal"; normal.opened = now.addingTimeInterval(-200 * 86_400); normal.resolved = now.addingTimeInterval(-10)
        let events = InsightsHistory.events(insights: [finding, closed, normal], changes: [restart, old], since: now.addingTimeInterval(-90 * 86_400))
        equal(events.map(\.tag), ["Marked normal", "Restart", "Anomaly", "Resolved", "Anomaly", "Restart"], "newest first, each moment its own line")
        equal(events.first?.tone, "grey", "marked normal is grey")
        equal(events[3].tone, "green", "resolved is green")
        equal(events[3].detail, "Lasted 30 min.", "with how long it lasted")
        equal(events.filter { $0.type == "change" }.count, 2, "changes are their own type")
        equal(InsightsHistory.events(insights: [normal], changes: [], since: now.addingTimeInterval(-86_400)).count, 1,
              "a finding opened before the kept days still shows its end")

        // MARK: Retention.
        equal(InsightRetention.choices, [30, 90, 180, 365], "four lengths")
        equal(InsightRetention.label(365), "1 year", "a year reads as one")
        let trimmed = InsightStore.trim([restart, old, Change(id: "x", kind: "version", time: now.addingTimeInterval(-400 * 86_400), title: "", detail: "", grade: .measured)], now: now)
        equal(trimmed.map(\.id), [old.id, restart.id], "older than the kept days is forgotten, the rest oldest first")
    }
}
