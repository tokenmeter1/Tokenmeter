import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The `tokenmeter` command: the app's own binary, run with arguments, asks the running app's status endpoint
/// and prints the answer instead of opening a window. Link it into your path to use it by name:
///
///     ln -s /Applications/Tokenmeter.app/Contents/MacOS/Tokenmeter /usr/local/bin/tokenmeter
///
///     tokenmeter status            the machine, then a line per server
///     tokenmeter status --json     the status JSON
///     tokenmeter tps               tokens per second now, as a bare number (for a status bar)
///     tokenmeter metrics           the Prometheus text
///     tokenmeter mcp               an MCP server on standard input and output, for coding agents (`MCPBridge`)
///
/// `--host <name>` asks another machine's Tokenmeter and `--port <n>` another port.
enum CommandLineTool {
    static let commands = ["status", "tps", "metrics", "mcp", "help", "--help", "-h"]

    /// Whether these arguments are a command rather than a normal launch of the app.
    static func handles(_ arguments: [String]) -> Bool {
        arguments.count > 1 && commands.contains(arguments[1])
    }

    static let usage = """
    usage: tokenmeter <command> [--host <name>] [--port <n>]

      status [--json]   the machine, then a line per server (or the status JSON)
      tps               tokens per second now, as a bare number
      metrics           the figures in the Prometheus text format
      mcp               an MCP server on standard input and output, for coding agents

    Reads the status endpoint of a running Tokenmeter (Settings › General › Status Endpoint).
    """

    /// Runs the command and returns the exit code.
    static func run(_ arguments: [String]) -> Int32 {
        let command = arguments[1]
        if ["help", "--help", "-h"].contains(command) { print(usage); return 0 }
        var host = "127.0.0.1", port = StatusReport.defaultPort, json = false
        var index = 2
        while index < arguments.count {
            switch arguments[index] {
            case "--json": json = true
            case "--host" where index + 1 < arguments.count: index += 1; host = arguments[index]
            case "--port" where index + 1 < arguments.count:
                index += 1
                guard let value = Int(arguments[index]), (1...65535).contains(value) else { return fail("--port takes a number from 1 to 65535.") }
                port = value
            default: return fail("Unknown option \(arguments[index]).\n\n\(usage)")
            }
            index += 1
        }
        if command == "mcp" { return MCPBridge(port: port).run() }
        let path = command == "metrics" ? "/metrics" : "/status"
        guard let data = fetch(host: host, port: port, path: path) else {
            return fail("No answer from Tokenmeter at \(host):\(port). Is it running, with the status endpoint switched on in Settings › General?")
        }
        if command == "metrics" {
            print(String(decoding: data, as: UTF8.self), terminator: "")
            return 0
        }
        guard let report = try? StatusReport.decoder.decode(StatusReport.self, from: data) else {
            return fail("\(host):\(port) answered, but not with Tokenmeter's status.")
        }
        switch command {
        case "tps": print(String(format: "%.1f", report.totals.throughput))
        default: print(json ? String(decoding: report.json(pretty: true), as: UTF8.self) : report.text(), terminator: json ? "\n" : "")
        }
        return 0
    }

    private static func fail(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        return 1
    }

    /// One blocking GET; the command has nothing else to do while it waits.
    private static func fetch(host: String, port: Int, path: String) -> Data? {
        let name = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        guard let url = URL(string: "http://\(name):\(port)\(path)") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 3
        let done = DispatchSemaphore(value: 0)
        let result = SendableBox<Data?>(nil)
        URLSession.shared.dataTask(with: request) { data, response, _ in
            if (response as? HTTPURLResponse)?.statusCode == 200 { result.value = data }
            done.signal()
        }.resume()
        done.wait()
        return result.value
    }
}

/// `tokenmeter mcp`: an MCP server on standard input and output, for agents that start their servers as a
/// command. Each message is passed to the running Tokenmeter's `POST /mcp` and its answer printed. While
/// Tokenmeter doesn't answer, the handshake and tool list are answered here, `report_task` still writes to the
/// reports folder, and the other tools say Tokenmeter isn't running.
struct MCPBridge {
    let port: Int
    /// Header naming the agent, for a server that doesn't know this bridge's session (it started after the bridge).
    static let agentHeader = "x-tokenmeter-agent"

    func run() -> Int32 {
        var session: String?
        var agent = MCP.agentName(nil)
        let ownSession = UUID().uuidString
        while let line = readLine(strippingNewline: true) {
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            guard let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else {
                write(MCP.error(nil, -32700, "Each line must be one JSON-RPC message as a JSON object."))
                continue
            }
            if message["method"] as? String == "initialize" {
                let info = (message["params"] as? [String: Any])?["clientInfo"] as? [String: Any]
                agent = MCP.agentName(info?["name"] as? String)
            }
            if let (code, body, newSession) = post(Data(line.utf8), session: session, agent: agent), code != 404, code != 403 {
                if let newSession { session = newSession }
                if code == 200 || code == 400, !body.isEmpty {
                    FileHandle.standardOutput.write(body)
                    FileHandle.standardOutput.write(Data("\n".utf8))
                }
                continue
            }
            // Tokenmeter isn't answering, or is from before its MCP server.
            if let answer = offline(message, agent: agent, session: session ?? ownSession) { write(answer) }
        }
        return 0
    }

    func offline(_ message: [String: Any], agent: String, session: String) -> [String: Any]? {
        if let answer = MCP.common(message) { return answer }
        guard let id = message["id"], message["method"] as? String == "tools/call" else { return nil }
        let params = message["params"] as? [String: Any] ?? [:]
        let text: String, failed: Bool
        if params["name"] as? String == "report_task" {
            (text, failed) = MCP.reportTask(params["arguments"] as? [String: Any] ?? [:], agent: agent, session: session)
        } else {
            text = "Tokenmeter isn't answering on port \(port). Start it (on Linux: systemctl --user start tokenmeter; on a Mac, open Tokenmeter and switch on Settings › General › Status Endpoint)."
            failed = true
        }
        return MCP.result(id, ["content": [["type": "text", "text": text]], "isError": failed])
    }

    private func write(_ object: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
        data.append(0x0A)
        FileHandle.standardOutput.write(data)
    }

    /// One blocking post: the status code, the body, and the session id the answer gave, if any; nil when
    /// nothing answered.
    private func post(_ body: Data, session: String?, agent: String) -> (Int, Data, String?)? {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(MCP.path)") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(agent, forHTTPHeaderField: Self.agentHeader)
        if let session { request.setValue(session, forHTTPHeaderField: "Mcp-Session-Id") }
        let done = DispatchSemaphore(value: 0)
        let result = SendableBox<(Int, Data, String?)?>(nil)
        URLSession.shared.dataTask(with: request) { data, response, _ in
            if let http = response as? HTTPURLResponse {
                let session = http.allHeaderFields.first { ($0.key as? String)?.lowercased() == MCP.sessionHeader }?.value as? String
                result.value = (http.statusCode, data ?? Data(), session)
            }
            done.signal()
        }.resume()
        done.wait()
        return result.value
    }
}
