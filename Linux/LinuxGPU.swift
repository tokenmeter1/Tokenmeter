#if os(Linux)
import Foundation
import Glibc

/// The graphics card readings on Linux.
///
/// A computer with an NVIDIA card is read only through NVIDIA's own tools: its management library (NVML, which
/// the driver installs as libnvidia-ml.so.1) and, without it, `nvidia-smi`. The processor's integrated graphics
/// are then left out, even when NVIDIA's tools fail to answer for a moment: what was last read stands in, and
/// failing that only the card's name is shown. Without an NVIDIA card, AMD and other drivers are read from sysfs,
/// and integrated graphics (an AMD APU's or Intel's) are left out whenever a discrete card reports too.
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
private struct CardReading {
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
}

enum GPUReader {
    static let lock = NSLock()
    static var lastWatts: Double?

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
        var reporting = cards.filter { $0.vendor != nvidiaVendor }.compactMap { card in sysfsReading(card).map { (card, $0) } }
        if hasNVIDIA || reporting.contains(where: { !$0.0.integrated }) { reporting.removeAll { $0.0.integrated } }
        let others = reporting.map(\.1)

        if hasNVIDIA || nvidiaSMI != nil || NVML.shared != nil {
            let fromLibrary = NVML.shared?.read().flatMap { $0.isEmpty ? nil : $0 }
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
                cores: card.cores.flatMap { $0 > 0 ? $0 : nil }, coreKind: card.cores.flatMap { $0 > 0 ? card.coreKind : nil }))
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
        let usual = ["/usr/bin/nvidia-smi", "/usr/local/bin/nvidia-smi", "/run/current-system/sw/bin/nvidia-smi",
                     "/opt/bin/nvidia-smi", "/usr/lib/wsl/lib/nvidia-smi"]
        let onPath = (environment["PATH"] ?? "").split(separator: ":").map { "\($0)/nvidia-smi" }
        return (usual + onPath).first { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    private static func smiReadings() -> [CardReading]? {
        guard let smi = nvidiaSMI,
              let result = try? Kapitsa.runSync(smi, ["--query-gpu=utilization.gpu,memory.used,memory.total,power.draw,temperature.gpu,clocks.gr,fan.speed,name",
                                                      "--format=csv,noheader,nounits"], timeout: 6),
              result.code == 0 else { return nil }
        var cards: [CardReading] = []
        for line in result.output.split(separator: "\n") {
            let fields = line.split(separator: ",", maxSplits: 7).map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count == 8 else { continue }
            // Memory is in MiB, power in watts, the clock in MHz, the fan in percent ("[N/A]" where the card
            // doesn't say).
            let card = CardReading(utilization: Double(fields[0]), usedGB: Double(fields[1]).map { $0 / 1024 },
                                   totalGB: Double(fields[2]).map { $0 / 1024 }, name: fields[7], watts: Double(fields[3]),
                                   temperature: Double(fields[4]), mhz: Double(fields[5]), fan: Double(fields[6]), vendor: "NVIDIA")
            if card.utilization != nil || card.usedGB != nil { cards.append(card) }
        }
        return cards
    }

    // MARK: sysfs

    private struct DRMCard {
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
            cards.append(DRMCard(device: device, vendor: vendor, integrated: integrated))
        }
        return cards
    }

    private static func sysfsReading(_ card: DRMCard) -> CardReading? {
        let device = card.device
        func number(_ file: String) -> Double? { trimmed(text("\(device)/\(file)")).flatMap(Double.init) }
        let busy = number("gpu_busy_percent")
        let used = number("mem_info_vram_used").map { $0 / 1_073_741_824 }
        guard busy != nil || used != nil else { return nil }
        // The card's power sensor, in microwatts: the average where the driver keeps one, else the reading now.
        // Its sensors: temperature in millidegrees, the graphics clock in Hz, the fan as 0 to 255.
        var watts: Double?, temperature: Double?, mhz: Double?, fan: Double?
        for sensor in folder("\(device)/hwmon") {
            if watts == nil { watts = (number("hwmon/\(sensor)/power1_average") ?? number("hwmon/\(sensor)/power1_input")).map { $0 / 1_000_000 } }
            if temperature == nil { temperature = number("hwmon/\(sensor)/temp1_input").map { $0 / 1000 } }
            if mhz == nil { mhz = number("hwmon/\(sensor)/freq1_input").map { $0 / 1_000_000 } }
            if fan == nil, let pwm = number("hwmon/\(sensor)/pwm1") { fan = pwm / 255 * 100 }
        }
        let cores = computeUnits(device)
        return CardReading(utilization: busy, usedGB: used, totalGB: number("mem_info_vram_total").map { $0 / 1_073_741_824 },
                           name: trimmed(text("\(device)/product_name")), watts: watts,
                           temperature: temperature, mhz: mhz, fan: fan, cores: cores, coreKind: cores == nil ? nil : "CU",
                           vendor: card.vendor == "0x1002" ? "AMD" : card.vendor == "0x8086" ? "Intel" : nil)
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

    private let count: Count, handle: Handle, memory: Memory, utilization: Utilization, name: Name
    private let temperature: Kind?, clock: Kind?, power: Value?, fan: Value?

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
    }

    /// Each card's figures; nil when the library stops answering (as after a driver update without a restart).
    fileprivate func read() -> [CardReading]? {
        var devices: UInt32 = 0
        guard count(&devices) == 0 else { return nil }
        var cards: [CardReading] = []
        for index in 0..<devices {
            var device: OpaquePointer?
            guard handle(index, &device) == 0 else { continue }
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
            if card.utilization != nil || card.usedGB != nil { cards.append(card) }
        }
        return cards
    }
}
#endif
