import Foundation

/// The Doctor's rules: each speaks up on the figures that show its problem, and stays quiet on a healthy machine.
extension Tests {
    static func doctor() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var stats = MachineStats(time: now)
        stats.info.cores = 8
        stats.cpu.percent = 30
        stats.memory = MachineStats.Memory(totalGB: 64, usedGB: 30, swapUsedGB: 0, pressure: 1)
        stats.thermals = MachineStats.Thermals(cpu: 60, gpu: 55, state: "nominal", throttling: false)
        var server = StatusReport.Server(id: "llama:8080", engine: "llama.cpp", model: "qwen3", host: "127.0.0.1", port: 8080, status: "online")
        server.activeRequests = 1
        server.generationTPS = 40

        func row(_ ago: Double, prompt: Int = 4000, cached: Int = 3000, speed: Double = 50, prefill: Double = 500) -> LoggedRequest {
            var row = LoggedRequest(server: "llama:8080", engine: "llama.cpp", model: "qwen3", requests: 1, prompt: prompt, cached: cached,
                                    output: 500, at: now.addingTimeInterval(-ago))
            row.tokensPerSecond = speed
            row.prefillMs = prefill
            return row
        }
        let week = (0..<40).map { row(7200 + Double($0) * 3600) }
        func kinds(_ input: Doctor.Input) -> [String] { Doctor.diagnose(input).map(\.kind) }

        // Healthy: the same speed, cache and prompts as all week.
        var healthy = Doctor.Input(stats: stats, servers: [server], rows: week + (0..<8).map { row(Double($0) * 300) }, now: now)
        equal(kinds(healthy), [], "a healthy machine has no findings")

        // Throttling, with the speed it costs.
        var hot = healthy
        hot.stats?.thermals = MachineStats.Thermals(cpu: 99, gpu: 92, state: "serious", throttling: true)
        hot.minutes = (0..<30).map { MachineSample(time: now.addingTimeInterval(-3600 + Double($0) * 60), tps: 50) }
        hot.recent = (0..<10).map { MachineSample(time: now.addingTimeInterval(-Double($0) * 5), tps: 30) }
        let heat = Doctor.diagnose(hot)
        equal(heat.map(\.kind), ["thermal"], "throttling is found")
        equal(heat.first?.severity, 2, "throttling slows things down now")
        expect(heat.first?.evidence.contains("30 tok/s now against 50 tok/s") == true, "the evidence gives the speed lost: \(heat.first?.evidence ?? "")")
        equal(heat.first?.fix, "Give it air: clear the vents, lift it off the desk or raise the fan speed.", "the fix is the advice's first sentence")
        hot.stats?.thermals = MachineStats.Thermals(cpu: 96, gpu: 60, state: "nominal", throttling: false)
        equal(Doctor.diagnose(hot).first?.severity, 1, "hot but not throttled is only worth knowing")

        // Memory.
        var swapping = healthy
        swapping.stats?.memory = MachineStats.Memory(totalGB: 64, usedGB: 61, swapUsedGB: 6, pressure: 2)
        equal(kinds(swapping), ["memory"], "nearly full and swapping is found")
        swapping.stats?.memory = MachineStats.Memory(totalGB: 64, usedGB: 30, swapUsedGB: 6, pressure: 1)
        equal(kinds(swapping), [], "old swap with plenty of memory free is not a problem")
        swapping.stats?.memory.pressure = 4
        equal(Doctor.diagnose(swapping).first?.severity, 3, "critical pressure is serious")

        // A full graphics card.
        var card = healthy
        card.stats?.gpu = MachineStats.GPU(percent: 90, memoryUsedGB: 23.9, memoryTotalGB: 24)
        equal(kinds(card), ["gpuMemory"], "a full graphics card is found")
        card.stats?.gpu = MachineStats.GPU(percent: 90, memoryUsedGB: 18, memoryTotalGB: 24)
        equal(kinds(card), [], "a card with room is fine")

        // Something else on the processor.
        var busy = healthy
        busy.stats?.cpu.percent = 95
        busy.stats?.processes = [MachineStats.Process(pid: 1, name: "llama-server", port: 8080, server: "llama:8080", cpu: 120, memoryGB: 20)]
        equal(kinds(busy), ["busy"], "a processor busy with something else is found")
        busy.stats?.processes?[0].cpu = 700
        equal(kinds(busy), [], "a processor busy with the model itself is not")

        // A queue, a full context and a poor draft model, on the server itself.
        var queued = healthy
        queued.servers[0].deferredRequests = 3
        queued.servers[0].slots = 1
        queued.servers[0].contextUsedFraction = 0.95
        var extras = EngineExtras()
        extras.draftAcceptance = 0.2
        queued.servers[0].extras = extras
        equal(kinds(queued), ["queue", "context", "draft"], "the server's own troubles, the most serious first")
        expect(Doctor.diagnose(queued).first?.evidence.contains("3 requests are waiting behind 1 being answered (1 slot)") == true, "the queue is counted")
        queued.servers[0].status = "offline"
        equal(kinds(queued), [], "a server that is down has no live findings")

        // The cache stopped helping.
        healthy.rows = week + (0..<8).map { row(Double($0) * 300, cached: 200) }
        let cache = Doctor.diagnose(healthy)
        equal(cache.map(\.kind), ["cache"], "a cache that stopped helping is found, and not also called longer prompts")
        expect(cache.first?.evidence.contains("5%") == true && cache.first?.evidence.contains("75%") == true, "with both shares: \(cache.first?.evidence ?? "")")
        equal(cache.first?.subject, "qwen3", "and the model it is about")

        // Prompts got longer.
        healthy.rows = week + (0..<8).map { row(Double($0) * 300, prompt: 40_000, cached: 30_000, prefill: 5000) }
        equal(kinds(healthy), ["prompts"], "longer prompts are found")

        // The model writes slower, with and without a machine cause.
        healthy.rows = week + (0..<8).map { row(Double($0) * 300, speed: 20) }
        let slow = Doctor.diagnose(healthy)
        equal(slow.map(\.kind), ["slower"], "a slower model is found")
        expect(slow.first?.advice.hasPrefix("Check the load") == true, "with a healthy machine, the load is the suspect")
        var both = healthy
        both.stats?.thermals.throttling = true
        expect(Doctor.diagnose(both).last?.advice.hasPrefix("Fix the machine findings") == true, "with a hot machine, that comes first")

        // Too little to compare.
        healthy.rows = week.prefix(10) + (0..<8).map { row(Double($0) * 300, speed: 20) }
        equal(kinds(healthy), [], "too short a history gives no comparison")
        healthy.rows = week + (0..<3).map { row(Double($0) * 300, speed: 20) }
        equal(kinds(healthy), [], "too few requests lately give none either")

        // Gizmo can say it.
        var context = GizmoPersonality.Context()
        context.problem = PlacedFinding(finding: heat[0], machine: "studio").sentence
        context.fix = heat[0].fix
        for mode in GizmoPersonality.HumorMode.allCases {
            let line = GizmoPersonality.line(for: .diagnosis, mode: mode, context: context, recent: [])
            expect(line?.text.localizedCaseInsensitiveContains("slowing down to cool off on studio") == true, "\(mode.rawValue) Gizmo names the problem: \(line?.text ?? "nothing")")
        }
        equal(GizmoPersonality.line(for: .diagnosis, mode: .sarcastic, context: GizmoPersonality.Context(), recent: [])?.text, nil,
              "with nothing found, Gizmo has no diagnosis to give")
    }
}
