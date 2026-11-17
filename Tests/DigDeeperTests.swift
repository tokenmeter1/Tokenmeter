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

        equal(DigDeeper.host(of: "192.168.1.2:8000"), "192.168.1.2", "host of a server key")
        equal(DigDeeper.host(of: "[::1]:8080"), "::1", "host of an IPv6 key")
    }
}
