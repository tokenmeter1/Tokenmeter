import Foundation

/// The campus's Wire view: the same plots and roads telling what the network carried, each figure where it was
/// measured, and the MCP calls an MCP Proxy saw as parcels as big as their answers.
extension Tests {
    static func campusWire() {
        let now = Date()
        func report(_ host: String, cards: [NetworkCard] = [], links: [NetworkTimings.Link] = []) -> StatusReport {
            var report = StatusReport(host: host, time: now)
            var card = StatusReport.Server(id: "llama:8080:m", engine: "llama.cpp", model: "m", host: "127.0.0.1", port: 8080, status: "online")
            card.activeRequests = 1; card.slots = 2; card.generationTPS = 30
            report.servers = [card]
            if !cards.isEmpty { report.system.network = cards }
            if !links.isEmpty { report.system.links = links }
            return report
        }
        let tenGig = NetworkCard(name: "enp5s0", receivedPerSecond: 412_000_000, sentPerSecond: 38_000_000, speedMbps: 10_000)
        let steady = NetworkTimings.Link(host: "10.0.0.2:7733", roundTripMs: 0.4, jitterMs: 0.2, calls: 12, lastAt: now.timeIntervalSince1970)
        let ada = report("ada", cards: [tenGig], links: [steady]), bo = report("bo")

        // MARK: A machine's figures stay on its plot.
        let plot = Facility.plot(ada, id: "here", remote: false, now: now)
        equal(plot.wire?.cards.map(\.name), ["enp5s0"], "a machine keeps its network cards for the Wire view")
        equal(plot.wire?.links.map(\.host), ["10.0.0.2:7733"], "and the round trips of the calls it already makes")
        equal(Facility.plot(bo, id: "x", remote: true, now: now).wire, nil, "nothing reported, nothing kept")
        equal(Facility.plot(ada, id: "here", remote: false, online: false, now: now).wire, nil, "an offline machine has no wire figures")

        equal(CampusScene.cardLoad([tenGig]).map { ($0 * 100).rounded() }, 33, "412 MB/s of a 10 GbE card is a third full")
        equal(CampusScene.cardLoad([NetworkCard(name: "wl", receivedPerSecond: 9, sentPerSecond: 9, wireless: true)]), nil, "no link speed, no fill")
        equal(CampusScene.host(of: "Studio.local:7733"), "studio.local", "a host without its port")
        equal(CampusScene.host(of: "[fe80::1]:7733"), "fe80::1", "an IPv6 host in brackets")
        equal(CampusScene.host(of: "fe80::1"), "fe80::1", "a bare IPv6 host keeps its colons")
        expect(!CampusScene.jittery(steady), "0.2 ms of jitter on 0.4 ms is steady")
        expect(CampusScene.jittery(NetworkTimings.Link(host: "", roundTripMs: 1, jitterMs: 12, calls: 5, lastAt: 0)), "12 ms of jitter on 1 ms is jittery")
        expect(!CampusScene.jittery(NetworkTimings.Link(host: "", roundTripMs: 0.2, jitterMs: 1.5, calls: 5, lastAt: 0)), "under 2 ms is never jittery")
        equal(CampusScene.parcelSize(1_000), 0.15, "1 KB is the smallest parcel")
        equal(CampusScene.parcelSize(100_000_000), 1, "100 MB the largest")
        equal(CampusScene.parcelSize(nil), 0.15, "an unknown size is small")
        expect(CampusScene.parcelSize(40_000_000) > CampusScene.parcelSize(40_000), "a bigger answer is a bigger parcel")

        // MARK: The campus, Work and Wire.
        var campus = CampusState(at: now)
        campus.plots = [plot, Facility.plot(bo, id: "10.0.0.2:7733", remote: true, now: now)]
        campus.facilities = Facility.facilities(ada, machineID: "here", now: now) + Facility.facilities(bo, machineID: "10.0.0.2:7733", now: now)
        let t = now.timeIntervalSince1970
        func seen(_ first: Double?, _ back: Double?, bytes: Int) -> ToolCalls.Sighting {
            ToolCalls.Sighting(witness: .proxy, seenOn: "", agent: "claude-code", session: "", tool: "mcp__files__read_all", rpc: "", start: 0,
                               end: 0, ok: true, bytesIn: 200, bytesOut: bytes, machine: "", firstMs: first, backMs: back, rttMs: 0.4)
        }
        let calls = [MCPTools.Call(server: "files", plot: "10.0.0.2:7733", from: "here", start: t - 12, end: t - 2, tool: "read_all",
                                   seenPassing: true, passing: seen(1500, 8500, bytes: 40_000_000)),
                     MCPTools.Call(server: "files", plot: "10.0.0.2:7733", from: "here", start: t - 30, end: t - 25, tool: "search",
                                   seenPassing: true, passing: seen(4900, 100, bytes: 2_000)),
                     MCPTools.Call(server: "files", plot: "10.0.0.2:7733", from: "here", start: t - 600, end: t - 590, tool: "old",
                                   seenPassing: true, passing: seen(100, 100, bytes: 2_000)),
                     MCPTools.Call(server: "files", plot: "10.0.0.2:7733", from: "here", start: t - 20, end: t - 19, tool: "told")]
        let server = MCPTools.Server(name: "files", host: "bo", port: 18931)
        let sites = MCPTools.sites([(server: server, agent: "claude-code", plot: "10.0.0.2:7733")], calls: calls,
                                   plots: ["here", "10.0.0.2:7733"], now: now)
        let wire = sites.first?.servers.first?.wire ?? []
        equal(wire.map(\.tool), ["search", "read_all"], "the last two minutes' proxy calls, oldest first; not older ones, not ones only the agent told")
        equal(wire.map(\.verdict), ["tool", "transfer"], "each with its verdict")
        equal(wire.last?.bytesOut, 40_000_000, "and its answer's size")
        campus.tools = sites

        let work = CampusScene.of(campus)
        let scene = work.wired(campus)
        equal(scene.plots.map(\.id), work.plots.map(\.id), "the same plots")
        equal(scene.buildings.map(\.id), work.buildings.map(\.id), "the same buildings, in the same places")
        expect(scene.buildings.allSatisfy { $0.lit <= 0.22 && $0.tone == "grey" && $0.streamDots == 0 && $0.badges.isEmpty }, "the buildings dim: the work is on the Work side")
        equal(scene.note, CampusScene.wireNote, "the note says what the Wire view shows")
        expect(scene.legend.contains { $0.tone == "teal" } && !scene.legend.contains { $0.tone == "lime" }, "the legend: parcels, and no helper line without a helper")
        let here = scene.plots[0], far = scene.plots[1]
        expect(here.sub.hasPrefix("10 GbE · ↓ 412 MB/s ↑ 38.0 MB/s"), "a machine's line is its card: \(here.sub)")
        expect(here.meters.first?.name == "enp5s0" && here.meters.first?.detail.contains("not one model's") == true, "its card first on its hover card, never split across models")
        equal((here.load * 100).rounded(), 33, "its tower as full as its busiest card")
        expect(here.panels.allSatisfy { $0.cells.allSatisfy { $0 == 0 } } && here.turbines.allSatisfy { $0.spin == 0 }, "the power yard is still")
        equal(far.sub, "0.4 ms from ada", "a machine that reports no cards still has the round trip to it")
        equal(CampusScene.wireLine(nil, trip: nil, from: ""), "network not reported", "and one with nothing says so")
        equal(scene.links.first?.tone, "green", "a steady round trip is a green road")

        equal(scene.totals.dropFirst().map { $0.figure + " " + $0.text },
              ["2 MCP calls, 40.0 MB back in 2 min", "412 MB/s in on ada, the busiest card"], "the tally tells the wire, not the work")
        equal(scene.totals.first, work.totals.first, "the machines' count stays first")
        let parcels = scene.couriers.filter { $0.tone == "teal" }
        equal(parcels.count, 1, "one parcel line from the agent's machine to the workshop")
        if let line = parcels.first {
            equal(line.sizes?.count, 2, "a parcel each")
            expect((line.sizes?[1] ?? 0) > (line.sizes?[0] ?? 1), "the 40 MB answer is the bigger one")
            equal(line.speed, 0, "parcels stand still: each is a call that ended")
            equal(line.title, "2 MCP calls · 40.0 MB back", "titled by their calls and sizes")
            equal(line.sub, "ada → bo", "from the agent's machine to the server's")
            equal(line.rows.first?.first, "40.0 MB", "the newest first")
            expect(line.rows.first?.last?.contains("mostly a large transfer") == true, "with its verdict: \(line.rows)")
            expect(line.rows.last?.last?.contains("mostly the tool") == true, "and the tool's: \(line.rows)")
            equal(line.opens, scene.buildings.first { $0.art == "tools" }?.id, "a click opens the workshop")
        }

        // Jitter turns the road amber; resends put a chip on the machine.
        var shaky = campus
        shaky.plots[0].wire?.links = [NetworkTimings.Link(host: "10.0.0.2", roundTripMs: 1, jitterMs: 20, calls: 5, lastAt: t)]
        shaky.plots[0].wire?.resendPercent = 6
        let rough = CampusScene.of(shaky).wired(shaky)
        equal(rough.links.first?.tone, "amber", "a jittery round trip is an amber road")
        equal(rough.plots[0].chip, "Resending 6%", "resends past 2% are said on the machine")
        expect(rough.plots[0].hot, "and past 5% it is hot")
        equal(rough.totals.last?.text, "resent on ada", "the tally names the machine resending most")
        expect(rough.plots[0].meters.contains { $0.name == "Resends" && $0.tone == "red" }, "with a row on its hover card")

        // A replay keeps no network figures, and says so rather than showing quiet machines.
        let then = work.wired(campus, live: false)
        expect(then.plots.allSatisfy { $0.sub == "network figures aren't kept for replays" }, "a replay says it has no wire figures")

        // The scene goes out to the apps as JSON, and a Work scene has no tone on its roads nor sizes on its couriers.
        let sent = (try? JSONEncoder().encode(scene)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        expect(sent.contains("\"tone\":\"green\"") && sent.contains("\"sizes\":["), "roads carry their tone and parcels their sizes to the apps")
        expect(work.links.allSatisfy { $0.tone == nil } && work.couriers.allSatisfy { $0.sizes == nil }, "Work's roads and couriers are as before")
    }
}
