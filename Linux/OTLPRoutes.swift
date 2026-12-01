#if os(Linux) || TOKENMETER_SERVICE
import Foundation

/// The OpenTelemetry export's settings (App/OTLP.swift), from this machine only:
/// - `GET /otlp`: whether it is on, the collector's address, the names of the headers sent along (never their
///   values), how often it sends and what the last sending said.
/// - `POST /otlp {"enabled"?, "endpoint"?, "headers"?, "seconds"?}`: changes them, and sends once at the next check.
///   An empty `endpoint` switches the export off.
@MainActor
enum OTLPRoutes {
    static func start() {
        let endpoint = StatusEndpoint.shared
        endpoint.route("GET", "/otlp") { request in
            if let refusal = TokenmeterService.refusal(request) { return refusal }
            return TokenmeterService.json(OTLPAnswer.current)
        }
        endpoint.route("POST", "/otlp") { request in
            if let refusal = TokenmeterService.refusal(request) { return refusal }
            if let problem = OTLPExport.apply(request.fields) { return .text(problem + "\n", code: 400) }
            return TokenmeterService.json(OTLPAnswer.current)
        }
    }
}
#endif
