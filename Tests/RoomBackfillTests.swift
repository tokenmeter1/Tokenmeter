import Foundation

/// Filling the stretches this machine's Tokenmeter wasn't running with what the connected machines recorded:
/// the Machine Room's frames, the request log and the day counts.
extension Tests {
    @MainActor static func roomBackfill() {
        let t0 = Date(timeIntervalSince1970: 1_763_400_000)
        func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
        func frame(_ minutes: Double, start: Bool? = nil, here: Bool = true, studio: Bool = true, tps: Double? = nil) -> RoomFrame {
            var frame = RoomFrame(CampusState(at: at(minutes)))
            frame.plots = [RoomFrame.Plot(id: "here", name: "Forge", online: here, gpu: 40),
                           RoomFrame.Plot(id: "studio.local", name: "Studio", online: studio, gpu: studio ? 20 : nil)]
            frame.facilities = [RoomFrame.Facility(id: "here|127.0.0.1:8080|llama.cpp", machine: "Forge", engine: "llama.cpp",
                                                   state: here ? "online" : "offline", models: ["Qwen"], active: 1, tps: 40),
                                RoomFrame.Facility(id: "studio.local|127.0.0.1:8000|Kapitsa", machine: "Studio", engine: "Kapitsa",
                                                   state: studio ? "online" : "offline", models: studio ? ["DeepSeek"] : [], tps: tps)]
            frame.start = start
            return frame
        }

        // MARK: When this machine wasn't recording.
        // Old frames, written only on a change: a quiet hour between them is not a stretch Tokenmeter was off.
        let old = [frame(0), frame(60)]
        equal(RoomBackfill.downtime(old), [], "a quiet stretch between old frames is not downtime")
        // A run's first frame says the stretch before it wasn't recorded; after it, frames come every five
        // minutes, so a longer silence (the machine asleep) is one too.
        let own = [frame(0), frame(60), frame(180, start: true), frame(185), frame(260), frame(265)]
        let down = RoomBackfill.downtime(own)
        equal(down, [DateInterval(start: at(60), end: at(180)), DateInterval(start: at(185), end: at(260))],
              "the stretch before a start, and a silence once frames are steady")
        expect(RoomBackfill.covers(down, at(100).timeIntervalSince1970), "a moment inside a stretch")
        expect(!RoomBackfill.covers(down, at(182).timeIntervalSince1970), "a moment Tokenmeter was running")

        // MARK: Another machine's frames, named as this machine names it.
        // Studio's own frame: Studio is "here" there, and it saw Forge as a stopped machine.
        var theirs = RoomFrame(CampusState(at: at(90)))
        theirs.plots = [RoomFrame.Plot(id: "here", name: "Studio", online: true, gpu: 75),
                        RoomFrame.Plot(id: "forge.local", name: "Forge", online: false)]
        theirs.facilities = [RoomFrame.Facility(id: "here|127.0.0.1:8000|Kapitsa", machine: "Studio", engine: "Kapitsa",
                                                state: "online", models: ["DeepSeek"], active: 2, tps: 55),
                             RoomFrame.Facility(id: "forge.local|127.0.0.1:8080|llama.cpp", machine: "Forge", engine: "llama.cpp",
                                                state: "offline")]
        let named = RoomBackfill.translate([theirs], address: "studio.local")
        equal(named.first?.plots.map(\.id), ["studio.local"], "only its own plot, under its address here")
        equal(named.first?.facilities.map(\.id), ["studio.local|127.0.0.1:8000|Kapitsa"], "only its own buildings, renamed")

        // MARK: Into the gaps.
        var later = named[0]
        later.at = at(150)
        later.facilities[0].tps = 12
        // The frame Studio had last written before the stretch stands at its start.
        var before = named[0]
        before.at = at(50)
        before.facilities[0].tps = 30
        // A frame from after the stretch, when this machine was running again, is left out.
        var running = named[0]
        running.at = at(182)
        let borrowed = ["studio.local": [before, named[0], later, running]]
        let filled = RoomBackfill.compose(own: own, borrowed: borrowed, downtime: [down[0]], here: "Forge")
        equal(filled.map(\.at), [0, 50, 60, 90, 150, 180, 182, 185, 260, 265].map(at), "a moment at every frame any machine wrote")
        let added = filled.filter { $0.filled != nil }
        // At 50 minutes this machine's last frame, with something running, was 50 minutes old: not recorded either.
        equal(added.map(\.at), [at(50), at(90), at(150)], "filled where this machine wasn't recording and Studio was")
        let mid = added[1]
        equal(mid.filled, "Studio", "says whose recording it is")
        equal(mid.plots.map(\.id), ["here", "studio.local"], "the same plots, in the same places")
        equal(mid.plots.map(\.online), [false, true], "this machine greyed out, Studio as it recorded itself")
        equal(mid.plots[1].gpu, 75, "with Studio's own figures")
        equal(mid.facilities.first { $0.id.hasPrefix("here|") }?.state, "offline", "this machine's buildings shut")
        equal(mid.facilities.first { $0.id.hasPrefix("here|") }?.tps, nil, "with no figures")
        equal(mid.facilities.filter { $0.id.hasPrefix("studio.local|") }.map(\.tps), [55], "Studio's building from its frame")
        equal(added[2].facilities.filter { $0.id.hasPrefix("studio.local|") }.map(\.tps), [12], "and its later frame")
        // While both ran, Studio still comes from its own recording.
        let both = filled.first { $0.at == at(60) }
        equal(both?.filled, nil, "a moment this machine recorded is its own")
        equal(both?.plots.first { $0.id == "here" }?.online, true, "with this machine as it recorded itself")
        equal(both?.facilities.filter { $0.id.hasPrefix("studio.local|") }.map(\.tps), [30], "and Studio from Studio's recording")
        let after = filled.first { $0.at == at(185) }
        equal(after?.facilities.filter { $0.id.hasPrefix("studio.local|") }.map(\.tps), [55], "Studio's latest frame, three minutes old")
        let stale = filled.first { $0.at == at(260) }
        equal(stale, own[4], "Studio's recording long gone quiet: this machine's own view of it stands")
        equal(filled.first { $0.at == at(180) }, { var f = own[2]; f.start = nil; return f }(), "and its own frames, unmarked")
        // A machine added only lately: this machine has no frame at all before its first.
        let late = RoomBackfill.compose(own: [own[2]], borrowed: borrowed, downtime: [], here: "Forge")
        equal(late.first?.at, at(50), "Studio's earlier recording is there")
        equal(late.first?.plots.map(\.id), ["here", "studio.local"], "with this machine, greyed out")
        equal(late.first?.plots.first?.name, "Forge", "under its name")
        equal(late.first?.filled, "Studio", "filled from Studio")

        // A machine that went quiet itself partway through: moments after that stay unrecorded.
        let quiet = RoomBackfill.compose(own: own, borrowed: ["studio.local": [named[0]]], downtime: [down[0]])
        equal(quiet.filter { $0.filled != nil }.map(\.at), [at(90)], "only Studio's one frame")
        let gone = RoomReplay.moment(at: at(120), frames: quiet)
        expect(!gone.recorded, "half an hour after Studio's last frame there is no recording")

        // The replay reads a filled moment and says so.
        let replayed = RoomReplay.moment(at: at(100), frames: filled)
        expect(replayed.recorded, "a filled moment counts as recorded")
        equal(replayed.filled, "Studio", "from Studio")
        expect(RoomReplay.note(replayed, now: at(300)).contains("filled in from what Studio recorded"), "the note says so")
        expect(RoomReplay.words(replayed, now: at(300)).contains("from Studio's recording"), "and Gizmo does")
        equal(replayed.state.plots.first { $0.id == "studio.local" }?.online, true, "Studio is up in the replay")
        equal(replayed.state.plots.first { $0.id == "here" }?.online, false, "and this machine greyed out")
        let ownMoment = RoomReplay.moment(at: at(183), frames: filled)
        equal(ownMoment.filled, nil, "this machine's own moments are its own")
        equal(ownMoment.state.plots.map(\.online), [true, true], "both machines up")
        // A stretch nobody recorded is still a gap.
        let nobody = RoomBackfill.compose(own: own, borrowed: [:], downtime: down)
        equal(nobody, own, "nothing borrowed, nothing filled")

        // Frames sent to another machine are never filled-in ones, and translating drops the marks.
        var marked = theirs
        marked.start = true
        marked.filled = "Forge"
        let clean = RoomBackfill.translate([marked], address: "studio.local")
        equal(clean.first?.start, nil, "no start mark")
        equal(clean.first?.filled, nil, "no filled mark")
        expect(RoomBackfill.translate([RoomFrame(CampusState(at: t0))], address: "x").isEmpty, "a frame with no plot of its own is dropped")

        // MARK: The request log and day counts.
        let day = UsageStore.dayFormat.string(from: at(100))
        func row(_ minutes: Double, _ prompt: Int, client: String? = nil) -> LoggedRequest {
            var row = LoggedRequest(server: "localhost:8000", engine: "Kapitsa", model: "DeepSeek", requests: 1, prompt: prompt,
                                    cached: 0, output: 100, at: at(minutes))
            row.client = client
            return row
        }
        // Studio counted its server all along; this machine watched it too, but not from minute 60 to 180.
        let rows = [row(30, 1_000), row(100, 5_000, client: "Claude Code"), row(120, 7_000), row(190, 2_000)]
        let missed = FleetStore.missed(rows, twice: ["localhost:8000": [day]], down: [down[0]])
        equal(missed["localhost:8000"]?[day]?.prompt, 12_000, "only the rows from while this machine wasn't running")
        equal(missed["localhost:8000"]?[day]?.requests, 2, "two requests")
        equal(missed["localhost:8000"]?[day]?.clients["Claude Code"], 5_100, "by app")
        equal(missed["localhost:8000"]?[day]?.clients[DayUsage.unidentified], 7_100, "the unnamed ones too")
        equal(missed["localhost:8000"]?[day]?.models["DeepSeek"], 12_200, "by model")
        equal(missed["localhost:8000"]?[day]?.hours.reduce(0, +), 12_200, "and by hour")
        equal(FleetStore.missed(rows, twice: [:], down: [down[0]]).count, 0, "a server only Studio counts needs nothing")

        func usage(_ prompt: Int) -> DayUsage { var d = DayUsage(); d.requests = 1; d.prompt = prompt; return d }
        let studio = SharedHistory(host: "Studio", days: [day: usage(10_000)], servers: ["localhost:8000": [day: usage(10_000)]],
                                   activity: [:], rows: rows)
        let names: (String) -> [String] = { _ in ["studio.local:8000"] }
        // This machine's count with what it missed is the fuller one, so it stands.
        let ownServers = ["studio.local:8000": [day: usage(9_000)]]
        let gap = ["localhost:8000": [day: DayUsage(rows: [row(100, 5_000)])]]
        let together = FleetStore.combined(own: [day: usage(9_000)], ownServers: ownServers,
                                           others: [FleetStore.Shared(history: studio, twice: ["localhost:8000": [day]], names: names,
                                                                      missed: gap)])
        equal(together[day]?.prompt, 14_000, "this machine's count plus what only Studio saw while it was off")
        let without = FleetStore.combined(own: [day: usage(9_000)], ownServers: ownServers,
                                          others: [FleetStore.Shared(history: studio, twice: ["localhost:8000": [day]], names: names)])
        equal(without[day]?.prompt, 10_000, "without it Studio's fuller count stands, as before")

        // MARK: The recording file, read without decoding all of it.
        func lines(_ frames: [RoomFrame]) -> Data {
            var data = Data()
            for frame in frames {
                data.append(try! StatusReport.encoder.encode(frame))
                data.append(UInt8(ascii: "\n"))
            }
            return data
        }
        let saved = [frame(0, start: true), frame(5), frame(10), frame(15, start: true), frame(20)]
        let file = lines(saved)
        let parser = ISO8601DateFormatter()
        equal(file.split(separator: UInt8(ascii: "\n")).map { RoomRecorder.time(of: $0, parser) }, saved.map(\.at),
              "each line's time is read from its start")
        equal(RoomRecorder.stamps(in: file), saved.map { RoomStamp(at: $0.at, start: $0.start == true) },
              "the stamps carry the starts without decoding the frames")
        equal(RoomBackfill.downtime(RoomRecorder.stamps(in: file)), RoomBackfill.downtime(saved), "downtime from the stamps alone")
        equal(RoomRecorder.frames(in: file, from: at(12)).map(\.at), [at(10), at(15), at(20)],
              "from a moment on: the frames after it and the one standing at it")
        equal(RoomRecorder.frames(in: file, from: at(10)).map(\.at), [at(5), at(10), at(15), at(20)],
              "a frame exactly at the moment, with the one before it")
        equal(RoomRecorder.frames(in: file, from: nil), saved, "every frame without a moment")
        equal(RoomRecorder.frames(in: file, from: at(-60)), saved, "a moment before them all")
        // Cutting back: the old ones at the front go, then enough more to keep the limit.
        let keepAll = RoomRecorder.keptStart(file, earliest: at(-1), limit: 10)
        equal(keepAll, file.startIndex, "nothing to drop")
        let byAge = RoomRecorder.keptStart(file, earliest: at(8), limit: 10)!
        equal(StatusReport.decoder.decode2(Data(file[byAge...])), Array(saved.suffix(3)), "frames older than the earliest go")
        let byCount = RoomRecorder.keptStart(file, earliest: at(-1), limit: 2)!
        equal(StatusReport.decoder.decode2(Data(file[byCount...])), Array(saved.suffix(2)), "over the limit, the oldest go")
        var broken = Data("not a frame\n".utf8)
        broken.append(file)
        equal(RoomRecorder.keptStart(broken, earliest: at(-1), limit: 10), broken.index(broken.startIndex, offsetBy: 12),
              "an unreadable line at the front goes too")
        equal(RoomRecorder.keptStart(Data(), earliest: at(0), limit: 10), nil, "an empty file")
    }
}

private extension JSONDecoder {
    /// The frames of saved lines, for the checks.
    func decode2(_ data: Data) -> [RoomFrame] {
        data.split(separator: UInt8(ascii: "\n")).compactMap { try? decode(RoomFrame.self, from: Data($0)) }
    }
}
