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
///
/// `--host <name>` asks another machine's Tokenmeter and `--port <n>` another port.
enum CommandLineTool {
    static let commands = ["status", "tps", "metrics", "help", "--help", "-h"]

    /// Whether these arguments are a command rather than a normal launch of the app.
    static func handles(_ arguments: [String]) -> Bool {
        arguments.count > 1 && commands.contains(arguments[1])
    }

    static let usage = """
    usage: tokenmeter <command> [--host <name>] [--port <n>]

      status [--json]   the machine, then a line per server (or the status JSON)
      tps               tokens per second now, as a bare number
      metrics           the figures in the Prometheus text format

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
