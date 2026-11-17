import Foundation

/// One line of the Monitor's GPU Load chart: a machine's GPU load, or this machine's memory in use.
struct GPULoadLine: Codable, Equatable, Identifiable {
    /// A moment, in Unix seconds, and a share from 0 to 100.
    struct Point: Codable, Equatable {
        let t: Double
        let v: Double
    }
    /// "here" for this machine's GPU, `GPULoad.memoryID` for its memory, else the address the machine was
    /// added by under Other Machines. The chart remembers the lines switched off by it.
    let id: String
    /// The machine's name ("Memory" for the memory line).
    let name: String
    /// Whether this is the memory line rather than a machine's GPU.
    let memory: Bool
    let local: Bool
    let online: Bool
    let points: [Point]
}

/// The Monitor's GPU Load chart: one GPU line for every machine, this one first, then each machine added under
/// Other Machines, and this machine's memory in use. Each line can be switched off in the legend; the lines
/// switched off are kept (`hiddenKey`), so a machine added later shows until it is switched off too. Every
/// line comes from the machines' charts (`MachineHistory`), the figures the Servers pages draw.
enum GPULoad {
    /// The lines switched off, one id per line of text.
    static let hiddenKey = "gpuChartHidden"
    static let memoryID = "memory"

    /// Another machine as the chart needs it.
    struct Machine {
        let address: String
        let name: String
        let online: Bool
        let history: MachineHistory?
    }

    /// The lines for a span ("minutes", "hour" or "day"): this machine's GPU, every other machine's GPU in the
    /// order they were added, then this machine's memory. A machine with no GPU reading has a line with no points.
    static func lines(span: String, hereName: String, here: MachineHistory, machines: [Machine]) -> [GPULoadLine] {
        func gpu(_ history: MachineHistory?) -> [GPULoadLine.Point] {
            (history?.samples(span) ?? []).compactMap { sample in
                sample.gpu.flatMap { $0.isFinite ? GPULoadLine.Point(t: sample.time.timeIntervalSince1970, v: min(100, max(0, $0))) : nil }
            }
        }
        // Two machines with one name are told apart by address.
        let names = [hereName] + machines.map(\.name)
        func label(_ name: String, address: String) -> String {
            names.filter { $0 == name }.count > 1 ? "\(name) (\(address))" : name
        }
        var lines = [GPULoadLine(id: "here", name: label(hereName, address: "this computer"), memory: false, local: true, online: true,
                                 points: gpu(here))]
        lines += machines.map {
            GPULoadLine(id: $0.address, name: label($0.name, address: $0.address), memory: false, local: false, online: $0.online,
                        points: gpu($0.history))
        }
        let memory = here.samples(span).compactMap { sample in
            sample.memory.flatMap { $0.isFinite ? GPULoadLine.Point(t: sample.time.timeIntervalSince1970, v: min(100, max(0, $0))) : nil }
        }
        lines.append(GPULoadLine(id: memoryID, name: "Memory", memory: true, local: true, online: true, points: memory))
        return lines
    }

    /// This machine and every machine added under Other Machines, as they stand now.
    @MainActor static func lines(span: String) -> [GPULoadLine] {
        let fleet = FleetStore.shared
        let machines = fleet.peers.map {
            Machine(address: $0.address, name: $0.report?.host ?? $0.address, online: $0.isOnline, history: fleet.machineHistories[$0.address])
        }
        return lines(span: span, hereName: StatusReport.machineName, here: MachineMonitor.shared.history, machines: machines)
    }

    /// The ids of the lines switched off, from what `hiddenKey` holds.
    static func hidden(_ saved: String) -> Set<String> {
        Set(saved.split(separator: "\n").map(String.init).filter { !$0.isEmpty })
    }

    /// What `hiddenKey` holds once the line `id` is switched on (`shown`) or off.
    static func setting(_ id: String, shown: Bool, in saved: String) -> String {
        var ids = saved.split(separator: "\n").map(String.init).filter { !$0.isEmpty && $0 != id }
        if !shown { ids.append(id) }
        return ids.joined(separator: "\n")
    }
}
