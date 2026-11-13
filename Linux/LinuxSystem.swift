#if os(Linux)
import Foundation
import Glibc

/// What the Mac build reads from Mach, IOKit, lsof and ps, read on Linux from /proc and /sys. Everything here
/// works without elevated rights; a process owned by another user is simply not seen.
enum LinuxSystem {
    private static func text(_ path: String) -> String? { try? String(contentsOfFile: path, encoding: .utf8) }

    // MARK: Memory

    /// /proc/meminfo, in kB by field name ("MemTotal", "MemAvailable", "SwapFree"…).
    static func meminfo() -> [String: Double] {
        var fields: [String: Double] = [:]
        for line in (text("/proc/meminfo") ?? "").split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, let value = Double(parts[1].split(separator: " ").first ?? "") else { continue }
            fields[String(parts[0])] = value
        }
        return fields
    }

    /// Memory the kernel can hand out without swapping (its own MemAvailable estimate), in GB.
    static func availableGB() -> Double? { meminfo()["MemAvailable"].map { $0 / 1_048_576 } }

    static func swapUsedGB() -> Double {
        let info = meminfo()
        return max(0, (info["SwapTotal"] ?? 0) - (info["SwapFree"] ?? 0)) / 1_048_576
    }

    /// 1 normal, 2 warning, 4 critical (the Mac's scale), from pressure stall information: the share of the last
    /// ten seconds some or all tasks were stalled waiting for memory. 0 when the kernel has no PSI.
    static func pressure() -> Int {
        guard let psi = text("/proc/pressure/memory") else { return 0 }
        func avg10(_ kind: String) -> Double {
            guard let line = psi.split(separator: "\n").first(where: { $0.hasPrefix(kind) }),
                  let field = line.split(separator: " ").first(where: { $0.hasPrefix("avg10=") }) else { return 0 }
            return Double(field.dropFirst(6)) ?? 0
        }
        if avg10("full") >= 5 { return 4 }
        if avg10("some") >= 10 { return 2 }
        return 1
    }

    // MARK: Processes

    /// Every process, by id.
    static func allPIDs() -> [Int32] {
        ((try? FileManager.default.contentsOfDirectory(atPath: "/proc")) ?? []).compactMap { Int32($0) }.sorted()
    }

    /// The process's short name, such as "llama-server" (the kernel keeps the first 15 characters).
    static func name(of pid: Int32) -> String {
        text("/proc/\(pid)/comm")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// Running processes with exactly this name (what `pgrep -x` matches).
    static func processes(named name: String) -> [Int32] { allPIDs().filter { self.name(of: $0) == name } }

    /// What each open descriptor of a process points at: a path, or "socket:[inode]" for a socket.
    private static func descriptors(_ pid: Int32) -> [String] {
        let folder = "/proc/\(pid)/fd"
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).compactMap {
            try? FileManager.default.destinationOfSymbolicLink(atPath: "\(folder)/\($0)")
        }
    }

    private static func socketInodes(_ pid: Int32) -> Set<String> {
        Set(descriptors(pid).compactMap { link in
            link.hasPrefix("socket:[") && link.hasSuffix("]") ? String(link.dropFirst(8).dropLast()) : nil
        })
    }

    /// The files a process has open, and the paths of the Unix sockets it is bound to.
    static func openPaths(_ pid: Int32) -> [String] {
        var paths = descriptors(pid).filter { $0.hasPrefix("/") }
        let inodes = socketInodes(pid)
        if !inodes.isEmpty {
            // /proc/net/unix: "Num RefCount Protocol Flags Type St Inode Path", the path only for bound sockets.
            for line in (text("/proc/net/unix") ?? "").split(separator: "\n").dropFirst() {
                let fields = line.split(separator: " ", maxSplits: 7, omittingEmptySubsequences: true)
                guard fields.count == 8, inodes.contains(String(fields[6])), fields[7].hasPrefix("/") else { continue }
                paths.append(String(fields[7]))
            }
        }
        return paths
    }

    private static let lock = NSLock()
    private static var listening: (table: [Int: Int32], read: Date)?
    /// Each process's CPU time at the last `usage` call, to turn the total into a current percentage.
    private static var cpu: [Int32: (seconds: Double, at: Date)] = [:]

    /// Every TCP port a process of this user listens on, with the process. Read at most once a second, since
    /// several engines ask in the same poll.
    static func listeners() -> [Int: Int32] {
        lock.lock()
        if let listening, Date().timeIntervalSince(listening.read) < 1 {
            defer { lock.unlock() }
            return listening.table
        }
        lock.unlock()
        // The listening sockets by inode, from the kernel's tables.
        var ports: [String: Int] = [:]
        for table in ["/proc/net/tcp", "/proc/net/tcp6"] {
            // "sl local_address rem_address st … uid timeout inode"; state 0A is LISTEN, the port is hex.
            for line in (text(table) ?? "").split(separator: "\n").dropFirst() {
                let fields = line.split(separator: " ", omittingEmptySubsequences: true)
                guard fields.count > 9, fields[3] == "0A", let hex = fields[1].split(separator: ":").last,
                      let port = Int(hex, radix: 16), port > 0 else { continue }
                ports[String(fields[9])] = port
            }
        }
        // Then the process holding each: the lowest id, which is the server rather than a worker it forked.
        var table: [Int: Int32] = [:]
        if !ports.isEmpty {
            for pid in allPIDs() {
                for inode in socketInodes(pid) {
                    if let port = ports[inode], table[port] == nil { table[port] = pid }
                }
            }
        }
        lock.lock()
        listening = (table, Date())
        lock.unlock()
        return table
    }

    /// The fields of /proc/<pid>/stat after the command name, so index 0 is field 3 (state).
    private static func stat(_ pid: Int32) -> [Substring]? {
        // The name sits in parentheses and may itself hold spaces or parentheses, so split after the last ")".
        guard let line = text("/proc/\(pid)/stat"), let close = line.lastIndex(of: ")") else { return nil }
        return line[line.index(after: close)...].split(separator: " ")
    }

    private static let ticksPerSecond = Double(max(1, sysconf(Int32(_SC_CLK_TCK))))

    private static var bootTime: Double? {
        guard let line = (text("/proc/stat") ?? "").split(separator: "\n").first(where: { $0.hasPrefix("btime ") }) else { return nil }
        return Double(line.dropFirst(6).trimmingCharacters(in: .whitespaces))
    }

    static func startTime(of pid: Int32) -> Date? {
        // Field 22, starttime, in clock ticks since boot.
        guard let fields = stat(pid), fields.count > 19, let ticks = Double(fields[19]), let boot = bootTime else { return nil }
        return Date(timeIntervalSince1970: boot + ticks / ticksPerSecond)
    }

    /// "llama-server · PID 123 · CPU 40.0% · RAM 20.1 GiB". CPU is the share of one core used since the last
    /// call (since the process started, on the first); RAM is its resident memory, which leaves out a model
    /// held in GPU memory.
    static func usage(_ pid: Int32) -> String {
        guard let stats = stats(pid) else { return "" }
        let name = self.name(of: pid)
        return "\(name.isEmpty ? "process" : name) · PID \(pid) · CPU \(String(format: "%.1f", stats.cpu))% · RAM \(String(format: "%.1f", stats.memoryGB)) GiB"
    }

    /// A process's CPU (share of one core since the last call) and resident memory in GiB.
    static func stats(_ pid: Int32) -> (cpu: Double, memoryGB: Double)? {
        // Fields 14 and 15, utime and stime, in clock ticks.
        guard let fields = stat(pid), fields.count > 19, let user = Double(fields[11]), let system = Double(fields[12]) else { return nil }
        let now = Date()
        let seconds = (user + system) / ticksPerSecond
        lock.lock()
        let previous = cpu[pid]
        cpu[pid] = (seconds, now)
        if cpu.count > 64 { cpu = cpu.filter { now.timeIntervalSince($0.value.at) < 60 } }
        lock.unlock()
        var percent = 0.0
        if let previous, seconds >= previous.seconds, now.timeIntervalSince(previous.at) > 0.2 {
            percent = (seconds - previous.seconds) / now.timeIntervalSince(previous.at) * 100
        } else if let started = startTime(of: pid), now.timeIntervalSince(started) > 0 {
            percent = seconds / now.timeIntervalSince(started) * 100
        }
        var rssKB = 0.0
        for line in (text("/proc/\(pid)/status") ?? "").split(separator: "\n") where line.hasPrefix("VmRSS:") {
            rssKB = Double(line.dropFirst(6).split(separator: " ").first ?? "") ?? 0
        }
        return (percent, rssKB / 1_048_576)
    }

    /// Graphics card memory each process holds, in GB, from `nvidia-smi`; empty without an NVIDIA card.
    static func gpuMemoryByProcess() -> [Int32: Double] {
        let candidates = ["/usr/bin/nvidia-smi", "/usr/local/bin/nvidia-smi", "/run/current-system/sw/bin/nvidia-smi"]
        guard let smi = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }),
              let result = try? Kapitsa.runSync(smi, ["--query-compute-apps=pid,used_memory", "--format=csv,noheader,nounits"], timeout: 3),
              result.code == 0 else { return [:] }
        var table: [Int32: Double] = [:]
        for line in result.output.split(separator: "\n") {
            let fields = line.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count == 2, let pid = Int32(fields[0]), let mib = Double(fields[1]) else { continue }
            table[pid, default: 0] += mib / 1024
        }
        return table
    }

    // MARK: GPU and CPU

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
    }

    /// What the GPUs drew at the last `gpu()` reading, for `PowerMeter`, which reads right after it.
    static var gpuWatts: Double? {
        lock.lock()
        defer { lock.unlock() }
        return lastGPUWatts
    }
    private static var lastGPUWatts: Double?

    /// The busiest GPU's load and the memory in use across GPUs: NVIDIA from `nvidia-smi`, AMD and other
    /// drivers that publish it from sysfs. Nil fields when nothing reports.
    static func gpu() -> GPU {
        var reading = GPU()
        defer {
            lock.lock()
            lastGPUWatts = reading.watts
            lock.unlock()
        }
        func add(utilization: Double?, usedGB: Double?, totalGB: Double?, name: String?, watts: Double?,
                 temperature: Double? = nil, mhz: Double? = nil, fan: Double? = nil) {
            if let watts, watts >= 0 { reading.watts = (reading.watts ?? 0) + watts }
            if let temperature, temperature > 0, temperature < 150 { reading.temperature = max(reading.temperature ?? 0, temperature) }
            if let mhz, mhz > 0, (utilization ?? 0) >= (reading.utilization ?? 0) || reading.mhz == nil { reading.mhz = mhz }
            if let fan, fan >= 0, fan <= 100 { reading.fanPercent = max(reading.fanPercent ?? 0, fan) }
            if let utilization { reading.utilization = max(reading.utilization ?? 0, utilization) }
            if let usedGB { reading.memoryInUseGB = (reading.memoryInUseGB ?? 0) + usedGB }
            if let totalGB { reading.memoryTotalGB = (reading.memoryTotalGB ?? 0) + totalGB }
            if reading.name == nil, let name, !name.isEmpty { reading.name = name }
        }

        let candidates = ["/usr/bin/nvidia-smi", "/usr/local/bin/nvidia-smi", "/run/current-system/sw/bin/nvidia-smi"]
        if let smi = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }),
           let result = try? Kapitsa.runSync(smi, ["--query-gpu=utilization.gpu,memory.used,memory.total,power.draw,temperature.gpu,clocks.gr,fan.speed,name",
                                                   "--format=csv,noheader,nounits"], timeout: 3), result.code == 0 {
            for line in result.output.split(separator: "\n") {
                let fields = line.split(separator: ",", maxSplits: 7).map { $0.trimmingCharacters(in: .whitespaces) }
                guard fields.count == 8 else { continue }
                // Memory is in MiB, power in watts, the clock in MHz, the fan in percent ("[N/A]" where the card
                // doesn't say).
                add(utilization: Double(fields[0]), usedGB: Double(fields[1]).map { $0 / 1024 },
                    totalGB: Double(fields[2]).map { $0 / 1024 }, name: fields[7], watts: Double(fields[3]),
                    temperature: Double(fields[4]), mhz: Double(fields[5]), fan: Double(fields[6]))
            }
            if reading.utilization != nil || reading.memoryInUseGB != nil { return reading }
        }

        let drm = "/sys/class/drm"
        let cards = ((try? FileManager.default.contentsOfDirectory(atPath: drm)) ?? []).sorted()
        for card in cards where card.hasPrefix("card") && !card.contains("-") {
            let device = "\(drm)/\(card)/device"
            func number(_ file: String) -> Double? {
                text("\(device)/\(file)").flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            }
            let busy = number("gpu_busy_percent")
            let used = number("mem_info_vram_used").map { $0 / 1_073_741_824 }
            guard busy != nil || used != nil else { continue }
            // The card's power sensor, in microwatts: the average where the driver keeps one, else the reading now.
            // Its sensors: temperature in millidegrees, the graphics clock in Hz, the fan as 0 to 255.
            var watts: Double?, temperature: Double?, mhz: Double?, fan: Double?
            for sensor in ((try? FileManager.default.contentsOfDirectory(atPath: "\(device)/hwmon")) ?? []).sorted() {
                if watts == nil { watts = (number("hwmon/\(sensor)/power1_average") ?? number("hwmon/\(sensor)/power1_input")).map { $0 / 1_000_000 } }
                if temperature == nil { temperature = number("hwmon/\(sensor)/temp1_input").map { $0 / 1000 } }
                if mhz == nil { mhz = number("hwmon/\(sensor)/freq1_input").map { $0 / 1_000_000 } }
                if fan == nil, let pwm = number("hwmon/\(sensor)/pwm1") { fan = pwm / 255 * 100 }
            }
            add(utilization: busy, usedGB: used, totalGB: number("mem_info_vram_total").map { $0 / 1_073_741_824 },
                name: text("\(device)/product_name")?.trimmingCharacters(in: .whitespacesAndNewlines), watts: watts,
                temperature: temperature, mhz: mhz, fan: fan)
        }
        return reading
    }

    /// The energy each processor package has used, in joules, with the value its counter wraps at: the kernel's
    /// RAPL counters under /sys/class/powercap. Empty where there are none or they can't be read; since 2020
    /// most kernels let only root read them (`Linux/README.md` says how to open them).
    static func cpuEnergy() -> [String: (joules: Double, wrap: Double)] {
        let folder = "/sys/class/powercap"
        var zones: [String: (joules: Double, wrap: Double)] = [:]
        // "intel-rapl:0" is a package (AMD processors use the same name); "intel-rapl:0:0" is a part of it,
        // and "intel-rapl-mmio:0" the same package again.
        for zone in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        where zone.hasPrefix("intel-rapl:") && zone.split(separator: ":").count == 2 {
            func value(_ file: String) -> String? { text("\(folder)/\(zone)/\(file)")?.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard value("name")?.hasPrefix("package") == true, let energy = value("energy_uj").flatMap(Double.init) else { continue }
            zones[zone] = (energy / 1_000_000, (value("max_energy_range_uj").flatMap(Double.init) ?? 0) / 1_000_000)
        }
        return zones
    }

    /// "AMD Ryzen 9 7950X 16-Core Processor", from /proc/cpuinfo, read once.
    static let cpuName: String = {
        for line in (text("/proc/cpuinfo") ?? "").split(separator: "\n") where line.hasPrefix("model name") {
            if let value = line.split(separator: ":", maxSplits: 1).last { return value.trimmingCharacters(in: .whitespaces) }
        }
        return "This computer"
    }()
}
#endif
