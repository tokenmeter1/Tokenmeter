import Foundation

// Gizmo's first-visit tours and What's New. A tour is three stops on a page, each a figure of the glossary
// (App/GizmoGlossary.swift) that he points at and explains in turn; it is offered with his first-visit note and
// from his bubble, and taken once a page. What's New is one note, shown once on the first page opened after an
// update that brought something worth telling (`news`, newest last), never on a first launch.
//
// Explaining figures (in Explain mode, or as tour stops) earns the Tour Guide title and the Laser Pointer.
extension GizmoGuide {
    /// One stop of a tour: the figure, its name, and what it is.
    struct Stop: Encodable, Equatable {
        let figure: String
        let title: String
        let text: String
    }

    /// Each page's tour, three figures in the order a newcomer reads the page.
    static let tours: [String: [String]] = [
        "monitor": ["monitor.serversOnline", "monitor.servers", "monitor.gpu"],
        "insights": ["insights.attention", "insights.anomalies", "insights.forecasts"],
        "usage": ["usage.tokens", "usage.chart", "usage.busiest"],
        "performance": ["performance.firstToken", "performance.writeSpeed", "performance.models"],
        "sessions": ["sessions.list", "sessions.wait", "sessions.tools"],
        "lab": ["lab.server", "lab.run", "lab.results"],
        "agents": ["agents.connect", "agents.here", "agents.mcp"],
        "mesh": ["mesh.members", "mesh.found", "mesh.add"],
    ]

    /// The tour of a page; empty for a page without one.
    static func tour(_ page: String) -> [Stop] {
        (tours[GizmoGuide.page(page)] ?? []).compactMap { id in
            GizmoGlossary.figure(id).map { Stop(figure: $0.id, title: $0.title, text: $0.what) }
        }
    }

    /// The title earned by having figures explained, and how many it takes.
    static let tourGuide = "Tour Guide"
    static let tourGuideFigures = 15

    static func isTourGuide(_ state: GizmoGuideState) -> Bool { state.explained.count >= tourGuideFigures }

    /// The dial on his visor in the corner of a page: the page's state when it has something to say, else the day's.
    /// One serious note and he is concerned, two or more and he is overwhelmed; a page with nothing but minor notes
    /// keeps the day's mood, and a calm page never shows him overwhelmed by the day alone.
    static func mood(day: GizmoMood, notes: [GizmoNote]) -> String {
        let serious = notes.filter { $0.weight >= 3 }.count
        if serious >= 2 { return "overwhelmed" }
        if serious == 1 { return "concerned" }
        switch day {
        case .asleep, .bored: return "bored"
        case .content: return "content"
        case .busy: return "busy"
        case .concerned, .overwhelmed: return notes.contains { $0.weight >= 2 } ? "concerned" : "busy"
        }
    }

    /// Something new worth telling once, by an id kept in `GizmoGuideState.newsSeen`.
    struct News: Equatable {
        let id: String
        let text: String
    }

    /// Newest last. Only the newest is ever said.
    static let news: [News] = [
        News(id: "guide-1", text: "I stand in the corner of the pages now. Press ? and point at anything and I'll say what it is; Settings, Gizmo, Gizmo on Pages says how often I speak up."),
    ]

    /// The newest What's New as a note, if it hasn't been said on this machine.
    static func whatsNew(_ state: GizmoGuideState, page: String, mode: GizmoPersonality.HumorMode, now: Date) -> GizmoNote? {
        guard let latest = news.last, state.newsSeen != latest.id else { return nil }
        return GizmoNote(key: "news|\(latest.id)", kind: "news", page: page, figure: nil, text: latest.text,
                         flourish: flourish("news", key: latest.id, mode: mode, now: now), weight: 2)
    }
}
