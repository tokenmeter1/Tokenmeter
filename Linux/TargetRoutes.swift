#if os(Linux) || TOKENMETER_SERVICE
import Foundation

/// Targets as routes (App/Targets.swift, App/TargetStore.swift):
///
/// - `GET /targets`: every target set here with how it stands. Viewers may read it.
/// - `POST /targets` `{"action": "add", "server", "model"?, "figure", "threshold"?, "percent", "days"?, "alert"?}`,
///   `{"action": "update", "id", "threshold"?, "percent"?, "days"?, "alert"?}` or `{"action": "remove", "id"}`.
///   This machine only.
/// - `POST /targets/check`: Check Against Last Week, the target as it would be added replayed day by day.
/// - `GET /targets/normal?server=&model=&figure=`: Start From Normal, the value the requests of the last 7 days
///   suggest (their 95th percentile plus 25%).
enum TargetRoutes {
    @MainActor static func start() {
        let endpoint = StatusEndpoint.shared
        endpoint.route("GET", "/targets") { _ in TokenmeterService.json(TargetsAnswer()) }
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
            return TokenmeterService.json(TargetsAnswer())
        }
        // Check Against Last Week: the target as it would be added, replayed over the last 7 days. Changes nothing.
        endpoint.route("POST", "/targets/check") { request in
            guard let input = try? JSONDecoder().decode(ServiceTarget.Input.self, from: request.body) else {
                return .text("Send the target as it would be added.\n", code: 400)
            }
            switch TargetStore.shared.check(input) {
            case .failure(let problem): return .text(problem.text + "\n", code: 400)
            case .success(let replay): return TokenmeterService.json(replay)
            }
        }
        endpoint.route("GET", "/targets/normal") { request in
            guard let figure = ServiceTarget.Figure(rawValue: request.value("figure") ?? ""), let server = request.value("server") else {
                return .text("Say the server and the figure.\n", code: 400)
            }
            let model = request.value("model").flatMap { $0.isEmpty ? nil : $0 }
            return TokenmeterService.json(TargetsAnswer.Normal(figure, server: server, model: model))
        }
    }
}
#endif
