#if os(Linux) || os(Windows)
import Foundation
#if canImport(Glibc)
import Glibc
#endif

/// The graphics card readings on Linux.
///
/// A computer with an NVIDIA card is read only through NVIDIA's own tools: its management library (NVML, which
/// the driver installs as libnvidia-ml.so.1) and, without it, `nvidia-smi`. The processor's integrated graphics
/// are then left out, even when NVIDIA's tools fail to answer for a moment: what was last read stands in, and
/// failing that only the card's name is shown. AMD's cards are read from sysfs and Intel's from their drivers'
/// own files (LinuxIntelGPU.swift), next to any NVIDIA card, and integrated graphics (an AMD APU's or Intel's)
/// are left out whenever a discrete card reports too.
///
/// On Windows only NVIDIA's cards are read, through `nvidia-smi.exe`, which the driver installs: the files the
/// other cards are read from are Linux's.
///
/// For tests, `TOKENMETER_HW_ROOT` puts a folder in front of /sys and /proc, `TOKENMETER_NVIDIA_SMI` names the
/// nvidia-smi to run and `TOKENMETER_NVML` the library to load ("none" for neither).
extension LinuxSystem {
    struct GPU {
        var utilization: Double?
        var memoryInUseGB: Double?
        var memoryTotalGB: Double?
        var name: String?
        /// What the GPUs draw now, in watts, where the driver says.
        var watts: Double?
        /// The hottest card's temperature in °C, the busiest card's clock in MHz and the fastest fan, 0 to 100.
        var temperature: Double?
        var mhz: Double?
        var fanPercent: Double?
        /// The cards' cores added up: NVIDIA's streaming multiprocessors ("SM"), AMD's compute units ("CU").
        var cores: Int?
        var coreKind: String?
        /// Each card on its own, NVIDIA's and the others' side by side.
        var cards: [MachineStats.GPUCard] = []
    }

    /// What the GPUs drew at the last `gpu()` reading, for `PowerMeter`, which reads right after it.
    static var gpuWatts: Double? {
        GPUReader.lock.lock()
        defer { GPUReader.lock.unlock() }
        return GPUReader.lastWatts
    }

    /// The busiest GPU's load and the memory in use across GPUs. Nil fields when nothing reports.
    static func gpu() -> GPU {
        GPUReader.lock.lock()
        defer { GPUReader.lock.unlock() }
        let reading = GPUReader.read()
        GPUReader.lastWatts = reading.watts
        return reading
    }

    /// The share of an NVIDIA card's time each process took lately, 0 to 100, from NVIDIA's library at the last
    /// `gpu()` reading; empty without it.
    static var gpuBusyByProcess: [Int32: Double] {
        GPUReader.lock.lock()
        defer { GPUReader.lock.unlock() }
        return GPUReader.lastProcessBusy
    }

    /// Graphics card memory each process holds, in GB, from `nvidia-smi`; empty without an NVIDIA card.
    static func gpuMemoryByProcess() -> [Int32: Double] {
        guard let smi = GPUReader.nvidiaSMI,
              let result = try? Kapitsa.runSync(smi, ["--query-compute-apps=pid,used_memory", "--format=csv,noheader,nounits"], timeout: 5),
              result.code == 0 else { return [:] }
        var table: [Int32: Double] = [:]
        for line in result.output.split(separator: "\n") {
            let fields = line.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count == 2, let pid = Int32(fields[0]), let mib = Double(fields[1]) else { continue }
            table[pid, default: 0] += mib / 1024
        }
        return table
    }
}

/// One card's figures, before they're put together.
struct CardReading {
    var utilization: Double?
    var usedGB: Double?
    var totalGB: Double?
    var name: String?
    var watts: Double?
    var temperature: Double?
    var mhz: Double?
    var fan: Double?
    var cores: Int?
    var coreKind: String?
    /// "NVIDIA", "AMD", "Intel", or nil.
    var vendor: String?
    /// The memory controller's load, the power limit in force and the card's own, where it slows down for heat,
    /// why it is held back now, its slot, what crosses the slot, its memory errors and its fan's turns a minute
    /// (`MachineStats.GPUCard`).
    var memoryBusy: Double?
    var powerLimit: Double?
    var powerDefault: Double?
    var slowdown: Double?
    var held: [String]?
    var link: MachineStats.GPUCard.Link?
    var busReceivedMBs: Double?
    var busSentMBs: Double?
    var errorsCorrected: Int?
    var errorsUncorrected: Int?
    var fanRPM: Double?
}

enum GPUReader {
    static let lock = NSLock()
    static var lastWatts: Double?
    static var lastProcessBusy: [Int32: Double] = [:]

    private static let environment = ProcessInfo.processInfo.environment
    private static let root = environment["TOKENMETER_HW_ROOT"] ?? ""
    private static let nvidiaVendor = "0x10de"

    /// The last good NVIDIA reading, to show while NVIDIA's tools don't answer (nvidia-smi can take seconds to
    /// wake a card that sleeps).
    private static var lastNVIDIA: (readings: [CardReading], at: Date)?

    static func read() -> LinuxSystem.GPU {
        let cards = drmCards()
        let nvidiaCards = cards.filter { $0.vendor == nvidiaVendor }
        let nvidiaDriver = !folder("\(root)/proc/driver/nvidia/gpus").isEmpty
        let hasNVIDIA = !nvidiaCards.isEmpty || nvidiaDriver

        // AMD and other drivers that publish their load or memory in sysfs, read next to any NVIDIA card so a
        // machine with both shows both. Integrated graphics are left out next to a discrete card, NVIDIA's too.
        // What each program does on AMD's and Intel's cards, read once for all of them. Not for integrated
        // graphics that are about to be left out next to an NVIDIA card.
        #if os(Linux)
        if cards.contains(where: { $0.vendor != nvidiaVendor && !($0.integrated && hasNVIDIA) }) { DRMClients.shared.sample() }
        #endif
        var reporting = cards.filter { $0.vendor != nvidiaVendor }.compactMap { card in sysfsReading(card).map { (card, $0) } }
        if hasNVIDIA || reporting.contains(where: { !$0.0.integrated }) { reporting.removeAll { $0.0.integrated } }
        let others = reporting.map(\.1)

        if hasNVIDIA || nvidiaSMI != nil || NVML.shared != nil {
            let fromLibrary = NVML.shared?.read().flatMap { $0.isEmpty ? nil : $0 }
            lastProcessBusy = fromLibrary == nil ? [:] : NVML.shared?.processBusy ?? [:]
            if let readings = fromLibrary ?? smiReadings(), !readings.isEmpty {
                lastNVIDIA = (readings, Date())
                return nvidia(readings, with: others)
            }
            if hasNVIDIA {
                if let last = lastNVIDIA, Date().timeIntervalSince(last.at) < 60 { return nvidia(last.readings, with: others) }
                // NVIDIA's tools aren't there or don't answer: name the card, and still leave the integrated
                // graphics out.
                let named = nvidiaNames(count: max(1, nvidiaCards.count)).map { CardReading(name: $0, vendor: "NVIDIA") }
                return combine(named + others)
            }
        }
        return combine(others)
    }

    /// NVIDIA's cards, and any other card that reports beside them.
    private static func nvidia(_ readings: [CardReading], with others: [CardReading]) -> LinuxSystem.GPU {
        // Each NVIDIA card's streaming multiprocessors, in the order NVML lists the cards (by PCI bus).
        var readings = readings
        let counts = CUDADevices.perDevice
        if counts.count == readings.count {
            for index in readings.indices where counts[index] > 0 {
                readings[index].cores = counts[index]
                readings[index].coreKind = "SM"
            }
        }
        var reading = combine(readings + others)
        guard others.isEmpty else {
            // Streaming multiprocessors and compute units don't add up to one figure.
            reading.cores = nil
            reading.coreKind = nil
            return reading
        }
        if let count = CUDADevices.multiprocessors, count > 0 { reading.cores = count; reading.coreKind = "SM" }
        if sharesMemory(readings) { reading = sharedMemory(reading) }
        return reading
    }

    // MARK: Memory shared with the processor

    /// NVIDIA chips with no memory of their own, such as the GB10 in a DGX Spark (and its OEM versions), which shares
    /// 128 GB with the processor: their tools answer "not supported" for the GPU's memory. A chip that answers
    /// with load but no memory is one of them, and so is a GB10 whatever its tools say.
    static func sharesMemory(name: String?, reportsLoad: Bool, reportsMemory: Bool) -> Bool {
        if let name, name.range(of: #"\bGB10\b"#, options: .regularExpression) != nil { return true }
        return reportsLoad && !reportsMemory
    }

    private static func sharesMemory(_ cards: [CardReading]) -> Bool {
        cards.contains { sharesMemory(name: $0.name, reportsLoad: $0.utilization != nil, reportsMemory: $0.totalGB != nil) }
    }

    /// The reading of a GPU that shares the computer's memory, shown the way a Mac's is: memory in use with no size of
    /// its own (the pages call it "Memory in Use by the GPU (shared)" and measure it against the computer's memory).
    /// In use is what the GPU's processes hold where nvidia-smi says, else all the memory in use on the computer,
    /// since the two can't be told apart.
    private static func sharedMemory(_ reading: LinuxSystem.GPU) -> LinuxSystem.GPU {
        var reading = reading
        reading.memoryTotalGB = nil
        let byProcess = processMemoryGB()
        reading.memoryInUseGB = byProcess > 0 ? byProcess : systemMemoryInUseGB()
        return reading
    }

    /// What the GPU's processes hold, from nvidia-smi, asked at most every 10 seconds (it is a process each time).
    private static var processMemory: (gb: Double, at: Date)?
    private static func processMemoryGB() -> Double {
        if let last = processMemory, Date().timeIntervalSince(last.at) < 10 { return last.gb }
        let gb = LinuxSystem.gpuMemoryByProcess().values.reduce(0, +)
        processMemory = (gb, Date())
        return gb
    }

    /// The computer's memory in use, in GB: MemTotal less MemAvailable from /proc/meminfo.
    private static func systemMemoryInUseGB() -> Double? {
        var total: Double?, available: Double?
        for line in (text("\(root)/proc/meminfo") ?? "").split(separator: "\n") {
            let fields = line.split(whereSeparator: { $0 == " " || $0 == ":" })
            guard fields.count >= 2, let kb = Double(fields[1]) else { continue }
            if fields[0] == "MemTotal" { total = kb } else if fields[0] == "MemAvailable" { available = kb }
        }
        guard let total, let available, total > 0 else { return nil }
        return max(0, total - available) / 1_048_576
    }

    // MARK: Putting cards together

    private static func combine(_ cards: [CardReading]) -> LinuxSystem.GPU {
        var reading = LinuxSystem.GPU()
        for card in cards {
            if let watts = card.watts, watts >= 0 { reading.watts = (reading.watts ?? 0) + watts }
            if let temperature = card.temperature, temperature > 0, temperature < 150 { reading.temperature = max(reading.temperature ?? 0, temperature) }
            if let mhz = card.mhz, mhz > 0, (card.utilization ?? 0) >= (reading.utilization ?? 0) || reading.mhz == nil { reading.mhz = mhz }
            if let fan = card.fan, fan >= 0, fan <= 100 { reading.fanPercent = max(reading.fanPercent ?? 0, fan) }
            if let utilization = card.utilization { reading.utilization = max(reading.utilization ?? 0, utilization) }
            if let used = card.usedGB { reading.memoryInUseGB = (reading.memoryInUseGB ?? 0) + used }
            if let total = card.totalGB { reading.memoryTotalGB = (reading.memoryTotalGB ?? 0) + total }
            if let cores = card.cores, cores > 0 { reading.cores = (reading.cores ?? 0) + cores; reading.coreKind = card.coreKind }
            reading.cards.append(MachineStats.GPUCard(
                name: card.name, vendor: card.vendor, percent: card.utilization, memoryUsedGB: card.usedGB, memoryTotalGB: card.totalGB,
                temperature: card.temperature.flatMap { $0 > 0 && $0 < 150 ? $0 : nil },
                fanPercent: card.fan.flatMap { $0 >= 0 && $0 <= 100 ? $0 : nil },
                cores: card.cores.flatMap { $0 > 0 ? $0 : nil }, coreKind: card.cores.flatMap { $0 > 0 ? card.coreKind : nil },
                watts: card.watts.flatMap { $0 >= 0 && $0 < 5000 ? $0 : nil },
                powerLimitWatts: card.powerLimit.flatMap { $0 > 0 && $0 < 5000 ? $0 : nil },
                powerDefaultWatts: card.powerDefault.flatMap { $0 > 0 && $0 < 5000 ? $0 : nil },
                mhz: card.mhz.flatMap { $0 > 0 ? $0 : nil },
                memoryBusyPercent: card.memoryBusy.flatMap { $0 >= 0 && $0 <= 100 ? $0 : nil },
                slowdownTemperature: card.slowdown.flatMap { $0 > 0 && $0 < 150 ? $0 : nil },
                held: card.held, link: card.link, busReceivedMBs: card.busReceivedMBs, busSentMBs: card.busSentMBs,
                memoryErrorsCorrected: card.errorsCorrected, memoryErrorsUncorrected: card.errorsUncorrected,
                fanRPM: card.fanRPM.flatMap { $0 >= 0 && $0 < 30_000 ? $0 : nil }))
        }
        reading.name = joinedName(cards.compactMap(\.name))
        return reading
    }

    /// "NVIDIA GeForce RTX 4090", "2 × NVIDIA GeForce RTX 3090", or the names joined with "+".
    private static func joinedName(_ names: [String]) -> String? {
        let names = names.filter { !$0.isEmpty }
        guard let first = names.first else { return nil }
        if names.count == 1 { return first }
        if names.allSatisfy({ $0 == first }) { return "\(names.count) × \(first)" }
        return names.joined(separator: " + ")
    }

    // MARK: nvidia-smi

    /// Where nvidia-smi is: the usual places, then the folders on PATH. Looked up once.
    static let nvidiaSMI: String? = {
        if let path = environment["TOKENMETER_NVIDIA_SMI"] {
            return path == "none" || !FileManager.default.isExecutableFile(atPath: path) ? nil : path
        }
        #if os(Windows)
        // The driver puts it in System32; older ones under Program Files.
        let usual = [(environment["SystemRoot"] ?? "C:\\Windows") + "\\System32\\nvidia-smi.exe",
                     (environment["ProgramFiles"] ?? "C:\\Program Files") + "\\NVIDIA Corporation\\NVSMI\\nvidia-smi.exe"]
        let onPath = (environment["PATH"] ?? environment["Path"] ?? "").split(separator: ";").map { "\($0)\\nvidia-smi.exe" }
        #else
        let usual = ["/usr/bin/nvidia-smi", "/usr/local/bin/nvidia-smi", "/run/current-system/sw/bin/nvidia-smi",
                     "/opt/bin/nvidia-smi", "/usr/lib/wsl/lib/nvidia-smi"]
        let onPath = (environment["PATH"] ?? "").split(separator: ":").map { "\($0)/nvidia-smi" }
        #endif
        return (usual + onPath).first { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    /// What nvidia-smi is asked beyond the first seven figures, most first: a driver that doesn't know a name
    /// refuses the whole question, so the next shorter one is asked, and the one that worked is remembered.
    /// (The reasons a card is held back were renamed from "throttle" to "event" reasons.)
    private static let smiBase = "utilization.gpu,memory.used,memory.total,power.draw,temperature.gpu,clocks.gr,fan.speed"
    private static let smiMore = "utilization.memory,power.limit,power.default_limit,pcie.link.gen.current,pcie.link.gen.max,"
        + "pcie.link.width.current,pcie.link.width.max"
    private static let smiQuestions: [(fields: String, count: Int)] = [
        ("\(smiBase),\(smiMore),clocks_event_reasons.active,name", 16),
        ("\(smiBase),\(smiMore),clocks_throttle_reasons.active,name", 16),
        ("\(smiBase),name", 8)
    ]
    private static var smiQuestion = 0

    private static func smiReadings() -> [CardReading]? {
        guard let smi = nvidiaSMI else { return nil }
        while smiQuestion < smiQuestions.count {
            let question = smiQuestions[smiQuestion]
            let result = try? Kapitsa.runSync(smi, ["--query-gpu=\(question.fields)", "--format=csv,noheader,nounits"], timeout: 6)
            if let result, result.code == 0, let cards = smiCards(result.output, count: question.count) { return cards }
            // The shortest question failing means nvidia-smi itself doesn't answer, which may pass.
            if smiQuestion == smiQuestions.count - 1 { return nil }
            smiQuestion += 1
        }
        return nil
    }

    /// nvidia-smi's lines as cards; nil when a line hasn't the `count` figures asked for.
    private static func smiCards(_ output: String, count: Int) -> [CardReading]? {
        var cards: [CardReading] = []
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: ",", maxSplits: count - 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count == count else { return nil }
            // Memory is in MiB, power in watts, the clock in MHz, the fan in percent ("[N/A]" where the card
            // doesn't say).
            var card = CardReading(utilization: Double(fields[0]), usedGB: Double(fields[1]).map { $0 / 1024 },
                                   totalGB: Double(fields[2]).map { $0 / 1024 }, name: fields[count - 1], watts: Double(fields[3]),
                                   temperature: Double(fields[4]), mhz: Double(fields[5]), fan: Double(fields[6]), vendor: "NVIDIA")
            if count >= 16 {
                card.memoryBusy = Double(fields[7])
                card.powerLimit = Double(fields[8])
                card.powerDefault = Double(fields[9])
                if let generation = Int(fields[10]), let width = Int(fields[12]), generation > 0, width > 0 {
                    card.link = MachineStats.GPUCard.Link(generation: generation, width: width, maxGeneration: Int(fields[11]), maxWidth: Int(fields[13]))
                }
                // "0x0000000000000004": the reasons as bits.
                if fields[14].hasPrefix("0x"), let bits = UInt64(fields[14].dropFirst(2), radix: 16) { card.held = nvidiaHeld(bits) }
            }
            if card.utilization != nil || card.usedGB != nil { cards.append(card) }
        }
        return cards
    }

    /// NVIDIA's reasons for running under the full clock, from the bits its library and nvidia-smi give
    /// (nvmlClocksThrottleReasons). An idle card and a clock the display asked for hold nothing back.
    static func nvidiaHeld(_ bits: UInt64) -> [String] {
        var reasons: [String] = []
        if bits & 0x60 != 0 { reasons.append("heat") }          // software or hardware thermal slowdown
        if bits & 0x04 != 0 { reasons.append("power") }         // the power limit
        if bits & 0x80 != 0 { reasons.append("brake") }         // the power supply's brake signal
        if bits & 0x08 != 0 { reasons.append("hardware") }      // the card's own slowdown
        if bits & 0x12 != 0 { reasons.append("setting") }       // a clock an application set, or sync boost
        return reasons
    }

    // MARK: sysfs

    private struct DRMCard {
        /// The card's folder under /sys/class/drm, and its PCI device.
        let node: String
        let device: String
        let vendor: String
        /// The processor's own graphics: Intel's at PCI 00:02.0, or an AMD APU's, whose memory is a share of the
        /// computer's (amdgpu names the memory chips' maker only on cards with their own).
        let integrated: Bool
    }

    private static func drmCards() -> [DRMCard] {
        let drm = "\(root)/sys/class/drm"
        var seen = Set<String>()
        var cards: [DRMCard] = []
        for card in folder(drm) where card.hasPrefix("card") && !card.contains("-") {
            let device = "\(drm)/\(card)/device"
            // Two nodes for one device (as with simpledrm next to the real driver) count once.
            let resolved = (try? FileManager.default.destinationOfSymbolicLink(atPath: device)) ?? device
            guard FileManager.default.fileExists(atPath: device), seen.insert(resolved).inserted else { continue }
            let vendor = trimmed(text("\(device)/vendor")) ?? ""
            let slot = URL(fileURLWithPath: resolved).lastPathComponent
            let integrated: Bool
            switch vendor {
            case "0x8086": integrated = slot.hasSuffix("00:02.0")
            case "0x1002": integrated = FileManager.default.fileExists(atPath: "\(device)/mem_info_vram_total")
                && !FileManager.default.fileExists(atPath: "\(device)/mem_info_vram_vendor")
            default: integrated = false
            }
            cards.append(DRMCard(node: "\(drm)/\(card)", device: device, vendor: vendor, integrated: integrated))
        }
        return cards
    }

    private static func sysfsReading(_ card: DRMCard) -> CardReading? {
        let device = card.device
        // Intel's drivers keep their figures in files of their own (LinuxIntelGPU.swift).
        #if os(Linux)
        if card.vendor == "0x8086" { return IntelGPU.reading(node: card.node, device: device, integrated: card.integrated, root: root) }
        #endif
        func number(_ file: String) -> Double? { trimmed(text("\(device)/\(file)")).flatMap(Double.init) }
        let busy = number("gpu_busy_percent")
        let used = number("mem_info_vram_used").map { $0 / 1_073_741_824 }
        guard busy != nil || used != nil else { return nil }
        // The card's power sensor, in microwatts: the average where the driver keeps one, else the reading now.
        // Its sensors: temperature in millidegrees, the graphics clock in Hz, the fan as 0 to 255.
        var watts: Double?, temperature: Double?, mhz: Double?, fan: Double?
        // Its power limit and the one it shipped with, in microwatts; the hottest of its sensors (edge, junction,
        // memory) against the temperature the driver starts slowing it at; the fan's turns a minute.
        var limit: Double?, shipped: Double?, hottest: Double?, critical: Double?, rpm: Double?
        for sensor in folder("\(device)/hwmon") {
            if watts == nil { watts = (number("hwmon/\(sensor)/power1_average") ?? number("hwmon/\(sensor)/power1_input")).map { $0 / 1_000_000 } }
            if temperature == nil { temperature = number("hwmon/\(sensor)/temp1_input").map { $0 / 1000 } }
            if mhz == nil { mhz = number("hwmon/\(sensor)/freq1_input").map { $0 / 1_000_000 } }
            if fan == nil, let pwm = number("hwmon/\(sensor)/pwm1") { fan = pwm / 255 * 100 }
            if limit == nil { limit = number("hwmon/\(sensor)/power1_cap").flatMap { $0 > 0 ? $0 / 1_000_000 : nil } }
            if shipped == nil { shipped = number("hwmon/\(sensor)/power1_cap_default").flatMap { $0 > 0 ? $0 / 1_000_000 : nil } }
            if rpm == nil { rpm = number("hwmon/\(sensor)/fan1_input") }
            for index in 1...3 {
                guard let now = number("hwmon/\(sensor)/temp\(index)_input").map({ $0 / 1000 }), now > 0, now < 150 else { continue }
                // How close this sensor is to its own limit decides which one counts.
                guard let most = number("hwmon/\(sensor)/temp\(index)_crit").map({ $0 / 1000 }), most > 0, most < 150 else { continue }
                if critical == nil || most - now < critical! - hottest! { hottest = now; critical = most }
            }
        }
        // amdgpu doesn't say why a card is held back, so it is read off the figures: at its power limit, or within
        // two degrees of where it slows down. Said only where the card gives the limit or the temperature.
        var held: [String]?
        if limit != nil || critical != nil {
            held = []
            if let hottest, let critical, hottest >= critical - 2 { held?.append("heat") }
            if let watts, let limit, watts >= limit * 0.97 { held?.append("power") }
        }
        let cores = computeUnits(device)
        return CardReading(utilization: busy, usedGB: used, totalGB: number("mem_info_vram_total").map { $0 / 1_073_741_824 },
                           name: trimmed(text("\(device)/product_name")), watts: watts,
                           temperature: temperature, mhz: mhz, fan: fan, cores: cores, coreKind: cores == nil ? nil : "CU",
                           vendor: card.vendor == "0x1002" ? "AMD" : card.vendor == "0x8086" ? "Intel" : nil,
                           memoryBusy: number("mem_busy_percent"), powerLimit: limit, powerDefault: shipped, slowdown: critical,
                           held: held, link: PCISlot.link(of: device), fanRPM: rpm)
    }

    /// An AMD card's compute units, from the ROCm (KFD) topology: the node whose render minor is the card's
    /// renderD node, its SIMD count over SIMDs per compute unit. Read once per card.
    private static var computeUnitsByDevice: [String: Int?] = [:]
    private static func computeUnits(_ device: String) -> Int? {
        if let known = computeUnitsByDevice[device] { return known }
        var found: Int?
        if let render = folder("\(device)/drm").first(where: { $0.hasPrefix("renderD") }), let minor = Int(render.dropFirst(7)) {
            let nodes = "\(root)/sys/class/kfd/kfd/topology/nodes"
            for node in folder("\(nodes)") {
                let properties = kfdProperties(text("\(nodes)/\(node)/properties") ?? "")
                guard properties["drm_render_minor"] == minor, let simds = properties["simd_count"], let perUnit = properties["simd_per_cu"],
                      simds > 0, perUnit > 0 else { continue }
                found = simds / perUnit
                break
            }
        }
        computeUnitsByDevice[device] = found
        return found
    }

    /// "simd_count 192" lines from a KFD node's properties file.
    static func kfdProperties(_ text: String) -> [String: Int] {
        var table: [String: Int] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: " ")
            if fields.count == 2, let value = Int(fields[1]) { table[String(fields[0])] = value }
        }
        return table
    }

    /// The NVIDIA cards' names from the driver's own files ("Model: NVIDIA GeForce RTX 4070"), for when its
    /// tools don't answer.
    private static func nvidiaNames(count: Int) -> [String] {
        let gpus = "\(root)/proc/driver/nvidia/gpus"
        let names = folder(gpus).compactMap { gpu -> String? in
            let line = (text("\(gpus)/\(gpu)/information") ?? "").split(separator: "\n").first { $0.hasPrefix("Model:") }
            return line.flatMap { trimmed(String($0.dropFirst(6))) }
        }
        return names.isEmpty ? Array(repeating: "NVIDIA GPU", count: count) : names
    }

    private static func text(_ path: String) -> String? { SystemFile.text(path) }
    private static func trimmed(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
    private static func folder(_ path: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted() }
}

#if os(Linux)
/// NVIDIA's streaming multiprocessors, asked once of the CUDA driver (libcuda, which the driver installs next to
/// NVML): NVML itself counts CUDA cores, not multiprocessors. Added up over the cards; nil without the driver.
enum CUDADevices {
    nonisolated(unsafe) static let multiprocessors: Int? = {
        let total = perDevice.reduce(0, +)
        return total > 0 ? total : nil
    }()

    /// Each card's count, in PCI bus order (NVML's), so it lines up with the cards NVML reads; empty without
    /// the driver.
    nonisolated(unsafe) static let perDevice: [Int] = {
        if ProcessInfo.processInfo.environment["TOKENMETER_NVML"] == "none" { return [] }
        let paths = ["libcuda.so.1", "/usr/lib64/libcuda.so.1", "/usr/lib/x86_64-linux-gnu/libcuda.so.1", "/usr/lib/aarch64-linux-gnu/libcuda.so.1",
                     "/run/opengl-driver/lib/libcuda.so.1", "/usr/lib/wsl/lib/libcuda.so.1"]
        guard let library = paths.lazy.compactMap({ dlopen($0, RTLD_NOW | RTLD_LOCAL) }).first else { return [] }
        // CUDA lists the fastest card first unless told to follow the bus, as NVML does.
        if ProcessInfo.processInfo.environment["CUDA_DEVICE_ORDER"] == nil { setenv("CUDA_DEVICE_ORDER", "PCI_BUS_ID", 1) }
        typealias Start = @convention(c) (UInt32) -> Int32
        typealias Count = @convention(c) (UnsafeMutablePointer<Int32>) -> Int32
        typealias Device = @convention(c) (UnsafeMutablePointer<Int32>, Int32) -> Int32
        typealias Attribute = @convention(c) (UnsafeMutablePointer<Int32>, Int32, Int32) -> Int32
        func symbol<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
        guard let start = symbol("cuInit", Start.self), start(0) == 0,
              let count = symbol("cuDeviceGetCount", Count.self),
              let device = symbol("cuDeviceGet", Device.self),
              let attribute = symbol("cuDeviceGetAttribute", Attribute.self) else { return [] }
        var devices: Int32 = 0
        guard count(&devices) == 0, devices > 0 else { return [] }
        var counts: [Int] = []
        for index in 0..<devices {
            var handle: Int32 = 0, value: Int32 = 0
            // CU_DEVICE_ATTRIBUTE_MULTIPROCESSOR_COUNT is 16.
            counts.append(device(&handle, index) == 0 && attribute(&value, 16, handle) == 0 && value > 0 ? Int(value) : 0)
        }
        return counts
    }()
}

/// NVIDIA's management library, loaded once if the driver installed it. Reading it costs microseconds, where
/// starting nvidia-smi every few seconds costs a process and, on a sleeping card, seconds.
private final class NVML {
    nonisolated(unsafe) static let shared: NVML? = NVML()

    private typealias Count = @convention(c) (UnsafeMutablePointer<UInt32>) -> Int32
    private typealias Handle = @convention(c) (UInt32, UnsafeMutablePointer<OpaquePointer?>) -> Int32
    private typealias Memory = @convention(c) (OpaquePointer?, UnsafeMutablePointer<UInt64>) -> Int32
    private typealias Utilization = @convention(c) (OpaquePointer?, UnsafeMutablePointer<UInt32>) -> Int32
    private typealias Name = @convention(c) (OpaquePointer?, UnsafeMutablePointer<CChar>, UInt32) -> Int32
    private typealias Value = @convention(c) (OpaquePointer?, UnsafeMutablePointer<UInt32>) -> Int32
    private typealias Kind = @convention(c) (OpaquePointer?, UInt32, UnsafeMutablePointer<UInt32>) -> Int32

    private typealias Errors = @convention(c) (OpaquePointer?, UInt32, UInt32, UnsafeMutablePointer<UInt64>) -> Int32

    private let count: Count, handle: Handle, memory: Memory, utilization: Utilization, name: Name
    private let temperature: Kind?, clock: Kind?, power: Value?, fan: Value?
    /// Why the clock is held (bits), the power limit in force and the card's own (milliwatts), the temperature
    /// limits, the energy drawn since the driver loaded (millijoules), the slot, what crosses it (KB a second)
    /// and the memory errors counted.
    private let reasons: Memory?, powerLimit: Value?, powerDefault: Value?, threshold: Kind?, energy: Memory?
    private let linkGeneration: Value?, linkWidth: Value?, linkMaxGeneration: Value?, linkMaxWidth: Value?
    private let throughput: Kind?, errors: Errors?
    /// Each card's energy counter at the last reading, to work the watts out from.
    private var drawn: [UInt32: (millijoules: UInt64, at: Date)] = [:]
    /// What crossed each card's slot when last asked. Asking takes NVIDIA's library 20 ms a direction (it counts
    /// for that long), so it is asked every `busEvery` seconds.
    private var bus: [UInt32: (received: Double?, sent: Double?, at: Date)] = [:]
    private static let busEvery: TimeInterval = 10
    /// nvmlProcessUtilizationSample_t is 32 bytes: the process at 0, the sample's time in microseconds at 8, then
    /// the share of the card's time it took (at 16), of its memory controller's, its encoder's and its decoder's.
    private typealias Samples = @convention(c) (OpaquePointer?, UnsafeMutableRawPointer?, UnsafeMutablePointer<UInt32>, UInt64) -> Int32
    private let samples: Samples?
    /// The share of the cards' time each process took, as of the last `read()`.
    private(set) var processBusy: [Int32: Double] = [:]

    private init?() {
        let override = ProcessInfo.processInfo.environment["TOKENMETER_NVML"]
        if override == "none" { return nil }
        let paths = override.map { [$0] } ?? ["libnvidia-ml.so.1", "/usr/lib64/libnvidia-ml.so.1", "/usr/lib/x86_64-linux-gnu/libnvidia-ml.so.1",
                                              "/usr/lib/aarch64-linux-gnu/libnvidia-ml.so.1", "/run/opengl-driver/lib/libnvidia-ml.so.1",
                                              "/usr/lib/wsl/lib/libnvidia-ml.so.1"]
        guard let library = paths.lazy.compactMap({ dlopen($0, RTLD_NOW | RTLD_LOCAL) }).first else { return nil }
        func symbol<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
        typealias Start = @convention(c) () -> Int32
        guard let start = symbol("nvmlInit_v2", Start.self), start() == 0,
              let count = symbol("nvmlDeviceGetCount_v2", Count.self),
              let handle = symbol("nvmlDeviceGetHandleByIndex_v2", Handle.self),
              let memory = symbol("nvmlDeviceGetMemoryInfo", Memory.self),
              let utilization = symbol("nvmlDeviceGetUtilizationRates", Utilization.self),
              let name = symbol("nvmlDeviceGetName", Name.self) else { return nil }
        self.count = count; self.handle = handle; self.memory = memory; self.utilization = utilization; self.name = name
        temperature = symbol("nvmlDeviceGetTemperature", Kind.self)
        clock = symbol("nvmlDeviceGetClockInfo", Kind.self)
        power = symbol("nvmlDeviceGetPowerUsage", Value.self)
        fan = symbol("nvmlDeviceGetFanSpeed", Value.self)
        // Renamed from "throttle" to "event" reasons; newer libraries keep both.
        reasons = symbol("nvmlDeviceGetCurrentClocksEventReasons", Memory.self) ?? symbol("nvmlDeviceGetCurrentClocksThrottleReasons", Memory.self)
        powerLimit = symbol("nvmlDeviceGetEnforcedPowerLimit", Value.self)
        powerDefault = symbol("nvmlDeviceGetPowerManagementDefaultLimit", Value.self)
        threshold = symbol("nvmlDeviceGetTemperatureThreshold", Kind.self)
        energy = symbol("nvmlDeviceGetTotalEnergyConsumption", Memory.self)
        linkGeneration = symbol("nvmlDeviceGetCurrPcieLinkGeneration", Value.self)
        linkWidth = symbol("nvmlDeviceGetCurrPcieLinkWidth", Value.self)
        linkMaxGeneration = symbol("nvmlDeviceGetMaxPcieLinkGeneration", Value.self)
        linkMaxWidth = symbol("nvmlDeviceGetMaxPcieLinkWidth", Value.self)
        throughput = symbol("nvmlDeviceGetPcieThroughput", Kind.self)
        errors = symbol("nvmlDeviceGetTotalEccErrors", Errors.self)
        samples = symbol("nvmlDeviceGetProcessUtilization", Samples.self)
    }

    /// Adds what each process took of one card's time lately. The library keeps a short list of samples a
    /// process; the newest of each counts, and only if it is from the last ten seconds of the list.
    private func addProcesses(_ device: OpaquePointer?, to table: inout [Int32: Double]) {
        guard let samples else { return }
        var count: UInt32 = 0
        // Asked with no room first: the answer is how many samples there are (NVML_ERROR_INSUFFICIENT_SIZE is 7).
        guard samples(device, nil, &count, 0) == 7, count > 0, count < 4096 else { return }
        count += 8
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(count) * 32, alignment: 8)
        defer { buffer.deallocate() }
        guard samples(device, buffer, &count, 0) == 0 else { return }
        var newest: [Int32: (at: UInt64, share: Double)] = [:]
        for index in 0..<Int(count) {
            let pid = Int32(truncatingIfNeeded: buffer.load(fromByteOffset: index * 32, as: UInt32.self))
            let at = buffer.load(fromByteOffset: index * 32 + 8, as: UInt64.self)
            let share = Double(buffer.load(fromByteOffset: index * 32 + 16, as: UInt32.self))
            if pid > 0, share <= 100, at >= (newest[pid]?.at ?? 0) { newest[pid] = (at, share) }
        }
        let latest = newest.values.map(\.at).max() ?? 0
        for (pid, sample) in newest where latest - sample.at <= 10_000_000 {
            table[pid] = min(100, (table[pid] ?? 0) + sample.share)
        }
    }

    /// Each card's figures; nil when the library stops answering (as after a driver update without a restart).
    fileprivate func read() -> [CardReading]? {
        var devices: UInt32 = 0
        guard count(&devices) == 0 else { return nil }
        var cards: [CardReading] = []
        var busy: [Int32: Double] = [:]
        defer { processBusy = busy }
        for index in 0..<devices {
            var device: OpaquePointer?
            guard handle(index, &device) == 0 else { continue }
            addProcesses(device, to: &busy)
            var card = CardReading(vendor: "NVIDIA")
            // nvmlMemory_t: total, free, used, in bytes.
            var bytes = [UInt64](repeating: 0, count: 3)
            if memory(device, &bytes) == 0 {
                card.totalGB = Double(bytes[0]) / 1_073_741_824
                card.usedGB = Double(bytes[2]) / 1_073_741_824
            }
            // nvmlUtilization_t: gpu, memory, in percent.
            var rates = [UInt32](repeating: 0, count: 2)
            if utilization(device, &rates) == 0 { card.utilization = Double(rates[0]) }
            var text = [CChar](repeating: 0, count: 96)
            if name(device, &text, UInt32(text.count)) == 0 {
                card.name = text.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            }
            var value: UInt32 = 0
            // NVML_TEMPERATURE_GPU and NVML_CLOCK_GRAPHICS are both 0; power comes in milliwatts.
            if let temperature, temperature(device, 0, &value) == 0 { card.temperature = Double(value) }
            if let clock, clock(device, 0, &value) == 0 { card.mhz = Double(value) }
            if let power, power(device, &value) == 0 { card.watts = Double(value) / 1000 }
            if let fan, fan(device, &value) == 0 { card.fan = Double(value) }
            if rates[1] <= 100, card.utilization != nil { card.memoryBusy = Double(rates[1]) }
            more(&card, index: index, device: device)
            if card.utilization != nil || card.usedGB != nil { cards.append(card) }
        }
        return cards
    }

    /// What a card says beyond its load and memory. Each call a card or an older library doesn't know is skipped.
    private func more(_ card: inout CardReading, index: UInt32, device: OpaquePointer?) {
        let now = Date()
        var value: UInt32 = 0, wide: UInt64 = 0
        if let reasons, reasons(device, &wide) == 0 { card.held = GPUReader.nvidiaHeld(wide) }
        if let powerLimit, powerLimit(device, &value) == 0, value > 0 { card.powerLimit = Double(value) / 1000 }
        if let powerDefault, powerDefault(device, &value) == 0, value > 0 { card.powerDefault = Double(value) / 1000 }
        // NVML_TEMPERATURE_THRESHOLD_SLOWDOWN is 1.
        if let threshold, threshold(device, 1, &value) == 0, value > 0 { card.slowdown = Double(value) }
        // The energy counter gives the watts drawn since the last reading exactly, where the power reading is one
        // moment's. Kept only when the two readings are far enough apart and the answer is one a card could draw.
        if let energy, energy(device, &wide) == 0, wide > 0 {
            if let before = drawn[index], wide >= before.millijoules, now.timeIntervalSince(before.at) >= 0.5,
               now.timeIntervalSince(before.at) < 120 {
                let watts = Double(wide - before.millijoules) / 1000 / now.timeIntervalSince(before.at)
                if watts < 2000 { card.watts = watts }
            }
            drawn[index] = (wide, now)
        }
        var generation: UInt32 = 0, width: UInt32 = 0
        if let linkGeneration, let linkWidth, linkGeneration(device, &generation) == 0, linkWidth(device, &width) == 0, generation > 0, width > 0 {
            var link = MachineStats.GPUCard.Link(generation: Int(generation), width: Int(width))
            if let linkMaxGeneration, linkMaxGeneration(device, &value) == 0, value > 0 { link.maxGeneration = Int(value) }
            if let linkMaxWidth, linkMaxWidth(device, &value) == 0, value > 0 { link.maxWidth = Int(value) }
            card.link = link
        }
        if let throughput {
            if bus[index] == nil || now.timeIntervalSince(bus[index]!.at) >= Self.busEvery {
                // NVML_PCIE_UTIL_TX_BYTES is 0 (what the card sends), RX_BYTES is 1 (what it receives).
                var sample: (received: Double?, sent: Double?, at: Date) = (nil, nil, now)
                if throughput(device, 1, &value) == 0 { sample.received = Double(value) / 1000 }
                if throughput(device, 0, &value) == 0 { sample.sent = Double(value) / 1000 }
                bus[index] = sample
            }
            card.busReceivedMBs = bus[index]?.received
            card.busSentMBs = bus[index]?.sent
        }
        // NVML_MEMORY_ERROR_TYPE_CORRECTED is 0, UNCORRECTED 1; NVML_VOLATILE_ECC (since the driver loaded) is 0.
        if let errors {
            if errors(device, 0, 0, &wide) == 0 { card.errorsCorrected = Int(clamping: wide) }
            if errors(device, 1, 0, &wide) == 0 { card.errorsUncorrected = Int(clamping: wide) }
        }
    }
}
#else
/// On Windows NVIDIA's cards are asked through `nvidia-smi.exe` alone: its libraries aren't loaded.
enum CUDADevices {
    static let multiprocessors: Int? = nil
    static let perDevice: [Int] = []
}

private final class NVML {
    static let shared: NVML? = nil
    var processBusy: [Int32: Double] { [:] }
    fileprivate func read() -> [CardReading]? { nil }
}
#endif

/// A card's PCIe slot, from sysfs: the generation and lanes in use and the most the card and the slot could do.
enum PCISlot {
    /// `device` is the card's folder (a link under /sys/class/drm/cardN/device, or the PCI device itself).
    ///
    /// AMD's and Intel's cards sit behind a small switch of their own, and the card's own entry then reports the
    /// link inside the card (always full, or on Intel's a placeholder), so the link that counts is the one at the
    /// top of the card: the outermost bridge of the same maker that isn't the computer's own port.
    static func link(of device: String) -> MachineStats.GPUCard.Link? {
        #if os(Windows)
        return nil
        #else
        guard var path = realpath(device, nil).map({ pointer -> String in defer { free(pointer) }; return String(cString: pointer) }) else { return nil }
        let vendor = value("\(path)/vendor")
        while true {
            let parent = (path as NSString).deletingLastPathComponent, above = (parent as NSString).deletingLastPathComponent
            guard isAddress((parent as NSString).lastPathComponent), isAddress((above as NSString).lastPathComponent),
                  vendor != nil, value("\(parent)/vendor") == vendor else { break }
            path = parent
        }
        guard let generation = step(value("\(path)/current_link_speed")), let width = value("\(path)/current_link_width").flatMap({ Int($0) }),
              width > 0 else { return nil }
        var link = MachineStats.GPUCard.Link(generation: generation, width: width)
        // The most it could do: what this end can, and no more than the port it is plugged into can.
        let port = (path as NSString).deletingLastPathComponent
        let generations = [step(value("\(path)/max_link_speed")), step(value("\(port)/max_link_speed"))].compactMap { $0 }
        let widths = [value("\(path)/max_link_width"), value("\(port)/max_link_width")].compactMap { $0.flatMap { Int($0) } }.filter { $0 > 0 }
        link.maxGeneration = generations.min().map { max($0, generation) }
        link.maxWidth = widths.min().map { max($0, width) }
        return link
        #endif
    }

    /// "16.0 GT/s PCIe" is generation 4: each generation doubles the one before, from 2.5.
    static func step(_ speed: String?) -> Int? {
        guard let speed, let rate = Double(speed.split(separator: " ").first ?? "") else { return nil }
        switch rate {
        case 2..<3: return 1
        case 5..<6: return 2
        case 8..<9: return 3
        case 16..<17: return 4
        case 32..<33: return 5
        case 64..<65: return 6
        default: return nil
        }
    }

    /// "0000:03:00.0".
    private static func isAddress(_ name: String) -> Bool {
        name.range(of: #"^[0-9a-f]{4}:[0-9a-f]{2}:[0-9a-f]{2}\.[0-9a-f]$"#, options: .regularExpression) != nil
    }

    private static func value(_ path: String) -> String? {
        guard let text = SystemFile.text(path)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}
#endif
