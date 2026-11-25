import Foundation

/// Where a task's tokens went: what went into its prompts (the context it started with, your ask, earlier turns sent
/// again, tool answers), how they were read (from the cache, read new, or read again because the cache was lost),
/// what came out (thinking, answer, tool calls) and what was thrown away (replies cancelled, failed or cut off).
///
/// Worked out at read time from the request rows and replies already saved; nothing new is kept. Every band says how
/// it is known: exact where a row or reply gave the number, estimated where it is inferred (prompt growth after a
/// tool call, an output split by streamed pieces), and which witness gave it: proxy-observed (the Engine Proxy),
/// reporter-confirmed (the agent's reporter) or engine-reported (the engine's own log). The sums add up: the inputs
/// and the reads each total every prompt token read, the outputs and the waste every token written.
extension XRay {
    struct TokenFlow: Codable, Equatable {
        struct Band: Codable, Equatable {
            /// Inputs: "start", "ask", "turns", "tools", "added". Reads: "hit", "new", "lost", "read" (the cache not
            /// reported). Outputs: "thinking", "answer", "tool", "written" (not split). Waste: "cancelled", "failed", "cut".
            var key: String
            var label: String
            var tokens: Int
            /// Seconds of the model's wait it cost: reads only, from each call's wait for its first token.
            var seconds: Double?
            /// Part of it is inferred rather than counted.
            var estimated: Bool
            /// "proxy-observed", "reporter-confirmed", "engine-reported", or several joined by " + ".
            var witness: String
            /// Model calls it is made of.
            var calls: Int
            var evidence: [String]
        }

        /// Tokens that went from an input to a read band.
        struct Link: Codable, Equatable {
            var from: String
            var to: String
            var tokens: Int
        }

        var inputs: [Band]
        var reads: [Band]
        var outputs: [Band]
        var waste: [Band]
        var links: [Link]
        /// Every prompt token read and every token written, over the calls that gave counts.
        var read: Int
        var written: Int
        var calls: Int
        /// Model calls in the task that gave no token counts at all.
        var uncounted: Int
        /// Whether any call said what it found in the cache; without it there is no hit, lost or new.
        var cacheKnown: Bool
        var sentence: String
        /// What the flow can't tell, in words (rejected drafts, calls without counts).
        var notes: [String]

        var all: [Band] { inputs + reads + outputs + waste }
        func band(_ key: String) -> Band? { all.first { $0.key == key } }
    }

    /// Fewer prompt tokens than this lost from the cache isn't called a loss (as Dig Deeper's cache check).
    static let lostFloor = 256

    /// The flow of the task from `start` to `end`: `calls` are the session's model requests, `ask` the length of your
    /// prompt in characters when the agent's reporter said. Nil when no call in the task gave token counts.
    static func tokenFlow(start: Date, end: Date, calls: [Call], ask: Int? = nil) -> TokenFlow? {
        let from = start.addingTimeInterval(-1), to = end.addingTimeInterval(1)
        let inside = calls.filter { $0.end >= from && $0.start <= to }.sorted { $0.start < $1.start }
        let counted = inside.filter { $0.prompt > 0 || $0.output > 0 }
        guard !counted.isEmpty else { return nil }
        let cacheKnown = counted.contains { $0.cached > 0 || ($0.cacheWritten ?? 0) > 0 }

        // Running totals for each band: tokens, the estimated part, seconds, witnesses and evidence.
        struct Tally {
            var tokens = 0, estimated = 0
            var seconds: Double?
            var witnesses: [String] = []
            var calls = Set<Int>()
            var evidence: [String] = []
        }
        var tallies: [String: Tally] = [:]
        var links: [String: Int] = [:]
        var number = 0
        func add(_ key: String, _ tokens: Int, estimated: Bool = false, seconds: Double? = nil, call: Call, _ line: String? = nil) {
            // A band with no tokens is kept only for thrown-away replies, which count as replies even when empty.
            guard tokens > 0 || ["cancelled", "failed", "cut"].contains(key) else { return }
            var tally = tallies[key] ?? Tally()
            tally.tokens += max(0, tokens)
            if estimated { tally.estimated += max(0, tokens) }
            if let seconds { tally.seconds = (tally.seconds ?? 0) + seconds }
            let witness = witnessLabel(call)
            if !tally.witnesses.contains(witness) { tally.witnesses.append(witness) }
            tally.calls.insert(number)
            if let line { tally.evidence.append(line) }
            tallies[key] = tally
        }

        var lostCalls: [Int] = []
        var acceptances: [Double] = []
        var previous: Call?
        for (offset, call) in counted.enumerated() {
            number = offset + 1
            let at = DigDeeper.clock(call.start)
            let prompt = max(0, call.prompt), cached = min(max(0, call.cached), prompt)
            if let acceptance = call.acceptance { acceptances.append(acceptance) }

            // What went in: the parts of this prompt, in the order a cache would hold them.
            var parts: [(key: String, tokens: Int)] = []
            if let previous {
                let carried = previous.prompt + (failed(previous) ? 0 : previous.output)
                if prompt >= previous.prompt {
                    let earlier = min(prompt, carried)
                    let added = prompt - earlier
                    parts.append(("turns", earlier))
                    if added > 0 {
                        let key = isTool(previous.stop) ? "tools" : "added"
                        parts.append((key, added))
                        add(key, added, estimated: true, call: call,
                            "Call \(number) at \(at): prompt \(kTokens(prompt)) after \(kTokens(previous.prompt)) + \(kTokens(failed(previous) ? 0 : previous.output)) written: \(kTokens(added)) new"
                                + (key == "tools" ? " from tool answers" : ""))
                    }
                    add("turns", earlier, call: call)
                } else {
                    // A smaller prompt: the context was compacted, or a new conversation began.
                    parts.append(("turns", prompt))
                    add("turns", prompt, call: call, "Call \(number) at \(at): prompt \(kTokens(prompt)), smaller than the call before (\(kTokens(previous.prompt))): compacted")
                }
            } else {
                let askTokens = ask.map { min(prompt, Int((Double($0) / 4).rounded())) } ?? 0
                if askTokens > 0 {
                    parts.append(("ask", askTokens))
                    add("ask", askTokens, estimated: true, call: call,
                        "Your prompt: \(ask ?? 0) characters, about \(kTokens(askTokens)) tokens at 4 characters a token")
                }
                parts.insert(("start", prompt - askTokens), at: 0)
                add("start", prompt - askTokens, call: call,
                    "Call 1 at \(at): \(kTokens(prompt)) prompt tokens: the system prompt, the tools and any conversation before the task")
            }

            // How it was read: from the cache, read again after the cache lost it, or read new.
            var lost = 0
            // Only a prompt that grew from the one before can have lost it: a smaller one was compacted.
            if cacheKnown, let previous, previous.server == call.server, previous.model == call.model, prompt >= previous.prompt {
                let reusable = min(previous.prompt, prompt)
                if cached < reusable / 2, reusable - cached >= lostFloor { lost = reusable - cached }
            }
            let fresh = prompt - cached
            // Reading time: the wait for the first token shared over the tokens read new (the queue included).
            let perToken = call.firstToken.flatMap { wait in fresh >= 32 ? wait / Double(fresh) : nil }
            if cacheKnown {
                if cached > 0 { add("hit", cached, call: call, "Call \(number) at \(at): \(kTokens(cached)) of \(kTokens(prompt)) from the cache") }
                if lost > 0 {
                    lostCalls.append(number)
                    add("lost", lost, estimated: true, seconds: perToken.map { $0 * Double(lost) }, call: call,
                        "Call \(number) at \(at): \(kTokens(prompt)) prompt, \(kTokens(cached)) cached, though call \(number - 1) had sent \(kTokens(previous?.prompt ?? 0)) of it: \(kTokens(lost)) read again"
                            + (perToken.map { ", about \(DigDeeper.duration($0 * Double(lost)))" } ?? ""))
                }
                if fresh - lost > 0 {
                    add("new", fresh - lost, seconds: perToken.map { $0 * Double(fresh - lost) }, call: call,
                        "Call \(number) at \(at): \(kTokens(fresh - lost)) read new" + (perToken.map { ", about \(DigDeeper.duration($0 * Double(fresh - lost)))" } ?? ""))
                }
            } else if prompt > 0 {
                add("read", prompt, seconds: perToken.map { $0 * Double(prompt) }, call: call,
                    "Call \(number) at \(at): \(kTokens(prompt)) read; the engine didn't say how many came from its cache")
            }

            // Which inputs went to which read: the cache holds the front of the prompt, so the earliest parts fill
            // the hits, then the loss (only earlier turns can be lost), then what was read new.
            var remaining = cacheKnown ? [("hit", cached), ("lost", lost), ("new", fresh - lost)] : [("read", prompt)]
            for part in parts {
                var left = part.tokens
                for index in remaining.indices where left > 0 && remaining[index].1 > 0 {
                    let take = min(left, remaining[index].1)
                    links["\(part.key)>\(remaining[index].0)", default: 0] += take
                    remaining[index].1 -= take
                    left -= take
                }
            }

            // What came out, or was thrown away.
            let output = max(0, call.output)
            let ending = call.stream?.end
            let wasteKey: String? = ending == "cancelled" ? "cancelled"
                : failed(call) || ending == "error" || ending == "timeout" ? "failed"
                : ending == "cut" || ["length", "max_tokens"].contains((call.stop ?? "").lowercased()) ? "cut" : nil
            if let wasteKey {
                let what = ["cancelled": "cancelled by the client", "failed": call.error ?? call.stop ?? "failed", "cut": "cut off at the length limit"][wasteKey] ?? wasteKey
                add(wasteKey, output, call: call, "Call \(number) at \(at): \(kTokens(output)) written, then \(what); its \(kTokens(prompt)) prompt tokens were read for it too")
            } else if output > 0 {
                let thinkingPieces = call.stream?.thinkingChunks, toolPieces = call.stream?.toolChunks
                let pieces = call.stream?.chunks ?? 0
                if let reasoning = call.reasoning.map({ min($0, output) }) {
                    // The engine counted the thinking; the rest is split by pieces, else by why the reply stopped.
                    let rest = output - reasoning
                    if reasoning > 0 { add("thinking", reasoning, call: call, "Call \(number) at \(at): \(kTokens(reasoning)) of \(kTokens(output)) spent thinking, as the reply counted") }
                    let answerPieces = pieces - (thinkingPieces ?? 0) - (toolPieces ?? 0)
                    if let toolPieces, answerPieces + toolPieces > 0 {
                        let tool = Int((Double(rest) * Double(toolPieces) / Double(answerPieces + toolPieces)).rounded())
                        add("tool", tool, estimated: true, call: call)
                        add("answer", rest - tool, estimated: true, call: call)
                    } else {
                        add(isTool(call.stop) ? "tool" : "answer", rest, estimated: isTool(call.stop), call: call)
                    }
                } else if let thinkingPieces, let toolPieces, pieces > 0 {
                    let thinking = Int((Double(output) * Double(thinkingPieces) / Double(pieces)).rounded())
                    let tool = Int((Double(output) * Double(toolPieces) / Double(pieces)).rounded())
                    add("thinking", thinking, estimated: true, call: call,
                        "Call \(number) at \(at): \(pieces) pieces streamed, \(thinkingPieces) thinking and \(toolPieces) tool call; \(kTokens(output)) written split the same way")
                    add("tool", tool, estimated: true, call: call)
                    add("answer", output - thinking - tool, estimated: true, call: call)
                } else {
                    add("written", output, call: call, "Call \(number) at \(at): \(kTokens(output)) written; nothing said how much was thinking")
                }
            }
            previous = call
        }

        func band(_ key: String, _ label: String) -> TokenFlow.Band? {
            guard let tally = tallies[key] else { return nil }
            return TokenFlow.Band(key: key, label: label, tokens: tally.tokens, seconds: tally.seconds.map { ($0 * 10).rounded() / 10 },
                                  estimated: tally.estimated > 0, witness: tally.witnesses.joined(separator: " + "), calls: tally.calls.count,
                                  evidence: Array(tally.evidence.prefix(Breakdown.evidenceLimit))
                                      + (tally.evidence.count > Breakdown.evidenceLimit ? ["and \(tally.evidence.count - Breakdown.evidenceLimit) more"] : []))
        }
        let inputs = [band("start", "Context at the start"), band("ask", "Your ask"), band("turns", "Earlier turns"),
                      band("tools", "Tool answers"), band("added", "Other new messages")].compactMap { $0 }
        let reads = [band("hit", "Cache hit"), band("new", "Read new"), band("lost", "Cache lost, read again"),
                     band("read", "Read (cache not reported)")].compactMap { $0 }
        let outputs = [band("thinking", "Thinking"), band("answer", "Answer"), band("tool", "Tool calls"),
                       band("written", "Written, not split")].compactMap { $0 }
        let waste = [band("cancelled", "Cancelled replies"), band("failed", "Failed replies"),
                     band("cut", "Cut off at the limit")].compactMap { $0 }
        let order = ["start", "ask", "turns", "tools", "added"], targets = ["hit", "new", "lost", "read"]
        var linkList: [TokenFlow.Link] = []
        for source in order {
            for target in targets {
                if let tokens = links["\(source)>\(target)"], tokens > 0 { linkList.append(TokenFlow.Link(from: source, to: target, tokens: tokens)) }
            }
        }

        let read = counted.map { max(0, $0.prompt) }.reduce(0, +), written = counted.map { max(0, $0.output) }.reduce(0, +)
        var notes: [String] = []
        let uncounted = inside.count - counted.count
        if uncounted > 0 { notes.append("\(count(uncounted, "model call")) in this task gave no token counts, so \(uncounted == 1 ? "it isn't" : "they aren't") in the flow.") }
        if !acceptances.isEmpty {
            let mean = acceptances.reduce(0, +) / Double(acceptances.count)
            notes.append(String(format: "A draft model guessed ahead on %@ (%.0f%% of its guesses accepted). The engine doesn't count drafted tokens per request, so the rejected ones aren't shown.",
                                count(acceptances.count, "call"), mean * 100))
        }
        if !cacheKnown { notes.append("No call said how many prompt tokens came from the cache, so hits and losses can't be told.") }

        var flow = TokenFlow(inputs: inputs, reads: reads, outputs: outputs, waste: waste, links: linkList, read: read, written: written,
                             calls: counted.count, uncounted: uncounted, cacheKnown: cacheKnown, sentence: "", notes: notes)
        flow.sentence = sentence(flow, lostCalls: lostCalls)
        return flow
    }

    /// "Read 66.8k tokens, wrote 5.2k; 55% came from the cache. 21.4k were read again because the cache was lost
    /// before call 3, about 26 s of reading."
    static func sentence(_ flow: TokenFlow, lostCalls: [Int]) -> String {
        var text = "Read \(kTokens(flow.read)) tokens, wrote \(kTokens(flow.written))"
        if let hit = flow.band("hit"), flow.read > 0 {
            text += "; \(Int((Double(hit.tokens) / Double(flow.read) * 100).rounded()))% came from the cache"
        }
        text += "."
        if let lost = flow.band("lost") {
            let which = lostCalls.count == 1 ? "call \(lostCalls[0])"
                : "calls " + lostCalls.dropLast().map(String.init).joined(separator: ", ") + " and \(lostCalls.last ?? 0)"
            text += " \(kTokens(lost.tokens)) were read again because the cache was lost before \(which)"
            text += (lost.seconds.map { ", about \(DigDeeper.duration($0)) of reading" } ?? "") + "."
        } else if let tools = flow.band("tools"), flow.read > 0, Double(tools.tokens) >= Double(flow.read) * 0.2 {
            text += " Tool answers added about \(kTokens(tools.tokens)) to the context, read again on every turn after."
        }
        let thrown = flow.waste.map(\.tokens).reduce(0, +)
        if !flow.waste.isEmpty {
            let what = flow.waste.map { band -> String in
                let replies = count(band.calls, "reply", "replies")
                switch band.key {
                case "cancelled": return replies + " cancelled"
                case "failed": return replies + " failed"
                default: return replies + " cut off"
                }
            }
            text += " " + (what.count == 1 ? what[0] : what.dropLast().joined(separator: ", ") + " and " + (what.last ?? ""))
            text += thrown > 0 ? ", throwing away \(kTokens(thrown)) written." : "."
        }
        return text
    }

    /// "proxy-observed", "reporter-confirmed" or "engine-reported", by who told us of the call.
    static func witnessLabel(_ call: Call) -> String {
        switch call.witness {
        case "reporter": return "reporter-confirmed"
        case "proxy": return "proxy-observed"
        case "engine": return "engine-reported"
        default: return call.stream != nil ? "proxy-observed" : "engine-reported"
        }
    }

    /// "950", "8.5k", "214k", "1.2M".
    static func kTokens(_ count: Int) -> String {
        let value = Double(count)
        if count < 1000 { return "\(count)" }
        if count < 100_000 { return String(format: "%.1fk", value / 1000) }
        if count < 1_000_000 { return String(format: "%.0fk", value / 1000) }
        return String(format: "%.1fM", value / 1_000_000)
    }
}

extension XRay.TokenFlow {
    /// Where each band and ribbon sits in a drawing `height` tall: inputs in column 0, reads in column 1, outputs and
    /// what was thrown away in column 2. Columns 0 and 1 share one scale (they total the same tokens); column 2 is
    /// drawn `outScale` times larger, as a task writes far less than it reads. The same in the KDE app and on the web.
    struct Layout: Equatable {
        struct Node: Equatable {
            var key: String
            var column: Int
            var y: Double
            var height: Double
        }
        struct Ribbon: Equatable {
            var from: String
            var to: String
            /// Top of the ribbon at its source and at its target, and its thickness.
            var y0: Double
            var y1: Double
            var height: Double
        }
        var nodes: [Node]
        var ribbons: [Ribbon]
        var outScale: Int

        func node(_ key: String) -> Node? { nodes.first { $0.key == key } }
    }

    func layout(height: Double, gap: Double = 8, minimum: Double = 2) -> Layout {
        let columns = [inputs, reads, outputs + waste]
        let most = Double(max(1, columns.map(\.count).max() ?? 1) - 1)
        let room = max(1, height - gap * most)
        let scale = room / Double(max(1, read))
        let outScale = written > 0 ? Swift.max(1, Swift.min(8, Int(Double(read) * 0.6 / Double(written)))) : 1
        var nodes: [Layout.Node] = []
        for (column, bands) in columns.enumerated() {
            var y = 0.0
            let factor = column == 2 ? scale * Double(outScale) : scale
            for band in bands {
                let h = Swift.max(minimum, Double(band.tokens) * factor)
                nodes.append(Layout.Node(key: band.key, column: column, y: y, height: h))
                y += h + gap
            }
        }
        var used: [String: Double] = [:]
        var ribbons: [Layout.Ribbon] = []
        for link in links {
            guard let source = nodes.first(where: { $0.key == link.from && $0.column == 0 }),
                  let target = nodes.first(where: { $0.key == link.to && $0.column == 1 }) else { continue }
            let h = Double(link.tokens) * scale
            ribbons.append(Layout.Ribbon(from: link.from, to: link.to, y0: source.y + (used["0" + link.from] ?? 0),
                                         y1: target.y + (used["1" + link.to] ?? 0), height: h))
            used["0" + link.from, default: 0] += h
            used["1" + link.to, default: 0] += h
        }
        return Layout(nodes: nodes, ribbons: ribbons, outScale: outScale)
    }

    /// A band's figure in words: "21.4k, about 26 s of reading".
    static func figure(_ band: Band) -> String {
        XRay.kTokens(band.tokens) + (band.seconds.map { $0 >= 0.05 ? ", about \(DigDeeper.duration($0)) of reading" : "" } ?? "")
    }
}
