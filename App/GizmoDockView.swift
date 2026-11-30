import AppKit
import SwiftUI

// Gizmo in the corner of the Mac's pages, as in the KDE window (Linux/kde/ui/GizmoDock.qml) and the web viewer:
// the Machine Room android in the outfit picked on his page, standing still (no animation loop) and redrawn only
// when something changes. When a page opens the service decides whether he pops up (POST /gizmo/guide, see
// App/GizmoGuide.swift); "Show Me" points a laser at the figure the note is about. A click on him reads his notes,
// or starts Explain mode when there are none; in Quiet the count on him says how many there are.
//
// A first visit offers the page's tour ("Take the Tour"): three figures pointed at and explained in turn, taken once a
// page; the service counts its stops as explained, toward the Tour Guide title and the Laser Pointer.
//
// Ask Gizmo (off until switched on in Settings): a question in your own words about the page, answered by a model on
// this machine's servers (App/GizmoAsk.swift); read again every second and a half only while it is being written.
// On an empty page, whose card has a Gizmo of its own, he stays out of the corner.
//
// Explain mode (?, Explain This Page in ⌘K, or his bubble; Esc ends it): he stays in his corner and says what the
// figure under the pointer is, from App/GizmoGlossary.swift, with what his notes say about it now. Figures are
// marked with `.gizmoFigure("<id>")`, which records where each is on the page; nothing runs while the pointer
// is still, and a move is looked at once a tenth of a second at most.

/// Where each marked figure is on the page showing, in the page's coordinate space (`GizmoDock.space`).
struct GizmoFigureFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    /// Marks a figure Gizmo can point at and explain: an id of App/GizmoGlossary.swift, with an optional subject
    /// after a colon for one of several ("monitor.servers:qwen3").
    func gizmoFigure(_ id: String) -> some View {
        accessibilityIdentifier("figure:" + id)
            .background(GeometryReader { proxy in
                Color.clear.preference(key: GizmoFigureFrames.self, value: [id: proxy.frame(in: .named(GizmoDock.space))])
            })
    }

    /// Puts Gizmo in the bottom right corner of a page, with what he needs to point and explain.
    /// What he says by himself when a page opens is one line above the page (`GizmoLineView`), so it never lies
    /// over a figure; the page starts under it.
    func gizmoDock(page: String) -> some View {
        VStack(spacing: 0) {
            GizmoLineView(page: page)
            gizmoDockPage(page: page)
        }
    }

    private func gizmoDockPage(page: String) -> some View {
        coordinateSpace(name: GizmoDock.space)
            .onPreferenceChange(GizmoFigureFrames.self) { frames in
                // A figure that isn't drawn (an empty card) has no size and can't be pointed at.
                MainActor.assumeIsolated {
                    GizmoDock.shared.frames = frames.filter { $0.value.width > 1 && $0.value.height > 1 }
                    GizmoDock.shared.framesMoved()
                }
            }
            .onContinuousHover(coordinateSpace: .named(GizmoDock.space)) { phase in
                MainActor.assumeIsolated { GizmoDock.shared.hover(phase) }
            }
            .overlay {
                GeometryReader { proxy in
                    GizmoDockView(page: page, area: proxy.size)
                }
            }
    }
}

@MainActor
final class GizmoDock: ObservableObject {
    static let shared = GizmoDock()
    nonisolated static let space = "gizmoPage"

    /// The service's answer for a page (Linux/Endpoints.swift `GuideAnswer`), the parts shown here.
    struct Answer: Decodable {
        struct Note: Decodable, Equatable {
            let key: String
            let kind: String
            let figure: String?
            let text: String
            let flourish: String?
            let weight: Int
        }
        let page: String
        let presence: String
        let shown: Bool
        let pop: Note?
        let notes: [Note]
        let badge: Int
        let stage: Int
        let mood: String
        let wearing: [String]
        struct Stop: Decodable, Equatable { let figure: String, title: String, text: String }
        let toured: Bool?
        let tour: [Stop]?
        let ask: Bool?
    }

    /// GET /gizmo/ask: the answer to the last question.
    struct Reply: Decodable, Equatable {
        let status: String
        let question: String
        let model: String
        let text: String
    }

    @Published private(set) var answer: Answer?
    @Published var note: Answer.Note?
    @Published var index = 0
    @Published var line = ""
    /// The note came by itself when the page opened: it shows as the line above the page until asked for more.
    @Published var brief = false
    @Published private(set) var explaining = false
    /// The page's tour while it is taken, and the stop showing.
    @Published private(set) var touring = false
    @Published private(set) var stop = 0
    /// The figure under the pointer in Explain mode.
    @Published private(set) var spotted: String?
    /// The figure the laser is on, and when the ring was put there.
    @Published private(set) var pointed: String?
    @Published var reaction: Date?
    /// Ask Gizmo: the question field showing, and the answer being written or written.
    @Published var asking = false
    @Published private(set) var reply: Reply?
    /// Empty pages' cards showing now, each with a Gizmo of its own.
    @Published var emptyCards = 0

    /// Where the page's figures are. Not published: it changes as a page scrolls, and is read only when needed.
    var frames: [String: CGRect] = [:]
    /// The page's size as the dock last saw it, for Show Me on the line above the page.
    var pageArea: CGSize?
    private(set) var page = ""
    private var fade: Task<Void, Never>?
    private var lookAgain: Task<Void, Never>?
    private var followAgain: Task<Void, Never>?
    private var lastPoint: CGPoint?
    private var told: Set<String> = []
    private var keys: Any?

    var talking: Bool { note != nil || !line.isEmpty || explaining || touring || asking || reply != nil }
    /// The line above the page shows, and the bubble doesn't.
    var lineShown: Bool { brief && note != nil && !explaining && !touring && !asking && reply == nil }
    var tour: [Answer.Stop] { answer?.tour ?? [] }
    var standsHere: Bool { GizmoGuide.pages.contains(page) && !DrillMode.shared.active }

    private init() {
        // ? starts Explain mode (not while typing in a field), Esc ends it.
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let typing = NSApp.keyWindow?.firstResponder is NSText
            let plain = event.modifierFlags.intersection([.command, .control, .option]).isEmpty
            if event.charactersIgnoringModifiers == "?", plain, !typing {
                MainActor.assumeIsolated { GizmoDock.shared.explain(!GizmoDock.shared.explaining) }
                return nil
            }
            if event.keyCode == 53, MainActor.assumeIsolated({ GizmoDock.shared.explaining }) {
                MainActor.assumeIsolated { GizmoDock.shared.explain(false) }
                return nil
            }
            return event
        }
    }

    // MARK: Notes

    /// A page opened: the service says whether he pops up, and remembers that he did.
    func open(_ page: String) {
        touring = false
        explain(false)
        close()
        self.page = page
        guard standsHere, ServiceLink.isClient else { answer = nil; return }
        Task.detached {
            let reply = ServiceLink.request("POST", "/gizmo/guide", json: ["page": page])
            let answer = reply.flatMap { (200..<300).contains($0.code) ? try? JSONDecoder().decode(Answer.self, from: $0.body) : nil }
            await MainActor.run {
                guard GizmoDock.shared.page == page else { return }
                GizmoDock.shared.answer = answer
                if let pop = answer?.pop { GizmoDock.shared.say(pop, popped: true) }
            }
        }
    }

    /// `popped`: he spoke up by himself, so it is the line above the page and not the bubble.
    func say(_ found: Answer.Note, popped: Bool = false) {
        brief = popped
        index = max(0, answer?.notes.firstIndex(of: found) ?? 0)
        note = found
        line = ""
        reaction = Date()
    }

    func next() {
        guard let notes = answer?.notes, !notes.isEmpty else { return }
        say(notes[(index + 1) % notes.count])
    }

    func close() {
        note = nil
        line = ""
        brief = false
        asking = false
        reply = nil
        clearLaser()
    }

    // MARK: Ask Gizmo

    func ask(_ question: String) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        asking = false
        let page = page
        reply = Reply(status: "working", question: question, model: "", text: "")
        Task.detached {
            let sent = ServiceLink.request("POST", "/gizmo/ask", json: ["page": page, "question": question])
            var answer: Reply
            if let sent, sent.code == 200, let got = try? JSONDecoder().decode(Reply.self, from: sent.body) {
                answer = got
            } else {
                let said = sent.map { String(decoding: $0.body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
                answer = Reply(status: "failed", question: question, model: "", text: said.isEmpty ? "Tokenmeter's background service didn't answer." : said)
            }
            // Read again while it is being written.
            while answer.status == "working" {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard await MainActor.run(body: { GizmoDock.shared.reply?.question == question }) else { return }
                if let read = ServiceLink.request("GET", "/gizmo/ask"), read.code == 200,
                   let got = try? JSONDecoder().decode(Reply.self, from: read.body) { answer = got }
            }
            let done = answer
            await MainActor.run {
                guard GizmoDock.shared.reply?.question == question else { return }
                GizmoDock.shared.reply = done
            }
        }
    }

    func startAsking() {
        note = nil
        line = ""
        reply = nil
        asking = true
    }

    /// A click on him: his notes from the first, or Explain mode when there are none.
    func clicked() {
        if explaining { explain(false); return }
        // The line is showing: a click on him opens the bubble with the rest.
        if lineShown { brief = false; return }
        if talking { close(); return }
        if let first = answer?.notes.first { say(first) }
        // With Ask Gizmo on, the choices: ask, explain, or the tour.
        else if answer?.ask == true { line = "Nothing new on this page. Ask me about it, or press ? and point at anything." }
        else { explain(true) }
    }

    /// The bubble's buttons that change what he does on this Mac's pages, passed to the service.
    func tell(_ action: String, _ value: String, then: (@MainActor () -> Void)? = nil) {
        Task.detached {
            _ = ServiceLink.change("POST", "/gizmo", json: ["action": action, "value": value])
            await MainActor.run { then?() }
        }
    }

    func dismiss() {
        if let note, note.kind != "smallTalk", note.kind != "firstVisit" { tell("dismiss", note.kind) }
        close()
    }

    func muteHere() {
        let page = page
        close()
        tell("mutePage", page) { GizmoDock.shared.open(page) }
    }

    func snooze() {
        close()
        tell("snooze", "")
    }

    // MARK: Pointing

    /// The frame of the figure with `id`: that one exactly, else the first of its kind.
    func frame(of id: String) -> (id: String, rect: CGRect)? {
        if let rect = frames[id] { return (id, rect) }
        let base = id.split(separator: ":").first.map(String.init) ?? id
        return frames.filter { $0.key == base || $0.key.hasPrefix(base + ":") }
            .min { $0.key < $1.key }.map { (id: $0.key, rect: $0.value) }
    }

    /// Points the laser at a figure, if it is on the page; for a few seconds, or while explaining.
    func point(at id: String?, area: CGSize? = nil) {
        guard let id, let found = frame(of: id) else {
            note = nil
            line = "That figure isn't on the page right now."
            return
        }
        if let area, !CGRect(origin: .zero, size: area).intersects(found.rect) {
            note = nil
            line = found.rect.minY > area.height ? "It's further down the page: scroll down and I'll point again." : "It's further up the page."
            return
        }
        pointed = found.id
        fade?.cancel()
        guard !explaining, !touring else { return }
        fade = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.pointed = nil
        }
    }

    /// A figure the command palette found: pointed at, and what it is said.
    func show(figure id: String) {
        close()
        guard let found = frame(of: id), let figure = GizmoGlossary.figure(id) else {
            line = "That figure isn't on the page right now."
            return
        }
        pointed = found.id
        line = figure.title + ": " + figure.what
        fade?.cancel()
        fade = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.pointed = nil
        }
    }

    func clearLaser() {
        fade?.cancel()
        pointed = nil
    }

    // MARK: Tour

    func startTour(area: CGSize) {
        guard !tour.isEmpty else { return }
        explain(false)
        close()
        touring = true
        showStop(0, area: area)
    }

    func showStop(_ at: Int, area: CGSize) {
        stop = at
        note = nil
        point(at: tour[at].figure, area: area)
        // The tour goes on when a figure isn't in view; its words are in the bubble regardless.
        line = ""
        reaction = Date()
    }

    func nextStop(area: CGSize) {
        if stop + 1 < tour.count { showStop(stop + 1, area: area) } else { endTour(taken: true) }
    }

    /// Taken to the end, or turned down: either way it isn't offered again on this page.
    func endTour(taken: Bool) {
        touring = false
        tell(taken ? "tour" : "tourSkip", page)
        close()
        if taken { line = "That's the tour. Press ? any time and point at anything else." }
    }

    // MARK: Explain mode

    func explain(_ on: Bool) {
        guard on != explaining, !on || standsHere else { return }
        if on { touring = false }
        explaining = on
        spotted = nil
        note = nil
        line = ""
        clearLaser()
        if on { reaction = Date() }
    }

    func hover(_ phase: HoverPhase) {
        guard explaining else { return }
        switch phase {
        case .active(let point):
            lastPoint = point
            guard lookAgain == nil else { return }
            lookAgain = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let self else { return }
                self.lookAgain = nil
                if let point = self.lastPoint { self.look(at: point) }
            }
        case .ended:
            lastPoint = nil
        }
    }

    /// The page scrolled (wheel, trackpad or keys) or laid out again: the figures moved though the pointer didn't, and
    /// no hover comes for a still pointer. So he looks again where the pointer is, and the ring, drawn from `frames`
    /// (not published), is redrawn on its figure. Once a tenth of a second at most while the page moves.
    func framesMoved() {
        guard explaining || pointed != nil, followAgain == nil else { return }
        followAgain = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard let self else { return }
            self.followAgain = nil
            if self.explaining, let point = self.lastPoint { self.look(at: point) }
            self.objectWillChange.send()
        }
    }

    /// The smallest figure under a point of the page, so a tile wins over the card it sits in.
    private func look(at point: CGPoint) {
        guard explaining else { return }
        let found = frames.filter { $0.value.contains(point) }.min { $0.value.width * $0.value.height < $1.value.width * $1.value.height }?.key
        guard found != spotted else { return }
        spotted = found
        pointed = found
        if let found {
            let base = found.split(separator: ":").first.map(String.init) ?? found
            // Remembered for his Tour Guide title, once a figure while the app runs.
            if GizmoGlossary.figure(base) != nil, !told.contains(base) {
                told.insert(base)
                tell("explained", base)
            }
        }
    }

    /// What Gizmo says about the figure under the pointer: what it is, and what his notes say about it now.
    var explanation: (title: String, what: String, now: [String])? {
        guard let spotted, let figure = GizmoGlossary.figure(spotted) else { return nil }
        let now = (answer?.notes ?? []).filter { ($0.figure?.split(separator: ":").first.map(String.init)) == figure.id }.map(\.text)
        return (figure.title, figure.what, now)
    }

    var mood: GizmoMood {
        ["bored": .bored, "content": .content, "busy": .busy, "concerned": .concerned, "overwhelmed": .overwhelmed][answer?.mood ?? ""] ?? .content
    }

    var wearing: [GizmoAccessory] { (answer?.wearing ?? []).compactMap(GizmoAccessory.init(rawValue:)) }
}

/// Gizmo standing in the corner, his bubble above, and the laser to the figure he points at.
struct GizmoDockView: View {
    let page: String
    /// The page's size, to tell whether a figure is in view.
    let area: CGSize
    @ObservedObject private var dock = GizmoDock.shared
    @ObservedObject private var drill = DrillMode.shared

    @State private var question = ""
    @FocusState private var questionFocused: Bool

    private static let size = CGSize(width: 60, height: 74)
    private static let ink = Color(red: 0x12 / 255, green: 0x18 / 255, blue: 0x29 / 255)
    private static let accent = Color(red: 0x6A / 255, green: 0x55 / 255, blue: 0xD8 / 255)

    private var shown: Bool {
        dock.standsHere && !drill.active && (dock.answer?.shown == true || dock.explaining) && dock.emptyCards == 0
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if shown {
                laser
                VStack(alignment: .trailing, spacing: 8) {
                    if dock.talking, !dock.lineShown { bubble }
                    figure
                }
                .padding(.trailing, 18)
                .padding(.bottom, 10)
            }
        }
        .frame(width: area.width, height: area.height, alignment: .bottomTrailing)
        .onAppear { dock.pageArea = area; dock.open(page) }
        .onChange(of: area) { _, area in dock.pageArea = area }
        .onChange(of: page) { _, page in dock.open(page) }
        .onChange(of: drill.active) { _, _ in dock.open(page) }
    }

    /// Where his hand is, in the page's coordinates.
    private var hand: CGPoint {
        CGPoint(x: area.width - 18 - Self.size.width * 0.78, y: area.height - 10 - Self.size.height * 0.5)
    }

    @ViewBuilder private var laser: some View {
        if let id = dock.pointed, let found = dock.frame(of: id) {
            let ring = found.rect.insetBy(dx: -4, dy: -4)
            let tip = CGPoint(x: min(max(hand.x, ring.minX), ring.maxX), y: min(max(hand.y, ring.minY), ring.maxY))
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(RoomColors.violet, lineWidth: 3)
                    .frame(width: ring.width, height: ring.height)
                    .offset(x: ring.minX, y: ring.minY)
                Path { path in path.move(to: hand); path.addLine(to: tip) }
                    .stroke(RoomColors.violet, style: StrokeStyle(lineWidth: 2.5, dash: [6, 5]))
                Circle().fill(RoomColors.violet).frame(width: 10, height: 10).offset(x: tip.x - 5, y: tip.y - 5)
            }
            .frame(width: area.width, height: area.height, alignment: .topLeading)
            .allowsHitTesting(false)
        }
    }

    private var figure: some View {
        let answer = dock.answer
        return GizmoAvatar(stage: answer?.stage ?? 0, mood: dock.mood, accessories: dock.wearing, reaction: dock.reaction, still: true)
            .frame(width: Self.size.width, height: Self.size.height)
            .overlay(alignment: .topTrailing) {
                if let answer, answer.presence == "quiet", answer.badge > 0, !dock.talking {
                    Text("\(answer.badge)")
                        .font(.system(size: 10, weight: .bold)).foregroundStyle(Color.black)
                        .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18)
                        .background(Capsule().fill(RoomColors.amber))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { dock.clicked() }
            .help("Gizmo: click for what's worth knowing here. Press ? to have him explain any figure.")
            .accessibilityAddTraits(.isButton)
    }

    private var bubble: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(header).font(.system(size: 10, weight: .bold)).tracking(1).foregroundStyle(Self.accent)
                Spacer()
                if !dock.explaining, !dock.touring, dock.note != nil, let notes = dock.answer?.notes, notes.count > 1 {
                    Text("\(dock.index + 1) of \(notes.count)").font(.system(size: 10, weight: .bold)).foregroundStyle(Self.accent)
                }
            }
            if dock.asking {
                TextField("Ask about this page…", text: $question)
                    .textFieldStyle(.roundedBorder)
                    .focused($questionFocused)
                    .onSubmit { dock.ask(question) }
                    .onAppear { question = ""; questionFocused = true }
                    .onExitCommand { dock.asking = false }
            } else {
                says.font(.system(size: 13)).foregroundStyle(Self.ink).fixedSize(horizontal: false, vertical: true)
            }
            buttons
        }
        .padding(12)
        .frame(width: 320, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(red: 0xF2 / 255, green: 0xF4 / 255, blue: 0xFB / 255)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(red: 0xC5 / 255, green: 0xCC / 255, blue: 0xE0 / 255)))
        .shadow(color: .black.opacity(0.4), radius: 14, y: 8)
    }

    private var header: String {
        if dock.touring { return "GIZMO · TOUR · \(dock.stop + 1) OF \(dock.tour.count)" }
        if dock.explaining { return "GIZMO · EXPLAINING" }
        if dock.note != nil { return "GIZMO · " + GizmoGuide.title(page).uppercased() }
        return "GIZMO"
    }

    private var says: Text {
        if let reply = dock.reply {
            let head = Text(reply.question).bold() + Text("\n")
            if reply.status == "working" { return head + Text("Thinking it over" + (reply.model.isEmpty ? "" : " with \(reply.model)") + "…").italic() }
            let credit = reply.status == "done" && !reply.model.isEmpty ? Text("\n\(reply.model)'s words, from what I know about this page.").italic() : Text("")
            return head + Text(reply.text) + credit
        }
        if dock.touring, dock.stop < dock.tour.count {
            let stop = dock.tour[dock.stop]
            return Text(stop.title).bold() + Text("\n" + stop.text)
        }
        if dock.explaining {
            guard let explained = dock.explanation else {
                return Text("Point at any figure on the page and I'll tell you what it is. Esc when you're done.")
            }
            var text = Text(explained.title).bold() + Text("\n" + explained.what)
            for said in explained.now { text = text + Text("\n\nRight now: ").bold() + Text(said) }
            return text
        }
        if let note = dock.note {
            let flourish = note.flourish.map { $0.isEmpty ? Text("") : Text(" " + $0).italic() } ?? Text("")
            return Text(note.text).bold() + flourish
        }
        return Text(dock.line)
    }

    private var buttons: some View {
        HStack(spacing: 6) {
            if dock.asking {
                act("Ask", primary: true) { dock.ask(question) }
                act("×") { dock.close() }
            } else if let reply = dock.reply {
                if reply.status != "working" { act("Ask Again", primary: true) { dock.startAsking() } }
                act("×") { dock.close() }
            } else if dock.touring {
                act(dock.stop + 1 < dock.tour.count ? "Next" : "Done", primary: true) { dock.nextStop(area: area) }
                act("Skip Tour") { dock.endTour(taken: false) }
            } else if dock.explaining {
                act("Stop Explaining", primary: true) { dock.explain(false) }
            } else if let note = dock.note {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        if note.kind == "firstVisit", offersTour { act("Take the Tour", primary: true) { dock.startTour(area: area) } }
                        if note.figure != nil { act("Show Me", primary: true) { dock.point(at: note.figure, area: area) } }
                        if (dock.answer?.notes.count ?? 0) > 1 { act("Next") { dock.next() } }
                        act("Not on This Page") { dock.muteHere() }
                    }
                    HStack(spacing: 6) {
                        act("Quiet Until Tomorrow") { dock.snooze() }
                        act("×") { dock.dismiss() }
                    }
                }
            } else {
                if offersTour { act("Take the Tour", primary: true) { dock.startTour(area: area) } }
                if dock.answer?.ask == true { act("Ask…") { dock.startAsking() } }
                act("Explain This Page") { dock.explain(true) }
                act("×") { dock.close() }
            }
        }
    }

    private var offersTour: Bool { !dock.tour.isEmpty && dock.answer?.toured != true }

    private func act(_ title: String, primary: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11)).lineLimit(1)
                .foregroundStyle(primary ? Color.white : Color(red: 0x26 / 255, green: 0x30 / 255, blue: 0x49 / 255))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6).fill(primary ? Self.accent : Color.white))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(primary ? Self.accent : Color(red: 0xC5 / 255, green: 0xCC / 255, blue: 0xE0 / 255)))
        }
        .buttonStyle(.plain)
    }
}

/// What Gizmo says by himself when a page opens, as one line above the page: the page moves down by its height, so
/// it never lies over a figure. Show Me points at what it is about, More opens his bubble with the rest (the other
/// notes, Not on This Page, Quiet Until Tomorrow), × waves it away.
struct GizmoLineView: View {
    let page: String
    @ObservedObject private var dock = GizmoDock.shared
    @ObservedObject private var drill = DrillMode.shared

    private static let accent = Color(red: 0x6A / 255, green: 0x55 / 255, blue: 0xD8 / 255)

    private var note: GizmoDock.Answer.Note? {
        guard dock.lineShown, dock.standsHere, !drill.active, dock.answer?.shown == true, dock.emptyCards == 0 else { return nil }
        return dock.note
    }

    var body: some View {
        if let note {
            HStack(spacing: 8) {
                Text("GIZMO").font(.system(size: TextLook.pt(10), weight: .bold)).tracking(1).foregroundStyle(RoomColors.violet)
                said(note).font(.system(size: TextLook.pt(13))).foregroundStyle(RoomColors.ink)
                    .lineLimit(1).truncationMode(.tail)
                    .help(note.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if note.figure != nil { act("Show Me", primary: true) { dock.point(at: note.figure, area: dock.pageArea) } }
                act("More") { dock.brief = false }
                act("×") { dock.dismiss() }
                    .accessibilityLabel("Close Gizmo's note")
            }
            .padding(.leading, 24).padding(.trailing, 14).padding(.vertical, 6)
            .background(Self.accent.opacity(0.16))
            .background(RoomColors.background)
            .overlay(alignment: .bottom) { Rectangle().fill(RoomColors.line).frame(height: 1) }
        }
    }

    private func said(_ note: GizmoDock.Answer.Note) -> Text {
        let flourish: String = note.flourish ?? ""
        let head: Text = Text(note.text).bold()
        return flourish.isEmpty ? head : head + Text(" " + flourish).italic()
    }

    private func act(_ title: String, primary: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: TextLook.pt(11))).lineLimit(1)
                .foregroundStyle(primary ? Color.white : RoomColors.ink)
                .padding(.horizontal, 9).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6).fill(primary ? RoomColors.blue : Color.white.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(primary ? RoomColors.blue : RoomColors.line))
        }
        .buttonStyle(.plain)
    }
}
