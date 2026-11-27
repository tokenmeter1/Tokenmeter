import Foundation

/// One completed request, from Kapitsa's per-request log summary (the rows of its Requests table).
struct RequestStat: Identifiable, Equatable, Codable {
    let id: Int
    var time = Date()
    var client = ""
    let prompt: Int
    let cached: Int
    let prefillMs: Double?
    let output: Int
    let decodeMs: Double
    let tokensPerSecond: Double
    let finish: String
    let draftYield: Double?
    // What only some engines say about a request (MTPLX lists them all), nil where they don't.
    /// Milliseconds from arrival to the first token, as the engine measures it (it can include a queue wait and
    /// cache restore the prompt time leaves out).
    var firstTokenMs: Double?
    /// Milliseconds from arrival to the last token.
    var totalMs: Double?
    /// Milliseconds the request waited in the engine's queue before it started.
    var queueMs: Double?
    /// Share of drafted tokens the main model accepted (speculative decoding), 0–1.
    var acceptance: Double?
    /// Tool calls the reply made.
    var toolCalls: Int?
    /// Messages in the conversation the request carried.
    var messages: Int?
    /// Tokens spent thinking before the answer.
    var thinkingTokens: Int?
    /// The engine's name for the conversation (its cache session), shortened.
    var session: String?
    /// Who paid for it: the key's name or fingerprint (see `SpendLedger`), and what the engine says it cost in
    /// dollars (LiteLLM's spend), where known.
    var key: String?
    var spent: Double?

    var promptSpeed: Double? {
        guard let prefillMs, prefillMs > 0 else { return nil }
        return Double(max(0, prompt - cached)) * 1000 / prefillMs
    }
    var cachePercent: Double { prompt > 0 ? Double(cached) / Double(prompt) * 100 : 0 }
}

/// Parses the lines Kapitsa writes to its log; mirrors kapitsa_metrics.py.
struct LogStats {
    var model = ""
    var context: Int?
    var decoding = ""
    var allocated = ""
    var budget = ""
    var drafter = ""
    /// The longest conversation that fits in Kapitsa's memory budget, and what each token of it costs.
    var usableContext: Int?
    var kvPerTokenKB: Int?
    /// Kapitsa's SSD prompt cache: its size cap, conversations restored at load, and whether the disk is too full.
    var promptCacheLimit: String?
    var promptCacheRestored = 0
    var promptCacheNoRoom = false
    var lastLine = ""

    /// The context a conversation can actually use: Kapitsa's fit, else the configured context.
    var effectiveContext: Int? { usableContext.map { min($0, context ?? $0) } ?? context }
    var requests: [RequestStat] = []
    /// Request IDs keep counting after old rows drop off the 50-row history.
    private var nextID = 1
    var outputTokens = 0
    /// Prompt tokens of every finished request this run, and how many of them came from the prompt cache.
    var promptTokens = 0
    var cachedTokens = 0
    var decodeTokens = 0
    var decodeMs = 0.0

    var meanSpeed: Double? { decodeMs > 0 ? Double(decodeTokens) * 1000 / decodeMs : nil }
    /// Share of prompt tokens served from the prompt cache this run.
    var cacheHitRate: Double? { promptTokens > 0 ? Double(cachedTokens) / Double(promptTokens) : nil }
    /// Requests finished this run, counting those that dropped off the 50-row history.
    var finishedRequests: Int { nextID - 1 }

    private static func regex(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern) }
    private static let request = regex(#"\[kapitsa\] (?:chat|messages|responses): prompt (\d+) \(cached (\d+)\) in ([\d.]+|[-–]) ms.*?, (\d+) tokens in ([\d.]+) ms \(([\d.]+) tok/s\), ([^,]+)"#)
    private static let engine = regex(#"engine ready: ([^,]+), context (\d+), [^,]+, ([^,]+)"#)
    private static let memory = regex(#"memory: ([\d.]+ GB) allocated.*?budget ([\d.]+ GB)"#)
    private static let promptCache = regex(#"SSD prefix cache: .*?, up to ([\d.]+ [KMGT]iB).*?: (\d+) conversations? taken back"#)
    private static let cycle = regex(#"([\d.]+) tok/cycle"#)
    private static let fit = regex(#"one conversation up to (\d+) of (\d+) tokens"#)
    private static let perToken = regex(#"\((\d+) KB per token\)"#)

    private static func groups(_ pattern: NSRegularExpression, _ line: String) -> [String]? {
        guard let match = pattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return nil }
        return (1..<match.numberOfRanges).map { i in
            Range(match.range(at: i), in: line).map { String(line[$0]) } ?? ""
        }
    }

    /// Reads one log line; true when it was a finished request.
    @discardableResult
    mutating func consume(_ line: String) -> Bool {
        guard !line.isEmpty else { return false }
        lastLine = line
        if let g = Self.groups(Self.engine, line) { model = g[0]; context = Int(g[1]); decoding = g[2] }
        if let g = Self.groups(Self.memory, line) { allocated = g[0]; budget = g[1] }
        if let g = Self.groups(Self.fit, line) { usableContext = Int(g[0]) }
        if let g = Self.groups(Self.perToken, line) { kvPerTokenKB = Int(g[0]) }
        if let g = Self.groups(Self.promptCache, line) { promptCacheLimit = g[0]; promptCacheRestored = Int(g[1]) ?? 0 }
        if line.contains("SSD prefix cache: no room") { promptCacheNoRoom = true }
        if let range = line.range(of: "drafter: ") { drafter = String(line[range.upperBound...].prefix { $0 != "(" }).trimmingCharacters(in: .whitespaces) }
        guard let g = Self.groups(Self.request, line) else { return false }
        let stat = RequestStat(id: nextID, prompt: Int(g[0]) ?? 0, cached: Int(g[1]) ?? 0,
                               prefillMs: Double(g[2]), output: Int(g[3]) ?? 0, decodeMs: Double(g[4]) ?? 0,
                               tokensPerSecond: Double(g[5]) ?? 0, finish: g[6].trimmingCharacters(in: .whitespaces),
                               draftYield: Self.groups(Self.cycle, line).flatMap { Double($0[0]) })
        nextID += 1
        requests.append(stat)
        if requests.count > 50 { requests.removeFirst() }
        outputTokens += stat.output
        promptTokens += stat.prompt
        cachedTokens += min(stat.cached, stat.prompt)
        // Kapitsa's decode interval starts after the first output token.
        decodeTokens += max(0, stat.output - 1)
        decodeMs += stat.decodeMs
        return true
    }
}

/// Matches finished requests in the log, which don't name their client, to the client the dashboard showed
/// while each was in progress. Requests are paired by prompt size. Requests can finish in any order, so a
/// match uses up only its own observation; when two apps had requests of that size pending, nobody is credited.
struct ClientMatcher {
    private var seen: [(client: String, prompt: Int, at: Date)] = []
    /// Every client seen since the server started.
    private var everyone: Set<String> = []

    /// A request in progress, from a dashboard frame; each one is noted once and refreshed while on screen.
    mutating func saw(client: String, prompt: Int, at now: Date = Date()) {
        guard !client.isEmpty, client != "—" else { return }
        everyone.insert(client)
        if let index = seen.lastIndex(where: { $0.client == client && $0.prompt == prompt }) {
            seen[index].at = now
            return
        }
        seen.append((client, prompt, now))
        if seen.count > 64 { seen.removeFirst(seen.count - 64) }
    }

    /// The client of a finished request with this prompt size, or "" when it can't be told.
    mutating func client(forPrompt prompt: Int, at now: Date = Date()) -> String {
        // A request last on screen half an hour ago finished unlogged (cancelled, say) or was matched already.
        seen.removeAll { now.timeIntervalSince($0.at) > 1800 }
        // The exact size, else within 5%, since the dashboard shortens counts ("5.4K").
        var candidates = seen.indices.filter { seen[$0].prompt == prompt }
        if candidates.isEmpty { candidates = seen.indices.filter { abs(seen[$0].prompt - prompt) <= max(2, prompt / 20) } }
        guard !candidates.isEmpty else {
            // Never on screen: only when a single app has used this server is it safe to say which.
            return everyone.count == 1 ? everyone.first! : ""
        }
        let clients = Set(candidates.map { seen[$0].client })
        guard clients.count == 1, let client = clients.first else { return "" }
        let closest = candidates.min { abs(seen[$0].prompt - prompt) < abs(seen[$1].prompt - prompt) }!
        seen.remove(at: closest)
        return client
    }

    mutating func reset() { seen = []; everyone = [] }
}

/// Process and port queries the engines share, read from the kernel's process table (libproc) rather than by
/// running `lsof`, `ps` or `pgrep`, so asking every few seconds costs no new process. Like those tools without
/// root, it sees this user's processes only.
enum SystemProcess {
    #if os(macOS)
    private static let lock = NSLock()
    private static var listening: (table: [Int: Int32], read: Date)?
    /// Each process's CPU time at the last `usage` call, to turn the total into a current percentage.
    private static var cpu: [Int32: (ticks: UInt64, at: Date)] = [:]

    /// Every process this user can see.
    static func allPIDs() -> [Int32] {
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        guard capacity > 64 else { return [] }
        var pids = [Int32](repeating: 0, count: capacity)
        let count = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<Int32>.size)))
        return count > 0 ? Array(pids.prefix(min(count, capacity))).filter { $0 > 0 } : []
    }

    /// The process's short name, such as "kapitsa".
    static func name(of pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        return proc_name(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
    }

    /// The running processes with exactly this name.
    static func pids(named name: String) -> [Int32] { allPIDs().filter { self.name(of: $0) == name } }

    /// The file descriptors a process has open.
    private static func descriptors(of pid: Int32) -> [proc_fdinfo] {
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var list = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / stride + 16)
        let used = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &list, Int32(list.count * stride))
        return used > 0 ? Array(list.prefix(Int(used) / stride)) : []
    }

    private static func socketInfo(_ pid: Int32, _ fd: Int32) -> socket_fdinfo? {
        var info = socket_fdinfo()
        let size = Int32(MemoryLayout<socket_fdinfo>.size)
        return proc_pidfdinfo(pid, fd, PROC_PIDFDSOCKETINFO, &info, size) == size ? info : nil
    }

    /// A fixed-size C string field (imported as a tuple) as a String.
    private static func string<T>(_ field: T) -> String {
        withUnsafeBytes(of: field) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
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
        var table: [Int: Int32] = [:]
        for pid in allPIDs() {
            for descriptor in descriptors(of: pid) where descriptor.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
                guard let info = socketInfo(pid, descriptor.proc_fd), info.psi.soi_kind == Int32(SOCKINFO_TCP),
                      info.psi.soi_proto.pri_tcp.tcpsi_state == Int32(TSI_S_LISTEN) else { continue }
                // The port is kept in network byte order.
                let port = Int(UInt16(truncatingIfNeeded: info.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport).bigEndian)
                if port > 0, table[port] == nil { table[port] = pid }
            }
        }
        lock.lock()
        listening = (table, Date())
        lock.unlock()
        return table
    }

    /// The process listening on a TCP port of this Mac, or 0.
    static func listener(_ port: Int) -> Int32 { listeners()[port] ?? 0 }
    /// Every TCP port listened on, where the system tells at little cost (Linux); nil on a Mac.
    static func listeningPorts() -> Set<Int>? { nil }
    /// The TCP ports listened on by this machine only (127.0.0.1 or ::1), out of reach of containers and VMs; nil
    /// where it can't be told at little cost (a Mac).
    static func loopbackOnlyPorts() -> Set<Int>? { nil }

    /// The Unix sockets a process is bound to and the files it has open, by path.
    static func openPaths(_ pid: Int32) -> [String] {
        var paths: [String] = []
        for descriptor in descriptors(of: pid) {
            if descriptor.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
                var info = vnode_fdinfowithpath()
                let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
                guard proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { continue }
                paths.append(string(info.pvip.vip_path))
            } else if descriptor.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
                guard let info = socketInfo(pid, descriptor.proc_fd), info.psi.soi_kind == Int32(SOCKINFO_UN) else { continue }
                paths.append(string(info.psi.soi_proto.pri_un.unsi_addr.ua_sun.sun_path))
            }
        }
        return paths.filter { $0.hasPrefix("/") }
    }

    /// "kapitsa · PID 123 · CPU 40.0% · RAM 20.1 GiB". CPU is the share of one core used since the last call
    /// (since the process started, on the first); RAM is the memory footprint Activity Monitor shows, which
    /// counts the model's GPU memory too.
    static func usage(_ pid: Int32) -> String {
        guard let stats = stats(pid) else { return "" }
        let name = self.name(of: pid)
        return "\(name.isEmpty ? "process" : name) · PID \(pid) · CPU \(String(format: "%.1f", stats.cpu))% · RAM \(String(format: "%.1f", stats.memoryGB)) GiB"
    }

    /// A process's CPU (share of one core since the last call) and memory footprint in GiB.
    static func stats(_ pid: Int32) -> (cpu: Double, memoryGB: Double)? {
        var task = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, size) == size else { return nil }
        let now = Date()
        let ticks = task.pti_total_user + task.pti_total_system
        lock.lock()
        let previous = cpu[pid]
        cpu[pid] = (ticks, now)
        if cpu.count > 64 { cpu = cpu.filter { now.timeIntervalSince($0.value.at) < 60 } }
        lock.unlock()
        var percent = 0.0
        if let previous, ticks >= previous.ticks, now.timeIntervalSince(previous.at) > 0.2 {
            percent = seconds(ticks - previous.ticks) / now.timeIntervalSince(previous.at) * 100
        } else if let started = startTime(of: pid), now.timeIntervalSince(started) > 0 {
            percent = seconds(ticks) / now.timeIntervalSince(started) * 100
        }
        var bytes = Double(task.pti_resident_size)
        var rusage = rusage_info_v2()
        let read = withUnsafeMutablePointer(to: &rusage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        if read == 0, rusage.ri_phys_footprint > 0 { bytes = Double(rusage.ri_phys_footprint) }
        return (percent, bytes / 1_073_741_824)
    }

    /// CPU time the kernel counts in Mach time units, in seconds.
    private static func seconds(_ ticks: UInt64) -> Double {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        guard timebase.denom > 0 else { return Double(ticks) / 1_000_000_000 }
        return Double(ticks) * Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
    }

    /// When a process started, from the kernel's process table.
    static func startTime(of pid: Int32) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000)
    }
    #else
    // On Linux the same questions are answered from /proc (`LinuxSystem`).
    static func allPIDs() -> [Int32] { LinuxSystem.allPIDs() }
    static func name(of pid: Int32) -> String { LinuxSystem.name(of: pid) }
    static func pids(named name: String) -> [Int32] { LinuxSystem.processes(named: name) }
    static func listeners() -> [Int: Int32] { LinuxSystem.listeners() }
    static func listener(_ port: Int) -> Int32 { listeners()[port] ?? 0 }
    static func listeningPorts() -> Set<Int>? { LinuxSystem.listeningPorts() }
    static func loopbackOnlyPorts() -> Set<Int>? { LinuxSystem.loopbackOnlyPorts() }
    static func openPaths(_ pid: Int32) -> [String] { LinuxSystem.openPaths(pid) }
    static func usage(_ pid: Int32) -> String { LinuxSystem.usage(pid) }
    static func stats(_ pid: Int32) -> (cpu: Double, memoryGB: Double)? { LinuxSystem.stats(pid) }
    static func startTime(of pid: Int32) -> Date? { LinuxSystem.startTime(of: pid) }
    #endif
}
