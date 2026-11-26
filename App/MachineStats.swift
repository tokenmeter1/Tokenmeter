#if canImport(Combine)
import Combine
#endif
import Foundation

/// One machine's own figures for the Servers page: what it is, and what its processor, graphics, memory, disks,
/// network and power are doing now. The Mac reads them from Mach, IOKit and sysctl, Linux from /proc and /sys
/// (`MachineReader`). Sent in the status report (`StatusReport.machine`), so a machine watched from another one
/// shows the same page there. A figure the machine can't read is left out rather than sent as zero.
struct MachineStats: Codable, Equatable {
    struct Info: Codable, Equatable {
        /// "Mac15,9", or the board's product name on a PC.
        var model: String?
        /// "Apple M3 Max", "AMD Ryzen 9 7950X 16-Core Processor".
        var chip: String?
        /// "macOS 26.1", "Fedora Linux 43 (KDE Plasma Desktop Edition)".
        var os: String?
        /// Logical cores, and on Apple silicon how many are performance and efficiency cores.
        var cores = 0
        var performanceCores: Int?
        var efficiencyCores: Int?
        var memoryTotalGB = 0.0
        var gpuName: String?
        /// The graphics card's own memory; left out where the GPU shares the system's (Apple silicon).
        var gpuMemoryTotalGB: Double?
        /// How many cores the GPU has (`GPUStats.Reading.cores`), and "SM" or "CU" where they are NVIDIA's streaming
        /// multiprocessors or AMD's compute units. Left out where the machine doesn't say.
        var gpuCores: Int?
        var gpuCoreKind: String?
        /// How the processor's physical cores are grouped, where the system says (Linux): by socket, by chiplet
        /// (AMD's CCDs, one of them on 3D V-Cache on an X3D chip) or by kind (Intel's P and E cores). Left out
        /// where the system doesn't say; `MachineStats.coreGroups` then works them out from `CPU.kinds`.
        var coreGroups: [CoreGroup]?
        var bootedAt: Date?
        var battery: Battery?
    }

    /// Physical cores that belong together: one socket, one chiplet, or one kind of core.
    struct CoreGroup: Codable, Equatable, Sendable {
        /// "CCD 0", "Socket 2", "P cores", "E cores", or empty for a processor that is all one group.
        var name: String
        /// "P" (performance), "E" (efficiency), "V" (on AMD's 3D V-Cache), or empty for an ordinary core.
        var kind: String
        /// The group's last-level cache, in MB, where the system says.
        var cacheMB: Double?
        /// Each physical core, as the places in `CPU.cores` of its threads.
        var cores: [[Int]]
    }

    struct Battery: Codable, Equatable {
        /// 0 to 100.
        var percent: Double
        var charging: Bool
        /// Plugged in, charging or not.
        var pluggedIn: Bool
    }

    struct CPU: Codable, Equatable {
        /// The whole processor, 0 to 100.
        var percent = 0.0
        /// Each core, 0 to 100, in the system's order.
        var cores: [Double] = []
        /// "P" or "E" for each core where the chip has both kinds (Apple silicon lists its efficiency cores first).
        var kinds: [String]?
        /// Load average over 1, 5 and 15 minutes.
        var load: [Double]?
        /// The cores' average clock now, in MHz; left out where the system doesn't say (the Mac).
        var mhz: Double?
        /// Each core's clock now, in MHz, and the fastest any core may run. On Linux in the order of `cores`; on a
        /// Mac efficiency cores first, averaged over the time since the last reading.
        var coreMHz: [Double]? = nil
        var maxMHz: Double? = nil
        /// How the system picks the clock (Linux): the frequency driver ("amd-pstate-epp", "intel_pstate",
        /// "acpi-cpufreq"), its governor ("performance", "powersave", "schedutil") and, where the processor
        /// takes a hint, the preference given to it ("performance", "balance_performance", "power").
        var driver: String? = nil
        var governor: String? = nil
        var preference: String? = nil

        /// Whether the clock is being held down to save power: a governor that pins the lowest clock, or a
        /// power-saving hint to a processor that picks its own.
        var savesPower: Bool {
            guard let governor else { return false }
            if preference == "power" { return true }
            // With intel_pstate and amd-pstate in their own modes "powersave" still scales with the load.
            let selfRun = driver.map { $0 == "intel_pstate" || $0.hasPrefix("amd-pstate") || $0 == "intel_cpufreq" } ?? false
            return governor == "powersave" && !selfRun
        }
    }

    struct GPU: Codable, Equatable {
        var percent: Double?
        var memoryUsedGB: Double?
        var memoryTotalGB: Double?
        /// Degrees Celsius.
        var temperature: Double?
        var mhz: Double?
        /// The fan's speed, 0 to 100.
        var fanPercent: Double?
    }

    /// One graphics card's own figures.
    struct GPUCard: Codable, Equatable, Sendable {
        var name: String?
        /// "NVIDIA", "AMD", "Intel", or nil where the driver doesn't say.
        var vendor: String?
        var percent: Double?
        var memoryUsedGB: Double?
        var memoryTotalGB: Double?
        var temperature: Double?
        var fanPercent: Double?
        /// Its cores: NVIDIA's streaming multiprocessors ("SM"), AMD's compute units ("CU"), where it says.
        var cores: Int? = nil
        var coreKind: String? = nil
        /// Watts it draws now, and the most it is allowed to draw (its power limit) with what that limit is when
        /// nobody lowered it.
        var watts: Double? = nil
        var powerLimitWatts: Double? = nil
        var powerDefaultWatts: Double? = nil
        /// Its clock now, in MHz.
        var mhz: Double? = nil
        /// How busy its memory is being read and written, 0 to 100 (NVIDIA's memory controller, AMD's the same).
        var memoryBusyPercent: Double? = nil
        /// The temperature at which the card slows itself down, in °C.
        var slowdownTemperature: Double? = nil
        /// Why the card runs under its full clock right now, where the driver says: "heat", "power" (at its power
        /// limit), "brake" (the power supply asked it to back off), "hardware" (the card's own protection),
        /// "setting" (a clock someone set) or "limits" (the driver says it is held, not why). Empty when it says
        /// nothing holds it; left out where the driver doesn't say at all.
        var held: [String]? = nil
        /// The slot it sits in: the PCIe generation and lanes in use, and the most the card and the slot could do.
        var link: Link? = nil
        /// Megabytes a second crossing the slot now: what the card receives (as when a model loads) and sends.
        var busReceivedMBs: Double? = nil
        var busSentMBs: Double? = nil
        /// Memory errors counted since the driver loaded: put right on the fly, and not. Cards with ECC only.
        var memoryErrorsCorrected: Int? = nil
        var memoryErrorsUncorrected: Int? = nil
        /// The fan's turns a minute.
        var fanRPM: Double? = nil

        struct Link: Codable, Equatable, Sendable {
            var generation: Int
            var width: Int
            var maxGeneration: Int? = nil
            var maxWidth: Int? = nil

            /// "PCIe 4.0 x16".
            var words: String { "PCIe \(generation).0 x\(width)" }
            /// "PCIe 5.0 x16" for what the card and the slot could do; nil where that isn't known.
            var maxWords: String? {
                guard maxGeneration != nil || maxWidth != nil else { return nil }
                return "PCIe \(maxGeneration ?? generation).0 x\(maxWidth ?? width)"
            }
            /// Whether the card runs on fewer lanes or an older generation than it and the slot could.
            var isReduced: Bool {
                (maxWidth.map { width < $0 } ?? false) || (maxGeneration.map { generation < $0 } ?? false)
            }
            /// What the slot carries against what it could: 0.25 for x4 where x16 fits. Each generation doubles
            /// the one before.
            var share: Double {
                func rate(_ generation: Int, _ width: Int) -> Double { pow(2, Double(generation - 1)) * Double(width) }
                let most = rate(maxGeneration ?? generation, maxWidth ?? width)
                return most > 0 ? min(1, rate(generation, width) / most) : 1
            }
        }

        /// What `held` says in words: "heat", "its power limit".
        static func heldWords(_ reason: String) -> String {
            switch reason {
            case "heat": return "heat"
            case "power": return "its power limit"
            case "brake": return "the power supply"
            case "hardware": return "its own protection"
            case "setting": return "a clock setting"
            default: return "its limits"
            }
        }
    }

    struct Memory: Codable, Equatable {
        var totalGB = 0.0
        /// In use: everything but what the system can hand out without swapping.
        var usedGB = 0.0
        /// Programs' own memory, memory the system keeps in place (wired), squeezed (compressed), and files kept
        /// in memory that can be dropped (cached); each left out where the system doesn't say.
        var appGB: Double?
        var wiredGB: Double?
        var compressedGB: Double?
        var cachedGB: Double?
        var swapUsedGB = 0.0
        var swapTotalGB: Double?
        /// 1 normal, 2 elevated, 4 critical; 0 when unknown.
        var pressure = 0
        /// Megabytes a second being read back from swap and written out to it now.
        var swapInMBs: Double? = nil
        var swapOutMBs: Double? = nil
        /// Times a second a program had to wait for the disk to get a piece of its memory back (a model whose
        /// file is no longer in memory, or was swapped out).
        var majorFaults: Double? = nil
        /// Share of the last ten seconds in which some program stood still waiting for memory, for a free
        /// processor, and for the disk, 0 to 100 (Linux's pressure stall information).
        var stallMemory: Double? = nil
        var stallCPU: Double? = nil
        var stallDisk: Double? = nil
    }

    struct Thermals: Codable, Equatable {
        /// The hottest processor and graphics sensors, in degrees Celsius.
        var cpu: Double?
        var gpu: Double?
        /// "nominal", "fair", "serious" or "critical" (macOS's thermal state).
        var state: String?
        /// Whether the processor is being slowed down to cool it.
        var throttling: Bool?
        /// The fans the machine reports, in turns a minute (graphics cards' own fans are with their cards).
        var fans: [Fan]? = nil

        struct Fan: Codable, Equatable {
            var name: String
            var rpm: Double
        }
    }

    struct Power: Codable, Equatable {
        /// Watts now: everything, and each part where the machine says.
        var watts = 0.0
        var cpu: Double?
        var gpu: Double?
        var neuralEngine: Double?
        /// What the whole machine draws, where it has a sensor for that (a Mac's own power controller): the chip,
        /// memory, disks, fans and a built-in screen. `watts` stays the parts that are metered one by one.
        var system: Double? = nil
        /// Watt-hours drawn each day ("yyyy-MM-dd", the machine's time zone), the last 30 days.
        var days: [String: Double] = [:]
    }

    struct Disk: Codable, Equatable {
        /// The volume that holds the home folder, where models are usually kept.
        var path: String
        var freeGB: Double
        var totalGB: Double
        /// Every disk together, in megabytes per second.
        var readMBs: Double?
        var writeMBs: Double?
        /// Each disk on its own.
        var drives: [Drive]? = nil

        struct Drive: Codable, Equatable {
            /// "nvme0n1", and the model it says it is.
            var name: String
            var model: String? = nil
            var sizeGB: Double? = nil
            var readMBs: Double? = nil
            var writeMBs: Double? = nil
            /// Share of the time it was working on a request, 0 to 100.
            var busyPercent: Double? = nil
            /// Its temperature, and the temperature its maker says is too hot, in °C.
            var temperature: Double? = nil
            var hotAt: Double? = nil
            /// Whether it holds the home folder, where models are usually kept.
            var home = false
        }
    }

    struct Network: Codable, Equatable {
        /// Every interface but loopback together, in megabytes per second.
        var receivedMBs: Double
        var sentMBs: Double
    }

    /// How much more could be loaded before the machine has to swap or the GPU runs out of room.
    struct Headroom: Codable, Equatable {
        /// Memory a model could still take: what the system can hand out, less a margin for everything else,
        /// and on a Mac no more than the GPU may wire.
        var memoryGB: Double
        /// What the GPU may use at most on a Mac (its wired-memory limit), in GB.
        var gpuLimitGB: Double?
        /// A graphics card's own memory still free, in GB.
        var gpuFreeGB: Double?
    }

    /// An inference server's process.
    struct Process: Codable, Equatable {
        var pid: Int
        var name: String
        /// The port it answers on, and the id of its server in the status report.
        var port: Int
        var server: String
        /// Share of one core, so a busy process can pass 100.
        var cpu: Double
        /// Its memory: the footprint Activity Monitor shows on a Mac (GPU memory included), resident memory on Linux.
        var memoryGB: Double
        /// Memory of its own that sits in swap, megabytes a second it reads from disk (a model loading), and how
        /// often a second it waits for the disk to get a piece of its memory back.
        var swapGB: Double? = nil
        var readMBs: Double? = nil
        var majorFaults: Double? = nil
        /// Graphics card memory it holds, and the share of the card's time it took lately, 0 to 100, where the
        /// driver tells programs apart (Linux: NVIDIA's tools, and the kernel's own accounting for AMD and Intel).
        var gpuMemoryGB: Double?
        var gpuPercent: Double? = nil
    }

    /// Counts of things going wrong quietly: memory and bus errors the hardware put right or could not, and
    /// network trouble. Each is a total since the machine started unless it says otherwise, and left out where
    /// the machine doesn't count it.
    struct Health: Codable, Equatable {
        /// The computer's memory (with ECC): errors corrected, and not.
        var memoryCorrected: Int? = nil
        var memoryUncorrected: Int? = nil
        /// The graphics cards' PCIe links: errors corrected, and not.
        var busCorrected: Int? = nil
        var busUncorrected: Int? = nil
        /// The network cards: packets that arrived or left damaged, and packets dropped.
        var networkErrors: Int? = nil
        var networkDropped: Int? = nil
        /// Share of what this machine sent over TCP lately that it had to send again, 0 to 100.
        var retransmitPercent: Double? = nil
        /// Fast links (InfiniBand and RoCE cards): symbol errors, receive errors and times the link went down.
        var linkErrors: Int? = nil

        var isEmpty: Bool { self == Health() }
    }

    var time: Date
    var info = Info()
    var cpu = CPU()
    var gpu: GPU?
    /// Each graphics card on its own, where the machine has more than one or says whose it is (Linux): NVIDIA and
    /// AMD cards side by side each answer for themselves. `gpu` stays the cards together.
    var gpus: [GPUCard]?
    var memory = Memory()
    var thermals = Thermals()
    var power: Power?
    var disk: Disk?
    var network: Network?
    var health: Health? = nil
    var headroom: Headroom?
    /// The processes of the inference servers on this machine; left out when none was found.
    var processes: [Process]?
}

extension MachineStats {
    /// The processor's physical cores in their groups: what the system said (`Info.coreGroups`), else the Mac's
    /// performance and efficiency cores from `CPU.kinds`, else every core the system lists as one group.
    var coreGroups: [CoreGroup] {
        let count = cpu.cores.count
        if let groups = info.coreGroups, !groups.isEmpty,
           groups.allSatisfy({ $0.cores.allSatisfy { $0.allSatisfy { $0 >= 0 && $0 < count } } }) {
            return groups
        }
        guard count > 0 else { return [] }
        if let kinds = cpu.kinds, kinds.count == count, Set(kinds).count > 1 {
            // Performance cores first: they are the ones that do the work.
            return ["P", "E"].compactMap { kind in
                let cores = kinds.indices.filter { kinds[$0] == kind }.map { [$0] }
                return cores.isEmpty ? nil : CoreGroup(name: kind == "P" ? "P cores" : "E cores", kind: kind, cores: cores)
            }
        }
        return [CoreGroup(name: "", kind: "", cores: (0..<count).map { [$0] })]
    }

    /// Each group's cores' load, 0 to 100: a physical core is as busy as its threads on average.
    var coreLoads: [(group: CoreGroup, loads: [Double])] {
        coreGroups.map { group in
            (group, group.cores.map { threads in
                let loads = threads.filter { $0 < cpu.cores.count }.map { cpu.cores[$0] }
                return loads.isEmpty ? 0 : loads.reduce(0, +) / Double(loads.count)
            })
        }
    }
}

/// Reads how a Linux machine's processor cores are laid out, from /sys/devices/system/cpu (`root`): each
/// online logical core's socket, core and last-level cache, and Intel's E cores from /sys/devices/cpu_atom.
enum CoreLayout {
    /// `chip` is the processor's name: an AMD X3D chip has its 3D V-Cache on the chiplet with the most cache,
    /// or on every chiplet when they all have the same (a Ryzen 7 9800X3D has one).
    static func read(root: String = "/sys/devices/system/cpu", atoms: String = "/sys/devices/cpu_atom/cpus",
                     chip: String?) -> [MachineStats.CoreGroup]? {
        func text(_ path: String) -> String? { SystemFile.text(path)?.trimmingCharacters(in: .whitespacesAndNewlines) }
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? [])
        let ids = names.compactMap { $0.hasPrefix("cpu") ? Int($0.dropFirst(3)) : nil }.sorted()
        struct Thread { var id: Int; var place: Int; var socket: Int; var core: Int; var cache: String; var cacheMB: Double? }
        var threads: [Thread] = []
        for id in ids {
            let folder = "\(root)/cpu\(id)"
            if text("\(folder)/online") == "0" { continue }
            guard let core = text("\(folder)/topology/core_id").flatMap({ Int($0) }) else { continue }
            let socket = text("\(folder)/topology/physical_package_id").flatMap { Int($0) } ?? 0
            // The last-level cache: index3 where there is one.
            let index = ["index3", "index2"].first { text("\(folder)/cache/\($0)/size") != nil }
            let cache = index.flatMap { text("\(folder)/cache/\($0)/id") ?? text("\(folder)/cache/\($0)/shared_cpu_list") } ?? ""
            let cacheMB = index.flatMap { text("\(folder)/cache/\($0)/size") }.flatMap(megabytes)
            threads.append(Thread(id: id, place: threads.count, socket: socket, core: core, cache: cache, cacheMB: cacheMB))
        }
        guard !threads.isEmpty else { return nil }

        // Threads of one physical core, in the order the system lists them.
        var keys: [String] = []
        var cores: [String: [Thread]] = [:]
        for thread in threads {
            let key = "\(thread.socket)|\(thread.core)"
            if cores[key] == nil { keys.append(key) }
            cores[key, default: []].append(thread)
        }
        let physical = keys.compactMap { cores[$0] }
        func group(_ name: String, _ kind: String, _ members: [[Thread]], cacheMB: Double? = nil) -> MachineStats.CoreGroup {
            MachineStats.CoreGroup(name: name, kind: kind, cacheMB: cacheMB, cores: members.map { $0.map(\.place) })
        }

        let sockets = Array(Set(threads.map(\.socket))).sorted()
        if sockets.count > 1 {
            return sockets.enumerated().map { number, socket in
                group("Socket \(number + 1)", "", physical.filter { $0[0].socket == socket })
            }
        }
        // Intel's E cores, listed by the hybrid driver.
        let small = Set(cpuList(text(atoms) ?? ""))
        if !small.isEmpty {
            let isSmall = { (core: [Thread]) in core.contains { small.contains($0.id) } }
            let p = physical.filter { !isSmall($0) }, e = physical.filter(isSmall)
            if !p.isEmpty, !e.isEmpty { return [group("P cores", "P", p), group("E cores", "E", e)] }
        }
        let x3d = chip?.range(of: "X3D", options: .caseInsensitive) != nil
        var caches: [String] = []
        for core in physical where !caches.contains(core[0].cache) { caches.append(core[0].cache) }
        if caches.count > 1 {
            let sizes = caches.map { cache in threads.first { $0.cache == cache }?.cacheMB }
            let largest = sizes.compactMap { $0 }.max() ?? 0, smallest = sizes.compactMap { $0 }.min() ?? 0
            return caches.enumerated().map { number, cache in
                let size = sizes[number]
                let stacked = x3d && (largest == smallest || (size ?? 0) == largest)
                return group("CCD \(number)", stacked ? "V" : "", physical.filter { $0[0].cache == cache }, cacheMB: size)
            }
        }
        return [group("", x3d ? "V" : "", physical, cacheMB: threads.first?.cacheMB)]
    }

    /// "32768K" or "96M" in MB.
    static func megabytes(_ size: String) -> Double? {
        let trimmed = size.trimmingCharacters(in: .whitespaces)
        guard let unit = trimmed.last, let value = Double(trimmed.dropLast()) else { return Double(trimmed).map { $0 / 1_048_576 } }
        switch unit {
        case "K", "k": return value / 1024
        case "M", "m": return value
        case "G", "g": return value * 1024
        default: return nil
        }
    }

    /// "0-3,8,10-11" as the numbers it lists.
    static func cpuList(_ list: String) -> [Int] {
        list.split(separator: ",").flatMap { part -> [Int] in
            let ends = part.split(separator: "-").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            if ends.count == 2, ends[0] <= ends[1] { return Array(ends[0]...ends[1]) }
            return ends.count == 1 ? [ends[0]] : []
        }
    }
}

/// A point on the Servers page's charts.
struct MachineSample: Codable, Equatable {
    var time: Date
    var cpu: Double?
    var gpu: Double?
    /// Share of memory in use, 0 to 100.
    var memory: Double?
    var watts: Double?
    var cpuWatts: Double?
    var gpuWatts: Double?
    var cpuTemp: Double?
    var gpuTemp: Double?
    /// Megabytes per second.
    var read: Double?
    var write: Double?
    var received: Double?
    var sent: Double?
    /// Tokens written per second by every server on the machine, and requests being answered.
    var tps: Double?
    var requests: Double?
    /// Memory pressure (1 normal, 2 elevated, 4 critical; averaged over a minute) and gigabytes swapped out.
    var pressure: Double?
    var swap: Double?
    /// Share of the time the machine was slowing down to cool off, 0 to 1.
    var throttled: Double?
    /// Processor use (0 to 100) by everything but the inference servers, where their processes are known.
    var otherCPU: Double?
    /// What `watts` covers: "chip" (a Mac's CPU, GPU and Neural Engine), "cpu+gpu" (CPU packages and GPU cards),
    /// "gpu" or "cpu" (only those could be read); nil from a Tokenmeter that didn't say.
    var meter: String? = nil

    init(time: Date, cpu: Double? = nil, gpu: Double? = nil, memory: Double? = nil, watts: Double? = nil, cpuWatts: Double? = nil,
         gpuWatts: Double? = nil, cpuTemp: Double? = nil, gpuTemp: Double? = nil, read: Double? = nil, write: Double? = nil,
         received: Double? = nil, sent: Double? = nil, tps: Double? = nil, requests: Double? = nil, pressure: Double? = nil,
         swap: Double? = nil, throttled: Double? = nil, otherCPU: Double? = nil) {
        self.time = time; self.cpu = cpu; self.gpu = gpu; self.memory = memory; self.watts = watts; self.cpuWatts = cpuWatts
        self.gpuWatts = gpuWatts; self.cpuTemp = cpuTemp; self.gpuTemp = gpuTemp; self.read = read; self.write = write
        self.received = received; self.sent = sent; self.tps = tps; self.requests = requests
        self.pressure = pressure; self.swap = swap; self.throttled = throttled; self.otherCPU = otherCPU
    }

    init(_ stats: MachineStats, tps: Double? = nil, requests: Double? = nil) {
        let memory = stats.memory.totalGB > 0 ? stats.memory.usedGB / stats.memory.totalGB * 100 : nil
        let state = stats.thermals.state
        let throttled: Double? = stats.thermals.throttling.map { $0 ? 1 : 0 }
            ?? state.map { $0 == "serious" || $0 == "critical" ? 1 : 0 }
        var otherCPU: Double?
        if let processes = stats.processes, stats.info.cores > 0 {
            otherCPU = max(0, stats.cpu.percent - processes.map(\.cpu).reduce(0, +) / Double(stats.info.cores))
        }
        self.init(time: stats.time, cpu: stats.cpu.percent, gpu: stats.gpu?.percent, memory: memory, watts: stats.power?.watts,
                  cpuWatts: stats.power?.cpu, gpuWatts: stats.power?.gpu, cpuTemp: stats.thermals.cpu,
                  gpuTemp: stats.thermals.gpu ?? stats.gpu?.temperature, read: stats.disk?.readMBs, write: stats.disk?.writeMBs,
                  received: stats.network?.receivedMBs, sent: stats.network?.sentMBs, tps: tps, requests: requests,
                  pressure: stats.memory.pressure > 0 ? Double(stats.memory.pressure) : nil, swap: stats.memory.swapUsedGB,
                  throttled: throttled, otherCPU: otherCPU)
        meter = Self.meter(stats.power)
    }

    /// What a power reading covers (see `meter`).
    static func meter(_ power: MachineStats.Power?) -> String? {
        guard let power, power.watts > 0 else { return nil }
        #if os(macOS)
        return "chip"
        #else
        let cpu = (power.cpu ?? 0) > 0, gpu = (power.gpu ?? 0) > 0
        return cpu && gpu ? "cpu+gpu" : cpu ? "cpu" : gpu ? "gpu" : nil
        #endif
    }

    /// One sample standing for several, at `time`: the mean of each figure the samples have.
    static func average(_ samples: [MachineSample], at time: Date) -> MachineSample {
        func mean(_ value: (MachineSample) -> Double?) -> Double? {
            let values = samples.compactMap(value).filter(\.isFinite)
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        var sample = MachineSample(time: time, cpu: mean(\.cpu), gpu: mean(\.gpu), memory: mean(\.memory), watts: mean(\.watts),
                             cpuWatts: mean(\.cpuWatts), gpuWatts: mean(\.gpuWatts), cpuTemp: mean(\.cpuTemp), gpuTemp: mean(\.gpuTemp),
                             read: mean(\.read), write: mean(\.write), received: mean(\.received), sent: mean(\.sent),
                             tps: mean(\.tps), requests: mean(\.requests), pressure: mean(\.pressure), swap: mean(\.swap),
                             throttled: mean(\.throttled), otherCPU: mean(\.otherCPU))
        // The meter most of them had.
        var meters: [String: Int] = [:]
        for meter in samples.compactMap(\.meter) { meters[meter, default: 0] += 1 }
        sample.meter = meters.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key
        return sample
    }
}

/// A machine's chart history: every refresh over the last five minutes, and a point a minute over the last
/// `MachineHistoryLength.days` days.
/// What `GET /machine/history` answers, with only what is newer than the times asked for.
struct MachineHistory: Codable, Equatable {
    var recent: [MachineSample] = []
    var minutes: [MachineSample] = []

    /// The points for a chart span: "minutes" (five minutes), "hour" or "day".
    func samples(_ span: String) -> [MachineSample] {
        switch span {
        case "hour":
            let now = Date()
            return minutes.filter { now.timeIntervalSince($0.time) <= 3600 }
        case "day":
            let now = Date()
            return minutes.filter { now.timeIntervalSince($0.time) <= 86_400 }
        default: return recent
        }
    }

    /// Adds a newer part, as fetched, keeping five minutes and the history length.
    mutating func merge(_ newer: MachineHistory, now: Date = Date()) {
        let lastRecent = recent.last?.time ?? .distantPast, lastMinute = minutes.last?.time ?? .distantPast
        recent += newer.recent.filter { $0.time > lastRecent }
        minutes += newer.minutes.filter { $0.time > lastMinute }
        recent.removeAll { now.timeIntervalSince($0.time) > MachineMonitor.recentSpan }
        minutes.removeAll { now.timeIntervalSince($0.time) > MachineMonitor.minutesSpan }
    }

    static let path = "/machine/history"
}

// MARK: - Engines on a server

/// An inference server's part of its machine: its memory and, while it is the one working, the power drawn.
struct EngineShare: Equatable {
    var server: StatusReport.Server
    /// Share of the machine's memory the model holds, 0 to 1; nil where the engine doesn't say.
    var memory: Double?
    /// Watts put down to this server: the machine's draw split between the servers busy now.
    var watts: Double?

    /// Each server's share: power is split evenly between the servers answering a request (as the Performance
    /// page counts energy), and nothing goes to an idle one.
    static func shares(_ servers: [StatusReport.Server], memoryTotalGB: Double, watts: Double?) -> [EngineShare] {
        let busy = servers.filter { $0.isUp && (($0.activeRequests ?? 0) > 0 || ($0.generationTPS ?? 0) > 0.5 || ($0.promptTPS ?? 0) > 0.5) }
        return servers.map { server in
            let memory = memoryTotalGB > 0 ? server.memoryUsedGB.map { min(1, $0 / memoryTotalGB) } : nil
            let working = busy.contains { $0.id == server.id }
            return EngineShare(server: server, memory: memory,
                               watts: watts.map { working ? $0 / Double(busy.count) : 0 })
        }
    }
}

/// Tokens per unit of energy, and what a million of them costs in electricity.
enum TokenEnergy {
    /// Tokens per watt-hour at a speed and a draw; nil when either is missing or nothing is being written.
    static func perWattHour(tps: Double, watts: Double?) -> Double? {
        guard let watts, watts > 0, tps > 0.5 else { return nil }
        return tps * 3600 / watts
    }

    /// What a million tokens costs at that many tokens per watt-hour and the price of a kilowatt-hour.
    static func costPerMillion(tokensPerWattHour: Double, rate: Double) -> Double? {
        guard tokensPerWattHour > 0, rate > 0 else { return nil }
        return 1_000_000 / tokensPerWattHour / 1000 * rate
    }
}

/// What a kilowatt-hour costs, set on the Servers page; 0 when not set. Used for every machine shown here.
enum ElectricityRate {
    static let key = "electricityRate"
    static let currencyKey = "electricityCurrency"
    static var perKWh: Double { max(0, Prefs.defaults.double(forKey: key)) }
    static var currency: String { Prefs.defaults.string(forKey: currencyKey).flatMap { $0.isEmpty ? nil : $0 } ?? "$" }

    static func set(_ rate: Double, currency: String?) {
        Prefs.defaults.set(rate.isFinite ? max(0, rate) : 0, forKey: key)
        if let currency { Prefs.defaults.set(String(currency.prefix(4)), forKey: currencyKey) }
        Prefs.defaults.synchronize()
    }
}

/// How many days of one-a-minute machine history are kept, for comparing requests with what the machine was
/// doing at the time. Set in Settings; 14 days unless changed.
enum MachineHistoryLength {
    static let key = "machineHistoryDays"
    static let standard = 14
    static let range = 1...90

    static var days: Int {
        let saved = Prefs.defaults.integer(forKey: key)
        return saved == 0 ? standard : min(max(saved, range.lowerBound), range.upperBound)
    }

    static func set(_ days: Int) {
        Prefs.defaults.set(min(max(days, range.lowerBound), range.upperBound), forKey: key)
        Prefs.defaults.synchronize()
    }
}

// MARK: - This machine, over time

/// Reads this machine's figures each time the monitor samples, and keeps them for the Servers page's charts:
/// five minutes of every sample and `MachineHistoryLength.days` days of one-a-minute averages (kept across
/// launches), and the energy used each day.
@MainActor
final class MachineMonitor: ObservableObject {
    static let shared = MachineMonitor()
    nonisolated static let recentSpan: TimeInterval = 300
    /// How long the one-a-minute history is kept: `MachineHistoryLength.days`, set in Settings.
    nonisolated static var minutesSpan: TimeInterval { Double(MachineHistoryLength.days) * 86_400 }

    @Published private(set) var current: MachineStats?
    @Published private(set) var history = MachineHistory()
    /// Watt-hours by day ("yyyy-MM-dd"), the last 30 days.
    private(set) var energyDays: [String: Double] = [:]
    private var minute: (start: Date, samples: [MachineSample])?
    private var loaded = false
    private var unsaved = 0
    private let reader = MachineReader()

    private init() {}

    private struct Saved: Codable {
        var minutes: [MachineSample]
        var energyDays: [String: Double]
    }

    private static var url: URL { AppPaths.support.appendingPathComponent("machine-history.json") }
    private static let writer = DispatchQueue(label: "tokenmeter.machine.save", qos: .utility)

    static let dayFormat: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return format
    }()

    /// Reads the machine now. The engine monitor calls this with the power and GPU it has just read, so
    /// neither is read twice.
    func sample(power: PowerMeter.Reading?, gpu: GPUStats.Reading, servers: [ServerSnapshot]) async {
        if !loaded { load() }
        let reader = self.reader
        // The servers on this machine, by port, for the process table.
        let local = servers.filter { OMLX.isLoopback($0.host) && $0.isUp }.map { (port: $0.port, server: $0.id) }
        var stats = await Task.detached { reader.read(gpu: gpu, servers: local) }.value
        let now = stats.time
        if let power {
            let day = Self.dayFormat.string(from: now)
            energyDays[day, default: 0] += power.joules / 3600
            if energyDays.count > 31 {
                let kept = energyDays.keys.sorted().suffix(31)
                energyDays = energyDays.filter { kept.contains($0.key) }
            }
            if power.watts > 0 {
                let partial = MachineStats.Power(watts: power.watts, cpu: power.cpu, gpu: power.gpu)
                EnergyTicks.shared.add(joules: power.joules, seconds: power.joules / power.watts, at: now,
                                       meter: MachineSample.meter(partial))
            }
            stats.power = MachineStats.Power(watts: power.watts, cpu: power.cpu, gpu: power.gpu,
                                             neuralEngine: power.neuralEngine > 0 ? power.neuralEngine : nil, days: energyDays)
            #if os(macOS)
            stats.power?.system = MacSMC.shared.systemWatts()
            #endif
        }
        current = stats
        BatteryLog.shared.sample(battery: stats.info.battery, joules: power?.joules, at: now)
        let up = servers.filter(\.isUp)
        let point = MachineSample(stats, tps: up.compactMap(\.generationTPS).reduce(0, +),
                                  requests: Double(up.compactMap(\.activeRequests).reduce(0, +)))
        history.recent.append(point)
        history.recent.removeAll { now.timeIntervalSince($0.time) > Self.recentSpan }
        let start = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60).rounded(.down) * 60)
        if let open = minute, open.start != start {
            history.minutes.append(MachineSample.average(open.samples, at: open.start))
            history.minutes.removeAll { now.timeIntervalSince($0.time) > Self.minutesSpan }
            minute = nil
            unsaved += 1
            // A long history is a few megabytes, so it is written less often (and always when the app quits).
            if unsaved >= (MachineHistoryLength.days > 1 ? 15 : 5) { save(wait: false) }
        }
        minute = (start, (minute?.samples ?? []) + [point])
    }

    /// The history newer than the given times, for another machine (`GET /machine/history`).
    func history(since: Date, minutesSince: Date) -> MachineHistory {
        MachineHistory(recent: history.recent.filter { $0.time > since }, minutes: history.minutes.filter { $0.time > minutesSince })
    }

    private func load() {
        loaded = true
        guard let data = try? Data(contentsOf: Self.url), let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        let now = Date()
        history.minutes = saved.minutes.filter { now.timeIntervalSince($0.time) <= Self.minutesSpan && $0.time <= now }
        energyDays = saved.energyDays
    }

    /// Writes the one-a-minute history and the energy by day. With `wait`, returns once it is on disk.
    func save(wait: Bool) {
        // The app showing the background service's figures leaves its files to the service.
        guard !ServiceLink.isClient else { return }
        unsaved = 0
        guard loaded, let data = try? JSONEncoder().encode(Saved(minutes: history.minutes, energyDays: energyDays)) else { return }
        let url = Self.url
        let write: @Sendable () -> Void = { _ = try? data.write(to: url, options: .atomic) }
        if wait { Self.writer.sync(execute: write) } else { Self.writer.async(execute: write) }
    }

    /// `GET /machine/history?since=<s>&minutesSince=<s>` (seconds since 1970): what another machine's Servers
    /// page draws. Shared with other machines, like `/status`.
    static func register() {
        StatusEndpoint.shared.route("GET", MachineHistory.path) { request in
            func time(_ name: String) -> Date {
                for item in request.query.split(separator: "&") where item.hasPrefix(name + "=") {
                    if let value = Double(item.dropFirst(name.count + 1)), value.isFinite { return Date(timeIntervalSince1970: value) }
                }
                return .distantPast
            }
            let answer = MachineMonitor.shared.history(since: time("since"), minutesSince: time("minutesSince"))
            guard let data = try? StatusReport.encode(answer) else { return .text("The history couldn't be written out.\n", code: 500) }
            return LocalResponse(body: data)
        }
    }
}

// MARK: Shown from the background service

extension MachineMonitor: MirroredStore {
    struct Mirror: Codable {
        var current: MachineStats?
        var recent: [MachineSample]
        /// The one-a-minute history: all of it, or the minutes after `since`.
        var minutes: [MachineSample]
        var whole: Bool
        var energyDays: [String: Double]
    }

    func mirror(since: Double?) -> Mirror {
        Mirror(current: current, recent: history.recent,
               minutes: since.map { since in history.minutes.filter { $0.time.timeIntervalSince1970 >= since } } ?? history.minutes,
               whole: since == nil, energyDays: energyDays)
    }

    func adopt(_ mirror: Mirror) -> Double? {
        loaded = true
        if current != mirror.current { current = mirror.current }
        var next = history
        next.recent = mirror.recent
        if mirror.whole {
            next.minutes = mirror.minutes
        } else if let first = mirror.minutes.first {
            let now = Date()
            next.minutes = (next.minutes.filter { $0.time < first.time } + mirror.minutes)
                .filter { now.timeIntervalSince($0.time) <= Self.minutesSpan }
        }
        if next != history { history = next }
        energyDays = mirror.energyDays
        return history.minutes.last?.time.timeIntervalSince1970
    }
}
