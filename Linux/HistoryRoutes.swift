#if os(Linux)
import Foundation

/// The Performance page's history: change markers, the phase-by-phase chart over days, and two spans compared.
extension TokenmeterService {
    @MainActor static func registerHistoryRoutes() {
        let endpoint = StatusEndpoint.shared
        // Notes of changes made ("raised context to 32k"), drawn on the chart and offered as comparison points.
        endpoint.route("GET", "/markers") { request in
            historyEncoded(MarkersAnswer(markers: MarkerStore.shared.markers(MachineScope(request.value("machine")))))
        }
        endpoint.route("POST", "/markers") { request in
            if let refusal = refusal(request) { return refusal }
            let fields = request.fields
            var time = Date()
            if let seconds = JSONValue.double(fields["time"]), seconds.isFinite, seconds > 0 {
                time = min(Date(timeIntervalSince1970: seconds), Date())
            }
            guard let note = fields["note"] as? String,
                  MarkerStore.shared.add(note, server: fields["server"] as? String, at: time) != nil else {
                return .text("Send JSON with note: what you changed; optionally server (\"host:port\") and time (seconds since 1970).\n", code: 400)
            }
            return historyEncoded(MarkersAnswer(markers: MarkerStore.shared.markers))
        }
        endpoint.route("DELETE", "/markers") { request in
            if let refusal = refusal(request) { return refusal }
            guard let id = request.value("id"), MarkerStore.shared.markers.contains(where: { $0.id == id }) else {
                return .text("No marker of this machine has that id.\n", code: 404)
            }
            MarkerStore.shared.remove(id)
            return historyEncoded(MarkersAnswer(markers: MarkerStore.shared.markers))
        }
        endpoint.route("GET", "/performance/history") { request in
            let days = request.value("days").flatMap(Double.init) ?? 7
            return historyEncoded(PhaseHistorySource.chart(MachineScope(request.value("machine")), server: nonEmpty(request.value("server")),
                                                    model: nonEmpty(request.value("model")), days: days.isFinite ? days : 7))
        }
        // The session X-ray: sessions found lately, and one told as a story.
        endpoint.route("GET", "/xray") { request in
            let days = request.value("days").flatMap(Double.init) ?? 1
            return historyEncoded(XRaySource.list(MachineScope(request.value("machine")), days: days.isFinite ? days : 1))
        }
        endpoint.route("GET", "/xray/session") { request in
            guard let id = request.value("id"), let story = XRaySource.story(MachineScope(request.value("machine")), id: id) else {
                return .text("No session has that id. Pick one from GET /xray.\n", code: 404)
            }
            return historyEncoded(story)
        }
        endpoint.route("GET", "/performance/compare") { request in
            func date(_ key: String) -> Date? {
                request.value(key).flatMap(Double.init).flatMap { $0.isFinite ? Date(timeIntervalSince1970: $0) : nil }
            }
            var custom: ((Date, Date), (Date, Date))?
            if let aFrom = date("aFrom"), let aTo = date("aTo"), let bFrom = date("bFrom"), let bTo = date("bTo"), aFrom < aTo, bFrom < bTo {
                custom = ((aFrom, aTo), (bFrom, bTo))
            }
            return historyEncoded(PhaseHistorySource.compare(MachineScope(request.value("machine")), server: nonEmpty(request.value("server")),
                                                      model: nonEmpty(request.value("model")), preset: request.value("preset") ?? "week",
                                                      custom: custom))
        }
    }

    private struct MarkersAnswer: Encodable {
        let markers: [ChangeMarker]
    }

    private static func nonEmpty(_ text: String?) -> String? {
        text.flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func historyEncoded<T: Encodable>(_ value: T) -> LocalResponse {
        LocalResponse(body: (try? StatusReport.encode(value)) ?? Data("{}".utf8))
    }
}
#endif
