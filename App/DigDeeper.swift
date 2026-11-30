import Foundation

/// "Dig Deeper": one request laid out as a timeline beside what the machine was doing, and a diagnosis that says
/// where its extra seconds went. Each cause claims the seconds it can account for and shows the figures it rests
/// on, with how they were obtained (`Evidence`). Seconds no cause accounts for stay unexplained; what was checked
/// and cleared is listed, and so is what nothing reports.
enum DigDeeper {
    /// Earlier requests of the same model on the same server that the usual speeds are worked out from.
    static let baselineDays = 7.0
    static let fewBaseline = 5
    /// A request at least `slowSeconds`, and `slowShare` of its expected time, over that time counts as slow.
    static let slowShare = 0.25
    static let slowSeconds = 1.0

    // MARK: Input and answer

    struct Input {
        /// The request to diagnose.
        var row: LoggedRequest
        /// Every request kept for the request's machine, its own included, for the usual speeds and for the
        /// requests that ran at the same time.
        var rows: [LoggedRequest]
        /// The machine's history, or nil where Tokenmeter has none for the machine the server runs on.
        var history: MachineHistory?
        var machineName: String?
    }

    /// The figures a cause, a check or a gap rests on, said in a sentence.
    struct Cause: Codable, Equatable, Identifiable {
        /// "size", "queue", "load", "cache", "heat", "memory", "busy", "shared", "neighbour".
        var kind: String
        var title: String
        /// Seconds of the extra time it accounts for.
        var seconds: Double
        var evidence: Evidence
        var detail: String
        /// The phase it took its seconds from: "queue", "load", "prefill", "decode" or "size".
        var phase: String
        var id: String { kind + ":" + phase }

        /// What ranks it: seconds, weighed down for weaker evidence, so a measured cause outranks a guess of the
        /// same size.
        var weight: Double {
            switch evidence {
            case .measured, .timed: return seconds
            case .averaged, .calculated: return seconds * 0.8
            case .declared, .inferred: return seconds * 0.6
            case .unknown: return 0
            }
        }
    }

    struct Note: Codable, Equatable, Identifiable {
        var kind: String
        var title: String
        var detail: String
        var id: String { kind }
    }

    /// One minute (or one refresh) of the machine around the request.
    struct Lane: Codable, Equatable {
        var time: Date
        var pressure: Double?
        var swap: Double?
        var throttled: Double?
        var otherCPU: Double?
        var cpuTemp: Double?
        var gpuTemp: Double?
        var watts: Double?
        var memory: Double?
    }

    /// Another request that ran while this one did.
    struct Neighbour: Codable, Equatable {
        var start: Date
        var end: Date
        var server: String
        var model: String
        var sameServer: Bool
    }

    /// The usual figures of the model on that server.
    struct Typical: Codable, Equatable {
        var requests = 0
        /// Prompt tokens read per second (uncached) and tokens written per second, in the middle request.
        var readSpeed: Double?
        var writeSpeed: Double?
        /// Seconds waiting in the queue, and the whole request, in the middle request.
        var queue: Double?
        var total: Double?
        /// The middle request's new prompt tokens and tokens written.
        var newPrompt: Int?
        var output: Int?
        /// Share of prompt tokens the cache held.
        var cacheShare: Double?
    }

    struct Report: Codable, Equatable {
        var id: String
        var time: Date
        var server: String
        var engine: String
        var model: String
        var client: String?
        var session: String?
        var requests: Int
        var prompt: Int
        var cached: Int
        var output: Int
        var trace: RequestTrace
        var typical: Typical
        /// What this request would have taken at the usual speeds, phase by phase.
        var expectedPrefill: Double?
        var expectedDecode: Double?
        var expectedTotal: Double?
        /// Seconds over a typical request of this model, and how many of those no cause accounts for.
        var extra: Double?
        var unexplained: Double?
        var causes: [Cause]
        var ruledOut: [Note]
        var cantTell: [Note]
        var machine: String?
        var lanes: [Lane]
        var neighbours: [Neighbour]
        /// One sentence that leads the page.
        var headline: String
        /// The answer's heartbeat as the Engine Proxy saw it pass, when it went through one (proxy-observed).
        var stream: StreamBeat?
        /// The same in one line, for the page.
        var streamNote: String?
    }

    /// One request in the list to pick from.
    struct Slow: Codable, Equatable, Identifiable {
        var id: String
        var time: Date
        var server: String
        var model: String
        var total: Double
        var expected: Double?
        var extra: Double?
        var slow: Bool
        var evidence: Evidence
        var prompt: Int
        var output: Int
    }

    // MARK: Picking

    /// Names a row: its server and finish time, which no two rows share.
    static func id(of row: LoggedRequest) -> String { row.server + "@" + String(format: "%.3f", row.time) }

    static func row(_ id: String, in rows: [LoggedRequest]) -> LoggedRequest? {
        rows.last { Self.id(of: $0) == id }
    }

    /// The host of a server key such as "localhost:8080" or "[::1]:8080".
    static func host(of server: String) -> String {
        guard let colon = server.lastIndex(of: ":") else { return server }
        return String(server[..<colon]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    }

    /// The requests since `since`, slowest against their expected time first, at most `limit`. With `matching`,
    /// only the ones whose model, server or finish date has every word typed (see `matches`).
    static func slowest(_ rows: [LoggedRequest], since: Date, now: Date = Date(), matching search: String = "", limit: Int = 12) -> [Slow] {
        let start = since.timeIntervalSince1970
        let baselines = BaselineCache(rows: rows)
        var found: [Slow] = []
        for row in rows where row.time >= start && row.time <= now.timeIntervalSince1970 + 60 && row.requests == 1 {
            let trace = row.trace
            guard let total = trace.total.seconds ?? phaseSum(trace), total > 0 else { continue }
            let typical = baselines.typical(for: row)
            let expected = expectedTotal(row, typical: typical)
            let extra = expected.map { total - $0 }
            let slow = expected.map { total - $0 >= max(slowSeconds, $0 * slowShare) } ?? false
            found.append(Slow(id: id(of: row), time: row.date, server: row.server, model: row.model, total: total,
                              expected: expected, extra: extra, slow: slow, evidence: trace.evidence,
                              prompt: row.prompt, output: row.output))
        }
        // Slow ones first by their extra seconds, then the rest by their whole time.
        found.sort { a, b in
            if a.slow != b.slow { return a.slow }
            return (a.extra ?? a.total - 1e9, a.total) > (b.extra ?? b.total - 1e9, b.total)
        }
        let words = searchWords(search)
        if !words.isEmpty { found = found.filter { matches($0, words: words, now: now) } }
        return Array(found.prefix(limit))
    }

    // MARK: Searching and sorting the list

    /// The words of a search, lowercased; "16 Nov 21:50" is three words, each of which must match.
    static func searchWords(_ search: String) -> [String] {
        search.lowercased().split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
    }

    /// Whether every word typed finds the row: by its model or server, or by its finish date written as
    /// "16 nov", "nov 16", "2026-11-16", "16/11", "11/16", "16.11.", "monday", "mon", "today" or "yesterday", or
    /// its time ("21:50"). A word of digits alone matches a whole number, so "16" finds the 16th, not "fp16"
    /// or 21:16; a word with a colon matches the time.
    static func matches(_ row: Slow, search: String, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        matches(row, words: searchWords(search), now: now, calendar: calendar)
    }

    static func matches(_ row: Slow, words: [String], now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard !words.isEmpty else { return true }
        let found = searchText(row, now: now, calendar: calendar)
        return words.allSatisfy { word in
            if word.contains(":") { return found.time.hasPrefix(word) || found.time.hasPrefix("0" + word) }
            if word.allSatisfy(\.isNumber) { return found.numbers.contains(word) || found.numbers.contains(String(Int(word) ?? -1)) }
            return found.text.contains(word)
        }
    }

    private static let monthNames = ["january", "february", "march", "april", "may", "june", "july", "august",
                                     "september", "october", "november", "december"]
    private static let dayNames = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

    /// What a row can be found by: its words lowercased (one part per line, so no word spans two parts), the whole
    /// numbers in its model, server and date, and its time as "hh:mm:ss".
    static func searchText(_ row: Slow, now: Date = Date(), calendar: Calendar = .current) -> (text: String, numbers: Set<String>, time: String) {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: row.time)
        let year = c.year ?? 0, month = c.month ?? 1, day = c.day ?? 1
        let monthName = monthNames[max(0, min(11, month - 1))], dayName = dayNames[max(0, min(6, (c.weekday ?? 1) - 1))]
        func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        let names = [row.model.lowercased(), row.server.lowercased()]
        var dates = ["\(day) \(monthName) \(year)", "\(monthName) \(day) \(year)",
                     "\(day) \(monthName.prefix(3))", "\(monthName.prefix(3)) \(day)",
                     "\(year)-\(two(month))-\(two(day))", "\(day)/\(month) \(two(day))/\(two(month))",
                     "\(month)/\(day) \(two(month))/\(two(day))", "\(day).\(month). \(two(day)).\(two(month)).", dayName]
        if calendar.isDate(row.time, inSameDayAs: now) { dates.append("today") }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(row.time, inSameDayAs: yesterday) {
            dates.append("yesterday")
        }
        // Whole numbers: runs of digits with no letter or digit on either side.
        var numbers = Set<String>()
        for part in names + [String(day), String(month), String(year)] {
            let characters = Array(part)
            var i = 0
            while i < characters.count {
                guard characters[i].isNumber else { i += 1; continue }
                var j = i
                while j < characters.count, characters[j].isNumber { j += 1 }
                let alone = (i == 0 || !characters[i - 1].isLetter) && (j == characters.count || !characters[j].isLetter)
                if alone { numbers.insert(String(characters[i..<j])) }
                i = j
            }
        }
        let time = "\(two(c.hour ?? 0)):\(two(c.minute ?? 0)):\(two(c.second ?? 0))"
        return ((names + dates).joined(separator: "\n"), numbers, time)
    }

    /// A column of the list that it can be sorted by.
    enum SortColumn: String, CaseIterable, Codable {
        case finished, model, size, took, over, timings

        /// Which way a first click sorts: newest, biggest and slowest first; models from A.
        var startsAscending: Bool { self == .model }
    }

    /// How sure each grade of timing is, best first, for sorting by it.
    private static let evidenceRank: [Evidence] = [.measured, .timed, .averaged, .inferred, .unknown]

    /// The list sorted by a column, ties kept in their slowest-first order.
    static func sorted(_ list: [Slow], by column: SortColumn, ascending: Bool) -> [Slow] {
        func before(_ a: Slow, _ b: Slow) -> Bool? {
            switch column {
            case .finished: return a.time == b.time ? nil : a.time < b.time
            case .model:
                let order = a.model.localizedCaseInsensitiveCompare(b.model)
                return order == .orderedSame ? nil : order == .orderedAscending
            case .size:
                if a.prompt != b.prompt { return a.prompt < b.prompt }
                return a.output == b.output ? nil : a.output < b.output
            case .took: return a.total == b.total ? nil : a.total < b.total
            case .over:
                // A request with no usual time to compare against sorts below every one that has one.
                let x = a.extra ?? -.infinity, y = b.extra ?? -.infinity
                return x == y ? nil : x < y
            case .timings:
                let x = evidenceRank.firstIndex(of: a.evidence) ?? 9, y = evidenceRank.firstIndex(of: b.evidence) ?? 9
                return x == y ? nil : x < y
            }
        }
        return list.enumerated().sorted { a, b in
            guard let first = before(a.element, b.element) else { return a.offset < b.offset }
            return first == ascending
        }.map(\.element)
    }

    private static func phaseSum(_ trace: RequestTrace) -> Double? {
        let parts = [trace.queue, trace.load, trace.prefill, trace.decode].compactMap(\.seconds)
        return parts.isEmpty ? nil : parts.reduce(0, +)
    }

    /// The usual figures are worked out once per server and model when listing many requests.
    private final class BaselineCache {
        let rows: [LoggedRequest]
        var cache: [String: Typical] = [:]
        init(rows: [LoggedRequest]) { self.rows = rows }
        func typical(for row: LoggedRequest) -> Typical {
            // Within a list, a day's difference in the baseline window doesn't change the usual speed much.
            let key = row.server + "|" + row.model + "|" + String(Int(row.time / 86_400))
            if let known = cache[key] { return known }
            let found = DigDeeper.typical(for: row, in: rows)
            cache[key] = found
            return found
        }
    }

    // MARK: The usual

    /// The model's usual figures on that server over the week before the request, from requests with their own
    /// timings (the request itself left out).
    static func typical(for row: LoggedRequest, in rows: [LoggedRequest]) -> Typical {
        let earliest = row.time - baselineDays * 86_400
        let earlier = rows.filter {
            $0.server == row.server && $0.model == row.model && $0.ownFigures && $0.time >= earliest && $0.time <= row.time + 3600
                && $0 != row
        }
        var typical = Typical(requests: earlier.count)
        let reads = earlier.filter { $0.prompt - $0.cached >= 32 }.compactMap(\.readSpeed)
        let writes = earlier.filter { $0.output >= 8 }.compactMap(\.writeSpeed)
        let traces = earlier.map(\.trace)
        if reads.count >= fewBaseline { typical.readSpeed = Stats.percentile(reads, 0.5) }
        if writes.count >= fewBaseline { typical.writeSpeed = Stats.percentile(writes, 0.5) }
        let queues = traces.filter { $0.queue.evidence <= .inferred }.compactMap(\.queue.seconds)
        if queues.count >= fewBaseline { typical.queue = Stats.percentile(queues, 0.5) }
        let totals = traces.filter { $0.total.evidence <= .timed }.compactMap(\.total.seconds)
        if totals.count >= fewBaseline { typical.total = Stats.percentile(totals, 0.5) }
        if earlier.count >= fewBaseline {
            typical.newPrompt = Stats.percentile(earlier.map { Double($0.prompt - $0.cached) }, 0.5).map { Int($0.rounded()) }
            typical.output = Stats.percentile(earlier.map { Double($0.output) }, 0.5).map { Int($0.rounded()) }
            let prompt = earlier.map(\.prompt).reduce(0, +)
            if prompt > 0 { typical.cacheShare = Double(earlier.map(\.cached).reduce(0, +)) / Double(prompt) }
        }
        return typical
    }

    /// What a request of this size would take at the usual speeds: the usual queue, reading its new prompt
    /// tokens and writing its reply.
    static func expectedTotal(_ row: LoggedRequest, typical: Typical) -> Double? {
        guard let read = typical.readSpeed, let write = typical.writeSpeed, read > 0, write > 0 else { return nil }
        return (typical.queue ?? 0) + Double(max(0, row.prompt - row.cached)) / read + Double(row.output) / write
            + (row.trace.load.seconds ?? 0)
    }

    // MARK: Diagnosis

    static func diagnose(_ input: Input) -> Report {
        let row = input.row
        let trace = row.trace
        let typical = typical(for: row, in: input.rows)
        let newTokens = max(0, row.prompt - row.cached)
        let start = trace.start ?? row.date.addingTimeInterval(-(phaseSum(trace) ?? 0))
        let prefillEnd = start.addingTimeInterval((trace.queue.seconds ?? 0) + (trace.load.seconds ?? 0) + (trace.prefill.seconds ?? 0))

        var report = Report(id: id(of: row), time: row.date, server: row.server, engine: row.engine, model: row.model,
                            client: row.client, session: row.session, requests: row.requests, prompt: row.prompt,
                            cached: row.cached, output: row.output, trace: trace, typical: typical, causes: [],
                            ruledOut: [], cantTell: [], machine: input.machineName, lanes: [], neighbours: [], headline: "",
                            stream: row.stream, streamNote: row.stream?.note)

        // Who else was working: requests whose span overlaps this one's, on this machine.
        report.neighbours = neighbours(of: row, start: start, in: input.rows)
        // The machine around the request.
        report.lanes = lanes(input.history, from: start.addingTimeInterval(-120), to: row.date.addingTimeInterval(60))

        let read = typical.readSpeed, write = typical.writeSpeed
        if let read, read > 0 { report.expectedPrefill = Double(newTokens) / read }
        if let write, write > 0 { report.expectedDecode = Double(row.output) / write }
        report.expectedTotal = expectedTotal(row, typical: typical)

        var causes: [Cause] = []
        var ruledOut: [Note] = []
        var cantTell: [Note] = []

        // The cache: a later turn of the same conversation should find the earlier turn's prompt cached.
        var missedTokens = 0
        if let previous = previousTurn(of: row, in: input.rows) {
            let reusable = min(previous.prompt, row.prompt)
            if row.cached < reusable / 2, reusable - row.cached >= 256 {
                missedTokens = reusable - row.cached
                let seconds = read.map { Double(missedTokens) / $0 }
                let grade: Evidence = row.session != nil ? .measured : .inferred
                causes.append(Cause(
                    kind: "cache", title: "The prompt cache missed",
                    seconds: seconds ?? 0, evidence: grade,
                    detail: "The turn before (\(clock(previous.date))) sent \(tokens(previous.prompt)) prompt tokens, but only \(tokens(row.cached)) of this one's \(tokens(row.prompt)) came from the cache, so \(tokens(missedTokens)) were read again"
                        + (seconds.map { String(format: ", about %@ at this model's usual %@ tok/s.", duration($0), number(read ?? 0)) } ?? ".")
                        + (row.session == nil ? " Matched to the turn before by server, model and time, as no session was reported." : ""),
                    phase: "prefill"))
            } else {
                ruledOut.append(Note(kind: "cache", title: "Not the cache",
                                     detail: "\(tokens(row.cached)) of \(tokens(row.prompt)) prompt tokens came from the cache, as expected after the turn before."))
            }
        } else if row.prompt > 0 {
            let share = Double(row.cached) / Double(row.prompt)
            if let usual = typical.cacheShare, usual - share >= 0.4, row.prompt - row.cached >= 256 {
                // No earlier turn to compare with: only the model's usual share of cached tokens.
                missedTokens = Int(Double(row.prompt) * (usual - share))
                let seconds = read.map { Double(missedTokens) / $0 }
                causes.append(Cause(
                    kind: "cache", title: "Less came from the cache than usual",
                    seconds: seconds ?? 0, evidence: .inferred,
                    detail: String(format: "%.0f%% of the prompt came from the cache, against %.0f%% usually for this model.", share * 100, usual * 100),
                    phase: "prefill"))
            }
        }

        // Size: what a bigger request than usual adds at the usual speeds, the cache's share left out.
        if let read, let write, let usualPrompt = typical.newPrompt, let usualOutput = typical.output {
            let mine = Double(max(0, newTokens - missedTokens)) / read + Double(row.output) / write
            let usual = Double(usualPrompt) / read + Double(usualOutput) / write
            if mine - usual >= 0.5 {
                causes.append(Cause(
                    kind: "size", title: "A bigger request than usual",
                    seconds: mine - usual, evidence: .measured,
                    detail: "\(tokens(newTokens - missedTokens)) new prompt tokens and \(tokens(row.output)) written, against \(tokens(usualPrompt)) and \(tokens(usualOutput)) in this model's typical request. At its usual speeds that takes \(duration(mine - usual)) longer.",
                    phase: "size"))
            } else {
                ruledOut.append(Note(kind: "size", title: "Not its size",
                                     detail: "\(tokens(newTokens - missedTokens)) new prompt tokens"
                                         + (missedTokens > 0 ? " (leaving out the \(tokens(missedTokens)) the cache missed)" : "")
                                         + " and \(tokens(row.output)) written, close to or under this model's typical \(tokens(usualPrompt)) and \(tokens(usualOutput))."))
            }
        }

        // Waiting in line.
        if let queue = trace.queue.seconds, trace.queue.isKnown {
            let usual = typical.queue ?? 0
            let sameServer = report.neighbours.filter(\.sameServer).count
            if queue - usual >= 0.3 {
                causes.append(Cause(
                    kind: "queue", title: "Waited in line",
                    seconds: queue - usual, evidence: trace.queue.evidence,
                    detail: "It waited \(duration(queue)) before the engine started on it"
                        + (typical.queue != nil ? ", against \(duration(usual)) usually" : "")
                        + (sameServer > 0 ? ", with \(sameServer) other request\(sameServer == 1 ? "" : "s") on the same server at the time." : ".")
                        + (trace.queue.evidence == .inferred ? " Worked out as the wait for the first token less the prompt time, so it also holds any network delay." : ""),
                    phase: "queue"))
            } else {
                ruledOut.append(Note(kind: "queue", title: "Not the queue", detail: "It waited \(duration(queue)) before the engine started on it."))
            }
        } else {
            cantTell.append(Note(kind: "queue", title: "How long it waited in line",
                                 detail: "\(row.engine) doesn't report a request's wait. Send your apps through Tokenmeter's Engine Proxy (Settings → Engine Proxy) or use an agent reporter to time it."))
        }

        // Loading the model.
        if let load = trace.load.seconds, load >= 0.3 {
            causes.append(Cause(kind: "load", title: "The model had to be loaded", seconds: load, evidence: trace.load.evidence,
                                detail: "Loading \(row.model) took \(duration(load)) before the request could start.", phase: "load"))
        }

        // Reading the prompt and writing the reply slower than usual: what was going on at the time.
        let machine = conditions(report.lanes, from: start, to: row.date, neighbours: report.neighbours, at: (start, row.date))
        var slower: [(phase: String, seconds: Double, evidence: Evidence, window: (Date, Date))] = []
        if let actual = trace.prefill.seconds, let expected = report.expectedPrefill {
            let gap = actual - expected
            if gap >= 0.5 { slower.append(("prefill", gap, trace.prefill.evidence, (start, prefillEnd))) }
        }
        if let actual = trace.decode.seconds, let expected = report.expectedDecode {
            let gap = actual - expected
            if gap >= 0.5 { slower.append(("decode", gap, trace.decode.evidence, (prefillEnd, row.date))) }
        }
        for phase in slower {
            let held = conditions(report.lanes, from: phase.window.0, to: phase.window.1, neighbours: report.neighbours,
                                  at: phase.window).filter(\.held)
            let what = phase.phase == "prefill" ? "Reading the prompt" : "Writing the reply"
            let speed = phase.phase == "prefill"
                ? (trace.prefill.seconds.map { Double(newTokens) / $0 }, read)
                : (trace.decode.seconds.map { Double(row.output) / $0 }, write)
            let speeds = String(format: "%@ ran at %@ tok/s against %@ tok/s usually", what, number(speed.0 ?? 0), number(speed.1 ?? 0))
            // Nothing that was checked held at the time: the seconds stay unexplained.
            if held.isEmpty { continue }
            let share = phase.seconds / Double(held.count)
            for condition in held {
                causes.append(Cause(kind: condition.kind, title: condition.title, seconds: share,
                                    evidence: max(phase.evidence, .inferred),
                                    detail: speeds + (held.count > 1 ? ", shared between \(held.count) things going on at the time. " : ". ") + condition.detail,
                                    phase: phase.phase))
            }
        }
        for condition in machine where !condition.held && condition.checked {
            ruledOut.append(Note(kind: condition.kind, title: condition.clearTitle, detail: condition.detail))
        }

        // What nothing reports.
        if input.history == nil {
            cantTell.append(Note(kind: "machine", title: "What the machine was doing",
                                 detail: "Tokenmeter has no history for the machine \(host(of: row.server)) runs on. Add it on the Mesh page to see its memory, heat and load."))
        } else if report.lanes.isEmpty {
            cantTell.append(Note(kind: "machine", title: "What the machine was doing",
                                 detail: "The machine's history doesn't reach back to \(clock(row.date)). It is kept for \(MachineHistoryLength.days) days (Settings)."))
        }
        if !row.ownFigures {
            cantTell.append(Note(kind: "averaged", title: "This request's own times",
                                 detail: "\(row.engine) reported \(row.requests) requests together, so these times are their averages. The Engine Proxy times each request on its own."))
        }
        if trace.prefill.seconds == nil && trace.decode.seconds == nil {
            cantTell.append(Note(kind: "phases", title: "How long reading and writing took",
                                 detail: "\(row.engine) gives no prompt or reply time for this request."))
        }
        if typical.readSpeed == nil || typical.writeSpeed == nil {
            cantTell.append(Note(kind: "baseline", title: "This model's usual speed",
                                 detail: "Only \(typical.requests) earlier request\(typical.requests == 1 ? "" : "s") of \(row.model) on this server in the last week had their own timings; \(fewBaseline) are needed."))
        }

        // The extra time, against a typical request of this model.
        let total = trace.total.seconds ?? phaseSum(trace)
        var claimed = 0.0
        if let total, let usual = typical.total ?? usualTotal(typical) {
            let extra = total - usual
            report.extra = extra
            causes = causes.filter { $0.seconds > 0.05 }
            claimed = causes.map(\.seconds).reduce(0, +)
            // Causes may claim a little more than the extra time (each is worked out on its own); they are shown
            // as worked out, and nothing is left unexplained.
            report.unexplained = max(0, extra - claimed)
        } else {
            causes = causes.filter { $0.seconds > 0.05 }
        }
        report.causes = causes.sorted { $0.weight > $1.weight }
        report.ruledOut = ruledOut
        report.cantTell = cantTell
        report.headline = headline(report, total: total)
        return report
    }

    // MARK: Pieces

    /// A typical request's time at the usual speeds, where the whole request isn't timed often enough.
    private static func usualTotal(_ typical: Typical) -> Double? {
        guard let read = typical.readSpeed, let write = typical.writeSpeed, read > 0, write > 0 else { return nil }
        let reading: Double = Double(typical.newPrompt ?? 0) / read
        let writing: Double = Double(typical.output ?? 0) / write
        return (typical.queue ?? 0) + reading + writing
    }

    /// The turn before this one in the same conversation: the same session, or (when none was reported) the
    /// same server and model a few minutes earlier.
    static func previousTurn(of row: LoggedRequest, in rows: [LoggedRequest]) -> LoggedRequest? {
        let earlier = rows.filter { $0.server == row.server && $0.time < row.time && row.time - $0.time <= 600 && $0.requests == 1 }
        if let session = row.session {
            return earlier.filter { $0.session == session }.max { $0.time < $1.time }
        }
        guard row.ownFigures else { return nil }
        // Without a session, only a prompt that grows from the one before reads as the next turn.
        return earlier.filter { $0.model == row.model && $0.session == nil && $0.prompt <= row.prompt && $0.prompt * 2 >= row.prompt }
            .max { $0.time < $1.time }
    }

    static func neighbours(of row: LoggedRequest, start: Date, in rows: [LoggedRequest]) -> [Neighbour] {
        let from = start.timeIntervalSince1970, to = row.time
        var found: [Neighbour] = []
        for other in rows where other != row && other.time >= from && other.time <= to + 3600 {
            let trace = other.trace
            guard let span = trace.total.seconds ?? phaseSum(trace) else { continue }
            let otherStart = other.time - span
            guard otherStart < to, other.time > from else { continue }
            found.append(Neighbour(start: Date(timeIntervalSince1970: otherStart), end: other.date, server: other.server,
                                   model: other.model, sameServer: other.server == row.server))
            if found.count >= 50 { break }
        }
        return found
    }

    static func lanes(_ history: MachineHistory?, from: Date, to: Date) -> [Lane] {
        guard let history else { return [] }
        // Every refresh where the request is still within the last five minutes, else a point a minute.
        let fine = history.recent.filter { $0.time >= from && $0.time <= to }
        let points = fine.count >= 3 ? fine : history.minutes.filter { $0.time >= from.addingTimeInterval(-60) && $0.time <= to }
        return points.map {
            Lane(time: $0.time, pressure: $0.pressure, swap: $0.swap, throttled: $0.throttled, otherCPU: $0.otherCPU,
                 cpuTemp: $0.cpuTemp, gpuTemp: $0.gpuTemp, watts: $0.watts, memory: $0.memory)
        }
    }

    struct Condition {
        var kind: String
        var title: String
        var clearTitle: String
        var held: Bool
        /// Whether there were figures to check it with.
        var checked: Bool
        var detail: String
    }

    /// What the machine was doing between two moments: heat, memory, other programs, other requests.
    static func conditions(_ lanes: [Lane], from: Date, to: Date, neighbours: [Neighbour], at window: (Date, Date)) -> [Condition] {
        // A minute's point covers the minute after it.
        let inside = lanes.filter { $0.time >= from.addingTimeInterval(-60) && $0.time <= to }
        func mean(_ value: (Lane) -> Double?) -> Double? {
            let values = inside.compactMap(value)
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        func peak(_ value: (Lane) -> Double?) -> Double? { inside.compactMap(value).max() }
        var found: [Condition] = []

        let throttled = mean(\.throttled), temp = peak(\.cpuTemp), gpuTemp = peak(\.gpuTemp)
        var temps: [String] = []
        if let temp { temps.append(String(format: "CPU %.0f °C", temp)) }
        if let gpuTemp { temps.append(String(format: "GPU %.0f °C", gpuTemp)) }
        let heat = temps.isEmpty ? "" : temps.joined(separator: ", ")
        if let throttled {
            let held = throttled >= 0.2
            found.append(Condition(kind: "heat", title: "The machine was slowing down to cool off", clearTitle: "Not heat", held: held,
                                   checked: true,
                                   detail: held ? String(format: "It was throttling %.0f%% of the time%@.", throttled * 100, heat.isEmpty ? "" : " (" + heat + ")")
                                       : "No throttling" + (heat.isEmpty ? "." : ": " + heat + ".")))
        } else if !heat.isEmpty {
            let hot = (temp ?? 0) >= AlertRules.hotCPU || (gpuTemp ?? 0) >= AlertRules.hotGPU
            found.append(Condition(kind: "heat", title: "The machine was running hot", clearTitle: "Not heat", held: hot, checked: true,
                                   detail: heat + "."))
        }

        let pressure = peak(\.pressure)
        let swaps = inside.compactMap(\.swap)
        let swapGrew = (swaps.last ?? 0) - (swaps.first ?? 0)
        if pressure != nil || !swaps.isEmpty {
            let held = (pressure ?? 0) >= 2 || swapGrew >= 0.5
            var parts: [String] = []
            if let pressure { parts.append(pressure >= 4 ? "memory pressure critical" : pressure >= 2 ? "memory pressure elevated" : "memory pressure normal") }
            if let last = swaps.last { parts.append(String(format: "%.1f GB swapped", last) + (swapGrew >= 0.1 ? String(format: " (up %.1f GB)", swapGrew) : "")) }
            found.append(Condition(kind: "memory", title: "Memory was short", clearTitle: "Not memory", held: held, checked: true,
                                   detail: parts.joined(separator: ", ").capitalizedFirst + "."))
        }

        if let other = mean(\.otherCPU) {
            let held = other >= 40
            found.append(Condition(kind: "busy", title: "Other programs were using the processor", clearTitle: "Not other programs",
                                   held: held, checked: true,
                                   detail: String(format: "Programs other than the inference servers used %.0f%% of the processor.", other)))
        }

        let during = neighbours.filter { $0.start < window.1 && $0.end > window.0 }
        let same = during.filter(\.sameServer).count, other = during.count - same
        if same > 0 {
            found.append(Condition(kind: "shared", title: "It shared the server with other requests", clearTitle: "", held: true, checked: true,
                                   detail: "\(same) other request\(same == 1 ? " was" : "s were") being answered by the same server at the time."))
        }
        if other > 0 {
            found.append(Condition(kind: "neighbour", title: "Another server on the machine was working", clearTitle: "", held: true, checked: true,
                                   detail: "\(other) request\(other == 1 ? " was" : "s were") running on other servers of this machine."))
        }
        if same == 0 && other == 0 {
            found.append(Condition(kind: "alone", title: "", clearTitle: "Not other requests", held: false, checked: true,
                                   detail: "No other request Tokenmeter logged was running at the same time."))
        }
        return found
    }

    private static func headline(_ report: Report, total: Double?) -> String {
        guard let total else { return "Tokenmeter has no timing for this request's whole run." }
        var text = "Took \(duration(total))"
        if let extra = report.extra {
            let usual = total - extra
            text += extra >= 0.1 ? " against \(duration(usual)) for a typical request of this model" : ", no longer than a typical request of this model"
        }
        if let top = report.causes.first, let extra = report.extra, extra >= 0.1 {
            text += ". Most of the extra \(duration(extra)): " + top.title.lowercasedFirst + " (\(duration(top.seconds)), \(top.evidence.label.lowercased()))"
        } else if (report.extra ?? 0) >= 0.5 {
            text += ". Nothing Tokenmeter checked accounts for it"
        }
        return text + "."
    }

    // MARK: Words

    static func duration(_ seconds: Double) -> String {
        if seconds < 1 { return String(format: "%.0f ms", seconds * 1000) }
        if seconds < 60 { return String(format: seconds < 10 ? "%.1f s" : "%.0f s", seconds) }
        return String(format: "%.0f min %.0f s", (seconds / 60).rounded(.down), seconds.truncatingRemainder(dividingBy: 60))
    }

    static func tokens(_ count: Int) -> String {
        Formatters.lock.lock(); defer { Formatters.lock.unlock() }
        return Formatters.tokens.string(from: NSNumber(value: count)) ?? String(count)
    }

    static func number(_ value: Double) -> String { value >= 100 ? String(format: "%.0f", value) : String(format: "%.1f", value) }

    static func clock(_ date: Date) -> String {
        Formatters.lock.lock(); defer { Formatters.lock.unlock() }
        return Formatters.clock.string(from: date)
    }

    /// Made once: a formatter takes far longer to make than to use, and the Sessions list tells thousands of
    /// times and counts at a time. Used under the lock, since the service tells sessions on several threads.
    private enum Formatters {
        static let lock = NSLock()
        static let clock: DateFormatter = {
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm:ss"
            return formatter
        }()
        static let tokens: NumberFormatter = {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.locale = Locale(identifier: "en_US")
            return formatter
        }()
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

/// Where Dig Deeper finds a machine's requests and history: this machine's own, or a machine added under Other
/// Machines (its shared request log, and its history fetched with its status).
@MainActor
enum DigDeeperSource {
    /// The requests to pick from for a machine's page: "here" or a machine's address.
    static func rows(_ machine: String, since: Double = 0) -> [LoggedRequest] {
        machine == "here" ? RequestLogStore.shared.rows(since: since) : FleetStore.shared.requests(.machine(machine), since: since)
    }

    /// How far back a request's diagnosis reads: the days its usual speed is taken from, before it (its id ends in
    /// when it finished).
    static func since(id: String) -> Double {
        guard let time = id.split(separator: "@").last.flatMap({ Double($0) }) else { return 0 }
        return time - (DigDeeper.baselineDays + 1) * 86_400
    }

    /// How far back the list of the last `days` reads: each request's usual speed is taken from the days before it.
    static func since(days: Double, now: Date = Date()) -> Double {
        now.timeIntervalSince1970 - (days + DigDeeper.baselineDays + 1) * 86_400
    }

    /// The diagnosis of one request, with the history of the machine its server runs on.
    static func report(machine: String, id: String) -> DigDeeper.Report? {
        let all = rows(machine, since: since(id: id))
        guard let row = DigDeeper.row(id, in: all) else { return nil }
        let fleet = FleetStore.shared
        if machine != "here" {
            let name = fleet.peers.first { $0.address == machine }?.report?.host ?? machine
            return DigDeeper.diagnose(.init(row: row, rows: all, history: fleet.machineHistories[machine], machineName: name))
        }
        let host = DigDeeper.host(of: row.server)
        if OMLX.isLoopback(host) || host == StatusReport.machineName {
            let local = all.filter { let h = DigDeeper.host(of: $0.server); return OMLX.isLoopback(h) || h == StatusReport.machineName }
            return DigDeeper.diagnose(.init(row: row, rows: local, history: MachineMonitor.shared.history, machineName: StatusReport.machineName))
        }
        // A server on another machine this one watches: that machine's history, if it was added.
        let peer = fleet.peers.first { DigDeeper.host(of: $0.address) == host || $0.report?.host == host }
        let sameHost = all.filter { DigDeeper.host(of: $0.server) == host }
        return DigDeeper.diagnose(.init(row: row, rows: sameHost, history: peer.flatMap { fleet.machineHistories[$0.address] },
                                        machineName: peer?.report?.host ?? host))
    }

    static func slowest(machine: String, days: Double, matching search: String = "") -> [DigDeeper.Slow] {
        DigDeeper.slowest(rows(machine, since: since(days: days)), since: Date().addingTimeInterval(-days * 86_400), matching: search,
                          limit: search.isEmpty ? 12 : 50)
    }
}
