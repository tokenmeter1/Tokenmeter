import Foundation

// Changes: what happened to the engines and machines, as opposed to how they performed. An engine restarting,
// its version or context size changing, a model loaded for the first time, a server stopping, another machine
// no longer answering. Each is a fact Tokenmeter saw between two readings, kept for the History tab and handed
// to the findings as evidence ("the engine restarted at 14:02", which empties the prompt cache).

/// One thing that changed, when, and how it is known.
struct Change: Codable, Equatable, Identifiable {
    /// The kind, its subject and when: unique.
    var id: String
    /// "restart", "stopped", "started", "model", "firstModel", "version", "context", "unreachable" or "reachable".
    var kind: String
    var time: Date
    var title: String
    /// One sentence with the figures before and after, when there are any.
    var detail: String
    /// The server, as `UsageStore.serverKey` names it; empty for a machine.
    var server: String = ""
    var engine: String = ""
    var model: String = ""
    /// "here", or another machine's address as it was added.
    var machine: String = "here"
    /// How it is known: what the engine reported (Measured), or worked out by comparing (Calculated).
    var grade: Evidence
    var before: String?
    var after: String?

    var subject: String { [model, engine, server.isEmpty ? (machine == "here" ? "" : machine) : server].filter { !$0.isEmpty }.joined(separator: " · ") }

    /// Something that empties a model's prompt cache or can change its speed: a fresh start or new settings.
    var resets: Bool { ["restart", "started", "model", "version", "context"].contains(kind) }
}

/// What the last readings showed, to compare the next ones against. Saved with the changes, so a restart of
/// Tokenmeter itself neither misses a change nor reports one twice.
struct ChangeWatch: Codable, Equatable {
    struct Server: Codable, Equatable {
        var key: String
        var engine: String
        var model: String
        var up: Bool
        var startedAt: Date?
        var version: String?
        var context: Int?
        /// When it was last seen answering, and since when it hasn't been.
        var lastUp: Date?
        var downSince: Date?
        /// A "stopped" change was recorded for this stop, so its return is worth recording too.
        var reportedDown = false
    }

    struct Machine: Codable, Equatable {
        var name: String
        var online: Bool
        var downSince: Date?
        var reportedDown = false
        var problem: String?
    }

    /// By server `id`.
    var servers: [String: Server] = [:]
    var machines: [String: Machine] = [:]
    /// Every model name seen loaded or in the request log, lowercased.
    var models: Set<String> = []
    /// Whether `models` was filled from the history yet, so the models already in use aren't "new".
    var seeded = false

    /// A stop or a lost machine counts once it lasts this long, so one missed reading isn't a change.
    static let settle: TimeInterval = 60
    /// A start time that moves by less than this is the engine's own rounding, not a restart.
    static let restartSlack: TimeInterval = 60

    /// A reading of another machine.
    struct Peer {
        var address: String
        var name: String
        var online: Bool
        var problem: String?
    }

    /// Compares this reading with the last, and answers with what changed.
    mutating func observe(servers: [StatusReport.Server], peers: [Peer], knownModels: [String], now: Date) -> [Change] {
        if !seeded {
            models.formUnion(knownModels.map { $0.lowercased() })
            models.formUnion(servers.map { $0.model.lowercased() })
            seeded = true
        }
        var changes: [Change] = []
        let stamp = Int(now.timeIntervalSince1970)
        func change(_ kind: String, _ server: Server, _ title: String, _ detail: String, grade: Evidence = .measured,
                    before: String? = nil, after: String? = nil) {
            changes.append(Change(id: "\(kind)|\(server.key)|\(server.model)@\(stamp)", kind: kind, time: now, title: title, detail: detail,
                                  server: server.key, engine: server.engine, model: server.model, grade: grade, before: before, after: after))
        }
        var seen = Set<String>()
        for reading in servers {
            seen.insert(reading.id)
            let key = UsageStore.serverKey(host: reading.host, port: reading.port)
            let up = reading.isUp
            let context = reading.usableContext ?? reading.contextTokens
            var fresh = Server(key: key, engine: reading.engine, model: reading.model, up: up, startedAt: reading.startedAt,
                               version: reading.version, context: context, lastUp: up ? now : nil)
            guard var old = self.servers[reading.id] else {
                if up, !reading.model.isEmpty { noteModel(reading.model, fresh, now: now, into: &changes) }
                self.servers[reading.id] = fresh
                continue
            }
            if up {
                if old.reportedDown {
                    let away = old.downSince.map { now.timeIntervalSince($0) } ?? 0
                    change("started", fresh, "Answering again", "Back after \(Self.duration(away)) without answering.")
                } else if let before = old.startedAt, let after = reading.startedAt, after.timeIntervalSince(before) > Self.restartSlack {
                    change("restart", fresh, "Engine restarted", "The engine reports it started again at \(Self.clock(after)).",
                           before: Self.clock(before), after: Self.clock(after))
                }
                if !reading.model.isEmpty, !old.model.isEmpty, old.model != reading.model {
                    change("model", fresh, "Model changed", "Now serving \(reading.model), after \(old.model).", before: old.model, after: reading.model)
                }
                if !reading.model.isEmpty { noteModel(reading.model, fresh, now: now, into: &changes) }
                if let before = old.version, let after = reading.version, !after.isEmpty, before != after {
                    change("version", fresh, "Engine version changed", "Version \(after), after \(before).", before: before, after: after)
                }
                if let before = old.context, let after = context, before > 0, after > 0, before != after {
                    change("context", fresh, after > before ? "Context size grew" : "Context size shrank",
                           "\(Self.tokens(after)) tokens of context, after \(Self.tokens(before)).",
                           before: Self.tokens(before), after: Self.tokens(after))
                }
                // A figure the engine stopped reporting is kept, so a gap in the readings isn't taken for a change.
                fresh.startedAt = reading.startedAt ?? old.startedAt
                fresh.version = reading.version ?? old.version
                fresh.context = context ?? old.context
                fresh.model = reading.model.isEmpty ? old.model : reading.model
                self.servers[reading.id] = fresh
            } else {
                stop(&old, now: now, into: &changes)
                self.servers[reading.id] = old
            }
        }
        // A server that left the list (a model unloaded, an engine removed) stops like one that went quiet.
        for id in self.servers.keys.sorted() where !seen.contains(id) {
            guard var old = self.servers[id] else { continue }
            stop(&old, now: now, into: &changes)
            // Forgotten a day after it left, so the list doesn't grow with every model ever loaded.
            if let since = old.downSince, now.timeIntervalSince(since) > 86_400 { self.servers[id] = nil } else { self.servers[id] = old }
        }
        for peer in peers {
            var old = machines[peer.address] ?? Machine(name: peer.name, online: peer.online)
            old.name = peer.name
            if peer.online {
                if old.reportedDown {
                    let away = old.downSince.map { now.timeIntervalSince($0) } ?? 0
                    changes.append(Change(id: "reachable|\(peer.address)@\(stamp)", kind: "reachable", time: now, title: "\(peer.name) answers again",
                                          detail: "Back after \(Self.duration(away)) without answering.", machine: peer.address, grade: .measured))
                }
                old.online = true; old.downSince = nil; old.reportedDown = false; old.problem = nil
            } else {
                if old.online, old.downSince == nil { old.downSince = now }
                old.online = false
                old.problem = peer.problem ?? old.problem
                if let since = old.downSince, !old.reportedDown, now.timeIntervalSince(since) >= Self.settle {
                    old.reportedDown = true
                    let why = old.problem.map { " Last try: \($0.hasSuffix(".") ? $0 : $0 + ".")" } ?? ""
                    changes.append(Change(id: "unreachable|\(peer.address)@\(stamp)", kind: "unreachable", time: since, title: "\(peer.name) stopped answering",
                                          detail: "No answer since \(Self.clock(since)).\(why)", machine: peer.address, grade: .measured))
                }
            }
            machines[peer.address] = old
        }
        for address in machines.keys where !peers.contains(where: { $0.address == address }) { machines[address] = nil }
        return changes
    }

    private mutating func stop(_ old: inout Server, now: Date, into changes: inout [Change]) {
        if old.up, old.downSince == nil { old.downSince = now }
        old.up = false
        guard let since = old.downSince, !old.reportedDown, old.lastUp != nil, now.timeIntervalSince(since) >= Self.settle else { return }
        old.reportedDown = true
        let label = old.model.isEmpty ? "Stopped answering" : "Stopped serving"
        changes.append(Change(id: "stopped|\(old.key)|\(old.model)@\(Int(now.timeIntervalSince1970))", kind: "stopped", time: since, title: label,
                              detail: "Last answered at \(Self.clock(old.lastUp ?? since)).", server: old.key, engine: old.engine, model: old.model,
                              grade: .measured))
    }

    private mutating func noteModel(_ model: String, _ server: Server, now: Date, into changes: inout [Change]) {
        guard models.insert(model.lowercased()).inserted else { return }
        changes.append(Change(id: "firstModel|\(server.key)|\(model)@\(Int(now.timeIntervalSince1970))", kind: "firstModel", time: now,
                              title: "First time this model is loaded",
                              detail: "Tokenmeter has no history for it yet, so it starts learning its normal now.",
                              server: server.key, engine: server.engine, model: model, grade: .calculated))
    }

    /// Made once: a new DateFormatter takes about a millisecond, and receipts and the Doctor tell many times.
    /// Used under the lock, since sessions are told on several threads.
    private static let clockLock = NSLock()
    nonisolated(unsafe) private static let clockFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static func clock(_ date: Date) -> String {
        clockLock.lock(); defer { clockLock.unlock() }
        return clockFormat.string(from: date)
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 2 { return "a minute" }
        if minutes < 120 { return "\(minutes) minutes" }
        let hours = Int((Double(minutes) / 60).rounded())
        return hours < 48 ? "\(hours) hours" : "\(hours / 24) days"
    }

    static func tokens(_ count: Int) -> String {
        count >= 1024 && count % 1024 == 0 ? "\(count / 1024)K" : count >= 1000 ? String(format: "%.0fK", Double(count) / 1000) : "\(count)"
    }
}

/// How long the History tab keeps findings and changes: 90 days unless the person picks otherwise.
enum InsightRetention {
    static let key = "insightHistoryDays"
    static let choices = [30, 90, 180, 365]
    static let standard = 90

    static var days: Int {
        let saved = Prefs.defaults.integer(forKey: key)
        return choices.contains(saved) ? saved : standard
    }

    static func label(_ days: Int) -> String { days == 365 ? "1 year" : "\(days) days" }
}

/// A line of the History tab: a change, or a moment in a finding's life (opened, resolved, marked normal).
struct HistoryEvent: Codable, Equatable, Identifiable {
    var id: String
    var time: Date
    /// "change" or "finding".
    var type: String
    /// The short tag shown before it ("Restart", "Opened", "Resolved"…).
    var tag: String
    /// The state colour of the tag: "blue", "amber", "green" or "grey".
    var tone: String
    var title: String
    var subject: String
    var detail: String
    var grade: Evidence?
    /// The connected machine it happened on, by name; nil on this machine.
    var machine: String? = nil
}

/// What `GET /insights/history` answers, and the History tab shows: newest first.
struct InsightsHistory: Codable, Equatable {
    var days: Int
    var choices: [Int]
    var events: [HistoryEvent]

    static func events(insights: [Insight], changes: [Change], since: Date) -> [HistoryEvent] {
        var events: [HistoryEvent] = changes.filter { $0.time >= since }.map { change in
            let tone: String
            switch change.kind {
            case "stopped", "unreachable": tone = "amber"
            case "started", "reachable": tone = "green"
            default: tone = "blue"
            }
            return HistoryEvent(id: change.id, time: change.time, type: "change", tag: tag(change.kind), tone: tone, title: change.title,
                                subject: change.subject, detail: change.detail, grade: change.grade)
        }
        for insight in insights {
            if insight.opened >= since {
                events.append(HistoryEvent(id: insight.id + "#opened", time: insight.opened, type: "finding",
                                           tag: insight.source == "engine" ? "Engine reports" : "Anomaly",
                                           tone: insight.priority >= 2 ? "amber" : "blue", title: insight.title, subject: insight.subject,
                                           detail: insight.summary, grade: nil))
            }
            if let resolved = insight.resolved, resolved >= since, !insight.isOpen {
                let normal = insight.state == "normal"
                events.append(HistoryEvent(id: insight.id + "#closed", time: resolved, type: "finding", tag: normal ? "Marked normal" : "Resolved",
                                           tone: normal ? "grey" : "green", title: insight.title, subject: insight.subject,
                                           detail: InsightsHistory.lasted(insight), grade: nil))
            }
        }
        return events.sorted { ($0.time, $0.id) > ($1.time, $1.id) }
    }

    static func tag(_ kind: String) -> String {
        switch kind {
        case "restart": return "Restart"
        case "stopped": return "Stopped"
        case "started": return "Back"
        case "model": return "Model"
        case "firstModel": return "New model"
        case "version": return "Version"
        case "context": return "Context"
        case "unreachable": return "Unreachable"
        case "reachable": return "Reachable"
        default: return "Change"
        }
    }

    static func lasted(_ insight: Insight) -> String {
        let end = insight.resolved ?? insight.updated
        let minutes = max(1, Int(end.timeIntervalSince(insight.opened) / 60))
        return minutes < 120 ? "Lasted \(minutes) min." : "Lasted \(minutes / 60) h."
    }
}
