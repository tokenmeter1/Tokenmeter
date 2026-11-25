#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import Foundation
#if canImport(IOKit)
import IOKit
import IOKit.ps
#endif

/// Reads `MachineStats`: on the Mac from Mach, sysctl, IOKit and the HID temperature sensors (no administrator
/// rights), on Linux from /proc and /sys. Rates (processor load, disk and network speed) are worked out from the
/// counters' change since the last read, so the first read leaves them at zero or out.
final class MachineReader: @unchecked Sendable {
    private let lock = NSLock()
    /// Each core's busy and total ticks at the last read.
    private var ticks: [(busy: Double, total: Double)] = []
    private var disk: (read: Double, written: Double, at: Date)?
    private var network: (received: Double, sent: Double, at: Date)?
    /// What doesn't change while the machine runs, read once.
    private var fixed: MachineStats.Info?
    #if os(Linux)
    /// Paging, clocks, disks, fans and error counts (LinuxExtras.swift).
    private let extras = LinuxExtras()
    #elseif os(macOS)
    /// The pages swapped in and out and read back from disk as of the last read.
    private var pages: (swappedIn: Double, swappedOut: Double, readBack: Double, at: Date)?
    #endif

    /// `servers` are the inference servers on this machine, by port, for the process table.
    func read(gpu: GPUStats.Reading, servers: [(port: Int, server: String)] = []) -> MachineStats {
        lock.lock()
        defer { lock.unlock() }
        let now = Date()
        var stats = MachineStats(time: now)
        if fixed == nil { fixed = Self.fixedInfo() }
        stats.info = fixed ?? MachineStats.Info()
        stats.info.battery = Self.battery()
        stats.info.gpuName = gpu.name ?? stats.info.gpuName
        stats.info.gpuMemoryTotalGB = gpu.memoryTotalGB
        stats.info.gpuCores = gpu.cores
        stats.info.gpuCoreKind = gpu.coreKind

        stats.cpu = cpu()
        if gpu.utilization != nil || gpu.memoryInUseGB != nil {
            stats.gpu = MachineStats.GPU(percent: gpu.utilization, memoryUsedGB: gpu.memoryInUseGB, memoryTotalGB: gpu.memoryTotalGB,
                                         temperature: gpu.temperature, mhz: gpu.mhz, fanPercent: gpu.fanPercent)
        }
        if !gpu.cards.isEmpty { stats.gpus = gpu.cards }
        stats.memory = Self.memory()
        stats.thermals = thermals()
        if stats.thermals.gpu == nil { stats.thermals.gpu = gpu.temperature }
        stats.disk = diskStats(now)
        stats.network = networkStats(now)
        #if os(Linux)
        extras.paging(into: &stats.memory, now: now)
        extras.clocks(into: &stats.cpu, count: stats.cpu.cores.count, now: now)
        stats.thermals.fans = extras.fans(now: now)
        stats.disk?.drives = extras.drives(home: Self.home, now: now)
        stats.health = extras.health(now: now)
        #elseif os(macOS)
        paging(into: &stats.memory, now: now)
        // The clocks the cores and the graphics chip ran at, and the fans.
        if let clocks = MacClocks.shared.read() {
            if !clocks.cores.isEmpty {
                stats.cpu.coreMHz = clocks.cores
                stats.cpu.mhz = clocks.cores.reduce(0, +) / Double(clocks.cores.count)
                stats.cpu.maxMHz = clocks.top
            }
            if let mhz = clocks.gpu, stats.gpu != nil { stats.gpu?.mhz = mhz }
        }
        stats.thermals.fans = MacSMC.shared.fans()
        // The share of TCP sent again, from the kernel's counts (Linux reads it with the other health counts).
        if let share = TCPResends.shared.read(now: now) {
            var health = stats.health ?? MachineStats.Health()
            health.retransmitPercent = share
            stats.health = health
        }
        #endif
        stats.headroom = Self.headroom(memory: stats.memory, gpu: gpu)
        let processes = self.processes(servers, now: now)
        if !processes.isEmpty { stats.processes = processes }
        return stats
    }

    /// A margin left for the system and other programs when saying how much more could be loaded.
    static let headroomMarginGB = 2.0

    private static func headroom(memory: MachineStats.Memory, gpu: GPUStats.Reading) -> MachineStats.Headroom {
        let available = max(0, memory.totalGB - memory.usedGB - headroomMarginGB)
        var result = MachineStats.Headroom(memoryGB: available)
        #if os(macOS)
        // Apple silicon: the GPU may wire only part of memory, by default about two thirds (three quarters on
        // Macs with more than 36 GB), or what `iogpu.wired_limit_mb` was set to.
        var limitMB: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let set = sysctlbyname("iogpu.wired_limit_mb", &limitMB, &size, nil, 0) == 0 && limitMB > 0
        let limit = set ? Double(limitMB) / 1024 : memory.totalGB * (memory.totalGB > 36 ? 0.75 : 2.0 / 3.0)
        result.gpuLimitGB = limit
        result.memoryGB = max(0, min(available, limit - (gpu.memoryInUseGB ?? 0)))
        #else
        if let total = gpu.memoryTotalGB, total > 0 { result.gpuFreeGB = max(0, total - (gpu.memoryInUseGB ?? 0)) }
        #endif
        return result
    }

    private var gpuByProcess: (table: [Int32: Double], at: Date)?

    /// The process behind each server, found by the port it listens on.
    private func processes(_ servers: [(port: Int, server: String)], now: Date) -> [MachineStats.Process] {
        guard !servers.isEmpty else { return [] }
        let listening = SystemProcess.listeners()
        #if os(Linux)
        // Asked of nvidia-smi at most every ten seconds.
        if gpuByProcess == nil || now.timeIntervalSince(gpuByProcess!.at) >= 10 { gpuByProcess = (LinuxSystem.gpuMemoryByProcess(), now) }
        #endif
        var seen = Set<Int32>()
        var rows: [MachineStats.Process] = []
        for entry in servers.sorted(by: { $0.port < $1.port }) {
            guard let pid = listening[entry.port], pid > 0, !seen.contains(pid), let usage = SystemProcess.stats(pid) else { continue }
            seen.insert(pid)
            let name = SystemProcess.name(of: pid)
            var row = MachineStats.Process(pid: Int(pid), name: name.isEmpty ? "process" : name, port: entry.port, server: entry.server,
                                           cpu: usage.cpu.isFinite ? usage.cpu : 0, memoryGB: usage.memoryGB,
                                           gpuMemoryGB: gpuByProcess?.table[pid])
            #if os(Linux)
            // NVIDIA's own figures first; AMD's and Intel's cards from the kernel's accounting, which also counts
            // the programs the server started (a runner of its own).
            row.gpuPercent = LinuxSystem.gpuBusyByProcess[pid]
            if let clients = DRMClients.shared.process(pid) {
                if row.gpuMemoryGB == nil, let memory = clients.memoryGB, memory > 0 { row.gpuMemoryGB = memory }
                if row.gpuPercent == nil { row.gpuPercent = clients.busy }
            }
            extras.process(pid, into: &row, now: now)
            #elseif os(macOS)
            MacProcessIO.shared.fill(pid, into: &row, now: now)
            #endif
            rows.append(row)
        }
        return rows
    }

    /// The share of each core busy since the last read.
    private func cpu() -> MachineStats.CPU {
        var result = MachineStats.CPU()
        let current = Self.coreTicks()
        if current.count == ticks.count {
            result.cores = zip(current, ticks).map { now, before in
                let total = now.total - before.total
                return total > 0 ? max(0, min(100, (now.busy - before.busy) / total * 100)) : 0
            }
        } else {
            result.cores = Array(repeating: 0, count: current.count)
        }
        ticks = current
        result.percent = result.cores.isEmpty ? 0 : result.cores.reduce(0, +) / Double(result.cores.count)
        #if !os(Windows)
        var averages = [Double](repeating: 0, count: 3)
        if getloadavg(&averages, 3) == 3 { result.load = averages }
        #endif
        if let p = fixed?.performanceCores, let e = fixed?.efficiencyCores, p + e == result.cores.count, e > 0 {
            result.kinds = Array(repeating: "E", count: e) + Array(repeating: "P", count: p)
        }
        result.mhz = Self.clockMHz()
        return result
    }

    /// The home folder, found once: asking for it reads the user table each time.
    private static let home = NSHomeDirectory()

    /// The home volume's space as last read, and when. On a Mac the free space that counts what macOS would
    /// clear when asked (as Finder shows it) has the system work out its purgeable files each time: read at
    /// every sample it cost the service over a percent of a core, so it is read once a minute.
    private var spaceRead: (free: Double, total: Double, at: Date)?
    static let spaceEvery: TimeInterval = 60

    private func diskStats(_ now: Date) -> MachineStats.Disk? {
        let home = Self.home
        let space: (free: Double, total: Double)
        if let read = spaceRead, now.timeIntervalSince(read.at) >= 0, now.timeIntervalSince(read.at) < Self.spaceEvery {
            space = (read.free, read.total)
        } else {
            guard let fresh = Self.space(home) else { return nil }
            spaceRead = (fresh.free, fresh.total, now)
            space = fresh
        }
        var result = MachineStats.Disk(path: home, freeGB: space.free / 1_073_741_824, totalGB: space.total / 1_073_741_824)
        if let bytes = Self.diskBytes() {
            if let before = disk, now.timeIntervalSince(before.at) > 0.2, bytes.read >= before.read, bytes.written >= before.written {
                let seconds = now.timeIntervalSince(before.at)
                result.readMBs = (bytes.read - before.read) / seconds / 1_000_000
                result.writeMBs = (bytes.written - before.written) / seconds / 1_000_000
            }
            disk = (bytes.read, bytes.written, now)
        }
        return result
    }

    private func networkStats(_ now: Date) -> MachineStats.Network? {
        guard let bytes = Self.networkBytes() else { return nil }
        defer { network = (bytes.received, bytes.sent, now) }
        guard let before = network, now.timeIntervalSince(before.at) > 0.2 else { return MachineStats.Network(receivedMBs: 0, sentMBs: 0) }
        let seconds = now.timeIntervalSince(before.at)
        func rate(_ now: Double, _ then: Double) -> Double {
            var delta = now - then
            // The Mac's interface counters are 32 bits and start again from zero past 4 GB.
            if delta < 0 { delta += 4_294_967_296 }
            return max(0, delta) / seconds / 1_000_000
        }
        return MachineStats.Network(receivedMBs: rate(bytes.received, before.received), sentMBs: rate(bytes.sent, before.sent))
    }

    /// Free and total bytes on the volume that holds `path`.
    private static func space(_ path: String) -> (free: Double, total: Double)? {
        #if os(macOS)
        let url = URL(fileURLWithPath: path)
        if let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]),
           let free = values.volumeAvailableCapacityForImportantUsage, let total = values.volumeTotalCapacity {
            return (Double(free), Double(total))
        }
        #endif
        #if os(Windows)
        return WindowsCalls.diskSpace(path)
        #else
        var info = statvfs()
        guard statvfs(path, &info) == 0 else { return nil }
        return (Double(info.f_bavail) * Double(info.f_frsize), Double(info.f_blocks) * Double(info.f_frsize))
        #endif
    }

    #if os(macOS)
    // MARK: The Mac

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    private static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : nil
    }

    private static func fixedInfo() -> MachineStats.Info {
        var info = MachineStats.Info()
        info.model = sysctlString("hw.model")
        info.chip = GPUStats.chipName
        let version = ProcessInfo.processInfo.operatingSystemVersion
        info.os = "macOS \(version.majorVersion).\(version.minorVersion)" + (version.patchVersion > 0 ? ".\(version.patchVersion)" : "")
        info.cores = ProcessInfo.processInfo.processorCount
        // Apple silicon: level 0 is the performance cores, level 1 the efficiency cores.
        if let levels = sysctlInt("hw.nperflevels"), levels >= 2 {
            info.performanceCores = sysctlInt("hw.perflevel0.logicalcpu")
            info.efficiencyCores = sysctlInt("hw.perflevel1.logicalcpu")
        }
        info.memoryTotalGB = SystemMemory.totalGB
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        if sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0, boot.tv_sec > 0 {
            info.bootedAt = Date(timeIntervalSince1970: Double(boot.tv_sec))
        }
        return info
    }

    private static func battery() -> MachineStats.Battery? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  description["Type"] as? String == "InternalBattery",
                  let current = description["Current Capacity"] as? Double ?? (description["Current Capacity"] as? Int).map(Double.init),
                  let maximum = description["Max Capacity"] as? Double ?? (description["Max Capacity"] as? Int).map(Double.init),
                  maximum > 0 else { continue }
            return MachineStats.Battery(percent: min(100, current / maximum * 100),
                                        charging: description["Is Charging"] as? Bool ?? false,
                                        pluggedIn: description["Power Source State"] as? String == "AC Power")
        }
        return nil
    }

    private static func coreTicks() -> [(busy: Double, total: Double)] {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return [] }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        var cores: [(busy: Double, total: Double)] = []
        for core in 0..<Int(count) {
            let base = core * Int(CPU_STATE_MAX)
            let user = Double(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
            let system = Double(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
            let nice = Double(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
            let idle = Double(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
            cores.append((user + system + nice, user + system + nice + idle))
        }
        return cores
    }

    /// macOS doesn't publish the cores' clock without administrator rights.
    private static func clockMHz() -> Double? { nil }

    /// Fills in the swap traffic and how often a second pages are read back from disk, from the kernel's counts
    /// of pages swapped in and out and paged in since it started.
    private func paging(into memory: inout MachineStats.Memory, now: Date) {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard status == KERN_SUCCESS else { return }
        let swappedIn = Double(stats.swapins), swappedOut = Double(stats.swapouts), readBack = Double(stats.pageins)
        if let before = pages, now.timeIntervalSince(before.at) > 0.2, swappedIn >= before.swappedIn, swappedOut >= before.swappedOut,
           readBack >= before.readBack {
            let seconds = now.timeIntervalSince(before.at)
            let megabytes = Double(vm_kernel_page_size) / 1_000_000
            memory.swapInMBs = (swappedIn - before.swappedIn) * megabytes / seconds
            memory.swapOutMBs = (swappedOut - before.swappedOut) * megabytes / seconds
            memory.majorFaults = (readBack - before.readBack) / seconds
        }
        pages = (swappedIn, swappedOut, readBack, now)
    }

    private static func memory() -> MachineStats.Memory {
        var result = MachineStats.Memory()
        result.totalGB = SystemMemory.totalGB
        result.usedGB = max(0, result.totalGB - SystemMemory.availableGB())
        result.pressure = SystemMemory.pressure()
        result.swapUsedGB = SystemMemory.swapUsedGB()
        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 { result.swapTotalGB = Double(swap.xsu_total) / 1_073_741_824 }
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        if status == KERN_SUCCESS {
            let page = Double(vm_kernel_page_size) / 1_073_741_824
            let app = UInt64(stats.internal_page_count) - min(UInt64(stats.internal_page_count), UInt64(stats.purgeable_count))
            result.appGB = Double(app) * page
            result.wiredGB = Double(stats.wire_count) * page
            result.compressedGB = Double(stats.compressor_page_count) * page
            result.cachedGB = Double(UInt64(stats.external_page_count) + UInt64(stats.purgeable_count)) * page
        }
        return result
    }

    private func thermals() -> MachineStats.Thermals {
        var result = MachineStats.Thermals()
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: result.state = "nominal"
        case .fair: result.state = "fair"
        case .serious: result.state = "serious"
        case .critical: result.state = "critical"
        @unknown default: break
        }
        // macOS slows the chip down from "serious" on.
        result.throttling = ProcessInfo.processInfo.thermalState == .serious || ProcessInfo.processInfo.thermalState == .critical
        let sensors = TemperatureSensors.shared.read()
        result.cpu = sensors.cpu
        result.gpu = sensors.gpu
        return result
    }

    /// Bytes read and written by every disk since it appeared, from the block storage drivers' statistics.
    private static func diskBytes() -> (read: Double, written: Double)? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var read = 0.0, written = 0.0, found = false
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            defer { IOObjectRelease(entry); entry = IOIteratorNext(iterator) }
            guard let property = IORegistryEntryCreateCFProperty(entry, "Statistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
                  let statistics = property as? [String: Any] else { continue }
            if let bytes = (statistics["Bytes (Read)"] as? NSNumber)?.doubleValue { read += bytes; found = true }
            if let bytes = (statistics["Bytes (Write)"] as? NSNumber)?.doubleValue { written += bytes; found = true }
        }
        return found ? (read, written) : nil
    }

    /// Bytes received and sent by every network interface but loopback.
    private static func networkBytes() -> (received: Double, sent: Double)? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return nil }
        defer { freeifaddrs(first) }
        var received = 0.0, sent = 0.0
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
                  let data = entry.pointee.ifa_data else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            guard !name.hasPrefix("lo") else { continue }
            let counters = data.assumingMemoryBound(to: if_data.self).pointee
            received += Double(counters.ifi_ibytes)
            sent += Double(counters.ifi_obytes)
        }
        return (received, sent)
    }
    #elseif os(Windows)
    // MARK: Windows

    /// What Windows says without administrator rights or a driver: the processor's name and time, memory and
    /// the home volume's space. The cores' own loads, temperatures, clocks, and the disks' and network's traffic
    /// aren't read yet, so those figures are left out.
    private static func fixedInfo() -> MachineStats.Info {
        var info = MachineStats.Info()
        info.chip = LinuxSystem.cpuName
        info.os = ProcessInfo.processInfo.operatingSystemVersionString
        info.cores = ProcessInfo.processInfo.processorCount
        info.memoryTotalGB = SystemMemory.totalGB
        info.bootedAt = Date(timeIntervalSinceNow: -ProcessInfo.processInfo.systemUptime)
        return info
    }

    private static func battery() -> MachineStats.Battery? { nil }

    /// Windows gives the processors' time as one sum here, so every core is given the average of them all.
    private static func coreTicks() -> [(busy: Double, total: Double)] {
        guard let time = WindowsCalls.processorTime() else { return [] }
        let count = max(1, ProcessInfo.processInfo.processorCount)
        let busy = time.busy / Double(count)
        let total = (time.busy + time.idle) / Double(count)
        return Array(repeating: (busy, total), count: count)
    }

    private static func clockMHz() -> Double? { nil }

    private static func memory() -> MachineStats.Memory {
        var result = MachineStats.Memory()
        result.totalGB = SystemMemory.totalGB
        result.usedGB = max(0, result.totalGB - SystemMemory.availableGB())
        result.pressure = SystemMemory.pressure()
        result.swapUsedGB = SystemMemory.swapUsedGB()
        return result
    }

    private func thermals() -> MachineStats.Thermals { MachineStats.Thermals() }
    private static func diskBytes() -> (read: Double, written: Double)? { nil }
    private static func networkBytes() -> (received: Double, sent: Double)? { nil }
    #else
    // MARK: Linux

    private static func text(_ path: String) -> String? { SystemFile.text(path) }
    private static func number(_ path: String) -> Double? {
        text(path).flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
    private static func folder(_ path: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted() }

    private static func fixedInfo() -> MachineStats.Info {
        var info = MachineStats.Info()
        let vendor = text("/sys/devices/virtual/dmi/id/sys_vendor")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let product = text("/sys/devices/virtual/dmi/id/product_name")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let placeholders = ["", "To Be Filled By O.E.M.", "System Product Name", "Default string", "System manufacturer"]
        let parts = [vendor, product].filter { !placeholders.contains($0) }
        if !parts.isEmpty { info.model = parts.joined(separator: " ") }
        info.chip = LinuxSystem.cpuName
        info.coreGroups = CoreLayout.read(chip: info.chip)
        for line in (text("/etc/os-release") ?? "").split(separator: "\n") where line.hasPrefix("PRETTY_NAME=") {
            info.os = String(line.dropFirst(12)).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        info.cores = ProcessInfo.processInfo.processorCount
        info.memoryTotalGB = SystemMemory.totalGB
        if let line = (text("/proc/stat") ?? "").split(separator: "\n").first(where: { $0.hasPrefix("btime ") }),
           let seconds = Double(line.dropFirst(6).trimmingCharacters(in: .whitespaces)) {
            info.bootedAt = Date(timeIntervalSince1970: seconds)
        }
        return info
    }

    private static func battery() -> MachineStats.Battery? {
        let root = "/sys/class/power_supply"
        var pluggedIn = false
        for supply in folder(root) where number("\(root)/\(supply)/online") == 1 && text("\(root)/\(supply)/type")?.hasPrefix("Mains") == true {
            pluggedIn = true
        }
        for supply in folder(root) where supply.hasPrefix("BAT") {
            guard let percent = number("\(root)/\(supply)/capacity") else { continue }
            let status = text("\(root)/\(supply)/status")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return MachineStats.Battery(percent: min(100, percent), charging: status == "Charging", pluggedIn: pluggedIn || status == "Charging" || status == "Full")
        }
        return nil
    }

    /// From /proc/stat: "cpuN user nice system idle iowait irq softirq steal".
    private static func coreTicks() -> [(busy: Double, total: Double)] {
        var cores: [(busy: Double, total: Double)] = []
        for line in (text("/proc/stat") ?? "").split(separator: "\n") where line.hasPrefix("cpu") && !line.hasPrefix("cpu ") {
            let fields = line.split(separator: " ").dropFirst().prefix(8).compactMap { Double($0) }
            guard fields.count >= 4 else { continue }
            let idle = fields[3] + (fields.count > 4 ? fields[4] : 0)
            let total = fields.reduce(0, +)
            cores.append((total - idle, total))
        }
        return cores
    }

    /// The cores' average clock: what the frequency driver says, else /proc/cpuinfo.
    private static func clockMHz() -> Double? {
        let root = "/sys/devices/system/cpu"
        let speeds = folder(root).filter { $0.hasPrefix("cpu") && Int($0.dropFirst(3)) != nil }
            .compactMap { number("\(root)/\($0)/cpufreq/scaling_cur_freq") }
        if !speeds.isEmpty { return speeds.reduce(0, +) / Double(speeds.count) / 1000 }
        let listed = (text("/proc/cpuinfo") ?? "").split(separator: "\n").filter { $0.hasPrefix("cpu MHz") }
            .compactMap { $0.split(separator: ":").last.flatMap { Double($0.trimmingCharacters(in: .whitespaces)) } }
        return listed.isEmpty ? nil : listed.reduce(0, +) / Double(listed.count)
    }

    private static func memory() -> MachineStats.Memory {
        let info = LinuxSystem.meminfo()
        func gb(_ field: String) -> Double? { info[field].map { $0 / 1_048_576 } }
        var result = MachineStats.Memory()
        result.totalGB = SystemMemory.totalGB
        result.usedGB = max(0, result.totalGB - SystemMemory.availableGB())
        result.pressure = SystemMemory.pressure()
        result.swapUsedGB = SystemMemory.swapUsedGB()
        result.swapTotalGB = gb("SwapTotal")
        let cached = (gb("Cached") ?? 0) + (gb("Buffers") ?? 0) + (gb("SReclaimable") ?? 0) - (gb("Shmem") ?? 0)
        result.cachedGB = max(0, cached)
        if let free = gb("MemFree"), let total = gb("MemTotal") { result.appGB = max(0, total - free - max(0, cached)) }
        // Memory that can't be swapped out: locked pages and the kernel's own.
        if let locked = gb("Unevictable") { result.wiredGB = locked + (gb("KernelStack") ?? 0) + (gb("PageTables") ?? 0) }
        if let squeezed = gb("Zswap") { result.compressedGB = squeezed }
        return result
    }

    private var throttleCount: Double?

    private func thermals() -> MachineStats.Thermals {
        var result = MachineStats.Thermals()
        // The processor's sensor: coretemp (Intel), k10temp or zenpower (AMD), else the package's thermal zone.
        let hwmon = "/sys/class/hwmon"
        for sensor in Self.folder(hwmon) {
            let name = Self.text("\(hwmon)/\(sensor)/name")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard ["coretemp", "k10temp", "zenpower", "cpu_thermal", "acpitz"].contains(name) else { continue }
            if name == "acpitz", result.cpu != nil { continue }
            let readings = Self.folder("\(hwmon)/\(sensor)").filter { $0.hasPrefix("temp") && $0.hasSuffix("_input") }
                .compactMap { Self.number("\(hwmon)/\(sensor)/\($0)") }.map { $0 / 1000 }.filter { $0 > 0 && $0 < 150 }
            if let hottest = readings.max(), name != "acpitz" || result.cpu == nil { result.cpu = max(result.cpu ?? 0, hottest) }
        }
        if result.cpu == nil {
            let zones = "/sys/class/thermal"
            for zone in Self.folder(zones) where zone.hasPrefix("thermal_zone") {
                let type = Self.text("\(zones)/\(zone)/type")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard type == "x86_pkg_temp" || type.hasPrefix("cpu") || type == "soc_thermal",
                      let value = Self.number("\(zones)/\(zone)/temp") else { continue }
                result.cpu = max(result.cpu ?? 0, value / 1000)
            }
        }
        // The kernel counts each time a core is slowed down for heat; a count that went up means throttling now.
        let root = "/sys/devices/system/cpu"
        let counts = Self.folder(root).filter { $0.hasPrefix("cpu") && Int($0.dropFirst(3)) != nil }
            .compactMap { Self.number("\(root)/\($0)/thermal_throttle/package_throttle_count") }
        if !counts.isEmpty {
            let total = counts.reduce(0, +)
            result.throttling = throttleCount.map { total > $0 } ?? false
            throttleCount = total
        }
        return result
    }

    /// Bytes read and written by every whole disk, from /proc/diskstats (sectors of 512 bytes).
    private static func diskBytes() -> (read: Double, written: Double)? {
        let disks = Set(folder("/sys/block").filter { name in
            !["loop", "ram", "zram", "dm-", "md", "sr", "fd"].contains { name.hasPrefix($0) }
        })
        guard !disks.isEmpty, let table = text("/proc/diskstats") else { return nil }
        var read = 0.0, written = 0.0
        for line in table.split(separator: "\n") {
            let fields = line.split(separator: " ")
            guard fields.count > 9, disks.contains(String(fields[2])),
                  let sectorsRead = Double(fields[5]), let sectorsWritten = Double(fields[9]) else { continue }
            read += sectorsRead * 512
            written += sectorsWritten * 512
        }
        return (read, written)
    }

    /// Bytes received and sent by every interface but loopback and the bridges of containers and VMs, which
    /// would count the same traffic twice.
    private static func networkBytes() -> (received: Double, sent: Double)? {
        guard let table = text("/proc/net/dev") else { return nil }
        var received = 0.0, sent = 0.0
        for line in table.split(separator: "\n").dropFirst(2) {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let name = parts[0].trimmingCharacters(in: .whitespaces)
            guard name != "lo", !["veth", "docker", "br-", "virbr", "vnet", "cni", "flannel"].contains(where: { name.hasPrefix($0) }) else { continue }
            let fields = parts[1].split(separator: " ").compactMap { Double($0) }
            guard fields.count >= 9 else { continue }
            received += fields[0]
            sent += fields[8]
        }
        return (received, sent)
    }
    #endif
}

#if os(macOS)
/// The chip's temperature sensors, read through the HID event system as Activity Monitor-style tools do. The
/// functions have no public header, so they are looked up by name; where any is missing nothing is read.
final class TemperatureSensors: @unchecked Sendable {
    static let shared = TemperatureSensors()

    private typealias Create = @convention(c) (UnsafeRawPointer?) -> UnsafeRawPointer?
    private typealias SetMatching = @convention(c) (UnsafeRawPointer?, UnsafeRawPointer?) -> Int32
    private typealias CopyServices = @convention(c) (UnsafeRawPointer?) -> UnsafeRawPointer?
    private typealias CopyProperty = @convention(c) (UnsafeRawPointer?, UnsafeRawPointer?) -> UnsafeRawPointer?
    private typealias CopyEvent = @convention(c) (UnsafeRawPointer?, Int64, Int32, Int64) -> UnsafeRawPointer?
    private typealias FloatValue = @convention(c) (UnsafeRawPointer?, Int32) -> Double

    private struct Source {
        let client: UnsafeRawPointer
        let copyServices: CopyServices
        let copyProperty: CopyProperty
        let copyEvent: CopyEvent
        let floatValue: FloatValue
    }

    private let lock = NSLock()
    private var source: Source?
    private var tried = false
    /// The HID event type and field of a temperature.
    private static let temperatureType: Int64 = 15
    private static let temperatureField: Int32 = 15 << 16

    private static func makeSource() -> Source? {
        guard let library = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW) else { return nil }
        func symbol<T>(_ name: String, _ type: T.Type) -> T? {
            guard let address = dlsym(library, name) else { return nil }
            return unsafeBitCast(address, to: type)
        }
        guard let create = symbol("IOHIDEventSystemClientCreate", Create.self),
              let setMatching = symbol("IOHIDEventSystemClientSetMatching", SetMatching.self),
              let copyServices = symbol("IOHIDEventSystemClientCopyServices", CopyServices.self),
              let copyProperty = symbol("IOHIDServiceClientCopyProperty", CopyProperty.self),
              let copyEvent = symbol("IOHIDServiceClientCopyEvent", CopyEvent.self),
              let floatValue = symbol("IOHIDEventGetFloatValue", FloatValue.self),
              let client = create(nil) else { return nil }
        // The vendor page's temperature sensors.
        let matching = ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as NSDictionary
        _ = withExtendedLifetime(matching) { setMatching(client, UnsafeRawPointer(Unmanaged.passUnretained(matching).toOpaque())) }
        return Source(client: client, copyServices: copyServices, copyProperty: copyProperty, copyEvent: copyEvent, floatValue: floatValue)
    }

    /// The sensors worth reading, kept between reads: listing every service and asking each for its name took
    /// most of the time of a read. Listed again every few minutes, in case one comes or goes.
    private var sensors: [(service: AnyObject, gpu: Bool)] = []
    private var listed = Date.distantPast
    /// The last answer and when: the temperature moves slowly, and asking every sensor at every two-second
    /// sample cost the service several percent of a core.
    private var last: (cpu: Double?, gpu: Double?, at: Date)?
    static let readEvery: TimeInterval = 10
    static let listEvery: TimeInterval = 300

    /// The hottest processor sensor (the performance and efficiency clusters, or the die) and the hottest graphics
    /// sensor, read at most every `readEvery` seconds.
    func read(now: Date = Date()) -> (cpu: Double?, gpu: Double?) {
        lock.lock()
        defer { lock.unlock() }
        if let last, now.timeIntervalSince(last.at) >= 0, now.timeIntervalSince(last.at) < Self.readEvery { return (last.cpu, last.gpu) }
        if !tried {
            tried = true
            source = Self.makeSource()
        }
        guard let source else { return (nil, nil) }
        if sensors.isEmpty || now.timeIntervalSince(listed) >= Self.listEvery || now < listed {
            listed = now
            sensors = []
            if let list = source.copyServices(source.client) {
                let services = Unmanaged<NSArray>.fromOpaque(list).takeRetainedValue()
                let productKey = "Product" as NSString
                for service in services {
                    let item = UnsafeRawPointer(Unmanaged.passUnretained(service as AnyObject).toOpaque())
                    guard let named = withExtendedLifetime(productKey, { source.copyProperty(item, UnsafeRawPointer(Unmanaged.passUnretained(productKey).toOpaque())) }) else { continue }
                    let name = (Unmanaged<AnyObject>.fromOpaque(named).takeRetainedValue() as? String) ?? ""
                    if name.contains("GPU") {
                        sensors.append((service as AnyObject, true))
                    } else if name.contains("ACC") || name.contains("tdie") || name.contains("CPU") {
                        sensors.append((service as AnyObject, false))
                    }
                }
            }
        }
        var cpu: Double?, gpu: Double?
        for sensor in sensors {
            let item = UnsafeRawPointer(Unmanaged.passUnretained(sensor.service).toOpaque())
            guard let made = source.copyEvent(item, Self.temperatureType, 0, 0) else { continue }
            let event = Unmanaged<AnyObject>.fromOpaque(made).takeRetainedValue()
            let value = withExtendedLifetime(event) { source.floatValue(made, Self.temperatureField) }
            guard value > 0, value < 150 else { continue }
            if sensor.gpu { gpu = max(gpu ?? 0, value) } else { cpu = max(cpu ?? 0, value) }
        }
        last = (cpu, gpu, now)
        return (cpu, gpu)
    }
}
#endif
