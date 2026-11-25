import Foundation

/// MCP tools: a tool call's server from its name, the server's machine from the agent's list, and tool time by server.
extension Tests {
    static func toolHosts() {
        typealias Server = MCPTools.Server
        // What a reporter sends is cut down again on arrival.
        let sent: [[String: Any]] = [
            ["name": "search", "host": "MCP-Box.local", "port": 8931],
            ["name": "files", "command": "/usr/local/bin/npx -y server --token SECRET"],
            ["name": "github", "url": "https://api.githubcopilot.com/mcp/?key=SECRET"],
            ["name": "bad", "host": "user:pass@host/path"],
            ["name": "search", "host": "other", "port": 1],
            ["host": "nameless"],
        ]
        let servers = MCPTools.servers(sent)
        equal(servers.map(\.name), ["search", "files", "github", "bad"], "one entry per name, the nameless one dropped")
        equal(servers[0], Server(name: "search", host: "mcp-box.local", port: 8931), "a host and port")
        equal(servers[1], Server(name: "files", command: "npx"), "a command keeps its program's name only")
        equal(servers[2], Server(name: "github", host: "api.githubcopilot.com", port: 443), "a URL keeps its host and its scheme's port")
        equal(servers[3], Server(name: "bad"), "a host that isn't one is dropped")
        expect(!String(describing: servers).contains("SECRET"), "nothing else is kept")
        equal(MCPTools.servers("nonsense").count, 0, "anything that isn't a list is none")
        let report = AgentReport.parse(Data(#"{"v":2,"event":"mcp_servers","agent":"claude-code","machine":"dev-box","servers":[{"name":"search","host":"mcp-box","port":8931}]}"#.utf8))
        equal(report?.event, .mcpServers, "the report that carries the list")
        equal(report?.servers, [Server(name: "search", host: "mcp-box", port: 8931)], "its servers")
        equal(report?.machine, "dev-box", "and the agent's machine")

        // Names.
        func split(_ tool: String, _ known: [String] = []) -> String {
            MCPTools.split(tool: tool, servers: known).map { "\($0.server)|\($0.tool)" } ?? "-"
        }
        equal(split("mcp__github__create_issue"), "github|create_issue", "Claude Code, Codex, Pi: mcp__server__tool")
        equal(split("mcp__my_search__find", ["my_search"]), "my_search|find", "a server with an underscore, by the list")
        equal(split("mcp__search_web_find", ["search", "search_web"]), "search_web|find", "oh-my-pi: mcp__server_tool, the longest server that fits")
        equal(split("mcp__search_find"), "search|find", "oh-my-pi without a list: up to the first underscore")
        equal(split("mcp_wiki_lookup", ["wiki"]), "wiki|lookup", "Hermes's other reading, with the list")
        equal(split("mcp_wiki_lookup"), "-", "and not without it")
        equal(split("github_create_issue", ["github"]), "github|create_issue", "Vibe and OpenCode: server_tool, only with the list")
        equal(split("github_create_issue"), "-", "which without the list is a tool of the agent's own")
        equal(split("bash", ["github"]), "-", "a built-in tool")
        equal(split("Bash"), "-", "another")
        equal(split("mcp__my_server__run", ["My Server"]), "My Server|run", "a server's name as agents fold it")

        // Places.
        let this = MCPTools.Machine(id: "me", name: "forge", hosts: ["192.168.1.20", "forge.local"])
        let members = [MCPTools.Machine(id: "m1", name: "mcp-box", hosts: ["192.168.1.44", "mcp-box.local"]),
                       MCPTools.Machine(id: "m2", name: "Studio", hosts: ["studio.local"])]
        func place(_ server: Server?, agent: String = "", home: String = "") -> String {
            let place = MCPTools.place(server, agentMachine: agent, home: home, this: this, members: members)
            return "\(place.kind):\(place.machine)"
        }
        equal(place(Server(name: "files", command: "npx")), "here:forge", "a program the agent starts runs on the agent's machine")
        equal(place(Server(name: "local", host: "127.0.0.1", port: 9000)), "here:forge", "as does a server on its loopback")
        equal(place(Server(name: "search", host: "mcp-box.local", port: 8931)), "member:mcp-box", "a member, by an address it goes by")
        equal(place(Server(name: "search", host: "192.168.1.44", port: 8931)), "member:mcp-box", "or by its number")
        equal(place(Server(name: "s", host: "STUDIO", port: 1)), "member:Studio", "or by its name, whatever the case")
        equal(place(Server(name: "s", host: "forge.local", port: 1)), "here:forge", "this machine by its own name")
        equal(place(Server(name: "github", host: "api.githubcopilot.com", port: 443)), "outside:api.githubcopilot.com", "a host that is no member")
        equal(place(Server(name: "files", command: "npx"), agent: "dev-box"), "elsewhere:dev-box", "an agent in a container: its programs run there")
        equal(place(Server(name: "files", command: "npx"), agent: "studio"), "member:Studio", "an agent on a member")
        equal(place(Server(name: "files", command: "npx"), home: "Studio"), "member:Studio", "a list another member took in: that member's agent")
        equal(place(nil), "unknown:", "a server no list names")
        equal(MCPTools.host(ofAddress: "studio.local:7733"), "studio.local", "an address's host")
        equal(MCPTools.host(ofAddress: "[fe80::1]:7733"), "fe80::1", "with brackets")
        equal(MCPTools.host(ofAddress: "10.0.0.2"), "10.0.0.2", "without a port")

        // Lists.
        let first = MCPTools.List(agent: "claude-code", machine: "", servers: [Server(name: "a", command: "x")], time: 100)
        var lists = MCPTools.noting(first, in: [], now: 100)
        lists = MCPTools.noting(MCPTools.List(agent: "claude-code", machine: "dev-box", servers: [Server(name: "b", command: "y")], time: 200), in: lists, now: 200)
        lists = MCPTools.noting(MCPTools.List(agent: "claude-code", machine: "", servers: [Server(name: "c", command: "z")], time: 300), in: lists, now: 300)
        equal(lists.count, 2, "one list per agent and machine, the latest kept")
        equal(MCPTools.list(for: "claude-code", machine: "", in: lists)?.servers.first?.name, "c", "this machine's agent")
        equal(MCPTools.list(for: "claude-code", machine: "dev-box", in: lists)?.servers.first?.name, "b", "the container's")
        expect(MCPTools.list(for: "codex", machine: "", in: lists) == nil, "another agent has none")
        equal(MCPTools.noting(first, in: lists, now: 300 + 31 * 86_400).count, 1, "a list not sent for a month is forgotten")

        // A session's tool time by server.
        let t0 = Date(timeIntervalSince1970: 1_795_000_000)
        func at(_ seconds: Double) -> Double { t0.addingTimeInterval(seconds).timeIntervalSince1970 }
        let replies = [SavedReply(time: at(10), agent: "claude-code", session: "s1", server: "127.0.0.1:8080", model: "m", prompt: 100, output: 10, durationMs: 9000, stop: "tool_use"),
                       SavedReply(time: at(60), agent: "claude-code", session: "s1", server: "127.0.0.1:8080", model: "m", prompt: 200, output: 10, durationMs: 5000, stop: "end_turn")]
        let events: [SavedReply] = [
            .event("tool_start", at: at(11), agent: "claude-code", session: "s1", tool: "mcp__search__find", callId: "a"),
            .event("tool_end", at: at(31), agent: "claude-code", session: "s1", tool: "mcp__search__find", callId: "a", ok: true),
            .event("tool_start", at: at(32), agent: "claude-code", session: "s1", tool: "mcp__search__fetch", callId: "b"),
            .event("tool_end", at: at(42), agent: "claude-code", session: "s1", tool: "mcp__search__fetch", callId: "b", ok: false),
            .event("tool_start", at: at(43), agent: "claude-code", session: "s1", tool: "Bash", callId: "c"),
            .event("tool_end", at: at(48), agent: "claude-code", session: "s1", tool: "Bash", callId: "c", ok: true),
            .event("tool_start", at: at(49), agent: "claude-code", session: "s1", tool: "mcp__files__read", callId: "d"),
            .event("tool_end", at: at(50), agent: "claude-code", session: "s1", tool: "mcp__files__read", callId: "d", ok: true),
        ]
        let known = [Server(name: "search", host: "mcp-box.local", port: 8931), Server(name: "files", command: "npx")]
        let places = XRay.ToolPlaces(locate: { tool in
            guard let split = MCPTools.split(tool: tool, servers: known.map(\.name)) else { return nil }
            return MCPTools.Located(server: split.server, tool: split.tool,
                                    place: MCPTools.place(known.first { $0.name == split.server }, agentMachine: "", this: this, members: members))
        }, agent: MCPTools.Place(kind: "here", machine: "forge"))
        let group = XRay.groups(replies: replies + events, rows: [], since: t0.addingTimeInterval(-60))[0]
        let story = XRay.story(group, places: places)
        equal(story.toolServers.map(\.server), ["search", "", "files"], "a row per server, the longest first, and one for the agent's own tools")
        let search = story.toolServers[0]
        equal(search.place, MCPTools.Place(kind: "member", machine: "mcp-box", member: "m1"), "the machine the server runs on")
        expect(abs(search.seconds - 30) < 0.01 && search.runs == 2 && search.failed == 1, "its runs added up")
        equal(search.tools, ["find", "fetch"], "its tools by their own names, the longest first")
        equal(story.toolServers[1].place.machine, "forge", "the agent's own tools run where the agent does")
        equal(story.toolServers[2].place.kind, "here", "a program the agent starts")
        equal(story.tools.first?.server, "search", "each run carries its server")
        equal(story.tools.first?.serverTool, "find", "and the tool's own name")
        equal(story.toolTotals.map(\.name).sorted(), ["Bash", "mcp__files__read", "mcp__search__fetch", "mcp__search__find"], "the totals by tool stay as they were")
        equal(XRay.story(group).toolServers.count, 0, "without lists nothing is split")
        let plain = XRay.groups(replies: replies + Array(events[4...5]), rows: [], since: t0.addingTimeInterval(-60))[0]
        equal(XRay.story(plain, places: places).toolServers.count, 0, "a session without MCP tools gets no rows by server")
        let saved = SavedReply(AgentReport.parse(Data(#"{"v":2,"event":"tool_start","agent":"x","session":"s","tool":"t","machine":"dev-box"}"#.utf8))!)
        equal(saved.machine, "dev-box", "an event keeps the agent's machine")
    }
}

/// The Doctor's cause "waiting on a tool host": what agents waited on an MCP server, and what its machine was doing.
extension Tests {
    static func toolWaits() {
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        func at(_ seconds: Double) -> Date { now.addingTimeInterval(seconds) }
        let box = MCPTools.Place(kind: "member", machine: "mcp-box", member: "m1")
        let here = MCPTools.Place(kind: "here", machine: "forge")
        func run(_ name: String, _ start: Double, _ end: Double, server: String?, place: MCPTools.Place?, ok: Bool = true) -> XRay.ToolRun {
            XRay.ToolRun(name: name, start: at(start), end: at(end), ok: ok, server: server, serverTool: name, place: place)
        }
        // Twenty minutes of work in the last hour: 5 of the model, 12 on search, 3 on the agent's own tools.
        let session = MCPTools.Work(agent: "claude-code", calls: [(at(-1500), at(-1320)), (at(-600), at(-480))],
                                    tools: [run("find", -1300, -900, server: "search", place: box), run("fetch", -880, -560, server: "search", place: box, ok: false),
                                            run("bash", -470, -290, server: nil, place: nil), run("old", -7200, -7000, server: "search", place: box)])
        let busy = (0..<60).map { MachineSample(time: at(Double(-$0) * 60), cpu: $0 >= 9 && $0 <= 22 ? 97 : 10, pressure: 1) }
        let waits = MCPTools.waits([session], now: now) { $0.kind == "member" ? busy : nil }
        equal(waits.count, 1, "one wait per MCP server; the agent's own tools aren't one")
        let wait = waits[0]
        expect(abs(wait.seconds - 720) < 0.01 && wait.runs == 2 && wait.failed == 1, "the calls of the last hour: 12 minutes in 2 calls, got \(wait.seconds)")
        expect(abs(wait.working - 1200) < 0.01, "against the working time of the same sessions: 20 minutes, got \(wait.working)")
        expect(abs(wait.share - 0.6) < 0.001, "60% of the working time")
        expect((wait.hostCPU ?? 0) > 90, "the host's processor during the calls, not over the whole hour: \(wait.hostCPU ?? -1)")
        equal(wait.agents, ["claude-code"], "who waited")

        let found = Doctor.toolHosts(waits)
        equal(found.count, 1, "one finding")
        equal(found.first?.title, "Waiting on a tool host", "a busy host is the cause")
        equal(found.first?.severity, 2, "slowing things down now")
        equal(found.first?.kind, "toolHost", "its kind")
        equal(found.first?.subject, "search", "about the server")
        expect(found.first?.evidence.contains("60% of claude-code's working time") == true && found.first?.evidence.contains("which runs on mcp-box") == true
               && found.first?.evidence.contains("mcp-box's processor was at 97%") == true && found.first?.evidence.contains("1 of the calls failed") == true,
               "the figures it rests on: \(found.first?.evidence ?? "")")

        // The same wait with the host at ease: said, but as the server's own slowness.
        let calm = MCPTools.waits([session], now: now) { _ in busy.map { MachineSample(time: $0.time, cpu: 12, pressure: 1) } }
        let quiet = Doctor.toolHosts(calm)
        equal(quiet.first?.title, "Most of the time goes to a tool", "a host with room isn't blamed")
        equal(quiet.first?.severity, 1, "worth knowing")
        expect(quiet.first?.evidence.contains("the machine had room") == true, "and says so")
        // A host short of memory counts as busy.
        let squeezed = MCPTools.waits([session], now: now) { _ in busy.map { MachineSample(time: $0.time, cpu: 20, pressure: 4) } }
        expect(Doctor.toolHosts(squeezed).first?.evidence.contains("short of memory") == true, "memory pressure on the host")
        // Out of sight.
        var outside = wait
        outside.place = MCPTools.Place(kind: "outside", machine: "api.example.com")
        outside.hostCPU = nil
        expect(Doctor.toolHosts([outside]).first?.evidence.contains("Tokenmeter doesn't run there") == true, "a server outside the mesh")
        // Too little to say anything: a small share, a short wait, or a middling share with the host at ease.
        var small = wait
        small.working = 4000
        equal(Doctor.toolHosts([small]).count, 0, "18% of the working time is no finding")
        var short = wait
        short.seconds = 40
        short.working = 50
        equal(Doctor.toolHosts([short]).count, 0, "nor are forty seconds")
        var middling = calm[0]
        middling.working = 1600
        equal(Doctor.toolHosts([middling]).count, 0, "45% with the host at ease isn't said")
        middling.hostCPU = 96
        equal(Doctor.toolHosts([middling]).count, 1, "45% with the host busy is")
        var own = wait
        own.place = here
        expect(Doctor.toolHosts([own]).first?.evidence.contains("This machine's processor was at 97%") == true, "a server on this machine")
        equal(MCPTools.waits([], now: now) { _ in nil }.count, 0, "no sessions, no waits")
        equal(Doctor.diagnose(Doctor.Input(toolWaits: waits, now: now)).first?.kind, "toolHost", "the Doctor says it with nothing else to look at")
    }
}

/// MCP servers in the Machine Room: a workshop on the plot of the machine they run on, teal tiles from the
/// agent's machine while a call runs, a drawer, and what a recorded frame keeps of it.
extension Tests {
    static func toolRoom() {
        let now = Date(), stamp = now.timeIntervalSince1970
        func event(_ kind: String, _ tool: String, _ call: String, ago: Double, ok: Bool? = nil) -> SavedReply {
            var reply = SavedReply(time: stamp - ago, agent: "claude-code", session: "s1", server: "", model: "")
            reply.kind = kind; reply.tool = tool; reply.callId = call; reply.ok = ok
            return reply
        }
        // search runs on bo, files on this machine; one search call still runs, one took 20 s, a files call failed.
        let events = [event("tool_start", "mcp__search__find", "a", ago: 100), event("tool_end", "mcp__search__find", "a", ago: 80, ok: true),
                      event("tool_start", "mcp__files__read", "b", ago: 70), event("tool_end", "mcp__files__read", "b", ago: 68, ok: false),
                      event("tool_start", "bash", "c", ago: 60), event("tool_end", "bash", "c", ago: 50, ok: true),
                      event("tool_start", "mcp__search__find", "d", ago: 12),
                      event("tool_start", "mcp__search__find", "lost", ago: 3000)]
        let calls = MCPTools.calls(events) { event in
            guard let split = MCPTools.split(tool: event.tool ?? "", servers: ["search", "files"]) else { return nil }
            return (split.server, split.server == "search" ? "10.0.0.2:7733" : "here", "here")
        }
        equal(calls.count, 4, "the agent's own tool is no MCP call")
        let finished = calls.first { $0.end != nil }
        equal(finished.flatMap { call in call.end.map { $0 - call.start } }, 20, "a call's start and end are paired by its id")
        let placed: [(server: MCPTools.Server, agent: String, plot: String)] = [
            (MCPTools.Server(name: "search", host: "bo", port: 18931), "claude-code", "10.0.0.2:7733"),
            (MCPTools.Server(name: "files", command: "npx"), "claude-code", "here"),
            (MCPTools.Server(name: "search", host: "bo", port: 18931), "codex", "10.0.0.2:7733"),
            (MCPTools.Server(name: "github", host: "api.example.com", port: 443), "codex", "nowhere")]
        let sites = MCPTools.sites(placed, calls: calls, plots: ["here", "10.0.0.2:7733"], now: now)
        equal(sites.map(\.plot), ["here", "10.0.0.2:7733"], "a workshop for each machine with servers, in the campus's order")
        let search = sites.last?.servers.first
        equal(search?.agents, ["claude-code", "codex"], "a server two agents use is listed once")
        equal(search?.runs, 1, "one finished call")
        equal(search.map { Int($0.seconds.rounded()) }, 20, "of twenty seconds")
        equal(search?.running, 1, "one still running; the one with no end for 50 minutes is taken as lost")
        equal(search?.from, ["here"], "from this machine's agent")
        equal(search?.detail, "port 18931", "a server on a port says which")
        equal(sites.first?.servers.first?.failed, 1, "a failed call is counted")
        equal(sites.first?.servers.first?.detail, "npx, started by the agent", "a program says what starts it")
        equal(MCPTools.sites(placed, calls: [], plots: ["here"], now: now).count, 1, "a machine off the campus has no workshop")

        // MARK: On the campus.
        func report(_ host: String) -> StatusReport {
            var report = StatusReport(host: host, time: now)
            var card = StatusReport.Server(id: "llama:8080:m", engine: "llama.cpp", model: "m", host: "127.0.0.1", port: 8080, status: "online")
            card.activeRequests = 1; card.slots = 2; card.generationTPS = 30
            report.servers = [card]
            return report
        }
        var campus = CampusState(at: now)
        campus.plots = [Facility.plot(report("ada"), id: "here", remote: false, now: now),
                        Facility.plot(report("bo"), id: "10.0.0.2:7733", remote: true, now: now)]
        campus.facilities = Facility.facilities(report("ada"), machineID: "here", now: now)
            + Facility.facilities(report("bo"), machineID: "10.0.0.2:7733", now: now)
        let plain = CampusScene.of(campus)
        expect(!plain.buildings.contains { $0.art == "tools" } && !plain.legend.contains { $0.tone == "teal" }, "no servers: no workshop, no teal in the legend")
        campus.tools = sites
        let scene = CampusScene.of(campus)
        let shops = scene.buildings.filter { $0.art == "tools" }
        equal(shops.map(\.plot), ["here", "10.0.0.2:7733"], "a workshop on each machine's plot")
        equal(scene.buildings.count, plain.buildings.count + 2, "beside the models' buildings")
        guard let busy = shops.last, let quiet = shops.first else { return }
        equal(busy.state, "working", "working while an agent waits on a call")
        equal(busy.tone, "teal", "teal")
        equal(busy.model, "search", "named after its server")
        expect(busy.line.contains("1 call running"), "its label says a call is running: \(busy.line)")
        equal(quiet.state, "idle", "quiet with none")
        expect(quiet.line.contains("in the last hour"), "its label says the hour's tool time: \(quiet.line)")
        expect(busy.meters.contains { $0.name == "search" && $0.text == "1 running" && $0.detail.contains("claude-code, codex") }, "its card lists the server and its agents")
        expect(busy.path.isEmpty && busy.streamDots == 0 && busy.queue == -1, "with no stream or queue of its own")
        equal(scene.couriers.count, 1, "one stream of tiles, for the server with a call running")
        if let courier = scene.couriers.first {
            equal(courier.tone, "teal", "teal")
            equal(courier.opens, busy.id, "a click on them opens the workshop")
            expect(courier.sub.contains("ada → bo"), "from the agent's machine to the server's: \(courier.sub)")
            expect(!courier.from.isEmpty && courier.from == scene.buildings.first { $0.plot == "here" && $0.art != "tools" }?.id, "they leave from the model's door on the agent's machine")
            expect(courier.path.count >= 2, "along the roads")
        }
        expect(scene.legend.contains { $0.tone == "teal" }, "teal is in the legend")
        expect(scene.moving, "something moves")
        expect(CampusScene.standsAlone(busy.id), "a workshop isn't one of the owner's buildings to move")

        // The agent's machine isn't on the campus: the tiles come in from off the workshop's plot.
        var far = campus
        far.tools?[1].servers[0].from = []
        let away = CampusScene.of(far).couriers.first
        equal(away?.from, "", "no building to leave from")
        expect((away?.path.first?.x ?? 0) < (scene.plots.last?.x ?? 0), "so they come in from off the plot")

        // MARK: The drawer, and a recorded frame.
        let drawers = RoomDrawers.all(campus, now: now)
        let drawer = drawers.first { $0.id == busy.id }
        equal(drawer?.kind, "tools", "the workshop opens a drawer")
        equal(drawer?.state, "1 call running now", "saying what runs")
        expect(drawer?.sections.first { $0.id == "time" }?.rows.contains { $0.name == "search" && $0.text.contains("1 call · 20 s") } ?? false, "with the hour's tool time")
        let frame = RoomFrame(campus)
        equal(frame.tools?.last?.servers.first?.running, 1, "a frame keeps the calls running")
        equal(frame.tools?.last?.servers.first?.runs, 0, "and none of the hour's figures")
        var later = campus
        later.tools?[1].servers[0].running = 0
        expect(RoomFrame(later).differs(from: frame), "a call ending is worth a frame")
        later.tools?[1].servers[0].running = 1
        later.tools?[1].servers[0].seconds += 5
        expect(!RoomFrame(later).differs(from: frame), "the hour's figures moving isn't")
        let replayed = CampusScene.of(RoomReplay.state(frame))
        equal(replayed.buildings.filter { $0.art == "tools" }.count, 2, "a replayed moment has the workshops")
        equal(replayed.couriers.count, 1, "and the calls running then")
    }
}
