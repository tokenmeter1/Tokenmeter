#if os(Linux) || TOKENMETER_SERVICE
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The Models page, for the KDE window and the Mac app (see App/ModelsPage.swift, App/ModelFiles.swift):
/// - `GET /models[?range=<range>]`: a row for each model that answered a request in the range, on any machine that
///   shares its history; then each machine of the mesh with its model files and what it has seen models hold in
///   memory. Another member's part is the one it last gave (asked again at most every 30 s while the page reads it).
/// - `GET /models/fit?model=<name>[&context=<tokens>]`: whether the model would fit on each machine.
/// - `GET /mesh/models`: what a member asks of this one: its own files, footprints and memory. Members only.
///
/// Nothing here loads a model, starts a server or sends a prompt: it reads folders, the saved requests and what
/// the servers already reported.
@MainActor
enum ModelRoutes {
    private static var remote: [String: ModelMachine] = [:]
    private static var asked: [String: Date] = [:]

    /// This machine: its memory, its model files with when each last ran, and its footprints.
    static func here(now: Date = Date()) -> ModelMachine {
        let info = MachineMonitor.shared.current?.info
        let scan = ModelFiles.current(now: now)
        let ran = RequestLogStore.shared.lastByModel(now: now)
        return ModelMachine(id: "here", name: StatusReport.machineName, memoryGB: info?.memoryTotalGB ?? 0,
                            gpuMemoryGB: info?.gpuMemoryTotalGB, gpuName: info?.gpuName,
                            files: ModelFiles.marked(scan.files, lastRan: ran), footprints: ModelFootprintStore.shared.current,
                            ran: ran, scanned: scan.at?.timeIntervalSince1970)
    }

    /// This machine, then the other members of the mesh as each last answered.
    static func machines(now: Date = Date()) -> [ModelMachine] {
        let mesh = MeshStore.shared.state
        var found = [here(now: now)]
        for member in mesh.members where !member.removed && member.id != mesh.machineID {
            let id = member.id
            if (asked[id].map { now.timeIntervalSince($0) > 30 } ?? true) {
                asked[id] = now
                Task { @MainActor in
                    if let got = await fetch(id) { remote[id] = got }
                }
            }
            var machine = remote[id] ?? ModelMachine(id: id, name: member.name, memoryGB: 0, files: [], footprints: [])
            machine.id = id
            machine.name = member.name
            found.append(machine)
        }
        return found
    }

    private static func fetch(_ id: String) async -> ModelMachine? {
        guard let key = MeshStore.shared.state.keys[id], let place = FleetStore.url(for: key),
              var parts = URLComponents(url: place, resolvingAgainstBaseURL: false) else { return nil }
        parts.path = "/mesh/models"
        parts.query = nil
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        let asked = request
        guard let (data, response) = try? await MeshFetch.data(for: asked, peer: key), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(ModelMachine.self, from: data)
    }

    static func report(range: UsageRange, now: Date = Date()) -> ModelsReport {
        let machines = machines(now: now)
        let scope = MachineScope(nil)
        let analysis = PerformanceTally.analysis(range: range, scope: scope, server: nil, activity: FleetStore.shared.activity(scope), now: now)
        let rows = ModelsPage.rows(analysis, machines: machines)
        return ModelsReport(range: range.rawValue, rows: rows, machines: machines, idleDays: Int(ModelFiles.idleDays),
                            choices: ModelsPage.choices(rows: rows, machines: machines),
                            idleBytes: ModelsPage.idleBytes(machines, now: now.timeIntervalSince1970), reading: HistoryMove.pending)
    }

    static func fit(model: String, context: Int?) -> ModelFitReport {
        let machines = machines()
        return ModelFitReport(model: model, context: context, seenContexts: ModelsPage.contexts(model, machines: machines),
                              fits: machines.map { ModelFitting.fit(model: model, context: context, on: $0, everywhere: machines) })
    }

    static func start() {
        let endpoint = StatusEndpoint.shared
        endpoint.route("GET", "/models") { request in
            TokenmeterService.json(report(range: request.value("range").flatMap(UsageRange.init(rawValue:)) ?? .last30Days))
        }
        endpoint.route("GET", "/models/fit") { request in
            guard let model = request.value("model"), !model.isEmpty, model.count < 400 else { return .text("Name a model: /models/fit?model=<name>.\n", code: 400) }
            let context = request.value("context").flatMap(Int.init).flatMap { $0 > 0 && $0 <= 10_000_000 ? $0 : nil }
            return TokenmeterService.json(fit(model: model, context: context))
        }
        endpoint.route("GET", "/mesh/models") { request in
            guard MeshStore.shared.member(signing: request) != nil else { return .text("Members of this mesh only.\n", code: 403) }
            return TokenmeterService.json(here())
        }
    }
}
#endif
