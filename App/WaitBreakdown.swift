import Foundation

/// Where a task's wait went, in one sentence and one strip: the model, a tool (in the server, on the way, before it
/// reached the server, or seen only by one witness), or time nothing Tokenmeter has was watching. The parts add up
/// to the task's whole time exactly, each second counted once: a second with a model request running is the
/// model's; else a second with a tool call running is that call's (the one that started first); else it is not
/// seen. Each part keeps the lines of evidence it was worked out from.
extension XRay {
    struct Breakdown: Codable, Equatable {
        struct Part: Codable, Equatable {
            /// "model", "server", "transfer", "way", "before", "proxy", "reporter", "inferred" or "unseen".
            var key: String
            var label: String
            var seconds: Double
            /// What it was worked out from, one line each, at most `evidenceLimit` (then how many more).
            var evidence: [String]
        }

        var seconds: Double
        /// In the order above, only those with time.
        var parts: [Part]
        /// "This task took 4 min 10 s: model 1 min 2 s, tools 2 min 40 s (…), not seen 28 s."
        var sentence: String
        /// Who was watching: "Seen by oh-my-pi's reporter and the MCP Proxy here."
        var watching: String
        /// The one witness that would see the most of what isn't split or seen now, or nil.
        var missing: String?
        /// The model's part by what its streams were doing, where an Engine Proxy saw the replies; nil when none did.
        var modelSplit: ModelSplit?

        /// The model's seconds split by what the Engine Proxy saw of each reply's stream, adding up to the model
        /// part: waiting for the first content, writing (thinking included), frozen (stalls), and not split (replies
        /// no proxy saw). All proxy-observed.
        struct ModelSplit: Codable, Equatable {
            var start: Double
            var writing: Double
            var frozen: Double
            var unsplit: Double
            /// Replies the client gave up on, and replies that failed or timed out.
            var cancelled: Int
            var failed: Int
        }

        func seconds(_ key: String) -> Double { parts.first { $0.key == key }?.seconds ?? 0 }
        var toolSeconds: Double { parts.filter { Self.toolKeys.contains($0.key) }.map(\.seconds).reduce(0, +) }

        static let order = ["model", "server", "transfer", "way", "before", "proxy", "reporter", "inferred", "unseen"]
        static let toolKeys: Set<String> = ["server", "transfer", "way", "before", "proxy", "reporter", "inferred"]
        static let labels = ["model": "Model", "server": "In the server", "transfer": "Answer coming back", "way": "On the way",
                             "before": "Before it reached the server",
                             "proxy": "Tool, proxy-observed", "reporter": "Tool, reporter-confirmed only",
                             "inferred": "Tool, inferred from the stop reason", "unseen": "Not seen"]
        static let evidenceLimit = 30
    }

    /// The breakdown of the time from `start` to `end`: `calls` are the model requests, `tools` the joined tool
    /// calls, `gaps` the gaps between requests (a "tool" gap counts as an inferred tool when no tool call was
    /// reported at all). `agent` names the agent; `reported` says whether its reporter sent tool events.
    static func breakdown(start: Date, end: Date, calls: [Call], tools: [ToolCalls.Call], gaps: [Gap], agent: String,
                          source: String, reported: Bool) -> Breakdown {
        let from = start.timeIntervalSince1970, to = max(from, end.timeIntervalSince1970)
        let timed = calls.filter { $0.evidence != .unknown && $0.end > $0.start }.sorted { $0.start < $1.start }
        let models = timed.map { (from: $0.start.timeIntervalSince1970, to: $0.end.timeIntervalSince1970) }
        let toolSpans = tools.map { (from: $0.start, to: $0.end ?? to) }
        let inferred = reported || !tools.isEmpty ? [] : gaps.filter { $0.kind == "tool" }
            .map { (from: $0.start.timeIntervalSince1970, to: $0.end.timeIntervalSince1970) }

        var cuts = Set([from, to])
        for span in models + toolSpans + inferred + timed.flatMap(streamCuts) {
            if span.from > from && span.from < to { cuts.insert(span.from) }
            if span.to > from && span.to < to { cuts.insert(span.to) }
        }
        let points = cuts.sorted()
        var model = 0.0, guessed = 0.0
        var split: [String: Double] = [:]
        var exclusive = [Double](repeating: 0, count: tools.count)
        var unseen: [(Double, Double)] = []
        for index in points.indices.dropLast() {
            let a = points[index], b = points[index + 1], middle = (a + b) / 2, length = b - a
            guard length > 0 else { continue }
            if let first = models.indices.first(where: { models[$0].from <= middle && models[$0].to >= middle }) {
                model += length
                split[streamPhase(timed[first], at: middle), default: 0] += length
            } else if let first = toolSpans.indices.first(where: { toolSpans[$0].from <= middle && toolSpans[$0].to >= middle }) {
                exclusive[first] += length
            } else if inferred.contains(where: { $0.from <= middle && $0.to >= middle }) {
                guessed += length
            } else if let last = unseen.last, last.1 == a {
                unseen[unseen.count - 1].1 = b
            } else {
                unseen.append((a, b))
            }
        }

        var seconds: [String: Double] = ["model": model, "inferred": guessed, "unseen": unseen.map { $0.1 - $0.0 }.reduce(0, +)]
        var evidence: [String: [String]] = [:]
        func note(_ key: String, _ line: String) { evidence[key, default: []].append(line) }
        for call in calls where call.end > start && call.start < end {
            let timing = call.evidence == .unknown ? "end only" : "\(DigDeeper.duration(call.seconds)), \(call.evidence.rawValue)"
            let stream = call.stream.map { ". \($0.summary) (proxy-observed)" } ?? ""
            note("model", "\(DigDeeper.clock(call.start)) \(call.model) on \(call.server): \(timing)\(stream)" + clientLine(call, agent: agent))
        }
        let inTask = calls.filter { $0.end > start && $0.start < end }
        let modelSplit: Breakdown.ModelSplit? = inTask.contains { $0.stream != nil } && model > 0.0005
            ? Breakdown.ModelSplit(start: split["start"] ?? 0, writing: split["writing"] ?? 0, frozen: split["frozen"] ?? 0,
                                   unsplit: split["unsplit"] ?? 0,
                                   cancelled: inTask.filter { $0.stream?.end == "cancelled" }.count,
                                   failed: inTask.filter { ["error", "timeout"].contains($0.stream?.end ?? "") }.count)
            : nil
        for (index, call) in tools.enumerated() where exclusive[index] > 0 {
            for (key, share) in shares(call) { seconds[key, default: 0] += exclusive[index] * share }
            let line = toolLine(call)
            for key in shares(call).keys.sorted() { note(key, line) }
        }
        for gap in gaps where gap.kind == "tool" && !inferred.isEmpty && gap.end > start && gap.start < end {
            note("inferred", "\(DigDeeper.clock(gap.start)) \(DigDeeper.duration(gap.seconds)) after a reply that stopped to call a tool; no tool reported its own time")
        }
        for span in unseen {
            note("unseen", "\(DigDeeper.clock(Date(timeIntervalSince1970: span.0))) to \(DigDeeper.clock(Date(timeIntervalSince1970: span.1))), \(DigDeeper.duration(span.1 - span.0)): no model request and no tool call running")
        }

        let parts = Breakdown.order.compactMap { key -> Breakdown.Part? in
            guard let value = seconds[key], value > 0.0005 else { return nil }
            var lines = evidence[key] ?? []
            if lines.count > Breakdown.evidenceLimit {
                let more = lines.count - Breakdown.evidenceLimit
                lines = Array(lines.prefix(Breakdown.evidenceLimit)) + ["and \(more) more"]
            }
            return Breakdown.Part(key: key, label: Breakdown.labels[key] ?? key, seconds: value, evidence: lines)
        }
        let far = tools.compactMap { $0.far?.seenOn }.first { !$0.isEmpty }
        return Breakdown(seconds: to - from, parts: parts, sentence: sentence(to - from, parts, serverMachine: far, model: modelSplit),
                         watching: watching(tools, agent: agent, source: source, calls: calls),
                         missing: missing(parts, tools: tools, agent: agent, source: source, model: modelSplit),
                         modelSplit: modelSplit)
    }

    /// What the agent itself saw of the reply's quiet stretches, against the proxy: "; oh-my-pi saw quiet 6.3 s at
    /// 12 s in (reporter-confirmed)", and when the agent saw a second or more longer than the proxy, where that went.
    static func clientLine(_ call: Call, agent: String) -> String {
        guard let gap = call.clientGapMs, gap >= 1000 || (call.stream?.stalls ?? 0) > 0 else { return "" }
        var line = "; \(agent) saw quiet \(DigDeeper.duration(gap / 1000))"
            + (call.clientGapAtMs.map { " at \(DigDeeper.duration($0 / 1000)) in" } ?? "") + " (reporter-confirmed)"
        if let seen = call.stream?.longestGapMs, gap - seen >= 1000 {
            line += ", \(DigDeeper.duration((gap - seen) / 1000)) longer than the engine was quiet: the way from the proxy to \(agent), or \(agent) itself"
        }
        return line
    }

    /// Where a reply's stream changes what it was doing: the first content and each stall's start and end, as
    /// spans for the sweep's cuts.
    static func streamCuts(_ call: Call) -> [(from: Double, to: Double)] {
        guard let stream = call.stream else { return [] }
        let base = call.start.timeIntervalSince1970
        var spans: [(from: Double, to: Double)] = []
        if let first = stream.firstContentMs { spans.append((base, base + first / 1000)) }
        for gap in stalls(stream) { spans.append((base + gap.from, base + gap.to)) }
        return spans
    }

    /// A stream's stalls, in seconds from its start.
    static func stalls(_ stream: StreamBeat) -> [(from: Double, to: Double)] {
        let threshold = StreamBeat.threshold(medianMs: stream.medianGapMs)
        return stream.top.filter { $0.count == 2 && $0[1] > threshold }.map { ($0[0] / 1000, ($0[0] + $0[1]) / 1000) }
    }

    /// What the reply's stream was doing at `time`: "start" (no content yet), "frozen", "writing", or "unsplit"
    /// for a reply no Engine Proxy saw.
    static func streamPhase(_ call: Call, at time: Double) -> String {
        guard let stream = call.stream else { return "unsplit" }
        let offset = time - call.start.timeIntervalSince1970
        guard let first = stream.firstContentMs else { return "start" }
        if offset < first / 1000 { return "start" }
        if stalls(stream).contains(where: { $0.from <= offset && $0.to >= offset }) { return "frozen" }
        return "writing"
    }

    /// How a call's own time splits among the parts, as shares adding up to 1. Where the proxy noted when the
    /// answer began (`WireSplit`), its time splits further: the answer coming back, and with the round trip known,
    /// the way there and back and the server.
    static func shares(_ call: ToolCalls.Call) -> [String: Double] {
        var parts: [String: Double] = [:]
        let waited = call.waited, near = call.near?.seconds, far = call.far?.seconds
        if let far { parts["server"] = far }
        if let near, let far {
            // Between two proxies: the answer coming in at the near one, less what the server took to send it.
            let between = max(0, near - far)
            let coming = call.near?.backMs.map { max(0, $0 / 1000 - (call.far?.backMs ?? 0) / 1000) } ?? 0
            let transfer = min(between, coming)
            parts["transfer"] = transfer
            parts["way"] = between - transfer
        }
        if let near, far == nil {
            if let seen = call.near, let split = WireSplit.of(seen), split.seconds > 0 {
                let scale = near / split.seconds
                parts["transfer"] = split.transfer * scale
                if split.tripKnown {
                    parts["server"] = split.server * scale
                    parts["way"] = split.way * scale
                } else {
                    parts["proxy"] = split.server * scale
                }
            } else {
                parts["proxy"] = near
            }
        }
        if let waited {
            if let seen = near ?? far { parts["before"] = max(0, waited - seen) } else { parts["reporter"] = waited }
        }
        let whole = parts.values.reduce(0, +)
        guard whole > 0 else {
            return [call.reporter != nil && !call.proxyObserved ? "reporter" : call.far != nil ? "server" : "proxy": 1]
        }
        return parts.filter { $0.value > 0 }.mapValues { $0 / whole }
    }

    /// One call as evidence: when, which tool, and what each witness clocked.
    static func toolLine(_ call: ToolCalls.Call) -> String {
        var seen: [String] = []
        if let waited = call.waited { seen.append("\(call.agent) waited \(DigDeeper.duration(waited)) (reporter-confirmed)") }
        if let near = call.near, let seconds = near.seconds {
            let what = near.witness == .wrap ? "mcp-wrap" : "MCP Proxy"
            seen.append("\(what) \(near.seenOn.isEmpty ? "here" : "on " + near.seenOn) \(DigDeeper.duration(seconds))")
        }
        if let far = call.far, let seconds = far.seconds {
            seen.append("MCP Proxy \(far.seenOn.isEmpty ? "here" : "on " + far.seenOn) \(DigDeeper.duration(seconds)) (in the server)")
        }
        if let sent = call.bytesIn, let back = call.bytesOut { seen.append("\(bytes(sent)) sent, \(bytes(back)) back") }
        if let near = call.near, let wire = WireSplit.line(near) { seen.append(wire) }
        if !call.ok { seen.append("failed") }
        if call.bound { seen.append("joined to the session by its MCP session") }
        return "\(DigDeeper.clock(Date(timeIntervalSince1970: call.start))) \(call.tool): " + seen.joined(separator: ", ")
    }

    static func bytes(_ count: Int) -> String {
        count < 1000 ? "\(count) B" : count < 1_000_000 ? String(format: "%.1f KB", Double(count) / 1000) : String(format: "%.1f MB", Double(count) / 1_000_000)
    }

    /// "This task took 94 s: model 61 s, tools 22 s (18 s in the server on studio, 4 s before it reached the
    /// server), not seen 11 s."
    static func sentence(_ whole: Double, _ parts: [Breakdown.Part], serverMachine: String?, model split: Breakdown.ModelSplit? = nil) -> String {
        func part(_ key: String) -> Double { parts.first { $0.key == key }?.seconds ?? 0 }
        var pieces: [String] = []
        if part("model") > 0 { pieces.append("model \(DigDeeper.duration(part("model")))" + modelDetail(split)) }
        let tools = parts.filter { Breakdown.toolKeys.contains($0.key) }
        if !tools.isEmpty {
            let total = tools.map(\.seconds).reduce(0, +)
            var inner: [String] = []
            // A part of a twentieth of a second or less (a LAN's round trip) is in the strip but not worth a word.
            for tool in tools where tool.seconds >= 0.05 || tools.count == 1 {
                switch tool.key {
                case "server": inner.append("\(DigDeeper.duration(tool.seconds)) in the server\(serverMachine.map { " on \($0)" } ?? "")")
                case "transfer": inner.append("\(DigDeeper.duration(tool.seconds)) answer coming back")
                case "way": inner.append("\(DigDeeper.duration(tool.seconds)) on the way")
                case "before": inner.append("\(DigDeeper.duration(tool.seconds)) before it reached the server")
                case "proxy": inner.append("\(DigDeeper.duration(tool.seconds)) proxy-observed")
                case "reporter": inner.append("\(DigDeeper.duration(tool.seconds)) reporter-confirmed only")
                default: inner.append("\(DigDeeper.duration(tool.seconds)) inferred")
                }
            }
            pieces.append("tools \(DigDeeper.duration(total))" + (inner.count > 1 || tools.first?.key != "reporter" ? " (\(inner.joined(separator: ", ")))" : ""))
        }
        if part("unseen") > 0 { pieces.append("not seen \(DigDeeper.duration(part("unseen")))") }
        return "This task took \(DigDeeper.duration(whole))" + (pieces.isEmpty ? "." : ": " + pieces.joined(separator: ", ") + ".")
    }

    /// " (8.0 s waiting to start, 47 s writing, 6.0 s frozen, 1 reply cancelled)", proxy-observed.
    static func modelDetail(_ split: Breakdown.ModelSplit?) -> String {
        guard let split else { return "" }
        var inner: [String] = []
        if split.start >= 0.05 { inner.append("\(DigDeeper.duration(split.start)) waiting to start") }
        if split.writing >= 0.05 { inner.append("\(DigDeeper.duration(split.writing)) writing") }
        if split.frozen >= 0.05 { inner.append("\(DigDeeper.duration(split.frozen)) frozen") }
        if split.unsplit >= 0.05 { inner.append("\(DigDeeper.duration(split.unsplit)) not split") }
        if split.cancelled > 0 { inner.append(split.cancelled == 1 ? "1 reply cancelled" : "\(split.cancelled) replies cancelled") }
        if split.failed > 0 { inner.append(split.failed == 1 ? "1 reply failed" : "\(split.failed) replies failed") }
        return inner.isEmpty ? "" : " (" + inner.joined(separator: ", ") + ")"
    }

    static func watching(_ tools: [ToolCalls.Call], agent: String, source: String, calls: [Call]) -> String {
        var who: [String] = []
        switch source {
        case "agent": who.append("\(agent)'s reporter")
        case "engine": who.append("the engine's own conversation id")
        case "mcp": break
        default: who.append("the engine's requests")
        }
        if calls.contains(where: { $0.evidence == .measured }) && source == "agent" { who.append("the engine") }
        if calls.contains(where: { $0.stream != nil }) { who.append("the Engine Proxy") }
        var proxies: [String] = []
        for call in tools {
            for seen in [call.near, call.far].compactMap({ $0 }) {
                let name = seen.witness == .wrap ? "mcp-wrap" : "the MCP Proxy " + (seen.seenOn.isEmpty ? "here" : "on " + seen.seenOn)
                if !proxies.contains(name) { proxies.append(name) }
            }
        }
        who += proxies
        guard !who.isEmpty else { return "Nothing but the proxy's calls saw this." }
        let list = who.count == 1 ? who[0] : who.dropLast().joined(separator: ", ") + " and " + who.last!
        return "Seen by \(list)."
    }

    /// The witness that would see the most of what is now unsplit or not seen.
    static func missing(_ parts: [Breakdown.Part], tools: [ToolCalls.Call], agent: String, source: String,
                        model split: Breakdown.ModelSplit? = nil) -> String? {
        func part(_ key: String) -> Double { parts.first { $0.key == key }?.seconds ?? 0 }
        var options: [(Double, String)] = []
        // Model time no Engine Proxy saw can't say whether it waited to start, wrote or froze.
        let unsplit = split?.unsplit ?? part("model")
        if unsplit > 0 {
            options.append((unsplit, "Send \(agent)'s requests through an Engine Proxy (Settings, Proxies) to split model time into waiting to start, writing and frozen."))
        }
        if source != "agent" {
            options.append((part("unseen") + part("inferred") + part("proxy"),
                            "Connect \(agent)'s reporter on the Agents page to see its tasks and how long it waited on each tool."))
        } else if part("unseen") > 0 {
            options.append((part("unseen"), "Not seen is time between requests and tool calls: the agent's own work, or a tool it didn't report."))
        }
        if part("reporter") > 0 {
            let server = tools.first { $0.reporterConfirmed && !$0.proxyObserved && $0.tool.lowercased().hasPrefix("mcp__") }
                .flatMap { MCPTools.split(tool: $0.tool, servers: [])?.server }
            if let server {
                options.append((part("reporter"), "Put the MCP Proxy in front of \(server) (Agents page, MCP Servers) to see how long its calls take in the server."))
            }
        }
        if part("proxy") > 0, source == "agent" || part("before") > 0 {
            options.append((part("proxy"), "An MCP Proxy on the server's machine as well would split the proxy's time into the server and the way there and back."))
        }
        return options.filter { $0.0 > 0.5 }.max { $0.0 < $1.0 }?.1
    }
}
