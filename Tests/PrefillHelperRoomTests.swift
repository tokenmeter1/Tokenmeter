import Foundation

/// A prefill helper in the Machine Room: its own building on its machine's plot, lime tiles along the roads to
/// the model it reads prompts for, and a drawer for each.
extension Tests {
    static func prefillHelperRoom() {
        let now = Date()
        func helper(reading: Bool, name: String = "gpu-box") -> PrefillHelper {
            PrefillHelper(name: name, state: reading ? "working" : "ready", reading: reading, link: "ethernet",
                          device: "NVIDIA GeForce RTX 4090", held: 64, used: 56, lastTokens: 32104, lastSeconds: 15.4,
                          lastAt: now.timeIntervalSince1970 - 60)
        }
        func omlx(_ paired: PrefillHelper?, prompt: Double? = nil) -> StatusReport.Server {
            var card = StatusReport.Server(id: "omlx:8000:qwen3-80b", engine: "oMLX", model: "qwen3-80b",
                                           host: "127.0.0.1", port: 8000, status: "online")
            card.activeRequests = 1; card.slots = 4; card.generationTPS = 0; card.promptTPS = prompt
            if let paired { var extras = EngineExtras(); extras.prefillHelper = paired; card.extras = extras }
            return card
        }
        func report(_ host: String, _ cards: [StatusReport.Server]) -> StatusReport {
            var report = StatusReport(host: host, time: now)
            report.servers = cards
            return report
        }
        func campus(_ studio: StatusReport, others: [(String, StatusReport)]) -> CampusState {
            var state = CampusState(at: now)
            state.plots.append(Facility.plot(studio, id: "here", remote: false, now: now))
            state.facilities += Facility.facilities(studio, machineID: "here", now: now)
            for (id, other) in others {
                state.plots.append(Facility.plot(other, id: id, remote: true, now: now))
                state.facilities += Facility.facilities(other, machineID: id, now: now)
            }
            return state
        }
        let lmstudio = StatusReport.Server(id: "lms:1234:gemma", engine: "LM Studio", model: "gemma", host: "127.0.0.1",
                                           port: 1234, status: "online")
        let pc = report("GPU-Box", [lmstudio])

        equal(CampusScene.plainName("GPU-Box.local"), "gpubox", "a machine name loses its case, punctuation and .local")

        // MARK: Reading a prompt with a helper on another machine of the campus.
        let live = campus(report("Mac-Studio", [omlx(helper(reading: true), prompt: 2100)]), others: [("192.168.1.40:8790", pc)])
        equal(live.facilities.first?.helper?.name, "gpu-box", "the model's facility knows its helper")
        let sites = CampusScene.helperSites(live)
        equal(sites.count, 1, "one helper")
        equal(sites.first?.plot, "192.168.1.40:8790", "standing on the machine with its name")
        let scene = CampusScene.of(live)
        guard let site = sites.first, let house = scene.buildings.first(where: { $0.id == site.id }),
              let model = scene.buildings.first(where: { $0.id == live.facilities[0].id }) else {
            expect(false, "the helper and the model both have a building")
            return
        }
        equal(house.plot, "192.168.1.40:8790", "the helper's building is on its own machine's plot")
        equal(house.art, "helper", "drawn as a helper")
        equal(house.tone, "lime", "lime while it reads")
        equal(house.state, "working", "and working")
        expect(house.path.isEmpty && house.streamDots == 0 && house.inflowDots == 0, "with no stream of its own")
        expect(house.meters.contains { $0.name == "Layers" && $0.text == "56 of 64" }, "its card says how many layers it reads")
        expect(model.line.contains("prefill via gpu-box"), "the model's label says the prompt goes via the helper")
        expect(model.meters.contains { $0.name == "Prefill helper" && $0.tone == "lime" }, "and so does its card")
        equal(scene.couriers.count, 1, "one stream of tiles")
        if let courier = scene.couriers.first {
            equal(courier.from, house.id, "from the helper")
            equal(courier.id, model.id, "to the model")
            equal(courier.path.first, CampusScene.door(of: house), "leaving the helper's door")
            equal(courier.path.last, CampusScene.door(of: model), "arriving at the model's door")
            let link = scene.links[0].points
            expect(link.allSatisfy { point in courier.path.contains(point) }, "along the link between the two machines")
            expect(zip(courier.path, courier.path.dropFirst()).allSatisfy { abs($0.x - $1.x) < 0.001 || abs($0.y - $1.y) < 0.001 },
                   "only along and across, as the roads run")
            equal(courier.dots, CampusScene.dots(2100), "as many tiles as the prompt speed gives the stream")
            expect(courier.title == "Prefill via gpu-box" && courier.sub.contains("Ethernet"), "its card names the helper and the link")
            let view = CampusProjection(scene: scene, width: 1100, height: 640)
            let a = courier.path[1], b = courier.path[2]
            let middle = view.point((a.x + b.x) / 2, (a.y + b.y) / 2)
            equal(view.courier(at: middle, in: scene)?.id, courier.id, "the pointer on the tiles finds them")
            equal(view.courier(at: (x: -500, y: -500), in: scene)?.id, nil, "and nowhere else")
        }
        expect(scene.legend.contains { $0.tone == "lime" }, "the legend says what lime is")
        expect(scene.moving, "something is moving")
        var painter = CampusPainter(scene: scene, view: CampusProjection(scene: scene, width: 1100, height: 640), clock: 2)
        let inks = painter.paint()
        let lime = RoomColor(RoomPalette.lime)
        expect(inks.contains { ink in
            if case .shape(_, true, let fill?, _, _, _, _) = ink { return fill.r == lime.r && fill.g == lime.g && fill.b == lime.b && fill.a > 0.5 }
            return false
        }, "the painter draws lime tiles")
        expect(inks.contains { if case .pill(_, _, "Prefill helper", _, _, _) = $0 { return true }; return false },
               "and labels the helper's building")

        let drawers = RoomDrawers.all(live, now: now)
        expect(drawers.contains { $0.id == house.id && $0.kind == "helper" }, "the helper's building opens a drawer")
        expect(drawers.first { $0.id == model.id }?.sections.contains { $0.id == "helper" } ?? false,
               "and the model's drawer has a Prefill helper section")
        expect(drawers.first { $0.id == model.id }?.sections.first { $0.id == "helper" }?.rows.first?.opens == house.id,
               "which opens the helper's")

        // MARK: Paired but not reading: the building stays, the road is still.
        let ready = CampusScene.of(campus(report("Mac-Studio", [omlx(helper(reading: false))]), others: [("192.168.1.40:8790", pc)]))
        equal(ready.couriers.count, 0, "no tiles while no prompt is read with it")
        equal(ready.buildings.first { $0.art == "helper" }?.tone, "green", "the helper stands ready, green")
        expect(!(ready.buildings.first { $0.engine == "oMLX" }?.line.contains("via") ?? true), "the label doesn't claim it")

        // MARK: The helper's machine isn't on the campus: tiles come in from off the model's machine.
        let away = CampusScene.of(campus(report("Mac-Studio", [omlx(helper(reading: true), prompt: 2100)]), others: []))
        equal(away.buildings.filter { $0.art == "helper" }.count, 0, "no building for a machine that isn't here")
        equal(away.couriers.first?.from, "", "the tiles come from nowhere on the campus")
        expect((away.couriers.first?.path.first?.x ?? 0) < away.plots[0].x, "but from off the model's machine")

        // MARK: No helper: nothing lime.
        let plain = CampusScene.of(campus(report("Mac-Studio", [omlx(nil)]), others: [("192.168.1.40:8790", pc)]))
        expect(plain.couriers.isEmpty && !plain.buildings.contains { $0.art == "helper" }, "no helper, nothing drawn")
        expect(!plain.legend.contains { $0.tone == "lime" }, "and lime isn't in the legend")
    }
}

/// The helper's traffic, read from the connections it already has open.
extension Tests {
    static func helperTraffic() {
        let first = """
        0      0      192.168.1.40:8852    192.168.1.242:53122
        \t cubic wscale:7,7 rto:204 rtt:0.512/0.1 mss:1448 bytes_sent:1000000 bytes_acked:1000001 bytes_received:2000 segs_out:10 send 226Mbps
        0      0      192.168.1.40:8851    192.168.1.242:53100
        \t cubic bytes_sent:500 bytes_received:900
        0      0      192.168.1.40:22    192.168.1.242:50000
        \t cubic bytes_sent:99999 bytes_received:99999
        """
        let sockets = HelperTraffic.sockets(fromSS: first)
        equal(sockets.count, 2, "the helper's two connections, not the others")
        equal(sockets.first?.sent, 1_000_000, "bytes sent")
        equal(sockets.first?.received, 2000, "bytes received")
        equal(sockets.first?.port, 8852, "on the data port")
        var later = sockets
        later[0].sent += 214_000_000
        later[0].received += 4000
        let flows = HelperTraffic.flows(from: sockets, to: later, seconds: 1)
        equal(flows.first?.peer, "192.168.1.242", "the Mac it helps")
        equal(flows.first?.sentPerSecond, 214_000_000, "sends 214 MB a second")
        equal(flows.first?.receivedPerSecond, 4000, "and takes in a little")
        equal(NetworkWords.rate(flows.first?.sentPerSecond ?? 0), "214 MB/s", "written plainly")
        var reopened = later
        reopened[0].sent = 10
        equal(HelperTraffic.flows(from: later, to: reopened, seconds: 1).filter { $0.port == 8852 }.count, 0,
              "a connection opened again starts over")
        equal(HelperTraffic.flows(from: [], to: later, seconds: 1).count, 0, "a connection seen once has no rate yet")
        equal(HelperTraffic.host(of: "[::ffff:192.168.1.242]:53122"), "192.168.1.242", "an IPv4 peer over IPv6 is the plain address")
    }
}

extension Tests {
    /// Traffic measured on the helper's machine reaches the campus through its status report.
    static func helperTrafficOnCampus() {
        var report = StatusReport(host: "forge", time: Date())
        report.system.helperTraffic = [HelperFlow(peer: "192.168.1.242", port: 8852, sentPerSecond: 214_000_000, receivedPerSecond: 4000)]
        let plot = Facility.plot(report, id: "192.168.1.40", remote: true)
        equal(plot.helperFlows?.first?.sentPerSecond, 214_000_000, "the plot carries what its helper sends")
        let site = CampusScene.HelperSite(id: "helper|192.168.1.40|forge", name: "forge", plot: "192.168.1.40",
                                          helper: PrefillHelper(name: "forge", state: "working", reading: true), serves: [])
        let drawer = RoomDrawers.helper(site, on: plot)
        expect(drawer.sections.first { $0.id == "traffic" }?.rows.first?.text.contains("214 MB/s") ?? false,
               "and the helper's drawer says it")
    }
}

extension Tests {
    /// The Doctor on a prefill helper: out of memory, not answering, on Wi-Fi.
    static func doctorPrefillHelper() {
        func server(_ helper: PrefillHelper) -> StatusReport.Server {
            var card = StatusReport.Server(id: "omlx:8000:q", engine: "oMLX", model: "q", host: "127.0.0.1", port: 8000, status: "online")
            var extras = EngineExtras(); extras.prefillHelper = helper; card.extras = extras
            return card
        }
        let fine = Doctor.diagnose(Doctor.Input(servers: [server(PrefillHelper(name: "forge", state: "ready", link: "ethernet"))]))
        expect(!fine.contains { $0.kind == "helper" }, "a ready helper on a cable is nothing to report")
        let full = Doctor.diagnose(Doctor.Input(servers: [server(PrefillHelper(name: "forge", state: "ready", device: "RTX 4090", outOfMemory: true))]))
        expect(full.contains { $0.kind == "helper" && $0.title.contains("ran out of memory") && $0.severity == 2 }, "out of memory slows long prompts")
        let gone = Doctor.diagnose(Doctor.Input(servers: [server(PrefillHelper(name: "forge", state: "offline"))]))
        expect(gone.contains { $0.title == "The prefill helper isn't helping" && $0.advice.contains("docker logs") }, "a helper not answering")
        let air = Doctor.diagnose(Doctor.Input(servers: [server(PrefillHelper(name: "forge", state: "ready", link: "wifi"))]))
        expect(air.contains { $0.title == "The prefill helper is on Wi-Fi" && $0.severity == 1 }, "a helper on Wi-Fi is worth knowing")
    }
}
