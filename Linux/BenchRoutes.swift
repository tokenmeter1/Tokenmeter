#if os(Linux) || TOKENMETER_SERVICE
import Foundation

/// Standard runs (App/Bench*.swift): the recipes, the runs kept here, a run started or stopped, a run's result file,
/// a note, two runs compared, and a result file checked.
///
///     GET    /bench                 recipes, servers, runs (no samples), the run going now, this installation's key
///     GET    /bench/run?id=         one run with every sample, whether its signature holds, why it isn't stamped
///     POST   /bench/run             {"server", "recipe": "core-v2", "anyway": false, "note", "from"}   (this machine only;
///                                   "from": a mesh member's id starts it there, against that member's servers)
///     GET    /mesh/bench            a member reads this machine's runs; POST starts ({"action": "run", …}) or stops one
///     POST   /bench/cancel          stops the run going now; what ran is kept as Unofficial
///     DELETE /bench/run?id=         deletes a run kept here
///     POST   /bench/note            {"id", "note"}
///     GET    /bench/file?id=        the run as a signed .tmbench file
///     GET    /bench/compare?a=&b=   run A beside run B
///     POST   /bench/check           a .tmbench file: whether its signature holds, and the run in it
extension TokenmeterService {
    @MainActor static func registerBenchRoutes() {
        let endpoint = StatusEndpoint.shared
        // With the other members' runs, read again in the background while someone looks.
        endpoint.route("GET", "/bench") { _ in
            var state = BenchSource.state()
            let mesh = BenchMesh.shared
            state.elsewhere = mesh.current(age: mesh.busy ? 3 : 20)
            return benchEncoded(state)
        }
        // Another member of the mesh: this machine's runs, and starting or stopping one here. No question is asked
        // here: being in the mesh is the permission.
        endpoint.route("GET", BenchMesh.path) { request in
            guard MeshStore.shared.member(signing: request) != nil else { return .text("Members of this mesh only.\n", code: 403) }
            return benchEncoded(BenchSource.state())
        }
        endpoint.route("POST", BenchMesh.path) { request in
            guard let member = MeshStore.shared.member(signing: request) else { return .text("Members of this mesh only.\n", code: 403) }
            let fields = request.fields
            if fields["action"] as? String == "cancel" {
                BenchLab.shared.cancel()
                return benchEncoded(BenchSource.state())
            }
            guard let server = fields["server"] as? String, !server.isEmpty else { return .text("Send JSON with action, server and recipe.\n", code: 400) }
            if let problem = BenchLab.shared.start(server: server, recipe: fields["recipe"] as? String ?? BenchRecipe.core.id,
                                                   anyway: fields["anyway"] as? Bool ?? false, note: fields["note"] as? String ?? "",
                                                   ranFrom: member.name) {
                return .text(problem + "\n", code: 409)
            }
            return benchEncoded(BenchSource.state())
        }
        endpoint.route("GET", "/bench/run") { request in
            guard let id = request.value("id"), let detail = BenchSource.detail(id) else {
                return .text("No standard run here has that id. GET /bench lists them.\n", code: 404)
            }
            return benchEncoded(detail)
        }
        endpoint.route("POST", "/bench/run") { request in
            if let refusal = refusal(request) { return refusal }
            let fields = request.fields
            // Started on another member of the mesh, against its servers (`elsewhere` in GET /bench).
            if let from = fields["from"] as? String, !from.isEmpty, from != MeshStore.shared.state.machineID {
                guard MeshStore.shared.others.contains(where: { $0.id == from }) else { return .text("That machine isn't in the mesh.\n", code: 404) }
                guard fields["server"] as? String != nil else { return .text("Send JSON with server (an id from that machine's servers).\n", code: 400) }
                BenchMesh.shared.send(on: from, start: fields)
                return benchEncoded(BenchSource.state())
            }
            guard let server = fields["server"] as? String, !server.isEmpty else {
                return .text("Send JSON with server (an id from GET /bench), and optionally recipe (\"core-v2\", the default), anyway (true starts now and keeps the result as Unofficial) and note.\n", code: 400)
            }
            if let problem = BenchLab.shared.start(server: server, recipe: fields["recipe"] as? String ?? BenchRecipe.core.id,
                                                   anyway: fields["anyway"] as? Bool ?? false, note: fields["note"] as? String ?? "") {
                return .text(problem + "\n", code: 409)
            }
            return benchEncoded(BenchSource.state())
        }
        endpoint.route("POST", "/bench/cancel") { request in
            if let refusal = refusal(request) { return refusal }
            if let from = request.fields["from"] as? String, !from.isEmpty, from != MeshStore.shared.state.machineID {
                BenchMesh.shared.send(on: from, start: nil)
                return benchEncoded(BenchSource.state())
            }
            BenchLab.shared.cancel()
            return benchEncoded(BenchSource.state())
        }
        endpoint.route("DELETE", "/bench/run") { request in
            if let refusal = refusal(request) { return refusal }
            guard let id = request.value("id"), BenchLab.shared.runs.contains(where: { $0.id == id }) else {
                return .text("No standard run here has that id.\n", code: 404)
            }
            BenchLab.shared.remove(id)
            return benchEncoded(BenchSource.state())
        }
        endpoint.route("POST", "/bench/note") { request in
            if let refusal = refusal(request) { return refusal }
            let fields = request.fields
            guard let id = fields["id"] as? String, BenchLab.shared.runs.contains(where: { $0.id == id }) else {
                return .text("Send JSON with id (a run from GET /bench) and note.\n", code: 400)
            }
            BenchLab.shared.setNote(id, fields["note"] as? String ?? "")
            return benchEncoded(BenchSource.state())
        }
        endpoint.route("GET", "/bench/file") { request in
            guard let id = request.value("id"), let run = BenchLab.shared.runs.first(where: { $0.id == id }) else {
                return .text("No standard run here has that id.\n", code: 404)
            }
            let day = ISO8601DateFormatter.string(from: run.started, timeZone: TimeZone(identifier: "UTC")!, formatOptions: [.withFullDate])
            let name = "tokenmeter-\(run.recipe)-\(day).\(BenchFile.fileExtension)"
            return LocalResponse(code: 200, type: "application/json", body: BenchFile.file(run),
                                 headers: ["Content-Disposition": "attachment; filename=\"\(name)\""])
        }
        endpoint.route("GET", "/bench/compare") { request in
            guard let a = request.value("a"), let b = request.value("b"), let comparison = BenchSource.compare(a, b) else {
                return .text("Name two runs from GET /bench: ?a=<id>&b=<id>.\n", code: 404)
            }
            return benchEncoded(comparison)
        }
        // A result file checked: its signature and the run in it. Nothing is kept.
        endpoint.route("POST", "/bench/check") { request in
            guard let file = BenchFile.read(request.body) else {
                return .text("Send a .tmbench file as the body.\n", code: 400)
            }
            struct Checked: Encodable {
                var signature: String
                var official: Bool
                var unofficialBecause: [String]
                var knownRecipe: Bool
                var file: BenchFile
            }
            let known = BenchRecipe.all.contains { $0.id == file.run.recipe && $0.hash == file.run.recipeHash }
            return benchEncoded(Checked(signature: BenchFile.check(file.run), official: file.run.official,
                                        unofficialBecause: file.run.unofficialBecause, knownRecipe: known, file: file))
        }
    }

    private static func benchEncoded<T: Encodable>(_ value: T) -> LocalResponse {
        LocalResponse(body: (try? StatusReport.encode(value)) ?? Data("{}".utf8))
    }
}
#endif
