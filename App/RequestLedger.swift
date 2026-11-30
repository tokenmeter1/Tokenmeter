#if canImport(Combine)
import Combine
#endif
import Foundation

/// One finished request as something other than the engine saw it: the proxy, or a coding agent's report.
/// It says who sent the request, which the engines' own counters don't.
struct RequestNote: Equatable, Codable {
    /// The server that answered, as `UsageStore.serverKey(host:port:)` names it.
    var server: String
    var model: String
    /// The app that sent it, such as "Claude Code".
    var client: String
    /// Token counts; `prompt` includes cached tokens. Both `prompt` and `output` zero means they aren't known.
    var prompt: Int
    var cached: Int
    var output: Int
    /// Milliseconds until the first of the answer arrived, and for the whole request.
    var ttftMs: Double?
    var durationMs: Double?
    var at: Date
    /// Where the sender runs: a container's, a VM's or a mesh member's name. nil for this machine.
    var machine: String? = nil
    /// Whether an agent's reporter sent it (the Engine Proxy's otherwise).
    var fromAgent: Bool? = nil

    var tokens: Int { prompt + output }
    /// Tokens written per second after the first arrived.
    var outputSpeed: Double? {
        guard let durationMs, output > 0 else { return nil }
        let writing = durationMs - (ttftMs ?? 0)
        return writing > 0 ? Double(output) * 1000 / writing : nil
    }
}

/// Puts names on usage. Engines count tokens from their servers' totals, which don't say who asked; the proxy
/// and agent reports know who asked. The ledger brings the two together:
///
/// - When an engine records tokens without a client, the notes waiting for that server claim their share.
/// - When a note arrives after the engine recorded, it takes its tokens back from "Unidentified".
/// - When no engine counts a server's tokens at all (Ollama, LM Studio, a server Tokenmeter doesn't watch), a
///   note that waited `grace` seconds is recorded as usage itself.
@MainActor
final class RequestLedger: ObservableObject {
    static let shared = RequestLedger()
    /// Seconds a note and an engine's count may arrive apart.
    static let grace: TimeInterval = 15

    /// The latest notes, newest last, for the Monitor.
    @Published private(set) var recent: [RequestNote] = []
    private var waiting: [String: [RequestNote]] = [:]
    /// Tokens engines recorded as unidentified lately, by server, which a late note may still claim.
    private var unclaimed: [String: [(at: Date, tokens: Int)]] = [:]
    /// Servers whose tokens an engine has counted this session.
    private var counted: Set<String> = []
    private var sweeper: Task<Void, Never>?

    private init() {}

    func note(_ note: RequestNote) {
        guard !note.client.isEmpty, !note.server.isEmpty else { return }
        recent.append(note)
        if recent.count > 50 { recent.removeFirst(recent.count - 50) }

        // The engine counted this request already: move its tokens from "Unidentified" to the client.
        let now = Date()
        var batches = (unclaimed[note.server] ?? []).filter { now.timeIntervalSince($0.at) <= Self.grace }
        if let first = batches.first {
            var want = note.tokens > 0 ? note.tokens : first.tokens
            var moved = 0
            while want > 0, !batches.isEmpty {
                let take = min(want, batches[0].tokens)
                moved += take
                want -= take
                batches[0].tokens -= take
                if batches[0].tokens == 0 { batches.removeFirst() }
            }
            unclaimed[note.server] = batches
            if moved > 0 {
                UsageStore.shared.rename(tokens: moved, to: note.client, server: note.server, on: note.at)
                return
            }
        }
        waiting[note.server, default: []].append(note)
        sweep()
    }

    /// An engine counted tokens for this server (named or not), so notes for it never count them again.
    func engineCounted(_ server: String) { counted.insert(server) }

    /// Called when an engine records `tokens` for a server without knowing who asked: the waiting notes'
    /// shares by client, with whatever nobody claims left unidentified.
    func split(tokens: Int, server: String, at date: Date) -> [(client: String, tokens: Int)] {
        let notes = (waiting[server] ?? []).filter { abs(date.timeIntervalSince($0.at)) <= 120 }
        waiting[server] = nil
        var remaining = tokens
        var shares: [String: Int] = [:]
        for note in notes where note.tokens > 0 {
            let share = min(remaining, note.tokens)
            shares[note.client, default: 0] += share
            remaining -= share
        }
        // Notes without counts share what is left equally.
        let unknown = notes.filter { $0.tokens == 0 }
        if !unknown.isEmpty, remaining > 0 {
            let each = remaining / unknown.count
            for (index, note) in unknown.enumerated() {
                shares[note.client, default: 0] += index == unknown.count - 1 ? remaining - each * (unknown.count - 1) : each
            }
            remaining = 0
        }
        var result = shares.filter { $0.value > 0 }.map { (client: $0.key, tokens: $0.value) }
        if remaining > 0 {
            result.append((DayUsage.unidentified, remaining))
            unclaimed[server] = ((unclaimed[server] ?? []) + [(at: date, tokens: remaining)]).filter { date.timeIntervalSince($0.at) <= Self.grace }
        }
        return result
    }

    /// Looks again in a while at the notes still waiting: one no engine claimed in time is recorded as usage
    /// itself when no engine counts that server, and dropped when one does.
    private func sweep() {
        guard sweeper == nil else { return }
        sweeper = Task { [weak self] in
            while let self, !self.waiting.isEmpty, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                self.settle()
            }
            self?.sweeper = nil
        }
    }

    private func settle(now: Date = Date()) {
        for (server, notes) in waiting {
            let due = notes.filter { now.timeIntervalSince($0.at) > Self.grace }
            guard !due.isEmpty else { continue }
            let kept = notes.filter { now.timeIntervalSince($0.at) <= Self.grace }
            waiting[server] = kept.isEmpty ? nil : kept
            guard !counted.contains(server) else { continue }
            for note in due where note.tokens > 0 {
                UsageStore.shared.record(prompt: note.prompt, cached: note.cached, output: note.output, model: note.model,
                                         client: note.client, server: server, on: note.at, fromLedger: true)
            }
        }
    }
}

// MARK: Every machine's named requests

extension RequestLedger {
    /// The latest named requests of every machine in the mesh, newest first, each with the machine its sender
    /// runs on: this machine's Engine Proxy, every reply an agent reported here (whichever server answered it,
    /// watched here or not), and what the other machines share with their history (their Engine Proxy's
    /// requests and their agents' replies), which reaches the others within the half minute it is asked for.
    @MainActor static func everywhere(limit: Int = 8, now: Date = Date()) -> [RequestNote] {
        let here = StatusReport.machineName
        let since = now.addingTimeInterval(-86_400)
        var notes: [RequestNote] = shared.recent.filter { $0.fromAgent != true && $0.at >= since }.map {
            var note = $0
            note.machine = here
            return note
        }
        for report in AgentReportStore.shared.replies.suffix(limit * 4) where report.event == .reply && report.time >= since {
            notes.append(RequestNote(server: report.server, model: report.model, client: report.agent, prompt: report.prompt,
                                     cached: report.cached, output: report.output, ttftMs: report.ttftMs,
                                     durationMs: report.durationMs, at: report.time,
                                     machine: report.machine.isEmpty ? here : report.machine, fromAgent: true))
        }
        for history in FleetStore.shared.histories.values {
            // What that machine's Engine Proxy passed on, with the name of who sent it.
            for row in history.rows.suffix(limit * 20) where row.outsideBy == "proxy" && row.time >= since.timeIntervalSince1970 {
                guard let client = row.client, !client.isEmpty else { continue }
                notes.append(RequestNote(server: row.server, model: row.model, client: client, prompt: row.prompt, cached: row.cached,
                                         output: row.output, ttftMs: row.outsideFirstTokenMs, durationMs: row.outsideTotalMs,
                                         at: Date(timeIntervalSince1970: row.time), machine: history.host))
            }
            for reply in (history.agents ?? []).suffix(limit * 20) where reply.kind == nil && reply.time >= since.timeIntervalSince1970 {
                let machine = reply.machine.flatMap { $0.isEmpty ? nil : $0 } ?? history.host
                notes.append(RequestNote(server: reply.server, model: reply.model, client: reply.agent, prompt: reply.prompt,
                                         cached: reply.cached, output: reply.output, ttftMs: reply.ttftMs,
                                         durationMs: reply.durationMs, at: Date(timeIntervalSince1970: reply.time),
                                         machine: machine, fromAgent: true))
            }
        }
        return Array(notes.sorted { $0.at > $1.at }.prefix(limit))
    }
}

// MARK: Shown from the background service

extension RequestLedger: MirroredStore {
    struct Mirror: Codable { var recent: [RequestNote] }

    func mirror(since: Double?) -> Mirror { Mirror(recent: recent) }

    func adopt(_ mirror: Mirror) -> Double? {
        if recent != mirror.recent { recent = mirror.recent }
        return nil
    }
}
