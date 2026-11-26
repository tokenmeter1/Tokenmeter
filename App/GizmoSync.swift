import Foundation

/// The part of Gizmo that is chosen or earned rather than worked out from usage, as one machine hands it to the
/// others with its shared history (`SharedHistory.gizmo`). Every machine that reads it merges it into its own, so
/// connected machines show one Gizmo: the same economy, humor and outfit, the same awards marked seen and the same
/// missions done. The rewards themselves need no syncing: each machine counts them from every machine's usage
/// together (`FleetStore.usage(.all)`), where a server two machines watch is counted once.
struct GizmoShare: Codable, Equatable {
    var economy: GizmoEconomy
    var humor: GizmoPersonality.HumorSetting
    var outfit: [String: String]
    /// When each choice was last made by hand, on whichever machine: "economy", "humor", "outfit".
    var changed: [String: Date]
    var seen: Set<String>
    var boards: [String: GizmoBoard]
    var weeksDone: [String: Date]
    /// Accessories ever unlocked, on any machine; they stay unlocked. Missing from older versions.
    var kept: Set<String>?
    /// The incident drills solved, on any machine. Missing from older versions.
    var cases: [String: DrillCase]?
    /// Gizmo as a guide: how often he speaks up, muted pages, tours taken. Missing from older versions.
    var guide: GizmoGuideState?
}

extension GizmoStore {
    /// One line for each connected machine on whether its Gizmo and this one's are in step, and what's missing
    /// when they aren't. Empty when no other machine is involved.
    var syncStatus: [String] {
        let fleet = FleetStore.shared
        let now = Date()
        /// Machines that read this one's history in the last two minutes.
        let readers = Set(SharedHistory.readers.filter { now.timeIntervalSince($0.value) < 120 }.keys)
        var lines: [String] = []
        var known: Set<String> = []
        for peer in fleet.peers {
            let history = fleet.histories[peer.address]
            let name = peer.report?.host ?? history?.host ?? peer.address
            known.insert(name)
            if fleet.historyRefused.contains(peer.address) {
                lines.append("\(name) doesn’t share its usage history, so its Gizmo isn’t synced. Put both machines in one mesh on the Mesh page.")
            } else if !peer.isOnline {
                lines.append("\(name) isn’t answering.")
            } else if let history {
                if history.gizmo == nil {
                    lines.append("\(name) runs an older Tokenmeter: its tokens count, but its outfit and other Gizmo choices don’t come through. Update it.")
                } else if readers.contains(name) {
                    lines.append("\(name): in sync both ways.")
                } else {
                    lines.append("\(name): its Gizmo comes here, but it doesn’t read this machine, so what you choose here and the tokens counted here don’t reach it. Put both machines in one mesh on the Mesh page.")
                }
            } else {
                lines.append("\(name): waiting for its usage history.")
            }
        }
        for reader in readers.subtracting(known).sorted() {
            lines.append("\(reader) reads this machine’s Gizmo, but this machine doesn’t read \(reader)’s, so what you choose there doesn’t reach here. Add \(reader) on the Mesh page.")
        }
        return lines
    }
}

extension GizmoState {
    var share: GizmoShare {
        GizmoShare(economy: economy, humor: humor, outfit: outfit, changed: changed, seen: seen, boards: boards, weeksDone: weeksDone,
                   kept: kept, cases: cases, guide: guide.shared)
    }

    /// Takes in what `host` sent. Two machines that merge each other's end up the same, whichever goes first:
    /// a choice made later by hand wins; between two never chosen by hand, the economy set from history first
    /// wins, and otherwise the machine whose name sorts last. Seen awards, missions and weeks add up.
    /// Returns whether anything changed.
    @discardableResult
    mutating func merge(_ other: GizmoShare, from host: String, here: String) -> Bool {
        let before = self
        /// Whether the other machine's value should replace this one's, given when each was chosen by hand.
        func theirs(_ field: String, differs: Bool, tie: () -> Bool?) -> Bool {
            guard differs else { return false }
            let mine = changed[field] ?? .distantPast, their = other.changed[field] ?? .distantPast
            if mine != their { return their > mine }
            return tie() ?? (host > here)
        }
        if theirs("economy", differs: other.economy != economy, tie: {
            let mine = economy.calibratedAt ?? .distantFuture, their = other.economy.calibratedAt ?? .distantFuture
            return mine == their ? nil : their < mine
        }) {
            economy = other.economy
            changed["economy"] = other.changed["economy"]
        }
        if theirs("humor", differs: other.humor != humor, tie: { nil }) {
            humor = other.humor
            changed["humor"] = other.changed["humor"]
        }
        if theirs("outfit", differs: other.outfit != outfit, tie: { nil }) {
            outfit = other.outfit
            changed["outfit"] = other.changed["outfit"]
        }
        if let theirs = other.guide {
            let mine = changed["guide"] ?? .distantPast, their = other.changed["guide"] ?? .distantPast
            let newer = their > mine || (their == mine && host > here && theirs.shared != guide.shared)
            guide.merge(theirs, newer: newer && their > .distantPast)
            if newer, their > .distantPast { changed["guide"] = their }
        }
        seen.formUnion(other.seen)
        kept.formUnion(other.kept ?? [])
        for (id, solved) in other.cases ?? [:] { cases[id] = Drills.better(cases[id], solved) }
        for (week, date) in other.weeksDone { weeksDone[week] = min(weeksDone[week] ?? date, date) }
        for (day, board) in other.boards {
            boards[day] = boards[day].map { $0.merged(board, theirsWinsTie: host > here) } ?? board
        }
        let kept = boards.keys.sorted().suffix(GizmoState.boardsKept)
        if boards.count > kept.count { boards = boards.filter { kept.contains($0.key) } }
        return self != before
    }
}

extension GizmoBoard {
    /// One day's board from two machines. Drawn from the same history they hold the same missions, and a mission
    /// counts as done from the first time either machine saw it done. Drawn from different histories (one machine
    /// drew it before the other's history arrived), the board with more done stays, or on a tie the one the
    /// machines agree on.
    func merged(_ other: GizmoBoard, theirsWinsTie: Bool) -> GizmoBoard {
        func same(_ a: GizmoBoard, _ b: GizmoBoard) -> Bool {
            a.missions.map { "\($0.kind.rawValue)/\($0.tier.rawValue)/\($0.target)" } == b.missions.map { "\($0.kind.rawValue)/\($0.tier.rawValue)/\($0.target)" }
        }
        guard same(self, other) else {
            if other.done != done { return other.done > done ? other : self }
            return theirsWinsTie ? other : self
        }
        var board = self
        for index in board.missions.indices {
            board.missions[index].completedAt = Self.earlier(board.missions[index].completedAt, other.missions[index].completedAt)
        }
        board.clearedAt = Self.earlier(clearedAt, other.clearedAt)
        return board
    }

    private static func earlier(_ a: Date?, _ b: Date?) -> Date? {
        guard let a else { return b }
        guard let b else { return a }
        return min(a, b)
    }
}
