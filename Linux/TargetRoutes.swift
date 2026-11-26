#if os(Linux) || TOKENMETER_SERVICE
import Foundation

/// Targets as routes (App/Targets.swift, App/TargetStore.swift):
///
/// - `GET /targets`: every target set here with how it stands. Viewers may read it.
/// - `POST /targets` `{"action": "add", "server", "model"?, "figure", "threshold"?, "percent", "days"?, "alert"?}`,
///   `{"action": "update", "id", "threshold"?, "percent"?, "days"?, "alert"?}` or `{"action": "remove", "id"}`.
///   This machine only.
/// - `GET /targets/normal?server=&model=&figure=`: Start From Normal, the value the requests of the last 7 days
///   suggest (their 95th percentile plus 25%).
enum TargetRoutes {
    /// One target as the routes answer it: what it is, its sentence, and how it stands.
    struct Row: Encodable {
        let target: ServiceTarget
        let sentence: String
        let scope: String
        let status: TargetStatus?
        let text: String

        @MainActor init(_ target: ServiceTarget) {
            self.target = target
            sentence = target.sentence
            scope = target.scope
            status = TargetStore.shared.statuses[target.id]
            text = status?.text(target) ?? "Not judged yet."
        }

        enum Keys: String, CodingKey { case sentence, scope, status, text }

        func encode(to encoder: Encoder) throws {
            try target.encode(to: encoder)
            var container = encoder.container(keyedBy: Keys.self)
            try container.encode(sentence, forKey: .sentence)
            try container.encode(scope, forKey: .scope)
            try container.encodeIfPresent(status, forKey: .status)
            try container.encode(text, forKey: .text)
        }
    }

    struct Answer: Encodable {
        let machine: String
        let targets: [Row]
        /// The servers here a target can be about, as the request log names them, with the models seen on each.
        let servers: [Server]

        struct Server: Encodable { let server: String; let models: [String] }

        @MainActor init() {
            machine = StatusReport.machineName
            targets = TargetStore.shared.targets.map(Row.init)
            var models: [String: Set<String>] = [:]
            let since = Date().timeIntervalSince1970 - 7 * 86_400
            for row in RequestLogStore.shared.rows where row.time >= since { models[row.server, default: []].insert(row.model) }
            for server in EngineMonitor.shared.servers where server.machine == nil {
                models[UsageStore.serverKey(host: server.host, port: server.port), default: []].formUnion(server.model.isEmpty ? [] : [server.model])
            }
            servers = models.keys.sorted().map { Server(server: $0, models: models[$0, default: []].sorted()) }
        }
    }

    @MainActor static func start() {
        let endpoint = StatusEndpoint.shared
        endpoint.route("GET", "/targets") { _ in TokenmeterService.json(Answer()) }
        endpoint.route("POST", "/targets") { request in
            if let refusal = TokenmeterService.refusal(request) { return refusal }
            let fields = request.fields
            let store = TargetStore.shared
            let id = fields["id"] as? String ?? ""
            switch (fields["action"] as? String ?? "").lowercased() {
            case "add":
                guard let input = try? JSONDecoder().decode(ServiceTarget.Input.self, from: request.body) else {
                    return .text("A target needs its server, figure and percent.\n", code: 400)
                }
                if case .failure(let problem) = store.add(input) { return .text(problem.text + "\n", code: 400) }
            case "update":
                if let problem = store.update(id, threshold: JSONValue.double(fields["threshold"]), percent: JSONValue.double(fields["percent"]),
                                              days: JSONValue.double(fields["days"]), alert: fields["alert"] as? Bool) {
                    return .text(problem + "\n", code: 400)
                }
            case "remove":
                if let problem = store.remove(id) { return .text(problem + "\n", code: 404) }
            default:
                return .text("The action is add, update or remove.\n", code: 400)
            }
            return TokenmeterService.json(Answer())
        }
        endpoint.route("GET", "/targets/normal") { request in
            guard let figure = ServiceTarget.Figure(rawValue: request.value("figure") ?? ""), let server = request.value("server") else {
                return .text("Say the server and the figure.\n", code: 400)
            }
            let model = request.value("model").flatMap { $0.isEmpty ? nil : $0 }
            let value = TargetJudge.suggestion(figure, server: server, model: model, rows: RequestLogStore.shared.rows, now: Date())
            return TokenmeterService.json(Normal(value: value, why: value == nil
                ? "Fewer than \(TargetJudge.fewest) requests with their own \(figure.title.lowercased()) in the last 7 days, so there is no normal to start from."
                : figure == .writeSpeed ? "The slowest 5% of the last 7 days' requests, less 25%." : "The slowest 5% of the last 7 days' requests, plus 25%."))
        }
    }

    struct Normal: Encodable { let value: Double?; let why: String }
}
#endif
