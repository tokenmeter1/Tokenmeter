#if os(Linux) || TOKENMETER_SERVICE
import Foundation

/// The cost ledger as routes (App/SpendLedger.swift):
///
/// - `GET /spend?hours=24&by=key|model`: the last hours' Spent (reported by LiteLLM) and Would Cost (the cloud
///   twin's price) by key or by model, and hour by hour. Viewers may read it.
/// - `POST /spend` `{"action": "name", "key", "name"}`: names a key ("key 3f9a2c1b" is "CI bot"); an empty name
///   forgets it. This machine only.
enum SpendRoutes {
    @MainActor static func start() {
        let endpoint = StatusEndpoint.shared
        endpoint.route("GET", "/spend") { request in
            let hours = min(24 * 90, max(1, Int(request.value("hours") ?? "") ?? 24))
            return TokenmeterService.json(SpendAnswer(span: hours, by: request.value("by") ?? "key"))
        }
        endpoint.route("POST", "/spend") { request in
            if let refusal = TokenmeterService.refusal(request) { return refusal }
            let fields = request.fields
            guard (fields["action"] as? String)?.lowercased() == "name", let key = fields["key"] as? String, !key.isEmpty else {
                return .text("Say {\"action\": \"name\", \"key\": …, \"name\": …}.\n", code: 400)
            }
            SpendLedger.shared.name(key, fields["name"] as? String ?? "")
            return TokenmeterService.json(SpendAnswer(span: 24, by: "key"))
        }
    }
}
#endif
