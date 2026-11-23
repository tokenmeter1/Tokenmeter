#if os(Linux) || TOKENMETER_SERVICE
import Foundation
#if canImport(Glibc)
import Glibc
#else
import Darwin
#endif

/// Finding the other Tokenmeter services on the local network, and being found (see App/MeshDNS.swift).
///
/// The service announces itself to the multicast DNS group when it starts and when its mesh changes, answers
/// when another machine asks who offers Tokenmeter, and asks that itself now and then. It only ever speaks to
/// the group: no address is tried, no port is scanned. It shares port 5353 with the machine's own mDNS program
/// (Avahi, systemd-resolved, the Mac's), which is left as it is.
///
/// A machine that keeps to itself (Let Other Machines Read It off) neither announces nor listens.
final class MeshDiscovery: @unchecked Sendable {
    static let shared = MeshDiscovery()
    /// Off: this machine doesn't announce itself or look for others.
    static let key = "meshDiscovery"
    /// A machine not heard for this long is no longer listed.
    static let forgetAfter = 300.0

    @MainActor private(set) var found: [String: MeshFound] = [:]
    /// Why nothing is announced or heard, when the port can't be had.
    @MainActor private(set) var problem: String?
    @MainActor private var task: Task<Void, Never>?
    @MainActor private var lastQuery = Date.distantPast
    @MainActor private var queries = 0

    private let lock = NSLock()
    private var fd: Int32 = -1
    /// Counts the sockets opened, so a reader left from an earlier one knows it is done.
    private var opened = 0
    private var announcement: MeshDNS.Announcement?
    private var joined: Set<String> = []
    private var lastAnswer = Date.distantPast
    private var reader: Thread?

    @MainActor static var isOn: Bool { Prefs.defaults.object(forKey: key) as? Bool != false && TokenmeterService.sharing }

    @MainActor func start(port: Int) {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick(port: port)
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    /// Says goodbye, so the others drop this machine at once instead of after its announcement runs out.
    func stop() {
        lock.lock()
        let last = announcement
        let socket = fd
        lock.unlock()
        if let last, socket >= 0 { send(MeshDNS.response(last, ttl: 0), addresses: last.addresses) }
        close()
    }

    @MainActor private func tick(port: Int) {
        guard Self.isOn else {
            if isOpen {
                stop()
                found = [:]
            }
            problem = nil
            return
        }
        let mesh = MeshStore.shared
        let addresses = MeshAddresses.own(port: port).compactMap { $0.split(separator: ":").first.map(String.init) }
        let current = MeshDNS.Announcement(name: StatusReport.machineName, id: mesh.state.machineID, port: port, version: StatusReport.appVersion,
                                           members: mesh.others.count + 1, addresses: addresses)
        if !isOpen {
            guard open() else { return }
            queries = 0
        }
        join(addresses)
        lock.lock()
        let changed = announcement != current
        announcement = current
        lock.unlock()
        // Announced when something changed; asked at the start, a little later, then every two minutes, which
        // also keeps the machines already found from running out.
        if changed { send(MeshDNS.response(current), addresses: addresses) }
        let pause: Double = queries < 2 ? 5 : (queries < 4 ? 20 : 120)
        if Date().timeIntervalSince(lastQuery) >= pause {
            lastQuery = Date()
            queries += 1
            send(MeshDNS.query(), addresses: addresses)
        }
        let now = Date().timeIntervalSince1970
        if found.values.contains(where: { now - $0.seen > Self.forgetAfter }) { found = found.filter { now - $0.value.seen <= Self.forgetAfter } }
    }

    /// The machines found that aren't members of this machine's mesh, by name.
    @MainActor var others: [MeshFound] {
        let mesh = MeshStore.shared
        return found.values.filter { machine in machine.id != mesh.state.machineID && !mesh.others.contains { $0.id == machine.id } }
            .sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
    }

    @MainActor private func heard(_ machines: [MeshFound], gone: [String]) {
        let mine = MeshStore.shared.state.machineID
        for machine in machines where machine.id != mine { found[machine.id] = machine }
        for id in gone { found[id] = nil }
    }

    // MARK: The socket

    private var isOpen: Bool {
        lock.lock()
        defer { lock.unlock() }
        return fd >= 0
    }

    @MainActor private func open() -> Bool {
        #if canImport(Glibc)
        let datagram = Int32(SOCK_DGRAM.rawValue)
        #else
        let datagram = SOCK_DGRAM
        #endif
        let socket = socket(AF_INET, datagram, 0)
        guard socket >= 0 else {
            problem = "Other machines can't be found by themselves: " + String(cString: strerror(errno)) + "."
            return false
        }
        var on: Int32 = 1
        // The port is shared with the machine's own mDNS program.
        setsockopt(socket, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(socket, SOL_SOCKET, SO_REUSEPORT, &on, socklen_t(MemoryLayout<Int32>.size))
        var hops: UInt8 = 255
        setsockopt(socket, Int32(IPPROTO_IP), IP_MULTICAST_TTL, &hops, socklen_t(MemoryLayout<UInt8>.size))
        var loop: UInt8 = 1
        setsockopt(socket, Int32(IPPROTO_IP), IP_MULTICAST_LOOP, &loop, socklen_t(MemoryLayout<UInt8>.size))
        // The reader looks up every few seconds to see whether it should stop.
        var wait = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_in()
        #if canImport(Darwin)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(MeshDNS.port).bigEndian
        address.sin_addr.s_addr = INADDR_ANY
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0 else {
            problem = "Other machines can't be found by themselves: port \(MeshDNS.port) can't be shared (" + String(cString: strerror(errno)) + ")."
            _ = systemClose(socket)
            return false
        }
        problem = nil
        lock.lock()
        fd = socket
        opened += 1
        let number = opened
        joined = []
        lock.unlock()
        let thread = Thread { [weak self] in self?.read(socket, number) }
        thread.name = "tokenmeter-discovery"
        thread.stackSize = 256 * 1024
        reader = thread
        thread.start()
        return true
    }

    private func close() {
        lock.lock()
        let socket = fd
        fd = -1
        announcement = nil
        joined = []
        lock.unlock()
        if socket >= 0 { _ = systemClose(socket) }
    }

    private func systemClose(_ socket: Int32) -> Int32 {
        #if canImport(Glibc)
        return Glibc.close(socket)
        #else
        return Darwin.close(socket)
        #endif
    }

    /// Listens to the group on each of this machine's addresses, as they come and go.
    private func join(_ addresses: [String]) {
        lock.lock()
        let socket = fd
        let fresh = addresses.filter { !joined.contains($0) }
        joined.formUnion(fresh)
        lock.unlock()
        guard socket >= 0 else { return }
        for address in fresh {
            var request = ip_mreq()
            inet_pton(AF_INET, MeshDNS.group, &request.imr_multiaddr)
            inet_pton(AF_INET, address, &request.imr_interface)
            setsockopt(socket, Int32(IPPROTO_IP), IP_ADD_MEMBERSHIP, &request, socklen_t(MemoryLayout<ip_mreq>.size))
        }
    }

    /// One message to the group, out of each of this machine's addresses.
    private func send(_ message: [UInt8], addresses: [String]) {
        lock.lock()
        defer { lock.unlock() }
        guard fd >= 0 else { return }
        var group = sockaddr_in()
        #if canImport(Darwin)
        group.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        group.sin_family = sa_family_t(AF_INET)
        group.sin_port = in_port_t(MeshDNS.port).bigEndian
        inet_pton(AF_INET, MeshDNS.group, &group.sin_addr)
        for address in addresses {
            var from = in_addr()
            guard inet_pton(AF_INET, address, &from) == 1 else { continue }
            setsockopt(fd, Int32(IPPROTO_IP), IP_MULTICAST_IF, &from, socklen_t(MemoryLayout<in_addr>.size))
            _ = withUnsafePointer(to: &group) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, message, message.count, SocketCalls.noSignal, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    /// The reader's thread: answers questions about this service, and passes on what other services announce.
    private func read(_ socket: Int32, _ number: Int) {
        var buffer = [UInt8](repeating: 0, count: 9_000)
        let marker = Array("_tokenmeter".utf8)
        while true {
            lock.lock()
            let current = opened, open = fd >= 0
            lock.unlock()
            guard open, current == number else { return }
            var from = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &from) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(socket, &buffer, buffer.count, 0, $0, &length) }
            }
            guard count > 12 else {
                if count < 0 && errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR { return }
                continue
            }
            let bytes = Array(buffer[0..<count])
            // Most of what passes is other programs' business: only what names a service is read at all.
            let response = bytes[2] & 0x80 != 0
            guard Self.contains(bytes, marker) || (!response && Self.contains(bytes, Array("_services".utf8))) else { continue }
            guard let message = MeshDNS.parse(bytes) else { continue }
            if message.response {
                var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                inet_ntop(AF_INET, &from.sin_addr, &text, socklen_t(INET_ADDRSTRLEN))
                let source = String(cString: text)
                let (machines, gone) = MeshDNS.found(in: message, from: source, now: Date().timeIntervalSince1970)
                guard !machines.isEmpty || !gone.isEmpty else { continue }
                Task { @MainActor [weak self] in self?.heard(machines, gone: gone) }
            } else {
                let asked = MeshDNS.asks(message)
                guard asked.service || asked.services else { continue }
                lock.lock()
                let mine = announcement
                // Several machines asking at once get one answer: it goes to them all anyway.
                let due = Date().timeIntervalSince(lastAnswer) >= 1
                if due { lastAnswer = Date() }
                lock.unlock()
                if let mine, due { send(MeshDNS.response(mine, listing: asked.services), addresses: mine.addresses) }
            }
        }
    }

    private static func contains(_ bytes: [UInt8], _ marker: [UInt8]) -> Bool {
        guard bytes.count >= marker.count, let first = marker.first else { return false }
        var index = 12
        let last = bytes.count - marker.count
        while index <= last {
            // Names are compared whatever their case.
            if bytes[index] | 0x20 == first | 0x20 || bytes[index] == first {
                var same = true
                for offset in 1..<marker.count where bytes[index + offset] | 0x20 != marker[offset] | 0x20 && bytes[index + offset] != marker[offset] {
                    same = false
                    break
                }
                if same { return true }
            }
            index += 1
        }
        return false
    }
}
#endif
