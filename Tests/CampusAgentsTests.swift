import Foundation

/// Coding agents on the campus: a house per agent where it runs, a window per session, and a beam to the building
/// each session waits on (none for what the agent does on its own).
extension Tests {
    static func campusAgents() {
        let now = Date()
        func item(_ kind: String, agent: String = "claude-code", session: String = "s1", name: String, server: String? = nil,
                  ago: Double, ended: Double? = nil, ok: Bool? = nil, late: Bool? = nil, sub: Bool? = nil, machine: String? = nil) -> AgentLive.Item {
            var found = AgentLive.Item(kind: kind, agent: agent, session: session, name: name, server: server,
                                       start: now.addingTimeInterval(-ago), end: ended.map { now.addingTimeInterval(-$0) })
            found.ok = ok; found.late = late; found.subagent = sub; found.machine = machine; found.project = "tokenmeter"
            return found
        }
        let place: (AgentLive.Item) -> CampusAgents.Place? = { item in
            switch item.machine {
            case "dev-box": return CampusAgents.Place(plot: "here", place: "docker", machine: "dev-box")
            case "ubuntu-vm": return CampusAgents.Place(plot: "studio", place: "vm", machine: "ubuntu-vm")
            case "lost": return nil
            default: return CampusAgents.Place(plot: "here", place: "", machine: "")
            }
        }
        let target: (AgentLive.Item, CampusAgents.Place) -> String = { item, _ in
            item.kind == "step" ? "here|127.0.0.1:8080|llama.cpp" : item.server == "search" ? "tools|studio" : ""
        }
        let running = [
            item("task", name: "Task", ago: 60),
            item("step", name: "qwen3", server: "localhost:8080", ago: 8),
            item("task", session: "s2", name: "Task", ago: 90),
            item("tool", session: "s2", name: "Bash", ago: 41, late: true),
            item("tool", session: "s1", name: "find", server: "search", ago: 1, sub: true),
            item("task", agent: "codex", session: "c1", name: "Task", ago: 30, machine: "dev-box"),
            item("task", agent: "opencode", session: "o1", name: "Task", ago: 5, machine: "lost"),
        ]
        let recent = [
            item("task", agent: "opencode", session: "o2", name: "Task", ago: 400, ended: 180, ok: true),
            item("task", agent: "pi", session: "p1", name: "Task", ago: 900, ended: 600, ok: false),
            item("task", agent: "hermes", session: "h1", name: "Task", ago: 4000, ended: 3600, ok: true),
        ]
        let sites = CampusAgents.sites(running: running, recent: recent, now: now, locate: place, target: target)
        equal(sites.map(\.agent), ["claude-code", "hermes", "opencode", "pi", "codex"], "one house per agent and place, the machine's own first")
        let claude = sites.first { $0.agent == "claude-code" }!
        equal(claude.sessions.map(\.state), ["model", "late", "tool"], "waiting on a model, a local tool past its time, a subagent in an MCP call")
        equal(claude.sessions.map(\.target), ["here|127.0.0.1:8080|llama.cpp", "", "tools|studio"], "only model and MCP calls aim somewhere")
        equal(claude.sessions.map(\.subagent), [false, false, true], "the subagent's call is kept apart")
        equal(claude.sessions[2].doing, "search.find", "an MCP call names its server and tool")
        equal(sites.first { $0.agent == "codex" }?.sessions.map(\.state), ["inside"], "a task with nothing called is the agent working on its own")
        equal(sites.first { $0.agent == "codex" }?.place, "docker", "and it is in its container")
        equal(sites.first { $0.agent == "opencode" }?.sessions.map(\.state), ["you"], "a task that ended lately hands back to the user")
        equal(sites.first { $0.agent == "pi" }?.sessions.map(\.state), ["failed"], "or failed")
        equal(sites.first { $0.agent == "hermes" }?.sessions.count, 0, "an hour ago is no session, but the house stays")
        let later = CampusAgents.sites(running: [], recent: [], now: now.addingTimeInterval(60), known: sites, locate: place, target: target)
        equal(later.count, sites.count, "agents keep their houses between sessions")
        expect(later.allSatisfy { $0.sessions.isEmpty }, "with nothing lit")
        equal(CampusAgents.sites(running: [], recent: [], now: now.addingTimeInterval(CampusAgents.keptFor + 60), known: sites,
                                 locate: place, target: target).count, 0, "and lose them after hours of nothing")

        var proxied = item("tool", agent: "goose", session: "g1", name: "find", server: "search", ago: 2)
        proxied.via = "mcp-proxy"
        expect(!CampusAgents.sites(running: [proxied], recent: [], now: now, locate: place, target: target).contains { $0.agent == "goose" },
               "an MCP Proxy's call alone builds no house: the proxy may stand on the tool's machine")
        equal(CampusAgents.sites(running: running + [proxied], recent: recent, now: now, locate: place, target: target).map(\.agent),
              sites.map(\.agent), "nor changes the others")

        // An MCP call of a second is over before the campus is built again: its beam stays a moment.
        let quick = [item("step", agent: "goose", session: "g2", name: "qwen3", server: "localhost:8080", ago: 1),
                     item("tool", agent: "goose", session: "g2", name: "find", server: "search", ago: 4, ended: 3),
                     item("tool", agent: "goose", session: "g2", name: "find", server: "search", ago: 30, ended: 29)]
        let goose = CampusAgents.sites(running: [quick[0]], recent: Array(quick.dropFirst()), now: now, locate: place, target: target)
            .first { $0.agent == "goose" }?.sessions.first
        equal(goose?.state, "model", "the session waits on its model now")
        equal(goose?.lately, ["tools|studio"], "and the MCP call it just made keeps its beam a moment; one long over doesn't")

        // Where a request's server is.
        equal(CampusAgents.hostPort("studio.local:8000")?.host, "studio.local", "a server key's host")
        equal(CampusAgents.hostPort("[::1]:8080")?.port, 8080, "and port, IPv6 too")
        expect(CampusAgents.isLoopback("host.docker.internal"), "a container's way to its machine is that machine")
        var report = StatusReport(host: "studio", time: now)
        report.servers = [StatusReport.Server(id: "omlx:8010:a", engine: "oMLX", model: "qwen3-coder", host: "127.0.0.1", port: 8010, status: "online"),
                          StatusReport.Server(id: "omlx:8010:b", engine: "oMLX", model: "bge-m3", host: "127.0.0.1", port: 8010, status: "online")]
        let facilities = Facility.facilities(report, machineID: "studio", now: now)
        equal(facilities.count, 2, "a building per model")
        equal(CampusAgents.facility(plot: "studio", port: 8010, model: "bge-m3", in: facilities), facilities[1].id, "the building of the model asked for")
        equal(CampusAgents.facility(plot: "studio", port: 8010, model: "other", in: facilities), facilities[0].id, "else the server's first")
        equal(CampusAgents.facility(plot: "here", port: 8010, model: "", in: facilities), "", "nothing on another plot")
        equal(CampusAgents.mark("claude-code"), "CC", "each agent has its mark")
        equal(CampusAgents.mark("new-agent"), "NA", "an unknown one its initials")

        // MARK: On the campus
        var forge = StatusReport(host: "forge", time: now)
        forge.servers = [StatusReport.Server(id: "llama:8080:q", engine: "llama.cpp", model: "qwen3", host: "127.0.0.1", port: 8080, status: "online")]
        forge.system.memoryTotalGB = 64
        var campus = CampusState(at: now)
        campus.plots = [Facility.plot(forge, id: "here", remote: false, now: now)]
        campus.facilities = Facility.facilities(forge, machineID: "here", now: now)
        let plain = CampusScene.of(campus)
        equal(plain.plots[0].houses.count, 0, "no agents, no houses")
        expect(!plain.legend.contains { $0.label.hasPrefix("A house") }, "and no word of them in the legend")
        let building = campus.facilities[0].id
        campus.agents = [
            AgentSite(plot: "here", agent: "claude-code", place: "", machine: "", sessions: [
                AgentSite.Session(id: "s1", state: "model", doing: "qwen3", seconds: 8, target: building),
                AgentSite.Session(id: "s2", state: "inside", doing: "Bash", seconds: 3),
                AgentSite.Session(id: "s3", state: "tool", doing: "search.find", seconds: 1, target: "tools|here", subagent: true),
            ], lastSeen: now),
            AgentSite(plot: "here", agent: "codex", place: "docker", machine: "dev-box",
                      sessions: [AgentSite.Session(id: "c1", state: "model", target: building)], lastSeen: now),
            AgentSite(plot: "here", agent: "pi", place: "vm", machine: "ubuntu-vm",
                      sessions: [AgentSite.Session(id: "p1", state: "you", seconds: 120, lately: [building])], lastSeen: now),
        ]
        let scene = CampusScene.of(campus)
        let houses = scene.plots[0].houses
        equal(houses.map(\.shape), ["house", "container", "vm"], "a house, a container for Docker, a glass case for a VM")
        equal(houses[0].windows.map(\.tone), ["violet", "ink"], "a window per session, in its state")
        equal(houses[0].annexes.map(\.tone), ["teal"], "a subagent's annex")
        equal(houses[2].windows.map(\.lit), [false], "waiting for the user is an unlit window")
        expect(houses[2].glass != nil && houses[1].glass == nil, "only the VM has its case")
        expect(scene.plots[0].width > plain.plots[0].width || scene.plots[0].depth > plain.plots[0].depth, "the yard makes room for them")
        let yard = houses.map { $0.glass ?? $0.block }
        for (one, other) in zip(yard, yard.dropFirst()) { expect(one.y + one.d <= other.y, "houses stand one behind the other, apart") }
        expect(scene.plots[0].tags.contains { $0.text == "Codex" && $0.second.hasPrefix("Docker · dev-box") }, "each has its name on the ground")
        equal(scene.beams.map(\.target), [building, building, building],
              "beams go to the model, one per house; none for the Bash run or the workshop that isn't there; one stays for a call just over, its window unlit or not")
        equal(scene.beams.map(\.tone), ["violet", "violet", "teal"], "violet for a model, teal for an MCP call")
        expect(scene.busy, "a beam is something moving")
        expect(scene.legend.contains { $0.label.hasPrefix("A house") }, "the legend says what a house is")
        expect(houses[0].sub.contains("waiting on qwen3"), "the hover card says what each session does")

        let plot = scene.plots[0]
        expect(houses.allSatisfy { ($0.glass ?? $0.block).x + ($0.glass ?? $0.block).w <= plot.x + plot.width
            && ($0.glass ?? $0.block).y + ($0.glass ?? $0.block).d <= plot.y + plot.depth }, "the houses stand on the plot")
        let standing = scene.buildings.map(\.block) + plot.towers.map(\.block)
        expect(plot.trees.allSatisfy { tree in !houses.contains { ($0.glass ?? $0.block).holds(tree, pad: 0.2) } && !standing.contains { $0.holds(tree, pad: 0.2) } },
               "no tree grows in a house")

        let view = CampusProjection(scene: scene, width: 1100, height: 640)
        var painter = CampusPainter(scene: scene, view: view, clock: 2)
        let inks = painter.paint()
        let words = inks.compactMap { ink -> String? in if case .text(_, let words, _, _, _, _) = ink { return words }; return nil }
        expect(words.contains("CC") && words.contains("CX") && words.contains("PI"), "each house has its mark")
        let dashed = inks.filter { ink in if case .shape(let points, false, _, _, _, let dash, _) = ink { return points.count == 25 && dash == [5, 8] }; return false }
        equal(dashed.count, 3, "and each beam its running dashes")
        let top = houses[0].top()
        let tip = view.point(top.spot.x, top.spot.y, top.z)
        expect(view.part(at: (tip.x, tip.y + 12), in: scene)?.title == "Claude Code", "hovering a house names its agent")
        var offline = campus
        offline.plots[0].online = false
        expect(CampusScene.of(offline).beams.isEmpty, "a machine that isn't answering sends no beams")
    }
}
