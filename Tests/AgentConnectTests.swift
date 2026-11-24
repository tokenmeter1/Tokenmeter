import Foundation

/// Connect an Agent: the model's address from where the agent runs, and the live checks.
extension Tests {
    static func agentConnect() {
        let lan = ["192.168.1.30", "192.168.122.1", "172.17.0.1"]
        var address = AgentConnect.address(place: .here, port: 8000, reach: .loopback, proxyPort: nil, proxyOpen: false, addresses: lan, mac: false)
        equal(address.url, "http://127.0.0.1:8000/v1", "an agent on this computer calls the model itself")
        expect(!address.needsProxy, "and needs nothing opened")

        address = AgentConnect.address(place: .docker, port: 8000, reach: .all, proxyPort: nil, proxyOpen: false, addresses: lan, mac: false)
        equal(address.url, "http://172.17.0.1:8000/v1", "a container on Linux calls Docker's bridge address")
        equal(address.alternatives, ["http://host.docker.internal:8000/v1"], "or host.docker.internal when it was started with host-gateway")
        address = AgentConnect.address(place: .docker, port: 8000, reach: .all, proxyPort: nil, proxyOpen: false, addresses: lan, mac: true)
        equal(address.url, "http://host.docker.internal:8000/v1", "Docker Desktop on a Mac names the host")

        address = AgentConnect.address(place: .docker, port: 8000, reach: .loopback, proxyPort: nil, proxyOpen: false, addresses: lan, mac: false)
        expect(address.needsProxy && address.url.isEmpty, "a model that answers this computer only can't be reached from a container")
        address = AgentConnect.address(place: .docker, port: 8000, reach: .loopback, proxyPort: 8001, proxyOpen: false, addresses: lan, mac: false)
        expect(address.needsProxy, "nor through an Engine Proxy that answers this computer only")
        address = AgentConnect.address(place: .docker, port: 8000, reach: .loopback, proxyPort: 8001, proxyOpen: true, addresses: lan, mac: false)
        equal(address.url, "http://172.17.0.1:8001/v1", "through an Engine Proxy open to guests, it can")

        address = AgentConnect.address(place: .remote, port: 8000, reach: .all, proxyPort: nil, proxyOpen: false, addresses: lan, mac: false)
        equal(address.url, "http://192.168.1.30:8000/v1", "another computer calls this one's network address")
        equal(address.alternatives, ["http://192.168.122.1:8000/v1"], "a VM may call its bridge's; Docker's bridge isn't offered")

        let now = Date(timeIntervalSince1970: 5_000_000)
        var checks = AgentConnect.checks(place: .docker, agentTitle: "oh-my-pi", port: 8000, reached: false, peer: nil,
                                         reporterInstalled: false, hello: nil, named: nil, now: now)
        equal(checks.map(\.done), [false, false, false], "nothing has arrived yet")
        equal(AgentConnect.hint(place: .docker, checks: checks)?.text, "The agent is probably still calling 127.0.0.1. Change its base URL to the address in step 1 and restart it.",
              "the first grey check gets the hint")
        checks = AgentConnect.checks(place: .docker, agentTitle: "oh-my-pi", port: 8000, reached: true, peer: (address: "172.17.0.2", time: now.addingTimeInterval(-12)),
                                     reporterInstalled: false, hello: (machine: "dev-box", time: now.addingTimeInterval(-60)), named: nil, now: now)
        equal(checks[0].detail, "from 172.17.0.2 · 12 seconds ago", "through the Engine Proxy, where it came from")
        equal(checks[1].detail, "it said hello as \"dev-box\" · 1 minute ago", "the reporter's hello")
        expect(!checks[2].done, "no named request yet")
        equal(AgentConnect.hint(place: .docker, checks: checks)?.title, "Reporter installed but no named request?", "so the hint moves on")
        checks = AgentConnect.checks(place: .here, agentTitle: "Codex", port: 8000, reached: true, peer: nil,
                                     reporterInstalled: true, hello: nil, named: now, now: now)
        equal(checks.map(\.done), [true, true, true], "on this computer an installed reporter counts")
        expect(AgentConnect.hint(place: .here, checks: checks) == nil, "and no hint once all are green")

        let watch = AgentConnect.Watch(opened: now)
        var server = ServerSnapshot(id: "llama:8000", engine: "llama.cpp", model: "m", port: 8000, status: .online)
        server.requestsServed = 4
        expect(!watch.reached(server), "the count when it opened is the baseline")
        server.requestsServed = 5
        expect(watch.reached(server), "one more request is one that reached it")

        #if os(Linux)
        expect(LinuxSystem.isLoopback("0100007F"), "127.0.0.1")
        expect(!LinuxSystem.isLoopback("00000000"), "0.0.0.0 answers everyone")
        expect(LinuxSystem.isLoopback("00000000000000000000000001000000"), "::1")
        expect(LinuxSystem.isLoopback("0000000000000000FFFF00000100007F"), "::ffff:127.0.0.1")
        expect(!LinuxSystem.isLoopback("00000000000000000000000000000000"), ":: answers everyone")
        #endif
    }
}
