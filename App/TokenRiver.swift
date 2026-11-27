import Foundation

/// The Monitor's Token river: the Throughput Over Time chart as stacked bands instead of lines. Tokens written
/// a second stack above the axis; tokens read a second stack below it, new prompt tokens and cached ones in their
/// own shades. Bands are grouped by server, machine, model or agent.
///
/// Built from figures Tokenmeter already reads: each sample's generation speed per server, and the prompt and
/// cached counters the servers report (turned into rates between samples). Agents come from the request log, so
/// only requests that name their client (through the Engine Proxy or an agent report) can be named; the rest of
/// the flow is "Not named". Nothing here asks a server anything.
enum TokenRiver {
    enum Grouping: String, CaseIterable, Codable {
        case server, machine, model, agent

        var title: String {
            switch self {
            case .server: return "Server"
            case .machine: return "Machine"
            case .model: return "Model"
            case .agent: return "Agent"
            }
        }
    }

    struct Band: Codable, Equatable {
        /// What the band stands for: a series key, a machine, a model or an agent name.
        var key: String
        var name: String
        /// The card's place, for its colour, when the river is grouped by server.
        var place: String?
        /// Tokens written a second, one value per time.
        var output: [Double]
        /// New prompt tokens read a second (not from the cache).
        var input: [Double]
        /// Prompt tokens taken from the cache a second.
        var cached: [Double]
    }

    /// A moment the flow jumped well above its usual level.
    struct Surge: Codable, Equatable {
        var time: Double
        /// How many times the usual level (the median of the ten minutes before).
        var ratio: Double
        /// The tokens a second then, written plus read.
        var total: Double
    }

    struct River: Codable, Equatable {
        var by: String
        /// Seconds since 1970, oldest first.
        var times: [Double]
        var bands: [Band]
        var surges: [Surge]
        /// The tallest stack above and below the axis, for the scales.
        var peakOutput: Double
        var peakInput: Double
        /// Whether any server reports prompt counters, so the lower half means something.
        var inputKnown: Bool
        /// Nothing flowed in the last two samples: a reader can stop redrawing.
        var quiet: Bool
    }

    static let notNamed = "Not named"
    static let other = "Other"
    /// Bands beyond this many fold into "Other", so the legend stays readable.
    static let bandLimit = 7
    /// A surge is the flow at least this many times its usual level...
    static let surgeRatio = 3.0
    /// ...measured against at least this many tokens a second, so a quiet machine waking up isn't one.
    static let surgeFloor = 20.0
    /// How far back the usual level is taken.
    static let surgeWindow: TimeInterval = 600

    /// The river for these samples. `series` names each sample key; `requests` are the logged requests, read for
    /// agent names; `only` keeps just those sample keys (one picked server).
    static func build(samples: [EngineMonitor.Sample], series: [String: EngineMonitor.Series], requests: [LoggedRequest],
                      by grouping: Grouping, only: Set<String>? = nil, here: String = StatusReport.machineName) -> River {
        let times = samples.map { $0.time.timeIntervalSince1970 }
        let count = samples.count
        func keep(_ key: String) -> Bool { only?.contains(key) ?? true }

        // Per sample key: its three flows over time.
        var flows: [String: (output: [Double], input: [Double], cached: [Double])] = [:]
        var inputKnown = false
        for (index, sample) in samples.enumerated() {
            var keys = Set(sample.throughput.keys)
            keys.formUnion(Array(sample.input?.keys ?? [String: Double]().keys))
            keys.formUnion(Array(sample.cached?.keys ?? [String: Double]().keys))
            for key in keys where keep(key) {
                var flow = flows[key] ?? (Array(repeating: 0, count: count), Array(repeating: 0, count: count), Array(repeating: 0, count: count))
                flow.output[index] = clean(sample.throughput[key])
                if let input = sample.input?[key] { flow.input[index] = clean(input); inputKnown = true }
                if let cached = sample.cached?[key] { flow.cached[index] = clean(cached); inputKnown = true }
                flows[key] = flow
            }
        }

        var bands: [Band] = []
        switch grouping {
        case .server:
            let labels = serverLabels(series, here: here)
            bands = flows.map { key, flow in
                Band(key: key, name: labels[key] ?? key, place: series[key]?.place ?? key, output: flow.output, input: flow.input, cached: flow.cached)
            }
        case .machine, .model:
            var grouped: [String: Band] = [:]
            for (key, flow) in flows {
                let name = grouping == .machine ? (series[key]?.machine ?? machine(ofKey: key, here: here))
                                                : (series[key]?.model ?? key)
                var band = grouped[name] ?? Band(key: name, name: name, output: Array(repeating: 0, count: count),
                                                 input: Array(repeating: 0, count: count), cached: Array(repeating: 0, count: count))
                add(&band.output, flow.output); add(&band.input, flow.input); add(&band.cached, flow.cached)
                grouped[name] = band
            }
            bands = Array(grouped.values)
        case .agent:
            bands = agentBands(times: times, flows: Array(flows.values), requests: requests,
                               ports: only.map { keys in Set(keys.compactMap { series[$0]?.port }) })
        }

        // Biggest first, the rest folded into Other; Not named always last.
        func volume(_ band: Band) -> Double { band.output.reduce(0, +) + band.input.reduce(0, +) + band.cached.reduce(0, +) }
        var unnamed = bands.first { $0.key == notNamed }
        bands = bands.filter { $0.key != notNamed && volume($0) > 0 }
            .sorted { volume($0) != volume($1) ? volume($0) > volume($1) : $0.name < $1.name }
        if bands.count > bandLimit {
            var rest = Band(key: other, name: other, output: Array(repeating: 0, count: count),
                            input: Array(repeating: 0, count: count), cached: Array(repeating: 0, count: count))
            for band in bands[(bandLimit - 1)...] { add(&rest.output, band.output); add(&rest.input, band.input); add(&rest.cached, band.cached) }
            bands = Array(bands[..<(bandLimit - 1)]) + [rest]
        }
        if let band = unnamed, volume(band) > 0 { bands.append(band) } else { unnamed = nil }

        var peakOutput = 0.0, peakInput = 0.0
        var totals = Array(repeating: 0.0, count: count)
        for index in 0..<count {
            let written = bands.reduce(0) { $0 + $1.output[index] }
            let read = bands.reduce(0) { $0 + $1.input[index] + $1.cached[index] }
            peakOutput = max(peakOutput, written)
            peakInput = max(peakInput, read)
            totals[index] = written + bands.reduce(0) { $0 + $1.input[index] }
        }
        let quiet = count == 0 || totals.suffix(2).allSatisfy { $0 < 0.05 }
            && bands.allSatisfy { band in band.cached.suffix(2).allSatisfy { $0 < 0.05 } }
        // With nothing to draw the answer leaves out the times too, so it stays the same while all is idle and a
        // reader that is sent only what changed (the KDE app's feed) isn't woken for it.
        return River(by: grouping.rawValue, times: bands.isEmpty ? [] : times, bands: bands, surges: surges(times: times, totals: totals),
                     peakOutput: peakOutput, peakInput: peakInput, inputKnown: inputKnown, quiet: quiet)
    }

    // MARK: Parts

    private static func clean(_ value: Double?) -> Double {
        guard let value, value.isFinite, value > 0 else { return 0 }
        return value
    }

    private static func add(_ into: inout [Double], _ values: [Double]) {
        for index in into.indices where index < values.count { into[index] += values[index] }
    }

    /// Each server band's legend name: its model, with the port when two servers run the same model, and the
    /// machine for another machine's server.
    static func serverLabels(_ series: [String: EngineMonitor.Series], here: String) -> [String: String] {
        let shared = Dictionary(grouping: series.values, by: \.model).filter { Set($0.value.map(\.port)).count > 1 }
        return series.mapValues { entry in
            let name = shared[entry.model] == nil ? entry.model : "\(entry.model) :\(entry.port)"
            if let machine = entry.machine, machine != here { return "\(name) (\(machine))" }
            return name
        }
    }

    /// The machine a sample key belongs to when its series doesn't say: another machine's card is keyed
    /// "address/id".
    static func machine(ofKey key: String, here: String) -> String {
        guard let slash = key.firstIndex(of: "/") else { return here }
        return String(key[..<slash])
    }

    /// The flow split by the agent that asked for it. Each logged request that names its client is spread over
    /// its own seconds: its prompt over the wait for the first token, its answer over the rest. Whatever the
    /// servers counted beyond that is "Not named".
    static func agentBands(times: [Double], flows: [(output: [Double], input: [Double], cached: [Double])],
                           requests: [LoggedRequest], ports: Set<Int>?) -> [Band] {
        let count = times.count
        guard count > 0 else { return [] }
        var total = (output: Array(repeating: 0.0, count: count), input: Array(repeating: 0.0, count: count),
                     cached: Array(repeating: 0.0, count: count))
        for flow in flows { add(&total.output, flow.output); add(&total.input, flow.input); add(&total.cached, flow.cached) }

        // Each sample stands for the stretch since the one before; the first for a stretch as long as the next.
        let first = count > 1 ? times[0] - (times[1] - times[0]) : times[0] - 2
        let starts = [first] + times.dropLast()
        var named: [String: Band] = [:]
        for row in requests {
            guard let client = row.client?.trimmingCharacters(in: .whitespaces), !client.isEmpty, row.requests <= 1 else { continue }
            if let ports, !ports.contains(where: { row.server.hasSuffix(":\($0)") }) { continue }
            let seconds = (row.totalMs ?? row.outsideTotalMs ?? ((row.firstTokenMs ?? 0) + (row.decodeMs ?? 0))) / 1000
            guard seconds > 0.05, row.time > first, row.time - seconds < times[count - 1] else { continue }
            let start = row.time - seconds
            let reading = min(seconds, max(0, (row.firstTokenMs ?? row.outsideFirstTokenMs ?? row.prefillMs ?? 0) / 1000))
            var band = named[client] ?? Band(key: client, name: client, output: Array(repeating: 0, count: count),
                                             input: Array(repeating: 0, count: count), cached: Array(repeating: 0, count: count))
            let fresh = Double(max(0, row.prompt - row.cached)), cached = Double(max(0, row.cached))
            // A prompt read in no measurable time lands in the sample it ended in.
            spread(fresh, from: start, to: start + max(reading, 0.001), starts: starts, ends: times, into: &band.input)
            spread(cached, from: start, to: start + max(reading, 0.001), starts: starts, ends: times, into: &band.cached)
            spread(Double(max(0, row.output)), from: start + reading, to: row.time, starts: starts, ends: times, into: &band.output)
            named[client] = band
        }
        var rest = Band(key: notNamed, name: notNamed, output: total.output, input: total.input, cached: total.cached)
        for band in named.values {
            for index in 0..<count {
                rest.output[index] = max(0, rest.output[index] - band.output[index])
                rest.input[index] = max(0, rest.input[index] - band.input[index])
                rest.cached[index] = max(0, rest.cached[index] - band.cached[index])
            }
        }
        return Array(named.values) + [rest]
    }

    /// Adds `tokens` spread evenly over `from...to` to the samples it overlaps, as tokens a second of each.
    private static func spread(_ tokens: Double, from: Double, to: Double, starts: [Double], ends: [Double], into values: inout [Double]) {
        guard tokens > 0, to > from else { return }
        let rate = tokens / (to - from)
        for index in values.indices {
            let overlap = min(to, ends[index]) - max(from, starts[index])
            let width = ends[index] - starts[index]
            if overlap > 0, width > 0 { values[index] += rate * overlap / width }
        }
    }

    /// The samples where the flow first rose to `surgeRatio` times the median of the ten minutes before (at least
    /// `surgeFloor`), once per rise.
    static func surges(times: [Double], totals: [Double]) -> [Surge] {
        var found: [Surge] = []
        var rising = false
        var from = 0
        for index in times.indices {
            while from < index, times[index] - times[from] > surgeWindow { from += 1 }
            let before = Array(totals[from..<index])
            guard before.count >= 5 else { continue }
            let usual = max(median(before), surgeFloor)
            let surging = totals[index] >= usual * surgeRatio
            if surging && !rising { found.append(Surge(time: times[index], ratio: totals[index] / usual, total: totals[index])) }
            rising = surging
        }
        return found
    }

    /// One surge label over the chart: its left edge, what it says, and how many surges it stands for.
    struct SurgeLabel: Equatable {
        var start: Double
        var text: String
        var count: Int
    }

    static func surgeText(count: Int, top: Double) -> String {
        count == 1 ? String(format: "Surge %.1f×", top) : String(format: "%d surges, up to %.1f×", count, top)
    }

    /// Labels for the surge marks at `marks` (x, ratio), on one line between `left` and `right`, never touching:
    /// a label starts just right of its mark (pulled left at the right edge), and surges whose labels would touch
    /// share one, "3 surges, up to 12.5×", starting at the first. `width` measures a label in the chart's font.
    /// The same as surgeLabels in the KDE Format.js and the web app.js.
    static func surgeLabels(_ marks: [(x: Double, ratio: Double)], left: Double, right: Double, gap: Double = 8,
                            width: (String) -> Double) -> [SurgeLabel] {
        struct Group { var anchor: Double; var count: Int; var top: Double; var start = 0.0; var end = 0.0; var text = "" }
        func placed(_ group: Group) -> Group {
            var group = group
            group.text = surgeText(count: group.count, top: group.top)
            let size = width(group.text)
            group.start = max(left, min(group.anchor + 4, right - size))
            group.end = group.start + size
            return group
        }
        var groups: [Group] = []
        for mark in marks.sorted(by: { $0.x < $1.x }) {
            var group = placed(Group(anchor: mark.x, count: 1, top: mark.ratio))
            while let last = groups.last, group.start < last.end + gap {
                groups.removeLast()
                group = placed(Group(anchor: last.anchor, count: last.count + group.count, top: max(last.top, group.top)))
            }
            groups.append(group)
        }
        return groups.map { SurgeLabel(start: $0.start, text: $0.text, count: $0.count) }
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
    }
}
