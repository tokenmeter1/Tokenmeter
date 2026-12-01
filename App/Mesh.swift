import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// The mesh: the Tokenmeter services that belong together. Every member holds the same list of members and
// passes changes on, so a machine that joins one member has joined them all. Members share everything with each
// other (figures, usage history, Machine Room recordings, findings); a machine that isn't a member can still
// read the live figures, as before, and nothing more.
//
// A machine joins by asking a member (`POST /mesh/hello`). Its request shows on every member until someone
// allows it there, once. Each member has a key of its own, handed over when it is let in, and signs what it asks
// the others with it; removing a member makes every other member refuse that key. Nothing is encrypted.
//
// A member that can't reach another directly (another VLAN, a firewall) reads it through a member that can
// (`GET /mesh/relay`).

/// One machine of the mesh, as every member keeps it.
struct MeshMember: Codable, Equatable, Identifiable, Sendable {
    /// The machine's id: made once, kept for good.
    var id: String
    /// The name it gives itself.
    var name: String
    /// Where its service listens, as "host:port", the likeliest first.
    var addresses: [String]
    /// Its key: what it signs its requests with.
    var token: String
    var version: String
    /// Counts the times it was let in or removed. The higher count wins when two lists disagree, so a removal
    /// beats anything the machine says about itself afterwards, and letting it back in beats the removal.
    var gen: Int
    var removed: Bool
    /// When this entry last changed, in seconds since 1970; the newer one wins between equal counts.
    var changed: Double
    /// Its web dashboard on HTTPS, when `tailscale serve` gives it one ("https://studio.tail1234.ts.net"): where a
    /// viewer whose machine stopped answering moves to. Nil from versions before it was kept.
    var dashboard: String? = nil
}

/// A machine asking to join, as every member keeps it until someone decides.
struct MeshRequest: Codable, Equatable, Identifiable, Sendable {
    enum State: String, Codable, Sendable {
        /// Shown as wanting to join.
        case waiting
        /// "Not Now": put away until `until`, then shown again if it still asks.
        case later
        /// "Ignore": listed apart, never announced, until someone allows it after all.
        case ignored
        /// Let in: kept a while so the other members drop their copy of the request.
        case allowed
    }
    var id: String
    var name: String
    var addresses: [String]
    var token: String
    var version: String
    /// When it last asked.
    var asked: Double
    var state: State
    var until: Double
    /// When someone last decided about it (or it first asked).
    var changed: Double

    /// Whether it shows as wanting to join now.
    func isOpen(at now: Double) -> Bool {
        switch state {
        case .waiting: return now - asked < MeshLogic.requestLife
        case .later: return now >= until && now - asked < MeshLogic.askingWithin
        case .ignored, .allowed: return false
        }
    }
}

/// A member this machine is asking to join, or a machine it invited.
struct MeshOutgoing: Codable, Equatable, Identifiable, Sendable {
    enum State: String, Codable, Sendable {
        /// Not answered yet.
        case asking
        /// It answered: someone there has to allow it.
        case waiting
        /// It answers, but runs a Tokenmeter from before the mesh.
        case old
    }
    /// The address as typed: "spark-2" or "spark-2:7744".
    var address: String
    /// Whether this machine added the other one (true), or asked to be let into the other's mesh (false).
    var invite: Bool
    /// From the list of Other Machines kept before the mesh.
    var legacy: Bool
    var state: State
    /// The name the machine there gave, once it answered.
    var name: String
    var problem: String
    var asked: Double
    var id: String { address }
}

/// What a machine sends to join: itself, signed with its own key.
struct MeshHello: Codable, Sendable {
    var from: MeshMember
    var invite: Bool
}

struct MeshHelloAnswer: Codable, Sendable {
    /// "member" (the list follows) or "waiting" (someone there must allow it).
    var state: String
    var id: String
    var name: String
    var members: [MeshMember]?
    var requests: [MeshRequest]?
}

/// What two members tell each other: their lists, and whom each reaches (id to the number of members in between, 1 = directly).
struct MeshSync: Codable, Sendable {
    var members: [MeshMember]
    var requests: [MeshRequest]
    var reach: [String: Int]
    /// The mesh's update settings as this machine has them (`Updates.Settings`); the later change wins. Missing
    /// from a Tokenmeter of before 0.8.0.
    var settings: Updates.Settings? = nil
    /// The viewers let in on any member (`MeshViewer`). Missing from a Tokenmeter of before 0.8.10.
    var viewers: [MeshViewer]? = nil
}

/// Everything a machine keeps about its mesh.
struct MeshState: Codable, Equatable, Sendable {
    var machineID: String
    var token: String
    var members: [MeshMember]
    var requests: [MeshRequest] = []
    var outgoing: [MeshOutgoing] = []
    /// Ids of machines found at an address someone typed here: they are let in when they ask.
    var trusted: [String] = []
    /// Each member's address in the list of machines this one reads (`FleetStore.peers`), by id.
    var keys: [String: String] = [:]
    /// Whom each member said it reaches, by member: id to the number of members in between (1 = directly).
    var reported: [String: [String: Int]] = [:]
    /// The phones, tablets and browsers that may read the mesh and change nothing (App/MeshViewers.swift).
    var viewers: [MeshViewer] = []

    init(machineID: String, token: String, members: [MeshMember]) {
        self.machineID = machineID
        self.token = token
        self.members = members
    }

    /// A field added by a later version is simply missing from what an earlier one saved.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        machineID = try values.decode(String.self, forKey: .machineID)
        token = try values.decode(String.self, forKey: .token)
        members = try values.decode([MeshMember].self, forKey: .members)
        requests = try values.decodeIfPresent([MeshRequest].self, forKey: .requests) ?? []
        outgoing = try values.decodeIfPresent([MeshOutgoing].self, forKey: .outgoing) ?? []
        trusted = try values.decodeIfPresent([String].self, forKey: .trusted) ?? []
        keys = try values.decodeIfPresent([String: String].self, forKey: .keys) ?? [:]
        reported = try values.decodeIfPresent([String: [String: Int]].self, forKey: .reported) ?? [:]
        viewers = try values.decodeIfPresent([MeshViewer].self, forKey: .viewers) ?? []
    }
}

/// The rules, apart from any network or saved state, so they can be checked alone.
enum MeshLogic {
    /// A request nobody decided about goes after a week without the machine asking again.
    static let requestLife = 7 * 86_400.0
    /// "Not Now" brings a request back only if the machine asked within this long.
    static let askingWithin = 600.0
    /// How long "Not Now" puts a request away.
    static let later = 3_600.0
    /// How far two machines' clocks may differ for a signature to count.
    static let clockSlack = 600.0
    /// A member counts as reached for this long after its last answer.
    static let reachedFor = 45.0
    static let maxHops = 3

    static let memberHeader = "x-tokenmeter-member"
    static let timeHeader = "x-tokenmeter-time"
    static let signHeader = "x-tokenmeter-sign"
    /// On every answer of a service: its machine id, so an asker knows which machine an address reached.
    static let idHeader = "x-tokenmeter-id"
    /// On a request to the service: the address the connection came from. The server sets it; a client can't.
    static let peerAddressHeader = "x-tokenmeter-peer-address"

    /// Whether `a` should replace `b` as the entry for one machine.
    static func wins(_ a: MeshMember, over b: MeshMember) -> Bool {
        if a.gen != b.gen { return a.gen > b.gen }
        if a.removed != b.removed { return a.removed }
        return a.changed > b.changed
    }

    /// `incoming` merged into `mine`. This machine's own entry is never replaced from outside: what others say
    /// about it is returned as `aboutMe` instead.
    static func merge(_ incoming: [MeshMember], into mine: [MeshMember], me: String) -> (members: [MeshMember], aboutMe: MeshMember?, changed: Bool) {
        var result = mine
        var aboutMe: MeshMember?
        var changed = false
        for entry in incoming where !entry.id.isEmpty {
            if entry.id == me {
                aboutMe = entry
                continue
            }
            if let index = result.firstIndex(where: { $0.id == entry.id }) {
                if wins(entry, over: result[index]) {
                    result[index] = entry
                    changed = true
                }
            } else {
                result.append(entry)
                changed = true
            }
        }
        return (result, aboutMe, changed)
    }

    /// `incoming` merged into `mine`: the later decision wins, the later asking is kept, and a request from a
    /// machine that is a member by now is dropped.
    static func merge(_ incoming: [MeshRequest], into mine: [MeshRequest], members: [MeshMember], me: String, now: Double) -> (requests: [MeshRequest], changed: Bool) {
        var result = mine
        var changed = false
        for entry in incoming where !entry.id.isEmpty && entry.id != me {
            if let index = result.firstIndex(where: { $0.id == entry.id }) {
                var kept = result[index]
                if entry.changed > kept.changed {
                    let asked = max(kept.asked, entry.asked)
                    kept = entry
                    kept.asked = asked
                } else if entry.asked > kept.asked {
                    kept.asked = entry.asked
                }
                if kept != result[index] {
                    result[index] = kept
                    changed = true
                }
            } else {
                result.append(entry)
                changed = true
            }
        }
        let before = result.count
        result.removeAll { request in
            if members.contains(where: { $0.id == request.id && !$0.removed }) && request.state != .allowed { return true }
            if request.state == .allowed { return now - request.changed > 86_400 }
            return request.state != .ignored && now - request.asked > requestLife
        }
        return (result, changed || result.count != before)
    }

    /// What a request is signed over.
    static func message(method: String, target: String, time: String, id: String) -> String {
        "\(method.uppercased())\n\(target)\n\(time)\n\(id)"
    }

    /// The path and query of a URL as the server reads them off the request line.
    static func target(of url: URL) -> String {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.path }
        let path = parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath
        guard let query = parts.percentEncodedQuery, !query.isEmpty else { return path }
        return path + "?" + query
    }

    /// The headers that sign `request` as the member `id`.
    static func sign(_ request: inout URLRequest, id: String, token: String, now: Double = Date().timeIntervalSince1970) {
        guard let url = request.url else { return }
        let time = String(Int(now))
        request.setValue(id, forHTTPHeaderField: memberHeader)
        request.setValue(time, forHTTPHeaderField: timeHeader)
        request.setValue(MeshCrypto.sign(message(method: request.httpMethod ?? "GET", target: target(of: url), time: time, id: id), key: token),
                         forHTTPHeaderField: signHeader)
    }

    /// Whether a request's signature is `token`'s, made within the clock slack.
    static func verify(_ request: LocalRequest, token: String, now: Double = Date().timeIntervalSince1970) -> Bool {
        guard let id = request.headers[memberHeader], let time = request.headers[timeHeader], let signature = request.headers[signHeader],
              let stamp = Double(time), abs(now - stamp) <= clockSlack else { return false }
        let target = request.query.isEmpty ? request.path : request.path + "?" + request.query
        return MeshCrypto.same(signature, MeshCrypto.sign(message(method: request.method, target: target, time: time, id: id), key: token))
    }

    /// Whom this machine reaches: the members that answered it directly (1), and through them the ones they
    /// say they reach, up to `maxHops` members away.
    static func reach(direct: Set<String>, reported: [String: [String: Int]], me: String) -> [String: Int] {
        var reach: [String: Int] = [:]
        for id in direct where id != me { reach[id] = 1 }
        for neighbour in direct {
            for (id, hops) in reported[neighbour] ?? [:] where id != me && !direct.contains(id) && hops + 1 <= maxHops {
                reach[id] = min(reach[id] ?? Int.max, hops + 1)
            }
        }
        return reach
    }

    /// "host:port" with the port written out.
    static func normal(_ address: String) -> String {
        guard let url = FleetStore.url(for: address), let host = url.host else { return address }
        let name = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        return "\(name):\(url.port ?? StatusReport.defaultPort)"
    }

    /// Whether two typed addresses name the same place.
    static func same(_ a: String, _ b: String) -> Bool { normal(a).lowercased() == normal(b).lowercased() }
}

/// This machine's addresses on real networks, for its entry in the member list. Loopback, link-local and the
/// bridges of containers and virtual machines are left out: every machine has those, and they lead back to itself.
enum MeshAddresses {
    static let skipped = ["lo", "docker", "br-", "veth", "virbr", "bridge", "vmnet", "vnic", "utun", "awdl", "llw", "anpi", "cni", "flannel", "podman"]

    static func own(port: Int) -> [String] {
        var found: [String] = []
        for address in HostCalls.addresses() where !address.isV6 {
            if skipped.contains(where: { address.card.hasPrefix($0) }) { continue }
            let text = address.text
            if text.hasPrefix("127.") || text.hasPrefix("169.254.") || text == "0.0.0.0" { continue }
            let full = "\(text):\(port)"
            if !found.contains(full) { found.append(full) }
        }
        return found
    }
}

/// How to reach one machine of the list: straight, or through members that reach it.
struct MeshRoute: Sendable {
    struct Relay: Sendable {
        let id: String
        let name: String
        let address: String
    }
    /// The member at this address; nil for a machine that isn't one (it is asked as before).
    var member: MeshMember?
    /// Addresses to try, the one that last worked first.
    var candidates: [String] = []
    /// Whether one of them worked lately, so only that one is tried, and with the full wait.
    var settled = false
    var tryDirect = true
    var relays: [Relay] = []
    var myID = ""
    var myToken = ""
}

@MainActor
final class MeshStore: ObservableObject {
    static let shared = MeshStore()
    static let key = "meshState"
    /// Off: a machine that is alone doesn't take an invitation by itself, it shows it as a request.
    static let invitationsKey = "meshInvitations"

    @Published private(set) var state: MeshState
    /// Whether this process keeps the mesh (the service). The Mac app's window only reads what the service saved.
    private(set) var isOwner = false
    private var loaded = Date()
    private var task: Task<Void, Never>?

    // What is known of the others right now; none of it is saved.
    private var lastDirect: [String: Date] = [:]
    private var working: [String: String] = [:]
    private var failures: [String: Int] = [:]
    /// When Tailscale was last asked about this machine (its HTTPS address for viewers).
    private var tailscaleRead = Date.distantPast
    private var lastDirectTry: [String: Date] = [:]
    private var viaRelay: [String: String] = [:]
    private var lastSync: [String: Date] = [:]
    private var announced: Set<String> = []

    /// Called when a machine newly asks to join, for a notification.
    var onRequest: ((MeshRequest) -> Void)?
    /// The mesh's update settings: what this machine has, and what a member sent (`UpdateStore`).
    var settings: (() -> Updates.Settings?)?
    var onSettings: ((Updates.Settings?) -> Void)?
    /// For checks only: "host:port" addresses that count as unreachable from here (TOKENMETER_MESH_BLOCK, comma separated).
    nonisolated static let blocked: Set<String> = Set((ProcessInfo.processInfo.environment["TOKENMETER_MESH_BLOCK"] ?? "")
        .split(separator: ",").map { MeshLogic.normal(String($0)).lowercased() })

    private init() {
        state = Self.load() ?? MeshState(machineID: "", token: "", members: [])
        if state.machineID.isEmpty {
            let id = MeshCrypto.random(), token = MeshCrypto.random()
            state = MeshState(machineID: id, token: token, members: [
                MeshMember(id: id, name: StatusReport.machineName, addresses: [], token: token, version: StatusReport.appVersion,
                           gen: 0, removed: false, changed: Date().timeIntervalSince1970),
            ])
        }
    }

    private static func load() -> MeshState? {
        guard let data = Prefs.defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(MeshState.self, from: data)
    }

    private func save() {
        guard isOwner, let data = try? JSONEncoder().encode(state) else { return }
        Prefs.defaults.set(data, forKey: Self.key)
        Prefs.defaults.synchronize()
    }

    /// The window's copy, read again from what the service saved, at most every five seconds.
    func reloadIfStale() {
        guard !isOwner, Date().timeIntervalSince(loaded) > 5 else { return }
        loaded = Date()
        if let saved = Self.load(), saved != state { state = saved }
    }

    var me: MeshMember {
        state.members.first { $0.id == state.machineID }
            ?? MeshMember(id: state.machineID, name: StatusReport.machineName, addresses: [], token: state.token,
                          version: StatusReport.appVersion, gen: 0, removed: false, changed: 0)
    }

    /// The other members, as last heard.
    var others: [MeshMember] { state.members.filter { $0.id != state.machineID && !$0.removed } }
    var isAlone: Bool { others.isEmpty }

    func member(_ id: String) -> MeshMember? { state.members.first { $0.id == id } }

    /// The member read at `address` in the list of machines, if it is one.
    func member(at address: String) -> MeshMember? {
        if let id = state.keys.first(where: { MeshLogic.same($0.value, address) })?.key, let found = member(id), !found.removed { return found }
        let normal = MeshLogic.normal(address).lowercased()
        return others.first { $0.addresses.contains { MeshLogic.normal($0).lowercased() == normal } }
    }

    /// The name of the member a machine is read through, when it isn't reached directly.
    func via(at address: String) -> String? {
        guard let target = member(at: address), let relay = viaRelay[target.id] else { return nil }
        return member(relay)?.name
    }

    /// Whether a member was reached lately, directly or through another.
    func reaches(_ id: String) -> Bool {
        if let last = lastDirect[id], Date().timeIntervalSince(last) < MeshLogic.reachedFor { return true }
        return viaRelay[id] != nil
    }

    // MARK: Starting

    /// The service calls this once its port is open: it keeps the mesh from then on.
    func start(port: Int) {
        isOwner = true
        refreshSelf(port: port)
        adoptLegacy()
        reconcile()
        save()
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.tick(port: port)
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    /// This machine's own entry, kept to its name, version and addresses of the moment.
    private func refreshSelf(port: Int) {
        var entry = me
        let addresses = MeshAddresses.own(port: port)
        // Tailscale is asked at most every ten minutes here (it answers from what it knows, and sends nothing).
        if Date().timeIntervalSince(tailscaleRead) > 600 {
            tailscaleRead = Date()
            _ = TailscaleSelf.current()
        }
        let dashboard = TailscaleSelf.cached()?.served[port]
        guard entry.name != StatusReport.machineName || entry.version != StatusReport.appVersion || entry.addresses != addresses
            || entry.token != state.token || entry.dashboard != dashboard else { return }
        entry.dashboard = dashboard
        entry.name = StatusReport.machineName
        entry.version = StatusReport.appVersion
        entry.addresses = addresses
        entry.token = state.token
        entry.changed = Date().timeIntervalSince1970
        replace(entry)
    }

    private func replace(_ entry: MeshMember) {
        if let index = state.members.firstIndex(where: { $0.id == entry.id }) { state.members[index] = entry } else { state.members.append(entry) }
    }

    /// The machines listed under Other Machines before the mesh become the first to be asked: each is invited,
    /// and one that listed this machine too is let in when it asks.
    private func adoptLegacy() {
        for peer in FleetStore.shared.peers where member(at: peer.address) == nil
            && !state.outgoing.contains(where: { MeshLogic.same($0.address, peer.address) }) {
            state.outgoing.append(MeshOutgoing(address: peer.address, invite: true, legacy: true, state: .asking, name: "", problem: "",
                                               asked: 0))
        }
    }

    /// Every member is in the list of machines this one reads, and no machine that was removed is.
    private func reconcile() {
        for member in others {
            if let key = state.keys[member.id] {
                FleetStore.shared.adopt(key)
            } else if let first = member.addresses.first {
                // A typed address that turned out to be this member keeps what was read from it so far.
                let known = FleetStore.shared.peers.first { peer in member.addresses.contains { MeshLogic.same($0, peer.address) } }?.address
                state.keys[member.id] = known ?? first
                FleetStore.shared.adopt(known ?? first)
            }
        }
        for (id, key) in state.keys where !others.contains(where: { $0.id == id }) {
            state.keys[id] = nil
            FleetStore.shared.drop(key)
        }
        // Decided before the list is changed: the check reads the same state.
        let joined = state.outgoing.filter { member(at: $0.address) != nil }.map(\.address)
        if !joined.isEmpty { state.outgoing.removeAll { joined.contains($0.address) } }
    }

    // MARK: Asking and being asked

    /// Adds a machine by address (`invite`), or asks the mesh of the member at that address to let this machine
    /// in. Returns why not, when the address is no good.
    @discardableResult
    func ask(_ address: String, invite: Bool) -> String? {
        let address = address.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !address.isEmpty, let url = FleetStore.url(for: address), let host = url.host else { return "“\(address)” isn't a host name or address." }
        if (url.port ?? StatusReport.defaultPort) == FleetStore.ownPort,
           FleetStore.isThisMachine(host, addresses: FleetStore.ownAddresses(), hostName: FleetStore.ownHostName()) {
            return "“\(address)” is \(FleetStore.thisMachine) itself."
        }
        if let member = member(at: address) { return "\(member.name) is in the mesh already." }
        if let index = state.outgoing.firstIndex(where: { MeshLogic.same($0.address, address) }) {
            state.outgoing[index].asked = 0
            state.outgoing[index].invite = invite
        } else {
            state.outgoing.append(MeshOutgoing(address: address, invite: invite, legacy: false, state: .asking, name: "", problem: "", asked: 0))
        }
        save()
        return nil
    }

    /// Stops asking at an address.
    func cancel(_ address: String) {
        state.outgoing.removeAll { MeshLogic.same($0.address, address) }
        save()
    }

    /// A machine says hello: `host` is where its connection came from.
    func receive(_ hello: MeshHello, request: LocalRequest) -> LocalResponse {
        var from = hello.from
        let now = Date().timeIntervalSince1970
        guard !from.id.isEmpty, from.id != state.machineID, from.token.count >= 32, from.id.count <= 128, from.name.count <= 200 else {
            return .text("Not a hello from another Tokenmeter.\n", code: 400)
        }
        // The address the connection came from leads back to it more surely than what it says of itself.
        if let host = request.headers[MeshLogic.peerAddressHeader], !host.isEmpty,
           let port = from.addresses.first.flatMap({ FleetStore.url(for: $0)?.port }) {
            let seen = "\(host):\(port)"
            from.addresses.removeAll { $0 == seen }
            from.addresses.insert(seen, at: 0)
        }
        from.addresses = Array(from.addresses.prefix(8))
        // A machine already known is believed only under the key it was known by.
        let known = member(from.id)
        let asked = state.requests.first { $0.id == from.id }
        if let token = (known.map { $0.removed ? nil : $0.token } ?? nil) ?? asked?.token, !MeshLogic.verify(request, token: token) {
            return .text("That hello isn't signed with the key this machine knows \(from.name) by.\n", code: 403)
        }
        if !MeshLogic.verify(request, token: from.token) { return .text("That hello isn't signed.\n", code: 403) }

        if let known, !known.removed { return answer(member: true) }

        let invited = hello.invite && isAlone && Prefs.defaults.object(forKey: Self.invitationsKey) as? Bool != false
        if state.trusted.contains(from.id) || invited {
            admit(from, now: now)
            return answer(member: true)
        }
        if let index = state.requests.firstIndex(where: { $0.id == from.id }) {
            state.requests[index].asked = now
            state.requests[index].name = from.name
            state.requests[index].addresses = from.addresses
            state.requests[index].version = from.version
            if state.requests[index].state == .allowed { state.requests[index].state = .waiting; state.requests[index].changed = now }
        } else {
            state.requests.append(MeshRequest(id: from.id, name: from.name, addresses: from.addresses, token: from.token, version: from.version,
                                              asked: now, state: .waiting, until: 0, changed: now))
        }
        announce()
        save()
        return answer(member: false)
    }

    private func answer(member: Bool) -> LocalResponse {
        let answer = MeshHelloAnswer(state: member ? "member" : "waiting", id: state.machineID, name: StatusReport.machineName,
                                     members: member ? state.members : nil, requests: member ? state.requests : nil)
        return LocalResponse(body: (try? JSONEncoder().encode(answer)) ?? Data("{}".utf8))
    }

    /// Tells of requests that newly show, once each time they come up.
    private func announce() {
        let now = Date().timeIntervalSince1970
        let open = Set(state.requests.filter { $0.isOpen(at: now) }.map(\.id))
        for request in state.requests where open.contains(request.id) && !announced.contains(request.id) { onRequest?(request) }
        announced = open
    }

    /// Lets a machine in: it becomes a member, here and, as the list is passed on, everywhere.
    private func admit(_ machine: MeshMember, now: Double) {
        var entry = machine
        entry.gen = max(member(machine.id)?.gen ?? 0, machine.gen) + 1
        entry.removed = false
        entry.changed = now
        replace(entry)
        if let index = state.requests.firstIndex(where: { $0.id == machine.id }) {
            state.requests[index].state = .allowed
            state.requests[index].changed = now
        }
        state.trusted.removeAll { $0 == machine.id }
        if let first = entry.addresses.first, state.keys[entry.id] == nil {
            // Asked for at a typed address: that stays its place in the list.
            let typed = state.outgoing.first { outgoing in entry.addresses.contains { MeshLogic.same($0, outgoing.address) } }?.address
            let known = FleetStore.shared.peers.first { peer in entry.addresses.contains { MeshLogic.same($0, peer.address) } }?.address
            state.keys[entry.id] = typed ?? known ?? first
        }
        reconcile()
        save()
    }

    // MARK: Deciding

    /// "Allow", and "Allow After All" for an ignored one. False when no such request is kept.
    @discardableResult
    func allow(_ id: String) -> Bool {
        guard let request = state.requests.first(where: { $0.id == id }), request.state != .allowed else { return false }
        admit(MeshMember(id: request.id, name: request.name, addresses: request.addresses, token: request.token, version: request.version,
                         gen: 0, removed: false, changed: 0), now: Date().timeIntervalSince1970)
        return true
    }

    /// "Not Now", "Ignore", and back to waiting (the undo of either).
    @discardableResult
    func decide(_ id: String, _ decision: MeshRequest.State) -> Bool {
        guard decision != .allowed, let index = state.requests.firstIndex(where: { $0.id == id }), state.requests[index].state != .allowed else { return false }
        let now = Date().timeIntervalSince1970
        state.requests[index].state = decision
        state.requests[index].until = decision == .later ? now + MeshLogic.later : 0
        state.requests[index].changed = now
        announced.remove(id)
        save()
        return true
    }

    /// Removes a member for every member. What was read from it stays.
    @discardableResult
    func remove(_ id: String) -> Bool {
        guard id != state.machineID, var entry = member(id), !entry.removed else { return false }
        entry.gen += 1
        entry.removed = true
        entry.changed = Date().timeIntervalSince1970
        replace(entry)
        forget(id)
        reconcile()
        save()
        return true
    }

    private func forget(_ id: String) {
        lastDirect[id] = nil
        working[id] = nil
        failures[id] = nil
        state.reported[id] = nil
        viaRelay[id] = nil
        lastSync[id] = nil
    }

    /// Removes the member read at an address of the machines list, when there is one.
    func removeMember(at address: String) {
        if let member = member(at: address) { remove(member.id) }
        cancel(address)
    }

    /// This machine was removed by a member: it is alone again, and asks nobody by itself.
    private func leave() {
        let gone = others.map(\.id)
        let mine = state.machineID
        state.members.removeAll { $0.id != mine }
        state.requests = []
        state.trusted = []
        state.outgoing = []
        gone.forEach(forget)
        reconcile()
        save()
        FileHandle.standardError.write(Data("Mesh: this machine was removed from its mesh by another member.\n".utf8))
    }

    // MARK: Passing the lists on

    /// A member's lists arrive (it asked, or answered): they are merged into this machine's.
    func take(_ sync: MeshSync, from id: String?) {
        let now = Date().timeIntervalSince1970
        if id != nil { onSettings?(sync.settings) }
        let merged = MeshLogic.merge(sync.members, into: state.members, me: state.machineID)
        var changed = merged.changed
        state.members = merged.members
        if let aboutMe = merged.aboutMe {
            var mine = me
            if aboutMe.removed && aboutMe.gen > mine.gen {
                leave()
                return
            }
            if aboutMe.gen > mine.gen {
                mine.gen = aboutMe.gen
                replace(mine)
                changed = true
            }
        }
        let requests = MeshLogic.merge(sync.requests, into: state.requests, members: state.members, me: state.machineID, now: now)
        state.requests = requests.requests
        changed = changed || requests.changed
        if let incoming = sync.viewers {
            let viewers = ViewerLogic.merge(incoming, into: state.viewers)
            state.viewers = viewers.viewers
            changed = changed || viewers.changed
        }
        if let id {
            if state.reported[id] != sync.reach {
                state.reported[id] = sync.reach
                changed = true
            }
            lastSync[id] = Date()
        }
        if changed {
            reconcile()
            announce()
            save()
        }
    }

    /// What this machine tells a member.
    func outgoingSync() -> MeshSync {
        let now = Date()
        let direct = Set(lastDirect.filter { now.timeIntervalSince($0.value) < MeshLogic.reachedFor }.keys)
        return MeshSync(members: state.members, requests: state.requests,
                        reach: MeshLogic.reach(direct: direct, reported: state.reported, me: state.machineID),
                        settings: settings?(), viewers: state.viewers)
    }

    /// The member that signed a request, if its signature holds.
    func member(signing request: LocalRequest) -> MeshMember? {
        guard let id = request.headers[MeshLogic.memberHeader], let member = member(id), !member.removed, member.id != state.machineID,
              MeshLogic.verify(request, token: member.token) else { return nil }
        return member
    }

    /// Whether a request is signed by a machine that was a member and has been removed.
    func wasRemoved(signing request: LocalRequest) -> Bool {
        guard let id = request.headers[MeshLogic.memberHeader], let member = member(id), member.removed else { return false }
        return MeshLogic.verify(request, token: member.token)
    }

    // MARK: Viewers

    /// The pairing code shown now, if any: it works once, until `until`, and is voided after a few wrong tries.
    /// Kept in memory only, on the machine that shows it.
    private(set) var pairing: (code: String, until: Double, tries: Int)?
    /// When each viewer last read this machine; not saved.
    private(set) var viewerSeen: [String: Date] = [:]

    /// The viewers that may read now.
    var viewers: [MeshViewer] { state.viewers.filter { !$0.removed } }

    /// "Add a Viewer": a new code, replacing any shown before.
    func newPairingCode(now: Double = Date().timeIntervalSince1970) -> (code: String, until: Double) {
        let code = ViewerLogic.newCode()
        pairing = (code, now + ViewerLogic.codeLife, 0)
        return (code, now + ViewerLogic.codeLife)
    }

    /// The code shown now, while it still works.
    func currentPairing(now: Double = Date().timeIntervalSince1970) -> (code: String, until: Double)? {
        guard let pairing, pairing.until > now, pairing.tries < ViewerLogic.codeTries else { return nil }
        return (pairing.code, pairing.until)
    }

    func cancelPairing() { pairing = nil }

    /// A device pairing with `code`: a new viewer, or what was wrong. The code is used up either way it succeeds.
    func pair(code: String, name: String, now: Double = Date().timeIntervalSince1970) -> Result<MeshViewer, ViewerProblem> {
        guard var pairing, pairing.until > now, pairing.tries < ViewerLogic.codeTries else {
            self.pairing = nil
            return .failure(ViewerProblem(text: "No pairing code is shown on this machine now. Press Add a Viewer on its Mesh page."))
        }
        let typed = code.filter(\.isNumber)
        guard MeshCrypto.same(typed, pairing.code) else {
            pairing.tries += 1
            self.pairing = pairing.tries >= ViewerLogic.codeTries ? nil : pairing
            return .failure(ViewerProblem(text: pairing.tries >= ViewerLogic.codeTries
                ? "Too many wrong codes: this one no longer works. Press Add a Viewer again."
                : "That code isn't the one shown."))
        }
        self.pairing = nil
        let viewer = MeshViewer(id: MeshCrypto.random(), name: ViewerLogic.cleanName(name), token: MeshCrypto.random(),
                                pairedOn: StatusReport.machineName, paired: now, removed: false, changed: now)
        state.viewers.append(viewer)
        viewerSeen[viewer.id] = Date()
        save()
        Task { [weak self] in await self?.syncAll() }
        return .success(viewer)
    }

    /// Removes a viewer for every member.
    @discardableResult
    func removeViewer(_ id: String, now: Double = Date().timeIntervalSince1970) -> Bool {
        guard let index = state.viewers.firstIndex(where: { $0.id == id && !$0.removed }) else { return false }
        state.viewers[index].removed = true
        state.viewers[index].token = ""
        state.viewers[index].changed = now
        viewerSeen[id] = nil
        save()
        Task { [weak self] in await self?.syncAll() }
        return true
    }

    /// The viewer that signed a request, or whose cookie it carries, if that holds.
    func viewer(for request: LocalRequest) -> MeshViewer? {
        var found: MeshViewer?
        if let id = request.headers[ViewerLogic.viewerHeader] {
            if let viewer = viewers.first(where: { $0.id == id }), ViewerLogic.verify(request, token: viewer.token) { found = viewer }
        } else if let value = ViewerLogic.cookieValue(request.headers["cookie"]), let parts = ViewerLogic.cookieParts(value),
                  let viewer = viewers.first(where: { $0.id == parts.id }), ViewerLogic.cookieHolds(value, token: viewer.token) {
            found = viewer
        }
        if let found { viewerSeen[found.id] = Date() }
        return found
    }

    /// Passes the lists on to every member now, so a viewer added or removed here counts everywhere at once.
    private func syncAll() async {
        for member in others { await sync(with: member) }
    }

    // MARK: Reaching the others

    func route(for address: String) -> MeshRoute {
        reloadIfStale()
        var route = MeshRoute(myID: state.machineID, myToken: state.token)
        guard let target = member(at: address) else { return route }
        route.member = target
        var candidates: [String] = []
        if let known = working[target.id] {
            candidates = [known]
            route.settled = true
        } else {
            for candidate in [state.keys[target.id] ?? address] + target.addresses
            where !candidates.contains(where: { MeshLogic.same($0, candidate) }) {
                candidates.append(candidate)
            }
            // Two a time, starting further along after each round that reached none, so a long list of
            // addresses can't use up the time the asker waits.
            if candidates.count > 2 {
                let start = (failures[target.id] ?? 0) % candidates.count
                candidates = Array((candidates[start...] + candidates[..<start]).prefix(2))
            }
        }
        route.candidates = candidates
        let now = Date()
        for other in others where other.id != target.id {
            guard let last = lastDirect[other.id], now.timeIntervalSince(last) < MeshLogic.reachedFor * 2,
                  let hops = state.reported[other.id]?[target.id], hops < MeshLogic.maxHops,
                  let address = working[other.id] ?? state.keys[other.id] else { continue }
            route.relays.append(MeshRoute.Relay(id: other.id, name: other.name, address: address))
        }
        let reported = state.reported
        route.relays.sort { (reported[$0.id]?[target.id] ?? 9) < (reported[$1.id]?[target.id] ?? 9) }
        // A member that keeps not answering directly is read through another, and tried directly once a minute.
        if (failures[target.id] ?? 0) >= 2, !route.relays.isEmpty, let tried = lastDirectTry[target.id], now.timeIntervalSince(tried) < 60 {
            route.tryDirect = false
        }
        return route
    }

    func noteDirect(_ id: String, address: String) {
        lastDirect[id] = Date()
        lastDirectTry[id] = Date()
        working[id] = address
        failures[id] = 0
        viaRelay[id] = nil
    }

    func noteDirectFailed(_ id: String) {
        failures[id, default: 0] += 1
        lastDirectTry[id] = Date()
        working[id] = nil
    }

    func noteRelayed(_ id: String, through relay: String?) {
        viaRelay[id] = relay
    }

    // MARK: The clock

    private func tick(port: Int) async {
        refreshSelf(port: port)
        if Prefs.defaults.object(forKey: "statusEndpointNetwork") as? Bool == false { return }
        let now = Date().timeIntervalSince1970
        // Hellos: at once when new, then every ten seconds while waiting, and every two minutes to an old version,
        // so it joins soon after it is updated.
        for outgoing in state.outgoing {
            let pause: Double = outgoing.state == .old ? 120 : (outgoing.state == .asking && !outgoing.problem.isEmpty ? 30 : 10)
            guard now - outgoing.asked >= pause else { continue }
            await hello(outgoing)
        }
        // The lists, to every member that can be reached directly, every fifteen seconds.
        for member in others {
            if let last = lastSync[member.id], Date().timeIntervalSince(last) < 15 { continue }
            await sync(with: member)
        }
        announce()
        if state.requests.contains(where: { $0.state != .ignored && now - $0.asked > MeshLogic.requestLife }) {
            state.requests.removeAll { $0.state != .ignored && now - $0.asked > MeshLogic.requestLife }
            save()
        }
    }

    private func hello(_ outgoing: MeshOutgoing) async {
        guard let status = FleetStore.url(for: outgoing.address), var parts = URLComponents(url: status, resolvingAgainstBaseURL: false) else { return }
        parts.path = "/mesh/hello"
        parts.query = nil
        guard let url = parts.url else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 5
        request.httpBody = try? JSONEncoder().encode(MeshHello(from: me, invite: outgoing.invite))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        MeshLogic.sign(&request, id: state.machineID, token: state.token)
        let asked = request
        let result: (Data, URLResponse)?
        if Self.blocked.contains(MeshLogic.normal(outgoing.address).lowercased()) { result = nil } else { result = try? await HTTPFetch.data(for: asked) }

        guard let index = state.outgoing.firstIndex(where: { $0.address == outgoing.address }) else { return }
        state.outgoing[index].asked = Date().timeIntervalSince1970
        guard let (data, response) = result, let http = response as? HTTPURLResponse else {
            state.outgoing[index].problem = "No answer"
            save()
            return
        }
        if http.statusCode == 404 || http.statusCode == 405 {
            state.outgoing[index].state = .old
            state.outgoing[index].problem = "Runs a Tokenmeter from before the mesh: update it there to join"
            save()
            return
        }
        guard http.statusCode == 200, let answer = try? JSONDecoder().decode(MeshHelloAnswer.self, from: data), !answer.id.isEmpty,
              answer.id != state.machineID else {
            state.outgoing[index].problem = http.statusCode == 403 ? "Refused the hello" : "Answered HTTP \(http.statusCode)"
            save()
            return
        }
        state.outgoing[index].name = answer.name
        state.outgoing[index].problem = ""
        // The machine at an address typed here is let in when it asks in turn.
        if !state.trusted.contains(answer.id) { state.trusted.append(answer.id) }
        if answer.state == "member", let members = answer.members {
            state.keys[answer.id] = state.keys[answer.id] ?? outgoing.address
            state.outgoing.remove(at: index)
            if let asked = state.requests.firstIndex(where: { $0.id == answer.id }) {
                state.requests[asked].state = .allowed
                state.requests[asked].changed = Date().timeIntervalSince1970
            }
            state.trusted.removeAll { $0 == answer.id }
            noteDirect(answer.id, address: outgoing.address)
            take(MeshSync(members: members, requests: answer.requests ?? [], reach: [:]), from: nil)
            reconcile()
            save()
        } else {
            state.outgoing[index].state = .waiting
            save()
        }
    }

    private func sync(with member: MeshMember) async {
        guard let key = state.keys[member.id], let status = FleetStore.url(for: key), var parts = URLComponents(url: status, resolvingAgainstBaseURL: false) else { return }
        parts.path = "/mesh/sync"
        parts.query = nil
        guard let url = parts.url else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 5
        request.httpBody = try? JSONEncoder().encode(outgoingSync())
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        lastSync[member.id] = Date()
        let asked = request
        guard let (data, response) = try? await MeshFetch.data(for: asked, peer: key, relay: false), let http = response as? HTTPURLResponse else { return }
        if http.statusCode == 403, ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["removed"] as? Bool == true {
            leave()
            return
        }
        guard http.statusCode == 200, let answer = try? JSONDecoder().decode(MeshSync.self, from: data) else { return }
        take(answer, from: member.id)
    }
}

/// Requests to the machines of the list: signed, sent to an address that reaches the member, or passed through
/// another member when none does.
enum MeshFetch {
    /// `request` as built for `peer`'s address in the list. A machine that isn't a member is asked as it is.
    /// `direct` tries the member's own addresses even when it was lately read through another, and waits the
    /// request's whole time for them: for what can't be passed on as it is (a POST, which a relay doesn't carry).
    static func data(for request: URLRequest, peer: String, relay: Bool = true, hops: Int = MeshLogic.maxHops - 1,
                     direct: Bool = false) async throws -> (Data, URLResponse) {
        let route = await MeshStore.shared.route(for: peer)
        guard let member = route.member, let url = request.url else {
            var plain = request
            if !route.myID.isEmpty { MeshLogic.sign(&plain, id: route.myID, token: route.myToken) }
            return try await HTTPFetch.data(for: plain)
        }
        var failure: Error = URLError(.cannotConnectToHost)
        if route.tryDirect || direct {
            for candidate in route.candidates {
                guard let place = FleetStore.url(for: candidate), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { continue }
                parts.host = place.host
                parts.port = place.port
                guard let straight = parts.url else { continue }
                if MeshStore.blocked.contains(MeshLogic.normal(candidate).lowercased()) { continue }
                var asked = request
                asked.url = straight
                if !route.settled, !direct { asked.timeoutInterval = min(request.timeoutInterval, 2) }
                MeshLogic.sign(&asked, id: route.myID, token: route.myToken)
                do {
                    let (data, response) = try await HTTPFetch.data(for: asked)
                    if (response as? HTTPURLResponse)?.value(forHTTPHeaderField: MeshLogic.idHeader) == member.id {
                        await MeshStore.shared.noteDirect(member.id, address: candidate)
                        return (data, response)
                    }
                    // Something answers there, but not this member.
                    failure = URLError(.badServerResponse)
                } catch {
                    failure = error
                }
            }
            await MeshStore.shared.noteDirectFailed(member.id)
        }
        guard relay, hops > 0 else { throw failure }
        let target = MeshLogic.target(of: url)
        for through in route.relays {
            guard let place = FleetStore.url(for: through.address), var parts = URLComponents(url: place, resolvingAgainstBaseURL: false) else { continue }
            parts.path = "/mesh/relay"
            parts.queryItems = [URLQueryItem(name: "to", value: member.id), URLQueryItem(name: "hops", value: String(hops)),
                                URLQueryItem(name: "p", value: target)]
            // "+" and "&" inside the passed-on path must not read as part of this query.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            guard let relayed = parts.url, !MeshStore.blocked.contains(MeshLogic.normal(through.address).lowercased()) else { continue }
            var asked = URLRequest(url: relayed)
            asked.timeoutInterval = request.timeoutInterval + 3
            for (name, value) in request.allHTTPHeaderFields ?? [:] where name.lowercased().hasPrefix("x-tokenmeter-") { asked.setValue(value, forHTTPHeaderField: name) }
            MeshLogic.sign(&asked, id: route.myID, token: route.myToken)
            guard let (data, response) = try? await HTTPFetch.data(for: asked), let http = response as? HTTPURLResponse,
                  http.value(forHTTPHeaderField: MeshLogic.idHeader) == member.id else { continue }
            await MeshStore.shared.noteRelayed(member.id, through: through.id)
            return (data, response)
        }
        await MeshStore.shared.noteRelayed(member.id, through: nil)
        throw failure
    }
}
