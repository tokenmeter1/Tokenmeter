#if os(Linux)
import Foundation
import Glibc

/// A TCP port this service listens on, on plain sockets (the Mac app uses Network.framework). Each connection
/// is handed to the handler as a `SocketConnection`.
final class SocketListener: @unchecked Sendable {
    struct Failure: LocalizedError { let errorDescription: String? }

    private let lock = NSLock()
    private var fd: Int32 = -1
    private var stopped = false

    /// A socket bound to the port and listening: on this machine only, or on every address with `network`.
    static func open(port: Int, network: Bool) throws -> Int32 {
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        guard fd >= 0 else { throw Failure(errorDescription: String(cString: strerror(errno)) + ".") }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(port).bigEndian
        address.sin_addr = in_addr(s_addr: network ? 0 : inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(fd, 64) == 0 else {
            // Kept as the errno, so the message can name the program holding the port (`PortCheck`).
            let code = errno
            close(fd)
            throw PortFailure(code: code)
        }
        return fd
    }

    /// The next connection, whether it comes from this machine, and its address; nil when the socket no longer accepts.
    static func accept(_ fd: Int32) -> (client: Int32, local: Bool, peer: String)? {
        while true {
            var peer = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let client = withUnsafeMutablePointer(to: &peer) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Glibc.accept(fd, $0, &length) }
            }
            if client >= 0 {
                // 127.0.0.0/8, in network byte order.
                let address = UInt32(bigEndian: peer.sin_addr.s_addr)
                let text = [24, 16, 8, 0].map { String((address >> UInt32($0)) & 0xFF) }.joined(separator: ".")
                return (client, address >> 24 == 127, text)
            }
            switch errno {
            case EINTR, ECONNABORTED: continue
            // Out of descriptors for a moment: wait rather than spin.
            case EMFILE, ENFILE, ENOBUFS, ENOMEM: usleep(100_000)
            default: return nil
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
                    close(client)
                    break
                }
                handler(SocketConnection(fd: client, isLocal: local, peer: peer))
            }
            close(fd)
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
        shutdown(fd, Int32(SHUT_RDWR))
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
        var wait = timeval(tv_sec: 60, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
    }

    deinit { close(fd) }

    func receive(maximumLength: Int, _ handler: @escaping @Sendable (Data?, Bool, Bool) -> Void) {
        reads.async { [self] in
            var chunk = [UInt8](repeating: 0, count: max(1, min(maximumLength, 262_144)))
            var count = recv(fd, &chunk, chunk.count, 0)
            while count < 0, errno == EINTR { count = recv(fd, &chunk, chunk.count, 0) }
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
                    let count = Glibc.send(fd, base + sent, bytes.count - sent, Int32(MSG_NOSIGNAL))
                    if count < 0, errno == EINTR { continue }
                    if count <= 0 {
                        failed = true
                        break
                    }
                    sent += count
                }
            }
            if last { shutdown(fd, Int32(SHUT_WR)) }
            handler(failed)
        }
    }

    /// Ends the connection both ways; a read that is waiting hears that the client is gone. The socket itself
    /// is closed when nothing holds the connection any more.
    func cancel() { shutdown(fd, Int32(SHUT_RDWR)) }
}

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
