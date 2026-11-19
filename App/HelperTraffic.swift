import Foundation

/// What an oMLX prefill helper running on this machine sends and receives, read from the connections it
/// already has open: the helper's data port (8852) and control port (8851). Nothing is sent to measure it.
/// On Linux the kernel's per-connection byte counts come from `ss`; the Mac doesn't keep them per connection,
/// so there the network cards' own counters are all there is.
struct HelperFlow: Codable, Equatable {
    /// The machine on the other end: the Mac the helper reads prompts for.
    var peer: String
    /// The helper's port the connection is on.
    var port: Int
    /// Bytes a second, from the helper and to it.
    var sentPerSecond: Double
    var receivedPerSecond: Double
}

final class HelperTraffic: @unchecked Sendable {
    static let shared = HelperTraffic()
    /// The CUDA helper's control and data ports.
    static let ports = [8851, 8852]

    /// One connection's totals so far.
    struct Socket: Equatable {
        var local: String
        var peer: String
        var port: Int
        var sent: Double
        var received: Double
        var key: String { local + ">" + peer }
    }

    private let lock = NSLock()
    private var previous: (at: Date, sockets: [Socket])?

    /// The helper's traffic since the last read, one row per machine and port, busiest first. Empty when no
    /// helper is listening here.
    func read(now: Date = Date()) -> [HelperFlow] {
        #if os(Linux)
        guard Self.listening() else {
            lock.lock(); previous = nil; lock.unlock()
            return []
        }
        let sockets = Self.sockets(fromSS: Self.ss())
        lock.lock()
        defer { lock.unlock() }
        let before = previous
        previous = (now, sockets)
        guard let before else { return [] }
        return Self.flows(from: before.sockets, to: sockets, seconds: now.timeIntervalSince(before.at))
        #else
        return []
        #endif
    }

    /// Rates between two reads. A connection seen only once has no rate yet; one whose counters went back was
    /// opened again and starts over.
    static func flows(from before: [Socket], to after: [Socket], seconds: Double) -> [HelperFlow] {
        guard seconds > 0.2 else { return [] }
        let earlier = Dictionary(before.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var rows: [String: HelperFlow] = [:]
        var order: [String] = []
        for socket in after {
            guard let then = earlier[socket.key], socket.sent >= then.sent, socket.received >= then.received else { continue }
            let host = Self.host(of: socket.peer), id = "\(host)|\(socket.port)"
            if rows[id] == nil {
                rows[id] = HelperFlow(peer: host, port: socket.port, sentPerSecond: 0, receivedPerSecond: 0)
                order.append(id)
            }
            rows[id]?.sentPerSecond += (socket.sent - then.sent) / seconds
            rows[id]?.receivedPerSecond += (socket.received - then.received) / seconds
        }
        return order.compactMap { rows[$0] }
            .sorted { $0.sentPerSecond + $0.receivedPerSecond > $1.sentPerSecond + $1.receivedPerSecond }
    }

    /// "192.168.1.242" from "192.168.1.242:53122" or "[fe80::1]:53122".
    static func host(of address: String) -> String {
        guard let colon = address.lastIndex(of: ":") else { return address }
        return String(address[..<colon]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            .replacingOccurrences(of: "::ffff:", with: "")
    }

    /// The helper's connections in `ss -tinH` output: a line with the two addresses, then one with the
    /// counters (bytes_sent, bytes_received). Connections on other ports are left out.
    static func sockets(fromSS output: String) -> [Socket] {
        var found: [Socket] = []
        var current: Socket?
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            let addresses = words.filter { word in
                guard let colon = word.lastIndex(of: ":"), Int(word[word.index(after: colon)...]) != nil else { return false }
                return word.contains(".") || word.contains("[")
            }
            if addresses.count >= 2, !line.hasPrefix(" "), !line.hasPrefix("\t") {
                if let current { found.append(current) }
                let local = addresses[0], peer = addresses[1]
                let port = Int(local[local.index(after: local.lastIndex(of: ":")!)...]) ?? 0
                current = ports.contains(port) ? Socket(local: local, peer: peer, port: port, sent: 0, received: 0) : nil
                continue
            }
            guard current != nil else { continue }
            for word in words {
                let parts = word.split(separator: ":", maxSplits: 1)
                guard parts.count == 2, let value = Double(parts[1]) else { continue }
                if parts[0] == "bytes_sent" { current?.sent = value }
                if parts[0] == "bytes_received" { current?.received = value }
            }
        }
        if let current { found.append(current) }
        return found
    }

    #if os(Linux)
    /// Whether anything listens on the helper's data port, from the kernel's table, which anyone may read.
    static func listening() -> Bool {
        let wanted = String(format: ":%04X ", 8852)
        for table in ["/proc/net/tcp", "/proc/net/tcp6"] {
            guard let text = SystemFile.text(table) else { continue }
            for line in text.split(separator: "\n") where line.contains(wanted) {
                let fields = line.split(separator: " ")
                // Field 1 is the local address, field 3 the state: 0A is listening.
                if fields.count > 3, fields[1].hasSuffix(wanted.trimmingCharacters(in: .whitespaces)), fields[3] == "0A" { return true }
            }
        }
        return false
    }

    static func ss() -> String {
        guard let tool = ["/usr/bin/ss", "/bin/ss", "/usr/sbin/ss", "/sbin/ss"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }),
              let answer = try? Kapitsa.runSync(tool, ["-tinH", "state", "established", "(", "sport", "=", ":8851", "or", "sport", "=", ":8852", ")"], timeout: 3)
        else { return "" }
        return answer.output
    }
    #endif
}
