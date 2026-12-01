import Foundation

/// The OpenTelemetry export: where it posts, the headers it sends, and the body, which carries the figures of
/// `GET /metrics` under the same names.
extension Tests {
    static func otlp() {
        // MARK: Where it posts.
        equal(OTLP.endpoint("http://localhost:4318")?.absoluteString, "http://localhost:4318/v1/metrics", "the path is added")
        equal(OTLP.endpoint(" http://localhost:4318/ ")?.absoluteString, "http://localhost:4318/v1/metrics", "after a trailing slash too")
        equal(OTLP.endpoint("https://otlp.example.com/v1/metrics")?.absoluteString, "https://otlp.example.com/v1/metrics", "a whole address is kept")
        equal(OTLP.endpoint("https://api.example.com/otlp")?.absoluteString, "https://api.example.com/otlp/v1/metrics", "a path in front stays in front")
        expect(OTLP.endpoint("localhost:4318") == nil, "an address without http is refused")
        expect(OTLP.endpoint("ftp://example.com") == nil, "and another scheme")
        expect(OTLP.endpoint("") == nil, "and nothing")

        // MARK: The headers.
        let headers = OTLP.headers("x-honeycomb-team: abc123\nAuthorization=Bearer t0k=n, DD-API-KEY: k\nnot a header\n: empty\nname:")
        equal(headers.map(\.name), ["x-honeycomb-team", "Authorization", "DD-API-KEY"], "a line or a comma apart, with a colon or an equals sign")
        equal(headers.map(\.value), ["abc123", "Bearer t0k=n", "k"], "the value keeps what follows the first sign")
        equal(OTLP.headers("").count, 0, "no headers")

        // MARK: The body.
        let now = Date(timeIntervalSince1970: 1_800_000_000), started = Date(timeIntervalSince1970: 1_799_990_000)
        let server = [Metric.Label("engine", "llama.cpp"), Metric.Label("model", "qwen \"q4\""), Metric.Label("port", "8080")]
        let metrics = [
            Metric(name: "tokenmeter_generation_tokens_per_second", help: "Tokens being written per second.", points: [Metric.Point(labels: server, value: 42.5)]),
            Metric(name: "tokenmeter_tokens_generated_total", help: "Tokens written since the server started.", counter: true,
                   points: [Metric.Point(labels: server, value: 9000, since: Date(timeIntervalSince1970: 1_799_999_000)), Metric.Point(labels: [], value: 5)]),
            Metric(name: "tokenmeter_nothing", help: "No points.", points: []),
        ]
        equal(OTLP.points(metrics), 3, "the values in one export")
        let data = OTLP.body(metrics, host: "studio", version: "0.9.11", started: started, now: now)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let resources = json?["resourceMetrics"] as? [[String: Any]]
        let resource = resources?.first?["resource"] as? [String: Any]
        let named = (resource?["attributes"] as? [[String: Any]] ?? []).map { ($0["key"] as? String ?? "") + "=" + (($0["value"] as? [String: Any])?["stringValue"] as? String ?? "") }
        equal(named, ["service.name=tokenmeter", "service.version=0.9.11", "service.instance.id=studio", "host.name=studio"],
              "the resource names the service and the machine")
        let scopes = resources?.first?["scopeMetrics"] as? [[String: Any]]
        let sent = scopes?.first?["metrics"] as? [[String: Any]] ?? []
        equal(sent.map { $0["name"] as? String ?? "" }, ["tokenmeter_generation_tokens_per_second", "tokenmeter_tokens_generated_total"],
              "the same names as /metrics, without the one that has no value")
        let gauge = sent.first?["gauge"] as? [String: Any]
        let level = (gauge?["dataPoints"] as? [[String: Any]])?.first
        equal(level?["asDouble"] as? Double, 42.5, "a level is a gauge")
        equal(level?["timeUnixNano"] as? String, "1800000000000000000", "timed in nanoseconds, as text")
        expect(level?["startTimeUnixNano"] == nil, "a gauge has no start")
        let labels = (level?["attributes"] as? [[String: Any]] ?? []).map { ($0["key"] as? String ?? "") + "=" + (($0["value"] as? [String: Any])?["stringValue"] as? String ?? "") }
        equal(labels, ["engine=llama.cpp", "model=qwen \"q4\"", "port=8080"], "its labels are attributes")
        let sum = sent.last?["sum"] as? [String: Any]
        equal(sum?["aggregationTemporality"] as? Int, 2, "a count is cumulative")
        equal(sum?["isMonotonic"] as? Bool, true, "and only rises")
        let counts = sum?["dataPoints"] as? [[String: Any]] ?? []
        equal(counts.first?["startTimeUnixNano"] as? String, "1799999000000000000", "from when its server started")
        equal(counts.last?["startTimeUnixNano"] as? String, "1799990000000000000", "or the service, where the server doesn't say")
        expect(counts.last?["attributes"] == nil, "no labels, no attributes")
        expect(!String(decoding: data, as: UTF8.self).contains("prompt\":\""), "nothing but names and numbers")

        // MARK: The Prometheus page from the same list.
        let text = Metric.prometheus(metrics)
        expect(text.contains("# TYPE tokenmeter_tokens_generated_total counter\n"), "a count is a counter")
        expect(text.contains("tokenmeter_generation_tokens_per_second{engine=\"llama.cpp\",model=\"qwen \\\"q4\\\"\",port=\"8080\"} 42.5\n"), "labels escaped")
        expect(text.contains("tokenmeter_tokens_generated_total 5\n"), "a whole number without a decimal, and no braces without labels")
        expect(!text.contains("tokenmeter_nothing"), "a figure without values is left out")
        equal(Metric.prometheus([]), "", "nothing to say")

        // MARK: The Grafana board graphs only figures that exist.
        let root = FileManager.default.currentDirectoryPath
        let sources = ["App/StatusJSON.swift", "App/TargetStore.swift"].compactMap { try? String(contentsOfFile: root + "/" + $0, encoding: .utf8) }.joined()
        if let board = try? String(contentsOfFile: root + "/docs/grafana/tokenmeter.json", encoding: .utf8), !sources.isEmpty {
            expect((try? JSONSerialization.jsonObject(with: Data(board.utf8))) != nil, "the board is JSON")
            var names = Set<String>()
            for piece in board.components(separatedBy: "tokenmeter_").dropFirst() {
                names.insert(String(piece.prefix { $0.isLetter || $0 == "_" }))
            }
            expect(names.count >= 15, "the board graphs the figures (\(names.count))")
            for name in names.sorted() where !name.isEmpty {
                expect(sources.contains("gauge(\"\(name)\"") || sources.contains("\"tokenmeter_\(name)\""), "the board's tokenmeter_\(name) is a figure of /metrics")
            }
        }
    }
}
