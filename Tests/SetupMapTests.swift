import Foundation

/// The Setup page's picture and Welcome's tour (App/SetupMap.swift).
extension Tests {
    static func setupMap() {
        typealias Inputs = SetupMap.Inputs
        let now = 1_800_000_000.0

        // Nothing at all: an empty picture that says why, and Gizmo with nothing to do.
        var empty = Inputs(machine: "forge", now: now)
        var answer = SetupMap.answer(empty)
        expect(answer.empty != nil && answer.sheet.nodes.map(\.kind) == ["service"], "with no agent, only the service is drawn and the page says why")
        equal(answer.cards.map(\.title), ["Reporter", "Engine Proxy", "MCP Proxy"], "one card per part")
        equal(answer.cards[1].action, "add-engine", "with no server, the Engine Proxy card offers to add one")

        // Claude Code reports, calls llama.cpp through the Engine Proxy on 8081, and names a search server it calls directly.
        var inputs = Inputs(machine: "forge", servicePort: 7733, now: now)
        inputs.reporters = [.init(id: "claude-code", title: "Claude Code", state: "installed"), .init(id: "codex", title: "Codex", state: "notInstalled")]
        inputs.calls = [.init(agent: "claude-code", machine: "", server: "localhost:8081", time: now - 30)]
        inputs.lastEvent = ["claude-code": now - 12]
        inputs.servers = [.init(key: "localhost:8080", engine: "llama.cpp", model: "Qwen3-Coder-30B", up: true)]
        inputs.engineRoutes = [.init(listenPort: 8081, host: "127.0.0.1", port: 8080)]
        inputs.sightings = [.init(listenPort: 8081, client: "claude-code", requests: 312, last: now - 30)]
        inputs.tools = [.init(agent: "claude-code", file: "~/.claude.json", name: "search", kind: "url", shown: "http://kiln:3000/mcp", proxied: false, proxyPort: nil)]
        answer = SetupMap.answer(inputs)
        let lanes = answer.sheet.nodes.filter { $0.kind == "agent" }
        equal(lanes.map(\.title), ["Claude Code", "Codex"], "the agent with a reporter first, then the one without")
        equal(lanes[0].badge, "reporting", "a report today shows as reporting")
        equal(lanes[0].detail, "last report 12 s ago", "with how long ago")
        equal(lanes[1].badge, "no reporter", "an agent here without a reporter is marked")
        let proxy = answer.sheet.nodes.first { $0.kind == "engineProxy" }
        equal(proxy?.port, "in :8081", "the Engine Proxy's port in")
        equal(proxy?.detail, "312 requests today", "and what it passed today")
        let server = answer.sheet.nodes.first { $0.kind == "server" }
        expect(server?.title == "llama.cpp" && server?.port == "in :8080", "the server behind it, by the proxy's target")
        equal(answer.sheet.edges.filter { $0.kind == "pipe" }.map(\.tag), ["→ :8081", "→ :8080"], "the agent's line names the proxy's port, the proxy's the server's")
        let mcp = answer.sheet.nodes.first { $0.kind == "mcpProxy" }
        expect(mcp?.state == "ghost" && mcp?.detail == "would listen on :9100", "a tool called directly gets a ghost MCP Proxy on the port it would take")
        let direct = answer.sheet.edges.first { $0.kind == "direct" }
        expect(direct?.tone == "amber" && direct?.points.count == 8, "the direct line goes round under the ghost, in amber")
        equal(answer.sheet.edges.filter { $0.kind == "trace" }.map(\.tone), ["green"], "only the reporting agent's dotted line goes to the service")
        equal(answer.improve, 2, "two things to improve: Codex's reporter and the search server")
        equal(answer.seen, 2, "two lines seen: the reports and the proxied requests")
        equal(answer.cards.first?.action, "connect-agent", "the first fix is the missing reporter")
        let toolFix = answer.cards.first { $0.title == "MCP Proxy" }
        equal(toolFix?.action, "setup-fix:mcp|~/.claude.json|search", "the MCP card routes that server through the proxy")
        equal(toolFix?.ports, "in :9100 · out :3000", "with the ports in and out")
        expect(answer.gizmo.contains("Codex"), "Gizmo speaks about the first thing to improve")
        equal(answer.mood, "concerned", "and looks concerned while there is one")

        // Called directly, the Engine Proxy is offered on the next free port, which skips one taken.
        var bare = inputs
        bare.engineRoutes = []
        bare.sightings = []
        bare.calls = [.init(agent: "claude-code", machine: "", server: "localhost:8080", time: now - 30)]
        bare.taken = [8081]
        answer = SetupMap.answer(bare)
        let engineFix = answer.cards.first { $0.title == "Engine Proxy" }
        equal(engineFix?.action, "setup-fix:engine|localhost|8080", "the fix puts a proxy in front of the server called")
        equal(engineFix?.ports, "in :8082 · out :8080", "on the next free port after the server's")

        // With the proxy made but the agent still calling the server, the address to use is offered.
        bare.engineRoutes = [.init(listenPort: 8082, host: "127.0.0.1", port: 8080)]
        answer = SetupMap.answer(bare)
        equal(answer.cards.first { $0.title == "Engine Proxy" }?.action, "copy:http://127.0.0.1:8082/v1", "a waiting proxy offers its address")

        // An agent elsewhere reports through the network; an app the proxy named gets its own lane.
        var mixed = inputs
        mixed.tools = []
        mixed.reporters = []
        mixed.calls = [.init(agent: "oh-my-pi", machine: "vm1", server: "localhost:8081", time: now - 60)]
        mixed.lastEvent = ["oh-my-pi@vm1": now - 60]
        mixed.sightings = [.init(listenPort: 8081, client: "Open WebUI", requests: 4, last: now - 100)]
        answer = SetupMap.answer(mixed)
        equal(answer.sheet.nodes.filter { $0.kind == "agent" || $0.kind == "app" }.map(\.title), ["oh-my-pi in vm1", "Open WebUI"], "elsewhere agents and named apps")
        equal(answer.cards.first { $0.title == "Reporter" }?.ports, "out :7733", "an agent elsewhere reports to the service's port")
        expect(answer.improve == 0 && answer.mood == "content", "nothing to improve")
        expect(answer.cards.filter { $0.title == "Engine Proxy" }.allSatisfy { $0.tone == "green" }, "the requests the proxy passed are seen working")
        expect(answer.sheet.height > 300, "the sheet grows with the lanes")

        // The tour: the real ports, steps that tick themselves off, buttons that do the step here.
        empty.servers = [.init(key: "localhost:11434", engine: "Ollama", model: "", up: true)]
        var tour = SetupMap.tour(empty)
        equal(tour.steps.map(\.id), ["reporter", "engine", "mcp"], "three steps")
        expect(tour.steps.allSatisfy { !$0.done }, "nothing done on a fresh machine")
        equal(tour.steps[1].action, "setup-fix:engine|localhost|11434", "step 2 makes the Engine Proxy for the server here")
        equal(tour.steps[1].ports[0].value, "127.0.0.1:11435", "and names the port it will take")
        equal(tour.steps[0].action, "connect-agent", "step 1 installs a reporter")
        equal(tour.steps[2].button, "", "with no MCP server named, step 3 has nothing to press")
        expect(tour.steps.allSatisfy { !$0.keep.isEmpty && !$0.never.isEmpty && !$0.why.isEmpty }, "each step says why, what is kept and what never is")
        equal(tour.steps[0].sheet.nodes.first { $0.id == "agent" }?.state, "new", "step 1 lights the agent")
        equal(tour.steps[1].sheet.nodes.first { $0.id == "engineProxy" }?.state, "new", "step 2 lights the Engine Proxy")
        expect(tour.steps[2].sheet.nodes.first { $0.id == "engineProxy" }?.state == "on" && tour.steps[2].sheet.edges.contains { $0.id == "agent-proxy" && $0.dim },
               "step 3 keeps step 2's parts, its lines faint")
        tour = SetupMap.tour(inputs)
        expect(tour.steps[0].done && tour.steps[1].done && !tour.steps[2].done, "a reporter and an Engine Proxy tick steps 1 and 2")
        equal(tour.steps[1].ports[0].value, "127.0.0.1:8081", "the tour uses the proxy that is there")
        equal(tour.steps[2].action, "setup-fix:mcp|~/.claude.json|search", "step 3 routes the first direct MCP server")
        equal(tour.steps[2].ports[2].value, ":3000", "with the server's own port")
        equal(tour.steps[2].sheet.nodes.first { $0.id == "tool" }?.detail, "search", "and its name")

        // Once routed, the tool's box names the server the proxy passes on to, not the proxy's own address.
        var routed = inputs
        routed.tools[0].proxied = true
        routed.tools[0].proxyPort = 9100
        routed.tools[0].shown = "http://127.0.0.1:9100/mcp"
        routed.toolRoutes = [.init(listenPort: 9100, name: "search", host: "kiln", port: 3000, calls: 3, last: now - 5)]
        answer = SetupMap.answer(routed)
        let tool = answer.sheet.nodes.first { $0.kind == "tool" }
        expect(tool?.detail == "MCP server · kiln:3000" && tool?.port == "in :3000", "the routed tool shows its own server and port")
        equal(answer.sheet.nodes.first { $0.kind == "mcpProxy" }?.detail, "3 calls timed", "and the proxy what it timed")
    }
}
