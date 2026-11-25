import Foundation

/// A task's receipt: what the one-line breakdown (WaitBreakdown.swift) doesn't say. How many turns and tool calls it
/// took, what failed and was tried again and the time those attempts cost, what ran alongside something else (and
/// so isn't counted twice), the tokens it read and wrote and how much its tool answers added to the context, the
/// bytes its tool calls carried, and the energy it took, named by what each machine's meter covers. Every line keeps
/// the rows it was worked out from.
extension XRay {
    struct Receipt: Codable, Equatable {
        /// One line of the receipt: "retries", "lost", "alongside", "tokens", "toolAnswers", "bytes" or "energy".
        struct Line: Codable, Equatable {
            var key: String
            var label: String
            var text: String
            var evidence: [String]
        }

        /// What a machine's meter drew above its idle while the task's model requests ran there.
        struct Energy: Codable, Equatable {
            var machine: String
            /// "chip", "cpu+gpu", "gpu", "cpu" or "" when the machine doesn't say (an older Tokenmeter).
            var meter: String
            var wattHours: Double
            /// Seconds it is counted over, and the idle draw it is counted above.
            var seconds: Double
            var idleWatts: Double
            /// Energy of seconds when something else ran on the machine too: named, and given to no task.
            var sharedWattHours: Double = 0
            var sharedWith: [String] = []
            /// Told from ten-second buckets (`EnergyTicks`) rather than minute averages.
            var fine: Bool = false
        }

        /// Something else that ran on a machine: another session's request.
        struct Activity: Equatable {
            var start: Date
            var end: Date
            var who: String
        }

        var turns: Int
        var toolCalls: Int
        var toolFailed: Int
        /// Model requests tried again (reported, or a failed reply followed by one about the same size), tools run
        /// again after failing, replies the client gave up on, and replies that failed.
        var modelRetries: Int
        var toolReruns: Int
        var cancelled: Int
        var failedReplies: Int
        /// Seconds of the task spent on attempts that failed (failed replies and failed tool calls, overlaps once).
        var lostSeconds: Double
        /// Seconds of work that ran alongside other work: the time running things at once saved.
        var alongsideSeconds: Double
        var read: Int
        var cached: Int
        var written: Int
        /// The context at the first request and after the last one, and what tool answers added to it (each next
        /// prompt less the one before and its answer, after a reply that stopped for a tool). Inferred.
        var contextStart: Int
        var contextEnd: Int
        var toolAnswerTokens: Int
        /// Bytes the tool calls sent and got back, from the calls an MCP Proxy saw, and how many such calls.
        var bytesSent: Int
        var bytesBack: Int
        var bytesCalls: Int
        /// Answer sizes the agent's own reporter sent for calls no proxy saw (its own tools), and how many.
        var reportedBack: Int = 0
        var reportedCalls: Int = 0
        var energy: [Energy]
        var lines: [Line]
    }

    /// What a meter covers, in words.
    static func meterLabel(_ meter: String) -> String {
        switch meter {
        case "chip": return "chip (CPU, GPU, Neural Engine)"
        case "cpu+gpu": return "CPU packages and GPU cards"
        case "gpu": return "GPU cards only"
        case "cpu": return "CPU packages only"
        default: return "metered parts"
        }
    }

    /// The receipt of the task from `start` to `end`: `calls` are the session's model requests, `tools` the joined
    /// tool calls inside the task, `marks` the session's marks.
    static func receipt(start: Date, end: Date, calls: [Call], tools: [ToolCalls.Call], marks: [Mark],
                        power: Power?, machine: String?, others: [Receipt.Activity] = [], ask: Int? = nil) -> Receipt {
        let from = start.addingTimeInterval(-1), to = end.addingTimeInterval(1)
        let inside = calls.filter { $0.end >= from && $0.start <= to }.sorted { $0.start < $1.start }
        let timed = inside.filter { $0.evidence != .unknown && $0.end > $0.start }
        let ordered = tools.sorted { $0.start < $1.start }
        let window = (start, end)
        func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }
        func toolSpan(_ call: ToolCalls.Call) -> (Date, Date) { (date(call.start), date(call.end ?? end.timeIntervalSince1970)) }

        // What failed and was tried again.
        let modelRetries = marks.filter { $0.kind == "retry" && $0.time >= from && $0.time <= to }
        var reruns: [(ToolCalls.Call, ToolCalls.Call)] = []
        for (index, call) in ordered.enumerated() where !call.ok {
            if let again = ordered[(index + 1)...].first(where: { $0.tool == call.tool }) { reruns.append((call, again)) }
        }
        let failedReplies = inside.filter(failed)
        let cancelled = inside.filter { $0.stream?.end == "cancelled" }
        let failedTools = ordered.filter { !$0.ok }
        let lostSpans = timed.filter { failed($0) || $0.stream?.end == "cancelled" }.map { ($0.start, $0.end) } + failedTools.map(toolSpan)
        let lost = union(lostSpans, within: window)

        // Work that ran beside other work: the sum of every span less the time anything ran.
        let spans = timed.map { ($0.start, $0.end) } + ordered.map(toolSpan)
        let clipped = spans.map { span -> Double in max(0, min(span.1, end).timeIntervalSince(max(span.0, start))) }.reduce(0, +)
        let alongside = max(0, clipped - union(spans, within: window))

        // Tokens, and what tool answers added to the context.
        var toolAnswers = 0
        var answerLines: [String] = []
        for (previous, next) in zip(inside, inside.dropFirst()) where isTool(previous.stop) {
            let added = next.prompt - previous.prompt - previous.output
            // A smaller prompt is a compaction or another conversation, not an answer.
            guard added > 0, next.prompt >= previous.prompt else { continue }
            toolAnswers += added
            answerLines.append("\(DigDeeper.clock(next.start)) prompt \(tokens(next.prompt)) after \(tokens(previous.prompt)) + \(tokens(previous.output)) written: \(tokens(added)) from tool answers")
        }
        let read = inside.map(\.prompt).reduce(0, +), cached = inside.map(\.cached).reduce(0, +), written = inside.map(\.output).reduce(0, +)

        // Bytes the MCP Proxy saw.
        let measured = ordered.filter { $0.bytesIn != nil || $0.bytesOut != nil }
        let sent = measured.compactMap(\.bytesIn).reduce(0, +), back = measured.compactMap(\.bytesOut).reduce(0, +)
        let reportedSizes = ordered.filter { $0.reportedBytes != nil }
        let reportedBack = reportedSizes.compactMap(\.reportedBytes).reduce(0, +)

        // Energy over the time the model ran, overlaps once.
        var energy: [Receipt.Energy] = []
        let modelSpans = merged(timed.map { (max($0.start, start), min($0.end, end)) }.filter { $0.1 > $0.0 })
        if let power, !modelSpans.isEmpty, let split = ledger(spans: modelSpans, others: others, power: power) {
            energy.append(Receipt.Energy(machine: machine ?? "", meter: power.meter, wattHours: split.own,
                                         seconds: modelSpans.map { $0.1.timeIntervalSince($0.0) }.reduce(0, +), idleWatts: power.idle,
                                         sharedWattHours: split.shared, sharedWith: split.with,
                                         fine: modelSpans.allSatisfy { power.fine(from: $0.0, to: $0.1) }))
        }

        var lines: [Receipt.Line] = []
        func add(_ key: String, _ label: String, _ text: String, _ evidence: [String]) {
            var rows = evidence
            if rows.count > Breakdown.evidenceLimit {
                rows = Array(rows.prefix(Breakdown.evidenceLimit)) + ["and \(rows.count - Breakdown.evidenceLimit) more"]
            }
            lines.append(Receipt.Line(key: key, label: label, text: text, evidence: rows))
        }
        add("turns", "Turns", count(inside.count, "model request") + ", " + count(ordered.count, "tool call")
                + (failedTools.isEmpty ? "" : " (\(failedTools.count) failed)"),
            inside.map { "\(DigDeeper.clock($0.start)) \($0.model): \(DigDeeper.duration($0.seconds)), \(tokens($0.prompt)) read, \(tokens($0.output)) written" + ($0.stop.map { ", stopped: \($0)" } ?? "") })
        let retryCount = modelRetries.count + reruns.count + cancelled.count
        if retryCount > 0 || !failedReplies.isEmpty {
            var parts: [String] = []
            if !modelRetries.isEmpty { parts.append(count(modelRetries.count, "model retry", "model retries")) }
            if !reruns.isEmpty { parts.append(count(reruns.count, "tool run again after failing", "tools run again after failing")) }
            if !cancelled.isEmpty { parts.append(count(cancelled.count, "reply cancelled", "replies cancelled")) }
            if !failedReplies.isEmpty { parts.append(count(failedReplies.count, "reply failed", "replies failed")) }
            add("retries", "Retries", parts.joined(separator: ", "),
                modelRetries.map { "\(DigDeeper.clock($0.time)) \($0.detail)" }
                + reruns.map { "\(DigDeeper.clock(date($0.0.start))) \($0.0.tool) failed, run again at \(DigDeeper.clock(date($0.1.start)))" }
                + cancelled.map { "\(DigDeeper.clock($0.start)) \($0.model): the client gave up after \(DigDeeper.duration($0.seconds)) (proxy-observed)" }
                + failedReplies.map { "\(DigDeeper.clock($0.start)) \($0.model): \($0.error ?? $0.stop ?? "failed")" })
        }
        if lost >= 0.05 {
            add("lost", "Time on failed attempts", "\(DigDeeper.duration(lost)) of the task went to attempts that failed",
                lostSpans.map { "\(DigDeeper.clock($0.0)) to \(DigDeeper.clock($0.1)), \(DigDeeper.duration($0.1.timeIntervalSince($0.0)))" })
        }
        if alongside >= 0.05 {
            add("alongside", "Ran alongside", "\(DigDeeper.duration(alongside)) of work ran beside other work, counted once in the sentence",
                ["The requests and tool calls together ran \(DigDeeper.duration(clipped)) inside \(DigDeeper.duration(union(spans, within: window))) of the task"])
        }
        if !inside.isEmpty {
            var text = "\(tokens(read)) read"
            if read > 0, cached > 0 { text += " (\(Int((Double(cached) / Double(read) * 100).rounded()))% cached)" }
            text += ", \(tokens(written)) written; context \(tokens(inside.first?.prompt ?? 0)) to \(tokens((inside.last?.prompt ?? 0) + (inside.last?.output ?? 0)))"
            if let ask { text += "; your prompt \(ask) characters" }
            add("tokens", "Tokens", text, [])
        }
        if toolAnswers > 0 {
            add("toolAnswers", "Tool answers", "about \(tokens(toolAnswers)) tokens added to the context (inferred)", answerLines)
        }
        if !measured.isEmpty || !reportedSizes.isEmpty {
            var parts: [String] = []
            if !measured.isEmpty { parts.append("\(bytes(sent)) sent, \(bytes(back)) back in \(count(measured.count, "call")) (proxy-observed)") }
            if !reportedSizes.isEmpty {
                parts.append("\(bytes(reportedBack)) of answers from \(count(reportedSizes.count, "call")) no proxy saw (reporter-confirmed)")
            }
            add("bytes", "Tool bytes", parts.joined(separator: "; "),
                measured.map(toolLine) + reportedSizes.map { "\(DigDeeper.clock(date($0.start))) \($0.tool): answer \(bytes($0.reportedBytes ?? 0)), as the agent said" })
        }
        for line in energy {
            let name = line.machine.isEmpty ? "This machine" : line.machine
            var text = String(format: "%@: %.2f Wh its own above idle, %@", name, line.wattHours, meterLabel(line.meter))
            if line.sharedWattHours >= 0.005 {
                text += String(format: "; %.2f Wh shared with %@, not counted here", line.sharedWattHours, list(line.sharedWith))
            }
            var rows = [String(format: "%@ drew this above its idle %.0f W over the %@ the model ran, from %@, each second once. The meter covers the %@, not the whole machine.",
                               name, line.idleWatts, DigDeeper.duration(line.seconds),
                               line.fine ? "ten-second energy counts" : "minute averages", meterLabel(line.meter))]
            if line.sharedWattHours >= 0.005 {
                rows.append("While \(list(line.sharedWith)) ran on \(line.machine.isEmpty ? "this machine" : line.machine) too, the energy belongs to no one task: it is shown here and left out of this task's figure.")
            }
            add("energy", "Energy", text, rows)
        }

        return Receipt(turns: inside.count, toolCalls: ordered.count, toolFailed: failedTools.count, modelRetries: modelRetries.count,
                       toolReruns: reruns.count, cancelled: cancelled.count, failedReplies: failedReplies.count, lostSeconds: lost,
                       alongsideSeconds: alongside, read: read, cached: cached, written: written,
                       contextStart: inside.first?.prompt ?? 0, contextEnd: (inside.last?.prompt ?? 0) + (inside.last?.output ?? 0),
                       toolAnswerTokens: toolAnswers, bytesSent: sent, bytesBack: back, bytesCalls: measured.count,
                       reportedBack: reportedBack, reportedCalls: reportedSizes.count, energy: energy, lines: lines)
    }

    /// Energy of `spans` split by what else ran on the machine: seconds when only these ran are their own; seconds
    /// when another session's requests ran too are shared, named, and given to neither. Nil when nothing could be told.
    static func ledger(spans: [(Date, Date)], others: [Receipt.Activity], power: Power) -> (own: Double, shared: Double, with: [String])? {
        var own = 0.0, shared = 0.0, told = false
        var with: [String] = []
        for span in merged(spans) {
            let near = others.filter { $0.end > span.0 && $0.start < span.1 }
            var cuts = Set([span.0, span.1])
            for other in near {
                if other.start > span.0 && other.start < span.1 { cuts.insert(other.start) }
                if other.end > span.0 && other.end < span.1 { cuts.insert(other.end) }
            }
            let points = cuts.sorted()
            for (a, b) in zip(points, points.dropFirst()) where b > a {
                guard let wattHours = power.energy(from: a, to: b) else { continue }
                told = true
                let middle = a.addingTimeInterval(b.timeIntervalSince(a) / 2)
                let running = near.filter { $0.start <= middle && $0.end >= middle }
                if running.isEmpty {
                    own += wattHours
                } else {
                    shared += wattHours
                    for other in running where !with.contains(other.who) { with.append(other.who) }
                }
            }
        }
        return told ? (own, shared, with) : nil
    }

    /// "a", "a and b", "a, b and 2 more".
    static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: return "something else"
        case 1: return names[0]
        case 2: return names[0] + " and " + names[1]
        case 3: return names[0] + ", " + names[1] + " and " + names[2]
        default: return names[0] + ", " + names[1] + " and \(names.count - 2) more"
        }
    }

    /// Spans joined where they overlap or touch.
    static func merged(_ spans: [(Date, Date)]) -> [(Date, Date)] {
        var out: [(Date, Date)] = []
        for span in spans.sorted(by: { $0.0 < $1.0 }) {
            if let last = out.last, span.0 <= last.1 {
                out[out.count - 1].1 = max(last.1, span.1)
            } else {
                out.append(span)
            }
        }
        return out
    }

    static func count(_ number: Int, _ one: String, _ many: String? = nil) -> String {
        "\(number) " + (number == 1 ? one : many ?? one + "s")
    }
}
