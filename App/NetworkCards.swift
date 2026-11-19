import Foundation
#if canImport(Glibc)
import Glibc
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
            let stats = data.assumingMemoryBound(to: if_data.self).pointee
            // The counters are 32-bit here and wrap at 4 GB; a wrap reads as a reset and that reading is skipped.
            let speed = stats.ifi_baudrate > 0 ? Int(stats.ifi_baudrate / 1_000_000) : nil
            found[name] = Counters(received: UInt64(stats.ifi_ibytes), sent: UInt64(stats.ifi_obytes), speedMbps: speed, wireless: false)
        }
        return found.filter { $0.value.received > 0 || $0.value.sent > 0 }
        #else
        return [:]
        #endif
    }
}
