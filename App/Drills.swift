import Foundation

/// Gizmo's incident drills: a slow agent task, recorded on made-up machines, and one minute to say where its time
/// went (the model, a tool, or somewhere Tokenmeter couldn't see) and to point at the figure that proves it.
///
/// A drill is not sample data drawn for the occasion. Its pack holds the files Tokenmeter itself records
/// (room-history.jsonl, requests.jsonl, agent-replies.jsonl), read back with the same types, and the pages show it
/// through the same code as the live room and Sessions: `RoomReplay.moment` for the campus, `XRay` for the task and
/// its wait strip. Only the question, the answer and the figures that prove it (drill.json) belong to the drill.
/// Those figures are checked against what the pages are given (`Drills.check`), so a change that takes one away
/// fails a test: the mystery has to stay solvable.
///
/// A drill never reaches the live stores, the mesh, usage, alerts or Gizmo's token count: it is answered only on
/// its own routes (`/drill/…`) and every page shows it under the drill bar.
struct Drill: Codable, Equatable {
    var id: String
    var number: Int
    var title: String
    var summary: String
    /// The made-up machines it happens on, so a page can say they aren't yours.
    var machines: [String]
    /// The recording's span and the moment the question is about, in seconds since 1970 on the viewer's clock.
    var from: Double
    var to: Double
    var moment: Double
    /// The agent's session id and the task in it (counted from 1) that was slow.
    var session: String
    var task: Int
    var question: String
    /// "model", "tool" or "unseen".
    var verdict: String
    var answer: String
    /// Why the figure that points the wrong way misled.
    var herring: String
    /// The Doctor finding the live app would have shown then, or "" when it would have said nothing.
    var doctor: String
    var fix: String
    var lookHere: String
    var hints: [String]
    /// The figures that prove the answer, and the ones that point the wrong way (they must stay there too, or the
    /// drill is no longer a mystery).
    var proofs: [Proof]
    var herrings: [Proof]

    /// A figure as a page shows it: where it is (`page`, `anchor`, the name a page gives the figure so it can be
    /// pinned and found by a test), where it comes from (`source`: "campus" for the room at the drill's moment,
    /// "session" for the slow task's story) and what it must be.
    struct Proof: Codable, Equatable {
        var id: String
        var label: String
        var page: String
        var anchor: String
        /// Other places the same figure shows, where pinning it counts the same.
        var also: [String]? = nil
        var source: String
        var path: [Step]
        var op: String
        var value: Value

        var anchors: [String] { [anchor] + (also ?? []) }
    }

    /// One step into an answer's JSON: a key, a position in a list, or the item of a list whose field has a value
    /// (`{"id": "here"}`).
    enum Step: Codable, Equatable {
        case key(String)
        case index(Int)
        case match(String, String)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let index = try? container.decode(Int.self) { self = .index(index); return }
            if let key = try? container.decode(String.self) { self = .key(key); return }
            let pair = try container.decode([String: String].self)
            guard pair.count == 1, let (field, value) = pair.first else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "A match names one field")
            }
            self = .match(field, value)
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .key(let key): try container.encode(key)
            case .index(let index): try container.encode(index)
            case .match(let field, let value): try container.encode([field: value])
            }
        }
    }

    enum Value: Codable, Equatable {
        case number(Double)
        case flag(Bool)
        case text(String)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let flag = try? container.decode(Bool.self) { self = .flag(flag); return }
            if let number = try? container.decode(Double.self) { self = .number(number); return }
            self = .text(try container.decode(String.self))
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .number(let number): try container.encode(number)
            case .flag(let flag): try container.encode(flag)
            case .text(let text): try container.encode(text)
            }
        }
    }
}

/// A drill with its recording, read from its files.
struct DrillPack {
    var drill: Drill
    /// Oldest first, like the recorder's files.
    var frames: [RoomFrame]
    var requests: [LoggedRequest]
    var replies: [SavedReply]

    enum Failure: Error, CustomStringConvertible {
        case missing(String)
        case unreadable(String, Int, String)
        var description: String {
            switch self {
            case .missing(let name): return "the pack has no \(name)"
            case .unreadable(let name, let line, let why): return "\(name) line \(line): \(why)"
            }
        }
    }

    /// A pack from its files. The recording is written on a fixed day in UTC; it is moved by the time zone's offset
    /// so its clock reads the same everywhere ("14:02" is 14:02 on any machine), and stays on that day, never now.
    static func load(_ files: [String: String], timeZone: TimeZone = .current) throws -> DrillPack {
        func text(_ name: String) throws -> String {
            guard let text = files[name] else { throw Failure.missing(name) }
            return text
        }
        func lines<Row: Decodable>(_ name: String, as type: Row.Type) throws -> [Row] {
            let decoder = JSONDecoder()
            return try text(name).split(separator: "\n").enumerated().map { number, line in
                do { return try decoder.decode(Row.self, from: Data(line.utf8)) } catch {
                    throw Failure.unreadable(name, number + 1, "\(error)")
                }
            }
        }
        var drill: Drill
        do { drill = try JSONDecoder().decode(Drill.self, from: Data(try text("drill.json").utf8)) } catch let failure as Failure {
            throw failure
        } catch { throw Failure.unreadable("drill.json", 1, "\(error)") }
        var frames = try lines("room-history.jsonl", as: RoomFrame.self)
        var requests = try lines("requests.jsonl", as: LoggedRequest.self)
        var replies = try lines("agent-replies.jsonl", as: SavedReply.self)

        let shift = -Double(timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: drill.moment)))
        drill.from += shift
        drill.to += shift
        drill.moment += shift
        for index in frames.indices { frames[index].at = frames[index].at.addingTimeInterval(shift) }
        for index in requests.indices { requests[index].time += shift }
        for index in replies.indices { replies[index].time += shift }
        return DrillPack(drill: drill, frames: frames.sorted { $0.at < $1.at }, requests: requests.sorted { $0.time < $1.time },
                         replies: replies.sorted { $0.time < $1.time })
    }

    var start: Date { Date(timeIntervalSince1970: drill.from) }
    var end: Date { Date(timeIntervalSince1970: drill.to) }
    var moment: Date { Date(timeIntervalSince1970: drill.moment) }
}

enum Drills {
    /// The three verdicts, the same in every drill.
    static let verdicts: [(key: String, label: String)] = [
        ("model", "The model"), ("tool", "A tool"), ("unseen", "Somewhere Tokenmeter couldn't see"),
    ]
    static func verdictLabel(_ key: String) -> String { verdicts.first { $0.key == key }?.label ?? key }

    /// How long a player has before Gizmo offers a hint, and the minute the drill is about.
    static let hintAfter: TimeInterval = 45
    static let minute: TimeInterval = 60

    /// Every pack, by number. A pack that can't be read is left out (and fails its test).
    static let packs: [DrillPack] = DrillSources.packs.values.compactMap { try? DrillPack.load($0) }
        .sorted { $0.drill.number < $1.drill.number }

    static func pack(_ id: String?) -> DrillPack? {
        guard let id else { return nil }
        return packs.first { $0.drill.id == id }
    }

    // MARK: What the pages are given

    /// What a page needs before the reveal: the story and the question, never the answer or which figures prove it.
    struct Brief: Codable, Equatable {
        var id: String
        var number: Int
        var title: String
        var summary: String
        var machines: [String]
        var from: Double
        var to: Double
        var moment: Double
        var session: String
        var task: Int
        var question: String
        var hints: [String]
        struct Verdict: Codable, Equatable { var key: String; var label: String }
        var verdicts: [Verdict]
        /// The bar every page shows during a drill.
        var banner: String
        /// Gizmo's line when the drill starts.
        var gizmo: String
        var hintAfter: Double
        var minute: Double
    }

    static let banner = "DRILL · a sample recording, not your machines"

    static func brief(_ pack: DrillPack) -> Brief {
        let drill = pack.drill
        return Brief(id: drill.id, number: drill.number, title: drill.title, summary: drill.summary, machines: drill.machines,
                     from: drill.from, to: drill.to, moment: drill.moment, session: drill.session, task: drill.task,
                     question: drill.question, hints: drill.hints,
                     verdicts: verdicts.map { Brief.Verdict(key: $0.key, label: $0.label) },
                     banner: banner, gizmo: "Drill \(drill.number): \(drill.title). \(drill.question)",
                     hintAfter: hintAfter, minute: minute)
    }

    /// The room at a moment of the drill (its moment when none is asked for), kept inside the recording.
    static func moment(_ pack: DrillPack, at: Date? = nil) -> RoomReplay.Moment {
        let asked = at ?? pack.moment
        let inside = min(max(asked, pack.start), pack.end)
        return RoomReplay.moment(at: inside, frames: pack.frames)
    }

    /// The scrubber over the recording alone (not the last day), with the same marks as a replay.
    static func timeline(_ pack: DrillPack) -> RoomReplay.Timeline {
        let whole = RoomReplay.timeline(pack.frames, now: pack.end)
        var track = RoomReplay.Timeline(from: pack.drill.from, to: pack.drill.to, recordedShare: 0, markers: [])
        track.markers = whole.markers.filter { $0.at >= pack.drill.from && $0.at <= pack.drill.to }
            .map { marker in
                var marker = marker
                marker.share = track.share(marker.at)
                return marker
            }
        return track
    }

    /// "Drill · 14:02".
    static func label(_ at: Date) -> String { "Drill · " + RoomReplay.time(at, now: at) }

    /// Gizmo's line over the drill's campus: the question while it stands at the drill's moment, else what the
    /// room shows then (never a diagnosis).
    static func words(_ pack: DrillPack, _ moment: RoomReplay.Moment) -> String {
        if abs(moment.at.timeIntervalSince(pack.moment)) < 30 { return pack.drill.question }
        return RoomReplay.words(moment, now: moment.at).replacingOccurrences(of: "This is the room at", with: "This is the drill at")
    }

    /// The traffic the lenses and drawers read: the drill's requests up to a moment.
    static func traffic(_ pack: DrillPack, until: Date) -> RoomTraffic {
        RoomTraffic(requests: pack.requests.filter { $0.time <= until.timeIntervalSince1970 }, day: "that day")
    }

    /// The sessions of the drill, as the Sessions page lists them.
    static func list(_ pack: DrillPack) -> XRay.List {
        XRay.list(replies: pack.replies, rows: pack.requests, days: 1, now: pack.end)
    }

    /// The slow task's session told as a story, wait strip and all.
    static func story(_ pack: DrillPack) -> XRay.Story? {
        let groups = XRay.groups(replies: pack.replies, rows: pack.requests, since: pack.start.addingTimeInterval(-3600))
        guard let group = groups.first(where: { $0.source == "agent" && $0.key.contains(pack.drill.session) })
                ?? groups.first(where: { $0.key.contains(pack.drill.session) }) else { return nil }
        return XRay.story(group)
    }

    // MARK: Where a page shows a figure

    /// The name a page gives a figure so it can be pinned, and found by a test. A Machine Room drawer row is
    /// "<drawer kind>.<section id>.<row name in lower case, a to z and 0 to 9 only, words joined by ->" ("facility.activity.waiting",
    /// "machine.resources.graphics-card"); on Sessions a part of the wait strip is "waitPart.<key>" and a reply's
    /// figures are "call.firstToken" and "call.seconds". The KDE and web pages name them the same way.
    static func anchor(_ kind: String, _ section: String, _ row: String) -> String {
        let words = row.lowercased().unicodeScalars.map { ("a"..."z").contains($0) || ("0"..."9").contains($0) ? String($0) : " " }.joined()
        return "\(kind).\(section)." + words.split(separator: " ").joined(separator: "-")
    }

    /// Every figure the drill's pages offer to pin at its moment: the rows of each drawer that show a value, the
    /// parts of the slow task's wait strip, and the replies' timings.
    static func anchors(_ pack: DrillPack) -> Set<String> {
        let then = moment(pack)
        var found = Set<String>()
        let traffic = traffic(pack, until: then.at)
        for drawer in RoomDrawers.all(then.state, requests: traffic.requests, frames: then.frames, now: then.at) {
            for section in drawer.sections {
                for row in section.rows where row.known { found.insert(anchor(drawer.kind, section.id, row.name)) }
            }
        }
        if let story = story(pack) {
            for task in story.tasks { for part in task.breakdown?.parts ?? [] { found.insert("waitPart." + part.key) } }
            if story.calls.contains(where: { $0.firstToken != nil }) { found.insert("call.firstToken") }
            if !story.calls.isEmpty { found.insert("call.seconds") }
        }
        return found
    }

    // MARK: The figures that prove it

    /// One figure checked: what the page is given and whether it still says what the drill needs.
    struct Check: Codable, Equatable {
        var id: String
        var label: String
        var page: String
        var anchor: String
        /// The value found, as text ("4", "98.2", "false"), or nil when the page isn't given it any more.
        var found: String?
        /// Whether the value still says what the drill needs, and whether a page still shows it where it can be
        /// pinned (its anchor is among the page's figures).
        var holds: Bool
        var shown: Bool = true
    }

    /// Every proof and red herring of a drill, checked against the answers its pages are given.
    static func check(_ pack: DrillPack) -> (proofs: [Check], herrings: [Check]) {
        var sources: [String: Any] = [:]
        if let data = try? StatusReport.encode(moment(pack).state) { sources["campus"] = try? JSONSerialization.jsonObject(with: data) }
        if let story = story(pack), let data = try? StatusReport.encode(story) {
            sources["session"] = try? JSONSerialization.jsonObject(with: data)
        }
        let offered = anchors(pack)
        func one(_ proof: Drill.Proof) -> Check {
            let value = sources[proof.source].flatMap { find(proof.path, in: $0) }
            return Check(id: proof.id, label: proof.label, page: proof.page, anchor: proof.anchor, found: value.map(text),
                         holds: value.map { holds(proof.op, $0, proof.value) } ?? false,
                         shown: proof.anchors.allSatisfy(offered.contains))
        }
        return (pack.drill.proofs.map(one), pack.drill.herrings.map(one))
    }

    /// Whether a drill can still be solved: every proof and every red herring is still shown where it can be pinned,
    /// and says what it did.
    static func solvable(_ pack: DrillPack) -> Bool {
        let (proofs, herrings) = check(pack)
        return !proofs.isEmpty && (proofs + herrings).allSatisfy { $0.holds && $0.shown }
    }

    static func find(_ path: [Drill.Step], in json: Any) -> Any? {
        var here: Any? = json
        for step in path {
            switch step {
            case .key(let key): here = (here as? [String: Any])?[key]
            case .index(let index):
                guard let list = here as? [Any], list.indices.contains(index) else { return nil }
                here = list[index]
            case .match(let field, let value):
                here = (here as? [Any])?.first { item in
                    guard let fields = item as? [String: Any], let found = fields[field] else { return false }
                    return text(found) == value
                }
            }
            if here == nil || here is NSNull { return nil }
        }
        return here
    }

    /// Whether a value JSONSerialization read is a true or false rather than a number.
    static func isFlag(_ value: Any) -> Bool {
        #if canImport(Darwin)
        if let number = value as? NSNumber { return CFGetTypeID(number) == CFBooleanGetTypeID() }
        #endif
        return value is Bool
    }

    static func text(_ value: Any) -> String {
        if isFlag(value), let flag = (value as? Bool) ?? (value as? NSNumber)?.boolValue { return flag ? "true" : "false" }
        if let number = value as? NSNumber {
            let double = number.doubleValue
            return double == double.rounded() && abs(double) < 1e15 ? String(Int64(double)) : String(format: "%.1f", double)
        }
        if let string = value as? String { return string }
        return "\(value)"
    }

    static func holds(_ op: String, _ found: Any, _ want: Drill.Value) -> Bool {
        switch want {
        case .flag(let flag):
            let got = text(found)
            return op == "==" ? got == (flag ? "true" : "false") : got != (flag ? "true" : "false")
        case .text(let string):
            let got = text(found)
            switch op {
            case "contains": return got.localizedCaseInsensitiveContains(string)
            case "!=": return got != string
            default: return got == string
            }
        case .number(let number):
            guard let got = (found as? NSNumber)?.doubleValue ?? Double(text(found)) else { return false }
            switch op {
            case ">=": return got >= number
            case "<=": return got <= number
            case ">": return got > number
            case "<": return got < number
            case "!=": return abs(got - number) > 1e-9
            default: return abs(got - number) < 1e-9
            }
        }
    }

    // MARK: The reveal

    struct Reveal: Codable, Equatable {
        var id: String
        /// The verdict given and the right one, with their words.
        var chosen: String
        var chosenLabel: String
        var verdict: String
        var verdictLabel: String
        var right: Bool
        /// The figure pinned, whether it proves the answer, and a sentence on it.
        var pin: String?
        var pinRight: Bool
        var pinNote: String
        /// Gizmo's line: right or not, then the answer.
        var gizmo: String
        var answer: String
        var herring: String
        var doctor: String
        var fix: String
        var lookHere: String
        var proofs: [Check]
        var herrings: [Check]
    }

    /// The reveal for a verdict and a pinned figure (an anchor a page gave it).
    static func judge(_ pack: DrillPack, verdict chosen: String, pin: String?) -> Reveal {
        let drill = pack.drill
        let (proofs, herrings) = check(pack)
        let right = chosen == drill.verdict
        let pinned = pin.flatMap { anchor in drill.proofs.first { $0.anchors.contains(anchor) } }
        let misled = pin.flatMap { anchor in drill.herrings.first { $0.anchors.contains(anchor) } }
        let pinNote: String
        if let pinned {
            pinNote = "\(pinned.label): that figure proves it."
        } else if let misled {
            pinNote = "\(misled.label): that is the red herring. " + drill.herring
        } else if pin != nil {
            pinNote = "That figure is real, but it doesn't settle where the time went."
        } else {
            pinNote = "No figure pinned. Here are the ones that prove it."
        }
        let opening = right && pinned != nil ? "Solved. "
            : right ? "Right verdict. "
            : "Not quite: it was \(verdictLabel(drill.verdict).lowercased()). "
        return Reveal(id: drill.id, chosen: chosen, chosenLabel: verdictLabel(chosen), verdict: drill.verdict,
                      verdictLabel: verdictLabel(drill.verdict), right: right, pin: pin, pinRight: pinned != nil,
                      pinNote: pinNote, gizmo: opening + drill.answer, answer: drill.answer, herring: drill.herring,
                      doctor: drill.doctor, fix: drill.fix, lookHere: drill.lookHere, proofs: proofs, herrings: herrings)
    }
}

// MARK: The case file

/// One of the drills solved: when first, how long the best solve took, and whether the figure that proves it
/// was pinned. Kept with Gizmo (`GizmoState.cases`), on every machine of the mesh.
struct DrillCase: Codable, Equatable {
    var solvedAt: Date
    var seconds: Double
    var pinned: Bool
}

extension Drills {
    /// The title for solving every drill with the evidence pinned, and what it brings Gizmo.
    static let investigator = "Investigator"
    static let reward = "Magnifying Glass"

    /// The better of two solves of one drill: with the evidence before without, then the faster; it was solved
    /// first at the earlier date.
    static func better(_ kept: DrillCase?, _ new: DrillCase) -> DrillCase {
        guard let kept else { return new }
        var best = kept.pinned != new.pinned ? (new.pinned ? new : kept) : (new.seconds < kept.seconds ? new : kept)
        best.solvedAt = min(kept.solvedAt, new.solvedAt)
        return best
    }

    /// Whether every drill has been solved with the evidence pinned.
    static func isInvestigator(_ cases: [String: DrillCase]) -> Bool {
        !packs.isEmpty && packs.allSatisfy { cases[$0.drill.id]?.pinned == true }
    }

    /// The case file's line for a drill: "Solved in 48 s, with the evidence", or nil while it isn't solved.
    static func caseLine(_ solved: DrillCase?) -> String? {
        guard let solved else { return nil }
        let time = solved.seconds < 60 ? "\(Int(solved.seconds.rounded())) s"
            : "\(Int(solved.seconds) / 60) min \(Int(solved.seconds) % 60) s"
        return "Solved in \(time)" + (solved.pinned ? ", with the evidence" : ", without pinning the evidence")
    }
}

