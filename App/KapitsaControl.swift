#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import Foundation

/// What `GET /status` on a Kapitsa instance's control socket reports (Kapitsa's docs/control-socket.md,
/// protocol 1). Every `kapitsa serve` opens one at `$KAPITSA_HOME/run/<instance_id>.sock`, whoever started it.
struct KapitsaStatus: Sendable {
    struct Request: Sendable {
        let id: String
        let client: String
        /// "waiting", "prefill" or "writing".
        let phase: String
        let promptTokens: Int
        let cachedTokens: Int
        let prefilledTokens: Int
        let completionTokens: Int
        let tokensPerSecond: Double
    }

    struct Slot: Sendable {
        let busy: Bool
        let tokens: Int
    }

    let instanceID: String
    let pid: Int32
    let version: String
    let startedAt: Date?
    /// "starting", "loading", "ready", "switching", "released" or "stopping".
    let state: String
    let port: Int?
    let modelID: String?
    let contextLength: Int?
    let slotCount: Int?
    let requests: [Request]
    let allocatedBytes: Double?
    let budgetBytes: Double?
    let kvBytes: Double?
    let slots: [Slot]
    /// Draft cycles and the tokens they wrote since the model loaded; nil without a drafter.
    let drafts: (cycles: Int, tokens: Int)?

    init?(json data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func int(_ value: Any?) -> Int? { (value as? NSNumber)?.intValue }
        func double(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
        instanceID = object["instance_id"] as? String ?? "default"
        pid = Int32(int(object["pid"]) ?? 0)
        version = object["version"] as? String ?? ""
        startedAt = (object["started_at"] as? String).flatMap(Self.date)
        state = object["state"] as? String ?? "starting"
        port = (object["api_url"] as? String).flatMap { URLComponents(string: $0)?.port }
            ?? int((object["config"] as? [String: Any])?["port"])
        let model = object["model"] as? [String: Any]
        modelID = model?["id"] as? String
        contextLength = int(model?["context_length"])
        slotCount = int(model?["slots"])
        requests = ((object["requests"] as? [[String: Any]]) ?? []).map { item in
            Request(id: item["request_id"] as? String ?? "", client: item["client"] as? String ?? "",
                    phase: item["phase"] as? String ?? "waiting", promptTokens: int(item["prompt_tokens"]) ?? 0,
                    cachedTokens: int(item["cached_tokens"]) ?? 0, prefilledTokens: int(item["prefilled_tokens"]) ?? 0,
                    completionTokens: int(item["completion_tokens"]) ?? 0, tokensPerSecond: double(item["tokens_per_second"]) ?? 0)
        }
        let engine = object["engine"] as? [String: Any]
        let memory = engine?["memory"] as? [String: Any]
        allocatedBytes = double(memory?["allocated_bytes"])
        budgetBytes = double(memory?["budget_bytes"])
        kvBytes = double(memory?["kv_bytes"])
        slots = ((engine?["slots"] as? [[String: Any]]) ?? []).map { Slot(busy: $0["busy"] as? Bool ?? false, tokens: int($0["tokens"]) ?? 0) }
        if let drafts = engine?["drafts"] as? [String: Any], let cycles = int(drafts["cycles"]), let tokens = int(drafts["tokens"]) {
            self.drafts = (cycles, tokens)
        } else {
            self.drafts = nil
        }
    }

    private static func date(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }
}

/// Talks to Kapitsa's control sockets: plain HTTP/1.1 over a Unix domain socket.
enum KapitsaControl {
    /// The control sockets in Kapitsa data folders' run/ folders.
    static func sockets(in homes: [URL]) -> [String] {
        homes.flatMap { home -> [String] in
            let run = home.appendingPathComponent("run")
            let names = (try? FileManager.default.contentsOfDirectory(atPath: run.path)) ?? []
            return names.filter { $0.hasSuffix(".sock") }.sorted().map { run.appendingPathComponent($0).path }
        }
    }

    /// An instance's status, or nil when its socket doesn't answer (stale, or its server is starting).
    static func status(socket: String) -> KapitsaStatus? {
        get("/status", socket: socket).flatMap(KapitsaStatus.init(json:))
    }

    /// Every running `kapitsa` process, with the control sockets and serve logs it has open. This finds a server
    /// whatever its KAPITSA_HOME, since the process itself says where its files are.
    static func processes() -> [(pid: Int32, sockets: [String], logs: [String])] {
        SystemProcess.pids(named: "kapitsa").map { pid in
            let (sockets, logs) = openFiles(pid)
            return (pid, sockets, logs)
        }
    }

    /// The `.sock` and `serve-<port>.log` files a process has open.
    static func openFiles(_ pid: Int32) -> (sockets: [String], logs: [String]) {
        let names = SystemProcess.openPaths(pid)
        let sockets = names.filter { $0.hasSuffix(".sock") && $0.contains("/run/") }
        let logs = names.filter { URL(fileURLWithPath: $0).lastPathComponent.hasPrefix("serve-") && $0.hasSuffix(".log") }
        return (Array(Set(sockets)).sorted(), Array(Set(logs)).sorted())
    }

    /// The body of a `GET` on a control socket, or nil unless it answers 200 within the timeout.
    static func get(_ path: String, socket: String, timeout: Int = 1) -> Data? {
        #if canImport(Darwin)
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var wait = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(socket.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { return nil }

        let request = Array("GET \(path) HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n".utf8)
        guard request.withUnsafeBytes({ Darwin.send(fd, $0.baseAddress, $0.count, 0) }) == request.count else { return nil }
        var response = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while response.count < 4_000_000 {
            let count = Darwin.recv(fd, &buffer, buffer.count, 0)
            if count <= 0 { break }
            response.append(buffer, count: count)
        }
        guard let split = response.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: response[..<split.lowerBound], as: UTF8.self)
        guard head.hasPrefix("HTTP/1.1 200") else { return nil }
        return Data(response[split.upperBound...])
        #else
        // Kapitsa runs on Apple silicon only, so on Linux there is no control socket to ask.
        return nil
        #endif
    }
}

/// Follows one `kapitsa serve` log (`$KAPITSA_HOME/logs/serve-<port>.log`, rewritten at each start) for its
/// finished requests: totals since the server started, the recent requests, and the settings it logged.
/// Used from one task at a time.
final class LogTail: @unchecked Sendable {
    let path: String
    private(set) var stats = LogStats()
    private var offset: UInt64 = 0
    /// Requests read on the first pass are history; only later ones are new usage.
    private var caughtUp = false

    init(path: String) { self.path = path }

    /// Reads whatever was written since the last call; returns the requests that finished since then.
    func read() -> [RequestStat] {
        guard let handle = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        // A smaller file is a new run's log.
        if size < offset { offset = 0; stats = LogStats(); caughtUp = false }
        var finished: [RequestStat] = []
        while size > offset {
            try? handle.seek(toOffset: offset)
            let data = handle.readData(ofLength: Int(min(size - offset, 4_000_000)))
            guard let end = data.lastIndex(of: 10) else { break }  // wait for a whole line
            offset += UInt64(end - data.startIndex + 1)
            for line in String(decoding: data[...end], as: UTF8.self).split(separator: "\n") {
                if stats.consume(String(line)), let last = stats.requests.last, caughtUp { finished.append(last) }
            }
        }
        caughtUp = true
        return finished
    }
}
