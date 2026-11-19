import Foundation
#if canImport(Glibc)
import Glibc
#endif
#if canImport(IOKit)
import IOKit
#endif

/// This machine's network cards and the bytes a second each carries, from the counters the system keeps for every
/// card anyway. Nothing is sent to measure them: the figures are the traffic already flowing, such as a prefill
/// helper sending a prompt's cache rows back.
struct NetworkCard: Codable, Equatable {
    var name: String
    /// Bytes a second in and out since the previous reading.
    var receivedPerSecond: Double
    var sentPerSecond: Double
    /// The card's link speed in megabits a second, where the system says (Linux).
    var speedMbps: Int?
    /// "Wi-Fi" for a wireless card.
    var wireless = false

    /// "5 GbE", "10 GbE", "2.5 GbE", "1 GbE", "Wi-Fi".
    var linkName: String? {
        if wireless { return "Wi-Fi" }
        guard let speed = speedMbps, speed > 0 else { return nil }
        if speed >= 1000 {
            let gigabits = Double(speed) / 1000
            return (gigabits == gigabits.rounded() ? String(format: "%.0f", gigabits) : String(format: "%.1f", gigabits)) + " GbE"
        }
        return "\(speed) Mb/s"
    }
}

/// Reads the counters and turns two readings into rates.
final class NetworkCards: @unchecked Sendable {
    static let shared = NetworkCards()

    struct Counters: Equatable {
        var received: UInt64
        var sent: UInt64
        var speedMbps: Int?
        var wireless: Bool
    }

    private let lock = NSLock()
    private var last: (at: Date, counters: [String: Counters])?

    /// The cards with their rates since the last call; the first call has nothing to compare with and gives none.
    func read(now: Date = Date()) -> [NetworkCard] {
        let counters = Self.counters()
        lock.lock()
        let before = last
        last = (now, counters)
        lock.unlock()
        guard let before else { return [] }
        return Self.rates(from: before.counters, to: counters, seconds: now.timeIntervalSince(before.at))
    }

    /// Rates between two readings, busiest card first; a card whose counters went back (reset) is left out.
    static func rates(from before: [String: Counters], to now: [String: Counters], seconds: Double) -> [NetworkCard] {
        guard seconds > 0 else { return [] }
        var cards: [NetworkCard] = []
        for (name, after) in now {
            guard let then = before[name], after.received >= then.received, after.sent >= then.sent else { continue }
            cards.append(NetworkCard(name: name, receivedPerSecond: Double(after.received - then.received) / seconds,
                                     sentPerSecond: Double(after.sent - then.sent) / seconds,
                                     speedMbps: after.speedMbps, wireless: after.wireless))
        }
        return cards.sorted { ($0.receivedPerSecond + $0.sentPerSecond, $1.name) > ($1.receivedPerSecond + $1.sentPerSecond, $0.name) }
    }

    /// Each physical card's byte counters now.
    static func counters() -> [String: Counters] {
        #if os(Linux)
        // Cards with a device behind them; bridges, Docker's veths, tunnels and the loopback have none.
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: "/sys/class/net") else { return [:] }
        var found: [String: Counters] = [:]
        for name in names where FileManager.default.fileExists(atPath: "/sys/class/net/\(name)/device") {
            func number(_ file: String) -> UInt64? {
                SystemFile.text("/sys/class/net/\(name)/\(file)").flatMap { UInt64($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            }
            guard let received = number("statistics/rx_bytes"), let sent = number("statistics/tx_bytes") else { continue }
            // A card that is down, or not connected, gives -1 or no speed.
            let speed = SystemFile.text("/sys/class/net/\(name)/speed").flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            let up = SystemFile.text("/sys/class/net/\(name)/operstate")?.trimmingCharacters(in: .whitespacesAndNewlines) == "up"
            guard up else { continue }
            found[name] = Counters(received: received, sent: sent, speedMbps: speed.flatMap { $0 > 0 ? $0 : nil },
                                   wireless: FileManager.default.fileExists(atPath: "/sys/class/net/\(name)/wireless"))
        }
        return found
        #elseif canImport(Darwin)
        var found: [String: Counters] = [:]
        let wide = Self.wideCounters()
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [:] }
        defer { freeifaddrs(list) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            let name = String(cString: entry.pointee.ifa_name)
            // The built-in and added Ethernet and Wi-Fi cards are "en…"; the rest are tunnels, bridges and the loopback.
            guard name.hasPrefix("en"), let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
                  (entry.pointee.ifa_flags & UInt32(IFF_UP)) != 0, let data = entry.pointee.ifa_data else { continue }
            // getifaddrs keeps 32-bit figures: the byte counts wrap at 4 GB and the link speed stops at 4.29 Gb/s,
            // so a 10 GbE card read "4.3 GbE" (2026-11-19). The 64-bit ones from the routing table win.
            let speed: UInt64, received: UInt64, sent: UInt64
            if let wide = wide[name] {
                (speed, received, sent) = (wide.baudrate, wide.received, wide.sent)
            } else {
                let stats = data.assumingMemoryBound(to: if_data.self).pointee
                (speed, received, sent) = (UInt64(stats.ifi_baudrate), UInt64(stats.ifi_ibytes), UInt64(stats.ifi_obytes))
            }
            // Even the 64-bit field stops at 4.29 Gb/s on macOS, so a 10 GbE card still read "4.3 GbE" (2026-11-19):
            // the driver's own link speed (IOKit's IOLinkSpeed) wins where it has one.
            let linkSpeed = Self.driverLinkSpeed(name) ?? speed
            found[name] = Counters(received: received, sent: sent, speedMbps: linkSpeed > 0 ? Int(linkSpeed / 1_000_000) : nil, wireless: false)
        }
        return found.filter { $0.value.received > 0 || $0.value.sent > 0 }
        #else
        return [:]
        #endif
    }

    #if !os(Linux) && canImport(Darwin)
    /// Each card's 64-bit byte counts and link speed in bits a second, by name, from the routing table
    /// (`NET_RT_IFLIST2`, the same source `netstat -ib` uses).
    private static func wideCounters() -> [String: (received: UInt64, sent: UInt64, baudrate: UInt64)] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return [:] }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &length, nil, 0) == 0 else { return [:] }
        var found: [String: (received: UInt64, sent: UInt64, baudrate: UInt64)] = [:]
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                let size = Int(header.ifm_msglen)
                guard size > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= length {
                    let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE) + 1)
                    if if_indextoname(UInt32(message.ifm_index), &name) != nil {
                        let data = message.ifm_data
                        found[String(cString: name)] = (data.ifi_ibytes, data.ifi_obytes, data.ifi_baudrate)
                    }
                }
                offset += size
            }
        }
        return found
    }
    #endif

    #if canImport(IOKit)
    /// The link speed in bits a second that the card's driver reports (`IOLinkSpeed`, a 64-bit figure, as
    /// `ioreg -c IOEthernetInterface` shows), looked up again after half a minute so a renegotiated link shows.
    private static let speedLock = NSLock()
    nonisolated(unsafe) private static var speeds: [String: (bits: UInt64?, at: Date)] = [:]

    static func driverLinkSpeed(_ name: String, now: Date = Date()) -> UInt64? {
        speedLock.lock()
        if let cached = speeds[name], now.timeIntervalSince(cached.at) < 30 { speedLock.unlock(); return cached.bits }
        speedLock.unlock()
        var bits: UInt64?
        if let matching = IOBSDNameMatching(kIOMainPortDefault, 0, name) {
            let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
            if service != 0 {
                let value = IORegistryEntrySearchCFProperty(service, kIOServicePlane, "IOLinkSpeed" as CFString, kCFAllocatorDefault,
                                                            IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
                if let number = value as? NSNumber, number.uint64Value > 0 { bits = number.uint64Value }
                IOObjectRelease(service)
            }
        }
        speedLock.lock(); speeds[name] = (bits, now); speedLock.unlock()
        return bits
    }
    #else
    static func driverLinkSpeed(_ name: String, now: Date = Date()) -> UInt64? { nil }
    #endif
}
