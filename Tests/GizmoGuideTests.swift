import Foundation

/// Gizmo as a guide on every page: what he says where, when he pops up, how he goes quiet, and the figures he explains.
extension Tests {
    static func gizmoGuide() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func finding(_ kind: String, severity: Int, subject: String? = nil) -> DoctorFinding {
            var found = DoctorFinding(id: "\(kind)|\(subject ?? "")", kind: kind, severity: severity, title: "Requests are queuing",
                                      evidence: "3 waiting with all 4 slots busy", advice: "Add slots. More text.")
            found.subject = subject
            return found
        }
        var facts = GizmoGuide.Facts()
        facts.now = now
        facts.mode = .wholesome
        facts.version = "0.8.70"
        facts.findings = [PlacedFinding(finding: finding("thermal", severity: 1), machine: nil),
                          PlacedFinding(finding: finding("queue", severity: 3, subject: "qwen3"), machine: "studio"),
                          PlacedFinding(finding: finding("slowTask", severity: 2), machine: nil),
                          PlacedFinding(finding: finding("slower", severity: 2, subject: "glm"), machine: nil)]

        // Each page gets its own findings, most serious first, with where to point.
        let monitor = GizmoGuide.notes("monitor", facts)
        equal(monitor.map(\.kind), ["finding", "finding"], "Monitor has the machine's findings")
        equal(monitor.first?.figure, "monitor.servers:qwen3", "a queue points at its server's card")
        equal(monitor.first?.text, "Requests are queuing (qwen3) on studio. 3 waiting with all 4 slots busy.", "plain fact with what and where")
        expect(monitor.first?.pops == true && monitor.last?.pops == false, "a serious finding pops, a minor one waits")
        equal(monitor.last?.figure, "monitor.gpu", "heat points at the GPU")
        equal(GizmoGuide.notes("sessions", facts).map(\.figure), ["sessions.wait"], "the slowest task is on Sessions, at the wait")
        equal(GizmoGuide.notes("performance", facts).map(\.figure), ["performance.models"], "a slower model is on Performance")
        expect(!monitor[0].flourish.isEmpty, "a flourish in the humor mode")
        equal(GizmoGuide.notes("monitor", facts).map(\.flourish), monitor.map(\.flourish), "the same flourish all day")

        // Insights, forecasts, agents, the mesh, the Lab and Usage.
        facts.insights = [Insight(id: "a", rule: "a", kind: "slower", state: "open", priority: 2, title: "Slower than its normal by 30%",
                                  summary: "Writing at 28 tok/s", model: "qwen3", engine: "llama.cpp", server: "", source: "anomaly",
                                  opened: now, updated: now, resolved: nil, evidence: InsightEvidence(asOf: now)),
                          Insight(id: "b", rule: "b", kind: "slower", state: "resolved", priority: 2, title: "Gone", summary: "", model: "",
                                  engine: "", server: "", source: "anomaly", opened: now, updated: now, resolved: now, evidence: InsightEvidence(asOf: now))]
        facts.forecasts = [Forecast(id: "m@1", key: "memory|here", kind: "memory", family: "deadline", title: "Memory may run out",
                                    subject: "This PC · Memory", summary: "Within 12 to 25 minutes", made: now, assumes: "", restsOn: "", scoring: ""),
                           Forecast(id: "t@1", key: "thermal|here", kind: "thermal", family: "trend", title: "Warming", subject: "x",
                                    summary: "", made: now, assumes: "", restsOn: "", scoring: "")]
        let insights = GizmoGuide.notes("insights", facts)
        equal(insights.map(\.key), ["anomaly|a", "forecast|memory|here"], "open findings and deadline forecasts only")
        equal(insights.last?.text, "This PC · Memory: Memory may run out. Within 12 to 25 minutes.", "a forecast in one line")

        facts.agents = ["codex": now.addingTimeInterval(-2.5 * 86_400), "claude": now.addingTimeInterval(-600)]
        let agents = GizmoGuide.notes("agents", facts)
        equal(agents.map(\.key), ["agent|codex|\(GizmoGuide.day(now.addingTimeInterval(-2.5 * 86_400)))"], "only the agent quiet for a day")
        expect(agents.first?.text.hasPrefix("codex hasn't reported for 2 days.") == true, "how long it has been quiet")

        facts.peers = [.init(name: "mini", version: "0.8.68", online: true), .init(name: "studio", version: "0.8.70", online: true),
                       .init(name: "old", version: nil, online: false)]
        equal(GizmoGuide.notes("mesh", facts).map(\.key), ["mesh|mini|0.8.68", "mesh|offline|old"], "an older machine first, then one not answering")

        facts.untested = [("glm-4.6", "llama.cpp")]
        let lab = GizmoGuide.notes("lab", facts)
        equal(lab.first?.kind, "lab", "an untested model pops on the Lab")
        expect(!lab.contains { $0.kind == "finding" && $0.pops }, "findings that a Lab test could settle wait there")
        facts.record = (today: 5_000_000, best: 4_000_000)
        equal(GizmoGuide.notes("usage", facts).first?.text, "Today is your busiest day yet: 5.0M tokens against 4.0M before.", "a record on Usage")
        expect(GizmoGuide.notes("room", facts).isEmpty && GizmoGuide.notes("gizmo", facts).isEmpty, "nothing where Gizmo already is")

        // Popping up: Helpful pops a note once a day, a first visit, and never past the hourly budget.
        var state = GizmoGuideState()
        var (pop, next) = GizmoGuide.open("monitor", notes: monitor, state: state, mode: .wholesome, smallTalk: "Hi", now: now)
        equal(pop?.key, monitor.first?.key, "Helpful pops the serious finding")
        (pop, next) = GizmoGuide.open("monitor", notes: monitor, state: next, mode: .wholesome, smallTalk: "Hi", now: now.addingTimeInterval(60))
        equal(pop?.key, nil, "not the same note twice a day, and the minor one waits")
        (pop, next) = GizmoGuide.open("monitor", notes: monitor, state: next, mode: .wholesome, smallTalk: "Hi", now: now.addingTimeInterval(86_400))
        equal(pop?.key, monitor.first?.key, "the next day it may come again")
        (pop, next) = GizmoGuide.open("usage", notes: [], state: next, mode: .wholesome, smallTalk: "Hi", now: now)
        equal(pop?.kind, "firstVisit", "a first visit says what the page is for")
        expect(pop?.text.contains("Press ?") == true, "and how to have it explained")
        (pop, next) = GizmoGuide.open("usage", notes: [], state: next, mode: .wholesome, smallTalk: "Hi", now: now)
        equal(pop?.key, nil, "only the first visit")
        state = GizmoGuideState()
        state.pops = Array(repeating: now.addingTimeInterval(-60), count: GizmoGuide.popsPerHour)
        equal(GizmoGuide.open("monitor", notes: monitor, state: state, mode: .wholesome, smallTalk: nil, now: now).pop?.key, nil,
              "never more than \(GizmoGuide.popsPerHour) an hour")
        state.pops = Array(repeating: now.addingTimeInterval(-3700), count: GizmoGuide.popsPerHour)
        expect(GizmoGuide.open("monitor", notes: monitor, state: state, mode: .wholesome, smallTalk: nil, now: now).pop != nil, "the budget is per hour")

        // Chatty always says something; Quiet and Off never pop up; snoozed, muted pages and kinds stay quiet.
        // What's New: never on a first launch, once after an update, before anything else.
        (pop, next) = GizmoGuide.open("monitor", notes: monitor, state: GizmoGuideState(), mode: .wholesome, smallTalk: nil, now: now)
        expect(pop?.kind != "news" && next.newsSeen == GizmoGuide.news.last?.id, "a first launch has no What's New")
        state = GizmoGuideState()
        state.visited = ["usage"]
        (pop, next) = GizmoGuide.open("monitor", notes: monitor, state: state, mode: .wholesome, smallTalk: nil, now: now)
        equal(pop?.kind, "news", "an update tells what's new first")
        equal(GizmoGuide.open("monitor", notes: monitor, state: next, mode: .wholesome, smallTalk: nil, now: now).pop?.kind, "finding", "and only once")
        state.presence = .quiet
        equal(GizmoGuide.open("monitor", notes: monitor, state: state, mode: .wholesome, smallTalk: nil, now: now).pop?.key, nil, "not in Quiet")
        // Tours: three stops a page, each a glossary figure; explaining enough figures makes him a Tour Guide.
        for (page, ids) in GizmoGuide.tours {
            equal(GizmoGuide.tour(page).count, 3, "\(page)'s tour has three stops")
            for id in ids { expect(GizmoGlossary.figure(id)?.page == page, "\(page)'s tour stop \(id) is on its page") }
        }
        expect(GizmoGuide.tour("settings").isEmpty && GizmoGuide.tour("room").isEmpty, "no tour where there is little to show")
        state = GizmoGuideState()
        state.explained = Set(GizmoGlossary.all.prefix(GizmoGuide.tourGuideFigures - 1).map(\.id))
        expect(!GizmoGuide.isTourGuide(state), "not a Tour Guide yet")
        state.explained.insert(GizmoGlossary.all.last!.id)
        expect(GizmoGuide.isTourGuide(state), "\(GizmoGuide.tourGuideFigures) figures explained: Tour Guide")
        equal(GizmoAccessory.laserPointer.unlockedBy, "Tour Guide", "which brings the Laser Pointer")
        equal(GizmoAccessory.laserPointer.slot, .hand, "held in the hand")
        // The mood dial follows the page.
        let serious = GizmoNote(key: "a", kind: "finding", page: "monitor", figure: nil, text: "", flourish: "", weight: 3)
        let minor = GizmoNote(key: "b", kind: "finding", page: "monitor", figure: nil, text: "", flourish: "", weight: 1)
        equal(GizmoGuide.mood(day: .content, notes: [serious]), "concerned", "a serious note: concerned")
        equal(GizmoGuide.mood(day: .bored, notes: [serious, serious]), "overwhelmed", "two: overwhelmed")
        equal(GizmoGuide.mood(day: .busy, notes: [minor]), "busy", "minor notes keep the day's mood")
        equal(GizmoGuide.mood(day: .overwhelmed, notes: []), "busy", "a calm page isn't overwhelmed by the day alone")
        // Ask Gizmo: what the model is given is only the page's figures and notes, and the question cut short.
        let asked = GizmoAsking.user(page: "usage", question: String(repeating: "why ", count: 200), notes: [minor])
        expect(asked.contains("Busiest Day") && asked.contains("Page: Usage"), "the model gets the page's figures")
        expect(asked.count < 4000 && asked.hasSuffix(String(repeating: "why ", count: 75)), "and at most \(GizmoAsking.questionLimit) characters of question")
        expect(!GizmoGuideState().ask, "Ask Gizmo is off until switched on")

        state = GizmoGuideState()
        state.visited = ["usage"]
        state.newsSeen = GizmoGuide.news.last?.id
        state.presence = .chatty
        equal(GizmoGuide.open("usage", notes: [], state: state, mode: .wholesome, smallTalk: "Hi", now: now).pop?.text, "Hi", "Chatty makes small talk")
        equal(GizmoGuide.open("monitor", notes: monitor, state: state, mode: .wholesome, smallTalk: "Hi", now: now).pop?.key, monitor.first?.key,
              "Chatty says a note before small talk")
        for presence in [GizmoPresence.quiet, .off] {
            state.presence = presence
            equal(GizmoGuide.open("monitor", notes: monitor, state: state, mode: .wholesome, smallTalk: "Hi", now: now).pop?.key, nil, "\(presence.title) never pops up")
        }
        state.presence = .helpful
        state.snoozedUntil = GizmoGuide.tomorrow(now)
        equal(GizmoGuide.open("monitor", notes: monitor, state: state, mode: .wholesome, smallTalk: nil, now: now).pop?.key, nil, "quiet until tomorrow")
        expect(GizmoGuide.open("monitor", notes: monitor, state: state, mode: .wholesome, smallTalk: nil, now: state.snoozedUntil!).pop != nil, "and tomorrow he's back")
        state.snoozedUntil = nil
        state.mutedPages = ["monitor"]
        equal(GizmoGuide.open("monitor", notes: monitor, state: state, mode: .wholesome, smallTalk: nil, now: now).pop?.key, nil, "not on a muted page")
        equal(GizmoGuide.open("room", notes: [], state: GizmoGuideState(), mode: .wholesome, smallTalk: "Hi", now: now).pop?.key, nil,
              "no dock on the Machine Room")
        state.mutedPages = []
        state = GizmoGuide.dismiss("finding", state: state, now: now)
        state = GizmoGuide.dismiss("finding", state: state, now: now)
        expect(!state.kindMuted("finding", now), "two waves are only waves")
        state = GizmoGuide.dismiss("finding", state: state, now: now)
        expect(state.kindMuted("finding", now) && !state.kindMuted("finding", now.addingTimeInterval(8 * 86_400)), "three mute the kind for a week")
        equal(GizmoGuide.open("monitor", notes: monitor, state: state, mode: .wholesome, smallTalk: nil, now: now).pop?.kind, "firstVisit",
              "a muted kind doesn't pop up")

        // Synced: the latest choice wins, tours and figures add up, what was said stays on its machine.
        var mine = GizmoState(), theirs = GizmoState()
        mine.guide.presence = .chatty
        mine.changed["guide"] = now
        mine.guide.said = ["x": "2026-01-01"]
        mine.guide.toursDone = ["usage"]
        theirs.guide.presence = .quiet
        theirs.guide.mutedPages = ["mesh"]
        theirs.guide.toursDone = ["monitor"]
        theirs.changed["guide"] = now.addingTimeInterval(60)
        expect(mine.merge(theirs.share, from: "studio", here: "mini"), "a newer choice arrives")
        equal(mine.guide.presence, .quiet, "the latest presence wins")
        equal(mine.guide.mutedPages, ["mesh"], "with its muted pages")
        equal(mine.guide.toursDone, ["usage", "monitor"], "tours add up")
        equal(mine.guide.said, ["x": "2026-01-01"], "what was said here stays here")
        expect(theirs.share.guide?.said.isEmpty == true, "and isn't sent")
        var older = GizmoState()
        older.guide.presence = .off
        older.changed["guide"] = now.addingTimeInterval(-60)
        mine.merge(older.share, from: "zz", here: "mini")
        equal(mine.guide.presence, .quiet, "an older choice doesn't win")
        let saved = try? JSONEncoder().encode(["humor": "rotate"])
        equal(saved.flatMap { try? JSONDecoder().decode(GizmoState.self, from: $0) }?.guide.presence, .helpful, "an older gizmo.json starts at Helpful")

        // The glossary: one entry per figure, on Gizmo's pages, findable by its words.
        let ids = GizmoGlossary.all.map(\.id)
        equal(Set(ids).count, ids.count, "each figure once")
        for page in GizmoGuide.pages where page != "engines" {
            expect(!GizmoGlossary.figures(on: page).isEmpty, "\(page) has figures to explain")
        }
        expect(GizmoGlossary.all.allSatisfy { GizmoGuide.pages.contains($0.page) }, "every figure is on a page with Gizmo")
        for note in monitor + insights + agents + lab + GizmoGuide.notes("mesh", facts) + GizmoGuide.notes("usage", facts)
            + GizmoGuide.notes("sessions", facts) + GizmoGuide.notes("performance", facts) {
            expect(note.figure.flatMap(GizmoGlossary.figure) != nil, "\(note.key) points at a figure Gizmo can explain")
        }
        for kind in ["queue", "thermal", "memory", "slowTask", "toolFails", "freezes", "cache"] {
            let found = finding(kind, severity: 2)
            expect(GizmoGlossary.figure(GizmoGuide.findingFigure(found, page: GizmoGuide.findingPage(found))) != nil, "a \(kind) finding has a figure")
        }
        equal(GizmoGlossary.search("where is first token").first?.id, "performance.firstToken", "“where is first token” finds it")
        equal(GizmoGlossary.search("vram").first?.id, "monitor.gpu", "by a word it is about")
        expect(GizmoGlossary.search("where is").isEmpty, "a question with nothing in it finds nothing")
        equal(GizmoGlossary.figure("monitor.servers:qwen3")?.id, "monitor.servers", "an id with a subject finds its kind")
        let explained = GizmoGuide.explain("monitor.servers:qwen3", notes: monitor)
        equal(explained?.now, [monitor[0].text], "Explain mode adds what Gizmo knows about the figure now")
        expect(GizmoGuide.explain("nope", notes: monitor) == nil, "an unknown figure explains nothing")
        // Every figure is on the KDE window's pages, by an objectName of "figure:<id>" (or its id in a map of them).
        let root = FileManager.default.currentDirectoryPath
        let qml = ((try? FileManager.default.contentsOfDirectory(atPath: root + "/Linux/kde/ui")) ?? []).filter { $0.hasSuffix(".qml") }
            .compactMap { try? String(contentsOfFile: root + "/Linux/kde/ui/" + $0, encoding: .utf8) }.joined()
        if !qml.isEmpty {
            for figure in GizmoGlossary.all {
                let tab = figure.id.hasPrefix("insights.") && qml.contains("{ id: \"\(figure.id.dropFirst("insights.".count))\"")
                expect(qml.contains("\"figure:\(figure.id)") || qml.contains("\"\(figure.id)\"") || tab, "the KDE window shows \(figure.id)")
            }
        }
        // The web viewer's figures (data-figure="<id>") are glossary ids, and a viewer may read what Explain mode needs.
        if let web = try? String(contentsOfFile: root + "/web/app.js", encoding: .utf8) {
            let pattern = try! NSRegularExpression(pattern: #"data-figure="([a-zA-Z.]+)"#)
            let ids = pattern.matches(in: web, range: NSRange(web.startIndex..., in: web)).compactMap { Range($0.range(at: 1), in: web).map { String(web[$0]) } }
            expect(ids.count >= 10, "the web pages mark their figures")
            for id in ids { expect(GizmoGlossary.figure(id) != nil, "the web's \(id) is in the glossary") }
        }
        // The Mac's figures (`.gizmoFigure("<id>")`) are glossary ids too.
        let app = ((try? FileManager.default.contentsOfDirectory(atPath: root + "/App")) ?? []).filter { $0.hasSuffix(".swift") }
            .compactMap { try? String(contentsOfFile: root + "/App/" + $0, encoding: .utf8) }.joined()
        if !app.isEmpty {
            let pattern = try! NSRegularExpression(pattern: #"gizmoFigure\("([a-zA-Z.]+)"#)
            let ids = pattern.matches(in: app, range: NSRange(app.startIndex..., in: app)).compactMap { Range($0.range(at: 1), in: app).map { String(app[$0]) } }
                .filter { !$0.hasSuffix(".") }
            expect(ids.count >= 30, "the Mac's pages mark their figures")
            for id in ids { expect(GizmoGlossary.figure(id) != nil, "the Mac's \(id) is in the glossary") }
        }
        for path in ["/gizmo/notes", "/gizmo/glossary", "/gizmo/explain"] { expect(ViewerLogic.mayRead(path), "a viewer may read \(path)") }
        // The KDE window's sample answers (`--mock`) carry the glossary as the service gives it.
        if !qml.isEmpty {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let path = root + "/Linux/kde/mock/gizmo/glossary.json"
            let wanted = (try? encoder.encode(GizmoGlossary.all)).map { String(decoding: $0, as: UTF8.self) + "\n" } ?? ""
            if ProcessInfo.processInfo.environment["TOKENMETER_WRITE_MOCKS"] != nil { try? wanted.write(toFile: path, atomically: true, encoding: .utf8) }
            equal(try? String(contentsOfFile: path, encoding: .utf8), wanted, "the KDE mock glossary is up to date (TOKENMETER_WRITE_MOCKS=1 rewrites it)")
        }
        // The KDE window's palette finds figures by their words, and says where Gizmo points.
        let palette = CommandPalette.items(CommandPalette.Sources(platform: .linux))
        let found = CommandPalette.search("where is first token", in: palette)
        equal(found.first { $0.group == .figures }?.action, "figure:performance.firstToken", "the palette answers “where is first token”")
        expect(!CommandPalette.search("", in: palette).contains { $0.group == .figures }, "figures wait for something typed")
        expect(palette.contains { $0.action == "gizmo-explain" }, "the palette starts Explain mode")
        for page in GizmoGuide.pages { expect(GizmoGuide.purposes[page] != nil, "\(page) has a first-visit line") }
        for kind in ["finding", "anomaly", "forecast", "agent", "mesh", "lab", "record", "firstVisit"] {
            for mode in GizmoPersonality.HumorMode.allCases {
                expect(!(GizmoGuide.flourishes[kind]?[mode] ?? []).isEmpty, "\(kind) has a \(mode.title) flourish")
            }
        }
    }
}
