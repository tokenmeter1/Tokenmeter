import Foundation

/// Reads the tool calls off an MCP conversation as it passes by, in either direction, without keeping any of it:
/// of a `tools/call` only the tool's name, when it was asked and answered, how many bytes went each way and
/// whether it failed; of the handshake only the client's name. Arguments and results are never held beyond the
/// line they arrive on. Used by the MCP Proxy (HTTP, one exchange at a time) and by `tokenmeter mcp-wrap` (a
/// local command's pipe, for as long as it runs).
struct MCPSniffer {
    /// One finished tool call.
    struct Call: Equatable {
        var tool: String
        var start: Date
        var end: Date
        var ok: Bool
        /// Bytes of the request and of the answer, as JSON.
        var bytesIn: Int
        var bytesOut: Int
    }

    /// The client's name from its `initialize` ("claude-code"), once seen.
    private(set) var client = ""
    /// Calls asked and not answered yet, by JSON-RPC id.
    private var open: [String: (tool: String, start: Date, bytes: Int)] = [:]
    /// Calls answered since `take()` was last called.
    private var done: [Call] = []
    /// What is left of a stream's last line, per direction.
    private var requestTail = Data()
    private var responseTail = Data()
    /// A line longer than this isn't looked at (a large result); its call still ends when its id is found at the
    /// line's start.
    static let lineLimit = 8_000_000

    var waiting: Int { open.count }

    /// The finished calls, handed over once.
    mutating func take() -> [Call] {
        defer { done = [] }
        return done
    }

    /// Calls still open when the conversation ends count as failed, ending then.
    mutating func finish(at now: Date = Date()) {
        for (_, call) in open.sorted(by: { $0.value.start < $1.value.start }) {
            done.append(Call(tool: call.tool, start: call.start, end: max(now, call.start), ok: false, bytesIn: call.bytes, bytesOut: 0))
        }
        open = [:]
    }

    // MARK: Whole messages (an HTTP body)

    /// What the client sent: one JSON-RPC message or a batch.
    mutating func read(request body: Data, at now: Date = Date()) {
        guard let json = try? JSONSerialization.jsonObject(with: body) else { return }
        let messages = (json as? [[String: Any]]) ?? (json as? [String: Any]).map { [$0] } ?? []
        for message in messages { asked(message, bytes: messages.count == 1 ? body.count : Self.size(message), at: now) }
    }

    /// What the server answered, as it arrives: a JSON body, or an event stream of `data:` lines.
    mutating func read(response data: Data, eventStream: Bool, at now: Date = Date()) {
        guard eventStream else { return responseTail.append(data) }
        for line in Self.lines(data, tail: &responseTail) { event(line, at: now) }
    }

    /// The end of an answer that wasn't an event stream: its body is one message or a batch.
    mutating func endResponse(at now: Date = Date()) {
        defer { responseTail = Data() }
        guard !responseTail.isEmpty, responseTail.count <= Self.lineLimit,
              let json = try? JSONSerialization.jsonObject(with: responseTail) else { return }
        let messages = (json as? [[String: Any]]) ?? (json as? [String: Any]).map { [$0] } ?? []
        for message in messages { answered(message, bytes: messages.count == 1 ? responseTail.count : Self.size(message), at: now) }
    }

    // MARK: Lines (a local command's pipe)

    /// Bytes on their way to the server's standard input: a JSON-RPC message a line.
    mutating func read(toServer data: Data, at now: Date = Date()) {
        for line in Self.lines(data, tail: &requestTail) {
            guard let message = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
            asked(message, bytes: line.count, at: now)
        }
    }

    /// Bytes from the server's standard output.
    mutating func read(fromServer data: Data, at now: Date = Date()) {
        for line in Self.lines(data, tail: &responseTail) {
            guard let message = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
            answered(message, bytes: line.count, at: now)
        }
    }

    // MARK: Reading

    /// The whole lines in `tail` followed by `data`; what is left after the last one stays in `tail`.
    private static func lines(_ data: Data, tail: inout Data) -> [Data] {
        var buffer = tail
        buffer.append(data)
        var found: [Data] = []
        while let end = buffer.firstIndex(of: 0x0A) {
            var line = Data(buffer[buffer.startIndex..<end])
            if line.last == 0x0D { line.removeLast() }
            buffer = Data(buffer[buffer.index(after: end)...])
            if !line.isEmpty, line.count <= Self.lineLimit { found.append(line) }
        }
        // A line that never ends isn't kept growing.
        tail = buffer.count > Self.lineLimit ? Data() : buffer
        return found
    }

    private mutating func event(_ line: Data, at now: Date) {
        guard line.starts(with: Data("data:".utf8)) else { return }
        let payload = Data(line.dropFirst(5).drop { $0 == 0x20 })
        guard let message = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] else { return }
        answered(message, bytes: payload.count, at: now)
    }

    private static func size(_ message: [String: Any]) -> Int { (try? JSONSerialization.data(withJSONObject: message))?.count ?? 0 }

    private static func key(_ id: Any?) -> String? {
        if let text = id as? String { return "s:" + text }
        if let number = id as? NSNumber { return "n:\(number)" }
        return nil
    }

    private mutating func asked(_ message: [String: Any], bytes: Int, at now: Date) {
        guard let method = message["method"] as? String else { return }
        let params = message["params"] as? [String: Any]
        if method == "initialize", let info = params?["clientInfo"] as? [String: Any], let name = info["name"] as? String {
            client = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        }
        guard method == "tools/call", let id = Self.key(message["id"]), let tool = params?["name"] as? String, !tool.isEmpty else { return }
        open[id] = (String(tool.prefix(80)), now, bytes)
        // A client that never hears back doesn't fill the table.
        if open.count > 500, let oldest = open.min(by: { $0.value.start < $1.value.start }) { open[oldest.key] = nil }
    }

    private mutating func answered(_ message: [String: Any], bytes: Int, at now: Date) {
        guard message["method"] == nil, let id = Self.key(message["id"]), let call = open.removeValue(forKey: id) else { return }
        let failed = message["error"] != nil || ((message["result"] as? [String: Any])?["isError"] as? Bool) == true
        done.append(Call(tool: call.tool, start: call.start, end: max(now, call.start), ok: !failed, bytesIn: call.bytes, bytesOut: bytes))
    }
}

/// What the MCP Proxy and `tokenmeter mcp-wrap` report about a call: ordinary `tool_start` and `tool_end` report
/// lines (format 2), named the way agents name MCP tools, marked with how they were seen.
enum MCPReports {
    /// The agent's name for a client's handshake name: lowercase, with dashes ("Claude Code" is "claude-code").
    static func agent(_ client: String) -> String {
        let folded = client.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let name = String(folded).split(separator: "-").joined(separator: "-")
        return name.isEmpty ? "mcp-client" : String(name.prefix(60))
    }

    /// The two report lines of a call, each ending in a newline.
    static func lines(_ call: MCPSniffer.Call, server: String, client: String, session: String, via: String, machine: String = "") -> Data {
        let tool = "mcp__\(server)__\(call.tool)"
        let id = "\(via)-\(Int(call.start.timeIntervalSince1970 * 1000))-\(abs(tool.hashValue) % 100_000)"
        var common: [String: Any] = ["v": 2, "agent": agent(client), "tool": tool, "callId": id, "via": via]
        if !session.isEmpty { common["session"] = String(session.prefix(80)) }
        if !machine.isEmpty { common["machine"] = machine }
        var start = common, end = common
        start["event"] = "tool_start"
        start["time"] = Int(call.start.timeIntervalSince1970 * 1000)
        end["event"] = "tool_end"
        end["time"] = Int(call.end.timeIntervalSince1970 * 1000)
        end["ok"] = call.ok
        end["bytesIn"] = call.bytesIn
        end["bytesOut"] = call.bytesOut
        var data = Data()
        for object in [start, end] {
            guard let line = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { continue }
            data.append(line)
            data.append(0x0A)
        }
        return data
    }
}
