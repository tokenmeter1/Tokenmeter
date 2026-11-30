import Foundation

/// The token waterfall as the views draw it: the latest answer from `GET /live/streams` merged with what came
/// before (each answer brings only the new pieces), and each request turned into a lane. One lane holds the wait
/// to start, a tick per streamed piece coloured by kind, the freezes, and a line that says where it stands.
/// Foundation only, shared by the Mac app; Linux/kde/ui/LiveWaterfall.js and web/app.js do the same in JavaScript.
struct LiveWaterfall: Equatable {
    var on = false
    var text = false
    var textShown = false
    var offAt: Date?
    var note = ""
    /// Pass back as `since`; nil until the first answer.
    var seq: Int?
    private(set) var streams: [LiveTap.Stream] = []

    /// The seconds the lanes show, ending now.
    static let window = 24.0

    /// Takes the next answer. A request it doesn't list is gone; one whose pieces don't follow on from what is
    /// held (a missed answer) is taken whole on the next ask, by asking again without `since`.
    mutating func merge(_ snapshot: LiveTap.Snapshot) {
        on = snapshot.on
        text = snapshot.text
        textShown = snapshot.textShown
        offAt = snapshot.offAt
        note = snapshot.note
        var next: [LiveTap.Stream] = []
        var whole = true
        for stream in snapshot.streams {
            var merged = stream
            if let held = streams.first(where: { $0.id == stream.id }) {
                if stream.from <= held.pieces.count {
                    merged.pieces = Array(held.pieces.prefix(stream.from)) + stream.pieces
                } else {
                    whole = false
                    merged.pieces = held.pieces
                }
            } else if stream.from > 0 {
                whole = false
            }
            merged.from = 0
            next.append(merged)
        }
        streams = next
        seq = whole ? snapshot.seq : nil
    }

    struct Lane: Equatable, Identifiable {
        var id: Int
        var title: String
        var detail: String
        var started: Date
        var firstMs: Int?
        var endedMs: Int?
        /// [ms, kind] for each piece kept.
        var ticks: [(ms: Int, kind: String)]
        /// Quiet stretches over the stall threshold, as (from ms, length ms); the last may still be going on.
        var freezes: [(ms: Int, length: Int)]
        var status: String
        var when: String
        /// "red" (cancelled, failed), "amber" (frozen now, cut), "green" (finished), "" while it writes.
        var tone: String
        /// The latest text, for this machine only.
        var tail: String

        static func == (a: Lane, b: Lane) -> Bool {
            a.id == b.id && a.status == b.status && a.when == b.when && a.ticks.count == b.ticks.count && a.tail == b.tail
                && a.freezes.count == b.freezes.count && a.endedMs == b.endedMs
        }
    }

    /// The lanes, newest first, as they stand at `now`.
    func lanes(now: Date = Date()) -> [Lane] {
        streams.reversed().map { lane($0, now: now) }
    }

    func lane(_ stream: LiveTap.Stream, now: Date) -> Lane {
        let nowMs = Int(now.timeIntervalSince(stream.started) * 1000)
        let ticks = stream.pieces.map { (ms: $0.ms, kind: $0.kind) }
        var gaps: [Int] = []
        for index in ticks.indices.dropFirst() { gaps.append(ticks[index].ms - ticks[index - 1].ms) }
        let median = gaps.isEmpty ? nil : Double(gaps.sorted()[gaps.count / 2])
        let threshold = Int(StreamBeat.threshold(medianMs: median))
        var freezes: [(ms: Int, length: Int)] = []
        for index in ticks.indices.dropFirst() where ticks[index].ms - ticks[index - 1].ms > threshold {
            freezes.append((ticks[index - 1].ms, ticks[index].ms - ticks[index - 1].ms))
        }
        let end = stream.endedMs ?? nowMs
        var frozenNow = false
        if let last = ticks.last, stream.end == nil, end - last.ms > threshold {
            freezes.append((last.ms, end - last.ms))
            frozenNow = true
        }

        let pieces = stream.counts.values.reduce(0, +)
        let written = stream.output.map { "\(XRay.kTokens($0)) written" } ?? "\(pieces) piece\(pieces == 1 ? "" : "s")"
        var status: String, tone = ""
        switch stream.end {
        case "done"?: status = "completed · " + written; tone = "green"
        case "cancelled"?: status = "cancelled by the client"; tone = "red"
        case "cut"?: status = "cut off with no finish · " + written; tone = "amber"
        case "timeout"?: status = "timed out"; tone = "red"
        case let other?: status = other == "error" ? "failed" : other; tone = "red"
        case nil:
            if ticks.isEmpty && pieces == 0 {
                status = "waiting to start · " + Self.seconds(nowMs)
            } else if frozenNow, let last = freezes.last {
                status = "frozen " + Self.seconds(last.length) + " at " + Self.seconds(last.ms); tone = "amber"
            } else {
                let kind = ticks.last?.kind ?? "a"
                status = (kind == "t" ? "thinking" : kind == "x" ? "calling a tool" : "writing") + " · \(pieces) piece\(pieces == 1 ? "" : "s")"
                if let last = freezes.last { status += " · froze " + Self.seconds(last.length) + " at " + Self.seconds(last.ms) }
            }
        }
        var when = ""
        if let ended = stream.endedMs {
            let ago = max(0, nowMs - ended) / 1000
            when = "ended \(ago) s ago"
        } else if let first = stream.firstMs {
            when = "first piece at " + Self.seconds(first)
        }

        var detail = [stream.model.isEmpty ? nil : stream.model]
        if let prompt = stream.prompt {
            detail.append("\(XRay.kTokens(prompt)) prompt" + (stream.cached.map { $0 > 0 ? ", \(XRay.kTokens($0)) cached" : ", 0 cached" } ?? ""))
        }
        if stream.dropped > 0 { detail.append("\(stream.dropped) more pieces not drawn") }
        let text = stream.pieces.compactMap(\.text).joined()
        var tail = text.count > 160 ? "…" + String(text.suffix(160)) : text
        tail = tail.replacingOccurrences(of: "\n", with: " ")
        if stream.textCut { tail += " (text stopped at 64 KB)" }
        return Lane(id: stream.id, title: stream.machine.map { stream.client + " · " + $0 } ?? stream.client, detail: detail.compactMap { $0 }.joined(separator: " · "), started: stream.started,
                    firstMs: stream.firstMs, endedMs: stream.endedMs, ticks: ticks, freezes: freezes, status: status, when: when,
                    tone: tone, tail: tail)
    }

    /// "Turns off in 28 min · nothing is kept", for the switch's line.
    func switchLine(now: Date = Date()) -> String {
        guard on else { return "Off. Nothing is kept." }
        let minutes = offAt.map { max(1, Int(($0.timeIntervalSince(now) / 60).rounded(.up))) }
        return (minutes.map { "turns off in \($0) min · " } ?? "") + "nothing is kept"
    }

    static func seconds(_ ms: Int) -> String {
        ms < 1000 ? "\(ms) ms" : ms < 60_000 ? String(format: "%.1f s", Double(ms) / 1000) : "\(ms / 60_000) min \((ms / 1000) % 60) s"
    }
}
