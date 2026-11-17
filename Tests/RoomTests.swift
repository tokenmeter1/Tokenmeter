import Foundation

/// The machine room: rooms show what a server reports and nothing it doesn't.
extension Tests {
    static func machineRoom() {
        func server(_ id: String, status: String = "online", model: String = "qwen3", tps: Double? = nil, active: Int? = nil,
                    deferred: Int? = nil, slots: Int? = nil) -> StatusReport.Server {
            var server = StatusReport.Server(id: id, engine: "llama.cpp", model: model, host: "127.0.0.1", port: 8080, status: status)
            server.generationTPS = tps; server.activeRequests = active; server.deferredRequests = deferred; server.slots = slots
            return server
        }
        let queue = DoctorFinding(id: "queue:a", kind: "queue", severity: 2, title: "Requests are waiting in line", evidence: "3 waiting.",
                                  advice: "Give the server more slots. The model isn't slow.", subject: "qwen3")
        let heat = DoctorFinding(id: "thermal", kind: "thermal", severity: 3, title: "Slowing down to cool off", evidence: "Hot.",
                                 advice: "Let it cool. Then try again.", subject: nil)

        let busy = MachineRoom.room(server("a", tps: 48, active: 2, deferred: 3, slots: 4), findings: [queue])
        equal(busy.state, "working", "a server answering is working")
        equal(busy.desks, 4, "desks are the slots")
        equal(busy.busy, 2, "busy desks")
        equal(busy.waiting, 3, "waiting at the door")
        expect(busy.counted, "the server counts its requests")
        equal(busy.caption, "2 of 4 desks busy · 3 waiting · 48.0 tok/s", "caption")
        equal(busy.trouble, "Requests are waiting in line", "the finding about this model stands in its room")

        let idle = MachineRoom.room(server("b", active: 0, slots: 1), findings: [queue].filter { _ in false })
        equal(idle.state, "idle", "nothing asked is idle")
        equal(idle.caption, "0 of 1 desk busy", "idle caption")
        equal(idle.trouble, "", "no finding, no trouble")

        // An engine that reports totals only: tokens flowing means one request, and no queue is claimed.
        let totals = MachineRoom.room(server("c", tps: 20), findings: [])
        expect(!totals.counted, "no request counts")
        equal(totals.busy, 1, "tokens flowing fill one desk")
        equal(totals.waiting, 0, "no queue is made up")
        equal(totals.caption, "Answering · 20.0 tok/s", "totals-only caption")
        equal(MachineRoom.room(server("c"), findings: []).caption, "Idle", "totals-only idle")

        let loading = MachineRoom.room(server("d", status: "loading", tps: 5, active: 1), findings: [])
        equal(loading.state, "loading", "loading")
        equal(loading.busy, 0, "a loading room has nobody at the desks")
        equal(MachineRoom.room(server("e", status: "failed"), findings: []).caption, "Failed", "a failed server is dark")
        equal(MachineRoom.room(server("f", active: 20, slots: 32), findings: []).desks, RoomScene.mostDesks, "desks drawn are capped")
        equal(MachineRoom.room(server("f", active: 20, slots: 32), findings: []).caption, "20 of 32 desks busy", "the caption keeps the real count")

        var here = StatusReport(host: "forge", time: Date())
        here.servers = [server("a", tps: 48, active: 2, deferred: 3, slots: 4)]
        here.doctor = [heat, queue]
        var other = StatusReport(host: "studio", time: Date())
        other.servers = [server("s", model: "gemma")]
        let empty = StatusReport(host: "attic", time: Date())
        let scene = MachineRoom.scene(here: here, others: [("studio.local", other), ("attic.local", empty)],
                                      mechanic: PlacedFinding(finding: heat, machine: nil))
        equal(scene.floors.map(\.name), ["forge", "studio"], "a connected machine without servers has no floor")
        equal(scene.floors[0].trouble, "Slowing down to cool off", "trouble with the whole machine is the floor's")
        expect(scene.floors[1].remote && !scene.floors[0].remote, "other machines are marked")
        equal(scene.mechanic, "Slowing down to cool off. Let it cool.", "the mechanic names the finding and the fix")

        here.doctor = nil
        equal(MachineRoom.scene(here: here, others: [], mechanic: nil).mechanic, "Everything's running smoothly. I'm just here with my wrench.", "nothing to fix while working")
        equal(MachineRoom.scene(here: empty, others: [], mechanic: nil).mechanic, "Nobody's home. Start a server and I'll open a room for it.", "no servers")
        equal(MachineRoom.scene(here: empty, others: [], mechanic: nil).floors.count, 1, "this machine always has a floor")
    }
}
