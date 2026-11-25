import Foundation

/// One task as the agent's loop ran it: each model request is a step, the tools a step asked for sit under it, a
/// subagent's own steps and tools sit under the tool call that started it, and every stretch nothing Tokenmeter
/// has was running is its own "Not seen" row. Built when a page asks, from the session's story; nothing is saved.
///
/// A tool is put under the step that asked for it by the reply's `toolCalls` (the agent's call ids) when the
/// reporter sent them ("exact"), else under the last step that ended before the tool started ("inferred").
extension XRay {
    struct Trace: Codable, Equatable {
        struct Row: Codable, Equatable {
            var id: Int
            /// The row it sits under: a step for a tool, a tool for a subagent's rows; nil at the top.
            var parent: Int?
            var depth: Int
            /// "step", "tool" or "unseen".
            var kind: String
            /// "Step 2", the tool's name, or "Not seen".
            var label: String
            /// A step's model; a tool's own name at its MCP server when it differs.
            var name: String
            var start: Date
            var end: Date
            var seconds: Double
            /// A tool call that hadn't ended when the page was read.
            var running: Bool? = nil
            var ok: Bool? = nil
            /// A step that ended the agent's turn (its final answer).
            var final: Bool? = nil
            var stop: String? = nil
            var error: String? = nil
            /// A step's server; a tool's MCP server.
            var server: String? = nil
            /// The machine a tool's server runs on.
            var machine: String? = nil
            var firstToken: Double? = nil
            var prompt: Int? = nil
            var cached: Int? = nil
            var output: Int? = nil
            /// How many tool calls a step asked for (the rows under it).
            var asked: Int? = nil
            var inServer: Double? = nil
            var onTheWay: Double? = nil
            var beforeServer: Double? = nil
            var seenBy: [String]? = nil
            /// A tool answer's size in bytes (the MCP Proxy's, else the agent reporter's).
            var bytesBack: Int? = nil
            /// About how many tokens the tool's answer added to the next step's prompt (inferred), how they were
            /// shared between the step's tools ("one", "bytes", "even"), and how many later steps sent them again
            /// before the context was compacted.
            var tokensBack: Int? = nil
            var tokensSplit: String? = nil
            var rereads: Int? = nil
            /// How a tool is linked to its step: "exact" (by call id) or "inferred" (by time).
            var link: String? = nil
            var subagent: Bool? = nil
            /// Ran inside another row's time at the same level: off the critical path.
            var alongside: Bool? = nil
            var evidence: [String] = []
        }

        var session: String
        var task: Int
        var start: Date
        var end: Date
        var seconds: Double
        /// The task's sentence from its breakdown.
        var sentence: String?
        /// How the tools were linked to their steps: "exact", "inferred", "mixed", or "none" (no tools).
        var links: String
        /// The time nothing was seen running, the "Not seen" rows added up.
        var notSeen: Double
        var rows: [Row]
    }

    /// The trace of task `number` (1 based) of `story`; nil when it has no such task.
    static func trace(_ story: Story, task number: Int) -> Trace? {
        guard let task = story.tasks.first(where: { $0.id == number }) else { return nil }
        let from = task.start, to = max(task.start, task.end)
        let window = (from.addingTimeInterval(-1), to.addingTimeInterval(1))
        let calls = story.calls.filter { $0.start >= window.0 && $0.start <= window.1 }.sorted { $0.start < $1.start }
        let tools = story.tools.filter { $0.start >= window.0 && $0.start <= window.1 }.sorted { $0.start < $1.start }
        var builder = TraceBuilder(story: story, calls: calls, tools: tools)
        builder.build()

        // Seconds with nothing running, between the task's start and end: the "Not seen" rows, at the top level.
        var spans = calls.filter { $0.evidence != .unknown }.map { ($0.start, $0.end) } + tools.map { ($0.start, $0.end) }
        spans.sort { $0.0 < $1.0 }
        var holes: [(Date, Date)] = []
        var reached = from
        for span in spans {
            if span.0 > reached { holes.append((reached, min(span.0, to))) }
            reached = max(reached, span.1)
            if reached >= to { break }
        }
        if reached < to { holes.append((reached, to)) }
        // Every hole counts toward the total; only those of half a second or more get a row of their own.
        let notSeen = holes.map { max(0, $0.1.timeIntervalSince($0.0)) }.reduce(0, +)
        for hole in holes where hole.1.timeIntervalSince(hole.0) >= 0.5 {
            let before = builder.lastEnding(before: hole.0), after = builder.firstStarting(after: hole.1)
            let between: String
            switch (before, after) {
            case let (b?, a?): between = "Nothing reported between \(b) ending and \(a) starting"
            case let (b?, nil): between = "Nothing reported after \(b) ended, before the task ended"
            case let (nil, a?): between = "Nothing reported between the task starting and \(a) starting"
            default: between = "Nothing reported in this time"
            }
            builder.add(Trace.Row(id: 0, parent: nil, depth: 0, kind: "unseen", label: "Not seen", name: "", start: hole.0, end: hole.1,
                                  seconds: hole.1.timeIntervalSince(hole.0),
                                  evidence: ["\(DigDeeper.clock(hole.0)) to \(DigDeeper.clock(hole.1)): \(between)",
                                             "No model request, tool call or proxy sighting covers this time"]))
        }

        let rows = builder.ordered()
        let linked = Set(rows.compactMap(\.link))
        let links = linked.isEmpty ? "none" : linked.count > 1 ? "mixed" : linked.first!
        return Trace(session: story.session.id, task: task.id, start: from, end: to, seconds: to.timeIntervalSince(from),
                     sentence: task.breakdown?.sentence, links: links, notSeen: notSeen, rows: rows)
    }

    /// Puts a task's steps and tools in a tree.
    fileprivate struct TraceBuilder {
        let story: Story
        let calls: [Call]
        let tools: [ToolRun]
        private var rows: [Trace.Row] = []
        /// Child ids by parent id (-1 for the top), in the order added.
        private var children: [Int: [Int]] = [:]

        init(story: Story, calls: [Call], tools: [ToolRun]) {
            self.story = story
            self.calls = calls
            self.tools = tools
        }

        @discardableResult
        mutating func add(_ row: Trace.Row) -> Int {
            var row = row
            row.id = rows.count + 1
            rows.append(row)
            children[row.parent ?? -1, default: []].append(row.id)
            return row.id
        }

        mutating func build() {
            // A subagent's calls and tools go under the agent's own tool call that was running when they started.
            let own = tools.filter { $0.subagent != true }
            let ownCalls = calls.filter { $0.subagent != true }
            var hosted: [Int: (calls: [Call], tools: [ToolRun])] = [:]
            var loose: (calls: [Call], tools: [ToolRun]) = ([], [])
            func host(_ start: Date) -> Int? {
                own.indices.filter { own[$0].start <= start.addingTimeInterval(0.5) && own[$0].end >= start }
                    .min { own[$0].seconds < own[$1].seconds }
            }
            for call in calls where call.subagent == true {
                if let index = host(call.start) { hosted[index, default: ([], [])].calls.append(call) } else { loose.calls.append(call) }
            }
            for tool in tools where tool.subagent == true {
                if let index = host(tool.start) { hosted[index, default: ([], [])].tools.append(tool) } else { loose.tools.append(tool) }
            }
            level(calls: ownCalls + loose.calls, tools: own + loose.tools, parent: nil, depth: 0, hosted: hosted, ownTools: own)
        }

        /// Adds one level: its steps in order, each with the tools it asked for, and the tools no step asked for.
        private mutating func level(calls: [Call], tools: [ToolRun], parent: Int?, depth: Int,
                                    hosted: [Int: (calls: [Call], tools: [ToolRun])], ownTools: [ToolRun]) {
            let steps = calls.sorted { $0.start < $1.start }
            let runs = tools.sorted { $0.start < $1.start }
            // Each tool's step: by call id first, else the last step that ended before it started.
            var stepOf: [Int?] = Array(repeating: nil, count: runs.count)
            var linkOf: [String?] = Array(repeating: nil, count: runs.count)
            for (index, run) in runs.enumerated() {
                if let id = run.callId, let step = steps.firstIndex(where: { $0.toolCalls?.contains(id) == true }) {
                    stepOf[index] = step
                    linkOf[index] = "exact"
                } else if let step = steps.lastIndex(where: { $0.end <= run.start.addingTimeInterval(0.5) }) {
                    stepOf[index] = step
                    linkOf[index] = "inferred"
                }
            }
            var stepRows: [Int] = []
            for (number, step) in steps.enumerated() {
                let mine = runs.indices.filter { stepOf[$0] == number }
                stepRows.append(add(stepRow(step, number: number + 1, parent: parent, depth: depth, asked: mine.count)))
            }
            // The tokens each step's tools sent back, and how often later steps sent them again.
            let main = steps
            for (number, step) in steps.enumerated() {
                let mine = runs.indices.filter { stepOf[$0] == number }
                let added: Int? = number + 1 < main.count ? {
                    let next = main[number + 1]
                    let grew = next.prompt - step.prompt - step.output
                    return grew > 0 && next.prompt >= step.prompt ? grew : nil
                }() : nil
                let rereads = number + 1 < main.count ? Self.rereads(after: main[number + 1], in: story.calls) : nil
                let bytes = mine.map { runs[$0].bytesOut ?? runs[$0].reportedBytes }
                let allBytes = bytes.allSatisfy { $0 != nil } && bytes.compactMap { $0 }.reduce(0, +) > 0
                for index in mine {
                    let run = runs[index]
                    var share: Int?, split: String?
                    if let added, !mine.isEmpty {
                        if mine.count == 1 {
                            share = added; split = "one"
                        } else if allBytes {
                            let whole = Double(bytes.compactMap { $0 }.reduce(0, +))
                            share = Int((Double(added) * Double(run.bytesOut ?? run.reportedBytes ?? 0) / whole).rounded()); split = "bytes"
                        } else {
                            share = added / mine.count; split = "even"
                        }
                    }
                    addTool(run, parent: stepRows[number], depth: depth + 1, link: linkOf[index], step: number + 1,
                            tokens: share, split: split, rereads: share == nil ? nil : rereads, hosted: hosted, ownTools: ownTools)
                }
            }
            // Tools before any step (a task that starts with a tool, or a proxy-only agent).
            for index in runs.indices where stepOf[index] == nil {
                addTool(runs[index], parent: parent, depth: depth, link: nil, step: nil, tokens: nil, split: nil, rereads: nil,
                        hosted: hosted, ownTools: ownTools)
            }
        }

        private mutating func addTool(_ run: ToolRun, parent: Int?, depth: Int, link: String?, step: Int?, tokens: Int?, split: String?,
                                      rereads: Int?, hosted: [Int: (calls: [Call], tools: [ToolRun])], ownTools: [ToolRun]) {
            // An MCP server's tool by its own name there ("web_search"); its server stands beside it.
            var row = Trace.Row(id: 0, parent: parent, depth: depth, kind: "tool", label: run.serverTool ?? run.name,
                                name: run.serverTool.map { $0 == run.name ? "" : run.name } ?? "",
                                start: run.start, end: run.end, seconds: run.seconds)
            row.running = run.running
            row.ok = run.ok
            row.server = run.server
            row.machine = run.place.flatMap { $0.machine.isEmpty ? nil : $0.machine }
            row.inServer = run.inServer
            row.onTheWay = run.onTheWay
            row.beforeServer = run.beforeServer
            row.seenBy = run.seenBy
            row.bytesBack = run.bytesOut ?? run.reportedBytes
            row.tokensBack = tokens
            row.tokensSplit = split
            row.rereads = rereads
            row.link = link
            row.subagent = run.subagent
            row.evidence = Self.toolEvidence(run, link: link, step: step, tokens: tokens, split: split, rereads: rereads)
            let id = add(row)
            if let index = ownTools.firstIndex(of: run), let inside = hosted[index] {
                level(calls: inside.calls, tools: inside.tools, parent: id, depth: depth + 1, hosted: [:], ownTools: [])
            }
        }

        private func stepRow(_ call: Call, number: Int, parent: Int?, depth: Int, asked: Int) -> Trace.Row {
            var row = Trace.Row(id: 0, parent: parent, depth: depth, kind: "step", label: "Step \(number)", name: call.model,
                                start: call.start, end: call.end, seconds: call.seconds)
            row.final = XRay.final(call) ? true : nil
            row.ok = XRay.failed(call) ? false : nil
            row.stop = call.stop
            row.error = call.error
            row.server = call.server.isEmpty ? nil : call.server
            row.firstToken = call.firstToken
            row.prompt = call.prompt
            row.cached = call.cached
            row.output = call.output
            row.asked = asked > 0 ? asked : nil
            row.subagent = call.subagent
            var lines = ["\(DigDeeper.clock(call.start)) to \(DigDeeper.clock(call.end)): \(call.model) at \(call.server)"
                         + " (\(call.evidence == .timed ? "timed by the agent or a proxy" : call.evidence == .unknown ? "only its end is known" : "timed by the engine"))"]
            var tokens = "Prompt \(XRay.tokens(call.prompt))"
            if call.cached > 0 { tokens += " (\(XRay.tokens(call.cached)) cached)" }
            tokens += ", \(XRay.tokens(call.output)) written"
            lines.append(tokens)
            if let first = call.firstToken { lines.append("First token after \(DigDeeper.duration(first))") }
            if let stream = call.stream, let gap = stream.longestGapMs, gap >= 1000 {
                lines.append("Longest pause while writing \(DigDeeper.duration(gap / 1000)) (Engine Proxy)")
            }
            if let stop = call.stop { lines.append("Stopped: \(stop)" + (call.error.map { " (\($0))" } ?? "")) }
            if let ids = call.toolCalls, !ids.isEmpty { lines.append("Asked for \(ids.count == 1 ? "1 tool call" : "\(ids.count) tool calls") by id") }
            row.evidence = lines
            return row
        }

        private static func toolEvidence(_ run: ToolRun, link: String?, step: Int?, tokens: Int?, split: String?, rereads: Int?) -> [String] {
            var lines: [String] = []
            if let step {
                lines.append(link == "exact" ? "Asked for by Step \(step) (call id \(run.callId ?? ""))"
                             : "Placed under Step \(step) by timing: it started after that step ended")
            }
            let seen = (run.seenBy ?? []).joined(separator: " and ")
            lines.append("\(DigDeeper.clock(run.start)) to \(DigDeeper.clock(run.end)): \(DigDeeper.duration(run.seconds))"
                         + (seen.isEmpty ? " (reporter-confirmed)" : " (\(seen))") + (run.ok ? "" : ", failed"))
            if let before = run.beforeServer { lines.append("Before the server \(DigDeeper.duration(before)): the agent waited, the proxy hadn't seen the call yet") }
            if let way = run.onTheWay { lines.append("On the way \(DigDeeper.duration(way)): between the two MCP Proxies") }
            if let inside = run.inServer { lines.append("In the server \(DigDeeper.duration(inside))") }
            if let server = run.server {
                lines.append("MCP server \(server)" + (run.place.map { $0.machine.isEmpty ? "" : " on \($0.machine)" } ?? ""))
            }
            if let bytes = run.bytesOut ?? run.reportedBytes { lines.append("Answer \(Self.bytes(bytes))") }
            if let tokens {
                let how = split == "bytes" ? ", shared with the step's other tools by answer size"
                    : split == "even" ? ", shared evenly with the step's other tools" : ""
                lines.append("About \(XRay.tokens(tokens)) tokens added to the next step's prompt (inferred\(how))")
            }
            if let rereads, rereads > 0 { lines.append("Sent again by \(rereads) later \(rereads == 1 ? "step" : "steps") before a compaction") }
            return lines
        }

        static func bytes(_ count: Int) -> String {
            count >= 1_048_576 ? String(format: "%.1f MB", Double(count) / 1_048_576)
                : count >= 1024 ? String(format: "%.1f KB", Double(count) / 1024) : "\(count) bytes"
        }

        /// How many of the session's requests from `next` on carried the context before it shrank (a compaction or
        /// a new conversation), `next` included.
        static func rereads(after next: Call, in all: [Call]) -> Int {
            let later = all.filter { $0.start >= next.start && $0.subagent != true }.sorted { $0.start < $1.start }
            var count = 0, previous: Int?
            for call in later {
                if let previous, Double(call.prompt) < Double(previous) * 0.6 { break }
                count += 1
                previous = call.prompt
            }
            return count
        }

        /// What ended last before `time`: "Step 2", or a tool's name.
        func lastEnding(before time: Date) -> String? {
            rows.filter { $0.kind != "unseen" && $0.end <= time.addingTimeInterval(0.01) }.max { $0.end < $1.end }.map(Self.named)
        }

        func firstStarting(after time: Date) -> String? {
            rows.filter { $0.kind != "unseen" && $0.start >= time.addingTimeInterval(-0.01) }.min { $0.start < $1.start }.map(Self.named)
        }

        private static func named(_ row: Trace.Row) -> String { row.label }

        /// The rows in reading order: each level by start time, each row followed by the rows under it. A row that
        /// ran wholly inside another row at its level is marked as alongside.
        func ordered() -> [Trace.Row] {
            var out: [Trace.Row] = []
            func walk(_ parent: Int) {
                let ids = (children[parent] ?? []).sorted {
                    let a = rows[$0 - 1], b = rows[$1 - 1]
                    return a.start != b.start ? a.start < b.start : a.id < b.id
                }
                for id in ids {
                    var row = rows[id - 1]
                    if row.kind != "unseen", ids.contains(where: { other in
                        let o = rows[other - 1]
                        return other != id && o.kind != "unseen" && o.seconds > row.seconds
                            && o.start <= row.start.addingTimeInterval(0.05) && o.end >= row.end.addingTimeInterval(-0.05)
                    }) { row.alongside = true }
                    out.append(row)
                    walk(id)
                }
            }
            walk(-1)
            return out
        }
    }
}
