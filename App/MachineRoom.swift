import Foundation

/// The machine room: every server as a room, drawn from what the status report already says. Requests waiting
/// for a slot stand in line at the door, the ones being answered sit at the desks, and tokens leave on the belt.
/// This is only what there is to draw; the Mac app and the KDE app animate it themselves.
struct RoomScene: Encodable, Equatable {
    struct Room: Encodable, Equatable, Identifiable {
        var id: String
        /// The engine, and the model it runs.
        var name: String
        var model: String
        /// "working", "idle", "loading" or "dark".
        var state: String
        /// Desks in the room: the server's parallel slots, or as many as it is answering when it doesn't say.
        var desks: Int
        /// Requests being answered, and waiting for a slot.
        var busy: Int
        var waiting: Int
        /// Whether the server counts its requests itself. Without that, the room shows only whether tokens flow.
        var counted: Bool
        /// Tokens written per second now.
        var flow: Double
        /// Requests finished since the server started; a parcel leaves each time it goes up.
        var served: Int?
        /// "2 of 4 desks busy · 3 waiting · 48.0 tok/s".
        var caption: String
        /// What the Doctor found about this room, where Gizmo stands; empty when nothing.
        var trouble: String
    }

    /// One machine's rooms.
    struct Floor: Encodable, Equatable, Identifiable {
        var id: String
        var name: String
        var remote: Bool
        var rooms: [Room]
        /// Trouble with the machine as a whole (heat, memory); empty when nothing.
        var trouble: String
    }

    var floors: [Floor]
    /// What Gizmo the mechanic says: the most serious finding and what to try, or that all is well.
    var mechanic: String
    var note: String

    static let about = "Desks are a server's parallel slots. Parcels at the door are requests waiting for one, and dots on the belt are tokens being written. Servers that don't count their requests only show whether tokens flow."
    /// Desks drawn at most; a server with more shows the count in its caption.
    static let mostDesks = 8
}

enum MachineRoom {
    static func room(_ server: StatusReport.Server, findings: [DoctorFinding]) -> RoomScene.Room {
        let counted = server.activeRequests != nil
        let flow = server.isUp ? max(0, server.generationTPS ?? 0) : 0
        let waiting = server.isUp ? max(0, server.deferredRequests ?? 0) : 0
        // A server that doesn't count its requests is answering one whenever tokens flow.
        let busy = server.isUp ? max(0, server.activeRequests ?? (flow > 0 ? 1 : 0)) : 0
        let desks = max(server.slots ?? 0, busy, 1)
        let state = !server.isUp ? (server.status == "loading" ? "loading" : "dark") : busy > 0 || flow > 0 ? "working" : "idle"

        var parts: [String] = []
        switch state {
        case "dark": parts.append(server.status == "failed" ? "Failed" : server.status == "stopping" ? "Stopping" : "Not running")
        case "loading": parts.append("Loading the model")
        default:
            if counted {
                parts.append(desks > 1 || server.slots != nil ? "\(busy) of \(desks) \(desks == 1 ? "desk" : "desks") busy" : busy > 0 ? "Answering" : "Idle")
            } else {
                parts.append(busy > 0 ? "Answering" : "Idle")
            }
            if waiting > 0 { parts.append("\(waiting) waiting") }
            if flow > 0 { parts.append(String(format: "%.1f tok/s", flow)) }
        }
        let subject = server.model.isEmpty ? server.engine : server.model
        let trouble = findings.first { $0.subject == subject }?.title ?? ""
        return RoomScene.Room(id: server.id, name: server.engine, model: server.model, state: state, desks: min(desks, RoomScene.mostDesks),
                              busy: min(busy, RoomScene.mostDesks), waiting: waiting, counted: counted, flow: flow,
                              served: server.requestsServed, caption: parts.joined(separator: " · "), trouble: trouble)
    }

    static func floor(id: String, _ report: StatusReport, remote: Bool) -> RoomScene.Floor {
        let findings = report.doctor ?? []
        return RoomScene.Floor(id: id, name: report.host, remote: remote, rooms: report.servers.map { room($0, findings: findings) },
                               trouble: findings.first { $0.subject == nil }?.title ?? "")
    }

    /// This machine's floor first, then each connected machine's that has servers.
    static func scene(here: StatusReport, others: [(id: String, report: StatusReport)], mechanic: PlacedFinding?) -> RoomScene {
        var floors = [floor(id: "here", here, remote: false)]
        floors += others.map { floor(id: $0.id, $0.report, remote: true) }.filter { !$0.rooms.isEmpty }
        let words: String
        if let mechanic {
            words = mechanic.sentence + ". " + mechanic.finding.fix
        } else if floors.allSatisfy({ $0.rooms.isEmpty }) {
            words = "Nobody's home. Start a server and I'll open a room for it."
        } else if floors.contains(where: { $0.rooms.contains { $0.state == "working" } }) {
            words = "Everything's running smoothly. I'm just here with my wrench."
        } else {
            words = "All quiet. Nothing to fix."
        }
        return RoomScene(floors: floors, mechanic: words, note: RoomScene.about)
    }

    @MainActor static var current: RoomScene {
        var here = StatusReport.current(history: false)
        here.doctor = DoctorStore.shared.findings
        let others = FleetStore.shared.peers.filter(\.isOnline).compactMap { peer in peer.report.map { (id: peer.address, report: $0) } }
        return scene(here: here, others: others, mechanic: PlacedFinding.all.first { $0.finding.severity >= 2 } ?? PlacedFinding.all.first)
    }
}
