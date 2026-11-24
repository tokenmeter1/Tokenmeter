#if os(Linux) || TOKENMETER_SERVICE
import Foundation
#if canImport(Glibc)
import Glibc
#else
import Darwin
#endif
#if canImport(UserNotifications)
import UserNotifications
#endif

/// The socket calls whose names or constants differ between Linux (Glibc) and macOS (Darwin), so the service
/// builds on both. On a Mac a write to a closed socket would raise SIGPIPE, which the service ignores.
enum SocketCalls {
    #if canImport(Glibc)
    static let stream = Int32(SOCK_STREAM.rawValue)
    static let noSignal = Int32(MSG_NOSIGNAL)
    static func accept(_ fd: Int32, _ address: UnsafeMutablePointer<sockaddr>, _ length: UnsafeMutablePointer<socklen_t>) -> Int32 {
        Glibc.accept(fd, address, length)
    }
    static func send(_ fd: Int32, _ bytes: UnsafeRawPointer, _ count: Int) -> Int { Glibc.send(fd, bytes, count, noSignal) }
    #else
    static let stream = SOCK_STREAM
    static let noSignal: Int32 = 0
    static func accept(_ fd: Int32, _ address: UnsafeMutablePointer<sockaddr>, _ length: UnsafeMutablePointer<socklen_t>) -> Int32 {
        Darwin.accept(fd, address, length)
    }
    static func send(_ fd: Int32, _ bytes: UnsafeRawPointer, _ count: Int) -> Int { Darwin.send(fd, bytes, count, noSignal) }
    #endif

    /// A socket that never raises SIGPIPE on a Mac (Linux says so on each send with MSG_NOSIGNAL instead).
    static func quiet(_ fd: Int32) {
        #if canImport(Darwin)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
    }
}

/// A TCP port this service listens on, on plain sockets (the Mac app uses Network.framework). Each connection
/// is handed to the handler as a `SocketConnection`.
final class SocketListener: @unchecked Sendable {
    struct Failure: LocalizedError { let errorDescription: String? }

    private let lock = NSLock()
    private var fd: Int32 = -1
    private var stopped = false

    /// A socket bound to the port and listening: on this machine only, or on every address with `network`.
    static func open(port: Int, network: Bool) throws -> Int32 {
        let fd = socket(AF_INET, SocketCalls.stream, 0)
        guard fd >= 0 else { throw Failure(errorDescription: String(cString: strerror(errno)) + ".") }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        #if canImport(Darwin)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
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
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { SocketCalls.accept(fd, $0, &length) }
            }
            if client >= 0 {
                SocketCalls.quiet(client)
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
                    let count = SocketCalls.send(fd, base + sent, bytes.count - sent)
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
