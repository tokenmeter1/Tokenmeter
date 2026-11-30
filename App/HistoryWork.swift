import Foundation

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
            queue.async { continuation.resume(returning: work()) }
        }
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
