import Foundation
#if canImport(Combine)
import Combine
#endif

/// A dated note about a change you made ("raised context to 32k", "switched to Q4"), shown on the history chart
/// and offered as the split point when comparing before and after. Saved in `markers.json` and shared with
/// connected machines along with the usage history.
struct ChangeMarker: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var time: Date
    /// The server it is about ("localhost:8080"), or nil for the whole machine.
    var server: String?
    var note: String
    /// The machine it came from, for one shared by another machine; nil for this machine's own.
    var machine: String?
}

@MainActor
final class MarkerStore: ObservableObject {
    static let shared = MarkerStore()
    static let limit = 500

    @Published private(set) var markers: [ChangeMarker] = []
    private static var url: URL { AppPaths.support.appendingPathComponent("markers.json") }

    private init() {
        if let data = try? Data(contentsOf: Self.url), let saved = try? JSONDecoder().decode([ChangeMarker].self, from: data) {
            markers = saved.sorted { $0.time < $1.time }
        }
    }

    /// Adds a note; returns it, or nil when the note is empty.
    @discardableResult
    func add(_ note: String, server: String?, at time: Date = Date()) -> ChangeMarker? {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if ServiceLink.isClient {
            var fields: [String: Any] = ["note": text, "time": time.timeIntervalSince1970]
            if let server, !server.isEmpty { fields["server"] = server }
            guard ServiceMirror.change("POST", "/markers", json: fields, refresh: ["markers"]) == nil else { return nil }
            return markers.last { $0.note == String(text.prefix(200)) }
        }
        let marker = ChangeMarker(time: time, server: server.flatMap { $0.isEmpty ? nil : $0 }, note: String(text.prefix(200)))
        markers.append(marker)
        markers.sort { $0.time < $1.time }
        if markers.count > Self.limit { markers.removeFirst(markers.count - Self.limit) }
        save()
        return marker
    }

    func remove(_ id: String) {
        if ServiceLink.isClient {
            ServiceMirror.change("DELETE", "/markers?id=" + (id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id), refresh: ["markers"])
            return
        }
        markers.removeAll { $0.id == id }
        save()
    }

    private func save() {
        // The app showing the background service's figures leaves its files to the service.
        guard !ServiceLink.isClient else { return }
        guard let data = try? JSONEncoder().encode(markers) else { return }
        try? data.write(to: Self.url, options: .atomic)
    }

    /// This machine's markers and those of the machines in `scope` that share their history, oldest first.
    func markers(_ scope: MachineScope) -> [ChangeMarker] {
        let own: [ChangeMarker]
        switch FleetStore.shared.resolved(scope) {
        case .machine: own = []
        default: own = markers
        }
        return (own + FleetStore.shared.markers(scope)).sorted { $0.time < $1.time }
    }
}

/// How a server's requests moved over time, phase by phase, beside what the machine was doing; and two spans of
/// time compared figure by figure, saying "no real difference" when the gap is within the requests' own spread.
/// Only requests with their own timings count (`LoggedRequest.ownFigures`), so averaged totals don't blur it.
enum PhaseHistory {
    /// One stretch of time on the chart.
    struct Bucket: Codable, Equatable {
        var start: Date
        var end: Date
        var requests = 0
        /// The middle request's seconds in the queue, reading the prompt, writing the reply, and in all; and a
        /// slow request's whole time (the 90th percentile).
        var queue: Double?
        var prefill: Double?
        var decode: Double?
        var total: Double?
        var slowTotal: Double?
        var firstToken: Double?
        var readSpeed: Double?
        var writeSpeed: Double?
        /// The machine over the same stretch: the worst memory pressure, the share of time throttled, and the
        /// means of CPU heat, other programs' processor use and watts.
        var pressure: Double?
        var throttled: Double?
        var cpuTemp: Double?
        var otherCPU: Double?
        var watts: Double?
    }

    /// How long one bar covers for a span of days: an hour for a day, up to a day for a month or more.
    static func bucketSeconds(days: Double) -> TimeInterval {
        switch days {
        case ..<1.5: return 3600
        case ..<4: return 3 * 3600
        case ..<8: return 6 * 3600
        case ..<16: return 12 * 3600
        default: return 86_400
        }
    }

    /// Rows that count: their own timings, and the server and model asked for (nil: any).
    static func rows(_ rows: [LoggedRequest], server: String?, model: String?) -> [LoggedRequest] {
        rows.filter { $0.ownFigures && (server == nil || $0.server == server) && (model == nil || $0.model == model) }
    }

    static func buckets(_ rows: [LoggedRequest], history: MachineHistory?, from: Date, to: Date, seconds: TimeInterval) -> [Bucket] {
        guard to > from, seconds > 0 else { return [] }
        // Bars line up with whole hours or days of the local clock.
        let calendar = Calendar.current
        var start = seconds >= 86_400 ? calendar.startOfDay(for: from)
            : Date(timeIntervalSince1970: (from.timeIntervalSince1970 / seconds).rounded(.down) * seconds)
        var found: [Bucket] = []
        let sorted = rows.sorted { $0.time < $1.time }
        let samples = history?.minutes ?? []
        var rowIndex = sorted.firstIndex { $0.time >= start.timeIntervalSince1970 } ?? sorted.count
        while start < to {
            let end = seconds >= 86_400 ? (calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(seconds))
                : start.addingTimeInterval(seconds)
            var inside: [LoggedRequest] = []
            while rowIndex < sorted.count, sorted[rowIndex].time < end.timeIntervalSince1970 {
                if sorted[rowIndex].time >= start.timeIntervalSince1970 { inside.append(sorted[rowIndex]) }
                rowIndex += 1
            }
            var bucket = Bucket(start: start, end: end, requests: inside.count)
            let traces = inside.map(\.trace)
            func middle(_ values: [Double], _ p: Double = 0.5) -> Double? { values.isEmpty ? nil : Stats.percentile(values, p) }
            bucket.queue = middle(traces.filter { $0.queue.isKnown }.compactMap(\.queue.seconds))
            bucket.prefill = middle(traces.filter { $0.prefill.isKnown }.compactMap(\.prefill.seconds))
            bucket.decode = middle(traces.filter { $0.decode.isKnown }.compactMap(\.decode.seconds))
            let totals = traces.filter { $0.total.isKnown }.compactMap(\.total.seconds)
            bucket.total = middle(totals)
            bucket.slowTotal = totals.count >= 5 ? middle(totals, 0.9) : nil
            bucket.firstToken = middle(inside.compactMap(\.firstToken))
            bucket.readSpeed = middle(inside.filter { $0.prompt - $0.cached >= 32 }.compactMap(\.readSpeed))
            bucket.writeSpeed = middle(inside.filter { $0.output >= 8 }.compactMap(\.writeSpeed))
            let machine = samples.filter { $0.time >= start && $0.time < end }
            func mean(_ value: (MachineSample) -> Double?) -> Double? {
                let values = machine.compactMap(value)
                return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
            }
            bucket.pressure = machine.compactMap(\.pressure).max()
            bucket.throttled = mean(\.throttled)
            bucket.cpuTemp = mean(\.cpuTemp)
            bucket.otherCPU = mean(\.otherCPU)
            bucket.watts = mean(\.watts)
            found.append(bucket)
            start = end
        }
        return found
    }

    // MARK: Comparing

    /// One figure in both spans.
    struct Figure: Codable, Equatable, Identifiable {
        var id: String
        var label: String
        var unit: String
        var lowerIsBetter: Bool
        var a: Double?
        var b: Double?
        var aCount = 0
        var bCount = 0
        /// B against A, as a share: 0.2 is 20% more.
        var change: Double?
        /// "better", "worse", "same" (within the spread), or "few" (not enough requests to say).
        var verdict: String
    }

    struct Comparison: Codable, Equatable {
        var aFrom: Date
        var aTo: Date
        var bFrom: Date
        var bTo: Date
        var aRequests: Int
        var bRequests: Int
        var figures: [Figure]
        /// The markers between the two spans' starts, which a difference may come from.
        var markers: [ChangeMarker]
        var summary: String
    }

    /// Requests needed on each side for a verdict.
    static let fewRequests = 5

    static func compare(_ rows: [LoggedRequest], a: (Date, Date), b: (Date, Date), markers: [ChangeMarker] = []) -> Comparison {
        let left = rows.filter { $0.time >= a.0.timeIntervalSince1970 && $0.time < a.1.timeIntervalSince1970 }
        let right = rows.filter { $0.time >= b.0.timeIntervalSince1970 && $0.time < b.1.timeIntervalSince1970 }
        let specs: [(String, String, String, Bool, (LoggedRequest) -> Double?)] = [
            ("firstToken", "First token", "s", true, { $0.firstToken }),
            ("queue", "Waiting in line", "s", true, { r in let q = r.trace.queue; return q.isKnown ? q.seconds : nil }),
            ("readSpeed", "Prompt reading", "tok/s", false, { $0.prompt - $0.cached >= 32 ? $0.readSpeed : nil }),
            ("writeSpeed", "Reply writing", "tok/s", false, { $0.output >= 8 ? $0.writeSpeed : nil }),
            ("total", "Whole request", "s", true, { r in let t = r.trace.total; return t.isKnown ? t.seconds : nil }),
        ]
        var figures: [Figure] = []
        for (id, label, unit, lower, value) in specs {
            let xs = left.compactMap(value).filter(\.isFinite), ys = right.compactMap(value).filter(\.isFinite)
            var figure = Figure(id: id, label: label, unit: unit, lowerIsBetter: lower, a: Stats.percentile(xs, 0.5),
                                b: Stats.percentile(ys, 0.5), aCount: xs.count, bCount: ys.count, verdict: "few")
            if let x = figure.a, let y = figure.b, x > 0 { figure.change = (y - x) / x }
            figure.verdict = verdict(xs, ys, lowerIsBetter: lower)
            figures.append(figure)
        }
        // The cache's share of prompt tokens, which has no spread per request worth testing: shown, not judged.
        func share(_ rows: [LoggedRequest]) -> Double? {
            let prompt = rows.map(\.prompt).reduce(0, +)
            return prompt > 0 ? Double(rows.map(\.cached).reduce(0, +)) / Double(prompt) : nil
        }
        var cache = Figure(id: "cache", label: "Prompt from cache", unit: "%", lowerIsBetter: false, a: share(left).map { $0 * 100 },
                           b: share(right).map { $0 * 100 }, aCount: left.count, bCount: right.count, verdict: "shown")
        if let x = cache.a, let y = cache.b { cache.change = (y - x) / 100 }
        figures.append(cache)

        let earliest = min(a.0, b.0), latest = max(a.1, b.1)
        let between = markers.filter { $0.time >= earliest && $0.time <= latest }
        var comparison = Comparison(aFrom: a.0, aTo: a.1, bFrom: b.0, bTo: b.1, aRequests: left.count, bRequests: right.count,
                                    figures: figures, markers: between, summary: "")
        comparison.summary = summary(comparison)
        return comparison
    }

    /// Whether `ys` is better or worse than `xs`: the medians must differ by more than twice the combined
    /// standard error of the two medians (about 0.93 × spread ÷ √n each, the spread being the middle half), and
    /// by at least 3%.
    static func verdict(_ xs: [Double], _ ys: [Double], lowerIsBetter: Bool) -> String {
        guard xs.count >= fewRequests, ys.count >= fewRequests,
              let mx = Stats.percentile(xs, 0.5), let my = Stats.percentile(ys, 0.5) else { return "few" }
        func error(_ values: [Double]) -> Double {
            let spread = (Stats.percentile(values, 0.75) ?? 0) - (Stats.percentile(values, 0.25) ?? 0)
            return 0.93 * spread / Double(values.count).squareRoot()
        }
        let gap = my - mx
        let noise = 2 * (pow(error(xs), 2) + pow(error(ys), 2)).squareRoot()
        guard abs(gap) > noise, abs(gap) >= 0.03 * max(abs(mx), 1e-9) else { return "same" }
        return (gap < 0) == lowerIsBetter ? "better" : "worse"
    }

    private static func summary(_ comparison: Comparison) -> String {
        guard comparison.aRequests > 0, comparison.bRequests > 0 else {
            return "One of the two spans has no requests with their own timings to compare."
        }
        let judged = comparison.figures.filter { $0.verdict == "better" || $0.verdict == "worse" }
        if judged.isEmpty {
            return comparison.figures.allSatisfy({ $0.verdict == "few" || $0.verdict == "shown" })
                ? "Too few requests to tell a difference: \(fewRequests) a side are needed."
                : "No real difference: every gap is within the requests' own spread."
        }
        let parts = judged.map { figure -> String in
            let percent = abs((figure.change ?? 0) * 100)
            return "\(figure.label.lowercased()) \(figure.verdict) by \(String(format: "%.0f", percent))%"
        }
        return "After against before: " + parts.joined(separator: ", ") + "."
    }
}

// MARK: - Answers for the pages

extension PhaseHistory {
    /// The history chart for a page: its bars, the machine beside them, the markers and the models to pick from.
    struct Chart: Codable, Equatable {
        var days: Double
        var bucketSeconds: Double
        var server: String?
        var model: String?
        /// The models the server's requests used, busiest first, for the model menu.
        var models: [String]
        /// Whose memory, heat and watts the overlay shows, or nil when that machine's history isn't here.
        var machine: String?
        var buckets: [Bucket]
        var markers: [ChangeMarker]
        /// How many requests had their own timings, and how many didn't (averaged totals, left out).
        var counted: Int
        var leftOut: Int
    }

    /// A ready-made pair of spans to compare.
    struct Preset: Codable, Equatable, Identifiable {
        var id: String
        var label: String
    }

    struct CompareAnswer: Codable, Equatable {
        var preset: String
        var presets: [Preset]
        var server: String?
        var model: String?
        var comparison: Comparison
    }

    /// Spans for a preset, earlier first: "day" (the last 24 hours against the 24 before), "week" (the last 7 days
    /// against the 7 before), or "marker:<id>" (since the marker against as long before it, at most 14 days a side).
    static func spans(_ preset: String, markers: [ChangeMarker], now: Date = Date()) -> ((Date, Date), (Date, Date))? {
        if preset.hasPrefix("marker:") {
            let id = String(preset.dropFirst(7))
            guard let marker = markers.first(where: { $0.id == id }), marker.time < now else { return nil }
            let length = min(now.timeIntervalSince(marker.time), 14 * 86_400)
            return ((marker.time.addingTimeInterval(-length), marker.time), (marker.time, marker.time.addingTimeInterval(length)))
        }
        let length: TimeInterval = preset == "week" ? 7 * 86_400 : 86_400
        let cut = now.addingTimeInterval(-length)
        return ((cut.addingTimeInterval(-length), cut), (cut, now))
    }

    /// The presets on offer: the two fixed ones, then each marker for the server (or the machine), newest first.
    static func presets(_ markers: [ChangeMarker]) -> [Preset] {
        let formatter = DateFormatter()
        formatter.dateFormat = "d MMM HH:mm"
        return [Preset(id: "day", label: "Last 24 hours against the 24 before"),
                Preset(id: "week", label: "Last 7 days against the 7 before")]
            + markers.reversed().prefix(20).map { Preset(id: "marker:" + $0.id, label: "Since \"\($0.note)\" (\(formatter.string(from: $0.time)))") }
    }

    /// Markers that apply to a server: its own and the machine-wide ones.
    static func markers(_ markers: [ChangeMarker], server: String?) -> [ChangeMarker] {
        guard let server else { return markers }
        return markers.filter { $0.server == nil || $0.server == server }
    }

    /// Models by how many requests used them.
    static func models(_ rows: [LoggedRequest]) -> [String] {
        var counts: [String: Int] = [:]
        for row in rows where !row.model.isEmpty { counts[row.model, default: 0] += 1 }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
    }

    static func chart(rows all: [LoggedRequest], history: MachineHistory?, machine: String?, markers: [ChangeMarker],
                      server: String?, model: String?, days: Double, now: Date = Date()) -> Chart {
        let days = min(max(days, 1), 90)
        let seconds = bucketSeconds(days: days)
        let from = now.addingTimeInterval(-days * 86_400)
        let span = all.filter { $0.time >= from.timeIntervalSince1970 && (server == nil || $0.server == server) }
        let counted = rows(span, server: server, model: model)
        let sameModel = model == nil ? span : span.filter { $0.model == model }
        return Chart(days: days, bucketSeconds: seconds, server: server, model: model, models: models(span), machine: machine,
                     buckets: buckets(counted, history: history, from: from, to: now, seconds: seconds),
                     markers: self.markers(markers, server: server).filter { $0.time >= from },
                     counted: counted.count, leftOut: sameModel.count - counted.count)
    }

    static func compareAnswer(rows all: [LoggedRequest], markers: [ChangeMarker], server: String?, model: String?,
                              preset: String, custom: ((Date, Date), (Date, Date))? = nil, now: Date = Date()) -> CompareAnswer {
        let markers = self.markers(markers, server: server)
        var used = custom == nil ? preset : "custom"
        var pair = custom ?? spans(preset, markers: markers, now: now)
        if pair == nil {
            used = "week"
            pair = spans("week", markers: [], now: now)
        }
        let (a, b) = pair!
        return CompareAnswer(preset: used, presets: presets(markers), server: server, model: model,
                             comparison: compare(rows(all, server: server, model: model), a: a, b: b, markers: markers))
    }
}

/// Where the history chart finds a page's requests, the machine's history beside them, and the markers.
@MainActor
enum PhaseHistorySource {
    /// The machine's one-a-minute history for a page's scope and server, with its name: this machine's own, a
    /// connected machine's, or nothing when the server runs on a machine whose history isn't here.
    static func machine(_ scope: MachineScope, server: String?) -> (history: MachineHistory?, name: String?) {
        let fleet = FleetStore.shared
        let here = (MachineMonitor.shared.history, Optional(StatusReport.machineName))
        switch fleet.resolved(scope) {
        case .here: return here
        case .machine(let address):
            let name = fleet.peers.first { $0.address == address }?.report?.host ?? address
            return (fleet.machineHistories[address], fleet.machineHistories[address] == nil ? nil : name)
        case .all:
            guard let server else { return here }
            let host = DigDeeper.host(of: server)
            if OMLX.isLoopback(host) || host == StatusReport.machineName || host == StatusReport.machineName + ".local" { return here }
            guard let peer = fleet.peers.first(where: { DigDeeper.host(of: $0.address) == host || $0.report?.host == host })
                    ?? fleet.peer(serving: server),
                  let history = fleet.machineHistories[peer.address] else { return (nil, nil) }
            return (history, peer.report?.host ?? peer.address)
        }
    }

    static func chart(_ scope: MachineScope, server: String?, model: String?, days: Double) -> PhaseHistory.Chart {
        let machine = machine(scope, server: server)
        let since = Date().timeIntervalSince1970 - min(max(days, 1), 90) * 86_400
        return PhaseHistory.chart(rows: FleetStore.shared.requests(scope, since: since), history: machine.history, machine: machine.name,
                                  markers: MarkerStore.shared.markers(scope), server: server, model: model, days: days)
    }

    static func compare(_ scope: MachineScope, server: String?, model: String?, preset: String,
                        custom: ((Date, Date), (Date, Date))? = nil) -> PhaseHistory.CompareAnswer {
        let markers = MarkerStore.shared.markers(scope)
        // No further back than the earlier of the two stretches compared.
        let pair = custom ?? PhaseHistory.spans(preset, markers: PhaseHistory.markers(markers, server: server))
            ?? PhaseHistory.spans("week", markers: [])
        let since = pair.map { min($0.0.0, $0.1.0).timeIntervalSince1970 } ?? 0
        return PhaseHistory.compareAnswer(rows: FleetStore.shared.requests(scope, since: since), markers: markers,
                                          server: server, model: model, preset: preset, custom: custom)
    }
}

// MARK: Shown from the background service

extension MarkerStore: MirroredStore {
    struct Mirror: Codable { var markers: [ChangeMarker] }

    func mirror(since: Double?) -> Mirror { Mirror(markers: markers) }

    func adopt(_ mirror: Mirror) -> Double? {
        if markers != mirror.markers { markers = mirror.markers }
        return nil
    }
}
