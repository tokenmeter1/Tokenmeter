import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The OpenTelemetry export: the figures of `GET /metrics`, sent to a collector of your own (an OpenTelemetry
/// Collector or Grafana Alloy, which pass them on to wherever you keep metrics) as OTLP over HTTP with a JSON body,
/// under the same names. Off until an address is given and the switch is on. Counts, speeds and sizes only: no prompt, no reply
/// and no client's name is in them. The machine's name and each server's model name are.
enum OTLP {
    /// Where the figures go: the address as given when it already ends in `/v1/metrics`, else that path under
    /// it ("http://localhost:4318" becomes "http://localhost:4318/v1/metrics"). Nil when it isn't an http(s) address.
    static func endpoint(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty else { return nil }
        var path = parts.path
        while path.hasSuffix("/") { path.removeLast() }
        if !path.hasSuffix("/v1/metrics") { path += "/v1/metrics" }
        parts.path = path
        return parts.url
    }

    /// The headers sent along, one on a line or several between commas: "Name: value" or "Name=value" (as the
    /// OTEL_EXPORTER_OTLP_HEADERS variable writes them). Lines without a name or a value are left out.
    static func headers(_ text: String) -> [(name: String, value: String)] {
        var found: [(name: String, value: String)] = []
        for line in text.split(whereSeparator: { $0 == "\n" || $0 == "," }) {
            guard let cut = line.firstIndex(where: { $0 == ":" || $0 == "=" }) else { continue }
            let name = line[..<cut].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: cut)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !value.isEmpty, name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { continue }
            found.append((name, value))
        }
        return found
    }

    private static func nanos(_ date: Date) -> String { String(UInt64(max(0, date.timeIntervalSince1970) * 1_000_000_000)) }

    private static func attribute(_ key: String, _ value: String) -> [String: Any] { ["key": key, "value": ["stringValue": value]] }

    /// One export as OTLP's JSON: a level is a gauge, a count a cumulative sum that began when its server started
    /// (`started`, the service's own start, where the server doesn't say).
    static func payload(_ metrics: [Metric], host: String, version: String, started: Date, now: Date) -> [String: Any] {
        let sent: [[String: Any]] = metrics.filter { !$0.points.isEmpty }.map { metric in
            let points: [[String: Any]] = metric.points.map { point in
                var one: [String: Any] = ["timeUnixNano": nanos(now), "asDouble": point.value]
                if !point.labels.isEmpty { one["attributes"] = point.labels.map { attribute($0.key, $0.value) } }
                if metric.counter { one["startTimeUnixNano"] = nanos(min(point.since ?? started, now)) }
                return one
            }
            var entry: [String: Any] = ["name": metric.name, "description": metric.help]
            if metric.counter {
                entry["sum"] = ["dataPoints": points, "aggregationTemporality": 2, "isMonotonic": true] as [String: Any]
            } else {
                entry["gauge"] = ["dataPoints": points]
            }
            return entry
        }
        // (`service.instance.id` is what Prometheus calls `instance` when it takes OTLP in, so the board's machine
        // picker works for figures that came either way.)
        let resource: [String: Any] = ["attributes": [attribute("service.name", "tokenmeter"), attribute("service.version", version),
                                                      attribute("service.instance.id", host), attribute("host.name", host)]]
        let scope: [String: Any] = ["scope": ["name": "tokenmeter", "version": version], "metrics": sent]
        return ["resourceMetrics": [["resource": resource, "scopeMetrics": [scope]] as [String: Any]]]
    }

    static func body(_ metrics: [Metric], host: String, version: String, started: Date, now: Date) -> Data {
        (try? JSONSerialization.data(withJSONObject: payload(metrics, host: host, version: version, started: started, now: now), options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    static func points(_ metrics: [Metric]) -> Int { metrics.reduce(0) { $0 + $1.points.count } }
}

/// The export's settings and its sender: called every few seconds with the alerts' own check, it sends when the
/// export is on and its time has come.
@MainActor
enum OTLPExport {
    nonisolated static let enabledKey = "otlpEnabled"
    nonisolated static let endpointKey = "otlpEndpoint"
    nonisolated static let headersKey = "otlpHeaders"
    nonisolated static let secondsKey = "otlpSeconds"
    nonisolated static let usualSeconds = 60
    nonisolated static let seconds = 10...3600

    private(set) static var last: (at: Date, problem: String?, points: Int)?
    private static var due = Date.distantPast
    private static var sending = false
    private static let started = Date()

    static var enabled: Bool { Prefs.defaults.bool(forKey: enabledKey) }
    static var address: String { Prefs.defaults.string(forKey: endpointKey) ?? "" }
    static var headerText: String { Prefs.defaults.string(forKey: headersKey) ?? "" }
    static var every: Int {
        let kept = Prefs.defaults.integer(forKey: secondsKey)
        return kept == 0 ? usualSeconds : min(max(kept, seconds.lowerBound), seconds.upperBound)
    }

    /// What is sent: the status page's figures and the targets'.
    static func metrics() -> [Metric] { StatusReport.current(history: false).metrics() + TargetStore.shared.metrics() }

    static func tick(now: Date = Date()) {
        guard enabled, !sending, now >= due, let target = OTLP.endpoint(address) else { return }
        due = now.addingTimeInterval(TimeInterval(every))
        let metrics = metrics()
        let body = OTLP.body(metrics, host: StatusReport.machineName, version: StatusReport.appVersion, started: started, now: now)
        let headers = OTLP.headers(headerText)
        sending = true
        Task { @MainActor in
            let problem = await send(body, to: target, headers: headers)
            last = (Date(), problem, OTLP.points(metrics))
            sending = false
        }
    }

    /// Sends at the next check, after a setting changed, so Settings shows at once whether it works.
    static func sendSoon() { due = .distantPast }

    private static func send(_ body: Data, to url: URL, headers: [(name: String, value: String)]) async -> String? {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Tokenmeter", forHTTPHeaderField: "User-Agent")
        for header in headers { request.setValue(header.value, forHTTPHeaderField: header.name) }
        do {
            let (_, response) = try await HTTPFetch.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (200..<300).contains(code) ? nil : "It answered HTTP \(code)"
        } catch {
            return "Couldn't reach \(url.host ?? "it"): \(error.localizedDescription)"
        }
    }

    static var status: String? {
        guard enabled, let last else { return nil }
        let time = DateFormatter.localizedString(from: last.at, dateStyle: .none, timeStyle: .medium)
        return last.problem.map { "Last sent at \(time): \($0)." } ?? "Last sent at \(time), \(last.points) values."
    }

    /// Keeps the settings among `fields` (`enabled`, `endpoint`, `headers`, `seconds`); nil when they were kept,
    /// else what is wrong with them.
    static func apply(_ fields: [String: Any]) -> String? {
        let defaults = Prefs.defaults
        let address = (fields["endpoint"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let address, !address.isEmpty, OTLP.endpoint(address) == nil {
            return "The collector's address starts with http:// or https://, such as http://localhost:4318."
        }
        let turnedOn = fields["enabled"] as? Bool
        if turnedOn == true, (address ?? self.address).isEmpty {
            return "Give the collector's address first, such as http://localhost:4318."
        }
        var every: Int?
        if fields["seconds"] != nil {
            guard let wanted = JSONValue.int(fields["seconds"]), seconds.contains(wanted) else {
                return "Send every \(seconds.lowerBound) to \(seconds.upperBound) seconds."
            }
            every = wanted
        }
        if let address {
            defaults.set(address, forKey: endpointKey)
            if address.isEmpty { defaults.set(false, forKey: enabledKey) }
        }
        if let text = fields["headers"] as? String {
            defaults.set(OTLP.headers(text).map { "\($0.name): \($0.value)" }.joined(separator: "\n"), forKey: headersKey)
        }
        if let every { defaults.set(every, forKey: secondsKey) }
        if let turnedOn, !(address ?? self.address).isEmpty { defaults.set(turnedOn, forKey: enabledKey) }
        defaults.synchronize()
        last = nil
        sendSoon()
        return nil
    }
}

/// `GET /otlp`: the export's settings as Settings shows them. A header's value is never given back, only its name.
struct OTLPAnswer: Codable, Equatable {
    var enabled: Bool
    var endpoint: String
    /// Where the figures are posted, with the path added; nil while there is no address.
    var target: String?
    var headerNames: [String]
    var seconds: Int
    var status: String?
    /// How many values one export holds now.
    var points: Int

    @MainActor static var current: OTLPAnswer {
        OTLPAnswer(enabled: OTLPExport.enabled, endpoint: OTLPExport.address, target: OTLP.endpoint(OTLPExport.address)?.absoluteString,
                   headerNames: OTLP.headers(OTLPExport.headerText).map(\.name), seconds: OTLPExport.every, status: OTLPExport.status,
                   points: OTLP.points(OTLPExport.metrics()))
    }
}
