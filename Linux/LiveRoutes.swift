#if os(Linux) || TOKENMETER_SERVICE
import Foundation

/// The token waterfall's routes (App/LiveTap.swift). Nothing they answer is ever saved.
///
/// - `GET /live/streams?since=<seq>&wait=<s>`: the requests passing through the Engine Proxy now, with the pieces
///   newer than `since`, held up to `wait` seconds (25 at most) for news. This machine's own programs, paired
///   viewers and the other members of the mesh may ask; only this machine's own programs are given the text.
/// - `POST /live/watch` with `{"on": true|false, "text": true|false}`: Watch live and its text, from this machine
///   (or another member, to show this machine's streams beside its own). It turns itself off after 30 minutes, or once nobody has asked for the streams for a minute and a half.
extension TokenmeterService {
    static let liveStreamsPath = "/live/streams"

    @MainActor static func registerLiveRoutes() {
        let endpoint = StatusEndpoint.shared
        endpoint.route("POST", "/live/watch") { request in
            // Another member switches it on to show this machine's streams beside its own (ticks only).
            if let refusal = refusal(request), MeshStore.shared.member(signing: request) == nil { return refusal }
            guard let input = try? JSONDecoder().decode(LiveSwitch.self, from: request.body) else {
                return .text("Send JSON with on (true or false) and optionally text (true or false).\n", code: 400)
            }
            return json(LiveTap.shared.set(on: input.on, text: input.text))
        }
        // The same answer without waiting, for a route table that can't hold one (the feed, `admit`'s viewers).
        endpoint.route("GET", liveStreamsPath) { request in
            json(LiveTap.shared.snapshot(since: request.value("since").flatMap(Int.init), local: isLocal(request)))
        }
    }

    /// `GET /live/streams`, held for news. Other machines that aren't paired viewers are refused by the endpoint.
    static func liveStreams(_ request: LocalRequest) async -> LocalResponse {
        let member = await MainActor.run { MeshStore.shared.member(signing: request) != nil }
        guard member || ["local", "viewer"].contains(request.headers[LocalServer.peerHeader] ?? "") else {
            return .text("Other machines can read /status and /metrics only.\n", code: 403)
        }
        let snapshot = await LiveTap.shared.next(since: request.value("since").flatMap(Int.init),
                                                 wait: request.value("wait").flatMap(Double.init) ?? 0, local: isLocal(request))
        return json(snapshot)
    }

    /// Whether the text may go to this caller: a program on this machine, and not a web page (a browser names the
    /// page's origin), so the web dashboard, even opened on this machine, gets the ticks only.
    static func isLocal(_ request: LocalRequest) -> Bool {
        request.headers[LocalServer.peerHeader] == "local" && request.headers["origin"] == nil && request.headers["sec-fetch-mode"] == nil
    }

    struct LiveSwitch: Codable {
        var on: Bool
        var text: Bool?
    }
}
#endif
