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
