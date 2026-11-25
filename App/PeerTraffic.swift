import Foundation

/// What this machine's open TCP connections to the other machines Tokenmeter already calls carried lately, as
/// the kernel counted them: bytes each way and the share of segments it had to send again. Read on Linux from
/// `ss` (the kernel's per-connection counters), every program's connections to that machine together, never
/// split across models. Nothing is sent to measure it. The Mac doesn't keep these per connection; there the
/// machine's own resend share (`TCPResends`) is all there is.
struct PeerFlow: Codable, Equatable {
    /// The other machine, as Tokenmeter calls it (a `NetworkTimings.Link`'s host).
    var peer: String
    /// Bytes a second, to it and from it.
    var sentPerSecond: Double
    var receivedPerSecond: Double
    /// Share of the segments sent to it that went again, 0 to 100; nil when too little was sent to say.
    var resendPercent: Double?
    /// Open connections to it.
    var connections: Int
}

final class PeerTraffic: @unchecked Sendable {
    static let shared = PeerTraffic()
    /// `ss` runs at most this often; reads in between give the last rates.
    static let every: TimeInterval = 5
    /// Segments sent before a resend share means something.
    static let fewestSegments = 200.0
    /// How long a name's addresses are trusted.
    static let namesFor: TimeInterval = 300

    /// One connection's totals so far.
    struct Socket: Equatable {
        var local: String
        var peer: String
        var sent: Double = 0
        var received: Double = 0
        var segments: Double = 0
        var resent: Double = 0
        var key: String { local + ">" + peer }
    }

    private let lock = NSLock()
    private var previous: (at: Date, sockets: [Socket])?
    private var last: (at: Date, flows: [PeerFlow])?
    private var names: [String: (at: Date, addresses: [String])] = [:]
    private var resolving: Set<String> = []

    /// The connections to `hosts` (the machines Tokenmeter called lately), busiest first. Empty off Linux,
    /// without `ss`, or with no such machine.
    func read(hosts: [String], now: Date = Date()) -> [PeerFlow] {
        #if os(Linux)
        let wanted = Array(Set(hosts.map { $0.lowercased() }.filter { !$0.isEmpty && !NetworkTimings.isLocal($0) })).sorted()
        lock.lock()
        if wanted.isEmpty { previous = nil; last = nil; lock.unlock(); return [] }
        if let last, now.timeIntervalSince(last.at) < Self.every { lock.unlock(); return last.flows }
        var byAddress: [String: String] = [:]
        var unknown: [String] = []
        for host in wanted {
            if let literal = Self.literal(host) { byAddress[literal] = host; continue }
            if let known = names[host], now.timeIntervalSince(known.at) < Self.namesFor {
                for address in known.addresses { byAddress[address] = host }
            } else if !resolving.contains(host) {
                resolving.insert(host)
                unknown.append(host)
            }
            // A name looked up before still counts while it is looked up again.
            for address in names[host]?.addresses ?? [] where byAddress[address] == nil { byAddress[address] = host }
        }
        lock.unlock()
        // Names are looked up away from the sampler: a slow lookup (mDNS) never holds it up.
        for host in unknown { DispatchQueue.global(qos: .utility).async { self.resolve(host) } }
        let sockets = Self.sockets(fromSS: Self.ss()).filter { byAddress[HelperTraffic.host(of: $0.peer)] != nil }
        lock.lock()
        defer { lock.unlock() }
        let before = previous
        previous = (now, sockets)
        let flows = before.map { Self.flows(from: $0.sockets, to: sockets, seconds: now.timeIntervalSince($0.at), names: byAddress) } ?? []
        last = (now, flows)
        return flows
        #else
        return []
        #endif
    }

    /// Rates and resend shares between two reads, one row per machine. A connection seen only once has no rate
    /// yet; one whose counters went back was opened again and starts over.
    static func flows(from before: [Socket], to after: [Socket], seconds: Double, names: [String: String]) -> [PeerFlow] {
        guard seconds > 0.2 else { return [] }
        let earlier = Dictionary(before.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var rows: [String: PeerFlow] = [:], segments: [String: (sent: Double, again: Double)] = [:]
        var order: [String] = []
        for socket in after {
            guard let name = names[HelperTraffic.host(of: socket.peer)] else { continue }
            if rows[name] == nil {
                rows[name] = PeerFlow(peer: name, sentPerSecond: 0, receivedPerSecond: 0, resendPercent: nil, connections: 0)
                order.append(name)
            }
            rows[name]?.connections += 1
            guard let then = earlier[socket.key], socket.sent >= then.sent, socket.received >= then.received,
                  socket.segments >= then.segments, socket.resent >= then.resent else { continue }
            rows[name]?.sentPerSecond += (socket.sent - then.sent) / seconds
            rows[name]?.receivedPerSecond += (socket.received - then.received) / seconds
            segments[name, default: (0, 0)].sent += socket.segments - then.segments
            segments[name, default: (0, 0)].again += socket.resent - then.resent
        }
        for (name, counted) in segments where counted.sent >= fewestSegments {
            rows[name]?.resendPercent = min(100, counted.again / counted.sent * 100)
        }
        return order.compactMap { rows[$0] }
            .sorted { $0.sentPerSecond + $0.receivedPerSecond > $1.sentPerSecond + $1.receivedPerSecond }
    }

    /// Every established connection in `ss -tinH` output: a line with the two addresses, then one with the
    /// counters (bytes_sent, bytes_received, segs_out, and retrans: now/total).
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
                current = Socket(local: addresses[0], peer: addresses[1])
                continue
            }
            guard current != nil else { continue }
            for word in words {
                let parts = word.split(separator: ":", maxSplits: 1)
                guard parts.count == 2 else { continue }
                switch parts[0] {
                case "bytes_sent": current?.sent = Double(parts[1]) ?? 0
                case "bytes_received": current?.received = Double(parts[1]) ?? 0
                case "segs_out": current?.segments = Double(parts[1]) ?? 0
                case "retrans": current?.resent = parts[1].split(separator: "/").last.flatMap { Double($0) } ?? 0
                default: break
                }
            }
        }
        if let current { found.append(current) }
        return found
    }

    /// An address written as one ("10.0.0.2", "fe80::1", "[fe80::1]"), as `HelperTraffic.host(of:)` gives it.
    static func literal(_ host: String) -> String? {
        let bare = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let parts = bare.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 4, parts.allSatisfy({ UInt8($0) != nil }) { return bare }
        if bare.contains(":"), bare.allSatisfy({ $0.isHexDigit || $0 == ":" || $0 == "." }) { return bare }
        return nil
    }

    #if os(Linux)
    private func resolve(_ host: String) {
        var hints = addrinfo()
        hints.ai_socktype = Int32(SOCK_STREAM.rawValue)
        var list: UnsafeMutablePointer<addrinfo>?
        var found: [String] = []
        if getaddrinfo(host, nil, &hints, &list) == 0 {
            var entry = list
            while let item = entry {
                var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(item.pointee.ai_addr, item.pointee.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let text = String(cString: buffer)
                    // "fe80::1%eth0": the zone isn't in `ss`'s address.
                    let address = text.split(separator: "%").first.map(String.init) ?? text
                    if !found.contains(address) { found.append(address) }
                }
                entry = item.pointee.ai_next
            }
            freeaddrinfo(list)
        }
        lock.lock()
        names[host] = (Date(), found)
        resolving.remove(host)
        lock.unlock()
    }

    static func ss() -> String {
        guard let tool = ["/usr/bin/ss", "/bin/ss", "/usr/sbin/ss", "/sbin/ss"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }),
              let answer = try? Kapitsa.runSync(tool, ["-tinH", "state", "established"], timeout: 3)
        else { return "" }
        return answer.output
    }
    #endif
}

/// The share of what this machine sent over TCP that it had to send again, over the last 40 seconds, from two
/// running totals the system keeps (Linux: /proc/net/snmp; the Mac: `net.inet.tcp.stats`).
struct ResendWindow {
    private var readings: [(sent: Double, again: Double, at: Date)] = []
    static let span: TimeInterval = 40

    /// Adds a reading and gives the share, once at least 5 s and 200 segments are covered.
    mutating func add(sent: Double, again: Double, at now: Date) -> Double? {
        if let latest = readings.last, sent < latest.sent || again < latest.again { readings = [] }
        readings.append((sent, again, now))
        readings.removeAll { now.timeIntervalSince($0.at) > Self.span }
        guard let first = readings.first, let last = readings.last, now.timeIntervalSince(first.at) >= 5,
              last.sent - first.sent >= 200 else { return nil }
        return min(100, (last.again - first.again) / (last.sent - first.sent) * 100)
    }
}

/// The Mac's TCP resend share, from the kernel's `net.inet.tcp.stats` (what `netstat -s -p tcp` prints).
final class TCPResends: @unchecked Sendable {
    static let shared = TCPResends()
    private let lock = NSLock()
    private var window = ResendWindow()
    private var previous: (sent: UInt32, again: UInt32)?
    private var totals = (sent: 0.0, again: 0.0)

    /// Segments sent (`tcps_sndtotal`, the 16th count) and data segments sent again (`tcps_sndrexmitpack`,
    /// the 19th) from the start of `struct tcpstat`, whose first counts are all 32-bit.
    static func counts(_ words: [UInt32]) -> (sent: UInt32, again: UInt32)? {
        words.count > 18 ? (words[15], words[18]) : nil
    }

    /// Adds a reading of the two counters, which wrap at 2^32, and gives the share once it means something.
    func add(sent: UInt32, again: UInt32, at now: Date) -> Double? {
        lock.lock()
        defer { lock.unlock() }
        if let previous {
            totals.sent += Double(sent &- previous.sent)
            totals.again += Double(again &- previous.again)
        }
        previous = (sent, again)
        return window.add(sent: totals.sent, again: totals.again, at: now)
    }

    #if os(macOS)
    func read(now: Date = Date()) -> Double? {
        var size = 0
        guard sysctlbyname("net.inet.tcp.stats", nil, &size, nil, 0) == 0, size >= 19 * 4 else { return nil }
        var words = [UInt32](repeating: 0, count: size / 4)
        guard sysctlbyname("net.inet.tcp.stats", &words, &size, nil, 0) == 0, let counts = Self.counts(words) else { return nil }
        return add(sent: counts.sent, again: counts.again, at: now)
    }
    #endif
}
