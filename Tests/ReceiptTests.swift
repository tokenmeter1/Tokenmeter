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

        // Another session ran on the machine for the last 5 s of the first request: that energy is shared, named,
        // and left out of this task's own.
        let other = XRay.Receipt.Activity(start: t0.addingTimeInterval(5), end: t0.addingTimeInterval(12), who: "codex's other session")
        let split = XRay.receipt(start: t0, end: t0.addingTimeInterval(50), calls: calls, tools: tools, marks: marks,
                                 power: power, machine: "ada", others: [other])
        expect(abs((split.energy.first?.wattHours ?? 0) - 40 * 24 / 3600) < 0.0001, "own energy leaves out the shared 5 s")
        expect(abs((split.energy.first?.sharedWattHours ?? 0) - 40 * 5 / 3600) < 0.0001, "the shared 5 s are shown apart")
        equal(split.energy.first?.sharedWith, ["codex's other session"], "named")
        expect(split.lines.first { $0.key == "energy" }?.text.contains("shared with codex's other session, not counted here") == true, "the energy line says so")
        equal(XRay.list(["a", "b", "c", "d", "e"]), "a, b and 3 more", "a long list of names")

        // Ten-second buckets: 100 J in each 10 s (10 W) with 4 W idle is 6 W above idle.
        let ticks = (0..<6).map { EnergyTicks.Tick(time: t0.timeIntervalSince1970 + Double($0) * 10, joules: 100, seconds: 10, meter: "chip") }
        expect(abs((EnergyTicks.energy(ticks, from: t0.addingTimeInterval(5), to: t0.addingTimeInterval(35), idle: 4) ?? 0) - 6 * 30) < 0.001,
               "a span's joules above idle from the buckets it covers")
        equal(EnergyTicks.energy(ticks, from: t0.addingTimeInterval(100), to: t0.addingTimeInterval(200), idle: 4), nil, "no buckets, no figure")
        var fine = power!
        fine.ticks = { _, _ in ticks }
        expect(fine.fine(from: t0, to: t0.addingTimeInterval(30)), "told from buckets")
        expect(abs((fine.energy(from: t0, to: t0.addingTimeInterval(30)) ?? -1)) < 0.0001, "10 W is under the 20 W idle: nothing above it")
        // The store: buckets close as time moves on, and are read back from the file.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ticks-\(UUID().uuidString).txt")
        let store = EnergyTicks(url: file)
        for second in stride(from: 0.0, to: 35, by: 2.5) {
            store.add(joules: 25, seconds: 2.5, at: t0.addingTimeInterval(second + 0.1), meter: "cpu+gpu")
        }
        let read = store.ticks(from: t0, to: t0.addingTimeInterval(40))
        equal(read.count, 4, "three closed buckets and the open one")
        equal(read.first?.joules, 100, "four readings in a bucket")
        equal(read.first?.meter, "cpu+gpu", "with the meter")
        Thread.sleep(forTimeInterval: 0.3)
        let again = EnergyTicks(url: file)
        equal(again.ticks(from: t0, to: t0.addingTimeInterval(40)).count, 3, "the closed buckets come back from the file")
        try? FileManager.default.removeItem(at: file)

        // The agent's own tools: answer sizes its reporter sent, for calls no proxy saw.
        var own = XRay.reporterCall(XRay.ToolRun(name: "bash", start: t0.addingTimeInterval(12), end: t0.addingTimeInterval(14), ok: true))
        own.reporter?.bytesOut = 18_000
        let sized = XRay.receipt(start: t0, end: t0.addingTimeInterval(50), calls: calls, tools: tools + [own], marks: marks,
                                 power: nil, machine: nil, ask: 120)
        equal(sized.reportedBack, 18_000, "the reported answer size")
        equal(sized.lines.first { $0.key == "bytes" }?.text,
              "200 B sent, 40.0 KB back in 1 call (proxy-observed); 18.0 KB of answers from 1 call no proxy saw (reporter-confirmed)", "both kinds of bytes")
        expect(sized.lines.first { $0.key == "tokens" }?.text.hasSuffix("your prompt 120 characters") == true, "the prompt's length")
        let parsed = AgentReport.parse(Data(#"{"v":2,"event":"tool_end","agent":"pi","session":"s","time":1800000000000,"tool":"read","callId":"c","ok":true,"resultBytes":512}"#.utf8))
        equal(parsed?.bytesOut, 512, "a reporter's answer size is kept")
        let asked = AgentReport.parse(Data(#"{"v":2,"event":"task_start","agent":"pi","session":"s","time":1800000000000,"askChars":40}"#.utf8))
        equal(asked.map { SavedReply($0).askChars } ?? nil, 40, "and the prompt's length, on the saved line")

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
