import Foundation

/// Two machines merging each other's Gizmo end up the same, whichever goes first.
extension Tests {
    static func gizmoSync() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var mac = GizmoState(), linux = GizmoState()
        mac.economy = GizmoEconomy(preset: .regular, unit: 10_000)
        mac.economy.preset = .auto
        mac.economy.calibratedAt = t0
        linux.economy = GizmoEconomy(preset: .regular, unit: 10_000)
        linux.economy.preset = .auto
        linux.economy.inputUnit = 2_000
        linux.economy.calibratedAt = t0.addingTimeInterval(86_400)
        mac.humor = .sarcastic
        linux.humor = .wholesome
        linux.changed["humor"] = t0
        mac.outfit = ["head": "Tiny Hard Hat"]
        mac.changed["outfit"] = t0.addingTimeInterval(10)
        linux.outfit = ["head": "none"]
        linux.changed["outfit"] = t0
        mac.seen = ["a", "b"]
        linux.seen = ["b", "c"]
        mac.weeksDone = ["2026-W46": t0.addingTimeInterval(50)]
        linux.weeksDone = ["2026-W46": t0, "2026-W45": t0]

        let missions = [GizmoMission(kind: .warmUp, tier: .easy, target: 100), GizmoMission(kind: .bigBrain, tier: .medium, target: 500)]
        var macBoard = GizmoBoard(day: "2026-11-16", missions: missions, clearedAt: nil)
        macBoard.missions[0].completedAt = t0.addingTimeInterval(30)
        var linuxBoard = macBoard
        linuxBoard.missions[0].completedAt = t0
        linuxBoard.missions[1].completedAt = t0.addingTimeInterval(5)
        mac.boards = ["2026-11-16": macBoard]
        linux.boards = ["2026-11-16": linuxBoard, "2026-11-15": GizmoBoard(day: "2026-11-15", missions: missions, clearedAt: nil)]

        let macShare = mac.share, linuxShare = linux.share
        var a = mac, b = linux
        expect(a.merge(linuxShare, from: "fedora", here: "studio"), "the Mac takes something in")
        expect(b.merge(macShare, from: "studio", here: "fedora"), "Linux takes something in")
        equal(a.share, b.share, "both machines end up with the same Gizmo")
        equal(a.economy.inputUnit, 10_000, "the economy set from history first wins")
        equal(a.humor, .wholesome, "a humor chosen by hand beats one never chosen")
        equal(a.outfit["head"], "Tiny Hard Hat", "the outfit chosen last wins")
        equal(a.seen, ["a", "b", "c"], "awards seen on either machine are seen")
        equal(a.weeksDone["2026-W46"], t0, "a week done counts from the first machine to finish it")
        equal(a.weeksDone.count, 2, "weeks done on either machine")
        equal(a.boards.count, 2, "boards from both machines")
        equal(a.boards["2026-11-16"]?.missions[0].completedAt, t0, "a mission counts as done the first time either saw it")
        expect(a.boards["2026-11-16"]?.missions[1].completedAt != nil, "a mission done on the other machine is done")
        expect(!a.merge(b.share, from: "fedora", here: "studio"), "merging again changes nothing")

        // Accessories unlocked on either machine stay unlocked on both; an older machine sends none.
        var keeper = GizmoState(), other2 = GizmoState()
        keeper.kept = ["Monocle"]
        other2.kept = ["Racing Scarf"]
        keeper.merge(other2.share, from: "b", here: "a")
        equal(keeper.kept, ["Monocle", "Racing Scarf"], "unlocks from both machines")
        var older = other2.share
        older.kept = nil
        expect(!keeper.merge(older, from: "b", here: "a"), "a share without unlocks takes none away")
        let encoded = try? JSONEncoder().encode(older)
        let decoded2 = encoded.flatMap { try? JSONDecoder().decode(GizmoShare.self, from: $0) }
        expect(decoded2 != nil && decoded2?.kept == nil, "a share from an older version still decodes")

        // Boards drawn from different histories: the one with more done stays, on both.
        var other = macBoard
        other.missions = [GizmoMission(kind: .nightOwl, tier: .stretch, target: 1)]
        equal(macBoard.merged(other, theirsWinsTie: false).missions.count, 2, "the board with more done stays")
        equal(other.merged(macBoard, theirsWinsTie: true).missions.count, 2, "the same board from the other side")
        let fresh = GizmoBoard(day: "2026-11-16", missions: other.missions, clearedAt: nil)
        let none = GizmoBoard(day: "2026-11-16", missions: missions, clearedAt: nil)
        equal(fresh.merged(none, theirsWinsTie: true).missions.count, none.merged(fresh, theirsWinsTie: false).missions.count,
              "a tie goes the same way on both")

        // A machine on an older version sends no Gizmo; its history still reads.
        let old = #"{"schema":1,"host":"old","days":{},"servers":{},"activity":{},"rows":[]}"#
        let decoded = try? SharedHistory.decoder.decode(SharedHistory.self, from: Data(old.utf8))
        expect(decoded != nil && decoded?.gizmo == nil, "a history without Gizmo still decodes")
    }
}

extension Tests {
    /// Two machines counting one server: the fuller count stands, once.
    @MainActor static func combinedUsage() {
        func day(_ prompt: Int) -> DayUsage { var d = DayUsage(); d.requests = 1; d.prompt = prompt; return d }
        let mac = SharedHistory(host: "studio", days: ["2026-11-16": day(1_000_000), "2026-11-10": day(500_000)],
                                servers: ["localhost:8000": ["2026-11-16": day(1_000_000), "2026-11-10": day(500_000)]],
                                activity: [:], rows: [])
        let names: (String) -> [String] = { _ in ["192.168.1.242:8000", "studio:8000"] }
        // Linux watched the Mac's server over the network for part of the 16th, and has a server of its own.
        let ownServers = ["192.168.1.242:8000": ["2026-11-16": day(20_000)], "localhost:8080": ["2026-11-16": day(3_000)]]
        let own = ["2026-11-16": day(23_000)]
        let twice = ["localhost:8000": Set(["2026-11-16"])]
        let all = FleetStore.combined(own: own, ownServers: ownServers, others: [FleetStore.Shared(history: mac, twice: twice, names: names)])
        equal(all["2026-11-16"]?.prompt, 1_003_000, "the Mac's fuller count stands, plus Linux's own server")
        equal(all["2026-11-10"]?.prompt, 500_000, "a day only the Mac counted")

        // The other way round: this machine's count is the fuller one.
        let fuller = ["192.168.1.242:8000": ["2026-11-16": day(2_000_000)]]
        let mine = FleetStore.combined(own: ["2026-11-16": day(2_000_000)], ownServers: fuller,
                                       others: [FleetStore.Shared(history: mac, twice: twice, names: names)])
        equal(mine["2026-11-16"]?.prompt, 2_000_000, "this machine's fuller count stands, once")
    }
}
