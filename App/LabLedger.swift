import Foundation

/// The Tuning Lab's own requests, kept apart from yours by what they were rather than by when they ran. Each
/// request the lab sends is noted here (its server, when it ended, its tokens); what an engine then counts is
/// matched against those notes and only the rest goes on to Usage, Gizmo and the request log. A short batch test
/// used to keep everything a server counted out while it ran, which was harmless for two minutes but would hide
/// half an hour of your own requests during a workload test.
///
/// Two stores read what an engine counted, each on its own: Usage (`UsageStore.record`) and the request log
/// (`RequestLogStore.add`). Each takes the lab's share once.
///
/// - A row for one request that matches a lab request (same server, ended within `near` seconds, prompt within a
///   tenth or the same answer) is the lab's, and dropped.
/// - A row of totals (several requests between two readings) has the lab's requests that ended in that reading
///   taken out of it; what is left is yours, its timings dropped since they mixed the lab's in.
/// - A row for one request that matches nothing is yours.
struct LabLedger {
    enum Store: Int, CaseIterable { case usage, log }

    struct Sent: Equatable {
        var id: Int
        var server: String
        /// When it was sent and when it ended; nil while it runs.
        var start: Date
        var end: Date?
        var prompt: Int
        var cached: Int
        var output: Int
        /// Which stores have taken it out already.
        var taken: Set<Int> = []
    }

    /// How far apart an engine's row and the lab's end may be and still be the same request, in seconds.
    static let near: TimeInterval = 10
    /// How long a note is kept after its request ended, for engines read seldom.
    static let keep: TimeInterval = 180

    private(set) var sent: [Sent] = []
    private var next = 0

    /// Notes a request about to be sent, with the sizes it was asked for; `finish` puts in what the answer said.
    mutating func begin(server: String, prompt: Int, output: Int, at date: Date = Date()) -> Int {
        next += 1
        sent.append(Sent(id: next, server: server, start: date, end: nil, prompt: prompt, cached: 0, output: output))
        return next
    }

    mutating func finish(_ id: Int, prompt: Int, cached: Int, output: Int, at date: Date = Date()) {
        guard let index = sent.firstIndex(where: { $0.id == id }) else { return }
        sent[index].end = date
        // An answer that said nothing of its usage keeps the sizes it was asked for.
        if prompt > 0 { sent[index].prompt = prompt }
        if prompt > 0 || output > 0 { sent[index].output = output }
        sent[index].cached = min(cached, sent[index].prompt)
    }

    /// Whether any request is noted for the server: nothing to take out otherwise.
    func owes(_ server: String) -> Bool { sent.contains { $0.server == server } }

    /// What of a row `store` read is yours: `requests` requests with these tokens on `server`, counted at `date`.
    /// nil when it was all the lab's.
    mutating func take(_ store: Store, server: String, requests: Int, prompt: Int, cached: Int, output: Int,
                       at date: Date = Date()) -> (requests: Int, prompt: Int, cached: Int, output: Int, mixed: Bool)? {
        prune(date)
        let mark = store.rawValue
        let open = sent.indices.filter { sent[$0].server == server && !sent[$0].taken.contains(mark) }
        guard !open.isEmpty else { return (requests, prompt, cached, output, false) }
        if requests <= 1 {
            // One request: the lab's when one of its requests looks like it.
            func alike(_ note: Sent) -> Bool {
                let when = note.end ?? date
                guard abs(when.timeIntervalSince(date)) <= Self.near || (note.end == nil && note.start <= date) else { return false }
                if note.prompt > 0, prompt > 0, abs(Double(note.prompt - prompt)) <= max(16, Double(note.prompt) * 0.1) { return true }
                return note.output > 0 && note.output == output
            }
            guard let index = open.first(where: { alike(sent[$0]) }) else { return (requests, prompt, cached, output, false) }
            sent[index].taken.insert(mark)
            return nil
        }
        // Totals: the lab's requests that had ended by then (or were running) come out of them, oldest first.
        var left = (requests: requests, prompt: prompt, cached: cached, output: output)
        var tookAny = false
        for index in open where left.requests > 0 && sent[index].start <= date.addingTimeInterval(Self.near) {
            let note = sent[index]
            left.requests -= 1
            left.prompt = max(0, left.prompt - note.prompt)
            left.cached = min(max(0, left.cached - note.cached), left.prompt)
            left.output = max(0, left.output - note.output)
            sent[index].taken.insert(mark)
            tookAny = true
        }
        guard left.requests > 0, left.prompt + left.output > 0 else { return tookAny ? nil : (requests, prompt, cached, output, false) }
        return (left.requests, left.prompt, left.cached, left.output, tookAny)
    }

    /// Forgets requests every store has taken, and those that ended long ago.
    mutating func prune(_ now: Date = Date()) {
        let all = Set(Store.allCases.map(\.rawValue))
        sent.removeAll { note in
            note.taken == all || (note.end.map { now.timeIntervalSince($0) > Self.keep } ?? (now.timeIntervalSince(note.start) > 4 * 3600))
        }
    }
}
