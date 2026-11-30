#if os(Linux) || TOKENMETER_SERVICE
import Foundation

/// The Performance page's history: change markers, the phase-by-phase chart over days, and two spans compared.
extension TokenmeterService {
    @MainActor static func registerHistoryRoutes() {
        let endpoint = StatusEndpoint.shared
        // Notes of changes made ("raised context to 32k"), drawn on the chart and offered as comparison points.
        endpoint.route("GET", "/markers") { request in
            historyEncoded(MarkersAnswer(markers: MarkerStore.shared.markers(MachineScope(request.value("machine")))))
        }
        endpoint.route("POST", "/markers") { request in
            if let refusal = refusal(request) { return refusal }
            let fields = request.fields
            var time = Date()
            if let seconds = JSONValue.double(fields["time"]), seconds.isFinite, seconds > 0 {
                time = min(Date(timeIntervalSince1970: seconds), Date())
            }
            guard let note = fields["note"] as? String,
                  MarkerStore.shared.add(note, server: fields["server"] as? String, at: time) != nil else {
                return .text("Send JSON with note: what you changed; optionally server (\"host:port\") and time (seconds since 1970).\n", code: 400)
            }
            return historyEncoded(MarkersAnswer(markers: MarkerStore.shared.markers))
        }
        endpoint.route("DELETE", "/markers") { request in
            if let refusal = refusal(request) { return refusal }
            guard let id = request.value("id"), MarkerStore.shared.markers.contains(where: { $0.id == id }) else {
                return .text("No marker of this machine has that id.\n", code: 404)
            }
            MarkerStore.shared.remove(id)
            return historyEncoded(MarkersAnswer(markers: MarkerStore.shared.markers))
        }
        endpoint.route("GET", "/performance/history") { request in
            let days = request.value("days").flatMap(Double.init) ?? 7
            return historyEncoded(PhaseHistorySource.chart(MachineScope(request.value("machine")), server: nonEmpty(request.value("server")),
                                                    model: nonEmpty(request.value("model")), days: days.isFinite ? days : 7))
        }
        // A stretch picked on the replay scrubber (`from` and `to`, seconds since 1970): its lanes, how each request
        // was timed, how busy the engines were, and where the tasks that ran in it spent their time.
        endpoint.route("GET", "/room/stretch") { request in
            guard let from = request.value("from").flatMap(Double.init), let to = request.value("to").flatMap(Double.init),
                  from.isFinite, to.isFinite, to > from else {
                return .text("Name the stretch as from and to, in seconds since 1970, from before to.\n", code: 400)
            }
            return historyEncoded(StretchSource.window(from: Date(timeIntervalSince1970: from), to: Date(timeIntervalSince1970: to)).summary)
        }
        // The session X-ray: sessions found lately, and one told as a story.
        endpoint.route("GET", "/xray") { request in
            let days = request.value("days").flatMap(Double.init) ?? 1
            return historyEncoded(listed(MachineScope(request.value("machine")), days: days.isFinite ? days : 1))
        }
        endpoint.route("GET", "/xray/session") { request in
            guard let id = request.value("id"), let story = XRaySource.story(MachineScope(request.value("machine")), id: id) else {
                return .text("No session has that id. Pick one from GET /xray.\n", code: 404)
            }
            return historyEncoded(story)
        }
        // One task's agent loop: steps, the tools each asked for, subagents, and the time nothing was seen.
        endpoint.route("GET", "/xray/trace") { request in
            guard let id = request.value("id"), let number = request.value("task").flatMap(Int.init),
                  let story = XRaySource.story(MachineScope(request.value("machine")), id: id),
                  let trace = XRay.trace(story, task: number) else {
                return .text("No task has that session id and number. Pick one from GET /xray/session.\n", code: 404)
            }
            return historyEncoded(trace)
        }
        // Each tool's calls across sessions: success, median and p90, critical-path time, retries, tokens back.
        endpoint.route("GET", "/xray/tools") { request in
            let days = request.value("days").flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } ?? 7
            return historyEncoded(ToolStatsSource.answer(MachineScope(request.value("machine")), days: days,
                                                         agent: nonEmpty(request.value("agent"))))
        }
        // Tasks that started alike, compared by the model (or engine) that answered them; and one task's alike ones.
        endpoint.route("GET", "/xray/compare") { request in
            let days = request.value("days").flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } ?? 7
            return historyEncoded(TaskCompareSource.compare(MachineScope(request.value("machine")), days: days,
                                                            by: request.value("by") ?? "model", a: nonEmpty(request.value("a")),
                                                            b: nonEmpty(request.value("b")), key: nonEmpty(request.value("key"))))
        }
        endpoint.route("GET", "/xray/similar") { request in
            let days = request.value("days").flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } ?? 7
            guard let session = request.value("id"), let task = request.value("task").flatMap(Int.init),
                  let similar = TaskCompareSource.similar(MachineScope(request.value("machine")), session: session, task: task, days: days) else {
                return .text("No task has that session id and number. Pick one from GET /xray/session.\n", code: 404)
            }
            return historyEncoded(similar)
        }
        // Where one task's tokens went: what went in, how it was read, what came out and what was thrown away.
        endpoint.route("GET", "/xray/tokens") { request in
            guard let id = request.value("id"), let number = request.value("task").flatMap(Int.init),
                  let story = XRaySource.story(MachineScope(request.value("machine")), id: id),
                  let task = story.tasks.first(where: { $0.id == number }) else {
                return .text("No task has that session id and number. Pick one from GET /xray/session.\n", code: 404)
            }
            guard let flow = task.tokens else { return .text("No model call in that task gave token counts.\n", code: 404) }
            return historyEncoded(flow)
        }
        endpoint.route("GET", "/performance/compare") { request in
            func date(_ key: String) -> Date? {
                request.value(key).flatMap(Double.init).flatMap { $0.isFinite ? Date(timeIntervalSince1970: $0) : nil }
            }
            var custom: ((Date, Date), (Date, Date))?
            if let aFrom = date("aFrom"), let aTo = date("aTo"), let bFrom = date("bFrom"), let bTo = date("bTo"), aFrom < aTo, bFrom < bTo {
                custom = ((aFrom, aTo), (bFrom, bTo))
            }
            return historyEncoded(PhaseHistorySource.compare(MachineScope(request.value("machine")), server: nonEmpty(request.value("server")),
                                                      model: nonEmpty(request.value("model")), preset: request.value("preset") ?? "week",
                                                      custom: custom))
        }
    }

    /// The Tuning Lab: its state, a run started or stopped, a run deleted, and two runs compared.
    @MainActor static func registerLabRoutes() {
        let endpoint = StatusEndpoint.shared
        endpoint.route("GET", "/lab") { request in
            historyEncoded(LabSource.state(MachineScope(request.value("machine"))))
        }
        // A whole number from JSON, held to 0...most (so a huge one can't overflow).
        func count(_ value: Any?, most: Int) -> Int? { JSONValue.double(value).map { Int(min(max($0, 0), Double(most))) } }
        endpoint.route("POST", "/lab/run") { request in
            if let refusal = refusal(request) { return refusal }
            let fields = request.fields
            guard let server = fields["server"] as? String, !server.isEmpty else {
                return .text("Send JSON with server (an id from GET /lab), and optionally basis (\"synthetic\" or \"traffic\"), mode (\"full\" or \"quick\"), note, setting and value for a change Tokenmeter can't read, prompt (the long prompt's tokens, for fixed sizes) and concurrency (the most requests at once, 0 for none).\n", code: 400)
            }
            if let problem = TuningLab.shared.start(server: server, basis: fields["basis"] as? String ?? "synthetic",
                                                    mode: fields["mode"] as? String ?? "full", note: fields["note"] as? String ?? "",
                                                    setting: fields["setting"] as? String, value: fields["value"] as? String,
                                                    prompt: count(fields["prompt"], most: LabShape.largestPrompt),
                                                    concurrency: count(fields["concurrency"], most: LabMath.mostAtOnce) ?? LabMath.defaultConcurrency) {
                return .text(problem + "\n", code: 409)
            }
            return historyEncoded(LabSource.state(.all))
        }
        // What a run started now would record, with the setting you name (optional) changed to value.
        endpoint.route("GET", "/lab/preview") { request in
            guard let server = request.value("server"),
                  let preview = LabSource.preview(server: server, setting: request.value("setting"), value: request.value("value")) else {
                return .text("Name a server from GET /lab.\n", code: 404)
            }
            return historyEncoded(preview)
        }
        endpoint.route("POST", "/lab/cancel") { request in
            if let refusal = refusal(request) { return refusal }
            TuningLab.shared.cancel()
            return historyEncoded(LabSource.state(.all))
        }
        endpoint.route("DELETE", "/lab/run") { request in
            if let refusal = refusal(request) { return refusal }
            guard let id = request.value("id"), TuningLab.shared.runs.contains(where: { $0.id == id }) else {
                return .text("No run of this machine has that id.\n", code: 404)
            }
            TuningLab.shared.remove(id)
            return historyEncoded(LabSource.state(.all))
        }
        // Workload tests: a stretch of the replay sent again to a server with synthetic text.
        func seconds(_ value: Any?) -> Date? {
            ((value as? String).flatMap(Double.init) ?? JSONValue.double(value)).flatMap { $0.isFinite && $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
        }
        endpoint.route("GET", "/lab/workload/preview") { request in
            guard let server = request.value("server"), let from = seconds(request.value("from")), let to = seconds(request.value("to")),
                  from < to else {
                return .text("Name a server from GET /lab, and from and to (seconds since 1970, from before to).\n", code: 400)
            }
            let lanes = request.value("lanes").map { $0.split(separator: ",").map(String.init) }
            guard let made = TuningLab.shared.workloadPlan(server: server, from: from, to: to, lanes: lanes) else {
                return .text("That server isn't up.\n", code: 404)
            }
            return historyEncoded(WorkloadPreview(plan: made.plan.summary, checks: TuningLab.shared.checks(made.server),
                                                  settings: TuningLab.shared.preview(made.server)))
        }
        endpoint.route("POST", "/lab/workload") { request in
            if let refusal = refusal(request) { return refusal }
            let fields = request.fields
            guard let server = fields["server"] as? String, !server.isEmpty, let from = seconds(fields["from"]), let to = seconds(fields["to"]),
                  from < to else {
                return .text("Send JSON with server (an id from GET /lab), from and to (seconds since 1970: the stretch to copy), and optionally lanes (the lane ids to send, all when left out), caps (lane id to the most of its requests at once), note, and question \"slots\" (run it as it is, then with the batch capped, and compare).\n", code: 400)
            }
            var caps: [String: Int] = [:]
            for (lane, value) in fields["caps"] as? [String: Any] ?? [:] {
                if let most = count(value, most: LabMath.mostAtOnce), most > 0 { caps[lane] = most }
            }
            if let problem = TuningLab.shared.startWorkload(server: server, from: from, to: to, lanes: fields["lanes"] as? [String], caps: caps,
                                                            note: fields["note"] as? String ?? "", slots: fields["question"] as? String == "slots") {
                return .text(problem + "\n", code: 409)
            }
            return historyEncoded(LabSource.state(.all))
        }
        endpoint.route("DELETE", "/lab/workload") { request in
            if let refusal = refusal(request) { return refusal }
            guard let id = request.value("id"), TuningLab.shared.workloads.contains(where: { $0.id == id }) else {
                return .text("No workload test has that id.\n", code: 404)
            }
            TuningLab.shared.removeWorkload(id)
            return historyEncoded(LabSource.state(.all))
        }
        // The workload tests alone, for read-only viewers (GET /lab also carries the lab's settings and runs).
        endpoint.route("GET", "/lab/workloads") { _ in
            historyEncoded(WorkloadList(workloads: LabSource.state(.all).workloads))
        }
        endpoint.route("GET", "/lab/workload/compare") { request in
            guard let a = request.value("a"), let b = request.value("b"), let comparison = LabSource.compareWorkloads(a: a, b: b) else {
                return .text("Name two workload tests from GET /lab as a and b.\n", code: 404)
            }
            return historyEncoded(comparison)
        }
        // How much writing speed the quietest profile may give up: a share of the fastest, from 0.5 to 1.
        endpoint.route("POST", "/lab/profiles") { request in
            if let refusal = refusal(request) { return refusal }
            guard let share = JSONValue.double(request.fields["share"]), share.isFinite, share >= 0.5, share <= 1 else {
                return .text("Send JSON with share: the part of the fastest writing speed the quietest profile must keep, from 0.5 to 1.\n", code: 400)
            }
            Prefs.defaults.set(share, forKey: LabProfiles.shareKey)
            Prefs.defaults.synchronize()
            return historyEncoded(LabSource.state(.all))
        }
        endpoint.route("GET", "/lab/compare") { request in
            guard let a = request.value("a"), let b = request.value("b"),
                  let comparison = LabSource.compare(MachineScope(request.value("machine")), a: a, b: b) else {
                return .text("Name two runs from GET /lab as a and b.\n", code: 404)
            }
            return historyEncoded(comparison)
        }
    }

    private struct MarkersAnswer: Encodable {
        let markers: [ChangeMarker]
    }

    /// The routes whose answers are worked out on the history line (`HistoryWork`): telling a busy month of
    /// sessions takes seconds, which the service's main line can't spare. The routes above answer the same on
    /// the main line, for a table that can't wait (the Mac app's own endpoint).
    nonisolated static let historyPaths: Set<String> = ["/xray", "/xray/session", "/xray/trace", "/xray/tools", "/xray/compare",
                                                        "/xray/similar", "/xray/tokens"]

    /// The session list, marked while the saved history is still being read.
    nonisolated static func listed(_ scope: MachineScope, days: Double) -> XRay.List {
        var list = XRaySource.list(scope, days: days)
        if HistoryWork.onMain({ HistoryMove.pending }) { list.reading = true }
        return list
    }

    /// What `request` asks of the work history, gathered here on the main line (the replies and requests, as
    /// arrays handed over as they are), and the telling of it as work for the history line.
    @MainActor static func historyWork(_ request: LocalRequest) -> (@Sendable () -> LocalResponse)? {
        guard request.method.uppercased() == "GET", historyPaths.contains(request.path) else { return nil }
        let scope = MachineScope(request.value("machine"))
        func days(_ usual: Double) -> Double { request.value("days").flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } ?? usual }
        let id = request.value("id"), number = request.value("task").flatMap(Int.init)
        let noTask = LocalResponse.text("No task has that session id and number. Pick one from GET /xray/session.\n", code: 404)
        // Each telling gathers what it needs itself, there on the history line: what memory no longer holds is read
        // from the database first, then the main line hands over the rest.
        switch request.path {
        case "/xray":
            let days = days(1)
            return { historyEncoded(listed(scope, days: days)) }
        case "/xray/session":
            return {
                guard let id, let story = XRaySource.story(scope, id: id) else {
                    return .text("No session has that id. Pick one from GET /xray.\n", code: 404)
                }
                return historyEncoded(story)
            }
        case "/xray/trace":
            return {
                guard let id, let number, let story = XRaySource.story(scope, id: id), let trace = XRay.trace(story, task: number) else { return noTask }
                return historyEncoded(trace)
            }
        case "/xray/tools":
            let days = days(7), agent = nonEmpty(request.value("agent"))
            return { historyEncoded(ToolStatsSource.answer(scope, days: days, agent: agent)) }
        case "/xray/compare":
            let days = days(7), by = request.value("by") ?? "model"
            let a = nonEmpty(request.value("a")), b = nonEmpty(request.value("b")), key = nonEmpty(request.value("key"))
            return { historyEncoded(TaskCompareSource.compare(scope, days: days, by: by, a: a, b: b, key: key)) }
        case "/xray/similar":
            let days = days(7)
            return {
                guard let id, let number, let similar = TaskCompareSource.similar(scope, session: id, task: number, days: days) else { return noTask }
                return historyEncoded(similar)
            }
        case "/xray/tokens":
            return {
                guard let id, let number, let story = XRaySource.story(scope, id: id),
                      let task = story.tasks.first(where: { $0.id == number }) else { return noTask }
                guard let flow = task.tokens else { return .text("No model call in that task gave token counts.\n", code: 404) }
                return historyEncoded(flow)
            }
        default: return nil
        }
    }

    private static func nonEmpty(_ text: String?) -> String? {
        text.flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func historyEncoded<T: Encodable>(_ value: T) -> LocalResponse {
        LocalResponse(body: (try? StatusReport.encode(value)) ?? Data("{}".utf8))
    }
}
#endif
