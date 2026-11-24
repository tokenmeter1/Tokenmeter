import Foundation

/// Reading what Windows' own commands print. Plain text work, so it is built and checked on every system.
enum WindowsText {
    struct ProcessRow: Equatable {
        var pid: Int32
        var name: String
        var memoryGB: Double
    }

    /// One row of `tasklist /FO CSV /NH`: "llama-server.exe","1234","Console","1","1,234,567 K".
    static func processRow(_ line: Substring) -> ProcessRow? {
        var fields: [String] = []
        var field = ""
        var quoted = false
        for character in line {
            if character == "\"" {
                quoted.toggle()
            } else if character == ",", !quoted {
                fields.append(field)
                field = ""
            } else {
                field.append(character)
            }
        }
        fields.append(field)
        guard fields.count >= 5, let pid = Int32(fields[1]) else { return nil }
        var name = fields[0]
        if name.lowercased().hasSuffix(".exe") { name = String(name.dropLast(4)) }
        // The memory is written with the separators of the user's language: only its digits count.
        let kilobytes = Double(fields[4].filter { $0.isNumber }) ?? 0
        return ProcessRow(pid: pid, name: name, memoryGB: kilobytes / 1_048_576)
    }

    struct ListenRow: Equatable {
        var address: String
        var port: Int
        var pid: Int32
    }

    /// The listening rows of `netstat -ano -p TCP` (and TCPv6): "  TCP    0.0.0.0:7733    0.0.0.0:0    LISTENING    1234".
    /// The state's word is in the user's language on some systems, so a row counts as listening when its far
    /// end is port 0.
    static func listenRows(netstat text: String) -> [ListenRow] {
        var rows: [ListenRow] = []
        for line in text.split(whereSeparator: { $0.isNewline }) {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count >= 5, fields[0] == "TCP", fields[2].hasSuffix(":0"), let pid = Int32(fields[fields.count - 1]),
                  let colon = fields[1].lastIndex(of: ":"), let port = Int(fields[1][fields[1].index(after: colon)...]) else { continue }
            rows.append(ListenRow(address: String(fields[1][..<colon]), port: port, pid: pid))
        }
        return rows
    }

    static func isLoopback(_ address: String) -> Bool {
        address.hasPrefix("127.") || address == "[::1]" || address.hasPrefix("[::ffff:127.")
    }
}

#if os(Windows)

/// What the Linux service reads from /proc and /sys, answered on Windows. The rest of the service asks
/// `LinuxSystem` wherever it isn't on a Mac, so the Windows service answers under the same name: memory, the
/// processes and the ports they listen on, and what can't be told here says so by being empty.
///
/// Processes and ports come from Windows' own commands (`tasklist`, `netstat`), each asked at most every five
/// seconds whoever wants to know; memory and processor time come from the system calls in `WindowsCalls`.
/// Nothing here needs administrator rights.
enum LinuxSystem {
    private static let lock = NSLock()

    /// A Windows command under System32, such as `tasklist.exe`.
    static func command(_ name: String) -> String {
        let root = ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows"
        return root + "\\System32\\" + name
    }

    /// What a command prints, or nil when it can't be run or fails.
    static func output(_ name: String, _ arguments: [String], timeout: TimeInterval = 6) -> String? {
        guard let answer = try? Kapitsa.runSync(command(name), arguments, timeout: timeout), answer.code == 0 else { return nil }
        return answer.output
    }

    // MARK: Memory

    static func availableGB() -> Double? { WindowsCalls.memory().map { $0.availableGB } }

    /// The page file in use, in GiB: what is committed beyond physical memory can't be told apart cheaply, so
    /// this is the page file's own use as Windows counts it.
    static func swapUsedGB() -> Double { WindowsCalls.memory()?.pageFileUsedGB ?? 0 }

    /// 1 normal, 2 warning, 4 critical, from the share of memory in use (Windows has no pressure figure).
    static func pressure() -> Int {
        guard let memory = WindowsCalls.memory() else { return 1 }
        return memory.loadPercent >= 95 ? 4 : memory.loadPercent >= 88 ? 2 : 1
    }

    // MARK: Processes

    typealias ProcessRow = WindowsText.ProcessRow
    typealias ListenRow = WindowsText.ListenRow

    private static var processTable: (rows: [Int32: ProcessRow], at: Date)?

    static func processRows() -> [Int32: ProcessRow] {
        lock.lock()
        if let table = processTable, Date().timeIntervalSince(table.at) < 5 {
            lock.unlock()
            return table.rows
        }
        lock.unlock()
        var rows: [Int32: ProcessRow] = [:]
        for line in (output("tasklist.exe", ["/FO", "CSV", "/NH"]) ?? "").split(whereSeparator: { $0.isNewline }) {
            if let row = WindowsText.processRow(line) { rows[row.pid] = row }
        }
        lock.lock()
        processTable = (rows, Date())
        lock.unlock()
        return rows
    }

    static func allPIDs() -> [Int32] { processRows().keys.sorted() }
    static func name(of pid: Int32) -> String { processRows()[pid]?.name ?? "" }
    static func processes(named name: String) -> [Int32] {
        let wanted = name.lowercased()
        return processRows().values.filter { $0.name.lowercased() == wanted }.map(\.pid).sorted()
    }

    /// Windows doesn't say which files another process holds open without a driver or administrator rights.
    static func openPaths(_ pid: Int32) -> [String] { [] }
    static func startTime(of pid: Int32) -> Date? { nil }

    /// "llama-server · PID 123 · RAM 20.1 GiB": a process's processor time isn't in `tasklist`.
    static func usage(_ pid: Int32) -> String {
        guard let row = processRows()[pid] else { return "" }
        return "\(row.name.isEmpty ? "process" : row.name) · PID \(pid) · RAM \(String(format: "%.1f", row.memoryGB)) GiB"
    }

    /// A process's memory in GiB; its share of the processor isn't known here, so it is 0.
    static func stats(_ pid: Int32) -> (cpu: Double, memoryGB: Double)? {
        processRows()[pid].map { (0, $0.memoryGB) }
    }

    // MARK: Ports

    private static var listenTable: (rows: [ListenRow], at: Date)?

    static func listenRows() -> [ListenRow] {
        lock.lock()
        if let table = listenTable, Date().timeIntervalSince(table.at) < 5 {
            lock.unlock()
            return table.rows
        }
        lock.unlock()
        var rows = WindowsText.listenRows(netstat: output("netstat.exe", ["-ano", "-p", "TCP"]) ?? "")
        rows += WindowsText.listenRows(netstat: output("netstat.exe", ["-ano", "-p", "TCPv6"]) ?? "")
        lock.lock()
        listenTable = (rows, Date())
        lock.unlock()
        return rows
    }

    static func listeningPorts() -> Set<Int> { Set(listenRows().map(\.port)) }

    /// The ports listened on only on a loopback address, so nothing off this machine can reach them.
    static func loopbackOnlyPorts() -> Set<Int> {
        var only: [Int: Bool] = [:]
        for row in listenRows() { only[row.port] = (only[row.port] ?? true) && WindowsText.isLoopback(row.address) }
        return Set(only.filter { $0.value }.keys)
    }

    /// Each listening port with the process that holds it: every user's, as `netstat` tells them all.
    static func listeners() -> [Int: Int32] {
        var found: [Int: Int32] = [:]
        for row in listenRows() where row.pid > 0 { found[row.port] = row.pid }
        return found
    }

    // MARK: The machine

    /// The shortcut `Windows/install.ps1` puts in this user's Startup folder where it can't make a scheduled task.
    static var startupShortcut: String {
        (ProcessInfo.processInfo.environment["APPDATA"] ?? "") + "\\Microsoft\\Windows\\Start Menu\\Programs\\Startup\\Tokenmeter.lnk"
    }

    /// Whether the service starts when this user logs in: the scheduled task `Windows/install.ps1` makes, or
    /// its shortcut in the Startup folder.
    static func startsAtLogin() -> Bool {
        if FileManager.default.fileExists(atPath: startupShortcut) { return true }
        return (try? Kapitsa.runSync(command("schtasks.exe"), ["/Query", "/TN", "Tokenmeter"], timeout: 6))?.code == 0
    }

    /// The processor's energy counters need a driver on Windows: there are none to read.
    static func cpuEnergy() -> [String: (joules: Double, wrap: Double)] { [:] }

    /// "AMD Ryzen 9 7950X 16-Core Processor", from the registry, read once.
    static let cpuName: String = {
        let key = "HKLM\\HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0"
        for line in (output("reg.exe", ["query", key, "/v", "ProcessorNameString"]) ?? "").split(whereSeparator: { $0.isNewline }) {
            guard let range = line.range(of: "REG_SZ") else { continue }
            let name = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { return name }
        }
        return ProcessInfo.processInfo.environment["PROCESSOR_IDENTIFIER"] ?? "This computer"
    }()
}
#endif
