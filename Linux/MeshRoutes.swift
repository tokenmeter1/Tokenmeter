#if os(Linux) || TOKENMETER_SERVICE
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The mesh's side of the service's local server (see App/Mesh.swift).
///
/// - `POST /mesh/hello`: a machine asks to join, or adds this one. Answered to any machine.
/// - `POST /mesh/sync`: two members exchange their lists. Members only.
/// - `POST /mesh/alert`: a member hands an alert to this machine, the mesh's sender. Members only.
/// - `GET /mesh/relay?to=<id>&p=<path>`: a member reads another member through this one. Members only.
/// - `GET /mesh`, `POST /mesh`: what the window and `tokenmeter mesh` show and decide. This machine only.
enum MeshRoutes {
    static let relayPath = "/mesh/relay"
    /// What a member may read of another through this one: what members read of each other.
    @MainActor static var relayed: Set<String> {
        ["/status", "/metrics", SharedHistory.path, MachineHistory.path, SharedInsights.path, SharedRoom.path,
         "/mesh/update", "/mesh/update/package", "/mesh/tools/process", "/mesh/setup/map", "/mesh/models",
         BenchMesh.path, "/agents/live"]
    }

    @MainActor static func start(port: Int) {
        let endpoint = StatusEndpoint.shared
        let mesh = MeshStore.shared

        endpoint.route("POST", "/mesh/hello") { request in
            guard let hello = try? JSONDecoder().decode(MeshHello.self, from: request.body) else {
                return .text("Send a hello as JSON.\n", code: 400)
            }
            return mesh.receive(hello, request: request)
        }
        endpoint.route("POST", "/mesh/sync") { request in
            guard let member = mesh.member(signing: request) else {
                // A machine that was removed is told so, so it stops counting itself in.
                if mesh.wasRemoved(signing: request) { return LocalResponse(code: 403, body: Data("{\"removed\":true}".utf8)) }
                return .text("Members of this mesh only.\n", code: 403)
            }
            guard let sync = try? JSONDecoder().decode(MeshSync.self, from: request.body) else { return .text("Send the lists as JSON.\n", code: 400) }
            mesh.take(sync, from: member.id)
            return TokenmeterService.json(mesh.outgoingSync())
        }
        // An alert another member saw, handed to this one as the mesh's sender (App/Alerts.swift). It answers how
        // many it took: none when no channel is set here, so the member sends it itself.
        endpoint.route("POST", AlertCenter.meshPath) { request in
            guard let member = mesh.member(signing: request) else { return .text("Members of this mesh only.\n", code: 403) }
            guard let handed = try? JSONDecoder().decode(AlertCenter.Handed.self, from: request.body) else {
                return .text("Send the alerts as JSON.\n", code: 400)
            }
            return TokenmeterService.json(AlertCenter.shared.receive(handed.alerts, from: member.name))
        }
        // A viewer reads the mesh too, without the viewers' list and the pairing code.
        endpoint.route("GET", "/mesh") { request in
            TokenmeterService.json(MeshAnswer(full: request.headers[LocalServer.peerHeader] == "local"))
        }
        endpoint.route("POST", "/mesh") { request in
            if let refusal = TokenmeterService.refusal(request) { return refusal }
            let fields = request.fields
            if let done = ViewerRoutes.act(fields) {
                if !done.isEmpty { return .text(done + "\n", code: 400) }
            } else if let problem = act(fields) {
                return .text(problem + "\n", code: 400)
            }
            return TokenmeterService.json(MeshAnswer())
        }

        mesh.onRequest = { request in
            DesktopNotification.post(title: "\(request.name) wants to join",
                                     body: "Allow it on Tokenmeter's Mesh page, or run: tokenmeter mesh allow \(request.name)",
                                     id: "mesh-" + request.id)
        }
        mesh.start(port: port)
        ViewerRoutes.start()
        MeshDiscovery.shared.start(port: port)
        MeshInstall.start(port: port)
        UpdateStore.start(port: port)
        ToolHosts.start()
    }

    /// One decision from the window or the command: `{"allow": name}`, `{"notNow": name}`, `{"ignore": name}`,
    /// `{"reconsider": name}` (back to waiting, the undo of the last two), `{"remove": name}`, `{"join": address}`
    /// (ask the mesh there to let this machine in), `{"add": address}`, `{"cancel": address}`. A name may also be
    /// the machine's id or the start of it. Returns what was wrong, if anything.
    @MainActor static func act(_ fields: [String: Any]) -> String? {
        let mesh = MeshStore.shared
        func text(_ key: String) -> String? { (fields[key] as? String)?.trimmingCharacters(in: .whitespaces) }
        func request(_ name: String) -> Result<String, MeshProblem> {
            pick(name, from: mesh.state.requests.filter { $0.state != .allowed }.map { ($0.id, $0.name) }, what: "machine asking to join")
        }
        if let name = text("allow") {
            switch request(name) {
            case .success(let id): return mesh.allow(id) ? nil : "That request is gone."
            case .failure(let problem): return problem.text
            }
        }
        for (key, decision) in [("notNow", MeshRequest.State.later), ("ignore", .ignored), ("reconsider", .waiting)] {
            guard let name = text(key) else { continue }
            switch request(name) {
            case .success(let id): return mesh.decide(id, decision) ? nil : "That request is gone."
            case .failure(let problem): return problem.text
            }
        }
        if let name = text("remove") {
            switch pick(name, from: mesh.others.map { ($0.id, $0.name) }, what: "member") {
            case .success(let id):
                // Through the list of machines, so what is read from it stops too.
                if let key = mesh.state.keys[id] { FleetStore.shared.remove(key) } else { mesh.remove(id) }
                return nil
            case .failure(let problem): return problem.text
            }
        }
        // A machine found on the network can be named instead of its address.
        func place(_ typed: String) -> String {
            if case .success(let id) = pick(typed, from: MeshDiscovery.shared.others.map { ($0.id, $0.name) }, what: "machine"),
               let found = MeshDiscovery.shared.found[id] { return found.address }
            return typed
        }
        if let address = text("join") { return mesh.ask(place(address), invite: false) }
        if let address = text("add") { return FleetStore.shared.add(place(address)) }
        if let address = text("cancel") {
            mesh.cancel(address)
            return nil
        }
        return "Send one of allow, notNow, ignore, reconsider, remove, join, add, cancel, viewerCode, cancelViewerCode or removeViewer."
    }

    struct MeshProblem: Error { let text: String }

    /// The id of the one machine a name stands for: its name (whatever the case), its id, or the start of its id.
    static func pick(_ name: String, from machines: [(id: String, name: String)], what: String) -> Result<String, MeshProblem> {
        let wanted = name.lowercased()
        var found = machines.filter { $0.id == name }
        if found.isEmpty { found = machines.filter { $0.name.lowercased() == wanted } }
        if found.isEmpty, wanted.count >= 6 { found = machines.filter { $0.id.hasPrefix(wanted) } }
        if found.count == 1 { return .success(found[0].id) }
        if found.isEmpty { return .failure(MeshProblem(text: "No \(what) is called “\(name)”.")) }
        return .failure(MeshProblem(text: "\(found.count) are called “\(name)”: name it by its id (\(found.map { String($0.id.prefix(8)) }.joined(separator: ", "))).") )
    }

    /// `GET /mesh`: this machine's mesh, for the window and `tokenmeter mesh`.
    struct MeshAnswer: Encodable {
        struct Member: Encodable {
            let id: String
            let name: String
            /// Its address in the list of machines (`GET /machines`); empty for this machine.
            let address: String
            let version: String
            let me: Bool
            let online: Bool
            /// The member it is read through, when it can't be reached directly.
            let via: String?
            /// The MCP servers the agents use on it, by name: it hosts tools. Left out when there are none.
            var tools: [String]? = nil
        }
        struct Asking: Encodable {
            let id: String
            let name: String
            let address: String
            let version: String
            /// Seconds since 1970.
            let asked: Double
        }
        struct Outgoing: Encodable {
            let address: String
            let name: String
            /// "asking" (no answer yet), "waiting" (someone there must allow it) or "old" (a Tokenmeter from before the mesh).
            let state: String
            /// Whether this machine added that one (true), or asked to be let into its mesh.
            let invite: Bool
            let problem: String
        }
        let id: String
        let name: String
        /// Whether other machines can reach this service at all.
        let open: Bool
        let members: [Member]
        /// Machines wanting to join now, then the ones put away with "Not Now" and with "Ignore".
        let requests: [Asking]
        let later: [Asking]
        let ignored: [Asking]
        /// The machines this one is asking, or added and waits for.
        let asking: [Outgoing]
        /// Tokenmeter services heard on the local network that aren't in this mesh and aren't being asked.
        let found: [Found]
        /// Whether this machine announces itself and listens for others, and why not when it can't.
        let discovery: Bool
        let discoveryProblem: String?
        /// The phones, tablets and browsers that may read the mesh (this machine's own window and command only).
        let viewers: [Viewer]?
        /// The pairing code shown now, with the link and QR code a phone opens (this machine's own window only).
        let pairing: Pairing?
        struct Viewer: Encodable {
            let id: String
            let name: String
            /// The member it paired with, and when (seconds since 1970).
            let pairedOn: String
            let paired: Double
            /// When it last read this machine, since the service started; nil when it hasn't.
            let seen: Double?
        }
        struct Pairing: Encodable {
            let code: String
            /// When the code stops working, in seconds since 1970.
            let until: Double
            /// What the QR code holds: the page a phone opens to pair.
            let link: String
            /// Where a viewer can reach this machine, its Tailscale name and address first.
            let addresses: [String]
            /// Whether the link uses this machine's Tailscale name or address.
            let tailscale: Bool
            /// The QR code's modules, row by row, "1" for dark.
            let qr: [String]
        }
        struct Found: Encodable {
            let id: String
            let name: String
            let address: String
            let version: String
            /// How many machines its mesh has; 1 when it is alone.
            let members: Int
            /// "add" (it joins this mesh) or "join" (this machine, alone, would join its mesh): what fits best.
            let suggest: String
        }

        @MainActor init(full: Bool = true) {
            let mesh = MeshStore.shared
            let fleet = FleetStore.shared
            let now = Date().timeIntervalSince1970
            id = mesh.state.machineID
            name = StatusReport.machineName
            open = TokenmeterService.sharing
            var list = [Member(id: mesh.state.machineID, name: StatusReport.machineName, address: "", version: StatusReport.appVersion,
                               me: true, online: true, via: nil)]
            for member in mesh.others.sorted(by: { $0.name.lowercased() < $1.name.lowercased() }) {
                let key = mesh.state.keys[member.id] ?? ""
                list.append(Member(id: member.id, name: member.name, address: key, version: member.version, me: false,
                                   online: fleet.peers.first { $0.address == key }?.isOnline ?? false, via: mesh.via(at: key)))
            }
            let tools = ToolHosts.shared.hostedNames()
            members = list.map { member in
                var member = member
                member.tools = tools[member.id].flatMap { $0.isEmpty ? nil : $0 }
                return member
            }
            func asking(_ request: MeshRequest) -> Asking {
                Asking(id: request.id, name: request.name, address: request.addresses.first ?? "", version: request.version, asked: request.asked)
            }
            let kept = mesh.state.requests.sorted { $0.asked > $1.asked }
            requests = kept.filter { $0.isOpen(at: now) }.map(asking)
            later = kept.filter { $0.state == .later && !$0.isOpen(at: now) }.map(asking)
            ignored = kept.filter { $0.state == .ignored }.map(asking)
            self.asking = mesh.state.outgoing.map {
                Outgoing(address: $0.address, name: $0.name, state: $0.state.rawValue, invite: $0.invite, problem: $0.problem)
            }
            let alone = mesh.others.isEmpty
            let busy = Set(mesh.state.outgoing.map { MeshLogic.normal($0.address).lowercased() })
            let asked = Set(mesh.state.requests.map(\.id))
            found = MeshDiscovery.shared.others
                .filter { !busy.contains(MeshLogic.normal($0.address).lowercased()) && !asked.contains($0.id) }
                .map { Found(id: $0.id, name: $0.name, address: $0.address, version: $0.version, members: $0.members,
                             suggest: alone && $0.members > 1 ? "join" : "add") }
            discovery = MeshDiscovery.isOn
            discoveryProblem = MeshDiscovery.shared.problem
            viewers = full ? mesh.viewers.sorted { $0.paired > $1.paired }.map {
                Viewer(id: $0.id, name: $0.name, pairedOn: $0.pairedOn, paired: $0.paired,
                       seen: mesh.viewerSeen[$0.id]?.timeIntervalSince1970)
            } : nil
            if full, let shown = mesh.currentPairing() {
                let tailscale = TailscaleSelf.cached()
                let host = ViewerLogic.pairingHost(tailscaleName: tailscale?.name, tailscaleAddress: tailscale?.address,
                                                   addresses: mesh.me.addresses) ?? StatusReport.machineName
                let link = ViewerLogic.pairingLink(host: host, port: TokenmeterService.statusPort, code: shown.code,
                                                   https: tailscale?.served[TokenmeterService.statusPort])
                pairing = Pairing(code: shown.code, until: shown.until, link: link, addresses: ViewerRoutes.ownAddresses(),
                                  tailscale: tailscale != nil, qr: QRCode.rows(link) ?? [])
            } else {
                pairing = nil
            }
        }
    }

    /// `GET /mesh/relay`: a member that can't reach another reads it through this one. The answer is the other
    /// member's, with its id on it; when this machine can't reach it either, it says so as itself.
    @MainActor static func relay(_ request: LocalRequest) async -> LocalResponse {
        let mesh = MeshStore.shared
        var own = LocalResponse.text("Members of this mesh only.\n", code: 403)
        own.headers[MeshLogic.idHeader] = mesh.state.machineID
        guard mesh.member(signing: request) != nil else { return own }
        guard let to = request.value("to"), let target = mesh.member(to), !target.removed, to != mesh.state.machineID,
              let key = mesh.state.keys[to], let place = FleetStore.url(for: key),
              let passed = request.value("p"), passed.hasPrefix("/") else {
            own.code = 404
            own.body = Data("No such member to pass this on to.\n".utf8)
            return own
        }
        let pieces = passed.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let path = String(pieces[0])
        guard relayed.contains(path), var parts = URLComponents(url: place, resolvingAgainstBaseURL: false) else {
            own.body = Data("That can't be read through another member.\n".utf8)
            return own
        }
        parts.percentEncodedPath = path
        parts.percentEncodedQuery = pieces.count > 1 ? String(pieces[1]) : nil
        guard let url = parts.url else {
            own.code = 400
            return own
        }
        var asked = URLRequest(url: url)
        asked.timeoutInterval = 8
        if let reader = request.headers[SharedHistory.readerHeader.lowercased()] { asked.setValue(reader, forHTTPHeaderField: SharedHistory.readerHeader) }
        let hops = min(MeshLogic.maxHops - 1, max(1, Int(request.value("hops") ?? "") ?? 1)) - 1
        let forward = asked
        guard let (data, response) = try? await MeshFetch.data(for: forward, peer: key, relay: hops > 0, hops: hops),
              let http = response as? HTTPURLResponse else {
            own.code = 502
            own.body = Data("\(target.name) can't be reached from here either.\n".utf8)
            return own
        }
        return LocalResponse(code: http.statusCode, type: http.value(forHTTPHeaderField: "Content-Type") ?? "application/json", body: data,
                             headers: [MeshLogic.idHeader: http.value(forHTTPHeaderField: MeshLogic.idHeader) ?? ""])
    }
}
#endif
