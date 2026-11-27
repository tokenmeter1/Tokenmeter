import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Standard runs across the mesh: the runs each other member keeps (`GET /mesh/bench`), and a run started on another
/// member from here (`POST /mesh/bench`). A member may start a run on any other member without asking there:
/// being in the mesh is the permission. The run goes against that member's servers, from that member, so its times
/// don't include a trip from here; it is kept there, saying it was started from here.
@MainActor
final class BenchMesh {
    static let shared = BenchMesh()

    /// Another member as last read: its name and its standard runs, or why it couldn't be read.
    struct Remote: Codable, Equatable {
        var id: String
        var name: String
        var state: BenchState?
        var problem: String?
    }

    private(set) var remotes: [Remote] = []
    private var asked = Date.distantPast
    private var reading = false

    /// The members as last read; read again in the background when the last read is older than `age` seconds, so
    /// the members are asked only while someone looks at the standard runs.
    func current(age: TimeInterval = 20) -> [Remote] {
        let members = MeshStore.shared.others
        remotes = remotes.filter { remote in members.contains { $0.id == remote.id } }
        if !reading, Date().timeIntervalSince(asked) > age, !members.isEmpty {
            reading = true
            asked = Date()
            Task { await refresh() }
        }
        return remotes
    }

    func refresh() async {
        defer { reading = false }
        var found: [Remote] = []
        for member in MeshStore.shared.others {
            var remote = Remote(id: member.id, name: member.name, state: nil, problem: nil)
            if let answer = await ask(member, method: "GET", body: nil, timeout: 6) {
                if answer.code == 200, let state = try? StatusReport.decoder.decode(BenchState.self, from: answer.body) {
                    remote.state = state
                } else {
                    remote.problem = answer.code == 404 ? "Its Tokenmeter is older than standard runs." : Self.text(answer.body, code: answer.code)
                }
            } else {
                remote.problem = "Not reached."
            }
            found.append(remote)
        }
        remotes = found
    }

    /// Starts a run on member `id` against one of its servers. Answers why it didn't start, or nil.
    func start(on id: String, server: String, recipe: String, anyway: Bool, note: String) async -> String? {
        await act(on: id, ["action": "run", "server": server, "recipe": recipe, "anyway": anyway, "note": note])
    }

    func cancel(on id: String) async -> String? { await act(on: id, ["action": "cancel"]) }

    /// Starts or stops a run on a member without waiting (the routes answer at once): what went wrong shows as that
    /// member's problem on the next read.
    func send(on id: String, start fields: [String: Any]?) {
        let server = fields?["server"] as? String ?? "", recipe = fields?["recipe"] as? String ?? BenchRecipe.core.id
        let anyway = fields?["anyway"] as? Bool ?? false, note = fields?["note"] as? String ?? "", starting = fields != nil
        Task {
            let said = starting ? await start(on: id, server: server, recipe: recipe, anyway: anyway, note: note) : await cancel(on: id)
            if let said, let index = remotes.firstIndex(where: { $0.id == id }) { remotes[index].problem = said }
        }
    }

    /// Whether a member is running a standard run now, as last read: the page then asks more often.
    var busy: Bool { remotes.contains { $0.state?.progress != nil } }

    private func act(on id: String, _ fields: [String: Any]) async -> String? {
        guard let member = MeshStore.shared.others.first(where: { $0.id == id }) else { return "That machine isn't in the mesh." }
        guard let answer = await ask(member, method: "POST", body: try? JSONSerialization.data(withJSONObject: fields), timeout: 10) else {
            return "\(member.name) didn't answer."
        }
        guard answer.code == 200 else { return answer.code == 404 ? "\(member.name)'s Tokenmeter is older than standard runs." : Self.text(answer.body, code: answer.code) }
        if let state = try? StatusReport.decoder.decode(BenchState.self, from: answer.body), let index = remotes.firstIndex(where: { $0.id == id }) {
            remotes[index].state = state
            remotes[index].problem = nil
        }
        asked = Date.distantPast
        return nil
    }

    /// One signed request to a member, straight to it (a POST is never relayed).
    private func ask(_ member: MeshMember, method: String, body: Data?, timeout: TimeInterval) async -> (code: Int, body: Data)? {
        guard let key = MeshStore.shared.state.keys[member.id], let place = FleetStore.url(for: key),
              var parts = URLComponents(url: place, resolvingAgainstBaseURL: false) else { return nil }
        parts.path = Self.path
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let asked = request
        guard let (data, response) = try? await MeshFetch.data(for: asked, peer: key, relay: method == "GET") else { return nil }
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    private static func text(_ body: Data, code: Int) -> String {
        let text = String(decoding: body.prefix(300), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "It said no (\(code))." : text
    }

    nonisolated static let path = "/mesh/bench"

    // MARK: The Mac app

    /// The other members and their runs, for the Mac page: asked of the service when the app is its window.
    nonisolated static func others() async -> [Remote] {
        if ServiceLink.isClient {
            let answer = await Task.detached { ServiceLink.request("GET", "/bench", timeout: 10) }.value
            guard let answer, answer.code == 200, let state = try? StatusReport.decoder.decode(BenchState.self, from: answer.body) else { return [] }
            return state.elsewhere ?? []
        }
        return await MainActor.run { shared.current(age: shared.busy ? 3 : 20) }
    }

    /// Starts (with `fields`) or stops a run on member `id`, from the Mac page. Answers why not, when it is known at once.
    nonisolated static func ask(on id: String, start fields: [String: Any]?) async -> String? {
        if ServiceLink.isClient {
            var json = fields ?? [:]
            json["from"] = id
            let path = fields == nil ? "/bench/cancel" : "/bench/run"
            let sent = json.mapValues { SendableValue($0) }
            return await Task.detached { ServiceLink.change("POST", path, json: sent.mapValues(\.value)) }.value
        }
        await MainActor.run { shared.send(on: id, start: fields) }
        return nil
    }
}

/// A JSON value handed across to a detached task.
private struct SendableValue: @unchecked Sendable {
    let value: Any
    init(_ value: Any) { self.value = value }
}
