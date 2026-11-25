import Foundation

/// A task's receipt: turns, what failed and was tried again, what ran alongside, the tokens tool answers added, the
/// bytes the MCP Proxy saw, and energy counted once per second and named by what the meter covers.
extension Tests {
    static func receipts() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func call(_ start: Double, _ seconds: Double, prompt: Int, output: Int, stop: String?, error: String? = nil) -> XRay.Call {
            XRay.Call(start: t0.addingTimeInterval(start), end: t0.addingTimeInterval(start + seconds), model: "qwen3", server: "localhost:8000",
                      prompt: prompt, cached: prompt / 2, output: output, firstToken: nil, stop: stop, error: error, evidence: .timed)
        }
        func tool(_ name: String, _ start: Double, _ seconds: Double, ok: Bool = true, bytes: (Int, Int)? = nil) -> ToolCalls.Call {
            var run = XRay.reporterCall(XRay.ToolRun(name: name, start: t0.addingTimeInterval(start),
                                                      end: t0.addingTimeInterval(start + seconds), ok: ok))
            if let bytes {
                run.near = ToolCalls.Sighting(witness: .proxy, seenOn: "", agent: "", session: "", tool: name, rpc: "n:1",
                                              start: run.start, end: run.end, ok: ok, bytesIn: bytes.0, bytesOut: bytes.1, machine: "")
            }
            return run
        }
        // The model asks for a tool; "read" fails and runs again while "grep" runs beside it; the next request fails
        // and is tried again, then the answer.
        let calls = [
            call(0, 10, prompt: 1000, output: 100, stop: "toolUse"),
            call(30, 10, prompt: 3000, output: 200, stop: "error", error: "overloaded"),
            call(41, 9, prompt: 3050, output: 300, stop: "stop"),
        ]
        let tools = [tool("read", 10, 10, ok: false), tool("read", 20, 10, bytes: (200, 40_000)), tool("grep", 22, 6)]
        let marks = [XRay.Mark(time: t0.addingTimeInterval(41), kind: "retry", detail: "Retried after overloaded")]
        // 20 W idle, 60 W while the task ran.
        let minutes = (0..<30).map { minute -> MachineSample in
            let time = t0.addingTimeInterval(Double(minute - 15) * 60)
            var sample = MachineSample(time: time, watts: abs(time.timeIntervalSince(t0)) <= 60 ? 60 : 20, cpuWatts: 10, gpuWatts: 50)
            sample.meter = "cpu+gpu"
            return sample
        }
        let power = XRay.Power(MachineHistory(recent: [], minutes: minutes))
        equal(power?.meter, "cpu+gpu", "the power keeps what the meter covers")
        let receipt = XRay.receipt(start: t0, end: t0.addingTimeInterval(50), calls: calls, tools: tools, marks: marks,
                                   power: power, machine: "ada")
        equal(receipt.turns, 3, "three model requests")
        equal(receipt.toolCalls, 3, "three tool calls")
        equal(receipt.toolFailed, 1, "one failed")
        equal(receipt.toolReruns, 1, "read ran again after failing")
        equal(receipt.modelRetries, 1, "the model request was tried again")
        equal(receipt.failedReplies, 1, "one reply failed")
        equal(receipt.lostSeconds, 20, "the failed read (10 s) and the failed reply (10 s)")
        equal(receipt.alongsideSeconds, 6, "grep ran beside read for 6 s")
        equal(receipt.toolAnswerTokens, 1900, "the tools' answers added 3000 - 1000 - 100 tokens")
        equal(receipt.contextStart, 1000, "the context at the start")
        equal(receipt.contextEnd, 3350, "and after the answer")
        equal(receipt.bytesSent, 200, "bytes the proxy saw going out")
        equal(receipt.bytesBack, 40_000, "and coming back")
        equal(receipt.energy.count, 1, "one machine's energy")
        // 29 s of model time at 40 W above idle.
        expect(abs((receipt.energy.first?.wattHours ?? 0) - 40 * 29 / 3600) < 0.0001, "energy over the model's time, at 40 W above idle")
        equal(receipt.energy.first?.meter, "cpu+gpu", "named by the meter")
        equal(receipt.lines.map(\.key), ["turns", "retries", "lost", "alongside", "tokens", "toolAnswers", "bytes", "energy"], "the lines")
        equal(receipt.lines.first { $0.key == "retries" }?.text,
              "1 model retry, 1 tool run again after failing, 1 reply failed", "the retries line")
        expect(receipt.lines.first { $0.key == "energy" }?.text.contains("CPU packages and GPU cards") == true, "energy says its meter")

        // Helpers at once: two requests over the same 10 s count their energy once.
        let helpers = [call(0, 10, prompt: 1000, output: 100, stop: "stop"), call(0, 10, prompt: 1000, output: 100, stop: "stop")]
        let once = XRay.receipt(start: t0, end: t0.addingTimeInterval(10), calls: helpers, tools: [], marks: [], power: power, machine: "ada")
        expect(abs((once.energy.first?.wattHours ?? 0) - 40 * 10 / 3600) < 0.0001, "overlapping helpers' energy counted once")
        equal(once.alongsideSeconds, 10, "and their shared time shown as alongside")

        // A meter from an older Tokenmeter that didn't say.
        equal(XRay.meterLabel(""), "metered parts", "an unknown meter")
        equal(XRay.meterLabel("chip"), "chip (CPU, GPU, Neural Engine)", "a Mac's chip")
        // Samples average to the meter most of them had.
        var a = MachineSample(time: t0, watts: 5); a.meter = "gpu"
        var b = MachineSample(time: t0, watts: 5); b.meter = "cpu+gpu"
        var c = MachineSample(time: t0, watts: 5); c.meter = "cpu+gpu"
        equal(MachineSample.average([a, b, c], at: t0).meter, "cpu+gpu", "the meter most samples had")
    }
}
