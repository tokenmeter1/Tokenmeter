import Foundation

/// Something that happened on the campus, worked out from the difference between two polls: a request started,
/// a queue formed, a model loaded, a machine got hot, a facility went dark. The animations and the activity
/// feed both run off these, so what moves on the screen is always something an engine actually reported.
struct RoomEvent: Codable, Equatable, Identifiable {
    /// "requestStarted", "requestFinished", "queueFormed", "queueCleared", "modelLoaded", "modelUnloaded",
    /// "cameOnline", "wentOffline", "failed", "trouble", "machineTrouble" or "throttling".
    var kind: String
    var at: Date
    /// The facility it happened at; empty for a machine-wide event.
    var facility: String
    /// The plot it happened on.
    var machineID: String
    var machine: String
    /// The model, or the engine when no model is involved.
    var subject: String
    /// How many requests started, finished or joined the queue; 1 for everything else.
    var count: Int = 1
    /// One line for the activity feed: "2 requests started · qwen3 on forge".
    var text: String = ""
    /// 0 ordinary, 1 worth knowing, 2 slowing things down, 3 serious.
    var severity: Int = 0
    /// For a request that started or finished: how many requests the engine was answering afterwards, when it
    /// says. The inside of a building uses it to pick the desk a courier goes to.
    var level: Int?

    var id: String { "\(kind)|\(facility)|\(subject)|\(at.timeIntervalSince1970)" }
}

enum RoomEvents {
    /// Events kept in memory for the activity feed.
    static let keep = 200

    /// What changed between two polls of the campus. `before` is the poll before `after`; a facility that is new
    /// in `after` raises nothing but its own arrival, so a first poll doesn't flood the feed with requests that
    /// were already running.
    static func between(_ before: CampusState?, _ after: CampusState) -> [RoomEvent] {
        guard let before else { return [] }
        var events: [RoomEvent] = []
        let now = after.at
        let plotsBefore = Dictionary(before.plots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let facilitiesBefore = Dictionary(before.facilities.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        func event(_ kind: String, _ facility: FacilityState, _ subject: String, count: Int = 1, _ text: String,
                   severity: Int = 0, level: Int? = nil) -> RoomEvent {
            RoomEvent(kind: kind, at: now, facility: facility.id, machineID: facility.machineID,
                      machine: facility.machine, subject: subject, count: count, text: text, severity: severity,
                      level: level)
        }

        for facility in after.facilities {
            let subject = facility.modules.first?.model ?? facility.engine
            guard let old = facilitiesBefore[facility.id] else {
                // A model with a building of its own that turned up on a server already standing: it was loaded.
                if facility.isUp, before.facilities.contains(where: { $0.group == facility.group && $0.isUp }) {
                    events.append(event("modelLoaded", facility, subject, "\(subject) loaded"))
                }
                continue
            }

            // Coming and going.
            if facility.isUp, !old.isUp {
                events.append(event("cameOnline", facility, subject, "\(facility.engine) is answering again"))
            } else if !facility.isUp, old.isUp {
                let kind = facility.connection == "failed" ? "failed" : "wentOffline"
                let what = facility.connection == "failed" ? "\(facility.engine) failed" : "\(facility.engine) stopped answering"
                events.append(event(kind, facility, subject, facility.failure.map { "\(what): \($0)" } ?? what,
                                    severity: facility.connection == "failed" ? 2 : 1))
            }

            // Models: a module that appeared, finished loading or went away.
            let modelsBefore = Dictionary(old.modules.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for module in facility.modules {
                guard let was = modelsBefore[module.id] else {
                    // A model that already had a building of its own on this server only moved up the list.
                    let moved = before.facilities.contains { other in
                        other.group == facility.group && other.modules.contains { $0.model == module.model }
                    }
                    if facility.isUp, old.isUp, !moved {
                        events.append(event("modelLoaded", facility, module.model, "\(module.model) loaded"))
                    }
                    continue
                }
                if was.state == "loading", module.state != "loading" {
                    events.append(event("modelLoaded", facility, module.model, "\(module.model) finished loading"))
                }
            }
            let modelsNow = Set(facility.modules.map(\.id))
            for module in old.modules where !modelsNow.contains(module.id) && facility.isUp {
                events.append(event("modelUnloaded", facility, module.model, "\(module.model) was unloaded"))
            }

            // Requests. Only engines that count their requests raise these; one that reports neither its
            // requests nor its finished count raises nothing, and the room shows only that tokens flow.
            if facility.isUp, old.isUp {
                let activeNow = facility.active.known ? facility.active.value : nil
                let activeWas = old.active.known ? old.active.value : nil
                let servedNow = facility.served.known ? facility.served.value : nil
                let servedWas = old.served.known ? old.served.value : nil
                let finished = servedNow != nil && servedWas != nil ? max(0, servedNow! - servedWas!)
                    : activeNow != nil && activeWas != nil ? max(0, activeWas! - activeNow!) : 0
                if finished > 0 {
                    events.append(event("requestFinished", facility, subject, count: finished,
                                        "\(finished) \(finished == 1 ? "request" : "requests") finished",
                                        level: activeNow))
                }
                // Requests that started: what the active count gained, plus what finished in between.
                if let activeNow, let activeWas {
                    let started = max(0, activeNow - activeWas) + (servedNow != nil ? finished : 0)
                    if started > 0 {
                        events.append(event("requestStarted", facility, subject, count: started,
                                            "\(started) \(started == 1 ? "request" : "requests") started",
                                            level: activeNow))
                    }
                }
                // The queue.
                let waitingNow = facility.waiting.known ? facility.waiting.value ?? 0 : 0
                let waitingWas = old.waiting.known ? old.waiting.value ?? 0 : 0
                if waitingNow > waitingWas {
                    events.append(event("queueFormed", facility, subject, count: waitingNow - waitingWas,
                                        "\(waitingNow) \(waitingNow == 1 ? "request is" : "requests are") waiting for a desk",
                                        severity: 1))
                } else if waitingNow == 0, waitingWas > 0 {
                    events.append(event("queueCleared", facility, subject, "the queue cleared"))
                }
            }

            // What the Doctor found about this facility.
            if !facility.trouble.isEmpty, facility.trouble != old.trouble {
                events.append(event("trouble", facility, subject, facility.trouble, severity: facility.severity))
            }
        }

        // A model whose building has gone while its server still stands: it was unloaded.
        let standing = Set(after.facilities.map(\.id))
        for old in before.facilities where !standing.contains(old.id) && old.isUp {
            guard let server = after.facilities.first(where: { $0.group == old.group && $0.isUp }) else { continue }
            let model = old.modules.first?.model ?? old.engine
            // The server's first building takes over a model that moved up the list; that is not an unload.
            guard !server.modules.contains(where: { $0.model == model }) else { continue }
            events.append(RoomEvent(kind: "modelUnloaded", at: now, facility: server.id, machineID: old.machineID,
                                    machine: old.machine, subject: model, text: "\(model) was unloaded"))
        }

        // Machines.
        for plot in after.plots {
            guard let old = plotsBefore[plot.id] else { continue }
            func event(_ kind: String, _ text: String, severity: Int) -> RoomEvent {
                RoomEvent(kind: kind, at: now, facility: "", machineID: plot.id, machine: plot.name,
                          subject: plot.name, text: text, severity: severity)
            }
            if plot.throttling, !old.throttling {
                events.append(event("throttling", "\(plot.name) is slowing down to cool off", severity: 2))
            }
            if !plot.trouble.isEmpty, plot.trouble != old.trouble {
                events.append(event("machineTrouble", "\(plot.name): \(plot.trouble)", severity: plot.severity))
            }
            if !plot.online, old.online {
                events.append(event("wentOffline", "\(plot.name) stopped answering", severity: 1))
            } else if plot.online, !old.online {
                events.append(event("cameOnline", "\(plot.name) is answering again", severity: 0))
            }
        }
        return events
    }

    /// The feed's line for an event: what happened, then the model and machine it happened to.
    static func line(_ event: RoomEvent) -> String {
        var text = event.text
        if !event.subject.isEmpty, event.subject != event.machine, !text.contains(event.subject) {
            text += " · \(event.subject)"
        }
        return text + " · \(event.machine)"
    }
}
