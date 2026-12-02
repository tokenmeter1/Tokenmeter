import Foundation

/// The campus scene: where everything stands, which parts of a building may be drawn, and what the labels say.
extension Tests {
    static func campusScene() {
        let now = Date()
        func card(_ engine: String, model: String = "qwen3", port: Int = 8080, status: String = "online",
                  tps: Double? = nil, active: Int? = nil, waiting: Int? = nil, slots: Int? = nil,
                  memory: Double? = nil) -> StatusReport.Server {
            var card = StatusReport.Server(id: "\(engine):\(port):\(model)", engine: engine, model: model,
                                           host: "127.0.0.1", port: port, status: status)
            card.generationTPS = tps; card.activeRequests = active; card.deferredRequests = waiting
            card.slots = slots; card.memoryUsedGB = memory
            return card
        }
        func campus(_ reports: [(id: String, report: StatusReport, online: Bool)]) -> CampusState {
            var state = CampusState(at: now)
            for (index, entry) in reports.enumerated() {
                state.plots.append(Facility.plot(entry.report, id: entry.id, remote: index > 0, online: entry.online, now: now))
                state.facilities += Facility.facilities(entry.report, machineID: entry.id, now: now)
            }
            return state
        }
        func report(_ host: String, _ cards: [StatusReport.Server], doctor: [DoctorFinding] = []) -> StatusReport {
            var report = StatusReport(host: host, time: now)
            report.servers = cards
            report.system.memoryTotalGB = 64
            report.system.memoryAvailableGB = 32
            report.system.gpuPercent = 40
            if !doctor.isEmpty { report.doctor = doctor }
            return report
        }

        // MARK: Everything reported: desks, a queue, a stream and a caption with the real numbers.
        let busy = CampusScene.of(campus([("here", report("forge", [card("llama.cpp", tps: 48, active: 2, waiting: 3, slots: 4)]), true)]))
        equal(busy.plots.count, 1, "one machine, one plot")
        equal(busy.buildings.count, 1, "one engine, one building")
        let full = busy.buildings[0]
        equal(full.mode, "full", "the room can be drawn in full")
        equal(full.desks, 4, "four desks")
        equal(full.busy, 2, "two of them taken")
        equal(full.queue, 3, "three parcels at the gate")
        expect(full.streamDots > 0 && full.streamSpeed > 0, "and a stream of tokens leaving")
        equal(full.tone, "amber", "a building with a queue at its door is amber")
        equal(full.art, "desks", "an engine that counts its requests is a platform of workstations")
        equal(full.line, "llama.cpp · 2/4 busy · 3 waiting · 48 tok/s", "its label says the same in short")
        expect(full.entryFront && !full.labelBelow, "it stands behind the road, its door facing us and its label above")
        equal(full.path.first, full.entry, "the tokens leave by the door")
        equal(full.path.last?.x, busy.plots[0].x + busy.plots[0].width, "and run along the road to the plot's edge")
        let quiet = CampusScene.of(campus([("here", report("forge", [card("llama.cpp", tps: 48, active: 2, waiting: 0, slots: 4)]), true)])).buildings[0]
        equal(quiet.tone, "violet", "a building answering a request with nobody waiting is violet")

        // MARK: Prompts coming in: pink dots on the parcels' side of the road, only while there is work.
        equal(full.inflow, 0, "an engine that doesn't report its prompt speed reads nothing measured")
        equal(full.inflowDots, 12, "but its 2 running and 3 waiting requests still bring data in, as a trickle")
        equal(full.inflowSpeed, 0.9, "at an easy pace")
        var writing = card("oMLX", port: 8000, tps: 165, active: 1, slots: 1)
        writing.promptTPS = 0
        let omlx = CampusScene.of(campus([("here", report("studio", [writing]), true)])).buildings[0]
        equal(omlx.inflowDots, 5, "oMLX's prefill speed is 0 while it writes, yet its one request still shows data coming in")
        let coreOnly = CampusScene.of(campus([("here", report("forge", [card("Kapitsa", port: 8000, tps: 39.5)]), true)])).buildings[0]
        equal(coreOnly.inflowDots, 5, "an engine that counts no requests takes data in while it writes")
        var reading = card("llama.cpp", tps: 48, active: 2, waiting: 3, slots: 4)
        reading.promptTPS = 900
        let readingScene = CampusScene.of(campus([("here", report("forge", [reading]), true)]))
        let inbound = readingScene.buildings[0]
        equal(inbound.inflow, 900, "the prompt tokens read a second come in")
        expect(inbound.inflowDots > 0 && inbound.inflowSpeed > 0, "as pink dots moving")
        equal(inbound.inflowDots, CampusScene.dots(900), "on the same scale as the stream going out")
        equal(inbound.inPath.last, CampusScene.Spot(x: inbound.entry.x - 0.26, y: inbound.entry.y), "they end at the door")
        expect((inbound.inPath.first?.x ?? 0) < readingScene.plots[0].x, "they come from off the machine's far end")
        expect(inbound.inPath.first?.x ?? 0 < inbound.path.last?.x ?? 0, "the other end from where the tokens leave")
        expect(inbound.inPath[1].y < inbound.lane, "on the waiting parcels' side of the lane, clear of the stream")
        var idle = card("llama.cpp", tps: 0, active: 0, waiting: 0, slots: 4)
        idle.promptTPS = 900
        equal(CampusScene.of(campus([("here", report("forge", [idle]), true)])).buildings[0].inflowDots, 0,
              "llama.cpp's average prompt speed stays up when it is quiet, so nothing comes in with no requests")
        expect(CampusScene.legendItems.contains { $0.tone == "pink" }, "the legend says what pink is")
        equal(RoomPalette.color("pink"), RoomPalette.pink, "and pink is a tone the painters know")
        let view = CampusProjection(scene: readingScene, width: 900, height: 600)
        var withPink = CampusPainter(scene: readingScene, view: view, clock: 1)
        var still = readingScene
        still.buildings[0].inflowDots = 0
        var withoutPink = CampusPainter(scene: still, view: view, clock: 1)
        equal(withPink.paint().count - withoutPink.paint().count, 1 + 2 * inbound.inflowDots,
              "the painter draws the pink lane and a glow and a dot for each one")
        equal(full.caption, "2 of 4 desks busy · 3 waiting · 48 tok/s", "the caption says what it is doing")
        expect(busy.moving, "something is happening, so the painter animates")
        expect(busy.busy, "and at its full pace, because work is in flight")
        expect(full.x > busy.plots[0].x && full.x < busy.plots[0].x + busy.plots[0].width, "the building stands on its plot")
        expect(full.y > busy.plots[0].y && full.y < busy.plots[0].y + busy.plots[0].depth, "well inside it")

        // MARK: An engine that reports no limit has no desks, and one that reports no activity says so.
        let vllm = CampusScene.of(campus([("here", report("forge", [card("vLLM", port: 8000, tps: 20, active: 1)]), true)])).buildings[0]
        equal(vllm.desks, 1, "vLLM never says how many it serves at once, so there is a workstation for the request it has")
        equal(vllm.busy, 1, "and it is lit")
        expect(!vllm.limitKnown, "with the limit marked as not known")
        equal(vllm.line, "vLLM · 1 running · 20 tok/s", "so the label counts requests, not desks")
        equal(vllm.queue, -1, "and nothing is claimed about a queue it didn't report")
        equal(vllm.caption, "1 request being answered · 20 tok/s", "the caption says what it does know")
        let ollama = CampusScene.of(campus([("here", report("forge", [card("Ollama", port: 11434, memory: 7.5)]), true)])).buildings[0]
        equal(ollama.mode, "loaded", "Ollama can only show what it holds")
        expect(ollama.activityUnknown, "so the building says the activity isn't reported")
        equal(ollama.desks, 0, "with no desks")
        equal(ollama.streamDots, 0, "and no stream")
        equal(ollama.tone, "grey", "neither busy nor quiet can be claimed, so its dot is grey")
        equal(ollama.art, "windows", "it is a building with lit windows and no workstations")
        equal(ollama.line, "Ollama · Loaded · activity not visible", "and its label says why")
        let speedOnly = CampusScene.of(campus([("here", report("forge", [card("Kapitsa", port: 8000, tps: 39.5)]), true)])).buildings[0]
        equal(speedOnly.art, "core", "an engine that reports its speed but not its requests is a lit core")
        equal(speedOnly.line, "Kapitsa · 40 tok/s · requests not reported", "and says which part is missing")
        equal(ollama.caption, "Loaded · activity not reported", "and it says as much")

        // MARK: A building that isn't answering stays on the campus, grey, and says when it was last seen.
        let dark = CampusScene.of(campus([("here", report("forge", [card("llama.cpp", status: "offline")]), true)])).buildings[0]
        equal(dark.tone, "grey", "a building that isn't running is grey")
        equal(dark.state, "dark", "and dark")
        equal(dark.caption, "Not running", "with nothing claimed about it")
        equal(dark.art, "dark", "it is drawn as an outline")
        equal(dark.path.count, 3, "its road is still there")
        expect(dark.lit < 0.2, "its windows are nearly out")
        let loading = CampusScene.of(campus([("here", report("forge", [card("llama.cpp", status: "loading")]), true)])).buildings[0]
        equal(loading.tone, "blue", "a model being loaded is blue")
        expect(loading.badges.contains("Loading"), "with a chip above the roof")
        equal(loading.art, "gauge", "it is a building with a gauge filling")
        equal(loading.line, "llama.cpp · Loading the model", "and says so")

        // MARK: The machine itself: every plot has its tower, with the load on its wall and a fan on its roof.
        let ground = busy.plots[0]
        expect(ground.tower.h > 3 && ground.tower.w > 1, "the plot has a tower")
        expect(abs(ground.load - 0.4) < 0.001, "its bars are the machine's load")
        expect(!ground.hot && ground.chip.isEmpty, "a machine that isn't throttling has no heat and no chip")
        expect(abs(ground.fan - (CampusScene.fanSlowest + (CampusScene.fanFastest - CampusScene.fanSlowest) * 0.4)) < 0.001,
               "with a model up, its fan turns with the GPU load")
        equal(CampusScene.fan(load: 0, running: true, hot: false), CampusScene.fanSlowest, "at its slowest at 0%")
        equal(CampusScene.fan(load: 1, running: true, hot: false), CampusScene.fanFastest, "and its fastest at 100%")
        equal(CampusScene.fanFastest, 2 * 3.2, "which is twice the fan's old top speed")
        equal(CampusScene.fan(load: 0.9, running: false, hot: false), CampusScene.fanSlowest,
              "a machine with no model running keeps its fan at the slowest, whatever the GPU does")
        equal(CampusScene.fan(load: -1, running: true, hot: false), CampusScene.fanSlowest, "and so does one that doesn't report its load")
        equal(CampusScene.fan(load: 0.2, running: true, hot: true), CampusScene.fanFastest, "a machine cooling off races its fan")
        equal(ground.title, "FORGE", "the plot is named in capitals")
        expect(ground.sub.hasPrefix("This machine"), "and says it is this machine")
        expect(ground.roads.count >= 2, "a road across the plot and one up its side")
        expect(!ground.trees.isEmpty && !ground.lamps.isEmpty, "with trees and lamps on the ground left over")
        let standing = busy.buildings.map(\.block) + [ground.tower]
        expect(ground.trees.allSatisfy { tree in !standing.contains { $0.holds(tree, pad: 0.1) } }, "no tree stands in a building")
        expect(ground.trees.allSatisfy { tree in
            !ground.roads.contains { tree.x > $0.x && tree.x < $0.x + $0.w && tree.y > $0.y && tree.y < $0.y + $0.d }
        }, "or on a road")
        expect(!full.block.holds(ground.tower.middle, pad: 0), "and the tower stands clear of the building")

        // MARK: Trees: one for every 8 GB of the machine's memory, a part of 8 GB counting as a whole tree.
        equal(CampusScene.trees(memoryGB: 8), 1, "8 GB is one tree")
        equal(CampusScene.trees(memoryGB: 12), 2, "12 GB is two")
        equal(CampusScene.trees(memoryGB: 16), 2, "16 GB is two")
        equal(CampusScene.trees(memoryGB: 15.6), 2, "a 16 GB machine that reports a hair under is still two")
        equal(CampusScene.trees(memoryGB: 4), 1, "a small machine still gets one")
        equal(CampusScene.trees(memoryGB: 512), 64, "512 GB is 64")
        equal(CampusScene.trees(memoryGB: 4096), CampusScene.mostTrees, "and no plot holds more than 1 TB's worth")
        equal(CampusScene.trees(memoryGB: nil), nil, "a machine that doesn't say keeps the rendering's few trees")
        equal(ground.trees.count, 8, "this machine's 64 GB is eight trees")
        func memory(_ gb: Double) -> CampusScene {
            var forge = report("forge", [card("llama.cpp", tps: 48, active: 2, waiting: 3, slots: 4)])
            forge.system.memoryTotalGB = gb
            forge.system.memoryAvailableGB = gb / 2
            return CampusScene.of(campus([("here", forge, true)]))
        }
        for gb in [8.0, 12, 16, 24, 96, 192, 512, 1024, 2048] {
            let scene = memory(gb), plot = scene.plots[0]
            let want = CampusScene.trees(memoryGB: gb) ?? 0
            equal(plot.trees.count, want, "\(Int(gb)) GB plants \(want) trees")
            let standing = scene.buildings.map(\.block) + [plot.tower]
            expect(plot.trees.allSatisfy { tree in !standing.contains { $0.holds(tree, pad: 0.2) } }, "\(Int(gb)) GB: none in a building")
            expect(plot.trees.allSatisfy { tree in
                !plot.roads.contains { tree.x > $0.x && tree.x < $0.x + $0.w && tree.y > $0.y && tree.y < $0.y + $0.d }
            }, "\(Int(gb)) GB: none on a road")
            expect(plot.trees.allSatisfy { $0.x > plot.x && $0.x < plot.x + plot.width && $0.y > plot.y && $0.y < plot.y + plot.depth },
                   "\(Int(gb)) GB: all on the plot")
            let apart = plot.trees.enumerated().allSatisfy { index, tree in
                plot.trees.dropFirst(index + 1).allSatisfy { hypot($0.x - tree.x, $0.y - tree.y) > 0.5 }
            }
            expect(apart, "\(Int(gb)) GB: no two trees on top of each other")
        }
        equal(memory(16).plots[0].depth, memory(8).plots[0].depth, "a few trees fit on the ground the plot has")
        expect(memory(512).plots[0].depth > memory(16).plots[0].depth, "a very big machine's plot grows a grove along its front")
        equal(memory(512).buildings.map(\.block), memory(16).buildings.map(\.block), "without moving its buildings")
        equal(memory(2048).plots[0].trees.count, memory(1024).plots[0].trees.count, "past 1 TB the grove stops growing")
        // MARK: Fan towers: one per graphics card, each with its own card's load and fan.
        equal(ground.towers.count, 1, "a machine that doesn't list its cards has the one tower")
        equal(ground.towers[0].block, ground.tower, "which is the machine's tower")
        func gpus(_ cards: [MachineStats.GPUCard], behind: Bool = false) -> CampusScene {
            var rig = report("rig", [card("llama.cpp", tps: 48, active: 1, slots: 2), card("vLLM", model: "gemma", port: 8001, tps: 30, active: 1, slots: 4)])
            var stats = MachineStats(time: now)
            stats.memory.totalGB = 64
            stats.gpus = cards
            rig.machine = stats
            let first = report("forge", [card("llama.cpp", tps: 10, active: 1, slots: 2)])
            return CampusScene.of(campus(behind ? [("here", first, true), ("rig.local", rig, true)] : [("here", rig, true)]))
        }
        let mixed = [MachineStats.GPUCard(name: "NVIDIA GeForce RTX 4090", vendor: "NVIDIA", percent: 80),
                     MachineStats.GPUCard(name: "NVIDIA GeForce RTX 4090", vendor: "NVIDIA", percent: 10),
                     MachineStats.GPUCard(name: "AMD Radeon PRO W7900", vendor: "AMD", percent: nil)]
        for behind in [false, true] {
            let scene = gpus(mixed, behind: behind), rig = scene.plots[behind ? 1 : 0]
            let place = behind ? "behind" : "in front"
            equal(rig.towers.count, 3, "\(place): three cards, three fan towers")
            equal(rig.towers.map(\.vendor), ["NVIDIA", "NVIDIA", "AMD"], "\(place): NVIDIA and AMD side by side")
            equal(rig.towers.map(\.load), [0.8, 0.1, -1], "\(place): each tower's bars are its own card's load")
            expect(rig.towers[0].fan > rig.towers[1].fan, "\(place): the busier card's fan turns faster")
            equal(rig.towers[1].fan, CampusScene.fan(load: 0.1, running: true, hot: false), "\(place): each fan follows its card")
            equal(rig.towers[2].fan, CampusScene.fanSlowest, "\(place): a card that doesn't say keeps its fan slow")
            equal(rig.tower, rig.towers[0].block, "\(place): the first is the machine's tower")
            let blocks = rig.towers.map(\.block)
            let apart = blocks.enumerated().allSatisfy { index, block in
                blocks.dropFirst(index + 1).allSatisfy { $0.x >= block.x + block.w }
            }
            expect(apart, "\(place): the towers stand side by side")
            let buildings = scene.buildings.filter { $0.plot == rig.id }.map(\.block)
            expect(blocks.allSatisfy { tower in
                !buildings.contains { $0.x < tower.x + tower.w && tower.x < $0.x + $0.w && $0.y < tower.y + tower.d && tower.y < $0.y + $0.d }
            }, "\(place): no tower stands in a building")
            expect(blocks.allSatisfy { $0.x >= rig.x && $0.x + $0.w <= rig.x + rig.width }, "\(place): all on the plot")
            expect(rig.trees.allSatisfy { tree in !blocks.contains { $0.holds(tree, pad: 0.2) } }, "\(place): no tree in a tower")
            equal(rig.meters.prefix(3).map(\.name), ["NVIDIA GPU 1", "NVIDIA GPU 2", "AMD GPU 3"], "\(place): the hover has a row per card")
            equal(rig.meters[2].known, false, "\(place): the AMD card that doesn't report its load reads —")
        }
        equal(gpus(Array(repeating: mixed[0], count: 12)).plots[0].towers.count, CampusScene.mostTowers, "no more than eight towers")
        equal(gpus([mixed[0]]).plots[0].towers.count, 1, "one card is one tower")
        equal(gpus([mixed[0]]).plots[0].towers[0].name, "NVIDIA GeForce RTX 4090", "named after its card")
        let frame = RoomFrame(CampusState(at: now, plots: [Facility.plot({ var r = report("rig", []); var m = MachineStats(time: now); m.gpus = mixed; r.machine = m; return r }(), id: "here", remote: false)]))
        equal(RoomReplay.state(frame).plots[0].gpus?.map(\.percent), [80, 10, nil], "a replayed moment keeps each card's load")

        // MARK: The power yard: a solar panel per processor core, a wind turbine per few GPU cores.
        func yard(cores: Int, kinds: [String]? = nil, groups: [MachineStats.CoreGroup]? = nil, cards: [MachineStats.GPUCard]? = nil,
                  gpuCores: Int? = nil, behind: Bool = false, online: Bool = true) -> (scene: CampusScene, plot: CampusScene.Plot) {
            var rig = report("rig", [card("llama.cpp", tps: 48, active: 1, slots: 2), card("vLLM", model: "gemma", port: 8001, tps: 30, active: 1, slots: 4)])
            var stats = MachineStats(time: now)
            stats.memory.totalGB = 64
            stats.cpu.cores = (0..<cores).map { Double($0 % 10) * 10 }
            stats.cpu.kinds = kinds
            stats.info.coreGroups = groups
            stats.info.gpuCores = gpuCores
            stats.gpus = cards
            rig.machine = stats
            let first = report("forge", [card("llama.cpp", tps: 10, active: 1, slots: 2)])
            let scene = CampusScene.of(campus(behind ? [("here", first, true), ("rig.local", rig, online)] : [("here", rig, online)]))
            return (scene, scene.plots[behind ? 1 : 0])
        }
        let plain = yard(cores: 16).plot
        equal(plain.panels.count, 16, "sixteen cores, sixteen panels")
        equal(plain.panels.map { $0.cells.count }, Array(repeating: 1, count: 16), "each one core")
        equal(plain.panels[3].cells, [0.3], "lit with its own core's load")
        equal(plain.panels[3].title, "Core 3 · 30%", "and its hover names it")
        equal(Set(plain.panels.map(\.y)).count, 4, "in rows of four, front to back")
        equal(plain.turbines.count, 0, "no GPU cores reported, no turbines")
        let bare = yard(cores: 16).scene.plots[0]
        let noYard = CampusScene.of(campus([("here", report("forge", [card("llama.cpp", tps: 48, active: 1, slots: 2)]), true)])).plots[0]
        expect(noYard.panels.isEmpty && noYard.turbines.isEmpty && noYard.tags.isEmpty, "a machine that sends no machine stats has no yard")
        expect(bare.depth > noYard.depth, "the yard is ground added along the plot's front edge")
        let rigBuildings = yard(cores: 16).scene.buildings.map(\.block)
        expect(plain.panels.allSatisfy { panel in rigBuildings.allSatisfy { panel.y > $0.y + $0.d } }, "in front of every building")
        expect(plain.panels.allSatisfy { $0.x >= plain.x && $0.x + $0.w <= plain.x + plain.width && $0.y + $0.d <= plain.y + plain.depth },
               "all on the plot")
        expect(plain.trees.allSatisfy { tree in !plain.panels.contains { tree.x > $0.x - 0.2 && tree.x < $0.x + $0.w + 0.2 && tree.y > $0.y - 0.2 && tree.y < $0.y + $0.d + 0.2 } },
               "and no tree grows on a panel")

        // A Mac: performance cores first, as big blue panels, then the efficiency cores as small green ones.
        let mac = yard(cores: 16, kinds: Array(repeating: "E", count: 4) + Array(repeating: "P", count: 12), gpuCores: 40).plot
        equal(mac.panels.map(\.kind), Array(repeating: "P", count: 12) + Array(repeating: "E", count: 4), "P cores, then E cores")
        expect(mac.panels[12].w < mac.panels[0].w, "an E panel is smaller")
        equal(mac.tags.map(\.text).prefix(2), ["P cores", "E cores"], "each group named on the ground")
        equal(mac.turbines.count, 5, "40 GPU cores, a turbine for each 8")
        expect(mac.turbines.allSatisfy { $0.title.hasPrefix("GPU") }, "named after the GPU")
        expect(mac.turbines[4].sub.contains("GPU cores 33–40"), "the last turbine's cores")
        equal(Set(mac.turbines.map(\.spin)).count, 1, "a GPU's turbines turn together")
        let lastPanel = mac.panels.map { $0.x + $0.w }.max() ?? 0, frontPanel = mac.panels.map { $0.y + $0.d }.max() ?? 0
        expect(mac.turbines.allSatisfy { $0.x > lastPanel || $0.y > frontPanel + 1 }, "the wind farm stands past the solar field, or in a row in front of it")

        // The yard is laid in rows to fit beside the buildings, rather than one long row stretching the plot out to
        // one side.
        let studio = yard(cores: 32, kinds: Array(repeating: "E", count: 8) + Array(repeating: "P", count: 24), gpuCores: 80).plot
        let parts = studio.panels.map { CampusScene.Block(x: $0.x, y: $0.y, w: $0.w, d: $0.d, h: 0) }
            + studio.turbines.map { CampusScene.Block(x: $0.x - 0.3, y: $0.y - 0.3, w: 0.6, d: 0.6, h: 0) }
        expect(parts.allSatisfy { $0.x >= studio.x && $0.x + $0.w <= studio.x + studio.width && $0.y + $0.d <= studio.y + studio.depth },
               "every row on the plot")
        let rowed = CampusScene.shelve([CampusScene.YardSection(width: 4, depth: 2, gap: 0.5), CampusScene.YardSection(width: 4, depth: 2, gap: 0.5),
                                        CampusScene.YardSection(width: 4, depth: 1, gap: 0.5)], bare: 5.5, band: nil, ground: 6)
        let oneRow: Double = 14.2 * 8.9 // 0.6 + three sections of 4 + two gaps of 0.5 + 0.6, by 6 + 2 + 0.9
        let rowedArea: Double = rowed.width * (6 + rowed.depth)
        expect(rowedArea < oneRow && Set(rowed.placed.map(\.y)).count > 1, "rows when they leave a smaller plot")
        let laidOut = rowed.placed.map { CampusScene.Block(x: $0.x, y: $0.y, w: $0.section.width, d: $0.section.depth, h: 0) }
        let apart = laidOut.enumerated().allSatisfy { index, one in
            laidOut.dropFirst(index + 1).allSatisfy { other in
                one.x + one.w <= other.x || other.x + other.w <= one.x || one.y + one.d <= other.y || other.y + other.d <= one.y
            }
        }
        expect(apart, "no part of the yard stands on another")
        let single = CampusScene.shelve([CampusScene.YardSection(width: 2, depth: 2, gap: 0.5), CampusScene.YardSection(width: 2, depth: 2, gap: 0.5)],
                                        bare: 8, band: nil, ground: 6)
        equal(Set(single.placed.map(\.y)), [0], "a yard that fits beside the buildings stays one row")
        equal(single.width, 8, "and leaves the plot as wide as its buildings")
        let stepped = CampusScene.shelve([CampusScene.YardSection(width: 3, depth: 2, gap: 0.5), CampusScene.YardSection(width: 3, depth: 2, gap: 0.5)],
                                         bare: 5.5, band: (1.0, 2.5), ground: 6)
        expect(stepped.placed.allSatisfy { $0.x >= 2.5 || $0.x + $0.section.width <= 1.0 }, "every row steps over the road to the front edge")

        // An X3D chip: the chiplet on the 3D V-Cache raised on its cache, with a battery beside it.
        let x3d = yard(cores: 32, groups: [MachineStats.CoreGroup(name: "CCD 0", kind: "V", cacheMB: 96, cores: (0..<8).map { [$0, $0 + 16] }),
                                           MachineStats.CoreGroup(name: "CCD 1", kind: "", cacheMB: 32, cores: (8..<16).map { [$0, $0 + 16] })]).plot
        equal(x3d.panels.count, 16, "two threads a core: a panel per physical core")
        equal(x3d.panels.map(\.kind), Array(repeating: "V", count: 8) + Array(repeating: "", count: 8), "eight on the cache")
        equal(x3d.panels[2].cells, [0.5], "a core is as busy as its two threads on average (20% and 80%)")
        equal(x3d.caches.map(\.label), ["96 MB"], "one cache battery, with its size")
        equal(x3d.tags.map(\.text), ["CCD 0 · 3D V-Cache", "CCD 1"], "each chiplet named")
        equal(x3d.tags[0].tone, "pink", "the cache's in pink")
        expect(x3d.panels[0].sub.contains("3D V-Cache") && x3d.panels[0].sub.contains("96 MB"), "the hover says it is on the cache")
        let battery = x3d.caches[0].block
        expect(x3d.panels.prefix(8).allSatisfy { $0.x + $0.w < battery.x } && x3d.panels.suffix(8).allSatisfy { $0.x > battery.x + battery.w },
               "the battery stands between the two chiplets")
        expect(x3d.meters[0].name == "CPU" && x3d.meters[0].detail.contains("8 on 3D V-Cache"), "the machine's hover counts the cores on the cache")

        // A big server: four cores to a panel, each core still its own cell.
        let server = yard(cores: 128).plot
        equal(server.panels.count, 32, "128 cores, 32 panels")
        expect(server.panels.allSatisfy { $0.cells.count == 4 }, "of four cells each")
        equal(server.panels[0].cells, [0, 0.1, 0.2, 0.3], "each cell its own core")
        equal(server.panels[0].title, "Cores 0–3 · 15% on average", "the hover gives the range")
        expect(server.tags.contains { $0.text == "1 panel = 4 cores" || $0.second == "1 panel = 4 cores" }, "and the ground says so")
        equal(CampusScene.coresPerPanel(63), 1, "up to 63 cores, a panel each")
        equal(CampusScene.coresPerPanel(512), 16, "a huge machine, sixteen to a panel")

        // GPUs: each card its own farm, NVIDIA and AMD side by side.
        let mixedCards = [MachineStats.GPUCard(name: "NVIDIA GeForce RTX 4090", vendor: "NVIDIA", percent: 92, cores: 128, coreKind: "SM"),
                          MachineStats.GPUCard(name: "AMD Radeon RX 7900 XTX", vendor: "AMD", percent: 18, cores: 96, coreKind: "CU")]
        let both = yard(cores: 16, cards: mixedCards).plot
        equal(both.turbines.count, 14, "16 to a turbine: 8 for the 4090 and 6 for the Radeon")
        expect(both.turbines[0].spin > both.turbines[8].spin, "the busy card's turbines turn faster")
        equal(both.turbines[0].load, 0.92, "and shine brighter")
        expect(both.turbines[9].sub.contains("CUs 17–32"), "the Radeon's counted in compute units")
        equal(both.tags.last?.text, "GPU 1–2", "the farms named once, at the front of the column")
        equal(both.tags.last?.second, "1 turbine = 16 SMs / CUs", "with what one turbine is")
        expect(both.tags.last!.y > both.turbines.map(\.y).max()!, "in front of every turbine")
        equal(CampusScene.coresPerTurbine([170]), 16, "a 5090's 170 SMs: 11 turbines of 16")
        equal(CampusScene.coresPerTurbine([80]), 8, "a Mac's 80 GPU cores: 10 of 8")
        equal(CampusScene.coresPerTurbine(Array(repeating: 132, count: 8)), 64, "eight H100s stay at 24 turbines")
        let eight = yard(cores: 16, cards: Array(repeating: MachineStats.GPUCard(name: "NVIDIA H100", vendor: "NVIDIA", percent: 50, cores: 132, coreKind: "SM"), count: 8)).plot
        equal(eight.turbines.count, 24, "three each")
        equal(Set(eight.turbines.map { Int($0.x) }).count > 4, true, "in two columns of farms")
        let noCores = yard(cores: 16, cards: [MachineStats.GPUCard(name: "Intel Arc", vendor: "Intel", percent: 10)]).plot
        equal(noCores.turbines.count, 0, "a card that doesn't say its cores stands no turbines")

        // Behind another machine: its yard steps over the road down to its front edge.
        for entry in [yard(cores: 64, cards: mixedCards, behind: true), yard(cores: 16, gpuCores: 40, behind: true)] {
            let rig = entry.plot
            let gate = rig.roads.first { $0.y > rig.y && $0.w < 1 && $0.y + $0.d >= rig.y + rig.depth - 0.01 }
            expect(gate != nil, "behind: its road still reaches its front edge")
            if let gate {
                expect(rig.panels.allSatisfy { $0.x + $0.w <= gate.x || $0.x >= gate.x + gate.w }, "behind: no panel on that road")
                expect(rig.turbines.allSatisfy { $0.x + 0.3 <= gate.x || $0.x - 0.3 >= gate.x + gate.w }, "behind: no turbine on it")
            }
            let link = entry.scene.links.first
            equal(link?.points.last?.y, rig.y + rig.depth, "behind: the link still meets its front edge")
        }

        // Dark, the yard stays but nothing is lit; the hover says why.
        let unlit = yard(cores: 16, gpuCores: 40, behind: true, online: false).plot
        expect(unlit.panels.allSatisfy { $0.cells.allSatisfy { $0 == 0 } }, "a machine not answering lights no panel")
        equal(unlit.panels[0].sub, "The machine isn't answering.", "and says why")
        equal(unlit.turbines.first?.spin, CampusScene.fanSlowest, "its turbines barely turn")

        // A replayed moment keeps the cores and the GPU cores.
        let yardFrame = RoomFrame(CampusState(at: now, plots: [Facility.plot({ var r = report("rig", []); var m = MachineStats(time: now)
            m.cpu.cores = [12.4, 50, 80, 99.6]; m.gpus = mixedCards; r.machine = m; return r }(), id: "here", remote: false)]))
        let replayed = RoomReplay.state(yardFrame).plots[0]
        equal(replayed.cpu?.first?.loads, [12, 50, 80, 100], "a replayed moment keeps each core's load, to the percent")
        equal(replayed.gpus?.map(\.cores), [128, 96], "and each card's cores")

        // The painters draw it, and the pointer finds a panel and a turbine.
        let drawn = yard(cores: 16, kinds: Array(repeating: "E", count: 4) + Array(repeating: "P", count: 12), gpuCores: 40)
        let yardView = CampusProjection(scene: drawn.scene, width: 1200, height: 800)
        var yardPainter = CampusPainter(scene: drawn.scene, view: yardView, clock: 3)
        let yardInks = yardPainter.paint()
        expect(yardInks.contains { if case .text(_, let words, _, _, _, _) = $0 { return words == "E cores" } else { return false } } || yardView.tile < CampusPainter.yardWriting,
               "the painter writes each group's name")
        let face = drawn.plot.panels[5]
        let onFace = yardView.point(face.x + face.w / 2, face.y + face.d / 2, 0.2)
        equal(yardView.part(at: (x: onFace.x, y: onFace.y), in: drawn.scene)?.title, face.title, "the pointer over a panel gets its card")
        let mast = drawn.plot.turbines[2]
        let hub = yardView.point(mast.x, mast.y, 1.75)
        equal(yardView.part(at: (x: hub.x, y: hub.y), in: drawn.scene)?.title, mast.title, "and over a turbine's hub")
        expect(yardView.part(at: (x: hub.x, y: hub.y - 4000), in: drawn.scene) == nil, "and nothing above the campus")

        // Reading the layout from Linux's /sys.
        let fake = FileManager.default.temporaryDirectory.appendingPathComponent("tokenmeter-cpu-\(UUID().uuidString)").path
        func cpu(_ id: Int, core: Int, socket: Int = 0, cache: Int, size: String, online: String? = nil) {
            let folder = "\(fake)/cpu\(id)"
            try? FileManager.default.createDirectory(atPath: "\(folder)/topology", withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(atPath: "\(folder)/cache/index3", withIntermediateDirectories: true)
            try? "\(core)\n".write(toFile: "\(folder)/topology/core_id", atomically: true, encoding: .utf8)
            try? "\(socket)\n".write(toFile: "\(folder)/topology/physical_package_id", atomically: true, encoding: .utf8)
            try? "\(cache)\n".write(toFile: "\(folder)/cache/index3/id", atomically: true, encoding: .utf8)
            try? "\(size)\n".write(toFile: "\(folder)/cache/index3/size", atomically: true, encoding: .utf8)
            if let online { try? online.write(toFile: "\(folder)/online", atomically: true, encoding: .utf8) }
        }
        // A 9950X3D: 16 cores, two threads each (cpu N and N + 16), CCD 0 on 96 MB, CCD 1 on 32 MB.
        for id in 0..<32 {
            let core = id % 16
            cpu(id, core: core, cache: core < 8 ? 0 : 1, size: core < 8 ? "98304K" : "32768K")
        }
        let read = CoreLayout.read(root: fake, atoms: "\(fake)/none", chip: "AMD Ryzen 9 9950X3D 16-Core Processor")
        equal(read?.map(\.name), ["CCD 0", "CCD 1"], "two chiplets")
        equal(read?.map(\.kind), ["V", ""], "the one with more cache is on the 3D V-Cache")
        equal(read?.map(\.cacheMB), [96, 32], "with each one's L3")
        equal(read?.first?.cores.first, [0, 16], "a core's two threads")
        equal(read?.map { $0.cores.count }, [8, 8], "eight cores each")
        let notX3D = CoreLayout.read(root: fake, atoms: "\(fake)/none", chip: "AMD Ryzen 9 9950X")
        equal(notX3D?.map(\.kind), ["", ""], "without X3D in its name, no chiplet is on the cache")
        try? FileManager.default.removeItem(atPath: fake)
        for id in 0..<8 { cpu(id, core: id % 4, socket: id / 4, cache: id / 4, size: "32M") }
        cpu(8, core: 0, socket: 0, cache: 0, size: "32M", online: "0")
        equal(CoreLayout.read(root: fake, atoms: "\(fake)/none", chip: "AMD EPYC 9554")?.map(\.name), ["Socket 1", "Socket 2"], "two sockets")
        equal(CoreLayout.read(root: fake, atoms: "\(fake)/none", chip: nil)?.flatMap(\.cores).count, 8, "an offline core is left out")
        try? FileManager.default.removeItem(atPath: fake)
        for id in 0..<6 { cpu(id, core: id, cache: 0, size: "24M") }
        try? FileManager.default.createDirectory(atPath: "\(fake)/atoms", withIntermediateDirectories: true)
        try? "4-5\n".write(toFile: "\(fake)/atoms/cpus", atomically: true, encoding: .utf8)
        let intel = CoreLayout.read(root: fake, atoms: "\(fake)/atoms/cpus", chip: "Intel Core i5-12400")
        equal(intel?.map(\.kind), ["P", "E"], "Intel's E cores, from the hybrid driver")
        equal(intel?.map { $0.cores.count }, [4, 2], "four P and two E")
        try? FileManager.default.removeItem(atPath: fake)
        equal(CoreLayout.read(root: fake, chip: nil), nil, "no /sys, no layout")
        equal(CoreLayout.megabytes("98304K"), 96, "sizes in K")
        equal(CoreLayout.cpuList("0-3,8,10-11"), [0, 1, 2, 3, 8, 10, 11], "and core lists")

        var unknown = report("forge",[card("llama.cpp", tps: 48, active: 2, waiting: 3, slots: 4)])
        unknown.system.memoryTotalGB = 0
        expect(!CampusScene.of(campus([("here", unknown, true)])).plots[0].trees.isEmpty,
               "a machine that doesn't report its memory keeps the rendering's trees")
        equal(busy.totals.map(\.figure), ["1", "1", "2", "3", "48"], "the strip counts machines, models, requests, the queue and the speed")
        equal(busy.totals.first?.text, "machine online", "in words")

        // MARK: Two machines: this one in front, the other behind it where the road up its side leads.
        let two = CampusScene.of(campus([("here", report("forge", [card("llama.cpp", tps: 10, active: 1, slots: 2)]), true),
                                         ("studio.local", report("studio", [card("oMLX", model: "gemma", port: 8000)]), true)]))
        equal(two.plots.count, 2, "a plot each")
        equal(two.plots.map(\.name), ["This machine · forge", "studio"], "this machine first, and named as such")
        expect(two.plots[1].remote, "the other machine is marked")
        expect(two.plots[1].y + two.plots[1].depth < two.plots[0].y, "the second machine stands behind the first, with ground between")
        equal(two.plots.map(\.label), ["left", "right"], "each plot's name is where nothing else stands")
        equal(two.links.count, 1, "the two are linked")
        expect(two.links[0].ok, "and the link runs while both answer")
        equal(two.links[0].points.first?.y, two.plots[0].y, "from the first plot's back edge")
        equal(two.links[0].points.last?.y, two.plots[1].y + two.plots[1].depth, "to the second's front edge")
        expect(two.plots[1].tower.x > two.buildings[1].block.x, "the machine behind has its tower on the far side")
        equal(two.buildings.count, 2, "one building per model")
        equal(two.buildings[1].plot, "studio.local", "each building knows its plot")
        expect(two.plots.allSatisfy { $0.x >= 0 && $0.y >= 0 }, "nothing stands off the campus")
        expect(two.reach.right > two.reach.left && two.reach.bottom > two.reach.top, "and the campus knows how far it reaches")

        // MARK: A third machine stands beside the first, along the road across.
        let three = CampusScene.of(campus([("here", report("forge", [card("llama.cpp", tps: 10, active: 1, slots: 2)]), true),
                                           ("studio.local", report("studio", [card("oMLX", model: "gemma", port: 8000)]), true),
                                           ("rack", report("rack", [card("llama.cpp", status: "offline")]), false)]))
        expect(three.plots[2].x >= three.plots[0].x + three.plots[0].width, "the third stands beside the first")
        equal(three.plots[2].label, "front", "with its name under its front edge")
        equal(three.links.count, 2, "and a link of its own")
        expect(!three.links[1].ok, "which is broken, because the machine doesn't answer")
        equal(three.links[1].points.first?.y, three.links[1].points.last?.y, "it runs straight along the road")
        expect(three.plots[2].sub.contains("not answering"), "the plot says the machine isn't answering")
        equal(three.totals.first?.text, "machines online, 1 not answering", "and so does the strip")
        for (index, plot) in three.plots.enumerated() {
            for other in three.plots[(index + 1)...] {
                let apart = plot.x + plot.width <= other.x || other.x + other.width <= plot.x
                    || plot.y + plot.depth <= other.y || other.y + other.depth <= plot.y
                expect(apart, "\(plot.title) and \(other.title) don't overlap")
            }
        }

        // MARK: One server holding several models: a building each, standing together on a shared pad.
        let shared = CampusScene.of(campus([("here", report("forge", [
            card("llama.cpp", tps: 10, active: 1, slots: 2),
            card("oMLX", model: "gemma", port: 8000, tps: 20, active: 1),
            card("oMLX", model: "bge-m3", port: 8000, active: 0)
        ]), true)]))
        equal(shared.buildings.count, 3, "a building per loaded model")
        equal(shared.buildings.map(\.model), ["qwen3", "gemma", "bge-m3"], "each named for its model, not \"+2\"")
        equal(shared.plots[0].pads.count, 1, "the one server's two models share a pad")
        if let pad = shared.plots[0].pads.first {
            for building in shared.buildings.dropFirst() {
                expect(building.block.x >= pad.x && building.block.x + building.block.w <= pad.x + pad.w
                       && building.block.y >= pad.y && building.block.y + building.block.d <= pad.y + pad.d,
                       "\(building.model) stands on it")
            }
            expect(shared.buildings[0].block.x + shared.buildings[0].block.w < pad.x || shared.buildings[0].block.y + shared.buildings[0].block.d < pad.y,
                   "and the other server's building doesn't")
        }
        equal(shared.buildings[1].busy, 1, "the busy model's workstation is lit")
        equal(shared.buildings[2].busy, 0, "and the quiet one's isn't")
        equal(Set(shared.buildings.map(\.id)).count, 3, "every building has its own id, so each opens its own drawer")

        // MARK: A machine that stopped answering keeps its plot, with nothing claimed about its figures.
        let away = CampusScene.of(campus([("here", report("forge", []), true),
                                          ("studio.local", report("studio", [card("oMLX", port: 8000)]), false)]))
        equal(away.plots[1].state, "dark", "a machine that isn't answering is dark")
        expect(away.plots[1].meters.allSatisfy { !$0.known }, "and none of its figures are shown")
        expect(away.plots[1].load < 0 && !away.plots[1].hot, "its tower shows no load and no heat")
        equal(away.plots[0].fan, CampusScene.fanSlowest, "a machine with no model up turns its fan at the slowest")
        expect(away.moving, "this machine's fan still turns")
        expect(!away.busy, "but no work is in flight, so a painter left alone draws it at a resting pace")
        let silent = CampusScene.of(campus([("here", report("forge", [card("oMLX", port: 8000)]), false)]))
        expect(!silent.moving, "and with no machine answering nothing moves")

        // MARK: What the Doctor found is on the building, and the worst of it on the plot.
        let queue = DoctorFinding(id: "queue:a", kind: "queue", severity: 2, title: "Requests are waiting in line",
                                  evidence: "3 waiting.", advice: "Give it more slots. The model isn't slow.", subject: "qwen3")
        let heat = DoctorFinding(id: "thermal", kind: "thermal", severity: 3, title: "Slowing down to cool off",
                                 evidence: "Hot.", advice: "Let it cool.", subject: nil)
        let trouble = CampusScene.of(campus([("here", report("forge", [card("llama.cpp", tps: 5, active: 2, waiting: 3, slots: 2)],
                                                             doctor: [heat, queue]), true)]))
        equal(trouble.buildings[0].trouble, "Requests are waiting in line", "the building carries its own finding")
        equal(trouble.buildings[0].tone, "amber", "and turns amber")
        equal(trouble.plots[0].trouble, "Slowing down to cool off", "the machine carries its own")
        equal(trouble.plots[0].tone, "red", "and turns red")
        equal(trouble.plots[0].chip, "Slowing down to cool off", "with a chip above its tower")

        // MARK: The hover panels: a figure or the reason there isn't one.
        let panel = CampusScene.of(campus([("here", report("forge", [card("Ollama", port: 11434, memory: 7.5)]), true)])).buildings[0]
        let answering = panel.meters.first { $0.name == "Answering" }
        equal(answering?.text, "—", "a figure nothing reports is a dash")
        expect(answering?.known == false, "marked as missing")
        expect(answering?.detail.contains("never reports") == true, "with the reason beside it")
        equal(panel.meters.first { $0.name == "Memory" }?.text, "7.5 GB", "and a reported one is the figure")
        expect(panel.meters.first { $0.name == "Memory" }?.detail.contains("api/ps") == true, "naming where it came from")

        // MARK: The stream grows with the engine's speed, but never into a crowd.
        equal(CampusScene.dots(0), 0, "no tokens, no stream")
        expect(CampusScene.dots(20) < CampusScene.dots(200), "a faster engine has more dots")
        expect(CampusScene.dots(100_000) <= 22, "but never a crowd")
        expect(CampusScene.dots(0.5) >= 4, "and never fewer than a few")
        expect(CampusScene.speed(100_000) <= 2.7, "and they never blur")

        // MARK: Many engines: the campus grows, desks are capped and the caption keeps the real count.
        let crowd = CampusScene.of(campus([("here", report("forge", (0..<7).map {
            card("llama.cpp", model: "model\($0)", port: 8080 + $0, tps: 4, active: 1, slots: 32)
        }), true)]))
        equal(crowd.buildings.count, 7, "a building each")
        equal(crowd.buildings[0].desks, CampusScene.mostDesks, "desks drawn are capped")
        equal(crowd.buildings[0].caption, "1 of 32 desks busy · 4 tok/s", "the caption keeps the real number")
        expect(crowd.tilesWide > busy.tilesWide, "the campus is wider than it was for one engine")

        equal(CampusScene.rows(1), [1], "one building stands behind the road")
        equal(CampusScene.rows(3), [1, 2], "three: one behind, two in front")
        equal(CampusScene.rows(7).reduce(0, +), 7, "every building has a place")
        equal(CampusScene.rows(groups: ["k", "o", "o", "o"]), [1, 3], "one server's three models stay in one row")
        equal(CampusScene.rows(groups: ["a", "b", "c", "d"]), [2, 2], "and separate servers split evenly")
        equal(CampusScene.rows(groups: ["o", "o", "o", "o"]), [2, 2], "a server with more models than a row holds is split")
        for (index, building) in crowd.buildings.enumerated() {
            for other in crowd.buildings[(index + 1)...] {
                let a = building.block, b = other.block
                expect(a.x + a.w <= b.x || b.x + b.w <= a.x || a.y + a.d <= b.y || b.y + b.d <= a.y,
                       "\(building.model) and \(other.model) don't overlap")
            }
        }

        projection(crowd)
        painter(three, shared)
    }

    /// The draw list: what the Mac carries out, stroke for stroke.
    private static func painter(_ campus: CampusScene, _ shared: CampusScene) {
        let view = CampusProjection(scene: campus, width: 1100, height: 640)
        var first = CampusPainter(scene: campus, view: view, clock: 3)
        let inks = first.paint()
        expect(inks.count > 200, "a campus is a few hundred strokes")
        var again = CampusPainter(scene: campus, view: view, clock: 3)
        expect(again.paint() == inks, "the same moment draws the same picture")
        var later = CampusPainter(scene: campus, view: view, clock: 3.5)
        expect(later.paint() != inks, "and a later one has moved")

        func pills(_ inks: [RoomInk]) -> [(title: String, line: String)] {
            inks.compactMap { if case .pill(_, _, let title, let line, _, _) = $0 { return (title, line) } else { return nil } }
        }
        func texts(_ inks: [RoomInk]) -> [String] {
            inks.compactMap { if case .text(_, let words, _, _, _, _) = $0 { return words } else { return nil } }
        }
        equal(pills(inks).map(\.title), campus.buildings.map(\.model), "every building has its label")
        expect(texts(inks).contains("FORGE") && texts(inks).contains("RACK"), "and every plot its name")
        if let last = inks.last, case .text = last {} else { expect(false, "labels are drawn after everything that stands") }

        // The label plates never land on one another, and each hangs on a leader from its own building: the line
        // starts on the building, right under or over the middle of it, and ends at its plate under the state dot.
        var plates: [(x0: Double, y0: Double, x1: Double, y1: Double)] = []
        var leaders: [(top: Double, bottom: Double, x: Double)] = []
        for ink in inks {
            if case .shape(let points, false, nil, _, 1.3, [], 0) = ink, points.count == 2, points[0].x == points[1].x {
                leaders.append((min(points[0].y, points[1].y), max(points[0].y, points[1].y), points[0].x))
            }
            guard case .pill(let left, let y, let title, let line, _, let below) = ink else { continue }
            let top = below ? y : y - CampusPainter.plateHeight
            let plate = (left, top, left + CampusPainter.plateWidth(title, line), top + CampusPainter.plateHeight)
            expect(!plates.contains { plate.0 < $0.x1 && plate.2 > $0.x0 && plate.1 < $0.y1 && plate.3 > $0.y0 },
                   "\(title)'s label is clear of the others")
            plates.append(plate)
        }
        equal(leaders.count, campus.buildings.count, "every label has a leader")
        for (building, ink) in zip(campus.buildings, inks.compactMap { ink -> (Double, Double, Bool)? in
            if case .pill(let left, let y, _, _, _, let below) = ink { return (left, y, below) } else { return nil } }) {
            let b = building.block
            let middle = view.point(b.x + b.w / 2, b.y + b.d / 2)
            guard let leader = leaders.first(where: { abs($0.x - middle.x) < 0.01
                                                      && abs((building.labelBelow ? $0.bottom : $0.top) - ink.1) < 0.01 }) else {
                expect(false, "\(building.model)'s leader runs from the middle of its building to its own plate"); continue
            }
            let roof = view.point(b.x + b.w / 2, b.y + b.d / 2, b.h).y, ground = view.point(b.x + b.w, b.y + b.d).y
            expect(building.labelBelow ? leader.top <= ground + 0.01 && leader.top > roof : abs(leader.bottom - roof) < 0.01,
                   "\(building.model)'s leader starts on its building")
            expect(ink.0 <= leader.x - 4, "\(building.model)'s plate starts over its leader")
        }

        // A machine that is cooling off has heat over its tower and a chip; an open drawer outlines its building.
        var hot = campus
        hot.plots[0].hot = true
        hot.plots[0].chip = "Slowing down to cool off"
        var heated = CampusPainter(scene: hot, view: view, clock: 3, opened: campus.buildings[0].id)
        let warm = heated.paint()
        expect(warm.contains { if case .chip(_, let words) = $0 { return words == "Slowing down to cool off" } else { return false } },
               "the chip is drawn")
        expect(warm.count > inks.count, "with the heat and the outline on top of the rest")

        // A request that has just finished rides out as a parcel, and is gone once it has left the plot.
        let id = campus.buildings[0].id
        var leaving = CampusPainter(scene: campus, view: view, clock: 3, leaving: [id: [2.5]])
        expect(leaving.paint().count > inks.count, "a parcel is on the road")
        var left = CampusPainter(scene: campus, view: view, clock: 3, leaving: [id: [-60]])
        expect(left.paint() == inks, "and long after, it isn't")

        // The pad under one server's models is drawn as a dashed outline.
        let padView = CampusProjection(scene: shared, width: 1100, height: 640)
        var padded = CampusPainter(scene: shared, view: padView, clock: 0)
        expect(padded.paint().contains { if case .shape(_, true, _, _, _, let dash, _) = $0 { return dash == [5, 4] } else { return false } },
               "the shared pad is drawn")

        // A colour is what its hex says.
        let violet = RoomColor(RoomPalette.violet, 0.5)
        expect(abs(violet.r - 150.0 / 255) < 0.001 && abs(violet.b - 1) < 0.001 && violet.a == 0.5, "hex to colour")
        equal(RoomColor.mix("#000000", "#FFFFFF", 0.5).r, 0.5, "and a blend is halfway")
    }

    /// The isometric view: tiles to points, and back again for the hover.
    private static func projection(_ scene: CampusScene) {
        let view = CampusProjection(scene: scene, width: 900, height: 420)
        expect(view.tile >= CampusProjection.least && view.tile <= CampusProjection.most, "a tile is a sensible size")
        let roomy = CampusProjection(scene: scene, width: 4000, height: 4000)
        equal(roomy.tile, CampusProjection.most, "and never larger than the rendering's")
        for plot in scene.plots {
            for corner in [(plot.x, plot.y), (plot.x + plot.width, plot.y), (plot.x, plot.y + plot.depth), (plot.x + plot.width, plot.y + plot.depth)] {
                let at = roomy.point(corner.0, corner.1)
                expect(at.x >= 0 && at.x <= 4000 && at.y >= 0 && at.y <= 4000, "the whole campus is in the view")
            }
        }
        let near = view.point(0, 0), right = view.point(1, 0), down = view.point(0, 1), up = view.point(0, 0, 1)
        expect(right.x > near.x && right.y > near.y, "going along x goes right and down")
        expect(down.x < near.x && down.y > near.y, "going along y goes left and down")
        expect(up.y < near.y, "and height goes up")

        // The hover finds what is under the pointer.
        guard let building = scene.buildings.first else { return expect(false, "the scene has a building") }
        let base = view.point(building.x, building.y, building.block.h)
        let found = view.building(at: (x: base.x, y: base.y - 2), in: scene)
        equal(found?.id, building.id, "the pointer over a building finds it")
        let off = view.building(at: (x: base.x, y: base.y + 400), in: scene)
        expect(off == nil, "and finds none well below the campus")
        guard let plot = scene.plots.first else { return expect(false, "the scene has a plot") }
        let middle = view.point(plot.x + plot.width - 0.2, plot.y + 0.2)
        expect(view.building(at: (x: middle.x, y: middle.y), in: scene) == nil, "a corner of the ground holds no building")
        equal(view.plot(at: (x: middle.x, y: middle.y), in: scene)?.id, plot.id, "the pointer over a plot's ground finds it")
        let roof = view.point(plot.tower.middle.x, plot.tower.middle.y, plot.tower.h)
        equal(view.plot(at: (x: roof.x, y: roof.y + 3), in: scene)?.id, plot.id, "and so does the pointer over its tower")
        expect(view.plot(at: (x: middle.x, y: middle.y - 4000), in: scene) == nil, "and none above the campus")
    }
}
