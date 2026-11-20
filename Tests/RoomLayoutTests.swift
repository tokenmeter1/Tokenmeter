import Foundation

/// The Machine Room's own layout: connected machines and buildings trading places, and the campus that
/// comes of it.
extension Tests {
    static func roomLayout() {
        let now = Date(timeIntervalSince1970: 1_763_410_935)
        func card(_ engine: String, _ model: String, port: Int, tps: Double? = nil) -> StatusReport.Server {
            var card = StatusReport.Server(id: "\(engine):\(port):\(model)", engine: engine, model: model,
                                           host: "127.0.0.1", port: port, status: "online")
            card.generationTPS = tps
            return card
        }
        func machine(_ name: String, _ cards: [StatusReport.Server]) -> StatusReport {
            var report = StatusReport(host: name, time: now)
            report.servers = cards
            return report
        }
        let here = machine("Forge", [card("llama.cpp", "Qwen", port: 8080, tps: 48), card("LM Studio", "Phi", port: 1234),
                                     card("oMLX", "small", port: 8010, tps: 20), card("oMLX", "large", port: 8010),
                                     card("vLLM", "Gemma", port: 8000, tps: 140)])
        var campus = CampusState(at: now)
        campus.plots = [Facility.plot(here, id: "here", remote: false, now: now)]
        campus.facilities = Facility.facilities(here, machineID: "here", now: now)
        for (id, name) in [("studio.local", "Studio"), ("rack.local", "Rack"), ("spark.local", "Spark")] {
            let there = machine(name, [card("Kapitsa", "DeepSeek", port: 8000, tps: 39.5), card("llama.cpp", "Coder", port: 8080)])
            campus.plots.append(Facility.plot(there, id: id, remote: true, now: now))
            campus.facilities += Facility.facilities(there, machineID: id, now: now)
        }
        let mine = campus.facilities(on: "here").map(\.id)
        equal(mine.count, 5, "five buildings on this machine")
        let (qwen, phi, small, large, gemma) = (mine[0], mine[1], mine[2], mine[3], mine[4])
        let group = campus.facilities(on: "here")[2].group
        expect(!group.isEmpty && campus.facilities(on: "here")[3].group == group, "oMLX's two models share a server")

        // MARK: Nothing arranged.
        var layout = RoomLayout()
        expect(layout.isEmpty, "a new layout arranges nothing")
        equal(layout.arranged(campus), campus, "and leaves the campus as the monitor lists it")

        // MARK: Buildings trade places.
        expect(layout.move(gemma, onto: qwen, in: campus), "a building can be dropped on another of its machine")
        expect(!layout.isEmpty, "which is an arrangement")
        var arranged = layout.arranged(campus)
        equal(arranged.facilities(on: "here").map(\.id), [gemma, phi, small, large, qwen], "the two trade places")
        equal(arranged.plots, campus.plots, "the machines stay where they were")
        equal(arranged.facilities(on: "studio.local"), campus.facilities(on: "studio.local"), "and so do another machine's buildings")
        equal(Set(arranged.facilities.map(\.id)), Set(campus.facilities.map(\.id)), "nothing is lost or made up")
        equal(arranged.facilities.map(\.machineID), campus.facilities.map(\.machineID), "each machine keeps its places in the list")

        // A server with several models moves whole, and they stay side by side.
        expect(layout.move(small, onto: gemma, in: campus), "a model of a shared server can be dropped on another building")
        arranged = layout.arranged(campus)
        equal(arranged.facilities(on: "here").map(\.id), [small, large, phi, gemma, qwen], "the server moves with both its models")
        expect(layout.move(phi, onto: large, in: campus), "a building can be dropped on a model of a shared server")
        equal(layout.arranged(campus).facilities(on: "here").map(\.id), [phi, small, large, gemma, qwen], "and trades places with the whole server")
        // Two models of one server trade places with each other only.
        expect(layout.move(large, onto: small, in: campus), "two models of one server trade places")
        equal(layout.arranged(campus).facilities(on: "here").map(\.id), [phi, large, small, gemma, qwen], "and nothing else moves")

        // What can't trade places.
        let before = layout
        expect(!layout.move(qwen, onto: qwen, in: campus), "a building isn't dropped on itself")
        expect(!layout.move(qwen, onto: campus.facilities(on: "studio.local")[0].id, in: campus), "a building stays on its own machine")
        expect(!layout.move(qwen, onto: "studio.local", in: campus), "a building isn't dropped on a machine")
        expect(!layout.move("nothing", onto: qwen, in: campus), "something that isn't there doesn't move")
        expect(!layout.move("here", onto: "studio.local", in: campus), "this machine stays in front")
        expect(!layout.move("studio.local", onto: "here", in: campus), "and no machine takes its place")
        equal(layout, before, "a refused move changes nothing")

        // MARK: Connected machines trade places.
        expect(layout.move("spark.local", onto: "studio.local", in: campus), "a connected machine can be dropped on another")
        arranged = layout.arranged(campus)
        equal(arranged.plots.map(\.id), ["here", "spark.local", "rack.local", "studio.local"], "the two trade places")
        equal(arranged.facilities(on: "here").map(\.id), [phi, large, small, gemma, qwen], "the buildings keep their arrangement")
        expect(layout.move("rack.local", onto: "spark.local", in: campus), "and again")
        equal(layout.arranged(campus).plots.map(\.id), ["here", "rack.local", "spark.local", "studio.local"], "from where they stand now")

        // MARK: What comes later, and what goes.
        var grown = campus
        let more = machine("Forge", here.servers + [card("Ollama", "Llama", port: 11434), card("oMLX", "tiny", port: 8010)])
        grown.facilities = Facility.facilities(more, machineID: "here", now: now) + campus.facilities.filter { $0.machineID != "here" }
        let late = grown.facilities(on: "here").map(\.id).filter { !mine.contains($0) }
        equal(late.count, 2, "two buildings went up later")
        let tiny = grown.facilities(on: "here").first { $0.group == group && !mine.contains($0.id) }?.id ?? ""
        let ollama = late.first { $0 != tiny } ?? ""
        equal(layout.arranged(grown).facilities(on: "here").map(\.id), [phi, large, small, tiny, gemma, qwen, ollama],
              "a new model stands with its server, a new server after the rest")
        var fewer = campus
        fewer.facilities.removeAll { $0.id == gemma }
        fewer.plots.removeAll { $0.id == "spark.local" }
        arranged = layout.arranged(fewer)
        equal(arranged.facilities(on: "here").map(\.id), [phi, large, small, qwen], "a building that has gone leaves its place")
        equal(arranged.plots.map(\.id), ["here", "rack.local", "studio.local"], "and so does a machine")
        equal(layout.arranged(campus).facilities(on: "here").map(\.id), [phi, large, small, gemma, qwen], "and has it back when it returns")

        // MARK: Kept, and the campus that comes of it.
        let kept = try? JSONDecoder().decode(RoomLayout.self, from: JSONEncoder().encode(layout))
        equal(kept, layout, "an arrangement survives being saved")
        let scene = CampusScene.of(layout.arranged(campus)), plain = CampusScene.of(campus)
        equal(scene.plots.map(\.id), ["here", "rack.local", "spark.local", "studio.local"], "the campus hands the plots out in that order")
        equal(scene.buildings.filter { $0.plot == "here" }.map(\.id), [phi, large, small, gemma, qwen], "and stands the buildings in theirs")
        equal(scene.plots[0].label, "left", "this machine is still the one in front")
        equal(scene.buildings.count, plain.buildings.count, "with every building")
        equal(scene.plots.first { $0.id == "here" }?.pads.count, 1, "oMLX's models still share a pad")
        equal(scene.links.count, plain.links.count, "and the machines are linked as before")
        expect(!scene.guide.route.isEmpty, "Gizmo still has a round to make")
        equal(CampusScene.of(RoomLayout().arranged(campus)), plain, "with nothing arranged the campus is the one it was")

        // MARK: The names after a swap.
        // A machine that stopped answering has a long line under its name. Moved behind this machine, with a
        // hot machine beside it, its name stays on the stage and clear of every label.
        var crowded = campus
        crowded.plots.removeAll { $0.id == "spark.local" }
        crowded.facilities.removeAll { $0.machineID == "spark.local" }
        for index in crowded.plots.indices where crowded.plots[index].id == "rack.local" {
            crowded.plots[index].online = false
            crowded.plots[index].lastSeen = now.addingTimeInterval(-7_200)
        }
        for index in crowded.plots.indices where crowded.plots[index].id == "studio.local" { crowded.plots[index].throttling = true }
        var swapped = RoomLayout()
        expect(swapped.move("rack.local", onto: "studio.local", in: crowded), "the quiet machine moves behind this one")
        for (state, what) in [(crowded, "as listed"), (swapped.arranged(crowded), "after the swap")] {
            let scene = CampusScene.of(state)
            let width = 860.0
            let view = CampusProjection(scene: scene, width: width, height: CampusProjection.height(scene: scene, width: width))
            var painter = CampusPainter(scene: scene, view: view, clock: 2)
            let inks = painter.paint()
            // In two layers it is the same campus: what moves, then the names and labels over it, which don't.
            var moving = CampusPainter(scene: scene, view: view, clock: 2), still = CampusPainter(scene: scene, view: view, clock: 0)
            let below = moving.paint(.scene), above = still.paint(.writing)
            expect(!below.isEmpty && !above.isEmpty, "\(what): both layers have something to draw")
            expect(below + above == inks, "\(what): the two layers, one over the other, are every stroke of the campus in order")
            var plates: [(x0: Double, y0: Double, x1: Double, y1: Double)] = []
            for ink in inks {
                if case .pill(let left, let y, let title, let line, _, let below) = ink {
                    let top = below ? y : y - CampusPainter.plateHeight
                    let plate = (left, top, left + CampusPainter.plateWidth(title, line), top + CampusPainter.plateHeight)
                    expect(!plates.contains { plate.0 < $0.x1 && plate.2 > $0.x0 && plate.1 < $0.y1 && plate.3 > $0.y0 },
                           "\(title)'s label is clear of the others, \(what)")
                    plates.append(plate)
                } else if case .chip(let at, let words) = ink {
                    let half = (Double(words.count) * 6.2 + 30) / 2
                    expect(!plates.contains { at.x - half < $0.x1 && at.x + half > $0.x0 && at.y - 22 < $0.y1 && at.y > $0.y0 },
                           "a machine's chip stands clear of the labels, \(what)")
                    plates.append((at.x - half, at.y - 22, at.x + half, at.y))
                }
            }
            let names = Set(scene.plots.map(\.title))
            var seen = 0
            for (index, ink) in inks.enumerated() {
                guard case .text(let at, let words, _, _, _, let align) = ink, names.contains(words) else { continue }
                seen += 1
                // The lines under the name follow it.
                var lines = [(at: at, words: words, wide: Double(words.count) * 9.6)]
                for later in inks[(index + 1)...] {
                    guard case .text(let under, let more, let size, _, _, _) = later, size == 11.5 else { break }
                    lines.append((under, more, Double(more.count) * 5.6))
                }
                expect(lines.count >= 2, "\(words) has a line under it, \(what)")
                for line in lines {
                    let x0 = align == "right" ? line.at.x - line.wide : line.at.x
                    expect(x0 >= 0 && x0 + line.wide <= width, "\(line.words) stays on the stage, \(what)")
                    guard scene.plots.first(where: { $0.title == words })?.label != "left" else { continue }
                    expect(!plates.contains { x0 < $0.x1 && x0 + line.wide > $0.x0 && line.at.y - 11 < $0.y1 && line.at.y + 3 > $0.y0 },
                           "\(line.words) is clear of the labels, \(what)")
                }
            }
            equal(seen, scene.plots.count, "every machine has its name, \(what)")
        }
    }
}
