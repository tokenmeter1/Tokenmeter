#if os(Linux) || TOKENMETER_SERVICE
import Foundation

/// The cost ledger as routes (App/SpendLedger.swift):
///
/// - `GET /spend?hours=24&by=key|model`: the last hours' Spent (reported by LiteLLM) and Would Cost (the cloud
///   twin's price) by key or by model, and hour by hour. Viewers may read it.
/// - `POST /spend` `{"action": "name", "key", "name"}`: names a key ("key 3f9a2c1b" is "CI bot"); an empty name
///   forgets it. `{"action": "cap", "key", "dollars"}` sets a daily cap (0 removes it); `{"action": "rules",
///   "factor"?, "floor"?, "newKey"?, "alert"?}` changes the spike and new-key rules. This machine only.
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
            let ledger = SpendLedger.shared
            let key = fields["key"] as? String ?? ""
            switch (fields["action"] as? String ?? "").lowercased() {
            case "name":
                guard !key.isEmpty else { return .text("Say which key to name.\n", code: 400) }
                ledger.name(key, fields["name"] as? String ?? "")
            case "cap":
                guard let dollars = JSONValue.double(fields["dollars"]) else { return .text("Say the key and its dollars a day (0 removes the cap).\n", code: 400) }
                if let problem = ledger.change(cap: (key, dollars)) { return .text(problem + "\n", code: 400) }
            case "rules":
                if let problem = ledger.change(factor: JSONValue.double(fields["factor"]), floor: JSONValue.double(fields["floor"]),
                                               newKey: JSONValue.double(fields["newKey"]), alert: fields["alert"] as? Bool) {
                    return .text(problem + "\n", code: 400)
                }
            default:
                return .text("The action is name, cap or rules.\n", code: 400)
            }
            return TokenmeterService.json(SpendAnswer(span: 24, by: "key"))
        }
    }
}
#endif
