#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import Foundation

/// What this machine is called and the addresses it has, asked the way each system wants: from its network
/// cards on a Mac and on Linux, and from Foundation on Windows, which has no list of cards to walk.
enum HostCalls {
    struct Address: Equatable {
        /// The card's name, such as "en0" or "eth0"; empty on Windows, which doesn't give it.
        var card: String
        /// "192.168.1.20" or "fe80::1" (an IPv6 address without its scope).
        var text: String
        var isV6: Bool
    }

    /// This process's number.
    static var processID: Int32 { ProcessInfo.processInfo.processIdentifier }

    /// The machine's own name as the system has it, without waiting on DNS; empty when it can't be told.
    static func hostName() -> String {
        #if os(Windows)
        return ProcessInfo.processInfo.environment["COMPUTERNAME"] ?? ""
        #else
        var buffer = [CChar](repeating: 0, count: 256)
        return gethostname(&buffer, buffer.count) == 0 ? String(cString: buffer) : ""
        #endif
    }

    /// Every IPv4 and IPv6 address of this machine, in the system's order, each once for each card.
    static func addresses() -> [Address] {
        var found: [Address] = []
        #if os(Windows)
        for text in Host.current().addresses {
            let plain = text.split(separator: "%").first.map(String.init) ?? text
            let address = Address(card: "", text: plain, isV6: plain.contains(":"))
            if !plain.isEmpty, !found.contains(address) { found.append(address) }
        }
        #else
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return found }
        defer { freeifaddrs(list) }
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let address = entry.pointee.ifa_addr else { continue }
            let family = Int32(address.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            let length = family == AF_INET ? MemoryLayout<sockaddr_in>.size : MemoryLayout<sockaddr_in6>.size
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(length), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            var text = String(cString: buffer)
            // Drop an IPv6 scope ("fe80::1%en0").
            if let percent = text.firstIndex(of: "%") { text = String(text[..<percent]) }
            let one = Address(card: String(cString: entry.pointee.ifa_name), text: text, isV6: family == AF_INET6)
            if !text.isEmpty, !found.contains(one) { found.append(one) }
        }
        #endif
        return found
    }
}
