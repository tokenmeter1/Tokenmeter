import Foundation

/// Visibility, fleet findings and the outlets: what is seen of each engine, what would show more, who gets
/// notified of what, and how Gizmo and the MCP tool say it.
extension Tests {
    static func visibility() {
        // MARK: Cells.
        let reported = Provenance(grade: .measured, availability: .reported, source: "x", method: "y")
        var timed = reported; timed.grade = .timed
        var averaged = reported; averaged.grade = .averaged
        let switchable = Provenance.missing(.notEnabled(hint: "Start llama-server with --metrics and it reports this."), note: "")
        let never = Provenance.missing(.notSupported, note: "")
        let none = Provenance.missing(.notApplicable, note: "")
        equal(Visibility.cell("Throughput", [reported, reported]).state, "good", "every figure reported is Good")
        equal(Visibility.cell("Throughput", [reported, timed]).label, "Timed", "timed from outside is Timed")
        equal(Visibility.cell("Throughput", [reported, averaged]).state, "partial", "averaged is Partial")
        equal(Visibility.cell("Throughput", [reported, never]).detail, "1 of 2 figures are reported.", "some reported is Partial, and says how many")
        equal(Visibility.cell("Queue", [switchable, never]).state, "switchable", "nothing seen but one could be switched on")
        equal(Visibility.cell("Queue", [switchable]).detail, "Start llama-server with --metrics and it reports this.", "with the step")
        equal(Visibility.cell("Cache", [never]).label, "Not visible", "nothing can report it")
        equal(Visibility.cell("Queue", [none, none]).label, "Not applicable", "nothing to report is not applicable, never Not visible")

        // MARK: The table from real engines' capabilities.
        func server(_ engine: String, model: String, port: Int, figures: [String: Provenance]? = nil) -> StatusReport.Server {
            var s = StatusReport.Server(id: "\(engine):\(port)", engine: engine, model: model, host: "127.0.0.1", port: port, status: "online")
            s.figures = figures
            return s
        }
        let lmstudio = server("LM Studio", model: "mistral", port: 1234)
        let llama = server("llama.cpp", model: "phi-4", port: 8081)
        var stats = MachineStats(time: Date())
        stats.thermals.cpu = 60
        let here = Visibility.Machine(name: "forge", servers: [llama, lmstudio, server("llama.cpp", model: "off", port: 9000)],
                                      system: StatusReport.System(gpuPercent: 40, powerWatts: 200), stats: stats)
        var offline = here.servers[2]; offline.status = "offline"
        let machines = [Visibility.Machine(name: "forge", servers: [llama, lmstudio, offline], system: here.system, stats: stats)]
        let report = Visibility.report(machines, refused: ["spark"])
        equal(report.rows.count, 2, "one row per engine that answers; an offline one has nothing to see")
        equal(report.machines, 1, "on one machine")
        equal(report.rows.first?.cells.count, 7, "seven groups")
        equal(report.rows.first?.cells.last?.label, "Good", "graphics use, power and temperature read: hardware Good")
        expect(report.rows.allSatisfy { $0.visible <= $0.applicable }, "never more visible than applicable")
        expect(report.unlocks.contains { $0.step == "Put spark in this machine's mesh" && $0.enables == "Enables fleet findings" },
               "a machine that doesn't share is a step")
        equal(report.unlocks.last?.step, "Put spark in this machine's mesh", "fleet steps come last")
        let weights = report.unlocks.dropLast().map { $0.weight }
        equal(weights, weights.sorted(by: >), "the rest ordered by how much each shows")
        let row = report.rows.first { $0.engine == "LM Studio" }
        expect(row != nil, "LM Studio has a row")
        expect(report.never.contains { $0.hasPrefix("LM Studio exposes no ") }, "what LM Studio can never show is named: \(report.never)")
        equal(report.unlocks.count, report.rows.count + 1, "a step for every row, and the fleet step: \(report.unlocks.map { $0.step })")

        // MARK: The connected machines count the same.
        let spark = Visibility.Machine(name: "spark", servers: [server("Ollama", model: "gemma3", port: 11434), server("llama.cpp", model: "qwen3", port: 8080)],
                                       system: StatusReport.System(gpuPercent: 10), id: "10.0.0.7")
        let fleet = Visibility.report(machines + [spark])
        equal(fleet.rows.count, 4, "the connected machine's engines are rows")
        equal(fleet.machines, 2, "on two machines")
        equal(fleet.unlocks.count, fleet.rows.count, "Unlock More has as many items as the table has rows")
        equal(Set(fleet.unlocks.map { $0.row }), Set(fleet.rows.map { $0.id }), "one for each row")
        let sparkSteps = fleet.unlocks.filter { $0.place.hasPrefix("spark") }
        equal(sparkSteps.count, 2, "the connected machine's engines have their steps")
        expect(sparkSteps.contains { $0.engine == "Ollama" && $0.step.contains("Engine Proxy on spark") }, "a blind engine there is timed through the Engine Proxy there: \(sparkSteps)")
        expect(fleet.never.contains { $0.hasPrefix("Ollama exposes no ") && $0.hasSuffix("for gemma3 on spark") },
               "Never Visible names the connected machine's engines and models: \(fleet.never)")
        expect(fleet.never.contains { $0.hasSuffix("for mistral on forge") }, "and this machine's: \(fleet.never)")
        let weights2 = fleet.unlocks.map { $0.weight }
        equal(weights2, weights2.sorted(by: >), "the most first")

        let bare = Visibility.hardwareCell(Visibility.Machine(name: "x", servers: []))
        equal(bare.state, "none", "no hardware readings: Not visible")
        let some = Visibility.hardwareCell(Visibility.Machine(name: "x", servers: [], system: StatusReport.System(gpuPercent: 10)))
        equal(some.state, "partial", "one of three: Partial")

        // MARK: Outlets.
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func finding(_ id: String, priority: Int, state: String = "open") -> Insight {
            Insight(id: id, rule: id, kind: "slower", state: state, priority: priority, title: "Slower than its normal by 30%",
                    summary: "Writing at 28 tok/s, against 40 tok/s it usually manages.", model: "qwen3", engine: "llama.cpp",
                    server: "localhost:8080", source: "anomaly", opened: now, updated: now, resolved: nil, evidence: InsightEvidence(asOf: now))
        }
        let open = [finding("a", priority: 2), finding("b", priority: 1), finding("c", priority: 2, state: "resolved")]
        let due = InsightOutlet.due(insights: open, forecasts: [], record: [], sensitivity: .normal, notified: [], findings: true, predictions: true)
        equal(due.map { $0.id }, ["a"], "only the open high-priority finding notifies at Normal")
        equal(due.first?.body, "Writing at 28 tok/s, against 40 tok/s it usually manages. qwen3 · llama.cpp · localhost:8080.", "with what and where")
        equal(InsightOutlet.due(insights: open, forecasts: [], record: [], sensitivity: .aggressive, notified: [], findings: true, predictions: true).map { $0.id },
              ["a", "b"], "worth knowing too at Aggressive")
        equal(InsightOutlet.due(insights: open, forecasts: [], record: [], sensitivity: .normal, notified: ["a"], findings: true, predictions: true).count, 0,
              "each said once")
        equal(InsightOutlet.due(insights: open, forecasts: [], record: [], sensitivity: .normal, notified: [], findings: false, predictions: true).count, 0,
              "off means off")
        let forecast = Forecast(id: "memory|here@1", key: "memory|here", kind: "memory", family: "deadline", title: "Memory headroom may run out",
                                subject: "forge · Memory", summary: "Within 12 to 25 minutes.", made: now, assumes: "", restsOn: "", scoring: "")
        let trusted = ForecastRecord(kind: "memory", label: "Memory headroom", held: 7, scored: 9, note: "Notifies", tone: "green")
        let doubtful = ForecastRecord(kind: "memory", label: "Memory headroom", held: 2, scored: 9, note: "", tone: "amber")
        equal(InsightOutlet.due(insights: [], forecasts: [forecast], record: [trusted], sensitivity: .normal, notified: [], findings: true, predictions: true).first?.body,
              "Within 12 to 25 minutes. A prediction, not a fact.", "a trusted kind's forecast notifies, as a prediction")
        equal(InsightOutlet.due(insights: [], forecasts: [forecast], record: [doubtful], sensitivity: .normal, notified: [], findings: true, predictions: true).count, 0,
              "a kind that held 2 of 9 never notifies")
        equal(InsightOutlet.due(insights: [], forecasts: [forecast], record: [], sensitivity: .normal, notified: [], findings: true, predictions: true).count, 0,
              "nor one with no record yet")

        // MARK: Headline.
        equal(InsightOutlet.headline([finding("b", priority: 1), finding("a", priority: 2)]),
              "2 need attention · Slower than its normal by 30% · qwen3 (localhost:8080)", "the highest priority leads")
        equal(InsightOutlet.headline([finding("a", priority: 2)])?.hasPrefix("1 needs attention"), true, "one needs")
        equal(InsightOutlet.headline([]), nil, "nothing open, no line")

        // MARK: Shared findings travel.
        let shared = SharedInsights(host: "studio", open: [finding("a", priority: 2)], forecasts: [forecast])
        let data = try? StatusReport.encode(shared)
        equal(data.flatMap { try? StatusReport.decoder.decode(SharedInsights.self, from: $0) }, shared, "a machine's findings survive JSON")

        // MARK: The fleet put together.
        var peerForecast = forecast
        peerForecast.subject = "qwen3 · llama.cpp · localhost:8080"
        var trend = forecast; trend.family = "trend"; trend.id = "thermal|here@trend"; trend.subject = "spark · Heat · over 9 days"
        let learningRow = InsightLearning(model: "gemma", engine: "Ollama", server: "localhost:11434", requests: 3, days: 1, needRequests: 50, needDays: 5)
        let event = HistoryEvent(id: "e1", time: now, type: "change", tag: "Restart", tone: "blue", title: "Engine restarted",
                                 subject: "qwen3 · llama.cpp", detail: "", grade: nil)
        let seen = HistoryEvent(id: "e2", time: now, type: "change", tag: "Unreachable", tone: "amber", title: "forge stopped answering",
                                subject: "forge", detail: "", grade: nil)
        let sparkFleet = FleetInsights(machine: "10.0.0.7", shared: SharedInsights(
            host: "spark", open: [finding("p", priority: 2), finding("q", priority: 1, state: "resolved")], forecasts: [peerForecast, trend],
            recent: [finding("r", priority: 1, state: "resolved")], learning: [learningRow],
            record: [ForecastRecord(kind: "memory", label: "Memory headroom", held: 2, scored: 3, note: "", tone: "grey")],
            outlook: nil, notForecast: ["queue build-up on Ollama, because its queue is not visible"], history: [event, seen]))
        let local = InsightsReport(sensitivity: .normal, open: [finding("a", priority: 1)], recent: [], learning: [], doctor: [],
                                   forecasts: ForecastsReport(forecasts: [forecast], record: [trusted], outlook: nil, notForecast: []))
        let merged = FleetMerge.report(local, fleet: [sparkFleet])
        equal(merged.open.map { $0.id }, ["10.0.0.7/p", "a"], "every open finding in the fleet, high priority first, and only open ones")
        equal(merged.open.first?.machine, "spark", "marked with its machine")
        equal(merged.open.first?.subject, "qwen3 · llama.cpp · localhost:8080 · on spark", "and its subject says where")
        equal(merged.open.last?.machine, nil, "this machine's own stay unmarked")
        equal(merged.recent.map { $0.id }, ["10.0.0.7/r"], "closed today, across the fleet")
        equal(merged.learning.map { $0.machine }, ["spark"], "still learning, across the fleet")
        equal(merged.forecasts?.forecasts.count, 3, "every machine's forecasts")
        equal(merged.forecasts?.forecasts.last?.subject, "spark · Heat · over 9 days", "a subject that names its machine isn't named twice")
        expect(merged.forecasts?.forecasts.contains { $0.subject == "qwen3 · llama.cpp · localhost:8080 · on spark" } == true, "one that doesn't is")
        equal(merged.forecasts?.record.map { $0.id }, ["|memory", "spark|memory"], "a track record per machine")
        equal(merged.forecasts?.notForecast, ["queue build-up on Ollama, because its queue is not visible on spark"], "what isn't forecast, by machine")
        equal(merged.headline?.hasPrefix("2 need attention"), true, "the headline counts the fleet")
        let history = FleetMerge.history(InsightsHistory(days: 90, choices: [90], events: []), fleet: [sparkFleet])
        equal(history.events.map { $0.subject }, ["qwen3 · llama.cpp · on spark"], "another machine's History, without its view of who answered")
        let roundTrip = (try? StatusReport.encode(sparkFleet)).flatMap { try? StatusReport.decoder.decode(FleetInsights.self, from: $0) }
        equal(roundTrip, sparkFleet, "the fleet survives JSON")
        let old = try? StatusReport.decoder.decode(SharedInsights.self, from: Data(#"{"host":"old","open":[],"forecasts":[]}"#.utf8))
        equal(old.map { FleetInsights(machine: "x", shared: $0).history.count }, 0, "an older machine shares findings and forecasts only")

        // MARK: MCP and Gizmo say it.
        let studio = FleetInsights(machine: "studio.local", shared: SharedInsights(host: "studio", open: [finding("s", priority: 1)], forecasts: []))
        let insightsReport = FleetMerge.report(InsightsReport(sensitivity: .normal, open: [finding("a", priority: 2)], recent: [], learning: [], doctor: [],
                                                              forecasts: ForecastsReport(forecasts: [forecast], record: [], outlook: nil, notForecast: [])),
                                               fleet: [studio])
        let change = Change(id: "r", kind: "restart", time: now, title: "Engine restarted", detail: "Started again at 14:02.",
                            server: "localhost:8080", engine: "llama.cpp", model: "qwen3", grade: .measured)
        let text = MCP.insightsText(insightsReport, changes: [change], server: "", now: now)
        expect(text.contains("Needs attention:\n- Slower than its normal by 30% · qwen3 · llama.cpp · localhost:8080"), "MCP lists the finding: \(text)")
        expect(text.contains("Forecasts (predictions, not facts):"), "forecasts as predictions")
        expect(text.contains("- Slower than its normal by 30% · qwen3 · llama.cpp · localhost:8080 · on studio"), "the connected machines' findings, by machine: \(text)")
        expect(text.contains("Engine restarted · qwen3 · llama.cpp · localhost:8080"), "and the changes")
        equal(MCP.insightsText(insightsReport, changes: [], server: "gemma", now: now).hasPrefix("Nothing needs attention"), true, "filtered by server")
        for mode in GizmoPersonality.HumorMode.allCases {
            var context = GizmoPersonality.Context()
            context.problem = "slower than its normal by 30% (qwen3)"
            let line = GizmoPersonality.line(for: .insight, mode: mode, context: context, recent: [])?.text
            expect(line?.lowercased().contains("slower than its normal by 30% (qwen3)") == true, "Gizmo says the finding in \(mode.rawValue): \(line ?? "nothing")")
        }
    }
}
