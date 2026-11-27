#if os(Linux) || TOKENMETER_SERVICE
import Foundation

/// Targets as routes (App/Targets.swift, App/TargetStore.swift):
///
/// - `GET /targets`: every target set here, and on the other members of this machine's mesh as last asked, with
///   how each stands, and the servers of every machine of the fleet. Viewers may read it.
/// - `POST /targets` `{"action": "add", "server", "model"?, "figure", "threshold"?, "percent", "days"?, "alert"?}`,
///   `{"action": "update", "id", "threshold"?, "percent"?, "days"?, "alert"?}` or `{"action": "remove", "id"}`.
///   With `"machine"`: a member's id or name, to change that member's targets through this machine, or "all" to
///   add the target on this machine and every member it reaches. The server "*" is every server of the machine.
///   This machine only.
/// - `POST /targets/check`: Check Against Last Week, the target as it would be added replayed day by day
///   (`"machine"` as above).
/// - `GET /targets/normal?server=&model=&figure=&machine=`: Start From Normal, the value the requests of the last
///   7 days suggest (their 95th percentile plus 25%).
/// - `POST /mesh/targets`: a member reads, changes, checks or asks the normal of this machine's targets. Members
///   only; sealed with the asking member's key like `POST /mesh/alerts`.
enum TargetRoutes {
    static let meshPath = "/mesh/targets"

    /// What one member asks another, sealed: "get", "change" (the fields of `POST /targets`), "check" (the
    /// target as `POST /targets/check` takes it) or "normal" (`figure`, `server`, `model`).
    struct Question: Codable {
        var action: String
        var fields: Data?
        var time: Double
    }

    /// Check Against Last Week on every machine: a line for each.
    struct Checked: Encodable { let sentence: String; let results: [String] }

    @MainActor static func start() {
        let endpoint = StatusEndpoint.shared
        endpoint.route("GET", "/targets") { _ in TokenmeterService.json(TargetFleet.shared.current()) }
        // The requests naming another machine wait for it, so the server calls `remote` for them (Linux/Service.swift).
        endpoint.route("POST", "/targets") { request in
            if let refusal = TokenmeterService.refusal(request) { return refusal }
            if let refused = apply(request.fields, body: request.body) { return .text(refused.text + "\n", code: refused.code) }
            return TokenmeterService.json(TargetFleet.shared.current())
        }
        // Check Against Last Week: the target as it would be added, replayed over the last 7 days. Changes nothing.
        endpoint.route("POST", "/targets/check") { request in
            switch check(request.body) {
            case .failure(let problem): return .text(problem.text + "\n", code: 400)
            case .success(let replay): return TokenmeterService.json(replay)
            }
        }
        endpoint.route("GET", "/targets/normal") { request in
            guard let figure = ServiceTarget.Figure(rawValue: request.value("figure") ?? ""), let server = request.value("server") else {
                return .text("Say the server and the figure.\n", code: 400)
            }
            return TokenmeterService.json(normal(figure, server: server, model: request.value("model")))
        }
        let mesh = MeshStore.shared
        endpoint.route("POST", meshPath) { request in
            guard let member = mesh.member(signing: request) else { return .text("Members of this mesh only.\n", code: 403) }
            guard let sealed = request.fields["sealed"] as? String, let opened = MeshCrypto.open(sealed, key: member.token),
                  let question = try? JSONDecoder().decode(Question.self, from: opened) else {
                return .text("Send the question sealed with your key.\n", code: 400)
            }
            guard abs(Date().timeIntervalSince1970 - question.time) < AlertRoutes.freshFor else { return .text("That question is too old.\n", code: 400) }
            let body = question.fields ?? Data()
            let fields = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any]) ?? [:]
            var reply: [String: Any] = [:]
            func object<T: Encodable>(_ value: T) -> Any? { (try? JSONEncoder().encode(value)).flatMap { try? JSONSerialization.jsonObject(with: $0) } }
            switch question.action {
            case "get":
                reply["answer"] = object(TargetsAnswer())
            case "change":
                if let refused = apply(fields, body: body) {
                    reply["problem"] = refused.text
                } else {
                    print("Targets: \(member.name) changed this machine's targets (\(fields["action"] as? String ?? "")).")
                }
                reply["answer"] = object(TargetsAnswer())
            case "check":
                switch check(body) {
                case .failure(let problem): reply["problem"] = problem.text
                case .success(let replay): reply["answer"] = object(replay)
                }
            case "normal":
                guard let figure = ServiceTarget.Figure(rawValue: fields["figure"] as? String ?? ""), let server = fields["server"] as? String else {
                    return .text("Say the server and the figure.\n", code: 400)
                }
                reply["answer"] = object(normal(figure, server: server, model: fields["model"] as? String))
            default:
                return .text("The action is get, change, check or normal.\n", code: 400)
            }
            let data = (try? JSONSerialization.data(withJSONObject: reply)) ?? Data()
            return TokenmeterService.json(["sealed": MeshCrypto.seal(data, key: member.token)])
        }
    }

    // MARK: This machine's targets

    /// Adds, changes or removes one of this machine's targets; nil when done, else what is wrong.
    @MainActor static func apply(_ fields: [String: Any], body: Data) -> (text: String, code: Int)? {
        let store = TargetStore.shared
        let id = fields["id"] as? String ?? ""
        switch (fields["action"] as? String ?? "").lowercased() {
        case "add":
            guard let input = try? JSONDecoder().decode(ServiceTarget.Input.self, from: body) else {
                return ("A target needs its server, figure and percent.", 400)
            }
            if case .failure(let problem) = store.add(input) { return (problem.text, 400) }
        case "update":
            if let problem = store.update(id, threshold: JSONValue.double(fields["threshold"]), percent: JSONValue.double(fields["percent"]),
                                          days: JSONValue.double(fields["days"]), alert: fields["alert"] as? Bool) {
                return (problem, 400)
            }
        case "remove":
            if let problem = store.remove(id) { return (problem, 404) }
        default:
            return ("The action is add, update or remove.", 400)
        }
        return nil
    }

    @MainActor static func check(_ body: Data) -> Result<TargetJudge.Replay, TargetProblem> {
        guard let input = try? JSONDecoder().decode(ServiceTarget.Input.self, from: body) else {
            return .failure(.init("Send the target as it would be added."))
        }
        return TargetStore.shared.check(input)
    }

    @MainActor static func normal(_ figure: ServiceTarget.Figure, server: String, model: String?) -> TargetsAnswer.Normal {
        var server = server.trimmingCharacters(in: .whitespaces).lowercased()
        if server == "all" { server = ServiceTarget.allServers }
        return TargetsAnswer.Normal(figure, server: server, model: model.flatMap { $0.isEmpty ? nil : $0 })
    }

    // MARK: Another machine's targets

    /// The member a request names by id or name; nil for this machine (no name, or its own).
    @MainActor static func named(_ wanted: String) -> (member: MeshMember?, here: Bool) {
        let wanted = wanted.trimmingCharacters(in: .whitespaces)
        let mesh = MeshStore.shared
        if wanted.isEmpty || wanted == mesh.state.machineID || wanted.lowercased() == StatusReport.machineName.lowercased() { return (nil, true) }
        return (mesh.others.first { $0.id == wanted || $0.name.lowercased() == wanted.lowercased() }, false)
    }

    /// Whether a request to `path` names another machine (or "all"), so it waits for that one's answer.
    @MainActor static func isRemote(_ request: LocalRequest) -> Bool {
        let wanted: String
        switch (request.method.uppercased(), request.path) {
        case ("POST", "/targets"), ("POST", "/targets/check"): wanted = request.fields["machine"] as? String ?? ""
        case ("GET", "/targets/normal"): wanted = request.value("machine") ?? ""
        default: return false
        }
        return !named(wanted).here
    }

    /// Asks `member` one sealed question about its targets: its answer (as JSON) or what went wrong.
    @MainActor static func ask(_ member: MeshMember, _ action: String, fields: [String: Any]? = nil,
                               timeout: TimeInterval = 10) async -> (answer: Data?, problem: String?) {
        let body = fields.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        guard let plain = try? JSONEncoder().encode(Question(action: action, fields: body, time: Date().timeIntervalSince1970)) else {
            return (nil, "The question couldn't be written.")
        }
        let (reply, problem) = await AlertRoutes.askSealed(member, path: meshPath, plain: plain,
                                                           tooOld: "\(member.name) runs a Tokenmeter from before targets could be set from another machine. Update it first.",
                                                           timeout: timeout)
        guard let reply else { return (nil, problem ?? "No answer.") }
        let object = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any] ?? [:]
        if action == "change", let answer = object["answer"], let data = try? JSONSerialization.data(withJSONObject: answer),
           let targets = try? JSONDecoder().decode(TargetsAnswer.self, from: data) {
            TargetFleet.shared.took(targets, from: member)
        }
        if let refused = object["problem"] as? String { return (nil, refused) }
        guard let answer = object["answer"], let data = try? JSONSerialization.data(withJSONObject: answer) else {
            return (nil, "\(member.name)'s answer couldn't be read.")
        }
        return (data, nil)
    }

    /// `POST /targets`, `POST /targets/check` and `GET /targets/normal` for another member, or for "all": this
    /// machine and every member that can be set.
    @MainActor static func remote(_ request: LocalRequest) async -> LocalResponse {
        if let refusal = TokenmeterService.refusal(request) { return refusal }
        let isNormal = request.path == "/targets/normal"
        var fields = request.fields
        if isNormal {
            fields = ["figure": request.value("figure") ?? "", "server": request.value("server") ?? "", "model": request.value("model") ?? ""]
        }
        let wanted = ((isNormal ? request.value("machine") : request.fields["machine"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
        fields["machine"] = nil
        let action = isNormal ? "normal" : request.path == "/targets/check" ? "check" : "change"
        if wanted.lowercased() == "all" { return await everywhere(action, fields: fields) }
        guard let member = named(wanted).member else { return .text("No machine of the mesh is called \(wanted).\n", code: 404) }
        let (answer, problem) = await ask(member, action, fields: fields)
        guard let answer else { return .text((problem ?? "No answer.") + "\n", code: action == "change" || action == "check" ? 400 : 502) }
        if action == "change" { return TokenmeterService.json(TargetFleet.shared.current()) }
        return LocalResponse(body: answer)
    }

    /// One action on this machine and every member that can be set. A target added this way is about every
    /// server ("*") unless it names one; each machine judges and alerts on its own.
    @MainActor static func everywhere(_ action: String, fields: [String: Any]) async -> LocalResponse {
        var fields = fields
        if (fields["server"] as? String ?? "").isEmpty || (fields["server"] as? String)?.lowercased() == "all" {
            fields["server"] = ServiceTarget.allServers
        }
        let body = (try? JSONSerialization.data(withJSONObject: fields)) ?? Data()
        let members = TargetFleet.shared.settable
        var lines: [String] = []
        switch action {
        case "change":
            guard (fields["action"] as? String)?.lowercased() == "add" else {
                return .text("On every machine at once, targets can only be added. Change or remove each on its own machine's row.\n", code: 400)
            }
            var added = 0
            if let refused = apply(fields, body: body) { lines.append("\(StatusReport.machineName): \(refused.text)") } else { added += 1 }
            for member in members {
                let (answer, problem) = await ask(member, "change", fields: fields)
                if answer == nil { lines.append("\(member.name): \(problem ?? "No answer.")") } else { added += 1 }
            }
            lines.insert("Added on \(added) of \(members.count + 1) machines.", at: 0)
            var answer = TargetFleet.shared.current()
            answer.results = lines
            return TokenmeterService.json(answer)
        case "check":
            switch check(body) {
            case .failure(let problem): return .text(problem.text + "\n", code: 400)
            case .success(let replay): lines.append("\(StatusReport.machineName): \(replay.sentence)")
            }
            for member in members {
                let (answer, problem) = await ask(member, "check", fields: fields)
                let replay = answer.flatMap { try? JSONDecoder().decode(TargetJudge.Replay.self, from: $0) }
                lines.append("\(member.name): " + (replay?.sentence ?? problem ?? "No answer."))
            }
            return TokenmeterService.json(Checked(sentence: lines.joined(separator: "\n"), results: lines))
        default:
            guard let figure = ServiceTarget.Figure(rawValue: fields["figure"] as? String ?? "") else {
                return .text("Say the server and the figure.\n", code: 400)
            }
            var normals: [(String, TargetsAnswer.Normal)] = [(StatusReport.machineName, normal(figure, server: ServiceTarget.allServers, model: fields["model"] as? String))]
            for member in members {
                let (answer, _) = await ask(member, "normal", fields: fields)
                if let found = answer.flatMap({ try? JSONDecoder().decode(TargetsAnswer.Normal.self, from: $0) }) { normals.append((member.name, found)) }
            }
            return TokenmeterService.json(TargetFleet.loosest(figure, normals))
        }
    }
}

/// The other machines' targets as last asked, for `GET /targets`: each member of the mesh is asked over the
/// sealed `POST /mesh/targets` at most every 20 seconds, only while someone reads the targets; the other machines
/// of the fleet (not in the mesh) give their servers from their status report and can't be set from here.
@MainActor
final class TargetFleet {
    static let shared = TargetFleet()
    static let askEvery: TimeInterval = 20
    /// A member's targets older than this are shown as last known and can't be changed until it answers again.
    static let staleAfter: TimeInterval = 120

    private struct Known {
        var answer: TargetsAnswer?
        var problem: String?
        var answered: Date?
    }
    private var known: [String: Known] = [:]
    private var asked = Date.distantPast
    private var asking = false

    /// The members whose targets can be changed from here now: they answered lately.
    var settable: [MeshMember] {
        let now = Date()
        return MeshStore.shared.others.filter { member in
            known[member.id]?.answered.map { now.timeIntervalSince($0) < Self.staleAfter } ?? false
        }.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    /// A member's answer after a change made through it.
    func took(_ answer: TargetsAnswer, from member: MeshMember) {
        known[member.id] = Known(answer: answer, problem: nil, answered: Date())
    }

    /// This machine's targets and the fleet's as last known; asks the members again when it's time.
    func current() -> TargetsAnswer {
        let mesh = MeshStore.shared
        if !mesh.others.isEmpty, !asking, Date().timeIntervalSince(asked) >= Self.askEvery {
            asking = true
            asked = Date()
            Task { @MainActor in
                await self.refresh()
                self.asking = false
            }
        }
        let now = Date()
        var others: [TargetsAnswer.Elsewhere] = []
        for member in mesh.others {
            let entry = known[member.id] ?? Known()
            let fresh = entry.answered.map { now.timeIntervalSince($0) < Self.staleAfter } ?? false
            let note: String? = fresh ? nil
                : entry.problem ?? (entry.answer == nil ? "Not heard from yet: its targets show once it answers." : "Out of reach lately: these are its targets as last known.")
            others.append(.init(id: member.id, name: member.name, answer: entry.answer, note: note, canSet: fresh))
        }
        // Machines added under Other Machines that aren't in the mesh: their servers, set on them.
        for peer in FleetStore.shared.peers where peer.isOnline {
            guard let report = peer.report, mesh.member(at: peer.address) == nil else { continue }
            if others.contains(where: { $0.name.lowercased() == report.host.lowercased() }) { continue }
            var models: [String: Set<String>] = [:]
            for server in report.servers {
                let key = "\(OMLX.isLoopback(server.host) ? "localhost" : server.host.lowercased()):\(server.port)"
                models[key, default: []].formUnion(server.model.isEmpty ? [] : [server.model])
            }
            others.append(.init(id: "fleet:" + peer.address, name: report.host, answer: nil,
                                note: "Not in this machine's mesh: set its targets on it, or add it to the mesh to set them from here.",
                                canSet: false, servers: models.keys.sorted().map { .init(server: $0, models: models[$0, default: []].sorted()) }))
        }
        return TargetsAnswer.merged(TargetsAnswer(), others)
    }

    /// Asks every member for its targets, all at once.
    func refresh() async {
        let members = MeshStore.shared.others
        await withTaskGroup(of: (String, TargetsAnswer?, String?).self) { group in
            for member in members {
                group.addTask { @MainActor in
                    let (data, problem) = await TargetRoutes.ask(member, "get", timeout: 6)
                    let answer = data.flatMap { try? JSONDecoder().decode(TargetsAnswer.self, from: $0) }
                    return (member.id, answer, answer == nil ? (problem ?? "Its answer couldn't be read.") : nil)
                }
            }
            for await (id, answer, problem) in group {
                var entry = known[id] ?? Known()
                if let answer {
                    entry = Known(answer: answer, problem: nil, answered: Date())
                } else {
                    entry.problem = problem
                }
                known[id] = entry
            }
        }
        let ids = Set(members.map(\.id))
        for key in known.keys where !ids.contains(key) { known[key] = nil }
    }

    /// Start From Normal over several machines: the loosest of their normals, so no machine starts out missing.
    nonisolated static func loosest(_ figure: ServiceTarget.Figure, _ normals: [(String, TargetsAnswer.Normal)]) -> TargetsAnswer.Normal {
        let found = normals.compactMap { name, normal in normal.value.map { (name, $0) } }
        guard let pick = figure == .writeSpeed ? found.min(by: { $0.1 < $1.1 }) : found.max(by: { $0.1 < $1.1 }) else {
            return .init(value: nil, why: "No machine had \(TargetJudge.fewest) requests with their own \(figure.title.lowercased()) in the last 7 days, so there is no normal to start from.")
        }
        let base = figure == .writeSpeed ? "The slowest 5% of the last 7 days' requests, less 25%" : "The slowest 5% of the last 7 days' requests, plus 25%"
        return .init(value: pick.1, why: found.count < 2 ? base + ", on \(pick.0)." : base + ", on \(pick.0): the loosest of \(found.count) machines, so none starts out missing.")
    }
}
#endif
