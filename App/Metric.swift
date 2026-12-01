import Foundation

/// One figure other programs read, with a value for each thing it is about (a server, a kind of token, a target):
/// what `GET /metrics` writes as Prometheus text and what the OpenTelemetry export sends (App/OTLP.swift).
struct Metric: Equatable {
    struct Label: Equatable {
        var key: String
        var value: String
        init(_ key: String, _ value: String) {
            self.key = key
            self.value = value
        }
    }

    struct Point: Equatable {
        var labels: [Label]
        var value: Double
        /// For a counter: when its count began (the server's start), where that is known.
        var since: Date? = nil
    }

    /// "tokenmeter_generation_tokens_per_second".
    var name: String
    var help: String
    /// A count that only rises until the server restarts, rather than a level.
    var counter = false
    var points: [Point]

    /// The Prometheus text format, version 0.0.4.
    static func prometheus(_ metrics: [Metric]) -> String {
        func escape(_ value: String) -> String {
            value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n")
        }
        var lines: [String] = []
        for metric in metrics where !metric.points.isEmpty {
            lines.append("# HELP \(metric.name) \(metric.help)")
            lines.append("# TYPE \(metric.name) \(metric.counter ? "counter" : "gauge")")
            for point in metric.points {
                let labels = point.labels.isEmpty ? "" : "{" + point.labels.map { "\($0.key)=\"\(escape($0.value))\"" }.joined(separator: ",") + "}"
                lines.append("\(metric.name)\(labels) \(StatusReport.number(point.value))")
            }
        }
        return lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
    }
}
