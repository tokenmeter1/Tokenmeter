#if os(Linux)
import Foundation
import Glibc

/// More of what Linux says about a machine that bears on inference, all of it readable without root: paging,
/// the processor's clocks and what picks them, each disk, the fans, and the counts of errors the hardware keeps.
/// Rates are worked out between two reads, so the first read after a start has none.
///
/// For tests, `TOKENMETER_HW_ROOT` puts a folder in front of /sys and /proc, as it does for the graphics cards.
final class LinuxExtras: @unchecked Sendable {
    private let root: String
    private let pageBytes = Double(sysconf(Int32(_SC_PAGESIZE)))

    init(root: String = ProcessInfo.processInfo.environment["TOKENMETER_HW_ROOT"] ?? "") {
        self.root = root
    }

    // MARK: Paging

    private var paging: (swapIn: Double, swapOut: Double, faults: Double, at: Date)?

    /// Fills in the swap traffic, the hard page faults and the stalls.
    func paging(into memory: inout MachineStats.Memory, now: Date) {
        var counts: [Substring: Double] = [:]
        for line in (text("/proc/vmstat") ?? "").split(separator: "\n") {
            let fields = line.split(separator: " ")
            if fields.count == 2, ["pswpin", "pswpout", "pgmajfault"].contains(fields[0]), let value = Double(fields[1]) { counts[fields[0]] = value }
        }
        if let swapIn = counts["pswpin"], let swapOut = counts["pswpout"], let faults = counts["pgmajfault"] {
            if let before = paging, now.timeIntervalSince(before.at) > 0.2, swapIn >= before.swapIn, swapOut >= before.swapOut, faults >= before.faults {
                let seconds = now.timeIntervalSince(before.at)
                memory.swapInMBs = (swapIn - before.swapIn) * pageBytes / seconds / 1_000_000
                memory.swapOutMBs = (swapOut - before.swapOut) * pageBytes / seconds / 1_000_000
                memory.majorFaults = (faults - before.faults) / seconds
            }
            paging = (swapIn, swapOut, faults, now)
        }
        memory.stallMemory = Self.stall(text("/proc/pressure/memory"))
        memory.stallCPU = Self.stall(text("/proc/pressure/cpu"))
        memory.stallDisk = Self.stall(text("/proc/pressure/io"))
    }

    /// "some avg10=1.23 avg60=…": the share of the last ten seconds some task was held up.
    static func stall(_ text: String?) -> Double? {
        guard let line = text?.split(separator: "\n").first(where: { $0.hasPrefix("some ") }) else { return nil }
        return line.split(separator: " ").first { $0.hasPrefix("avg10=") }.flatMap { Double($0.dropFirst(6)) }
    }

    // MARK: The processor's clocks

    private var policy: (driver: String?, governor: String?, preference: String?, maxMHz: Double?, at: Date)?

    /// Fills in each core's clock, the fastest it may run, and what picks the clock. `count` is how many cores
    /// the load was read for, so the two lists line up.
    func clocks(into cpu: inout MachineStats.CPU, count: Int, now: Date) {
        let base = "\(root)/sys/devices/system/cpu"
        var speeds: [Double] = []
        for core in 0..<count {
            guard let khz = number("\(base)/cpu\(core)/cpufreq/scaling_cur_freq", rooted: false) else { break }
            speeds.append(khz / 1000)
        }
        if speeds.count == count, count > 0 {
            cpu.coreMHz = speeds
            cpu.mhz = speeds.reduce(0, +) / Double(count)
        }
        // What picks the clock changes rarely: looked at every half minute.
        if policy == nil || now.timeIntervalSince(policy!.at) >= 30 {
            let first = "\(base)/cpu0/cpufreq"
            var most: Double?
            for core in 0..<count {
                guard let khz = number("\(base)/cpu\(core)/cpufreq/cpuinfo_max_freq", rooted: false) else { break }
                most = max(most ?? 0, khz / 1000)
            }
            policy = (value("\(first)/scaling_driver", rooted: false), value("\(first)/scaling_governor", rooted: false),
                      value("\(first)/energy_performance_preference", rooted: false), most, now)
        }
        cpu.driver = policy?.driver
        cpu.governor = policy?.governor
        cpu.preference = policy?.preference
        cpu.maxMHz = policy?.maxMHz
    }

    // MARK: Fans

    private var fanFiles: (files: [(name: String, path: String)], at: Date)?

    /// The fans the motherboard's sensor chips report. A graphics card's own fan is shown with the card.
    func fans(now: Date) -> [MachineStats.Thermals.Fan]? {
        if fanFiles == nil || now.timeIntervalSince(fanFiles!.at) >= 60 {
            var files: [(name: String, path: String)] = []
            let hwmon = "\(root)/sys/class/hwmon"
            for sensor in folder(hwmon) {
                let chip = value("\(hwmon)/\(sensor)/name", rooted: false) ?? sensor
                if ["amdgpu", "nouveau", "i915", "xe", "nvme", "drivetemp"].contains(chip) { continue }
                let inputs = folder("\(hwmon)/\(sensor)").filter { $0.hasPrefix("fan") && $0.hasSuffix("_input") }
                for input in inputs {
                    let index = input.dropFirst(3).dropLast(6)
                    let label = value("\(hwmon)/\(sensor)/fan\(index)_label", rooted: false)
                    files.append((label ?? (inputs.count > 1 ? "\(chip) fan \(index)" : "\(chip) fan"), "\(hwmon)/\(sensor)/\(input)"))
                }
            }
            fanFiles = (Array(files.prefix(16)), now)
        }
        // A header with nothing plugged in reads 0: left out, as is a reading no fan turns at.
        let fans = (fanFiles?.files ?? []).compactMap { file -> MachineStats.Thermals.Fan? in
            guard let rpm = number(file.path, rooted: false), rpm > 0, rpm < 30_000 else { return nil }
            return MachineStats.Thermals.Fan(name: file.name, rpm: rpm)
        }
        return fans.isEmpty ? nil : fans
    }

    // MARK: Disks

    private struct DriveFacts {
        var model: String?
        var sizeGB: Double?
        /// The files with its temperature and the temperature that is too hot for it, in millidegrees.
        var temperature: String?
        var hot: String?
    }
    private var driveFacts: [String: DriveFacts] = [:]
    private var driveCounts: (counts: [String: (read: Double, written: Double, busy: Double)], at: Date)?
    private var homeDrive: String??

    /// Each whole disk: what it reads and writes, how busy it is and how warm.
    func drives(home: String, now: Date) -> [MachineStats.Disk.Drive]? {
        let names = folder("\(root)/sys/block").filter { name in !["loop", "ram", "zram", "dm-", "md", "sr", "fd", "nbd"].contains { name.hasPrefix($0) } }
        guard !names.isEmpty, let table = text("/proc/diskstats") else { return nil }
        // "major minor name reads merged sectors ms writes merged sectors ms in-flight io-ms weighted-ms".
        var counts: [String: (read: Double, written: Double, busy: Double)] = [:]
        for line in table.split(separator: "\n") {
            let fields = line.split(separator: " ")
            guard fields.count > 12, names.contains(String(fields[2])), let read = Double(fields[5]), let written = Double(fields[9]),
                  let busy = Double(fields[12]) else { continue }
            counts[String(fields[2])] = (read * 512, written * 512, busy)
        }
        if homeDrive == nil { homeDrive = .some(Self.drive(holding: home, mounts: text("/proc/self/mountinfo") ?? "", root: root)) }
        let seconds = driveCounts.map { now.timeIntervalSince($0.at) } ?? 0
        var drives: [MachineStats.Disk.Drive] = []
        for name in names.sorted() {
            guard let count = counts[name] else { continue }
            if driveFacts[name] == nil { driveFacts[name] = facts(of: name) }
            let facts = driveFacts[name]!
            // Boot sticks and other slivers under a gigabyte are left out, unless one holds the home folder.
            if let size = facts.sizeGB, size < 1, name != homeDrive.flatMap({ $0 }) { continue }
            var drive = MachineStats.Disk.Drive(name: name, model: facts.model, sizeGB: facts.sizeGB, home: name == homeDrive.flatMap { $0 })
            if let before = driveCounts?.counts[name], seconds > 0.2, count.read >= before.read, count.written >= before.written, count.busy >= before.busy {
                drive.readMBs = (count.read - before.read) / seconds / 1_000_000
                drive.writeMBs = (count.written - before.written) / seconds / 1_000_000
                drive.busyPercent = min(100, (count.busy - before.busy) / (seconds * 1000) * 100)
            }
            drive.temperature = facts.temperature.flatMap { number($0, rooted: false) }.map { $0 / 1000 }.flatMap { $0 > 0 && $0 < 150 ? $0 : nil }
            drive.hotAt = facts.hot.flatMap { number($0, rooted: false) }.map { $0 / 1000 }.flatMap { $0 > 0 && $0 < 150 ? $0 : nil }
            drives.append(drive)
        }
        driveCounts = (counts, now)
        return drives.isEmpty ? nil : Array(drives.prefix(12))
    }

    /// What doesn't change about a disk: its model, its size, and where its temperature is. An NVMe disk's sensor
    /// hangs off its controller (the kernel's own nvme hwmon), a SATA disk's off the disk (the drivetemp module).
    private func facts(of name: String) -> DriveFacts {
        let block = "\(root)/sys/block/\(name)"
        var facts = DriveFacts()
        facts.model = value("\(block)/device/model", rooted: false)
        facts.sizeGB = number("\(block)/size", rooted: false).map { $0 * 512 / 1_000_000_000 }
        for place in ["\(block)/device", "\(block)/device/device", "\(block)/device/hwmon"] {
            for sensor in folder(place) where sensor.hasPrefix("hwmon") {
                let hwmon = "\(place)/\(sensor)"
                guard FileManager.default.fileExists(atPath: "\(hwmon)/temp1_input") else { continue }
                facts.temperature = "\(hwmon)/temp1_input"
                // The warning temperature where the disk gives one, else the critical one.
                facts.hot = ["temp1_max", "temp1_crit"].map { "\(hwmon)/\($0)" }.first { FileManager.default.fileExists(atPath: $0) }
                return facts
            }
        }
        return facts
    }

    /// The whole disk that holds `path`: the mount it is on, from /proc/self/mountinfo, then from that mount's
    /// device up to its disk (a partition's parent; for an encrypted or LVM volume, the disk under it).
    static func drive(holding path: String, mounts: String, root: String) -> String? {
        var best: (mount: String, device: String)?
        for line in mounts.split(separator: "\n") {
            // "36 35 259:2 / /home rw,relatime shared:1 - ext4 /dev/nvme0n1p2 rw": the mount point is the fifth
            // field, the device the second after the dash.
            let parts = line.components(separatedBy: " - ")
            guard parts.count == 2 else { continue }
            let before = parts[0].split(separator: " "), after = parts[1].split(separator: " ")
            guard before.count > 4, after.count > 1 else { continue }
            let mount = String(before[4])
            guard path == mount || path.hasPrefix(mount.hasSuffix("/") ? mount : mount + "/") else { continue }
            if best == nil || mount.count >= best!.mount.count { best = (mount, String(after[1])) }
        }
        guard let device = best?.device, device.hasPrefix("/dev/") else { return nil }
        var name = (device as NSString).lastPathComponent
        if device.hasPrefix("/dev/mapper/"), let real = try? FileManager.default.destinationOfSymbolicLink(atPath: root + device) {
            name = (real as NSString).lastPathComponent
        }
        // Down through device-mapper layers to what they sit on, then from a partition to its disk.
        for _ in 0..<4 {
            guard name.hasPrefix("dm-") || name.hasPrefix("md"),
                  let under = ((try? FileManager.default.contentsOfDirectory(atPath: "\(root)/sys/block/\(name)/slaves")) ?? []).sorted().first else { break }
            name = under
        }
        let entry = "\(root)/sys/class/block/\(name)"
        if FileManager.default.fileExists(atPath: "\(entry)/partition"),
           let real = realpath(entry, nil).map({ pointer -> String in defer { free(pointer) }; return String(cString: pointer) }) {
            name = ((real as NSString).deletingLastPathComponent as NSString).lastPathComponent
        }
        return name.isEmpty ? nil : name
    }

    // MARK: Health

    private var counted: (health: MachineStats.Health, at: Date)?
    private var segments: [(sent: Double, again: Double, at: Date)] = []

    /// The error counts the hardware keeps, looked at every half minute, and the share of TCP segments sent again
    /// over about the last half minute. Nothing is sent to measure it: these are the kernel's own counts of the
    /// traffic that already flows.
    func health(now: Date) -> MachineStats.Health? {
        if counted == nil || now.timeIntervalSince(counted!.at) >= 30 {
            var health = MachineStats.Health()
            // Memory with ECC, counted by the kernel's EDAC drivers for each memory controller.
            let edac = "\(root)/sys/devices/system/edac/mc"
            for controller in folder(edac) where controller.hasPrefix("mc") {
                if let fixed = number("\(edac)/\(controller)/ce_count", rooted: false) { health.memoryCorrected = (health.memoryCorrected ?? 0) + Int(fixed) }
                if let bad = number("\(edac)/\(controller)/ue_count", rooted: false) { health.memoryUncorrected = (health.memoryUncorrected ?? 0) + Int(bad) }
            }
            // The graphics cards' PCIe links (Advanced Error Reporting), each card counted once.
            let drm = "\(root)/sys/class/drm"
            var seen = Set<String>()
            for card in folder(drm) where card.hasPrefix("card") && !card.contains("-") {
                let device = "\(drm)/\(card)/device"
                guard seen.insert((try? FileManager.default.destinationOfSymbolicLink(atPath: device)) ?? device).inserted else { continue }
                if let fixed = Self.total(text("\(device)/aer_dev_correctable", rooted: false)) { health.busCorrected = (health.busCorrected ?? 0) + fixed }
                for file in ["aer_dev_nonfatal", "aer_dev_fatal"] {
                    if let bad = Self.total(text("\(device)/\(file)", rooted: false)) { health.busUncorrected = (health.busUncorrected ?? 0) + bad }
                }
            }
            // The network cards, leaving out loopback and the bridges of containers and VMs.
            let net = "\(root)/sys/class/net"
            for card in folder(net) where card != "lo" && !["veth", "docker", "br-", "virbr", "vnet", "cni", "flannel"].contains(where: { card.hasPrefix($0) }) {
                let statistics = "\(net)/\(card)/statistics"
                for file in ["rx_errors", "tx_errors"] {
                    if let count = number("\(statistics)/\(file)", rooted: false) { health.networkErrors = (health.networkErrors ?? 0) + Int(count) }
                }
                for file in ["rx_dropped", "tx_dropped"] {
                    if let count = number("\(statistics)/\(file)", rooted: false) { health.networkDropped = (health.networkDropped ?? 0) + Int(count) }
                }
            }
            // Fast links: each port of each InfiniBand or RoCE card.
            let fast = "\(root)/sys/class/infiniband"
            for card in folder(fast) {
                for port in folder("\(fast)/\(card)/ports") {
                    for file in ["symbol_error", "port_rcv_errors", "link_downed"] {
                        if let count = number("\(fast)/\(card)/ports/\(port)/counters/\(file)", rooted: false) { health.linkErrors = (health.linkErrors ?? 0) + Int(count) }
                    }
                }
            }
            counted = (health, now)
        }
        var health = counted?.health ?? MachineStats.Health()
        if let tcp = Self.tcp(text("/proc/net/snmp")) {
            segments.append((tcp.sent, tcp.again, now))
            segments.removeAll { now.timeIntervalSince($0.at) > 40 }
            // Over the oldest reading kept, and only where enough was sent for a share to mean something.
            if let first = segments.first, let last = segments.last, now.timeIntervalSince(first.at) >= 5, last.sent - first.sent >= 200, last.again >= first.again {
                health.retransmitPercent = min(100, (last.again - first.again) / (last.sent - first.sent) * 100)
            }
        }
        return health.isEmpty ? nil : health
    }

    /// "TOTAL_ERR_COR 3" at the end of a PCIe error file.
    static func total(_ text: String?) -> Int? {
        guard let line = text?.split(separator: "\n").first(where: { $0.hasPrefix("TOTAL_ERR_") }) else { return nil }
        return line.split(separator: " ").last.flatMap { Int($0) }
    }

    /// Segments sent and sent again, from the two "Tcp:" lines of /proc/net/snmp (names, then numbers).
    static func tcp(_ text: String?) -> (sent: Double, again: Double)? {
        let lines = (text ?? "").split(separator: "\n").filter { $0.hasPrefix("Tcp:") }
        guard lines.count == 2 else { return nil }
        let names = lines[0].split(separator: " "), values = lines[1].split(separator: " ")
        guard names.count == values.count, let sent = names.firstIndex(of: "OutSegs"), let again = names.firstIndex(of: "RetransSegs"),
              let sentCount = Double(values[sent]), let againCount = Double(values[again]) else { return nil }
        return (sentCount, againCount)
    }

    // MARK: A process

    private var processCounts: [Int32: (read: Double?, faults: Double?, at: Date)] = [:]

    /// A server's process: memory of its own in swap, what it reads from disk, and its hard page faults.
    func process(_ pid: Int32, into row: inout MachineStats.Process, now: Date) {
        for line in (text("/proc/\(pid)/status") ?? "").split(separator: "\n") where line.hasPrefix("VmSwap:") {
            row.swapGB = (Double(line.dropFirst(7).split(whereSeparator: { $0 == " " || $0 == "\t" }).first ?? "") ?? 0) / 1_048_576
        }
        // Bytes it really fetched from storage ("read_bytes"; "rchar" would count what came from memory too).
        var read: Double?
        for line in (text("/proc/\(pid)/io") ?? "").split(separator: "\n") where line.hasPrefix("read_bytes:") {
            read = Double(line.dropFirst(11).trimmingCharacters(in: .whitespaces))
        }
        // Field 12 of /proc/<pid>/stat, counting from the state after the name: the ninth after it.
        var faults: Double?
        if let line = text("/proc/\(pid)/stat"), let close = line.lastIndex(of: ")") {
            let fields = line[line.index(after: close)...].split(separator: " ")
            if fields.count > 9 { faults = Double(fields[9]) }
        }
        if let before = processCounts[pid], now.timeIntervalSince(before.at) > 0.2 {
            let seconds = now.timeIntervalSince(before.at)
            if let read, let then = before.read, read >= then { row.readMBs = (read - then) / seconds / 1_000_000 }
            if let faults, let then = before.faults, faults >= then { row.majorFaults = (faults - then) / seconds }
        }
        processCounts[pid] = (read, faults, now)
        if processCounts.count > 64 { processCounts = processCounts.filter { now.timeIntervalSince($0.value.at) < 60 } }
    }

    // MARK: Files

    private func text(_ path: String, rooted: Bool = true) -> String? { SystemFile.text(rooted ? root + path : path) }
    private func value(_ path: String, rooted: Bool = true) -> String? {
        guard let text = text(path, rooted: rooted)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
    private func number(_ path: String, rooted: Bool = true) -> Double? { value(path, rooted: rooted).flatMap(Double.init) }
    private func folder(_ path: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted() }
}
#endif
