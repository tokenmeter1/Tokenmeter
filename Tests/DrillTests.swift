import Foundation

/// Gizmo's incident drills: every pack reads back with Tokenmeter's own types, every drill can still be solved from
/// what its pages are given (the figures that prove it and the red herring are where they were), the clock reads
/// the same in every time zone, and the reveal judges a verdict and a pinned figure.
extension Tests {
    static func drills() {
        equal(Drills.packs.count, DrillSources.packs.count, "every drill pack reads back")
        for (id, files) in DrillSources.packs.sorted(by: { $0.key < $1.key }) {
            do { _ = try DrillPack.load(files) } catch { expect(false, "drill \(id) reads back: \(error)") }
        }
        equal(Drills.packs.map(\.drill.number), Array(1...Drills.packs.count), "drills are numbered 1, 2, 3 in order")
        // One drill for each answer to "where did the time go?": the model, a tool, somewhere Tokenmeter couldn't see.
        equal(Set(Drills.packs.map(\.drill.verdict)), Set(Drills.verdicts.map(\.key)), "the drills cover every verdict")
        // The command palette plays each one, on the Mac and in the KDE window.
        let palette = CommandPalette.items(CommandPalette.Sources(platform: .linux))
        for pack in Drills.packs {
            expect(palette.contains { $0.action == "drill:\(pack.drill.id)" }, "the palette plays drill \(pack.drill.id)")
        }
        equal(CommandPalette.search("drill", in: palette).first?.action.hasPrefix("drill:"), true, "\"drill\" finds the drills first")

        for pack in Drills.packs {
            let id = pack.drill.id
            let (proofs, herrings) = Drills.check(pack)
            expect(!proofs.isEmpty && !herrings.isEmpty, "drill \(id) has proofs and a red herring")
            for check in proofs + herrings {
                expect(check.holds, "drill \(id): \(check.label) (\(check.anchor)) still holds, found \(check.found ?? "nothing")")
                expect(check.shown, "drill \(id): \(check.label) is still shown where it can be pinned (\(check.anchor))")
            }
            expect(Drills.solvable(pack), "drill \(id) can be solved")
            expect(Drills.verdicts.contains { $0.key == pack.drill.verdict }, "drill \(id) has one of the three verdicts")
            expect(Set(pack.drill.proofs.map(\.anchor)).isDisjoint(with: pack.drill.herrings.map(\.anchor)),
                   "drill \(id): a figure is a proof or a red herring, not both")
            expect(pack.frames.first.map { $0.at <= pack.moment } == true && pack.frames.last.map { $0.at >= pack.moment } == true,
                   "drill \(id): its moment is inside the recording")
            let story = Drills.story(pack)
            expect(story != nil, "drill \(id): its session is found")
            expect((story?.tasks.count ?? 0) >= pack.drill.task, "drill \(id): its task is in the session")
            expect(story?.tasks[safe: pack.drill.task - 1]?.breakdown != nil, "drill \(id): its task has a wait strip")

            // Before the reveal, a page is given the question, never the answer or which figures prove it.
            let brief = String(decoding: (try? StatusReport.encode(Drills.brief(pack))) ?? Data(), as: UTF8.self)
            expect(!brief.contains(pack.drill.answer) && !brief.contains("\"verdict\""), "drill \(id): the brief gives nothing away")
            for proof in pack.drill.proofs { expect(!brief.contains(proof.anchor), "drill \(id): the brief doesn't name \(proof.anchor)") }

            // The room at the drill's moment is the recorded one, labelled as a drill, and Gizmo asks the question.
            let moment = Drills.moment(pack)
            expect(moment.recorded, "drill \(id): its moment was recorded")
            equal(Drills.words(pack, moment), pack.drill.question, "drill \(id): Gizmo asks the question at its moment")
            expect(Drills.label(moment.at).hasPrefix("Drill · "), "drill \(id): its clock says drill")
            // A moment asked for outside the recording stays inside it.
            expect(Drills.moment(pack, at: pack.end.addingTimeInterval(86_400)).recorded, "drill \(id): past its end is its end")
            let track = Drills.timeline(pack)
            equal(track.from, pack.drill.from, "drill \(id): the scrubber covers the recording only")
            expect(track.markers.allSatisfy { $0.share >= 0 && $0.share <= 1 }, "drill \(id): marks sit on the scrubber")

            // The reveal: the right verdict with a proof pinned is solved; the red herring pinned is called out.
            let proof = pack.drill.proofs[0], herring = pack.drill.herrings[0]
            let solved = Drills.judge(pack, verdict: pack.drill.verdict, pin: proof.anchor)
            expect(solved.right && solved.pinRight && solved.gizmo.hasPrefix("Solved."), "drill \(id): right verdict and proof solve it")
            let wrong = Drills.verdicts.first { $0.key != pack.drill.verdict }!.key
            let misled = Drills.judge(pack, verdict: wrong, pin: herring.anchor)
            expect(!misled.right && !misled.pinRight, "drill \(id): a wrong verdict on the red herring isn't solved")
            expect(misled.pinNote.contains("red herring"), "drill \(id): pinning the red herring says so")
            expect(misled.gizmo.hasPrefix("Not quite"), "drill \(id): a wrong verdict is told gently")
            expect(!Drills.judge(pack, verdict: pack.drill.verdict, pin: "somewhere.else").pinRight, "drill \(id): any figure isn't proof")
        }

        // The clock reads the same anywhere: the pack written at 14:02 UTC shows 14:02 in Sydney and in Los Angeles.
        if let files = DrillSources.packs["queue"] {
            for zone in ["Australia/Sydney", "America/Los_Angeles", "UTC"] {
                guard let timeZone = TimeZone(identifier: zone), let pack = try? DrillPack.load(files, timeZone: timeZone) else {
                    expect(false, "the queue drill reads in \(zone)")
                    continue
                }
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = timeZone
                let clock = calendar.dateComponents([.hour, .minute], from: pack.moment)
                equal("\(clock.hour ?? -1):\(clock.minute ?? -1)", "14:2", "the drill's moment reads 14:02 in \(zone)")
            }
        }

        // The check notices when a page stops being given a figure: take the queue out of the recording and the
        // drill can no longer be solved.
        if var pack = Drills.pack("queue") {
            for index in pack.frames.indices {
                for facility in pack.frames[index].facilities.indices { pack.frames[index].facilities[facility].waiting = nil }
            }
            let line = Drills.check(pack).proofs.first { $0.anchor == "facility.activity.waiting" }
            expect(line?.holds == false && line?.found == nil, "a figure taken away fails its check")
            expect(!Drills.solvable(pack), "and the drill is no longer solvable")
        }

        // A page names a drawer row the same way everywhere.
        equal(Drills.anchor("machine", "resources", "Cooling off"), "machine.resources.cooling-off", "a row's anchor")
        equal(Drills.anchor("facility", "activity", "Serves at once"), "facility.activity.serves-at-once", "words joined by -")

        // The path steps read a key, a position and a matching item.
        let json: Any = ["plots": [["id": "a", "gpu": 10], ["id": "here", "gpu": 98.25, "hot": false]]]
        equal(Drills.find([.key("plots"), .match("id", "here"), .key("gpu")], in: json).map(Drills.text), "98.2", "find by a match")
        equal(Drills.find([.key("plots"), .index(0), .key("gpu")], in: json).map(Drills.text), "10", "find by a position")
        expect(Drills.find([.key("plots"), .index(5)], in: json) == nil, "a position past the end is nothing")
        expect(Drills.holds("==", false, .flag(false)), "false is false")
        expect(Drills.holds(">=", 4, .number(4)) && !Drills.holds(">=", 3, .number(4)), "at least")

        // Gizmo's case file: the better solve is kept (with the evidence first, then faster), from its first date.
        let early = Date(timeIntervalSince1970: 1_000), late = Date(timeIntervalSince1970: 2_000)
        let quick = DrillCase(solvedAt: late, seconds: 30, pinned: false), slow = DrillCase(solvedAt: early, seconds: 90, pinned: true)
        equal(Drills.better(slow, quick), DrillCase(solvedAt: early, seconds: 90, pinned: true), "a solve with the evidence beats a faster one without")
        equal(Drills.better(DrillCase(solvedAt: early, seconds: 60, pinned: true), DrillCase(solvedAt: late, seconds: 40, pinned: true)).seconds, 40,
              "between two with the evidence, the faster")
        equal(Drills.caseLine(DrillCase(solvedAt: early, seconds: 48, pinned: true)), "Solved in 48 s, with the evidence", "the case file's line")
        equal(Drills.caseLine(DrillCase(solvedAt: early, seconds: 75, pinned: false)), "Solved in 1 min 15 s, without pinning the evidence",
              "and without")
        var cases: [String: DrillCase] = [:]
        for pack in Drills.packs.dropLast() { cases[pack.drill.id] = slow }
        expect(!Drills.isInvestigator(cases), "not an Investigator with a drill unsolved")
        if let last = Drills.packs.last { cases[last.drill.id] = quick }
        expect(!Drills.isInvestigator(cases), "nor with one solved without the evidence")
        if let last = Drills.packs.last { cases[last.drill.id] = slow }
        expect(Drills.isInvestigator(cases), "every drill with the evidence: Investigator")
        equal(GizmoAccessory.magnifyingGlass.slot, .hand, "the Magnifying Glass is held")
        equal(GizmoAccessory.magnifyingGlass.unlockedBy, "Investigator", "and the Investigator title unlocks it")

        // The case file goes round the mesh with Gizmo: solves on two machines add up, the better of each kept.
        var here = GizmoState(), there = GizmoState()
        here.cases = ["queue": quick]
        there.cases = ["queue": slow, "tool": quick]
        expect(here.merge(there.share, from: "bo", here: "ada"), "a case file from another machine changes this one")
        equal(here.cases["queue"]?.pinned, true, "the better solve of a drill is kept")
        equal(here.cases["tool"], quick, "a drill solved only there is solved here too")
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
