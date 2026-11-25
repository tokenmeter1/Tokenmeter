import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// `tokenmeter mcp-wrap --name <server> -- <command> [arguments…]`: the MCP Proxy for a server that is a local
/// command. An agent's settings start this in place of the server's own command; it starts that command, passes
/// everything between the agent and it through untouched, and times each `tools/call` on the way (`MCPSniffer`).
/// What it saw is reported like an agent's reporter does: a line appended under `~/.tokenmeter/reports/`, or a
/// post to Tokenmeter's machine where its setup script set this one up to report over the network. Reporting
/// never holds the pipe up and never fails the server.
enum MCPWrap {
    static let usage = """
    usage: tokenmeter mcp-wrap --name <server> [--client <agent>] -- <command> [arguments…]

    Starts an MCP server that is a local command and times its tool calls for Tokenmeter. Put it in front of
    the command in your agent's MCP settings; --name is the name those settings give the server.
    """

    /// What the command line asks for; nil when it isn't well formed.
    static func parse(_ arguments: [String]) -> (name: String, client: String, command: [String])? {
        var name = "", client = "", index = 0
        while index < arguments.count {
            switch arguments[index] {
            case "--name" where index + 1 < arguments.count: index += 1; name = arguments[index]
            case "--client" where index + 1 < arguments.count: index += 1; client = arguments[index]
            case "--":
                let command = Array(arguments[(index + 1)...])
                let plain = name.trimmingCharacters(in: .whitespacesAndNewlines)
                return plain.isEmpty || plain.contains("__") || command.isEmpty ? nil : (String(plain.prefix(80)), client, command)
            default: return nil
            }
            index += 1
        }
        return nil
    }

    /// Where reports go, as the reporters decide it: the environment, then `~/.tokenmeter/reporter.json`.
    struct Outlet {
        var folder: String
        var machine = ""
        var url = ""
        var key = ""

        static func current(environment: [String: String] = ProcessInfo.processInfo.environment,
                            home: String? = nil) -> Outlet {
            // The home folder the agent started this in, as the reporters read it.
            let home = home ?? environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
            let setup = (try? Data(contentsOf: URL(fileURLWithPath: home + "/.tokenmeter/reporter.json")))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            func value(_ variable: String, _ key: String) -> String { environment[variable] ?? (setup[key] as? String) ?? "" }
            let folder = value("TOKENMETER_REPORTS_DIR", "reportsDir")
            return Outlet(folder: folder.isEmpty ? home + "/.tokenmeter/reports" : folder, machine: value("TOKENMETER_MACHINE", "machine"),
                          url: value("TOKENMETER_URL", "url"), key: value("TOKENMETER_KEY", "key"))
        }

        func send(_ lines: Data) {
            if !url.isEmpty, let place = URL(string: url.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/v1/agent-reports") {
                var request = URLRequest(url: place)
                request.httpMethod = "POST"
                request.timeoutInterval = 3
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
                request.httpBody = lines
                URLSession.shared.dataTask(with: request).resume()
                return
            }
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let path = folder + "/mcp-wrap.jsonl"
            if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
            guard let handle = FileHandle(forWritingAtPath: path) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: lines)
        }
    }

    /// Runs the command until it ends and returns its exit code.
    static func run(_ arguments: [String]) -> Int32 {
        guard let asked = parse(arguments) else {
            FileHandle.standardError.write(Data((usage + "\n").utf8))
            return 64
        }
        let process = Process()
        #if os(Windows)
        // The command is found the way a console would find it (npx is npx.cmd there).
        process.executableURL = URL(fileURLWithPath: LinuxSystem.command("cmd.exe"))
        process.arguments = ["/d", "/c"] + asked.command
        #else
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = asked.command
        #endif
        let toServer = Pipe(), fromServer = Pipe()
        process.standardInput = toServer
        process.standardOutput = fromServer
        process.standardError = FileHandle.standardError
        do { try process.run() } catch {
            FileHandle.standardError.write(Data("tokenmeter mcp-wrap: couldn't start \(asked.command[0]): \(error.localizedDescription)\n".utf8))
            return 127
        }
        // The agent stopping this stops the server too.
        #if !os(Windows)
        signal(SIGPIPE, SIG_IGN)
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { process.terminate() }
            source.resume()
            sources.append(source)
        }
        #endif

        let watch = Watch()
        let outlet = Outlet.current()
        let reports = DispatchQueue(label: "tokenmeter.mcp-wrap.reports", qos: .utility)
        let session = "wrap-\(ProcessInfo.processInfo.processIdentifier)-\(Int(Date().timeIntervalSince1970))"
        func report() {
            let (calls, named) = watch.with { ($0.take(), $0.client) }
            let client = named.isEmpty ? asked.client : named
            guard !calls.isEmpty else { return }
            reports.async {
                var lines = Data()
                for call in calls {
                    lines.append(MCPReports.lines(call, server: asked.name, client: client, session: session, via: "mcp-wrap", machine: outlet.machine, roundTripMs: 0))
                }
                outlet.send(lines)
            }
        }

        let input = Thread {
            let from = FileHandle.standardInput, to = toServer.fileHandleForWriting
            while true {
                let data = from.availableData
                if data.isEmpty { break }
                watch.with { $0.read(toServer: data) }
                do { try to.write(contentsOf: data) } catch { break }
            }
            try? to.close()
        }
        input.start()
        let from = fromServer.fileHandleForReading, out = FileHandle.standardOutput
        while true {
            let data = from.availableData
            if data.isEmpty { break }
            do { try out.write(contentsOf: data) } catch { break }
            watch.with { $0.read(fromServer: data) }
            report()
        }
        process.waitUntilExit()
        watch.with { $0.finish() }
        report()
        reports.sync {}
        // A report on its way over the network gets a moment to leave.
        if !outlet.url.isEmpty { Thread.sleep(forTimeInterval: 0.3) }
        return process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus
    }

    /// The sniffer, shared by the thread reading the agent and the one reading the server.
    private final class Watch: @unchecked Sendable {
        private let lock = NSLock()
        private var sniffer = MCPSniffer()

        func with<Result>(_ body: (inout MCPSniffer) -> Result) -> Result {
            lock.lock()
            defer { lock.unlock() }
            return body(&sniffer)
        }
    }

    #if !os(Windows)
    nonisolated(unsafe) private static var sources: [DispatchSourceSignal] = []
    #endif
}
