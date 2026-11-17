import Foundation

/// The Monitor's GPU Load chart: a line for every machine, this one first, and the lines switched off kept.
extension Tests {
    static func gpuLoad() {
        let now = Date()
        var here = MachineHistory()
        here.recent = [MachineSample(time: now.addingTimeInterval(-4), gpu: 40, memory: 55),
                       MachineSample(time: now.addingTimeInterval(-2), gpu: nil, memory: 56),
                       MachineSample(time: now, gpu: 130, memory: .nan)]
        here.minutes = [MachineSample(time: now.addingTimeInterval(-7200), gpu: 10, memory: 50),
                        MachineSample(time: now.addingTimeInterval(-600), gpu: 20, memory: 51)]
        var studio = MachineHistory()
        studio.recent = [MachineSample(time: now.addingTimeInterval(-3), gpu: 75)]
        let machines = [GPULoad.Machine(address: "studio.local", name: "studio", online: true, history: studio),
                        GPULoad.Machine(address: "10.0.0.9:7733", name: "tower", online: false, history: nil),
                        GPULoad.Machine(address: "10.0.0.8", name: "rig", online: true, history: MachineHistory())]

        let lines = GPULoad.lines(span: "minutes", hereName: "tower", here: here, machines: machines)
        equal(lines.map(\.id), ["here", "studio.local", "10.0.0.9:7733", "10.0.0.8", GPULoad.memoryID], "this machine, the others in order, then memory")
        equal(lines.map(\.name), ["tower (this computer)", "studio", "tower (10.0.0.9:7733)", "rig", "Memory"], "two machines with one name are told apart")
        equal(lines[0].points.map(\.v), [40, 100], "samples without a GPU reading are skipped, and a share stays at most 100")
        equal(lines[1].points.map(\.v), [75], "another machine's GPU")
        expect(!lines[2].online && lines[2].points.isEmpty, "a machine not answering, with no charts yet, has an empty line")
        expect(lines[3].points.isEmpty, "a machine without a GPU reading has an empty line")
        equal(lines[4].points.map(\.v), [55, 56], "this machine's memory, without a reading that isn't a number")
        expect(lines[4].memory && lines[0].local && !lines[1].local, "kinds")

        let hour = GPULoad.lines(span: "hour", hereName: "tower", here: here, machines: [])
        equal(hour[0].points.map(\.v), [20], "the hour keeps the last hour's minutes")
        equal(GPULoad.lines(span: "day", hereName: "tower", here: here, machines: [])[0].points.map(\.v), [10, 20], "the day keeps both")

        var saved = ""
        saved = GPULoad.setting("studio.local", shown: false, in: saved)
        saved = GPULoad.setting(GPULoad.memoryID, shown: false, in: saved)
        saved = GPULoad.setting("studio.local", shown: false, in: saved)
        equal(GPULoad.hidden(saved), ["studio.local", GPULoad.memoryID], "lines switched off are kept once each")
        saved = GPULoad.setting("studio.local", shown: true, in: saved)
        equal(GPULoad.hidden(saved), [GPULoad.memoryID], "a line switched back on is dropped")
        equal(GPULoad.hidden("\n\nhere\n"), ["here"], "blank lines are ignored")
    }
}
