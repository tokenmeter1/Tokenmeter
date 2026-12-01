#if os(Linux) || TOKENMETER_SERVICE
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The Setup page and Welcome's tour, for the KDE window and the Mac app (see App/SetupMap.swift):
/// - `GET /setup/map[?machine=<id>]`: how the agents of this machine, or of a mesh member, reach their models and
///   tools, with the tour. Another member's answer is the one it last gave (asked again at most every 10 s, while
///   the page reads it), with its buttons taken off.
/// - `POST /setup/fix {"fix": "engine|localhost|8080"}`: does one of the page's buttons, and answers the page again.
/// - `GET /mesh/setup/map`: what a member asks of this one. Members only.
@MainActor
enum SetupRoutes {
    private static var remote: [String: SetupAnswer] = [:]
    private static var asked: [String: Date] = [:]
    /// Members that didn't answer the last time they were asked, so the page says so instead of "Asking…".
    private static var silent: Set<String> = []

    static func here() -> SetupAnswer {
        var answer = SetupMap.current(machine: StatusReport.machineName, servicePort: TokenmeterService.statusPort)
        answer.machines = choices()
        return answer
    }

    /// This machine, then the other members of the mesh.
    static func choices() -> [SetupAnswer.Choice] {
        let mesh = MeshStore.shared.state
        return [.init(id: "here", name: StatusReport.machineName)]
            + mesh.members.filter { !$0.removed && $0.id != mesh.machineID }.map { .init(id: $0.id, name: $0.name) }
    }

    static func answer(machine: String?) -> SetupAnswer {
        let mesh = MeshStore.shared
        guard let machine, !machine.isEmpty, machine != "here", machine != mesh.state.machineID, let member = mesh.member(machine) else { return here() }
        if (asked[machine].map { Date().timeIntervalSince($0) > 10 } ?? true) {
            asked[machine] = Date()
            Task { @MainActor in
                if let got = await fetch(machine) {
                    remote[machine] = got
                    silent.remove(machine)
                } else {
                    silent.insert(machine)
                }
            }
        }
        let quiet = silent.contains(machine)
        var answer = remote[machine] ?? SetupAnswer(machine: member.name, sheet: SetupSheet(), seen: 0, lines: 0, improve: 0,
                                                    gizmo: quiet ? "\(member.name) isn't answering. I'll keep asking." : "Asking \(member.name)…",
                                                    mood: quiet ? "concerned" : "content", cards: [],
                                                    empty: quiet ? "\(member.name) didn't answer. Is Tokenmeter running there, and up to date?"
                                                        : "Asking \(member.name) how its agents are set up…",
                                                    at: Date().timeIntervalSince1970)
        answer.machineID = machine
        answer.machine = member.name
        answer.machines = choices()
        answer.remote = true
        answer.tour = nil
        // Its buttons would change this machine: take them off, and say where it is done.
        answer.cards = answer.cards.map { card in
            var card = card
            if !card.action.isEmpty && !card.action.hasPrefix("copy:") {
                card.button = ""
                card.action = ""
                if card.tone == "amber" { card.detail += " Change it in Tokenmeter on \(member.name)." }
            }
            return card
        }
        return answer
    }

    private static func fetch(_ id: String) async -> SetupAnswer? {
        guard let key = MeshStore.shared.state.keys[id], let place = FleetStore.url(for: key),
              var parts = URLComponents(url: place, resolvingAgainstBaseURL: false) else { return nil }
        parts.path = "/mesh/setup/map"
        parts.query = nil
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        let asked = request
        guard let (data, response) = try? await MeshFetch.data(for: asked, peer: key), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(SetupAnswer.self, from: data)
    }

    static func start() {
        let endpoint = StatusEndpoint.shared
        endpoint.route("GET", "/setup/map") { request in TokenmeterService.json(answer(machine: request.value("machine"))) }
        endpoint.route("POST", "/setup/fix") { request in
            if let refusal = TokenmeterService.refusal(request) { return refusal }
            guard let fix = request.fields["fix"] as? String, fix.count < 2000 else { return .text("Send JSON with fix.\n", code: 400) }
            if let problem = SetupMap.fix(fix) { return .text(problem + "\n", code: 409) }
            return TokenmeterService.json(here())
        }
        endpoint.route("GET", "/mesh/setup/map") { request in
            guard MeshStore.shared.member(signing: request) != nil else { return .text("Members of this mesh only.\n", code: 403) }
            var answer = SetupMap.current(machine: StatusReport.machineName, servicePort: TokenmeterService.statusPort)
            answer.tour = nil
            return TokenmeterService.json(answer)
        }
    }
}
#endif
