import Foundation

// MARK: - A friend's card, read strictly

/// Reads the card inside a Tokenmeter picture (the "tokenmeter-share" PNG text chunk) or web page (a
/// `<script type="application/json" id="tokenmeter-share">`). Only the card's own fields are read, as data: a card
/// larger than `largestCard`, one that isn't a card, or one from a kind this Tokenmeter doesn't know is refused,
/// and every text is cut short. Nothing in it is ever run or opened.
enum ShareReader {
    /// The most bytes of a file that are looked at, and of the card inside it. The apps send only a file's first
    /// `head` bytes: a picture's card sits right after its header, and a page's in its head.
    static let head = 262_144
    static let largestFile = 30_000_000
    static let largestCard = 96_000
    /// The longest text kept, and the most entries of any list.
    static let longestText = 160
    static let mostEntries = 40

    enum Failure: Error, Equatable {
        case tooLarge, noCard, unreadable

        var message: String {
            switch self {
            case .tooLarge: return "That file is too large to be a Tokenmeter card."
            case .noCard: return "That file has no Tokenmeter card inside it. Only a PNG or page saved from a Share sheet has one."
            case .unreadable: return "The card inside that file couldn't be read. It may be from a newer Tokenmeter, or changed by hand."
            }
        }
    }

    static func card(from file: Data) -> Result<ShareCard, Failure> {
        guard file.count <= largestFile else { return .failure(.tooLarge) }
        guard let json = SharePNG.card(in: file) ?? pageCard(file) else { return .failure(.noCard) }
        guard json.count <= largestCard else { return .failure(.tooLarge) }
        guard let card = try? JSONDecoder().decode(ShareCard.self, from: json) else { return .failure(.unreadable) }
        return .success(trimmed(card))
    }

    /// The card's JSON inside a saved web page.
    static func pageCard(_ file: Data) -> Data? {
        guard file.count <= largestFile, let text = String(data: file, encoding: .utf8),
              let marker = text.range(of: #"id="tokenmeter-share""#),
              let open = text[marker.upperBound...].range(of: ">"),
              let close = text[open.upperBound...].range(of: "</script>") else { return nil }
        // The page writes "<" inside the JSON as <, so the first </script> is the end.
        return Data(text[open.upperBound..<close.lowerBound].utf8)
    }

    /// Every text cut short and every list held to a few entries, so a hand-made card can't flood the page.
    static func trimmed(_ card: ShareCard) -> ShareCard {
        func cut(_ text: String) -> String { text.count > longestText ? String(text.prefix(longestText - 1)) + "…" : text }
        func figure(_ f: ShareFigure) -> ShareFigure {
            ShareFigure(id: cut(f.id), label: cut(f.label), value: cut(f.value), unit: cut(f.unit), grade: f.grade.map(cut), detail: cut(f.detail))
        }
        var card = card
        card.title = cut(card.title)
        card.subject = cut(card.subject)
        card.chips = card.chips.prefix(mostEntries).map(cut)
        card.headline = card.headline.map(figure)
        card.figures = card.figures.prefix(mostEntries).map(figure)
        card.tiles = card.tiles.prefix(mostEntries).map(figure)
        card.lines = card.lines.prefix(8).map(cut)
        card.date = card.date.map(cut)
        card.span = cut(card.span)
        card.footer = cut(card.footer)
        card.marks = card.marks.prefix(mostEntries).map(cut)
        card.table = card.table.map { table in
            ShareTable(columns: table.columns.prefix(8).map(cut), rows: table.rows.prefix(mostEntries).map { $0.prefix(8).map(cut) })
        }
        card.series = card.series.map { series in
            ShareSeries(label: cut(series.label), style: cut(series.style), points: Array(series.points.prefix(400)),
                        labels: series.labels.prefix(400).map(cut), highlight: series.highlight)
        }
        card.panels = card.panels.prefix(12).map { panel in
            SharePanel(id: cut(panel.id), title: cut(panel.title), rows: panel.rows.prefix(mostEntries).map {
                SharePanel.Row(label: cut($0.label), value: $0.value.map(cut), note: $0.note.map(cut), fraction: $0.fraction)
            })
        }
        card.fields = []
        card.leaks = []
        card.topology = nil
        return card
    }
}

// MARK: - Side by side

/// Your card beside a friend's, figure by figure, with how far apart they are. A card is a file anyone can edit,
/// so the friend's side is always "not verified".
struct ShareComparison: Codable, Equatable {
    struct Row: Codable, Equatable {
        var id: String
        var label: String
        var mine: String
        var theirs: String
        /// "2× faster", "about the same", "can't compare".
        var difference: String
        /// "better", "worse", "same" or "none", from your side.
        var tone: String
    }
    var kind: ShareKind
    var title: String
    /// Whether the two were made the same way (the same recipe), so the gaps mean something.
    var comparable: Bool
    var verdict: String
    var mine: String
    var theirs: String
    var rows: [Row]
    var notes: [String]
    var notVerified = "Not verified: a card is a file anyone can edit, so treat its figures as what someone says."
}

enum ShareCompare {
    /// Figures where more is better, and where less is.
    static let higherIsBetter: Set<String> = ["writeSpeed", "readSpeed", "throughput", "generation", "perWattHour", "cached", "cache"]
    static let lowerIsBetter: Set<String> = ["firstToken", "perToken"]
    /// Of those, the ones that are a speed ("faster", "slower").
    static let speeds: Set<String> = ["writeSpeed", "readSpeed", "throughput", "generation", "firstToken"]

    /// A figure's number, from how a card prints it: "1,180", "156K", "61.4", "0.21 s", "2 m 10 s", "2 h 10 min",
    /// "99%". Nil for anything else.
    static func number(_ text: String) -> Double? {
        let value = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "")
        if value.hasSuffix("%") { return Double(value.dropLast()) }
        let words = value.split(separator: " ").map(String.init)
        if words.count >= 2, words.count % 2 == 0 {
            let units: [String: Double] = ["h": 3600, "min": 60, "m": 60, "s": 1, "ms": 0.001]
            var total = 0.0
            for index in stride(from: 0, to: words.count, by: 2) {
                guard let amount = Double(words[index]), let unit = units[words[index + 1]] else { return nil }
                total += amount * unit
            }
            return total
        }
        guard words.count == 1 else { return nil }
        let scales: [Character: Double] = ["K": 1e3, "M": 1e6, "B": 1e9]
        if let last = value.last, let scale = scales[last], let amount = Double(value.dropLast()) { return amount * scale }
        return Double(value)
    }

    /// "2× faster", "1.6× more efficient", "about the same": `mine` against `theirs`, read from your side.
    static func difference(id: String, mine: Double?, theirs: Double?, percent: Bool) -> (String, String) {
        guard let mine, let theirs, mine.isFinite, theirs.isFinite else { return ("can't compare", "none") }
        if percent {
            let gap = mine - theirs
            guard abs(gap) >= 2 else { return ("about the same", "same") }
            let points = "\(Int(abs(gap).rounded())) points " + (gap > 0 ? "higher" : "lower")
            let tone = higherIsBetter.contains(id) ? (gap > 0 ? "better" : "worse") : "same"
            return (points, tone)
        }
        guard mine > 0, theirs > 0 else { return mine == theirs ? ("about the same", "same") : ("can't compare", "none") }
        let ratio = max(mine, theirs) / min(mine, theirs)
        guard ratio >= 1.05 else { return ("about the same", "same") }
        let times = ratio >= 10 ? "\(Int(ratio.rounded()))×" : String(format: "%.1f×", ratio).replacingOccurrences(of: ".0×", with: "×")
        let more = mine > theirs
        if higherIsBetter.contains(id) || lowerIsBetter.contains(id) {
            let better = higherIsBetter.contains(id) ? more : !more
            let words = speeds.contains(id) ? (better ? "faster" : "slower")
                : id == "perWattHour" ? (better ? "more efficient" : "less efficient") : (better ? "better" : "worse")
            return ("\(times) \(words)", better ? "better" : "worse")
        }
        return ("\(times) \(more ? "more" : "less")", "same")
    }

    /// The headline, tiles and figures of a card, in order.
    static func figures(_ card: ShareCard) -> [ShareFigure] {
        [card.headline].compactMap { $0 } + card.tiles + card.figures
    }

    /// The recipe a card names in its chips ("Recipe standard-v1"), if any.
    static func recipe(_ card: ShareCard) -> String? {
        card.chips.first { $0.hasPrefix("Recipe ") }.map { String($0.dropFirst("Recipe ".count)) }
    }

    /// Who a side is: "You · M3 Ultra · oMLX", "Card · RTX 5090 · llama.cpp".
    static func label(_ who: String, _ card: ShareCard) -> String {
        ([who] + card.chips.filter { !$0.hasPrefix("Recipe ") }.prefix(2)).joined(separator: " · ")
    }

    /// Your card (nil when you have nothing of that kind yet) beside theirs.
    static func compare(mine: ShareCard?, theirs: ShareCard) -> ShareComparison {
        var notes: [String] = []
        let comparable: Bool
        let verdict: String
        if let mine, mine.kind != theirs.kind {
            comparable = false
            verdict = "Different cards: theirs is \(theirs.kind.title), so there is nothing of yours to set beside it"
        } else if theirs.kind == .standard {
            let recipe = recipe(theirs)
            comparable = recipe == LabRecipe.standard && mine.flatMap(Self.recipe) == LabRecipe.standard
            verdict = comparable ? "Same recipe \(LabRecipe.standard): comparable"
                : recipe == LabRecipe.standard ? "Run \(LabRecipe.standardTitle) in the Tuning Lab to set yours beside it"
                : "Not the same recipe: the figures were made differently"
        } else if theirs.kind == .bench {
            // A known recipe and the same hash on both: the figures were made the same way.
            let recipe = recipe(theirs)
            let known = BenchRecipe.all.contains { recipe == "\($0.id) · \($0.shortHash)" }
            comparable = known && recipe == mine.flatMap(Self.recipe)
            verdict = comparable ? "Same recipe \(recipe ?? ""): comparable"
                : known ? "Run \(recipe ?? "the same recipe") from Standard Runs in the Tuning Lab to set yours beside it"
                : "Not a recipe this Tokenmeter knows: the figures were made differently"
        } else {
            comparable = false
            verdict = "Same kind of card, different machines and work: a rough comparison only"
        }
        if let mine, mine.kind == theirs.kind, !mine.subject.isEmpty, !theirs.subject.isEmpty,
           mine.subject.caseInsensitiveCompare(theirs.subject) != .orderedSame, [.standard, .bench, .server, .speed].contains(theirs.kind) {
            notes.append("Different models: \(mine.subject) on yours, \(theirs.subject) on the card. The Lab measures speed, not how good the answers are.")
        }
        let ours = mine.map(figures) ?? []
        let theirFigures = figures(theirs)
        var rows: [ShareComparison.Row] = []
        var seen = Set<String>()
        for figure in theirFigures + ours where !seen.contains(figure.id) {
            seen.insert(figure.id)
            let a = ours.first { $0.id == figure.id }, b = theirFigures.first { $0.id == figure.id }
            func shown(_ f: ShareFigure?) -> String { f.map { $0.unit.isEmpty ? $0.value : "\($0.value) \($0.unit)" } ?? "— not on the card" }
            let percent = (a?.value ?? b?.value ?? "").hasSuffix("%")
            let units = a?.unit == b?.unit || a == nil || b == nil
            let (gap, tone) = mine?.kind == theirs.kind && units
                ? difference(id: figure.id, mine: a.flatMap { number($0.value) }, theirs: b.flatMap { number($0.value) }, percent: percent)
                : ("can't compare", "none")
            rows.append(.init(id: figure.id, label: (b ?? a)?.label ?? figure.id, mine: a == nil ? (mine == nil ? "—" : "— not on yours") : shown(a),
                              theirs: shown(b), difference: gap, tone: tone))
        }
        if mine == nil { notes.append("You have no \(theirs.kind.title) card yet, so only theirs is shown.") }
        // A standard run card with its result file inside: whether the figures are as signed, and how alike the setups are.
        if theirs.kind == .bench, let text = theirs.bench, let file = BenchFile.read(Data(text.utf8)) {
            switch BenchFile.check(file.run) {
            case "valid": notes.append("Their result file is inside the card and its signature holds: the figures are as their Tokenmeter measured them.")
            case "changed": notes.append("Their result file is inside the card, but it was changed after it was signed.")
            default: notes.append("Their result file is inside the card, unsigned.")
            }
            if let text = mine?.bench, let own = BenchFile.read(Data(text.utf8)) {
                notes.append(BenchComparison.make(own.run, file.run).sentence)
            }
        }
        return ShareComparison(kind: theirs.kind, title: theirs.kind.title + ": you and a friend's card", comparable: comparable,
                               verdict: verdict, mine: mine.map { label("You", $0) } ?? "You", theirs: label("Card", theirs),
                               rows: rows, notes: notes)
    }
}

// MARK: - Cards kept beside your runs

/// Friends' cards you chose to keep (Keep Beside My Runs), newest first, in `friend-cards.json`.
struct KeptCard: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var kept: Date
    var card: ShareCard
}

@MainActor
final class FriendCards {
    static let shared = FriendCards()
    nonisolated static let limit = 30
    private(set) var cards: [KeptCard] = []
    private var loaded = false

    private static var url: URL { AppPaths.support.appendingPathComponent("friend-cards.json") }

    private init() {}

    func all() -> [KeptCard] {
        load()
        return cards
    }

    /// Keeps a card unless the same one is kept already; returns its entry.
    @discardableResult func keep(_ card: ShareCard, at now: Date = Date()) -> KeptCard {
        load()
        if let same = cards.first(where: { $0.card == card }) { return same }
        let entry = KeptCard(kept: now, card: card)
        cards.insert(entry, at: 0)
        if cards.count > Self.limit { cards.removeLast(cards.count - Self.limit) }
        save()
        return entry
    }

    func remove(_ id: String) -> Bool {
        load()
        guard cards.contains(where: { $0.id == id }) else { return false }
        cards.removeAll { $0.id == id }
        save()
        return true
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: Self.url), let saved = try? JSONDecoder().decode([KeptCard].self, from: data) else { return }
        cards = saved
    }

    private func save() {
        Saver.shared.schedule(Self.url, within: 2) { [weak self] in self?.cards }
    }
}
