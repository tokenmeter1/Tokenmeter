import Foundation

/// How requests ended, from the finish reason every saved request carries where its engine, the Engine Proxy or a
/// coding agent gave one: finished on its own, cut off at the length limit, aborted, or failed. The Performance
/// page's Reliability card shows the shares over time, by model and by who asked; Insights notices when a model's
/// share of troubled endings rises above its own normal, and an alert rule watches the last hour.
///
/// A request with no finish reason (an engine that reports totals only) is left out of every share rather than
/// counted as fine: the card says how many are covered.
struct Endings: Codable, Equatable {
    /// How a request ended, as the card names it.
    enum Kind: String, Codable, CaseIterable {
        /// On its own: the model stopped, called a tool, or reached a stop sequence.
        case finished
        /// At the length limit (`max_tokens`), so the answer may be incomplete.
        case cut
        /// Given up from outside: the client went away or cancelled.
        case aborted
        /// With an error, or timed out.
        case failed
    }

    var finished = 0
    var cut = 0
    var aborted = 0
    var failed = 0

    /// Requests whose ending is known.
    var known: Int { finished + cut + aborted + failed }
    /// The ones that didn't finish on their own.
    var troubled: Int { cut + aborted + failed }
    /// The troubled share of the known ones, 0 to 1; nil when none is known.
    var share: Double? { known > 0 ? Double(troubled) / Double(known) : nil }

    /// What a finish reason means, whoever wrote it: OpenAI's and Anthropic's names, the engines' own, and the
    /// words coding agents report. nil for an empty one. A reason nobody here knows counts as finished, since
    /// every engine names its troubles and only some name their good endings.
    static func kind(of finish: String?) -> Kind? {
        guard let finish = finish?.trimmingCharacters(in: .whitespaces).lowercased(), !finish.isEmpty else { return nil }
        switch finish {
        case "length", "max_tokens", "max_output_tokens", "model_length", "cut", "truncated", "limit":
            return .cut
        case "abort", "aborted", "cancel", "cancelled", "canceled", "disconnect", "disconnected", "client_disconnect", "interrupted":
            return .aborted
        case "error", "failed", "failure", "fail", "timeout", "timed_out", "exception":
            return .failed
        default:
            return .finished
        }
    }

    mutating func add(_ kind: Kind, requests: Int = 1) {
        switch kind {
        case .finished: finished += requests
        case .cut: cut += requests
        case .aborted: aborted += requests
        case .failed: failed += requests
        }
    }

    /// Adds a saved request: its own finish reason, else the one the Engine Proxy saw on the stream.
    mutating func add(_ row: LoggedRequest) {
        guard let kind = Endings.kind(of: row.finish ?? row.stream?.finish) else { return }
        add(kind, requests: max(1, row.requests))
    }

    mutating func add(_ other: Endings) {
        finished += other.finished; cut += other.cut; aborted += other.aborted; failed += other.failed
    }

    /// "3.2%" for the card and the findings; "0%" when nothing was troubled.
    static func percent(_ share: Double) -> String {
        share <= 0 ? "0%" : share < 0.0995 ? String(format: "%.1f%%", share * 100) : String(format: "%.0f%%", share * 100)
    }
}

/// The Reliability card's figures: everything in the range, then by day, by model and by who asked.
struct Reliability: Equatable {
    struct Named: Equatable, Identifiable {
        var id: String
        var endings: Endings
    }
    struct Day: Equatable, Identifiable {
        /// "yyyy-MM-dd".
        var id: String
        var endings: Endings
    }

    var all = Endings()
    /// Requests in the range, with and without a known ending, so the card can say how many it covers.
    var requests = 0
    var days: [Day] = []
    var models: [Named] = []
    var clients: [Named] = []

    /// One sentence that sums it up, for the card's first line and for a screen reader.
    var said: String {
        func count(_ value: Int) -> String { NumberFormatter.localizedString(from: NSNumber(value: value), number: .decimal) }
        guard let share = all.share else {
            return requests == 0 ? "No requests in this range." : "None of the \(count(requests)) requests in this range says how it ended."
        }
        var parts: [String] = []
        if all.cut > 0 { parts.append("\(count(all.cut)) cut off at the length limit") }
        if all.aborted > 0 { parts.append("\(count(all.aborted)) aborted") }
        if all.failed > 0 { parts.append("\(count(all.failed)) failed") }
        let covered = all.known < requests ? " (of \(count(requests)); the others don't say how they ended)" : ""
        if parts.isEmpty { return "All \(count(all.known)) answers with a known ending finished on their own\(covered)." }
        return "\(Endings.percent(share)) of \(count(all.known)) answers didn't finish on their own: \(parts.joined(separator: ", "))\(covered)."
    }
}

/// Counts endings as requests are added (`RequestAnalysis.Tally`), so a long range is counted once.
struct ReliabilityTally {
    var all = Endings()
    var requests = 0
    var byDay: [String: Endings] = [:]
    var byModel: [String: Endings] = [:]
    var byClient: [String: Endings] = [:]
    private var dayOfHour: [Int: String] = [:]

    mutating func add(_ row: LoggedRequest) {
        requests += max(1, row.requests)
        guard let kind = Endings.kind(of: row.finish ?? row.stream?.finish) else { return }
        let count = max(1, row.requests)
        all.add(kind, requests: count)
        // Naming a day takes a date formatter a moment, and a month of requests has few distinct quarter hours
        // (no time zone starts its day inside one).
        let hour = Int(row.time / 900)
        let day: String
        if let known = dayOfHour[hour] { day = known } else {
            day = UsageStore.dayFormat.string(from: row.date)
            dayOfHour[hour] = day
        }
        byDay[day, default: Endings()].add(kind, requests: count)
        byModel[row.model, default: Endings()].add(kind, requests: count)
        byClient[row.client ?? DayUsage.unidentified, default: Endings()].add(kind, requests: count)
    }

    /// The card's figures: days in order, models and clients with the most troubled endings first (then the most
    /// known, then by name, so the table doesn't shuffle), and only those with a known ending.
    var result: Reliability {
        func ranked(_ entries: [String: Endings]) -> [Reliability.Named] {
            entries.filter { $0.value.known > 0 }.map { Reliability.Named(id: $0.key, endings: $0.value) }
                .sorted { ($0.endings.troubled, $0.endings.known, $1.id) > ($1.endings.troubled, $1.endings.known, $0.id) }
        }
        return Reliability(all: all, requests: requests,
                           days: byDay.filter { $0.value.known > 0 }.map { Reliability.Day(id: $0.key, endings: $0.value) }.sorted { $0.id < $1.id },
                           models: ranked(byModel), clients: ranked(byClient))
    }
}
