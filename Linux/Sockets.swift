#if os(Linux) || TOKENMETER_SERVICE
import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#elseif canImport(WinSDK)
import WinSDK
#endif
#if canImport(UserNotifications)
import UserNotifications
#endif

/// Every call the service makes on a socket, so that nothing else has to know whether it runs on Linux (Glibc),
/// a Mac (Darwin) or Windows (WinSock). A socket is an `Int32` everywhere, and -1 is none. What went wrong comes
/// back as the C library's error number (`EADDRINUSE`, `EACCES`) on every system, so the words made from it
/// (`PortCheck`) are the same.
enum SocketCalls {
    /// What `accept` gave: a connection and where it came from (the IPv4 address as a number, 127.0.0.1 being
    /// 0x7F000001), nothing this time, no room for a moment, or a socket that accepts no more.
    enum Accepted {
        case client(Int32, UInt32)
        case again
        case wait
        case over
    }

    /// What a datagram read gave: bytes and who sent them, nothing this time, or a socket that is closed.
    enum Datagram {
        case message(Int, String)
        case nothing
        case over
    }

    /// "192.168.1.20" as a number, most significant part first; nil when it isn't four numbers up to 255.
    static func number(_ text: String) -> UInt32? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var value: UInt32 = 0
        for part in parts {
            guard let byte = UInt8(part) else { return nil }
            value = value << 8 | UInt32(byte)
        }
        return value
    }

    /// The number as "192.168.1.20".
    static func text(_ number: UInt32) -> String {
        [24, 16, 8, 0].map { String((number >> UInt32($0)) & 0xFF) }.joined(separator: ".")
    }

    /// The error number in the system's words, without a full stop.
    static func errorText(_ code: Int32) -> String {
        let words: UnsafeMutablePointer<CChar>? = strerror(code)
        return words.map { String(cString: $0) } ?? "error \(code)"
    }

    #if canImport(WinSDK)
    // MARK: Windows

    private static let started: Bool = {
        var data = WSADATA()
        return WSAStartup(0x0202, &data) == 0
    }()

    /// WinSock is started once, before the first socket.
    static func start() { _ = started }

    private static let invalid = SOCKET.max
    private static func handle(_ fd: Int32) -> SOCKET { SOCKET(UInt32(bitPattern: fd)) }
    private static func descriptor(_ socket: SOCKET) -> Int32 { socket == invalid ? -1 : Int32(bitPattern: UInt32(truncatingIfNeeded: socket)) }

    /// WinSock's error as the C library's number for the same thing.
    static func lastError() -> Int32 {
        switch WSAGetLastError() {
        case 10048: return EADDRINUSE
        case 10013: return EACCES
        case 10049: return EADDRNOTAVAIL
        case 10004: return EINTR
        case 10053: return ECONNABORTED
        case 10024: return EMFILE
        case 10055: return ENOBUFS
        case 10035, 10060: return EAGAIN
        default: return EIO
        }
    }

    private static func address(_ number: UInt32, port: Int) -> sockaddr_in {
        var address = sockaddr_in()
        address.sin_family = ADDRESS_FAMILY(2)
        address.sin_port = UInt16(port).bigEndian
        address.sin_addr.S_un.S_addr = number.bigEndian
        return address
    }

    private static func option(_ fd: Int32, _ level: Int32, _ name: Int32, _ value: UInt32) {
        var value = value
        withUnsafeBytes(of: &value) { bytes in
            _ = setsockopt(handle(fd), level, name, bytes.baseAddress?.assumingMemoryBound(to: CChar.self), Int32(bytes.count))
        }
    }

    private static func bound(_ fd: Int32, _ number: UInt32, port: Int) -> Bool {
        var address = address(number, port: port)
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(handle(fd), $0, Int32(MemoryLayout<sockaddr_in>.size)) }
        } == 0
    }

    /// A TCP socket bound to the port and listening, or -1 and why. Windows lets a second program take a port
    /// that is open with SO_REUSEADDR, so that is left off: a port in use says so.
    static func listener(port: Int, network: Bool, listening: Bool = true) -> (fd: Int32, code: Int32) {
        start()
        let fd = descriptor(socket(2, 1, 0))
        guard fd >= 0 else { return (-1, lastError()) }
        guard bound(fd, network ? 0 : 0x7F00_0001, port: port), !listening || listen(handle(fd), 64) == 0 else {
            let code = lastError()
            close(fd)
            return (-1, code)
        }
        return (fd, 0)
    }

    static func accept(_ fd: Int32) -> Accepted {
        var peer = sockaddr_in()
        var length = Int32(MemoryLayout<sockaddr_in>.size)
        let client = withUnsafeMutablePointer(to: &peer) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { WinSDK.accept(handle(fd), $0, &length) }
        }
        if client != invalid { return .client(descriptor(client), UInt32(bigEndian: peer.sin_addr.S_un.S_addr)) }
        switch lastError() {
        case EINTR, ECONNABORTED:
            listenersLock.lock()
            let closed = closedListeners.contains(fd)
            listenersLock.unlock()
            return closed ? .over : .again
        case EMFILE, ENOBUFS: return .wait
        default: return .over
        }
    }

    /// Up to `count` bytes; 0 when the other end is done, below 0 when the read failed or timed out.
    static func receive(_ fd: Int32, _ buffer: UnsafeMutableRawPointer, _ count: Int) -> Int {
        Int(recv(handle(fd), buffer.assumingMemoryBound(to: CChar.self), Int32(min(count, 1_048_576)), 0))
    }

    static func send(_ fd: Int32, _ bytes: UnsafeRawPointer, _ count: Int) -> Int {
        Int(WinSDK.send(handle(fd), bytes.assumingMemoryBound(to: CChar.self), Int32(min(count, 1_048_576)), 0))
    }

    static func close(_ fd: Int32) { _ = closesocket(handle(fd)) }

    /// No more writes, or with `both` no more reads either: a read that is waiting hears it.
    static func end(_ fd: Int32, both: Bool) { _ = shutdown(handle(fd), both ? 2 : 1) }

    nonisolated(unsafe) private static var closedListeners: Set<Int32> = []
    private static let listenersLock = NSLock()

    /// Wakes the thread waiting in `accept` on a listening socket, so it stops. On Windows only closing the
    /// socket does that, so `closeListener` then has nothing left to do.
    static func wake(_ fd: Int32) {
        listenersLock.lock()
        closedListeners.insert(fd)
        listenersLock.unlock()
        close(fd)
    }

    static func closeListener(_ fd: Int32) {
        listenersLock.lock()
        let closed = closedListeners.remove(fd) != nil
        listenersLock.unlock()
        if !closed { close(fd) }
    }

    /// How long a read and a write may wait, in seconds; nil leaves one as it is.
    static func timeouts(_ fd: Int32, receive: Int? = nil, send: Int? = nil) {
        if let receive { option(fd, 0xFFFF, 0x1006, UInt32(receive * 1000)) }
        if let send { option(fd, 0xFFFF, 0x1005, UInt32(send * 1000)) }
    }

    static func quiet(_ fd: Int32) {}

    /// A UDP socket on the port that other programs on this machine may share (the system's own mDNS), set up
    /// to speak to a multicast group; reads give up after five seconds.
    static func groupSocket(port: Int) -> (fd: Int32, code: Int32) {
        start()
        let fd = descriptor(socket(2, 2, 0))
        guard fd >= 0 else { return (-1, lastError()) }
        // SO_REUSEADDR, which on Windows also shares the port.
        option(fd, 0xFFFF, 0x0004, 1)
        // IP_MULTICAST_TTL and IP_MULTICAST_LOOP.
        option(fd, 0, 10, 255)
        option(fd, 0, 11, 1)
        timeouts(fd, receive: 5)
        guard bound(fd, 0, port: port) else {
            let code = lastError()
            close(fd)
            return (-1, code)
        }
        return (fd, 0)
    }

    /// Listens to the group on the card that has `address`.
    static func join(_ fd: Int32, group: String, on address: String) {
        guard let group = number(group), let own = number(address) else { return }
        // An ip_mreq: the group, then the card's address, both most significant part first.
        var request = [group.bigEndian, own.bigEndian]
        request.withUnsafeMutableBytes { bytes in
            _ = setsockopt(handle(fd), 0, 12, bytes.baseAddress?.assumingMemoryBound(to: CChar.self), Int32(bytes.count))
        }
    }

    /// One message to the group, out of the card that has `address`.
    static func send(_ fd: Int32, _ message: [UInt8], group: String, port: Int, from address: String) {
        guard let group = number(group), let own = number(address) else { return }
        // IP_MULTICAST_IF.
        var from = own.bigEndian
        withUnsafeBytes(of: &from) { bytes in
            _ = setsockopt(handle(fd), 0, 9, bytes.baseAddress?.assumingMemoryBound(to: CChar.self), Int32(bytes.count))
        }
        var target = self.address(group, port: port)
        message.withUnsafeBytes { bytes in
            _ = withUnsafePointer(to: &target) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(handle(fd), bytes.baseAddress?.assumingMemoryBound(to: CChar.self), Int32(bytes.count), 0, $0, Int32(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    static func receive(_ fd: Int32, from buffer: inout [UInt8]) -> Datagram {
        var from = sockaddr_in()
        var length = Int32(MemoryLayout<sockaddr_in>.size)
        let capacity = Int32(buffer.count)
        let count = buffer.withUnsafeMutableBytes { bytes in
            withUnsafeMutablePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(handle(fd), bytes.baseAddress?.assumingMemoryBound(to: CChar.self), capacity, 0, $0, &length)
                }
            }
        }
        if count >= 0 { return .message(Int(count), text(UInt32(bigEndian: from.sin_addr.S_un.S_addr))) }
        // A datagram longer than the buffer (10040) is not this service's: the next one is read.
        let code = WSAGetLastError()
        return code == 10060 || code == 10035 || code == 10004 || code == 10040 || code == 10054 ? .nothing : .over
    }
    #else
    // MARK: Linux and macOS

    #if canImport(Glibc)
    private static let stream = Int32(SOCK_STREAM.rawValue)
    private static let datagram = Int32(SOCK_DGRAM.rawValue)
    private static let noSignal = Int32(MSG_NOSIGNAL)
    #else
    private static let stream = SOCK_STREAM
    private static let datagram = SOCK_DGRAM
    private static let noSignal: Int32 = 0
    #endif

    static func start() {}
    static func lastError() -> Int32 { errno }

    private static func address(_ number: UInt32, port: Int) -> sockaddr_in {
        var address = sockaddr_in()
        #if canImport(Darwin)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(port).bigEndian
        address.sin_addr = in_addr(s_addr: number.bigEndian)
        return address
    }

    private static func bound(_ fd: Int32, _ number: UInt32, port: Int) -> Bool {
        var address = address(number, port: port)
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        } == 0
    }

    /// A TCP socket bound to the port and listening (or only bound, to see whether the port is free), or -1 and why.
    static func listener(port: Int, network: Bool, listening: Bool = true) -> (fd: Int32, code: Int32) {
        let fd = socket(AF_INET, stream, 0)
        guard fd >= 0 else { return (-1, errno) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        guard bound(fd, network ? 0 : 0x7F00_0001, port: port), !listening || listen(fd, 64) == 0 else {
            let code = errno
            close(fd)
            return (-1, code)
        }
        return (fd, 0)
    }

    static func accept(_ fd: Int32) -> Accepted {
        var peer = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let client = withUnsafeMutablePointer(to: &peer) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { systemAccept(fd, $0, &length) }
        }
        if client >= 0 {
            quiet(client)
            return .client(client, UInt32(bigEndian: peer.sin_addr.s_addr))
        }
        switch errno {
        case EINTR, ECONNABORTED: return .again
        // Out of descriptors for a moment.
        case EMFILE, ENFILE, ENOBUFS, ENOMEM: return .wait
        default: return .over
        }
    }

    /// Up to `count` bytes; 0 when the other end is done, below 0 when the read failed or timed out.
    static func receive(_ fd: Int32, _ buffer: UnsafeMutableRawPointer, _ count: Int) -> Int {
        var got = recv(fd, buffer, count, 0)
        while got < 0, errno == EINTR { got = recv(fd, buffer, count, 0) }
        return got
    }

    static func send(_ fd: Int32, _ bytes: UnsafeRawPointer, _ count: Int) -> Int {
        var sent = systemSend(fd, bytes, count)
        while sent < 0, errno == EINTR { sent = systemSend(fd, bytes, count) }
        return sent
    }

    static func close(_ fd: Int32) { _ = systemClose(fd) }

    /// No more writes, or with `both` no more reads either: a read that is waiting hears it.
    static func end(_ fd: Int32, both: Bool) { _ = shutdown(fd, Int32(both ? SHUT_RDWR : SHUT_WR)) }

    /// Wakes the thread waiting in `accept` on a listening socket, so it stops and closes the socket.
    static func wake(_ fd: Int32) { end(fd, both: true) }
    static func closeListener(_ fd: Int32) { close(fd) }

    /// How long a read and a write may wait, in seconds; nil leaves one as it is.
    static func timeouts(_ fd: Int32, receive: Int? = nil, send: Int? = nil) {
        if let receive {
            var wait = timeval(tv_sec: receive, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        }
        if let send {
            var wait = timeval(tv_sec: send, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        }
    }

    /// A socket that never raises SIGPIPE on a Mac (Linux says so on each send with MSG_NOSIGNAL instead).
    static func quiet(_ fd: Int32) {
        #if canImport(Darwin)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
    }

    /// A UDP socket on the port that other programs on this machine may share (the system's own mDNS), set up
    /// to speak to a multicast group; reads give up after five seconds.
    static func groupSocket(port: Int) -> (fd: Int32, code: Int32) {
        let fd = socket(AF_INET, datagram, 0)
        guard fd >= 0 else { return (-1, errno) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &on, socklen_t(MemoryLayout<Int32>.size))
        var hops: UInt8 = 255
        setsockopt(fd, Int32(IPPROTO_IP), IP_MULTICAST_TTL, &hops, socklen_t(MemoryLayout<UInt8>.size))
        var loop: UInt8 = 1
        setsockopt(fd, Int32(IPPROTO_IP), IP_MULTICAST_LOOP, &loop, socklen_t(MemoryLayout<UInt8>.size))
        timeouts(fd, receive: 5)
        guard bound(fd, 0, port: port) else {
            let code = errno
            close(fd)
            return (-1, code)
        }
        return (fd, 0)
    }

    /// Listens to the group on the card that has `address`.
    static func join(_ fd: Int32, group: String, on address: String) {
        guard let group = number(group), let own = number(address) else { return }
        var request = ip_mreq()
        request.imr_multiaddr = in_addr(s_addr: group.bigEndian)
        request.imr_interface = in_addr(s_addr: own.bigEndian)
        setsockopt(fd, Int32(IPPROTO_IP), IP_ADD_MEMBERSHIP, &request, socklen_t(MemoryLayout<ip_mreq>.size))
    }

    /// One message to the group, out of the card that has `address`.
    static func send(_ fd: Int32, _ message: [UInt8], group: String, port: Int, from address: String) {
        guard let group = number(group), let own = number(address) else { return }
        var from = in_addr(s_addr: own.bigEndian)
        setsockopt(fd, Int32(IPPROTO_IP), IP_MULTICAST_IF, &from, socklen_t(MemoryLayout<in_addr>.size))
        var target = self.address(group, port: port)
        _ = withUnsafePointer(to: &target) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(fd, message, message.count, noSignal, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }

    static func receive(_ fd: Int32, from buffer: inout [UInt8]) -> Datagram {
        var from = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let count = withUnsafeMutablePointer(to: &from) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buffer, buffer.count, 0, $0, &length) }
        }
        if count >= 0 { return .message(count, text(UInt32(bigEndian: from.sin_addr.s_addr))) }
        return errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR ? .nothing : .over
    }

    #if canImport(Glibc)
    private static func systemAccept(_ fd: Int32, _ address: UnsafeMutablePointer<sockaddr>, _ length: UnsafeMutablePointer<socklen_t>) -> Int32 {
        Glibc.accept(fd, address, length)
    }
    private static func systemSend(_ fd: Int32, _ bytes: UnsafeRawPointer, _ count: Int) -> Int { Glibc.send(fd, bytes, count, noSignal) }
    private static func systemClose(_ fd: Int32) -> Int32 { Glibc.close(fd) }
    #else
    private static func systemAccept(_ fd: Int32, _ address: UnsafeMutablePointer<sockaddr>, _ length: UnsafeMutablePointer<socklen_t>) -> Int32 {
        Darwin.accept(fd, address, length)
    }
    private static func systemSend(_ fd: Int32, _ bytes: UnsafeRawPointer, _ count: Int) -> Int { Darwin.send(fd, bytes, count, noSignal) }
    private static func systemClose(_ fd: Int32) -> Int32 { Darwin.close(fd) }
    #endif
    #endif
}

/// A TCP port this service listens on, on plain sockets (the Mac app uses Network.framework). Each connection
/// is handed to the handler as a `SocketConnection`.
final class SocketListener: @unchecked Sendable {
    private let lock = NSLock()
    private var fd: Int32 = -1
    private var stopped = false

    /// A socket bound to the port and listening: on this machine only, or on every address with `network`.
    static func open(port: Int, network: Bool) throws -> Int32 {
        let opened = SocketCalls.listener(port: port, network: network)
        // Kept as the error number, so the message can name the program holding the port (`PortCheck`).
        guard opened.fd >= 0 else { throw PortFailure(code: opened.code) }
        return opened.fd
    }

    /// The next connection, whether it comes from this machine, and its address; nil when the socket no longer accepts.
    static func accept(_ fd: Int32) -> (client: Int32, local: Bool, peer: String)? {
        while true {
            switch SocketCalls.accept(fd) {
            // 127.0.0.0/8 is this machine.
            case .client(let client, let address): return (client, address >> 24 == 127, SocketCalls.text(address))
            case .again: continue
            // Out of descriptors for a moment: wait rather than spin.
            case .wait: Thread.sleep(forTimeInterval: 0.1)
            case .over: return nil
            }
        }
    }

    func start(port: Int, network: Bool, handler: @escaping @Sendable (SocketConnection) -> Void) throws {
        let fd = try Self.open(port: port, network: network)
        lock.lock()
        self.fd = fd
        lock.unlock()
        let thread = Thread { [self] in
            while let (client, local, peer) = Self.accept(fd) {
                lock.lock()
                let over = stopped
                lock.unlock()
                if over {
                    SocketCalls.close(client)
                    break
                }
                handler(SocketConnection(fd: client, isLocal: local, peer: peer))
            }
            SocketCalls.closeListener(fd)
        }
        thread.name = "tokenmeter.listen.\(port)"
        thread.start()
    }

    /// Stops accepting; connections already open carry on.
    func stop() {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped, fd >= 0 else { return }
        stopped = true
        // Wakes the accept, which then closes the socket.
        SocketCalls.wake(fd)
    }
}

/// One accepted connection. Reads and writes each run in order on a queue of their own, so a slow client holds
/// up nothing else.
final class SocketConnection: ProxyClient, @unchecked Sendable {
    let fd: Int32
    /// Whether the other end is on this machine.
    let isLocal: Bool
    /// The other end's IPv4 address, such as "172.17.0.2".
    let peer: String
    private let reads: DispatchQueue
    private let writes: DispatchQueue

    init(fd: Int32, isLocal: Bool, peer: String = "") {
        self.fd = fd
        self.isLocal = isLocal
        self.peer = peer
        reads = DispatchQueue(label: "tokenmeter.socket.read")
        writes = DispatchQueue(label: "tokenmeter.socket.write")
        // A client that stops reading doesn't hold a write forever.
        SocketCalls.timeouts(fd, send: 60)
    }

    deinit { SocketCalls.close(fd) }

    func receive(maximumLength: Int, _ handler: @escaping @Sendable (Data?, Bool, Bool) -> Void) {
        reads.async { [self] in
            var chunk = [UInt8](repeating: 0, count: max(1, min(maximumLength, 262_144)))
            let capacity = chunk.count
            let count = chunk.withUnsafeMutableBytes { SocketCalls.receive(fd, $0.baseAddress!, capacity) }
            if count > 0 {
                handler(Data(chunk[0..<count]), false, false)
            } else {
                handler(nil, count == 0, count < 0)
            }
        }
    }

    func send(_ data: Data, last: Bool, _ handler: @escaping @Sendable (Bool) -> Void) {
        writes.async { [self] in
            var failed = false
            data.withUnsafeBytes { bytes in
                guard let base = bytes.baseAddress else { return }
                var sent = 0
                while sent < bytes.count {
                    let count = SocketCalls.send(fd, base + sent, bytes.count - sent)
                    if count <= 0 {
                        failed = true
                        break
                    }
                    sent += count
                }
            }
            if last { SocketCalls.end(fd, both: false) }
            handler(failed)
        }
    }

    /// Ends the connection both ways; a read that is waiting hears that the client is gone. The socket itself
    /// is closed when nothing holds the connection any more.
    func cancel() { SocketCalls.end(fd, both: true) }
}

#if canImport(UserNotifications)
/// Alerts from the service on a Mac go to Notification Center. The service runs outside Tokenmeter.app, so it
/// has no bundle to notify as: it asks AppleScript's `display notification`, which shows the alert under
/// Script Editor's name with Tokenmeter as its title. A service that does have a bundle notifies as itself.
/// One that runs outside a login session (a launch daemon) only prints them.
enum DesktopNotification {
    private static let script = "/usr/bin/osascript"
    static var available: Bool { Bundle.main.bundleIdentifier != nil || FileManager.default.isExecutableFile(atPath: script) }

    /// The text as an AppleScript string.
    static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ") + "\""
    }

    static func post(title: String, body: String, id: String) {
        print("Alert: \(title). \(body)")
        guard Bundle.main.bundleIdentifier != nil else {
            guard FileManager.default.isExecutableFile(atPath: script) else { return }
            let task = Process()
            task.executableURL = URL(fileURLWithPath: script)
            task.arguments = ["-e", "display notification \(quoted(body)) with title \"Tokenmeter\" subtitle \(quoted(title))"]
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            try? task.run()
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}
#else
/// Alerts on Linux go to the desktop's notification service through `notify-send` (libnotify), which KDE and
/// every other desktop shows. Where it isn't installed the alert is printed, which puts it in the journal.
enum DesktopNotification {
    private static let command: String? = ["/usr/bin/notify-send", "/usr/local/bin/notify-send", "/run/current-system/sw/bin/notify-send"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    static var available: Bool { command != nil }

    static func post(title: String, body: String, id: String) {
        print("Alert: \(title). \(body)")
        guard let command else { return }
        Task.detached(priority: .utility) {
            _ = try? Kapitsa.runSync(command, ["--app-name=Tokenmeter", "--icon=tokenmeter", title, body], timeout: 5)
        }
    }
}
#endif
#endif
