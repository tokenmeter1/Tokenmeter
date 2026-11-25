import Foundation

/// The token waterfall's source: the pieces of the answers passing through the Engine Proxy right now, held in
/// memory only while someone has switched Watch live on. Nothing here is ever written to disk, logged or sent to
/// another machine with its text. Foundation only.
///
/// - The switch turns itself off 30 minutes after it was turned on, and when nobody has asked for the streams for
///   a minute and a half (the window that watched was closed). Turning it off forgets every stream.
/// - It keeps the latest 8 requests. Each keeps its pieces as ticks (when, what kind, how many characters) and, while
///   the text switch is on, up to 64 KB of their text. A request is forgotten 60 s after it ended.
/// - Text is given only to this machine's own programs (a loopback caller with no forwarding headers); a viewer
///   gets the ticks without it.
final class LiveTap: @unchecked Sendable {
    static let shared = LiveTap()

    static let capacity = 8
    static let textLimit = 65_536
    /// Ticks kept per request; the rest are counted, not kept.
    static let pieceLimit = 20_000
    static let keepAfterEnd: TimeInterval = 60
    static let autoOff: TimeInterval = 30 * 60
    static let idleOff: TimeInterval = 90
    /// The longest `GET /live/streams` holds its answer for news, in seconds.
    static let longestWait = 25.0

    /// One piece of a streamed answer: when it came (ms from the request reaching the proxy), what it carried
    /// ("t" thinking, "a" answer, "x" a tool call), its length in characters, and its text when it is given.
    /// Sent as `[ms, kind, chars]` or `[ms, kind, chars, text]`.
    struct Piece: Codable, Equatable {
        var ms: Int
        var kind: String
        var chars: Int
        var text: String?

        init(ms: Int, kind: String, chars: Int, text: String? = nil) {
            self.ms = ms; self.kind = kind; self.chars = chars; self.text = text
        }

        init(from decoder: Decoder) throws {
            var row = try decoder.unkeyedContainer()
            ms = try row.decode(Int.self)
            kind = try row.decode(String.self)
            chars = try row.decode(Int.self)
            text = row.isAtEnd ? nil : try row.decodeIfPresent(String.self)
        }

        func encode(to encoder: Encoder) throws {
            var row = encoder.unkeyedContainer()
            try row.encode(ms)
            try row.encode(kind)
            try row.encode(chars)
            if let text { try row.encode(text) }
        }
    }

    /// One request, as the waterfall draws it. `pieces` starts at index `from` of the request's pieces: the ones
    /// the caller hasn't seen yet (all of them when it asked with no `since`).
    struct Stream: Codable, Equatable {
        var id: Int
        var server: String
        var model: String
        var client: String
        var listenPort: Int
        var started: Date
        /// Milliseconds to the engine's headers and to the first piece with content.
        var headMs: Int?
        var firstMs: Int?
        /// Set once the request is over: when, how ("done", "cancelled", "cut", "error", "timeout"), and the
        /// engine's own counts where it gave them.
        var endedMs: Int?
        var end: String?
        var prompt: Int?
        var cached: Int?
        var output: Int?
        /// Pieces by kind so far, and characters of each.
        var counts: [String: Int]
        var chars: [String: Int]
        /// Pieces past `pieceLimit` (counted, not kept), and whether the text stopped at `textLimit`.
        var dropped: Int
        var textCut: Bool
        var from: Int
        var pieces: [Piece]
    }

    struct Snapshot: Codable, Equatable {
        var on: Bool
        /// The second switch: keep the pieces' text, for this machine's own programs.
        var text: Bool
        /// Whether this caller is given the text (the text switch is on and it asked from this machine).
        var textShown: Bool
        /// When the switch turns itself off.
        var offAt: Date?
        /// Pass back as `since` to get only what is new.
        var seq: Int
        var streams: [Stream]
        var note: String
    }

    private struct Held {
        var stream: Stream
        var seqs: [Int]
        var textBytes: Int
        var ended: Date?
    }

    private let lock = NSLock()
    private var on = false
    private var textOn = false
    private var offAt: Date?
    private var lastAsked = Date.distantPast
    private var seq = 0
    private var nextID = 1
    private var held: [Held] = []

    init() {}

    // MARK: The switch

    /// Whether the proxy should hand pieces over now. Turns the switch off when its time is up.
    func isOn(now: Date = Date()) -> Bool {
        lock.lock(); defer { lock.unlock() }
        expire(now)
        return on
    }

    /// Turns Watch live (and its text) on or off. On again restarts the 30 minutes.
    @discardableResult
    func set(on: Bool, text: Bool? = nil, now: Date = Date()) -> Snapshot {
        lock.lock()
        if on {
            if !self.on { held = [] }
            self.on = true
            offAt = now.addingTimeInterval(Self.autoOff)
            lastAsked = now
            if let text { textOn = text }
        } else {
            off()
        }
        seq += 1
        lock.unlock()
        return snapshot(since: nil, local: true, now: now)
    }

    /// Off, and everything it held forgotten. Under `lock`.
    private func off() {
        on = false
        textOn = false
        offAt = nil
        held = []
    }

    /// Under `lock`: the switch's time is up, or nobody has asked for a while; requests ended long enough ago.
    private func expire(_ now: Date) {
        if on, let offAt, now >= offAt { off(); seq += 1 }
        if on, now.timeIntervalSince(lastAsked) > Self.idleOff { off(); seq += 1 }
        let before = held.count
        held.removeAll { $0.ended.map { now.timeIntervalSince($0) > Self.keepAfterEnd } ?? false }
        if held.count != before { seq += 1 }
    }

    // MARK: What the proxy hands over

    /// A request starts streaming through the Engine Proxy; nil when Watch live is off.
    func begin(server: String, model: String, client: String, listenPort: Int, started: Date, now: Date = Date()) -> Int? {
        lock.lock(); defer { lock.unlock() }
        expire(now)
        guard on else { return nil }
        let id = nextID
        nextID += 1
        seq += 1
        held.append(Held(stream: Stream(id: id, server: server, model: model, client: client, listenPort: listenPort, started: started,
                                        counts: [:], chars: [:], dropped: 0, textCut: false, from: 0, pieces: []),
                         seqs: [], textBytes: 0))
        // The oldest go first, ended ones before those still running.
        while held.count > Self.capacity {
            if let index = held.firstIndex(where: { $0.ended != nil }) { held.remove(at: index) } else { held.removeFirst() }
        }
        return id
    }

    /// The engine's headers came.
    func head(_ id: Int, at: Date) {
        update(id) { held in held.stream.headMs = held.stream.headMs ?? Self.ms(held.stream.started, at) }
    }

    /// Pieces read off the answer, in order, as (kind, text).
    func pieces(_ id: Int, _ pieces: [(kind: String, text: String)], at: Date) {
        guard !pieces.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        guard on, let index = held.firstIndex(where: { $0.stream.id == id }) else { return }
        let ms = Self.ms(held[index].stream.started, at)
        for piece in pieces {
            seq += 1
            held[index].stream.firstMs = held[index].stream.firstMs ?? ms
            held[index].stream.counts[piece.kind, default: 0] += 1
            held[index].stream.chars[piece.kind, default: 0] += piece.text.count
            guard held[index].stream.pieces.count < Self.pieceLimit else { held[index].stream.dropped += 1; continue }
            var text: String?
            if textOn {
                let bytes = piece.text.utf8.count
                if held[index].textBytes + bytes <= Self.textLimit {
                    text = piece.text
                    held[index].textBytes += bytes
                } else {
                    held[index].stream.textCut = true
                }
            }
            held[index].stream.pieces.append(Piece(ms: ms, kind: piece.kind, chars: piece.text.count, text: text))
            held[index].seqs.append(seq)
        }
    }

    /// The request is over.
    func end(_ id: Int, end: String, model: String = "", prompt: Int?, cached: Int?, output: Int?, at: Date) {
        update(id) { held in
            held.stream.endedMs = Self.ms(held.stream.started, at)
            held.stream.end = end
            if !model.isEmpty { held.stream.model = model }
            held.stream.prompt = prompt.flatMap { $0 > 0 ? $0 : nil }
            held.stream.cached = prompt.flatMap { $0 > 0 ? cached : nil }
            held.stream.output = output.flatMap { $0 > 0 ? $0 : nil }
            held.ended = at
        }
    }

    private func update(_ id: Int, _ change: (inout Held) -> Void) {
        lock.lock(); defer { lock.unlock() }
        guard on, let index = held.firstIndex(where: { $0.stream.id == id }) else { return }
        change(&held[index])
        seq += 1
    }

    private static func ms(_ from: Date, _ to: Date) -> Int { max(0, Int((to.timeIntervalSince(from) * 1000).rounded())) }

    // MARK: What the waterfall reads

    /// The latest change's number, to wait on.
    var revision: Int { lock.lock(); defer { lock.unlock() }; return seq }

    /// The streams held now, with only the pieces newer than `since`. `local` callers (this machine's own
    /// programs) get the text when its switch is on; everyone else gets the ticks.
    func snapshot(since: Int?, local: Bool, now: Date = Date()) -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        expire(now)
        if on { lastAsked = now }
        let shown = on && textOn && local
        let streams = held.map { held -> Stream in
            var stream = held.stream
            let from = since.map { since in held.seqs.firstIndex { $0 > since } ?? held.seqs.count } ?? 0
            stream.from = from
            stream.pieces = Array(held.stream.pieces[from...])
            if !shown { stream.pieces = stream.pieces.map { Piece(ms: $0.ms, kind: $0.kind, chars: $0.chars) } }
            return stream
        }
        let note: String
        if !on {
            note = "Watch live is off. Nothing is kept: switch it on to see the answers passing through the Engine Proxy."
        } else if textOn && !local {
            note = "The text stays on the machine that runs the Engine Proxy; here you see each piece as a tick."
        } else if !textOn {
            note = "Ticks only: switch on Show text to read the pieces on this machine."
        } else {
            note = "Held in memory only, never saved, and forgotten when Watch live turns off."
        }
        return Snapshot(on: on, text: textOn, textShown: shown, offAt: offAt, seq: seq, streams: streams, note: note)
    }

    /// Someone is watching: the switch doesn't go idle.
    private func asked(now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        if on { lastAsked = now }
    }

    /// Waits up to `wait` seconds for something newer than `since`, then answers. Asking keeps the switch on.
    func next(since: Int?, wait: Double, local: Bool) async -> Snapshot {
        let deadline = Date().addingTimeInterval(min(Self.longestWait, max(0, wait)))
        if let since {
            // Asking counts even while waiting, so a long poll never lets the switch go idle.
            asked()
            while revision <= since, Date() < deadline, isOn() {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        return snapshot(since: since, local: local)
    }
}

extension ProxySniffer {
    /// A streamed piece's kind and text, for the waterfall: the same pieces `piece(_:)` counts.
    static func pieceText(_ json: [String: Any]) -> (kind: String, text: String)? {
        guard let phase = piece(json) else { return nil }
        let kind = phase == .thinking ? "t" : phase == .tool ? "x" : "a"
        func string(_ value: Any?) -> String? { (value as? String).flatMap { $0.isEmpty ? nil : $0 } }
        func calls(_ value: Any?) -> String {
            ((value as? [[String: Any]]) ?? []).map { call -> String in
                let function = call["function"] as? [String: Any]
                let name = string(function?["name"]) ?? ""
                let arguments = string(function?["arguments"]) ?? (function?["arguments"]).flatMap {
                    (try? JSONSerialization.data(withJSONObject: $0)).map { String(decoding: $0, as: UTF8.self) }
                } ?? ""
                return name.isEmpty ? arguments : name + (arguments.isEmpty ? "" : " " + arguments)
            }.joined()
        }
        var text = ""
        if let choice = (json["choices"] as? [[String: Any]])?.first {
            let delta = choice["delta"] as? [String: Any]
            switch phase {
            case .tool: text = calls(delta?["tool_calls"])
            case .answer: text = string(delta?["content"]) ?? string(choice["text"]) ?? ""
            case .thinking: text = string(delta?["reasoning_content"]) ?? string(delta?["reasoning"]) ?? ""
            }
        } else if let delta = json["delta"] as? [String: Any] {
            text = string(delta["partial_json"]) ?? string(delta["text"]) ?? string(delta["thinking"]) ?? ""
        } else if let delta = string(json["delta"]) {
            text = delta
        } else {
            let message = json["message"] as? [String: Any]
            switch phase {
            case .tool: text = calls(message?["tool_calls"])
            case .answer: text = string(json["response"]) ?? string(message?["content"]) ?? ""
            case .thinking: text = string(json["thinking"]) ?? string(message?["thinking"]) ?? ""
            }
        }
        return (kind, text)
    }
}
