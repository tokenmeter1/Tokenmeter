#if os(Linux) || TOKENMETER_SERVICE
import Foundation

/// Gizmo's incident drills (App/Drills.swift), answered on their own routes so a drill can never be mistaken for, or
/// mixed into, what this machine recorded. Each takes the drill's id as `drill`; a page in drill mode asks these in place
/// of its live ones (`/drill/room/campus` for `/room/campus`, `/drill/xray/session` for `/xray/session`).
extension TokenmeterService {
    @MainActor static func registerDrillRoutes() {
        let endpoint = StatusEndpoint.shared
        // The drills there are, for Welcome, the command palette and Gizmo's page.
        endpoint.route("GET", "/drills") { _ in
            let cases = GizmoStore.shared.state.cases
            return drillEncoded(DrillsAnswer(drills: Drills.packs.map(Drills.brief),
                                             cases: Drills.packs.compactMap { pack in Drills.caseLine(cases[pack.drill.id]).map { (pack.drill.id, $0) } }
                                                 .reduce(into: [:]) { $0[$1.0] = $1.1 },
                                             investigator: Drills.isInvestigator(cases)))
        }
        // One drill's question, before anything is revealed.
        endpoint.route("GET", "/drill") { request in
            guard let pack = Drills.pack(request.value("drill")) else { return noDrill }
            return drillEncoded(Drills.brief(pack))
        }
        // The drill's Machine Room at a moment of its recording (`at`, seconds since 1970; its moment when left out).
        endpoint.route("GET", "/drill/room/campus") { request in
            guard let pack = Drills.pack(request.value("drill")) else { return noDrill }
            let at = request.value("at").flatMap(Double.init).flatMap { $0.isFinite ? Date(timeIntervalSince1970: $0) : nil }
            return drillEncoded(CampusAnswer(drill: pack, at: at))
        }
        // Its sessions, and the slow task's session told as a story.
        endpoint.route("GET", "/drill/xray") { request in
            guard let pack = Drills.pack(request.value("drill")) else { return noDrill }
            return drillEncoded(DrillList(list: Drills.list(pack), drill: Drills.brief(pack)))
        }
        endpoint.route("GET", "/drill/xray/session") { request in
            guard let pack = Drills.pack(request.value("drill")) else { return noDrill }
            guard let story = Drills.story(pack) else { return .text("The drill's session can't be told.\n", code: 500) }
            return drillEncoded(DrillStory(story: story, drill: Drills.brief(pack)))
        }
        // One task of the drill's session as its agent loop (as GET /xray/trace gives it).
        endpoint.route("GET", "/drill/xray/trace") { request in
            guard let pack = Drills.pack(request.value("drill")) else { return noDrill }
            guard let story = Drills.story(pack), let number = request.value("task").flatMap(Int.init),
                  let trace = XRay.trace(story, task: number) else {
                return .text("The drill's session has no task with that number.\n", code: 404)
            }
            return drillEncoded(trace)
        }
        // The answer, once a verdict is given (`verdict`: model, tool or unseen) with the figure pinned (`pin`).
        endpoint.route("GET", "/drill/reveal") { request in
            guard let pack = Drills.pack(request.value("drill")) else { return noDrill }
            guard let verdict = request.value("verdict"), Drills.verdicts.contains(where: { $0.key == verdict }) else {
                return .text("Give a verdict: model, tool or unseen.\n", code: 400)
            }
            let pin = request.value("pin").flatMap { $0.isEmpty ? nil : $0 }
            return drillEncoded(Drills.judge(pack, verdict: verdict, pin: pin))
        }
        // Whether every figure the drill rests on is still there and still says what it did: for the tests.
        endpoint.route("GET", "/drill/check") { request in
            guard let pack = Drills.pack(request.value("drill")) else { return noDrill }
            let (proofs, herrings) = Drills.check(pack)
            return drillEncoded(DrillCheck(id: pack.drill.id, solvable: Drills.solvable(pack), proofs: proofs, herrings: herrings))
        }
    }

    private static var noDrill: LocalResponse {
        .text("No drill has that id. Pick one from GET /drills.\n", code: 404)
    }

    private static func drillEncoded<T: Encodable>(_ value: T) -> LocalResponse {
        LocalResponse(body: (try? StatusReport.encode(value)) ?? Data("{}".utf8))
    }

    /// The drills, and Gizmo's case file: a line for each drill solved, and whether every one was solved with the
    /// evidence (the Investigator title, which brings the Magnifying Glass).
    private struct DrillsAnswer: Encodable {
        let drills: [Drills.Brief]
        let cases: [String: String]
        let investigator: Bool
    }
    private struct DrillList: Encodable {
        let list: XRay.List
        let drill: Drills.Brief
        func encode(to encoder: Encoder) throws {
            // The list as GET /xray gives it, with the drill beside it, so the Sessions page reads it unchanged.
            try list.encode(to: encoder)
            var container = encoder.container(keyedBy: Key.self)
            try container.encode(drill, forKey: .drill)
        }
        enum Key: String, CodingKey { case drill }
    }
    private struct DrillStory: Encodable {
        let story: XRay.Story
        let drill: Drills.Brief
        func encode(to encoder: Encoder) throws {
            try story.encode(to: encoder)
            var container = encoder.container(keyedBy: Key.self)
            try container.encode(drill, forKey: .drill)
        }
        enum Key: String, CodingKey { case drill }
    }
    private struct DrillCheck: Encodable {
        let id: String
        let solvable: Bool
        let proofs: [Drills.Check]
        let herrings: [Drills.Check]
    }
}
#endif
