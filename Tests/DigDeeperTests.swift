import Foundation

/// Dig Deeper: a slow request's extra seconds go to the causes the figures show, ranked by seconds and
/// evidence, and what nothing explains stays unexplained.
extension Tests {
    static func digDeeper() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func request(_ id: Int, end: Date, prompt: Int, cached: Int, queue: Double, prefill: Double, decode: Double,
                     output: Int = 200, session: String? = nil) -> LoggedRequest {
            var stat = RequestStat(id: id, prompt: prompt, cached: cached, prefillMs: prefill * 1000, output: output,
                                   decodeMs: decode * 1000, tokensPerSecond: 0, finish: "stop", draftYield: nil)
            stat.time = end
            stat.queueMs = queue * 1000
            stat.totalMs = (queue + prefill + decode) * 1000
            stat.session = session
            return LoggedRequest(stat, server: "localhost:8090", engine: "MTPLX", model: "qwen3")
        }

        // A usual day: 2,000 new prompt tokens at 1,000 tok/s, 200 written at 50 tok/s, a tenth of a second in line.
        var rows: [LoggedRequest] = (0..<10).map {
            request($0, end: now.addingTimeInterval(-86_400 + Double($0) * 600), prompt: 2000, cached: 0, queue: 0.1, prefill: 2, decode: 4)
        }
        // The turn before, with its prompt cached, then the slow one: the cache missed, it waited 3 s, and wrote at
        // half speed while the machine throttled.
        rows.append(request(20, end: now.addingTimeInterval(-120), prompt: 10_000, cached: 9_000, queue: 0.1, prefill: 1, decode: 4, session: "s1"))
        let slow = request(21, end: now, prompt: 12_000, cached: 500, queue: 3, prefill: 11.5, decode: 8, session: "s1")
        rows.append(slow)
        let start = now.addingTimeInterval(-22.5)
        let minutes = (-5...1).map { minute -> MachineSample in
            let time = start.addingTimeInterval(Double(minute) * 60)
            let decoding = time >= start.addingTimeInterval(-60)
            return MachineSample(time: time, cpuTemp: decoding ? 99 : 70, pressure: 1, swap: 0.2, throttled: decoding ? 1 : 0, otherCPU: 5)
        }
        let history = MachineHistory(recent: [], minutes: minutes)

        let report = DigDeeper.diagnose(.init(row: slow, rows: rows, history: history, machineName: "box"))
        equal(report.typical.readSpeed, 1000, "usual reading speed")
        equal(report.typical.writeSpeed, 50, "usual writing speed")
        expect(abs((report.extra ?? 0) - 16.4) < 0.01, "16.4 s more than the usual 6.1 s, got \(report.extra ?? -1)")
        equal(report.causes.map(\.kind), ["cache", "queue", "heat"], "causes ranked by seconds and evidence")
        let cache = report.causes.first { $0.kind == "cache" }
        expect(abs((cache?.seconds ?? 0) - 9.5) < 0.01, "the cache miss re-read 9,500 tokens: 9.5 s")
        equal(cache?.evidence, .measured, "a miss within a reported session is measured")
        equal(report.causes.first { $0.kind == "queue" }?.evidence, .measured, "MTPLX's own queue wait")
        equal(report.causes.first { $0.kind == "heat" }?.evidence, .inferred, "heat at the time is only inferred")
        expect((report.unexplained ?? 1) < 0.05, "everything accounted for")
        expect(report.ruledOut.contains { $0.kind == "memory" }, "memory checked and cleared")
        expect(report.ruledOut.contains { $0.kind == "busy" }, "other programs checked and cleared")
        expect(report.ruledOut.contains { $0.kind == "size" && $0.detail.hasPrefix("2,000 new prompt tokens (leaving out the 9,500") },
               "its size is usual once the cache is set apart: \(report.ruledOut.first { $0.kind == "size" }?.detail ?? "")")
        expect(report.cantTell.isEmpty, "nothing missing for MTPLX with a history: \(report.cantTell.map(\.kind))")
        expect(!report.lanes.isEmpty, "the machine's minutes around it")
        expect(report.headline.contains("cache"), "the headline names the top cause: \(report.headline)")

        // The list puts it first, as slow.
        let list = DigDeeper.slowest(rows, since: now.addingTimeInterval(-3600), now: now)
        equal(list.first?.id, DigDeeper.id(of: slow), "slowest first")
        equal(list.first?.slow, true, "marked slow")
        equal(DigDeeper.row(DigDeeper.id(of: slow), in: rows), slow, "found again by its id")

        // Nothing explains it: the seconds stay unexplained, and what can't be told is said.
        var plain = LoggedRequest(server: "localhost:8090", engine: "MTPLX", model: "qwen3", requests: 1, prompt: 2000, cached: 0,
                                  output: 200, at: now)
        plain.prefillMs = 2000
        plain.decodeMs = 12_000
        let unexplained = DigDeeper.diagnose(.init(row: plain, rows: rows.filter { $0 != slow } + [plain], history: nil, machineName: nil))
        expect((unexplained.unexplained ?? 0) > 7, "slower writing with nothing to show why stays unexplained")
        expect(unexplained.cantTell.contains { $0.kind == "queue" }, "no queue time is said")
        expect(unexplained.cantTell.contains { $0.kind == "machine" }, "no machine history is said")
        expect(unexplained.causes.isEmpty, "no cause is made up: \(unexplained.causes.map(\.kind))")

        // Searching the list: by model, by date, by time, and only whole numbers for digits alone.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        func slowRow(_ id: String, _ model: String, at time: Date, total: Double, extra: Double?, evidence: Evidence = .measured,
                     prompt: Int = 1000, output: Int = 100) -> DigDeeper.Slow {
            DigDeeper.Slow(id: id, time: time, server: "localhost:8090", model: model, total: total, expected: nil, extra: extra,
                           slow: (extra ?? 0) > 5, evidence: evidence, prompt: prompt, output: output)
        }
        // now is Friday 15 Jan 2027, 08:00 UTC.
        let a = slowRow("a", "Qwen3.8-Flash-fp16-mtp", at: now.addingTimeInterval(-600), total: 30, extra: 20, prompt: 88_000, output: 6_000)
        let b = slowRow("b", "gemma-4-27b", at: now.addingTimeInterval(-86_400 - 3_600), total: 90, extra: 4, evidence: .averaged, prompt: 5_000)
        let c = slowRow("c", "Qwen3.8-Flash-fp16-mtp", at: now.addingTimeInterval(-3 * 86_400), total: 12, extra: nil, evidence: .timed, prompt: 5_000, output: 900)
        func found(_ search: String) -> [String] {
            [a, b, c].filter { DigDeeper.matches($0, search: search, now: now, calendar: utc) }.map(\.id)
        }
        equal(found(""), ["a", "b", "c"], "no search finds every row")
        equal(found("qwen"), ["a", "c"], "by model, any case")
        equal(found("GEMMA 27b"), ["b"], "every word must match")
        equal(found("8090"), ["a", "b", "c"], "by server port")
        equal(found("15 jan"), ["a"], "by day and month")
        equal(found("Jan 14"), ["b"], "month first")
        equal(found("2027-01-12"), ["c"], "by ISO date")
        equal(found("14/1"), ["b"], "day/month")
        equal(found("today"), ["a"], "today")
        equal(found("yesterday"), ["b"], "yesterday")
        equal(found("tuesday"), ["c"], "by weekday")
        equal(found("07:50"), ["a"], "by time")
        equal(found("7:00"), ["b"], "an hour without its leading zero")
        equal(found("16"), [], "16 is not fp16 or a minute")
        equal(found("27"), [], "27 alone is not 27b")
        equal(found("3"), [], "3 is not qwen3")
        equal(found("12"), ["c"], "12 is the 12th")
        equal(found("qwen 15"), ["a"], "a model on a day")
        equal(found("llama"), [], "nothing else")

        // Sorting it: each column both ways, ties kept in their slowest-first order.
        let unsorted = [a, b, c]
        func order(_ column: DigDeeper.SortColumn, _ ascending: Bool) -> [String] { DigDeeper.sorted(unsorted, by: column, ascending: ascending).map(\.id) }
        equal(order(.finished, false), ["a", "b", "c"], "newest first")
        equal(order(.finished, true), ["c", "b", "a"], "oldest first")
        equal(order(.model, true), ["b", "a", "c"], "models from A, ties in list order")
        equal(order(.model, false), ["a", "c", "b"], "models from Z, ties in list order")
        equal(order(.size, false), ["a", "c", "b"], "biggest prompt first, then the longer reply")
        equal(order(.took, false), ["b", "a", "c"], "longest first")
        equal(order(.took, true), ["c", "a", "b"], "shortest first")
        equal(order(.over, false), ["a", "b", "c"], "most over first, no usual time last")
        equal(order(.over, true), ["c", "b", "a"], "no usual time first when ascending")
        equal(order(.timings, true), ["a", "c", "b"], "measured, timed, averaged")
        equal(DigDeeper.SortColumn.model.startsAscending, true, "models start from A")
        equal(DigDeeper.SortColumn.took.startsAscending, false, "times start slowest")

        // The list searched before it is cut, so a search reaches past the first 12.
        let matched = DigDeeper.slowest(rows, since: now.addingTimeInterval(-3600), now: now, matching: "qwen3 llama")
        equal(matched.count, 0, "a search no row matches leaves the list empty")
        equal(DigDeeper.slowest(rows, since: now.addingTimeInterval(-2 * 86_400), now: now, matching: "qwen3", limit: 50).count, 12,
              "the 12 requests of the last two days")

        equal(DigDeeper.host(of: "192.168.1.2:8000"), "192.168.1.2", "host of a server key")
        equal(DigDeeper.host(of: "[::1]:8080"), "::1", "host of an IPv6 key")
    }
}
