import Foundation

/// A streamed answer's heartbeat, as the Engine Proxy saw it pass: when the first content came, when the visible
/// answer started (after any thinking), how long it went quiet and where, and how it ended. Foundation only.
///
/// Every figure is proxy-observed: the proxy saw a piece arrive from the engine and handed it on. A piece (an SSE
/// event or an NDJSON line) is not a token, and handing it on is not proof the client got it. The one thing the
/// proxy can see of the client is how long it took to take our bytes (`sendLagMs`).
struct StreamBeat: Codable, Equatable {
    /// How the request ended: "done" (the engine said it finished), "cancelled" (the client went away),
    /// "error" (the engine failed or said so inside the stream), "cut" (the stream closed without a finish
    /// marker), "timeout".
    var end: String
    /// The engine's own finish reason where it gave one: "stop", "length", "tool_calls", "end_turn", …
    var finish: String?
    /// Whether the answer came in pieces. An answer in one piece has only its end.
    var streamed: Bool
    /// Milliseconds from the request reaching the proxy to the engine's headers, the first piece with content
    /// (text, thinking or a tool call), the first piece of visible answer or tool call, and the last piece.
    var headMs: Double?
    var firstContentMs: Double?
    var firstAnswerMs: Double?
    var lastContentMs: Double?
    /// Content pieces handed on.
    var chunks: Int
    /// The longest quiet stretch between content pieces, when it began (ms from the start), and what the stream
    /// was doing before it: "thinking", "answer" or "tool".
    var longestGapMs: Double?
    var gapAtMs: Double?
    var gapPhase: String?
    /// Quiet stretches longer than `threshold(medianMs:)`, how many and their total.
    var stalls: Int
    var stalledMs: Double
    /// The five longest quiet stretches as [start ms, length ms], longest first.
    var top: [[Double]]
    /// The stream's usual time between pieces, in ms.
    var medianGapMs: Double?
    /// The longest wait for the client to take bytes we handed it, in ms.
    var sendLagMs: Double?
    /// Of the pieces, those that carried thinking and those that carried a tool call (the rest were answer text).
    var thinkingChunks: Int? = nil
    var toolChunks: Int? = nil

    enum CodingKeys: String, CodingKey {
        case end = "e", finish = "f", streamed = "s", headMs = "h", firstContentMs = "fc", firstAnswerMs = "fa",
             lastContentMs = "lc", chunks = "n", longestGapMs = "g", gapAtMs = "ga", gapPhase = "gp", stalls = "st",
             stalledMs = "sm", top = "t", medianGapMs = "md", sendLagMs = "sl",
             thinkingChunks = "nt", toolChunks = "nx"
    }

    /// A quiet stretch is a stall when it is longer than 2 s and ten times the stream's usual time between pieces,
    /// so a server that sends several tokens per piece on a steady beat doesn't look frozen.
    static func threshold(medianMs: Double?) -> Double { max(2000, (medianMs ?? 0) * 10) }

    /// Whether the engine said it finished.
    var completed: Bool { end == "done" }
    /// Whether the request belongs in speed figures: cancelled, failed and timed-out requests stay out. A stream
    /// cut off with no finish marker stays in, since some servers never send one.
    var countsForSpeed: Bool { end == "done" || end == "cut" }

    /// The wait to start: the first content, else (an answer with nothing recognised in it) nil.
    var startSeconds: Double? { firstContentMs.map { $0 / 1000 } }

    static let endLabels = ["done": "completed", "cancelled": "cancelled by the client", "error": "engine error",
                            "cut": "cut off (no finish)", "timeout": "timed out"]
    var endLabel: String { Self.endLabels[end] ?? end }

    /// "Started in 0.4 s, then quiet 6.0 s at 12 s in (answer)", or "Waited 6.1 s to start".
    var summary: String {
        var parts: [String] = []
        if let first = firstContentMs {
            let wait = DigDeeper.duration(first / 1000)
            if let answer = firstAnswerMs, answer - first >= 1000 {
                parts.append("first thinking after \(wait), answer after \(DigDeeper.duration(answer / 1000))")
            } else {
                parts.append(first >= 3000 ? "waited \(wait) to start" : "started in \(wait)")
            }
        } else if streamed {
            parts.append("no content")
        }
        if stalls > 0, let gap = longestGapMs, let at = gapAtMs {
            let phase = gapPhase.map { " (\($0))" } ?? ""
            let more = stalls > 1 ? ", \(stalls) stalls, \(DigDeeper.duration(stalledMs / 1000)) in all" : ""
            parts.append("quiet \(DigDeeper.duration(gap / 1000)) at \(DigDeeper.duration(at / 1000)) in\(phase)\(more)")
        }
        if end != "done" { parts.append(endLabel) }
        if let lag = sendLagMs, lag >= 1000 { parts.append("the client stopped reading for \(DigDeeper.duration(lag / 1000))") }
        guard let first = parts.first else { return endLabel.prefix(1).uppercased() + endLabel.dropFirst() }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: ", ")
    }
}

/// Builds a `StreamBeat` as an answer passes, in fixed memory whatever its length.
struct StreamBeatClock {
    enum Phase: String { case thinking, answer, tool }

    private let started: Date
    private(set) var head: Date?
    private var firstContent: Date?
    private var firstAnswer: Date?
    private var lastContent: Date?
    private var lastPhase: Phase?
    private var chunks = 0
    private var thinkingChunks = 0
    private var toolChunks = 0
    /// Gaps between pieces by size, in buckets a quarter of a power of two wide from 1 ms: the median without
    /// keeping every gap.
    private var buckets = [Int](repeating: 0, count: 96)
    /// The longest gaps seen, as (start, length, phase before), at most `keep`.
    private var longest: [(at: Double, length: Double, phase: Phase?)] = []
    private static let keep = 64
    private var lagMs: Double = 0

    init(started: Date) { self.started = started }

    mutating func headers(at time: Date) { if head == nil { head = time } }

    /// Pieces that arrived at `time`: thinking, answer text and tool-call pieces, in that order within the read.
    mutating func content(at time: Date, thinking: Int, answer: Int, tool: Int) {
        let count = thinking + answer + tool
        guard count > 0 else { return }
        if let last = lastContent {
            let gap = time.timeIntervalSince(last) * 1000
            if gap >= 0 { record(gap: gap, at: last.timeIntervalSince(started) * 1000) }
            // Pieces that came in one read have no time between them that we could see.
            for _ in 1..<count { record(gap: 0, at: nil) }
        } else {
            firstContent = time
            for _ in 1..<count { record(gap: 0, at: nil) }
        }
        if firstAnswer == nil, answer + tool > 0 { firstAnswer = time }
        lastContent = time
        chunks += count
        thinkingChunks += thinking
        toolChunks += tool
        lastPhase = tool > 0 ? .tool : answer > 0 ? .answer : .thinking
    }

    /// The client took bytes `ms` after we handed them over.
    mutating func sent(lagMs ms: Double) { lagMs = max(lagMs, ms) }

    private mutating func record(gap: Double, at: Double?) {
        let index = gap < 1 ? 0 : min(buckets.count - 1, 1 + Int(log2(gap) * 4))
        buckets[index] += 1
        guard let at, gap >= 250 else { return }
        if longest.count < Self.keep {
            longest.append((at, gap, lastPhase))
        } else if let low = longest.indices.min(by: { longest[$0].length < longest[$1].length }), longest[low].length < gap {
            longest[low] = (at, gap, lastPhase)
        }
    }

    /// The median gap, from the buckets (the middle of its bucket).
    var medianGapMs: Double? {
        let total = buckets.reduce(0, +)
        guard total > 0 else { return nil }
        var seen = 0
        for (index, count) in buckets.enumerated() {
            seen += count
            if seen * 2 >= total { return index == 0 ? 0 : pow(2, (Double(index - 1) + 0.5) / 4) }
        }
        return nil
    }

    func beat(end: String, finish: String?, streamed: Bool) -> StreamBeat {
        func ms(_ date: Date?) -> Double? { date.map { max(0, ($0.timeIntervalSince(started) * 1000).rounded()) } }
        let median = medianGapMs
        let threshold = StreamBeat.threshold(medianMs: median)
        let stalls = longest.filter { $0.length > threshold }
        let sorted = longest.sorted { $0.length > $1.length }
        let top = sorted.first
        return StreamBeat(end: end, finish: finish, streamed: streamed, headMs: ms(head), firstContentMs: ms(firstContent),
                          firstAnswerMs: ms(firstAnswer), lastContentMs: ms(lastContent), chunks: chunks,
                          longestGapMs: top.map { $0.length.rounded() }, gapAtMs: top.map { $0.at.rounded() }, gapPhase: top?.phase?.rawValue,
                          stalls: stalls.count, stalledMs: stalls.map(\.length).reduce(0, +),
                          top: sorted.prefix(5).map { [($0.at).rounded(), ($0.length).rounded()] },
                          medianGapMs: median.map { ($0 * 10).rounded() / 10 }, sendLagMs: lagMs >= 1 ? lagMs.rounded() : nil,
                          thinkingChunks: chunks > 0 ? thinkingChunks : nil, toolChunks: chunks > 0 ? toolChunks : nil)
    }
}

/// How a set of streamed answers went, for the Performance page: the wait for the first content, the longest
/// quiet stretches, and how many were cancelled or failed. Proxy-observed.
struct StreamSummary: Codable, Equatable {
    /// Requests with a heartbeat, and those that came in pieces.
    var requests: Int
    var streamed: Int
    /// Seconds to the first content: the middle answer, and one in ten waited longer than `slowStart`.
    var typicalStart: Double?
    var slowStart: Double?
    /// Answers with at least one stall, and the longest quiet stretch one in ten went over, in seconds.
    var stalled: Int
    var slowGap: Double?
    var cancelled: Int
    var failed: Int
    var cut: Int
    /// Answers whose client stopped reading for a second or more.
    var clientStalled: Int
    var sentence: String

    init?(_ beats: [StreamBeat]) {
        guard !beats.isEmpty else { return nil }
        requests = beats.count
        let streams = beats.filter(\.streamed)
        streamed = streams.count
        let starts = streams.compactMap(\.firstContentMs).map { $0 / 1000 }
        typicalStart = Stats.percentile(starts, 0.5)
        slowStart = starts.count >= 5 ? Stats.percentile(starts, 0.9) : nil
        stalled = streams.filter { $0.stalls > 0 }.count
        let gaps = streams.compactMap(\.longestGapMs).map { $0 / 1000 }
        slowGap = gaps.count >= 5 ? Stats.percentile(gaps, 0.9) : nil
        cancelled = beats.filter { $0.end == "cancelled" }.count
        failed = beats.filter { $0.end == "error" || $0.end == "timeout" }.count
        cut = beats.filter { $0.end == "cut" }.count
        clientStalled = beats.filter { ($0.sendLagMs ?? 0) >= 1000 }.count
        sentence = ""
        sentence = said()
    }

    /// "Of 214 requests through the Engine Proxy (210 streamed), the first content came in 0.8 s (1 in 10 waited
    /// over 4.2 s); 9 stalled (1 in 10 went quiet for over 3.1 s); 6 were cancelled and 1 failed. Seen at the proxy."
    private func said() -> String {
        func count(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? "1 \(one)" : "\(n) \(many)" }
        var parts: [String] = []
        if let typical = typicalStart {
            parts.append("the first content came in \(DigDeeper.duration(typical))"
                         + (slowStart.map { " (1 in 10 waited over \(DigDeeper.duration($0)))" } ?? ""))
        }
        if streamed > 0 {
            parts.append((stalled == 0 ? "none stalled" : "\(stalled) stalled")
                         + (slowGap.map { " (1 in 10 went quiet for over \(DigDeeper.duration($0)))" } ?? ""))
        }
        var ends: [String] = []
        if cancelled > 0 { ends.append(count(cancelled, "was cancelled", "were cancelled")) }
        if failed > 0 { ends.append(count(failed, "failed", "failed")) }
        if cut > 0 { ends.append(count(cut, "was cut off", "were cut off")) }
        if clientStalled > 0 { ends.append("the client stopped reading during " + count(clientStalled, "answer", "answers")) }
        if !ends.isEmpty { parts.append(ends.count == 1 ? ends[0] : ends.dropLast().joined(separator: ", ") + " and " + ends.last!) }
        let lead = "Of \(count(requests, "request", "requests")) through the Engine Proxy (\(streamed) streamed)"
        return lead + (parts.isEmpty ? "." : ", " + parts.joined(separator: "; ") + ".") + " Seen at the proxy."
    }
}

extension StreamBeat {
    /// The Dig Deeper line: the summary, the longest quiet stretches and the end, labelled proxy-observed.
    var note: String {
        var text = "Through the Engine Proxy (proxy-observed): \(summary)."
        let gaps = top.filter { $0.count == 2 && $0[1] >= 1000 }.prefix(3)
            .map { "\(DigDeeper.duration($0[1] / 1000)) at \(DigDeeper.duration($0[0] / 1000)) in" }
        if !gaps.isEmpty { text += " Longest quiet: " + gaps.joined(separator: ", ") + "." }
        if streamed { text += " \(chunks) pieces; a piece is not a token." }
        text += " Ended: \(endLabel)" + (finish.map { " (\($0))" } ?? "") + "."
        return text
    }
}
