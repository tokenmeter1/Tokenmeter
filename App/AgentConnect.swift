import Foundation

/// Connect an Agent: one place for everything a coding agent needs to be seen by Tokenmeter. Two things, which
/// people mixed up: the address the agent calls the model at (which depends on where the agent runs: inside a
/// container 127.0.0.1 is the container itself), and the reporter that tells Tokenmeter who is calling.
///
/// It also checks, as things arrive, that each part works: a request reached the model, the reporter said hello,
/// the first request came in under the agent's name. Nothing is sent to test it: Tokenmeter only watches what the
/// agent sends anyway.
enum AgentConnect {
    /// Where the agent runs.
    enum Place: String, CaseIterable {
        case here, docker, remote
    }

    /// Who the model server answers: everyone ("all"), this machine only ("loopback"), or not known (a Mac,
    /// which has no /proc to read it from).
    enum Reach: String, Encodable {
        case all, loopback, unknown
    }

    /// A model server on this machine an agent can be pointed at.
    struct Server: Encodable, Equatable {
        let id: String
        /// "Qwen3-Coder-30B · llama.cpp :8080".
        let title: String
        let port: Int
        let reach: Reach
        /// A proxy of Tokenmeter's in front of it, when there is one: its port, and whether it is open to
        /// containers, VMs and other machines.
        let proxyID: String?
        let proxyPort: Int?
        let proxyOpen: Bool
    }

    /// The address to give the agent, and others that may work instead.
    struct Address: Encodable, Equatable {
        let url: String
        let alternatives: [String]
        /// A sentence on why this address, or what to do when it doesn't answer.
        let note: String
        /// The model server answers this machine only, so from `place` it must be reached through a proxy open to
        /// guests; the window offers to open one.
        let needsProxy: Bool
    }

    /// One of the live checks: done, or still waiting.
    struct Check: Encodable, Equatable {
        let done: Bool
        let title: String
        let detail: String
    }

    // MARK: Addresses

    /// The base URL an agent at `place` uses for a server whose port is `port` (or the proxy's), given this
    /// machine's addresses (`AgentNetwork.addresses()`, Wi-Fi and Ethernet first, Docker's bridge after).
    static func address(place: Place, port: Int, reach: Reach, proxyPort: Int?, proxyOpen: Bool, addresses: [String], mac: Bool) -> Address {
        func url(_ host: String, _ port: Int) -> String { "http://\(host):\(port)/v1" }
        switch place {
        case .here:
            return Address(url: url("127.0.0.1", port), alternatives: proxyPort.map { [url("127.0.0.1", $0)] } ?? [],
                           note: proxyPort == nil ? "The model's own address on this computer."
                                : "Or through Tokenmeter's Engine Proxy, the second address, which names the agent on each request.",
                           needsProxy: false)
        case .docker, .remote:
            // A server that answers this machine only is reached through an open proxy.
            let viaProxy = reach == .loopback
            let target = viaProxy ? (proxyOpen ? proxyPort : nil) : port
            guard let target else {
                return Address(url: "", alternatives: [],
                               note: "The model answers this computer only (it listens on 127.0.0.1), so a "
                                   + (place == .docker ? "container" : "VM or another computer")
                                   + " can't reach it. Open Tokenmeter's Engine Proxy to them below, or start the model on 0.0.0.0.",
                               needsProxy: true)
            }
            if place == .docker {
                let bridge = addresses.first { $0.hasPrefix("172.17.") }
                if mac {
                    // Docker Desktop names the Mac host.docker.internal in every container.
                    return Address(url: url("host.docker.internal", target), alternatives: [],
                                   note: "Inside a container, 127.0.0.1 is the container itself, not this Mac.", needsProxy: false)
                }
                // On Linux host.docker.internal is only there when the container was started with
                // --add-host=host.docker.internal:host-gateway; Docker's bridge address always is.
                let first = bridge.map { url($0, target) } ?? url("host.docker.internal", target)
                let others = bridge == nil ? [] : [url("host.docker.internal", target)]
                return Address(url: first, alternatives: others,
                               note: "Inside a container, 127.0.0.1 is the container itself, not this computer."
                                   + (bridge == nil ? " Start the container with --add-host=host.docker.internal:host-gateway."
                                                    : " host.docker.internal works too when the container was started with --add-host=host.docker.internal:host-gateway."),
                               needsProxy: false)
            }
            let reachable = addresses.filter { !$0.hasPrefix("172.17.") && !$0.hasPrefix("172.18.") }
            guard let first = reachable.first else {
                return Address(url: url("this-computer", target), alternatives: [],
                               note: "This computer has no network address the other machine could use.", needsProxy: false)
            }
            return Address(url: url(first, target), alternatives: reachable.dropFirst().map { url($0, target) },
                           note: "A VM usually reaches its host at its bridge's address (virbr0 is 192.168.122.1 for libvirt); another computer at the first one.",
                           needsProxy: false)
        }
    }

    // MARK: Live checks

    /// What the checks compare with: the moment Connect an Agent opened, and each server's count of requests then.
    final class Watch {
        let opened: Date
        private(set) var baseline: [String: Int] = [:]
        init(opened: Date) { self.opened = opened }

        /// Whether `server` answered a request since the watch began, from what it reports anyway.
        func reached(_ server: ServerSnapshot) -> Bool {
            if let served = server.requestsServed {
                if let before = baseline[server.id] { if served > before { return true } } else { baseline[server.id] = served }
            }
            // A request already under way when it opened may be another client's; only what came after counts.
            return server.recentRequests.contains { $0.time > opened }
        }
    }

    /// The three checks, in order: a request reached the model, the reporter is installed (it said hello, from a
    /// container or a VM), and a request came in under the agent's name.
    static func checks(place: Place, agentTitle: String, port: Int, reached: Bool, peer: (address: String, time: Date)?,
                       reporterInstalled: Bool, hello: (machine: String, time: Date)?, named: Date?, now: Date) -> [Check] {
        func ago(_ time: Date) -> String {
            let seconds = max(0, Int(now.timeIntervalSince(time)))
            return seconds == 1 ? "1 second ago" : seconds < 60 ? "\(seconds) seconds ago" : seconds < 7200 ? "\(seconds / 60) minute\(seconds / 60 == 1 ? "" : "s") ago" : "\(seconds / 3600) hours ago"
        }
        let from = place == .docker ? " from the container" : place == .remote ? " from there" : ""
        let request: Check
        if let peer {
            request = Check(done: true, title: "A request reached port \(port)\(from)", detail: "from \(peer.address) · \(ago(peer.time))")
        } else if reached {
            request = Check(done: true, title: "A request reached port \(port)",
                            detail: place == .here ? "the model answered it" : "from somewhere; the model doesn't say where from")
        } else {
            request = Check(done: false, title: "Waiting for a request to reach port \(port)", detail: "shows here as soon as the agent calls the model")
        }
        let reporter: Check
        if let hello {
            reporter = Check(done: true, title: "The reporter is installed", detail: "it said hello as \"\(hello.machine)\" · \(ago(hello.time))")
        } else if named != nil {
            // A named request is the reporter at work, whether or not its hello was heard.
            reporter = Check(done: true, title: "The reporter is installed", detail: "its reports arrive")
        } else if place == .here && reporterInstalled {
            reporter = Check(done: true, title: "The reporter is installed", detail: "restart \(agentTitle) once if it was running")
        } else {
            reporter = Check(done: false, title: "Waiting for the reporter",
                             detail: place == .here ? "install it with step 2" : "it says hello as soon as the setup command has run")
        }
        let first = named.map { Check(done: true, title: "Its first named request came in", detail: ago($0)) }
            ?? Check(done: false, title: "Waiting for its first named request", detail: "shows here as soon as \(agentTitle) answers a prompt")
        return [request, reporter, first]
    }

    /// What to try when a check stays grey, for the first that does.
    static func hint(place: Place, checks: [Check]) -> (title: String, text: String)? {
        guard let waiting = checks.firstIndex(where: { !$0.done }) else { return nil }
        switch waiting {
        case 0:
            return ("If the first check stays grey",
                    place == .here ? "The agent is probably calling another address or port. Change its base URL to the address in step 1 and restart it."
                                   : "The agent is probably still calling 127.0.0.1. Change its base URL to the address in step 1 and restart it.")
        case 1:
            return (place == .here ? "No reporter yet?" : "Requests arriving but no hello?",
                    place == .here ? "Install the reporter with step 2, then restart the agent."
                                   : "The setup command in step 2 has not run \(place == .docker ? "inside this container" : "there") yet.")
        default:
            return ("Reporter installed but no named request?", "Restart the agent so it loads the reporter, then send it one prompt.")
        }
    }

    // MARK: This machine's servers

    /// The model servers on this machine that are up, with how far they answer and Tokenmeter's proxy in front.
    @MainActor static func servers() -> [Server] {
        let loopback = SystemProcess.loopbackOnlyPorts()
        let routes = ProxyStore.shared.routes
        return EngineMonitor.shared.servers
            .filter { $0.machine == nil && LocalHost.isThisMac($0.host) && $0.status == .online }
            .map { server in
                let route = routes.first { $0.port == server.port && LocalHost.isThisMac($0.host) }
                let reach: Reach = loopback.map { $0.contains(server.port) ? .loopback : .all } ?? .unknown
                let model = ServerSnapshot.hasModel(server.model) ? server.model : "No model loaded"
                return Server(id: server.id, title: "\(model) · \(server.engine) :\(server.port)", port: server.port, reach: reach,
                              proxyID: route?.id.uuidString, proxyPort: route?.listenPort, proxyOpen: route?.network ?? false)
            }
    }

    /// Opens Tokenmeter's proxy in front of the server on `port` to containers, VMs and other machines: the one
    /// already there, or a new one on the next free port. Returns its id and whether it was made new (so Undo
    /// removes it rather than closing it), or what went wrong.
    @MainActor static func openToGuests(port: Int) -> (id: String, created: Bool)? {
        let store = ProxyStore.shared
        if let route = store.routes.first(where: { $0.port == port && LocalHost.isThisMac($0.host) }) {
            store.setNetwork(route.id, true)
            return (route.id.uuidString, false)
        }
        let taken = Set(store.routes.map(\.listenPort)).union(SystemProcess.listeningPorts() ?? [])
        guard let free = (port + 1...port + 200).first(where: { (1024...65535).contains($0) && !taken.contains($0) }),
              store.add(listenPort: free, target: "127.0.0.1:\(port)", network: true) == nil,
              let route = store.routes.first(where: { $0.listenPort == free }) else { return nil }
        return (route.id.uuidString, true)
    }

    /// Undoes `openToGuests`: removes the proxy it made, or closes the one it opened back to this machine only.
    @MainActor static func undoOpen(id: String, created: Bool) {
        guard let id = UUID(uuidString: id) else { return }
        if created { ProxyStore.shared.remove(id) } else { ProxyStore.shared.setNetwork(id, false) }
    }
}
