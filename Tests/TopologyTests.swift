import Foundation

/// The Topology page: only what was observed is drawn, each line says how it is known, and the columns are laid
/// out so nothing overlaps.
extension Tests {
    static func topology() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func server(_ engine: String, model: String, port: Int, status: String = "online", memory: Double? = nil) -> StatusReport.Server {
            var s = StatusReport.Server(id: "\(engine):\(port):\(model)", engine: engine, model: model, host: "127.0.0.1", port: port, status: status)
            s.memoryUsedGB = memory
            return s
        }
        equal(Topology.key("http://127.0.0.1:8080/v1"), "localhost:8080", "any way of writing this machine's address")
        equal(Topology.key("[::1]:8000"), "localhost:8000", "IPv6 loopback too")

        // Here: llama.cpp with an agent reporting to it, oMLX with two models behind a proxy, and a stopped vLLM.
        var here = Topology.Machine(id: "here", name: "forge", servers: [
            server("llama.cpp", model: "qwen3", port: 8080, memory: 21.4),
            server("oMLX", model: "gemma-3", port: 8000), server("oMLX", model: "phi-4", port: 8000),
            server("vLLM", model: "", port: 8001, status: "offline"),
        ])
        here.replies = [SavedReply(time: now.timeIntervalSince1970 - 60, agent: "codex", server: "127.0.0.1:8080", model: "qwen3"),
                        SavedReply(time: now.timeIntervalSince1970 - 30, agent: "codex", server: "localhost:8080", model: "qwen3"),
                        SavedReply(time: now.timeIntervalSince1970 - 2 * 86_400, agent: "pi", server: "localhost:8080", model: "qwen3")]
        here.routes = [ProxyRoute(listenPort: 9099, host: "127.0.0.1", port: 8000), ProxyRoute(listenPort: 9100, host: "127.0.0.1", port: 8001)]
        here.sightings = [ProxySighting(listenPort: 9099, client: "Zed", server: "localhost:8000", requests: 5, last: now.addingTimeInterval(-600))]
        var named = LoggedRequest(server: "localhost:8080", engine: "llama.cpp", model: "qwen3", requests: 2, prompt: 10, cached: 0, output: 5,
                                  at: now.addingTimeInterval(-100))
        named.client = "open-webui"
        var proxied = named
        proxied.client = "Zed"
        proxied.outsideBy = "proxy"
        here.rows = [named, proxied]
        here.open = [Insight(id: "a", rule: "a", kind: "slower", state: "open", priority: 2, title: "Slower", summary: "", model: "qwen3",
                             engine: "llama.cpp", server: "localhost:8080", source: "anomaly", opened: now, updated: now, resolved: nil,
                             evidence: InsightEvidence(asOf: now))]
        let studio = Topology.Machine(id: "studio.local", name: "studio", servers: [server("Kapitsa", model: "mistral", port: 8000)],
                                      replies: [SavedReply(time: now.timeIntervalSince1970 - 10, agent: "codex", server: "localhost:8000", model: "mistral")])
        let map = Topology.map([here, studio], now: now)
        func node(_ id: String) -> TopologyMap.Node? { map.nodes.first { $0.id == id } }
        func edge(_ from: String, _ to: String) -> TopologyMap.Edge? { map.edges.first { $0.from == from && $0.to == to } }

        equal(map.nodes.filter { $0.kind == "engine" }.count, 4, "one engine per server address, on each machine")
        equal(map.nodes.filter { $0.kind == "model" }.map(\.title).sorted(), ["gemma-3", "mistral", "phi-4", "qwen3"], "every model loaded")
        equal(map.frames.map(\.title), ["forge · this PC", "studio · connected machine"], "a frame per machine")
        let llama = "engine|here|localhost:8080", omlx = "engine|here|localhost:8000", vllm = "engine|here|localhost:8001"
        equal(node(vllm)?.dim, true, "a stopped engine is dim")
        equal(node(vllm)?.detail, "port 8001 · offline", "and says so")
        expect(node(llama)?.detail.hasPrefix("port 8080 · ") == true && node(llama)?.detail.hasSuffix(" visible") == true,
               "an engine says how much of it is visible: \(node(llama)?.detail ?? "")")
        equal(node("model|here|localhost:8080|qwen3")?.detail, "21.4 GB · 1 finding open", "a model's memory and findings")

        equal(edge("client|here|codex", llama)?.grade, "reported", "an agent's report is a reported line")
        equal(edge("client|here|codex", llama)?.requests, 2, "counting the last day only")
        expect(node("client|here|pi") == nil, "an agent seen two days ago isn't drawn")
        equal(edge("client|here|Zed", "proxy|here|9099")?.label, "timed", "the Engine Proxy times its clients")
        equal(edge("proxy|here|9099", omlx)?.grade, "timed", "an Engine Proxy that passed requests on is timed")
        equal(edge("proxy|here|9100", vllm)?.grade, "declared", "a route with no traffic is only declared")
        equal(edge("client|here|open-webui", llama)?.label, "named by the engine", "a client the engine named")
        expect(edge("client|here|Zed", llama) == nil, "a request the Engine Proxy timed isn't drawn twice")
        equal(edge("client|studio.local|codex", "engine|studio.local|localhost:8000")?.grade, "reported",
              "a connected machine's agent goes to that machine's engine, not this one's")
        expect(edge("client|studio.local|codex", omlx) == nil, "never across machines by port alone")
        equal(node("client|studio.local|codex")?.detail, "on studio · 1 request", "a connected machine's client says where")
        expect(!map.edges.contains { $0.from.hasPrefix("engine|here|localhost:8080") && $0.to.contains("studio") }, "nothing drawn for sharing nothing")

        // Laid out: no two boxes of a column overlap, and everything fits the sheet.
        for kind in ["client", "proxy", "engine", "model"] {
            let ys = map.nodes.filter { $0.kind == kind }.map(\.y).sorted()
            expect(zip(ys, ys.dropFirst()).allSatisfy { $1 - $0 >= TopologyMap.box }, "\(kind) boxes don't overlap: \(ys)")
        }
        expect(map.nodes.allSatisfy { $0.y + TopologyMap.box <= map.height && $0.x + $0.width <= TopologyMap.width }, "all on the sheet")

        // An agent that sends through the proxy is seen twice; its line counts once.
        var both = Topology.Machine(id: "here", name: "forge", servers: [server("oMLX", model: "gemma-3", port: 8000)])
        both.routes = [ProxyRoute(listenPort: 9099, host: "127.0.0.1", port: 8000)]
        both.sightings = [ProxySighting(listenPort: 9099, client: "codex", server: "localhost:8000", requests: 3, last: now)]
        both.replies = (0..<2).map { SavedReply(time: now.timeIntervalSince1970 - Double($0), agent: "codex", server: "http://127.0.0.1:9099/v1", model: "gemma-3") }
        let twice = Topology.map([both], now: now)
        equal(twice.edges.first { $0.from == "client|here|codex" }?.requests, 3, "the larger count, not the sum")
        equal(twice.edges.filter { $0.from == "client|here|codex" }.count, 1, "one line, to the Engine Proxy")
        equal(twice.nodes.first { $0.id == "client|here|codex" }?.detail, "3 requests", "and the client says the same")

        // An agent on the Mac mini that calls the Studio's oMLX by a name of the Studio's, straight or through a
        // proxy on the mini, is drawn to the Studio's engine.
        var mini = Topology.Machine(id: "here", name: "mini", servers: [])
        mini.routes = [ProxyRoute(listenPort: 9099, host: "192.168.1.20", port: 8000)]
        mini.replies = [SavedReply(time: now.timeIntervalSince1970 - 5, agent: "oh-my-pi", server: "mac-studio.local:8000", model: "qwen3"),
                        SavedReply(time: now.timeIntervalSince1970 - 4, agent: "pi", server: "localhost:9099", model: "qwen3")]
        var macStudio = Topology.Machine(id: "studio.local", name: "Mac-Studio", servers: [server("oMLX", model: "qwen3", port: 8000)])
        macStudio.hosts = FleetStore.hostNames(address: "studio.local", name: "Mac-Studio", mesh: ["192.168.1.20:7733", "10.0.0.4:7733"])
        let split = Topology.map([mini, macStudio], now: now)
        let studioEngine = "engine|studio.local|localhost:8000"
        equal(split.edges.first { $0.from == "client|here|oh-my-pi" }?.to, studioEngine, "an agent here to the Studio's engine by its name")
        equal(split.edges.first { $0.from == "proxy|here|9099" }?.to, studioEngine, "the Engine Proxy here to the Studio's engine by its mesh address")
        equal(split.edges.first { $0.from == "client|here|pi" }?.to, "proxy|here|9099", "an agent through the Engine Proxy goes to the Engine Proxy")
        // Seen from the Studio: the mini's agent named the Studio, which is this machine.
        var studioHere = Topology.Machine(id: "here", name: "Mac-Studio", servers: [server("oMLX", model: "qwen3", port: 8000)])
        studioHere.replies = []
        var miniThere = Topology.Machine(id: "mini.local", name: "mini", servers: [])
        miniThere.replies = [SavedReply(time: now.timeIntervalSince1970 - 5, agent: "oh-my-pi", server: "127.0.0.1:8000", model: "qwen3")]
        let fromStudio = Topology.map([studioHere, miniThere], now: now)
        expect(fromStudio.edges.first { $0.from == "client|mini.local|oh-my-pi" } == nil, "the mini's own port 8000 is not the Studio's")

        let empty = Topology.map([], now: now)
        expect(empty.empty != nil && empty.nodes.isEmpty, "nothing to draw says why")
        let data = try? StatusReport.encode(map)
        equal(data.flatMap { try? StatusReport.decoder.decode(TopologyMap.self, from: $0) }, map, "the map survives JSON")
    }
}
