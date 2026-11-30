#if os(Linux) || TOKENMETER_SERVICE
import Foundation

/// What the KDE app's Monitor and Usage pages ask beyond the status report, which stays the same on every
/// platform: the parts of a server card only some engines fill, each server's latest requests, named requests,
/// the order of the cards, the last day of chart history, the "That's Like Reading" comparison, and the other
/// machines watched from here. Everything that changes a setting is answered to this machine only.
extension TokenmeterService {
    @MainActor static func registerMonitorRoutes() {
        let endpoint = StatusEndpoint.shared

        endpoint.route("GET", "/monitor") { _ in json(MonitorAnswer()) }
        endpoint.route("POST", "/monitor") { request in
            if let refusal = refusal(request) { return refusal }
            guard let order = request.fields["order"] as? [Any] else {
                return .text("Send JSON with order: the cards' places, first to last.\n", code: 400)
            }
            let places = order.compactMap { $0 as? String }.filter { !$0.isEmpty && !$0.contains("\n") }
            Prefs.defaults.set(places.joined(separator: "\n"), forKey: cardOrderKey)
            Prefs.defaults.synchronize()
            return json(MonitorAnswer())
        }

        endpoint.route("GET", "/history") { request in
            json(HistoryAnswer(hours: request.value("span") == "hour" ? 1 : 24))
        }

        // The Token river: the throughput chart as stacked bands, written above, read below (new and cached),
        // by server, machine, model or agent; see `TokenRiver`.
        endpoint.route("GET", "/river") { request in
            let monitor = EngineMonitor.shared
            let span = request.value("span") ?? "minutes"
            let now = Date()
            let samples: [EngineMonitor.Sample]
            switch span {
            case "hour": samples = monitor.minutes.filter { now.timeIntervalSince($0.time) <= 3600 }
            case "day": samples = monitor.minutes
            default: samples = monitor.history
            }
            let grouping = TokenRiver.Grouping(rawValue: request.value("by") ?? "") ?? .server
            let only = request.value("only").flatMap { $0.isEmpty ? nil : Set($0.split(separator: ",").map(String.init)) }
            let since = (samples.first?.time.timeIntervalSince1970 ?? now.timeIntervalSince1970) - 120
            let requests = grouping == .agent ? RequestLogStore.shared.rows(since: since) : []
            return json(TokenRiver.build(samples: samples, series: monitor.series, requests: requests, by: grouping, only: only))
        }

        endpoint.route("GET", "/reading") { request in
            // Counts beyond any real history are cut off, so adding them can't overflow.
            let limit = 1_000_000_000_000_000
            let prompt = min(limit, max(0, Int(request.value("prompt") ?? "") ?? 0))
            let output = min(limit, max(0, Int(request.value("output") ?? "") ?? 0))
            return json(ReadingAnswer(prompt: prompt, output: output))
        }

        endpoint.route("GET", "/machines") { _ in machines() }
        endpoint.route("POST", "/machines") { request in
            if let refusal = refusal(request) { return refusal }
            let address = (request.fields["address"] as? String) ?? ""
            if let problem = FleetStore.shared.add(address) { return .text(problem + "\n", code: 400) }
            return machines()
        }
        endpoint.route("DELETE", "/machines") { request in
            if let refusal = refusal(request) { return refusal }
            FleetStore.shared.remove(request.value("address") ?? "")
            return machines()
        }
    }

    /// The same key the Mac app saves its card order under: the cards' places, one a line.
    static let cardOrderKey = "serverCardOrder"

    /// A figure JSON can carry: not infinite and not NaN.
    private static func finite(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return value
    }

    // MARK: The Monitor's details

    /// `GET /monitor`: for each server on the Monitor, what the status report leaves out. Waits are in seconds
    /// unless the name says milliseconds; times are seconds since 1970.
    private struct MonitorAnswer: Encodable {
        struct Request: Encodable {
            let time: Double
            let client: String
            let prompt: Int, cached: Int, output: Int
            let firstMs: Double?
            /// Prompt tokens read per second, cached ones left out.
            let readSpeed: Double?
            let speed: Double?
            /// Tokens per step with a drafter.
            let step: Double?
            let finish: String
        }
        struct Server: Encodable {
            let id: String
            /// Names the card across restarts; its place in `order` is saved under it.
            let place: String
            let apiURL: String
            let drafter: String?
            let draftYield: Double?
            let firstToken: Double?, firstTokenSlow: Double?, queueWait: Double?
            let averagePromptTPS: Double?
            let finishReasons: [String: Int]
            let preemptions: Int?
            let batchSize: Double?
            let batchUnit: String
            let draftAcceptance: Double?
            let peakContext: Int?
            let memoryPressure: String?, thermalState: String?
            /// The latest finished requests, newest first.
            let requests: [Request]
        }
        /// A request the proxy passed on or an agent reported, with the name of who sent it and the machine it
        /// runs on, from every machine in the mesh.
        struct Named: Encodable {
            let time: Double
            let client: String, model: String
            let machine: String
            let prompt: Int, cached: Int, output: Int
            let firstMs: Double?
            let speed: Double?
        }

        let servers: [Server]
        /// Newest first.
        let named: [Named]
        /// The places of the cards as they were last arranged; a card not listed comes after the rest.
        let order: [String]

        @MainActor init() {
            var servers: [Server] = []
            for snapshot in EngineMonitor.shared.servers {
                let extras = snapshot.extras
                var requests: [Request] = []
                for request in snapshot.recentRequests.reversed() {
                    requests.append(Request(time: request.time.timeIntervalSince1970, client: request.client,
                                            prompt: request.prompt, cached: request.cached, output: request.output,
                                            firstMs: TokenmeterService.finite(request.prefillMs),
                                            readSpeed: TokenmeterService.finite(request.promptSpeed),
                                            speed: TokenmeterService.finite(request.tokensPerSecond),
                                            step: TokenmeterService.finite(request.draftYield), finish: request.finish))
                }
                servers.append(Server(id: snapshot.id, place: snapshot.placeKey, apiURL: snapshot.apiURL,
                                      drafter: snapshot.drafter, draftYield: TokenmeterService.finite(snapshot.draftYield),
                                      firstToken: TokenmeterService.finite(extras.firstToken),
                                      firstTokenSlow: TokenmeterService.finite(extras.firstTokenSlow),
                                      queueWait: TokenmeterService.finite(extras.queueWait),
                                      averagePromptTPS: TokenmeterService.finite(extras.averagePromptTPS),
                                      finishReasons: extras.finishReasons, preemptions: extras.preemptions,
                                      batchSize: TokenmeterService.finite(extras.batchSize), batchUnit: extras.batchUnit,
                                      draftAcceptance: TokenmeterService.finite(extras.draftAcceptance),
                                      peakContext: extras.peakContext, memoryPressure: extras.memoryPressure,
                                      thermalState: extras.thermalState, requests: requests))
            }
            self.servers = servers

            var named: [Named] = []
            for note in RequestLedger.everywhere() {
                named.append(Named(time: note.at.timeIntervalSince1970, client: note.client, model: note.model,
                                   machine: note.machine ?? "",
                                   prompt: note.prompt, cached: note.cached, output: note.output,
                                   firstMs: TokenmeterService.finite(note.ttftMs),
                                   speed: TokenmeterService.finite(note.outputSpeed)))
            }
            self.named = named

            let saved = Prefs.defaults.string(forKey: TokenmeterService.cardOrderKey) ?? ""
            order = saved.split(separator: "\n").map { String($0) }
        }
    }

    // MARK: The charts' last hour and day

    /// `GET /history?span=<hour|day>`: the Monitor's charts further back than the status report's five
    /// minutes, one sample a minute (each the average of that minute), oldest first.
    private struct HistoryAnswer: Encodable {
        struct Sample: Encodable {
            /// Seconds since 1970.
            let time: Double
            let gpuPercent: Double?
            let memoryPercent: Double
            /// Generation tokens per second by card place.
            let throughput: [String: Double]
        }
        struct Line: Encodable {
            let model: String
            let port: Int
        }

        let samples: [Sample]
        /// What each line is called, by the card place its speed is filed under.
        let series: [String: Line]

        @MainActor init(hours: Double) {
            let monitor = EngineMonitor.shared
            let now = Date()
            var samples: [Sample] = []
            for minute in monitor.minutes where now.timeIntervalSince(minute.time) <= hours * 3600 {
                samples.append(Sample(time: minute.time.timeIntervalSince1970, gpuPercent: TokenmeterService.finite(minute.gpuPercent),
                                      memoryPercent: minute.memoryPercent.isFinite ? minute.memoryPercent : 0,
                                      throughput: minute.throughput.filter { $0.value.isFinite }))
            }
            self.samples = samples
            var lines: [String: Line] = [:]
            for (key, entry) in monitor.series { lines[key] = Line(model: entry.model, port: entry.port) }
            series = lines
        }
    }

    // MARK: That's Like Reading

    /// `GET /reading?prompt=<n>&output=<n>`: the Usage page's comparison of that many tokens with written
    /// works, in the Mac app's words (`TokenComparisons`).
    private struct ReadingAnswer: Encodable {
        /// "about 8.8× all seven Harry Potter books".
        let headline: String
        /// The next work not reached yet, how far along the total is (0 to 1), and that as "42%".
        let next: String?
        let progress: Double?
        let percent: String?
        /// What the models wrote and what they read, each against its closest work.
        let wrote: String?, read: String?
        /// "3 days of nonstop reading".
        let time: String

        init(prompt: Int, output: Int) {
            let total = prompt + output
            headline = TokenComparisons.headline(total)
            let ahead = TokenComparisons.next(total)
            next = ahead?.work.name
            progress = ahead?.progress
            percent = ahead.map { TokenComparisons.percent($0.progress) }
            wrote = output > 0 ? TokenComparisons.phrase(output) : nil
            read = prompt > 0 ? TokenComparisons.phrase(prompt) : nil
            time = TokenComparisons.readingTime(total)
        }
    }

    // MARK: Other machines

    /// `GET /machines`: the other machines added in Settings, each with the status report it last sent (the
    /// same JSON as `GET /status` there) once it has answered.
    private struct MachinesAnswer: Encodable {
        struct Machine: Encodable {
            /// As it was typed: "studio.local" or "studio.local:7733".
            let address: String
            /// Answered within the last half minute.
            let online: Bool
            let seen: Date?
            /// Why the last ask got no report, or what of it couldn't be read.
            let problem: String?
            let report: StatusReport?
            /// Whether its usage history is here to show: it shares it and has sent it.
            let sharesHistory: Bool
            /// The ids of the servers in `report` to show as cards on the Monitor: all but the ones this
            /// machine watches itself.
            let cards: [String]
            /// Its place in the mesh: "member", "asking" (asked from here, no answer yet), "waiting" (someone
            /// there must allow it), "old" (a Tokenmeter from before the mesh), or nil for a machine only read.
            let mesh: String?
            /// The member it is read through, when it can't be reached directly.
            let via: String?
        }
        let machines: [Machine]
    }

    @MainActor private static func machines() -> LocalResponse {
        let fleet = FleetStore.shared
        let mesh = MeshStore.shared
        let cards = fleet.remoteCards
        var list: [MachinesAnswer.Machine] = []
        for peer in fleet.peers {
            list.append(MachinesAnswer.Machine(address: peer.address, online: peer.isOnline, seen: peer.seen, problem: peer.problem,
                                               report: peer.report,
                                               sharesHistory: fleet.histories[peer.address] != nil,
                                               cards: cards.filter { $0.machine == peer.address }.map(\.server.id),
                                               mesh: mesh.member(at: peer.address) != nil ? "member"
                                                   : mesh.state.outgoing.first { MeshLogic.same($0.address, peer.address) }?.state.rawValue,
                                               via: mesh.via(at: peer.address)))
        }
        // The status report's own encoder, so its times read the same as in `GET /status`.
        let data = try? StatusReport.encode(MachinesAnswer(machines: list))
        return LocalResponse(body: data ?? Data("{}".utf8))
    }
}
#endif
