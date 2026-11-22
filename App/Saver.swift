import Foundation

/// One place that writes the files which change while a model works (usage, Gizmo, Insights). Each store says
/// its file wants saving; a minute later, and when the app quits, everything waiting is written in one go, off
/// the main thread. Before, each store rewrote its whole file on a timer of its own, every 5 to 30 seconds, and
/// two of them prepared it on the main thread.
@MainActor
final class Saver {
    static let shared = Saver()
    /// The longest something waits before it is on disk.
    nonisolated static let interval: TimeInterval = 60
    /// Every write happens here, one at a time, in the order asked.
    nonisolated static let queue = DispatchQueue(label: "tokenmeter.save", qos: .utility)

    /// What each file waiting gives when its turn comes: called on the main thread for a copy of what to write,
    /// it returns the writing itself, which runs on `queue`. Nil when there is nothing to write after all.
    private var pending: [String: () -> (() -> Void)?] = [:]
    private var due: Date?
    private var timer: Task<Void, Never>?
    /// How many times files were written since launch, for Tokenmeter's own footprint.
    private(set) var rounds = 0

    /// Asks for `name` to be saved within `seconds`. Asking again before then replaces what was asked, so only the
    /// newest state is written. Something the person just changed asks for a few seconds; counting asks for a minute.
    func schedule(_ name: String, within seconds: TimeInterval = Saver.interval, _ capture: @escaping () -> (() -> Void)?) {
        // The app showing the background service's figures leaves its files to the service.
        guard !ServiceLink.isClient else { return }
        pending[name] = capture
        let wanted = Date().addingTimeInterval(seconds)
        if let due, due <= wanted { return }
        due = wanted
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.flush(wait: false)
        }
    }

    /// The same for a value saved whole as JSON: `value` is read on the main thread when the time comes, then
    /// encoded and written off it.
    func schedule<Value: Encodable>(_ url: URL, within seconds: TimeInterval = Saver.interval,
                                    encode: @escaping (Value) -> Data? = { try? JSONEncoder().encode($0) },
                                    _ value: @escaping () -> Value?) {
        schedule(url.path, within: seconds) {
            guard let value = value() else { return nil }
            return { if let data = encode(value) { try? data.write(to: url, options: .atomic) } }
        }
    }

    /// Writes everything waiting now. With `wait`, returns once it is on disk (when the app quits).
    func flush(wait: Bool) {
        // The app showing the background service's figures leaves its files to the service.
        guard !ServiceLink.isClient else { return }
        timer?.cancel()
        timer = nil
        due = nil
        let jobs = SendableBox(pending.values.compactMap { $0() })
        pending = [:]
        guard !jobs.value.isEmpty else { return }
        rounds += 1
        let run: @Sendable () -> Void = { for job in jobs.value { job() } }
        if wait { Self.queue.sync(execute: run) } else { Self.queue.async(execute: run) }
    }
}

/// One thing counted into the usage history: a finished request (or a batch of them), or tokens credited to the
/// client that turned out to have sent them. Each is added to a journal on disk as it happens, so the history
/// itself needs writing only once a minute and a crash in between loses nothing.
struct UsageEntry: Codable, Equatable {
    var day: String
    var hour = 0
    var server: String
    var requests = 0
    var prompt = 0
    var cached = 0
    var output = 0
    var model = ""
    /// The tokens by client; a request nobody was named for is split between the clients the ledger saw.
    var shares: [String: Int] = [:]
    /// For a credit: this many tokens move from "unidentified" to `client`.
    var moved: Int?
    var client: String?

    func apply(to days: inout [String: DayUsage], servers: inout [String: [String: DayUsage]]) {
        if let moved, let client {
            func move(_ day: inout DayUsage) {
                let moved = min(moved, day.clients[DayUsage.unidentified] ?? 0)
                guard moved > 0 else { return }
                day.clients[DayUsage.unidentified] = (day.clients[DayUsage.unidentified] ?? 0) - moved
                if day.clients[DayUsage.unidentified] == 0 { day.clients[DayUsage.unidentified] = nil }
                day.clients[client, default: 0] += moved
            }
            if days[day] != nil { move(&days[day]!) }
            if servers[server]?[day] != nil { move(&servers[server]![day]!) }
            return
        }
        let tokens = prompt + output
        func add(_ day: inout DayUsage) {
            day.requests += max(1, requests)
            day.prompt += prompt
            day.cached += cached
            day.output += output
            if !model.isEmpty {
                day.models[model, default: 0] += tokens
                day.modelTokens[model, default: TokenSplit()] += TokenSplit(prompt: prompt, cached: cached, output: output)
            }
            for (client, tokens) in shares { day.clients[client, default: 0] += tokens }
            day.add(tokens, hour: hour)
        }
        add(&days[day, default: DayUsage()])
        add(&servers[server, default: [:]][day, default: DayUsage()])
    }
}

/// The usage journal: a line of JSON per entry, added to the end of a small file. When the history is saved
/// whole, everything in the journal is in it and the journal starts again empty. At launch whatever the journal
/// holds is what was counted after the last save, and is added back.
///
/// A line reaches the system as it is counted, so the process stopping (a crash, a kill) loses nothing. The disk
/// isn't forced to write each line, which would cost a write per request: a power cut can lose the last seconds.
/// Stopping in the instant between the history being saved and the journal being emptied would count that
/// minute twice; the two steps are done back to back to keep that instant as short as it can be.
final class UsageJournal: @unchecked Sendable {
    let url: URL
    /// Open while lines are being added; only touched on `Saver.queue`.
    private var handle: FileHandle?

    init(url: URL) { self.url = url }

    /// What the journal holds. A line cut short by a crash, or one that doesn't read, is left out.
    func read() -> [UsageEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        return data.split(separator: UInt8(ascii: "\n")).compactMap { try? decoder.decode(UsageEntry.self, from: Data($0)) }
    }

    /// Adds an entry, off the calling thread and in the order asked.
    func append(_ entry: UsageEntry) {
        guard var line = try? JSONEncoder().encode(entry) else { return }
        line.append(UInt8(ascii: "\n"))
        let data = line
        Saver.queue.async { self.write(data) }
    }

    private func write(_ line: Data) {
        if handle == nil {
            if !FileManager.default.fileExists(atPath: url.path) { _ = FileManager.default.createFile(atPath: url.path, contents: nil) }
            handle = try? FileHandle(forWritingTo: url)
            _ = try? handle?.seekToEnd()
        }
        try? handle?.write(contentsOf: line)
    }

    /// Starts the journal again empty. Called on `Saver.queue`, right after the history was saved whole.
    func clear() {
        try? handle?.close()
        handle = nil
        try? FileManager.default.removeItem(at: url)
    }

    /// Waits until every line asked for so far is in the file (for the checks).
    func settle() { Saver.queue.sync {} }
}
