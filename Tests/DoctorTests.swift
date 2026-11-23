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

        // Each graphics card: what its driver says holds it back, its slot and its memory errors.
        var cards = healthy
        let quiet = MachineStats.GPUCard(name: "NVIDIA GeForce RTX 4090", vendor: "NVIDIA", percent: 95, temperature: 70, watts: 440,
                                         powerLimitWatts: 450, powerDefaultWatts: 450, slowdownTemperature: 84, held: ["power"],
                                         link: .init(generation: 1, width: 16, maxGeneration: 4, maxWidth: 16),
                                         memoryErrorsCorrected: 0, memoryErrorsUncorrected: 0)
        cards.stats?.gpus = [quiet]
        equal(kinds(cards), [], "a card at the power limit it shipped with, on an idle link generation, is fine")
        var lowered = quiet
        lowered.powerLimitWatts = 300
        cards.stats?.gpus = [lowered]
        let capped = Doctor.diagnose(cards)
        equal(capped.map(\.kind), ["gpuPower"], "a lowered power limit that holds the card is found")
        equal(capped.first?.severity, 1, "and is only worth knowing")
        expect(capped.first?.advice.contains("nvidia-smi -pl 450") == true, "the advice names the card's own limit: \(capped.first?.advice ?? "")")
        lowered.held = []
        cards.stats?.gpus = [lowered]
        equal(kinds(cards), [], "a lowered limit the card isn't reaching says nothing")
        var warm = quiet
        warm.held = ["heat"]; warm.temperature = 85
        cards.stats?.gpus = [warm]
        let slowed = Doctor.diagnose(cards)
        equal(slowed.map(\.kind), ["thermal"], "a card that says it is slowed for heat is found below the hot mark")
        expect(slowed.first?.evidence.contains("85 °C (it slows down at 84 °C)") == true, "with its temperature and its limit: \(slowed.first?.evidence ?? "")")
        cards.stats?.thermals.gpu = 95
        equal(kinds(cards), ["thermal"], "heat is said once when the temperatures say it too")
        cards.stats?.thermals.gpu = 55
        var braked = quiet
        braked.held = ["brake"]
        var narrow = quiet
        narrow.name = "NVIDIA GeForce RTX 3090"; narrow.held = []
        narrow.link = .init(generation: 3, width: 4, maxGeneration: 3, maxWidth: 16)
        narrow.memoryErrorsUncorrected = 2; narrow.memoryErrorsCorrected = 5
        cards.stats?.gpus = [braked, narrow]
        let pair = Doctor.diagnose(cards)
        equal(pair.map(\.kind), ["gpuPower", "gpuErrors", "gpuSlot"], "the power brake, memory errors and a narrow slot, most serious first")
        equal(pair.map(\.id), ["gpuPower-brake:0", "gpuErrors:1", "gpuSlot:1"], "each finding says which card")
        equal(pair.last?.evidence, "NVIDIA GeForce RTX 3090 is connected at PCIe 3.0 x4 where x16 fits.", "the slot in words")
        equal(pair.last?.subject, "NVIDIA GeForce RTX 3090", "and the card it is about")
        equal(narrow.link?.share, 0.25, "four lanes of sixteen carry a quarter")
        equal(quiet.link?.isReduced, true, "an idle generation shows as reduced on the page")
        equal(MachineStats.GPUCard.heldWords("power"), "its power limit", "reasons in words")

        // The same figures in words, for the Servers page.
        var worded = healthy
        worded.stats?.gpus = [lowered, narrow]
        let facts = worded.stats?.cardFacts ?? []
        equal(facts.map(\.name), ["NVIDIA GeForce RTX 4090", "NVIDIA GeForce RTX 3090"], "a block for each card")
        equal(facts.first?.status?.value, "Nothing holds it back", "a card its driver says is free")
        equal(facts.first?.figures.first { $0.title == "Power Limit" }?.value, "300 W of 450 W", "a lowered limit against the card's own")
        equal(facts.first?.figures.first { $0.title == "Slot" }?.value, "PCIe 1.0 x16 of 4.0 x16", "an idle generation against the full one")
        equal(facts.first?.figures.first { $0.title == "Slot" }?.tone, "", "which is no warning")
        equal(facts.last?.figures.first { $0.title == "Slot" }?.value, "PCIe 3.0 x4 of x16", "fewer lanes than fit")
        equal(facts.last?.figures.first { $0.title == "Slot" }?.tone, "warn", "which is one")
        equal(facts.last?.figures.first { $0.title == "Memory Errors" }?.value, "2 not corrected, 5 corrected", "memory errors in words")
        expect(facts.first?.figures.contains { $0.title == "Clock" } == false, "no clock where the card gives none")
        lowered.held = ["power"]
        equal(lowered.status?.value, "At a lowered power limit", "held at a limit someone lowered")
        equal(quiet.status?.tone, "", "at the limit it shipped with is no warning")
        equal(MachineFact.rate(1500), "1.5 GB/s", "rates in words")
        equal(MachineFact.rate(0.4), "400 KB/s", "small rates in words")
        equal(MachineStats(time: now).cardFacts, [], "a machine with no cards has none")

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
