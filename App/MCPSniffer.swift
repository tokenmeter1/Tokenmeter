import Foundation

/// Reads the tool calls off an MCP conversation as it passes by, in either direction, without keeping any of it:
/// of a `tools/call` only the tool's name, when it was asked and answered, how many bytes went each way and
/// whether it failed; of the handshake only the client's name. Arguments and results are never held beyond the
/// line they arrive on. Used by the MCP Proxy (HTTP, one exchange at a time) and by `tokenmeter mcp-wrap` (a
/// local command's pipe, for as long as it runs).
///
/// It also notes when each answer began to arrive, so a call's time splits into waiting for the first byte of
/// the answer and the answer coming in: a slow tool, or a large answer. An answer too large to read (over
/// `lineLimit`) still ends its call, with its size counted: its id is found near its start or its end.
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
        /// The call's JSON-RPC id, as "n:7" or "s:abc": the same on every MCP Proxy it passes through.
        var rpc = ""
        /// From the call being asked to the first byte of its answer, and from that byte to the answer's last, in
        /// milliseconds; nil for a call that ended unanswered. Progress messages before the answer count as
        /// waiting for it.
        var firstMs: Double? = nil
        var backMs: Double? = nil
    }

    /// The client's name from its `initialize` ("claude-code"), once seen.
    private(set) var client = ""
    /// Calls asked and not answered yet, by JSON-RPC id.
    private var open: [String: (tool: String, start: Date, bytes: Int)] = [:]
    /// Calls answered since `take()` was last called.
    private var done: [Call] = []
    /// Calls asked since `takeAsked()` was last called: what the Agents Live card shows running.
    struct Asked: Equatable {
        var tool: String
        var start: Date
        var rpc: String
    }
    private var asked: [Asked] = []
    /// What is left of a stream's last line, per direction; an HTTP answer's body.
    private var requestLines = Lines()
    private var responseLines = Lines()
    private var body = Lines()
    /// A line or body longer than this isn't parsed (a large result); its size still counts and its call still
    /// ends, by the id found in its first or last bytes.
    static let lineLimit = 8_000_000
    /// How much of a line too long to parse is kept to find its id: from its start and from its end.
    static let edge = 4096

    var waiting: Int { open.count }

    /// The finished calls, handed over once.
    mutating func take() -> [Call] {
        defer { done = [] }
        return done
    }

    /// The calls asked since this was last called, handed over once.
    mutating func takeAsked() -> [Asked] {
        defer { asked = [] }
        return asked
    }

    /// Calls still open when the conversation ends count as failed, ending then.
    mutating func finish(at now: Date = Date()) {
        for (id, call) in open.sorted(by: { $0.value.start < $1.value.start }) {
            done.append(Call(tool: call.tool, start: call.start, end: max(now, call.start), ok: false, bytesIn: call.bytes, bytesOut: 0,
                             rpc: String(id.prefix(40))))
        }
        open = [:]
    }

    // MARK: HTTP (the MCP Proxy)

    /// What the client sent: one JSON-RPC message or a batch.
    mutating func read(request body: Data, at now: Date = Date()) {
        guard let json = try? JSONSerialization.jsonObject(with: body) else { return }
        let messages = (json as? [[String: Any]]) ?? (json as? [String: Any]).map { [$0] } ?? []
        for message in messages { asked(message, bytes: messages.count == 1 ? body.count : Self.size(message), at: now) }
    }

    /// What the server answered, as it arrives: a JSON body, or an event stream of `data:` lines.
    mutating func read(response data: Data, eventStream: Bool, at now: Date = Date()) {
        guard eventStream else { return body.add(data, at: now) }
        for line in responseLines.feed(data, at: now) { event(line, at: now) }
    }

    /// The end of an answer that wasn't an event stream: its body is one message or a batch.
    mutating func endResponse(at now: Date = Date()) {
        guard let whole = body.close() else { return }
        if let full = whole.full, let json = try? JSONSerialization.jsonObject(with: full) {
            let messages = (json as? [[String: Any]]) ?? (json as? [String: Any]).map { [$0] } ?? []
            for message in messages {
                answered(message, bytes: messages.count == 1 ? whole.bytes : Self.size(message), from: whole.start, at: now)
            }
        } else {
            unread(whole, at: now)
        }
    }

    // MARK: Lines (a local command's pipe)

    /// Bytes on their way to the server's standard input: a JSON-RPC message a line.
    mutating func read(toServer data: Data, at now: Date = Date()) {
        for line in requestLines.feed(data, at: now) {
            guard let full = line.full, let message = (try? JSONSerialization.jsonObject(with: full)) as? [String: Any] else { continue }
            asked(message, bytes: line.bytes, at: now)
        }
    }

    /// Bytes from the server's standard output.
    mutating func read(fromServer data: Data, at now: Date = Date()) {
        for line in responseLines.feed(data, at: now) {
            if let full = line.full, let message = (try? JSONSerialization.jsonObject(with: full)) as? [String: Any] {
                answered(message, bytes: line.bytes, from: line.start, at: now)
            } else {
                unread(line, at: now)
            }
        }
    }

    // MARK: Reading

    /// One line (or HTTP body) as it arrived: the whole of it while it fits under `lineLimit`, else only its
    /// first and last `edge` bytes; its size, and when its first byte came.
    struct Line {
        var full: Data?
        var head: Data
        var tail: Data
        var bytes: Int
        var start: Date
    }

    /// Splits bytes into lines as they arrive, noting when each line began, never holding more than
    /// `lineLimit` of one.
    struct Lines {
        private var held = Data()
        private var tail = Data()
        private var count = 0
        private var start: Date?
        private var over = false

        /// The lines `data` finishes, a newline ending each.
        mutating func feed(_ data: Data, at now: Date) -> [Line] {
            var found: [Line] = []
            var rest = data[...]
            while !rest.isEmpty {
                if let end = rest.firstIndex(of: 0x0A) {
                    take(rest[rest.startIndex..<end], at: now)
                    rest = rest[rest.index(after: end)...]
                    if let line = close(trimming: true), line.bytes > 0 { found.append(line) }
                } else {
                    take(rest, at: now)
                    rest = rest[rest.endIndex...]
                }
            }
            return found
        }

        /// Bytes of a body with no lines (an HTTP answer): all of it is one.
        mutating func add(_ data: Data, at now: Date) { take(data[...], at: now) }

        private mutating func take(_ piece: Data.SubSequence, at now: Date) {
            guard !piece.isEmpty else { return }
            if start == nil { start = now }
            count += piece.count
            if !over {
                if held.count + piece.count <= MCPSniffer.lineLimit {
                    held.append(contentsOf: piece)
                } else {
                    over = true
                    held.append(contentsOf: piece.prefix(max(0, MCPSniffer.edge - held.count)))
                    held = Data(held.prefix(MCPSniffer.edge))
                }
            }
            tail.append(contentsOf: piece.suffix(MCPSniffer.edge))
            if tail.count > MCPSniffer.edge { tail = Data(tail.suffix(MCPSniffer.edge)) }
        }

        /// The line so far, and a fresh start; nil when nothing came.
        mutating func close(trimming: Bool = false) -> Line? {
            defer { held = Data(); tail = Data(); count = 0; start = nil; over = false }
            guard let start else { return nil }
            var bytes = count, full: Data? = over ? nil : held, end = tail
            if trimming, end.last == 0x0D {
                end.removeLast()
                bytes -= 1
                full?.removeLast()
            }
            return Line(full: full, head: over ? held : Data(held.prefix(MCPSniffer.edge)), tail: end, bytes: bytes, start: start)
        }
    }

    private mutating func event(_ line: Line, at now: Date) {
        let prefix = Data("data:".utf8)
        guard line.head.starts(with: prefix) else { return }
        let skip = 5 + line.head.dropFirst(5).prefix { $0 == 0x20 }.count
        var payload = line
        payload.bytes = max(0, line.bytes - skip)
        payload.head = Data(line.head.dropFirst(skip))
        payload.full = line.full.map { Data($0.dropFirst(skip)) }
        if let full = payload.full, let message = (try? JSONSerialization.jsonObject(with: full)) as? [String: Any] {
            answered(message, bytes: payload.bytes, from: line.start, at: now)
        } else {
            unread(payload, at: now)
        }
    }

    /// An answer too large to parse: its id from near its start (`{"jsonrpc":"2.0","id":7,…`) or its end (`…,"id":7}`,
    /// as the TypeScript SDK writes it), else the one call waiting. Failed when an error shows at either edge.
    private mutating func unread(_ line: Line, at now: Date) {
        let head = String(decoding: line.head.prefix(300), as: UTF8.self)
        let tail = String(decoding: line.tail.suffix(300), as: UTF8.self)
        let found = [Self.id(in: head, last: false), Self.id(in: tail, last: true)].compactMap { $0 }.first { open[$0] != nil }
        guard let id = found ?? (open.count == 1 ? open.keys.first : nil), let call = open.removeValue(forKey: id) else { return }
        let failed = head.contains("\"error\":") && !head.contains("\"result\":") || tail.replacingOccurrences(of: " ", with: "").contains("\"isError\":true")
        done.append(Call(tool: call.tool, start: call.start, end: max(now, call.start), ok: !failed, bytesIn: call.bytes, bytesOut: line.bytes,
                         rpc: String(id.prefix(40)), firstMs: Self.ms(call.start, line.start), backMs: Self.ms(max(line.start, call.start), now)))
    }

    /// The first (or last) `"id": 7` or `"id": "abc"` in `text`, as a key.
    static func id(in text: String, last: Bool) -> String? {
        guard let pattern = try? NSRegularExpression(pattern: #""id"\s*:\s*(?:(-?\d+)|"([^"\\]{0,200})")"#) else { return nil }
        let matches = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard let match = last ? matches.last : matches.first else { return nil }
        if let range = Range(match.range(at: 1), in: text) { return "n:" + text[range] }
        if let range = Range(match.range(at: 2), in: text) { return "s:" + text[range] }
        return nil
    }

    private static func ms(_ from: Date, _ to: Date) -> Double { max(0, (to.timeIntervalSince(from) * 1000).rounded()) }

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
        if asked.count < 100 { asked.append(Asked(tool: String(tool.prefix(80)), start: now, rpc: String(id.prefix(40)))) }
        // A client that never hears back doesn't fill the table.
        if open.count > 500, let oldest = open.min(by: { $0.value.start < $1.value.start }) { open[oldest.key] = nil }
    }

    /// An answer whose first byte came at `first` and whose last came `now`.
    private mutating func answered(_ message: [String: Any], bytes: Int, from first: Date, at now: Date) {
        guard message["method"] == nil, let id = Self.key(message["id"]), let call = open.removeValue(forKey: id) else { return }
        let failed = message["error"] != nil || ((message["result"] as? [String: Any])?["isError"] as? Bool) == true
        let began = max(first, call.start)
        done.append(Call(tool: call.tool, start: call.start, end: max(now, call.start), ok: !failed, bytesIn: call.bytes, bytesOut: bytes,
                         rpc: String(id.prefix(40)), firstMs: Self.ms(call.start, began), backMs: Self.ms(began, now)))
    }
}

/// What the MCP Proxy and `tokenmeter mcp-wrap` report about a call: one `tool_call` report line (format 2),
/// named the way agents name MCP tools, marked with how it was seen. `ToolCalls` joins it with what the agent's
/// reporter and a second proxy saw of the same call.
enum MCPReports {
    /// The agent's name for a client's handshake name: lowercase, with dashes ("Claude Code" is "claude-code").
    static func agent(_ client: String) -> String {
        let folded = client.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let name = String(folded).split(separator: "-").joined(separator: "-")
        return name.isEmpty ? "mcp-client" : String(name.prefix(60))
    }

    /// An MCP session as it is kept and shared: "m:" and the first 12 hex digits of its SHA-256. The server's own
    /// id never leaves the proxy, and both proxies of a pair still give the same key. Already hashed stays as it is.
    static func sessionKey(_ session: String) -> String {
        guard !session.isEmpty, !session.hasPrefix("m:") else { return session }
        return "m:" + String(MeshCrypto.hex(MeshCrypto.sha256(Array(session.utf8))).prefix(12))
    }

    /// The report line of a call, ending in a newline: filed at its end, with how long it took.
    /// `roundTripMs` is the network's round trip to the server's machine as Tokenmeter knew it then (0 on this
    /// machine), so the wait for the answer's first byte can be split into the way there and back and the server.
    static func lines(_ call: MCPSniffer.Call, server: String, client: String, session: String, via: String, machine: String = "",
                      roundTripMs: Double? = nil) -> Data {
        let tool = "mcp__\(server)__\(call.tool)"
        let start = Int(call.start.timeIntervalSince1970 * 1000), end = Int(call.end.timeIntervalSince1970 * 1000)
        var line: [String: Any] = ["v": 2, "event": "tool_call", "agent": agent(client), "tool": tool, "via": via,
                                   "callId": "\(via)-\(start)-\(abs(tool.hashValue) % 100_000)", "time": end,
                                   "durationMs": max(0, end - start), "ok": call.ok, "bytesIn": call.bytesIn, "bytesOut": call.bytesOut]
        let key = sessionKey(String(session.prefix(200)))
        if !key.isEmpty { line["session"] = key }
        if !call.rpc.isEmpty { line["rpc"] = call.rpc }
        if !machine.isEmpty { line["machine"] = machine }
        if let first = call.firstMs { line["firstMs"] = Int(first) }
        if let back = call.backMs { line["backMs"] = Int(back) }
        if let trip = roundTripMs, trip.isFinite, trip >= 0 { line["rttMs"] = (trip * 10).rounded() / 10 }
        guard var data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) else { return Data() }
        data.append(0x0A)
        return data
    }
}
