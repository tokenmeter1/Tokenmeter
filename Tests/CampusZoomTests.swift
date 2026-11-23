import Foundation

/// U7: the Machine Room at the default window size. Labels step aside for each other and for what stands over
/// the stage, and the campus can be zoomed into and moved about.
extension Tests {
    static func campusZoom() {
        // MARK: The zoom's arithmetic.
        // The stage at the default window size with the legend folded away.
        let width = 641.0, height = 495.0
        var zoom = CampusZoom()
        expect(zoom.fitted, "a new zoom shows the whole campus")
        equal(zoom.clamped(width: width, height: height), zoom, "and needs no clamping")
        equal(CampusZoom(scale: 1, x: 40, y: -30).clamped(width: width, height: height), CampusZoom(),
              "the whole campus can't be moved about")
        equal(CampusZoom(scale: 9).clamped(width: width, height: height).scale, CampusZoom.most, "no closer than the most")
        equal(CampusZoom(scale: 0.3).clamped(width: width, height: height).scale, 1, "and no further out than the whole campus")
        zoom = zoom.zoomed(by: 2, width: width, height: height)
        equal(zoom, CampusZoom(scale: 2, x: 0, y: 0), "the + button zooms about the middle")
        let far = zoom.panned(5000, -5000, width: width, height: height)
        equal(far.x, width / 2, "at twice the size the campus moves at most half the stage to the right")
        equal(far.y, -height / 2, "and half of it up")
        equal(zoom.words, "200%", "the control says how far it is zoomed")

        // What is under the pointer stays under it.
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
        // The campus of the review's screenshot: two machines with seven models between them, one not answering.
        let here = machine("Forge", [card("llama.cpp", "Qwen3-Coder-30B", port: 8080, tps: 48),
                                     card("llama.cpp", "Coder", port: 8081), card("vLLM", "Gemma-3-12B", port: 8000, tps: 143),
                                     card("LM Studio", "Phi-4-mini", port: 1234)])
        let there = machine("Studio", [card("Kapitsa", "DeepSeek-R2-70B", port: 8000, tps: 40),
                                       card("oMLX", "Qwen3.8-Flash-Next", port: 8010), card("oMLX", "bge-m3-mlx-8bit", port: 8010)])
        var campus = CampusState(at: now)
        campus.plots = [Facility.plot(here, id: "here", remote: false, now: now),
                        Facility.plot(there, id: "studio.local", remote: true, now: now)]
        campus.facilities = Facility.facilities(here, machineID: "here", now: now)
            + Facility.facilities(there, machineID: "studio.local", now: now)
        campus.plots[1].throttling = true
        let scene = CampusScene.of(campus)
        let fitted = CampusProjection(scene: scene, width: width, height: height)
        let spot = (x: 260.0, y: 150.0)
        let tile = (x: ((spot.x - fitted.originX) / fitted.tile + 2 * (spot.y - fitted.originY) / fitted.tile) / 2,
                    y: (2 * (spot.y - fitted.originY) / fitted.tile - (spot.x - fitted.originX) / fitted.tile) / 2)
        let closer = CampusZoom().zoomed(by: 1.6, around: spot, width: width, height: height)
        let after = fitted.zoomed(closer).point(tile.x, tile.y)
        expect(abs(after.x - spot.x) < 0.01 && abs(after.y - spot.y) < 0.01,
               "zooming about the pointer keeps what is under it under it")
        equal(fitted.zoomed(closer).tile, fitted.tile * 1.6, "and everything is drawn larger")
        equal(fitted.zoomed(CampusZoom()), fitted, "the whole campus is the fitted view itself")

        // MARK: Labels at the default window size.
        // Gizmo's bubble and the zoom buttons stand over the stage; every label stays on the stage, off them and
        // off each other, also while zoomed in (where a building out of view has no label).
        let clear: [(x0: Double, y0: Double, x1: Double, y1: Double)] = [(14, 12, 314, 80), (width - 196, height - 42, width - 6, height - 6)]
        for (look, what) in [(CampusZoom(), "the whole campus"), (CampusZoom(scale: 2), "twice as close"),
                             (CampusZoom(scale: 2).panned(200, 100, width: width, height: height), "twice as close, moved")] {
            var painter = CampusPainter(scene: scene, view: fitted.zoomed(look), clock: 0)
            painter.clear = clear
            var plates: [(x0: Double, y0: Double, x1: Double, y1: Double)] = []
            for ink in painter.paint(.writing) {
                guard case .pill(let left, let y, let title, let line, _, let below) = ink else { continue }
                let top = below ? y : y - CampusPainter.plateHeight
                let plate = (x0: left, y0: top, x1: left + CampusPainter.plateWidth(title, line), y1: top + CampusPainter.plateHeight)
                expect(plate.x0 >= 0 && plate.x1 <= width && plate.y0 >= 0 && plate.y1 <= height,
                       "\(title)'s label is on the stage, \(what)")
                expect(!plates.contains { plate.x0 < $0.x1 && plate.x1 > $0.x0 && plate.y0 < $0.y1 && plate.y1 > $0.y0 },
                       "\(title)'s label is clear of the others, \(what)")
                expect(!clear.contains { plate.x0 < $0.x1 && plate.x1 > $0.x0 && plate.y0 < $0.y1 && plate.y1 > $0.y0 },
                       "\(title)'s label is clear of Gizmo's bubble and the zoom buttons, \(what)")
                plates.append(plate)
            }
            if look.fitted { equal(plates.count, scene.buildings.count, "every building has its label, \(what)") }
            else { expect(plates.count < scene.buildings.count && !plates.isEmpty, "only the buildings in view have labels, \(what)") }
        }
    }
}
