#if os(Linux)
import Foundation
import Glibc

/// What the Mac build reads from Mach, IOKit, lsof and ps, read on Linux from /proc and /sys. Everything here
/// works without elevated rights; a process owned by another user is simply not seen.
enum LinuxSystem {
    private static func text(_ path: String) -> String? { SystemFile.text(path) }

    // MARK: Memory

    /// /proc/meminfo, in kB by field name ("MemTotal", "MemAvailable", "SwapFree"…).
    /// Read at most twice a second: one sample asks for it half a dozen times (available memory, swap, the
    /// machine's card, each engine's share).
    static func meminfo() -> [String: Double] {
        lock.lock()
        if let memory, Date().timeIntervalSince(memory.read) < 0.5 {
            defer { lock.unlock() }
            return memory.fields
        }
        lock.unlock()
        var fields: [String: Double] = [:]
        for line in (text("/proc/meminfo") ?? "").split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, let value = Double(parts[1].split(separator: " ").first ?? "") else { continue }
            fields[String(parts[0])] = value
        }
        lock.lock()
        memory = (fields, Date())
        lock.unlock()
        return fields
    }
    private static var memory: (fields: [String: Double], read: Date)?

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
    /// The last table, when it was read, and the listening sockets (inode to port) it was worked out for and when.
    private static var listening: (table: [Int: Int32], read: Date)?
    private static var walked: (sockets: [String: Int], at: Date)?
    /// Each process's CPU time at the last `usage` call, to turn the total into a current percentage.
    private static var cpu: [Int32: (seconds: Double, at: Date)] = [:]

    /// The listening TCP sockets by inode, with their ports, from the kernel's tables: every user's, at the
    /// cost of two small reads.
    private static func listeningSockets() -> [String: Int] {
        var ports: [String: Int] = [:]
        for table in ["/proc/net/tcp", "/proc/net/tcp6"] {
            for row in listenRows(SystemFile.data(table) ?? Data()) { ports[row.inode] = row.port }
        }
        return ports
    }

    /// The listening rows of a /proc/net/tcp(6) table: the local address (hex), the port and the socket's inode.
    /// "sl local_address rem_address st … uid timeout inode"; state 0A is LISTEN, the port is hex. Read from the
    /// bytes, and a row only split up when it is a listening one: the table also holds every connection still
    /// closing (the service's own polls leave hundreds), and splitting each into strings once a second took more
    /// than a third of the service's time.
    nonisolated static func listenRows(_ data: Data) -> [(address: String, port: Int, inode: String)] {
        var rows: [(address: String, port: Int, inode: String)] = []
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            let count = bytes.count
            var start = 0
            // The header line goes first.
            while start < count, bytes[start] != 10 { start += 1 }
            start += 1
            while start < count {
                var end = start
                while end < count, bytes[end] != 10 { end += 1 }
                // The fields' places in this line, up to the inode (field 9).
                var fields: [(Int, Int)] = []
                var index = start
                while index < end, fields.count < 10 {
                    while index < end, bytes[index] == 32 { index += 1 }
                    let from = index
                    while index < end, bytes[index] != 32 { index += 1 }
                    if index > from { fields.append((from, index)) }
                    // The state is the fourth field: anything but LISTEN is left at once.
                    if fields.count == 4 {
                        let (a, b) = fields[3]
                        if b - a != 2 || bytes[a] != 48 || bytes[a + 1] != 65 { break }
                    }
                }
                if fields.count >= 10 {
                    let (a, b) = fields[1]
                    var colon = b - 1
                    while colon > a, bytes[colon] != 58 { colon -= 1 }
                    let text = { (from: Int, to: Int) in String(decoding: UnsafeBufferPointer(rebasing: bytes[from..<to]), as: UTF8.self) }
                    if colon > a, let port = Int(text(colon + 1, b), radix: 16), port > 0 {
                        rows.append((text(a, colon), port, text(fields[9].0, fields[9].1)))
                    }
                }
                start = end + 1
            }
        }
        return rows
    }

    /// Whether the service starts when this user logs in: its systemd user unit is enabled (Linux/install.sh and
    /// the Flatpak's setup install one), or there is an autostart entry for it, which the window writes where
    /// there is no systemd (see Linux/flatpak/window/service.cpp).
    static func startsAtLogin(environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        let home = environment["HOME"] ?? NSHomeDirectory()
        let config = environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? home + "/.config"
        for wants in ["default.target.wants", "graphical-session.target.wants"] {
            let link = config + "/systemd/user/" + wants + "/tokenmeter.service"
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: link)) != nil || FileManager.default.fileExists(atPath: link) { return true }
        }
        guard let entry = try? String(contentsOfFile: config + "/autostart/tokenmeter-service.desktop", encoding: .utf8) else { return false }
        return !entry.contains("Hidden=true")
    }

    /// The TCP ports listened on only on a loopback address (127.x.x.x, ::1, ::ffff:127.x.x.x), so that a Docker
    /// container, a VM or another machine can't reach them. A port also listened on another address, or on all of
    /// them, isn't one.
    static func loopbackOnlyPorts() -> Set<Int> {
        var loopback = Set<Int>(), open = Set<Int>()
        for table in ["/proc/net/tcp", "/proc/net/tcp6"] {
            for row in listenRows(SystemFile.data(table) ?? Data()) {
                if isLoopback(row.address) { loopback.insert(row.port) } else { open.insert(row.port) }
            }
        }
        return loopback.subtracting(open)
    }

    /// Whether a /proc/net/tcp(6) address is a loopback one. The IPv4 address is four bytes in the machine's
    /// order (little-endian: 127.0.0.1 is 0100007F); IPv6 is four such words.
    static func isLoopback(_ hex: String) -> Bool {
        if hex.count == 8 { return hex.uppercased().hasSuffix("7F") }
        guard hex.count == 32 else { return false }
        let upper = hex.uppercased()
        if upper == "00000000000000000000000001000000" { return true }
        // ::ffff:127.x.x.x
        return upper.hasPrefix("0000000000000000FFFF0000") && upper.hasSuffix("7F")
    }

    private static var ports: (set: Set<Int>, read: Date)?

    /// Every TCP port something on this machine listens on, whoever runs it. Read at most once a second, since
    /// every engine asks before it looks for its server.
    static func listeningPorts() -> Set<Int> {
        lock.lock()
        if let ports, abs(Date().timeIntervalSince(ports.read)) < 1 {
            defer { lock.unlock() }
            return ports.set
        }
        lock.unlock()
        let set = Set(listeningSockets().values)
        lock.lock()
        ports = (set, Date())
        lock.unlock()
        return set
    }

    /// Every TCP port a process of this user listens on, with the process. Read at most once a second, since
    /// several engines ask in the same poll.
    static func listeners() -> [Int: Int32] {
        lock.lock()
        if let listening, Date().timeIntervalSince(listening.read) < 1 {
            defer { lock.unlock() }
            return listening.table
        }
        lock.unlock()
        let ports = listeningSockets()
        // The same sockets as last time, and their processes still there: the same answer, without looking through
        // every process's open files again. Looked through anew once a minute all the same.
        lock.lock()
        if let walked, let listening, walked.sockets == ports, Date().timeIntervalSince(walked.at) < 60,
           listening.table.values.allSatisfy({ FileManager.default.fileExists(atPath: "/proc/\($0)") }) {
            self.listening = (listening.table, Date())
            defer { lock.unlock() }
            return listening.table
        }
        lock.unlock()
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
        walked = (ports, Date())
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
            // "VmRSS:<tab>   39000 kB": the tab stays with the number unless it is split off too.
            rssKB = Double(line.dropFirst(6).split(whereSeparator: { $0 == " " || $0 == "\t" }).first ?? "") ?? 0
        }
        return (percent, rssKB / 1_048_576)
    }

    // MARK: CPU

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

    /// "AMD Ryzen 9 7950X 16-Core Processor", from /proc/cpuinfo, read once. Arm processors name no model there,
    /// so theirs is put together from their cores ("10 × Cortex-X925 + 10 × Cortex-A725" on a DGX Spark).
    static let cpuName: String = cpuName(cpuinfo: text("/proc/cpuinfo") ?? "") ?? "This computer"

    static func cpuName(cpuinfo: String) -> String? {
        func value(_ line: Substring) -> String? {
            line.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) }
        }
        var implementer: String?
        var parts: [String] = []
        for line in cpuinfo.split(separator: "\n") {
            let key = line.split(separator: ":", maxSplits: 1).first?.trimmingCharacters(in: .whitespaces) ?? ""
            switch key {
            case "model name": if let name = value(line), !name.isEmpty { return name }
            case "CPU implementer": implementer = value(line)?.lowercased()
            case "CPU part": if let part = value(line)?.lowercased() { parts.append("\(implementer ?? ""):\(part)") }
            default: break
            }
        }
        guard !parts.isEmpty else { return nil }
        // Each kind of core and how many, in the order /proc/cpuinfo first lists them.
        var counts: [(name: String, count: Int)] = []
        for part in parts {
            let name = armCores[part] ?? "Arm core \(part.split(separator: ":").last ?? "")"
            if let index = counts.firstIndex(where: { $0.name == name }) { counts[index].count += 1 } else { counts.append((name, 1)) }
        }
        return counts.map { $0.count == 1 ? $0.name : "\($0.count) × \($0.name)" }.joined(separator: " + ")
    }

    /// Arm core names by "implementer:part", as in /proc/cpuinfo (the table lscpu keeps, for the cores found in
    /// machines that serve models).
    private static let armCores: [String: String] = [
        "0x41:0xd0c": "Neoverse-N1", "0x41:0xd40": "Neoverse-V1", "0x41:0xd49": "Neoverse-N2", "0x41:0xd4f": "Neoverse-V2",
        "0x41:0xd84": "Neoverse-V3", "0x41:0xd8e": "Neoverse-N3",
        "0x41:0xd08": "Cortex-A72", "0x41:0xd0b": "Cortex-A76", "0x41:0xd41": "Cortex-A78", "0x41:0xd44": "Cortex-X1",
        "0x41:0xd46": "Cortex-A510", "0x41:0xd47": "Cortex-A710", "0x41:0xd48": "Cortex-X2", "0x41:0xd4d": "Cortex-A715",
        "0x41:0xd4e": "Cortex-X3", "0x41:0xd80": "Cortex-A520", "0x41:0xd81": "Cortex-A720", "0x41:0xd82": "Cortex-X4",
        "0x41:0xd85": "Cortex-X925", "0x41:0xd87": "Cortex-A725",
        "0xc0:0xac3": "Ampere-1", "0xc0:0xac4": "Ampere-1a",
    ]
}
#endif
