import Foundation

#if canImport(Glibc)
@_silgen_name("malloc_trim") private func malloc_trim(_ pad: Int) -> Int32
#endif

/// The line the work-history answers are worked out on: the session list, one session's story, the tool stats and
/// the comparison of alike tasks. Telling a busy month of sessions takes seconds, and on the service's main line
/// that held up everything else it answers (the live figures waited seven seconds behind a first Sessions read).
/// The main line now only gathers what an answer is made from (`XRaySource.Inputs`: arrays, handed over as they
/// are) and takes the finished answer back; the telling happens here, one answer at a time, so a second question
/// finds what the first already told (`XRaySource` keeps the digests).
enum HistoryWork {
    static let queue: DispatchQueue = {
        let queue = DispatchQueue(label: "tokenmeter.history", qos: .userInitiated)
        queue.setSpecific(key: onLine, value: true)
        return queue
    }()

    /// Works `work` out on the history line and gives its result back, leaving the caller's line free meanwhile.
    static func run<T>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: work())
                tidy()
            }
        }
    }

    /// Hands memory that a long answer needed and let go of back to the system. (glibc keeps freed memory for the
    /// next asking by default: after one read of a month the service would stay hundreds of megabytes large.)
    static func tidy() {
        #if canImport(Glibc)
        _ = malloc_trim(0)
        #endif
    }

    private static let onLine = DispatchSpecificKey<Bool>()

    /// Whether the caller is on the history line.
    static var here: Bool { DispatchQueue.getSpecific(key: onLine) == true }

    /// Something small only the main line knows (a machine's minutes, an agent's tool servers), read from the
    /// history line or from the main line itself: the two lines the answers are worked out on. The history line
    /// never holds a lock while it asks, and the main line never waits for the history line, so the two can't wait
    /// on each other.
    static func onMain<T>(_ read: @MainActor () -> T) -> T {
        if here { return DispatchQueue.main.sync { MainActor.assumeIsolated(read) } }
        return MainActor.assumeIsolated(read)
    }
}

/// A value several lines read and change, one at a time.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func with<T>(_ body: (inout Value) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

/// Reading further back than the service holds in memory, without the main line waiting for the disk.
///
/// The request log and the agents' replies keep their last days in memory and the rest in the database. What a
/// page is told from is gathered on the main line, where the stores live; a question that reaches back before the
/// window has that stretch read here first, on the history line, and lent to the stores for just the gathering.
enum HistoryReach {
    /// Runs `body` on the main line with the saved requests from `requests` on and the saved replies from
    /// `replies` on at hand (nil: that store isn't asked beyond its window). From the history line the database is
    /// read there; from the main line itself, `body` runs as it is and a store reads what it lacks when asked.
    static func lending<T>(requests: Double? = nil, replies: Double? = nil, until: Double = .infinity, _ body: @MainActor () -> T) -> T {
        guard HistoryWork.here else { return HistoryWork.onMain(body) }
        let starts = HistoryWork.onMain { (RequestLogStore.shared.windowStart, AgentHistoryStore.shared.windowStart) }
        var rows: RequestLogStore.Lent?, told: AgentHistoryStore.Lent?
        if let since = requests, since < starts.0 {
            let saved = RequestLogStore.Reach(window: [], windowStart: starts.0).rows(since: since, until: min(until, starts.0)).filter { $0.time < starts.0 }
            rows = RequestLogStore.Lent(since: since, until: min(until, starts.0), rows: saved)
        }
        if let since = replies, since < starts.1 {
            let saved = AgentHistoryStore.Reach(window: [], windowStart: starts.1).replies(since: since, until: min(until, starts.1)).filter { $0.time < starts.1 }
            told = AgentHistoryStore.Lent(since: since, until: min(until, starts.1), replies: saved)
        }
        return HistoryWork.onMain {
            RequestLogStore.shared.lent = rows
            AgentHistoryStore.shared.lent = told
            defer {
                RequestLogStore.shared.lent = nil
                AgentHistoryStore.shared.lent = nil
            }
            return body()
        }
    }
}
