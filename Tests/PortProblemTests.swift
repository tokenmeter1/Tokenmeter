import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Port errors that say what happened and offer a way out (U8).
extension Tests {
    static func portProblems() {
        let held = PortCheck.problem(port: 9000, code: EADDRINUSE, detail: "Address already in use", what: "the Engine Proxy", network: false,
                                     avoiding: [9001], holder: { _ in "llama-server (process 4121)" }, free: { port, _ in port != 9002 })
        equal(held.text, "Port 9000 is used by llama-server (process 4121), so the Engine Proxy can't listen there. Port 9003 is free.",
              "a taken port names the program on it and the next free port, skipping other proxies' and busy ones")
        equal(held.suggestion, 9003, "and offers that port")
        equal(held.action, "Use 9003 Instead", "as a button")

        let unseen = PortCheck.problem(port: 7733, code: EADDRINUSE, detail: "", what: "the status endpoint", network: true,
                                       holder: { _ in nil }, free: { _, _ in false })
        expect(unseen.text.hasPrefix("Port 7733 is already used by another program"), "a holder that can't be seen is still said to be there")
        expect(unseen.suggestion == nil && unseen.text.hasSuffix("stop the program using it."), "with no free port nearby it says what else to do")

        let low = PortCheck.problem(port: 80, code: EACCES, detail: "Permission denied", what: "the Engine Proxy", network: false,
                                    holder: { _ in nil }, free: { _, _ in true })
        equal(low.suggestion, 1024, "a port that needs rights is offered the first one that doesn't")
        expect(low.text.contains("administrator rights"), "and says why")

        let other = PortCheck.problem(port: 9000, code: EINVAL, detail: "Invalid argument.", what: "the Engine Proxy", network: false,
                                      holder: { _ in nil }, free: { _, _ in true })
        equal(other.text, "Port 9000 can't be opened for the Engine Proxy: Invalid argument.", "anything else keeps the system's words")
        expect(other.suggestion == nil, "and offers no port that wouldn't help")

        equal(PortCheck.code(of: PortFailure(code: EADDRINUSE)), EADDRINUSE, "this app's sockets keep the errno")
        equal(PortCheck.freePort(after: 65_530, free: { _, _ in false }), nil, "no free port past the end")

        // A real socket: a port this test holds is not free, and the message names this process.
        #if canImport(Darwin)
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        #else
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        #if canImport(Darwin)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, length) } }
        listen(fd, 1)
        _ = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) } }
        let port = Int(UInt16(bigEndian: address.sin_port))
        expect(port > 0 && !PortCheck.isFree(port, network: false), "a port this test listens on isn't free")
        close(fd)
    }
}
