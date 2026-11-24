#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(CRT)
import CRT
#endif
import Foundation
#if canImport(Network)
import Network
#endif

/// Why a port can't be listened on, in words that say what happened and what to do, and a free port to use instead
/// when the trouble is that the port is taken: "Port 9000 is used by llama-server (process 4121), so the proxy
/// can't listen there. Port 9001 is free." with a "Use 9001 Instead" button beside it.
struct PortProblem: Equatable, Sendable, Codable {
    let port: Int
    let text: String
    /// A free port near it to offer instead; nil when another port wouldn't help.
    let suggestion: Int?

    /// The button's words for the suggestion: "Use 9001 Instead".
    var action: String? { suggestion.map { "Use \(String($0)) Instead" } }
}

/// Questions about TCP ports that turn "Address already in use" into a sentence with a way out.
enum PortCheck {
    /// The program listening on a port of this machine, such as "llama-server (process 4121)"; nil when nothing
    /// this user can see listens there (a program of another user is not seen without elevated rights).
    static func holder(_ port: Int) -> String? {
        let pid = SystemProcess.listener(port)
        guard pid > 0 else { return nil }
        let name = SystemProcess.name(of: pid)
        if pid == HostCalls.processID { return "Tokenmeter itself" }
        return name.isEmpty ? "process \(pid)" : "\(name) (process \(pid))"
    }

    /// Whether a port can be listened on now: on every address with `network`, or this machine only.
    static func isFree(_ port: Int, network: Bool = true) -> Bool {
        guard (1...65535).contains(port) else { return false }
        #if os(Windows)
        let tried = SocketCalls.listener(port: port, network: network, listening: false)
        if tried.fd >= 0 { SocketCalls.close(tried.fd) }
        return tried.fd >= 0
        #else
        #if canImport(Darwin)
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        #else
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        #if canImport(Darwin)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        address.sin_port = in_port_t(port).bigEndian
        address.sin_addr = in_addr(s_addr: network ? 0 : inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        return bound == 0
        #endif
    }

    /// The first free port after `port` (from 1024 up), skipping `avoiding` (ports Tokenmeter has promised to
    /// something else, such as its other proxies); nil when none is free in the next hundred.
    static func freePort(after port: Int, network: Bool = true, avoiding: Set<Int> = [],
                         free: (Int, Bool) -> Bool = { isFree($0, network: $1) }) -> Int? {
        var candidate = max(port, 1023) + 1
        while candidate <= min(65535, max(port, 1023) + 100) {
            if !avoiding.contains(candidate), free(candidate, network) { return candidate }
            candidate += 1
        }
        return nil
    }

    /// The errno in a listener's error: POSIX codes from Network.framework or this app's own sockets.
    static func code(of error: Error) -> Int32? {
        if let failure = error as? PortFailure { return failure.code }
        #if canImport(Network)
        if let error = error as? NWError, case .posix(let code) = error { return code.rawValue }
        #endif
        let ns = error as NSError
        return ns.domain == NSPOSIXErrorDomain ? Int32(ns.code) : nil
    }

    /// What to say when `what` ("the proxy", "the status endpoint") couldn't listen on `port`.
    /// `code` is the errno (EADDRINUSE, EACCES…), `detail` the system's own words for anything else.
    static func problem(port: Int, code: Int32?, detail: String, what: String, network: Bool, avoiding: Set<Int> = [],
                        holder: (Int) -> String? = { PortCheck.holder($0) },
                        free: (Int, Bool) -> Bool = { isFree($0, network: $1) }) -> PortProblem {
        let shown = String(port)
        switch code {
        case EADDRINUSE?:
            let next = freePort(after: port, network: network, avoiding: avoiding.union([port]), free: free)
            let who = holder(port)
            var text = who.map { "Port \(shown) is used by \($0), so \(what) can't listen there." }
                ?? "Port \(shown) is already used by another program, so \(what) can't listen there."
            if who == "Tokenmeter itself" { text = "Port \(shown) is already used by another part of Tokenmeter, so \(what) can't listen there." }
            text += next.map { " Port \(String($0)) is free." } ?? " Pick another port, or stop the program using it."
            return PortProblem(port: port, text: text, suggestion: next)
        case EACCES?:
            let next = freePort(after: max(port, 1023), network: network, avoiding: avoiding, free: free)
            return PortProblem(port: port, text: "Port \(shown) needs administrator rights to open. Ports from 1024 up don't"
                                   + (next.map { "; \(String($0)) is free." } ?? "."), suggestion: next)
        case EADDRNOTAVAIL?:
            return PortProblem(port: port, text: "This machine has no network address \(what) can listen on right now. Check the network connection, then switch \(what) off and on again.",
                               suggestion: nil)
        default:
            let words = detail.trimmingCharacters(in: CharacterSet(charactersIn: ". \n"))
            return PortProblem(port: port, text: "Port \(shown) can't be opened for \(what)" + (words.isEmpty ? "." : ": \(words)."),
                               suggestion: nil)
        }
    }

    /// The same from the error a listener threw.
    static func problem(port: Int, error: Error, what: String, network: Bool, avoiding: Set<Int> = []) -> PortProblem {
        problem(port: port, code: code(of: error), detail: error.localizedDescription, what: what, network: network, avoiding: avoiding)
    }
}

/// A socket call that failed, with its errno, so `PortCheck` can tell a port in use from one that needs rights.
struct PortFailure: LocalizedError {
    let code: Int32
    var errorDescription: String? {
        let words: UnsafeMutablePointer<CChar>? = strerror(code)
        return (words.map { String(cString: $0) } ?? "error \(code)") + "."
    }
}
