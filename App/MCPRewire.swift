import Foundation

/// Where a value sits in a JSON text, found without rewriting the text: an agent's settings file keeps its
/// comments, its order and its spacing when one value in it is changed.
indirect enum JSONSpan {
    case object([(key: String, value: JSONSpan)], Range<Int>)
    case array([JSONSpan], Range<Int>)
    /// A string's value (unescaped), or nil for a number, true, false or null.
    case scalar(String?, Range<Int>)

    var range: Range<Int> {
        switch self {
        case .object(_, let range), .array(_, let range), .scalar(_, let range): return range
        }
    }
    var string: String? { if case .scalar(let text, _) = self { return text } else { return nil } }
    var members: [(key: String, value: JSONSpan)] { if case .object(let members, _) = self { return members } else { return [] } }
    var elements: [JSONSpan] { if case .array(let elements, _) = self { return elements } else { return [] } }
    subscript(key: String) -> JSONSpan? { members.first { $0.key == key }?.value }

    /// Reads a JSON text, with `//` and `/* */` comments and trailing commas allowed as agents' settings do.
    static func parse(_ bytes: [UInt8]) -> JSONSpan? {
        var at = 0
        func blank() {
            while at < bytes.count {
                let byte = bytes[at]
                if byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 { at += 1; continue }
                if byte == 0x2F, at + 1 < bytes.count, bytes[at + 1] == 0x2F {
                    while at < bytes.count, bytes[at] != 0x0A { at += 1 }
                    continue
                }
                if byte == 0x2F, at + 1 < bytes.count, bytes[at + 1] == 0x2A {
                    at += 2
                    while at + 1 < bytes.count, !(bytes[at] == 0x2A && bytes[at + 1] == 0x2F) { at += 1 }
                    at = min(bytes.count, at + 2)
                    continue
                }
                break
            }
        }
        func text() -> (String, Range<Int>)? {
            guard at < bytes.count, bytes[at] == 0x22 else { return nil }
            let start = at
            at += 1
            while at < bytes.count, bytes[at] != 0x22 {
                at += bytes[at] == 0x5C ? 2 : 1
            }
            guard at < bytes.count else { return nil }
            at += 1
            let value = (try? JSONSerialization.jsonObject(with: Data(bytes[start..<at]), options: [.fragmentsAllowed])) as? String
            return value.map { ($0, start..<at) }
        }
        func value(_ depth: Int) -> JSONSpan? {
            blank()
            guard at < bytes.count, depth < 64 else { return nil }
            let start = at
            switch bytes[at] {
            case 0x7B:
                at += 1
                var members: [(key: String, value: JSONSpan)] = []
                while true {
                    blank()
                    guard at < bytes.count else { return nil }
                    if bytes[at] == 0x7D { at += 1; return .object(members, start..<at) }
                    guard let key = text() else { return nil }
                    blank()
                    guard at < bytes.count, bytes[at] == 0x3A else { return nil }
                    at += 1
                    guard let member = value(depth + 1) else { return nil }
                    members.append((key.0, member))
                    blank()
                    if at < bytes.count, bytes[at] == 0x2C { at += 1 }
                }
            case 0x5B:
                at += 1
                var elements: [JSONSpan] = []
                while true {
                    blank()
                    guard at < bytes.count else { return nil }
                    if bytes[at] == 0x5D { at += 1; return .array(elements, start..<at) }
                    guard let element = value(depth + 1) else { return nil }
                    elements.append(element)
                    blank()
                    if at < bytes.count, bytes[at] == 0x2C { at += 1 }
                }
            case 0x22:
                return text().map { .scalar($0.0, $0.1) }
            default:
                while at < bytes.count, !([0x2C, 0x7D, 0x5D, 0x20, 0x0A, 0x0D, 0x09] as [UInt8]).contains(bytes[at]) { at += 1 }
                return at > start ? .scalar(nil, start..<at) : nil
            }
        }
        let root = value(0)
        blank()
        return at == bytes.count ? root : nil
    }
}

/// Putting an agent's MCP server behind the MCP Proxy by changing the agent's own settings file, and putting it
/// back. A server reached by URL gets the proxy's address (path and query kept); a server that is a local
/// command gets `tokenmeter mcp-wrap --name <server> --` in front of it. Only that server's address or command
/// changes: the rest of the file, its comments and its order stay as they were, and a copy of the file as it was
/// before Tokenmeter's first change is kept beside it (`<file>.tokenmeter-backup`).
enum MCPRewire {
    static let urlKeys = ["url", "serverUrl", "httpUrl", "endpoint"]

    /// One server in an agent's settings file.
    struct Entry: Equatable {
        var name: String
        /// "url" or "command".
        var kind: String
        /// The server's address without its query, or the program it starts: what is shown, never arguments.
        var shown: String
        /// Whether it already goes through the MCP Proxy (a URL on a proxy's port) or `mcp-wrap`.
        var proxied: Bool
        /// For a proxied URL, the port it names.
        var proxyPort: Int?
    }

    /// The table of servers in a settings file, under the first of `keys` ("mcpServers", "mcp.servers") that is one.
    static func table(_ root: JSONSpan, keys: [String]) -> JSONSpan? {
        for key in keys {
            var node: JSONSpan? = root
            for part in key.split(separator: ".") { node = node?[String(part)] }
            if let node, case .object = node { return node }
        }
        return nil
    }

    private static func program(_ command: String) -> String {
        String((command.split(separator: " ").first ?? "").split(whereSeparator: { $0 == "/" || $0 == "\\" }).last ?? "")
    }

    /// Whether a command and its arguments are Tokenmeter's wrapper around another command, whatever the
    /// program is called where it is installed.
    private static func isWrapped(_ texts: [String]) -> Bool {
        texts.count > 5 && texts[1] == "mcp-wrap" && texts[2] == "--name" && texts[4] == "--"
    }

    /// The command of a server and its arguments as one list, whichever way the file writes them.
    private static func words(_ spec: JSONSpan) -> (list: [JSONSpan], inCommand: Bool)? {
        guard let command = spec["command"] else { return nil }
        if case .array(let elements, _) = command { return elements.isEmpty ? nil : (elements, true) }
        guard command.string != nil else { return nil }
        return ([command] + (spec["args"]?.elements ?? []), false)
    }

    /// The servers of a settings text. `ports` are the MCP Proxy's listen ports on this machine.
    static func entries(_ text: Data, keys: [String], ports: Set<Int>) -> [Entry] {
        guard let root = JSONSpan.parse([UInt8](text)), let table = table(root, keys: keys) else { return [] }
        return table.members.compactMap { name, spec in
            if let url = urlKeys.compactMap({ spec[$0]?.string }).first {
                guard let parts = URLComponents(string: url), let host = parts.host else { return nil }
                let port = parts.port ?? (parts.scheme == "https" ? 443 : 80)
                let proxied = MCPTools.loopback(host) && ports.contains(port)
                var shown = parts
                shown.query = nil
                shown.user = nil
                shown.password = nil
                shown.fragment = nil
                return Entry(name: name, kind: "url", shown: shown.string ?? host, proxied: proxied, proxyPort: proxied ? port : nil)
            }
            guard let words = words(spec), let first = words.list.first?.string else { return nil }
            let texts = words.list.map { $0.string ?? "" }
            if isWrapped(texts), let dashes = texts.firstIndex(of: "--") {
                return Entry(name: name, kind: "command", shown: program(texts[dashes + 1]), proxied: true)
            }
            return Entry(name: name, kind: "command", shown: program(first), proxied: false)
        }
    }

    private static func quoted(_ text: String) -> [UInt8] {
        let data = (try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed, .withoutEscapingSlashes])) ?? Data("\"\"".utf8)
        return [UInt8](data)
    }

    private static func spec(_ bytes: [UInt8], keys: [String], server: String) -> JSONSpan? {
        JSONSpan.parse(bytes).flatMap { table($0, keys: keys) }?[server]
    }

    /// The text with `server`'s URL pointing at `proxy` ("http://127.0.0.1:9100"), its path and query kept; and
    /// the server's own address as it was, for the proxy to pass on to. nil when the server has no URL.
    static func toProxy(_ text: Data, keys: [String], server: String, proxy: String) -> (text: Data, was: String)? {
        var bytes = [UInt8](text)
        guard let spec = spec(bytes, keys: keys, server: server),
              let field = urlKeys.compactMap({ spec[$0] }).first(where: { $0.string != nil }), let was = field.string,
              let parts = URLComponents(string: was), parts.host != nil, let base = URLComponents(string: proxy) else { return nil }
        var now = parts
        now.scheme = base.scheme
        now.host = base.host
        now.port = base.port
        now.user = nil
        now.password = nil
        guard let address = now.string else { return nil }
        bytes.replaceSubrange(field.range, with: quoted(address))
        return (Data(bytes), was)
    }

    /// The text with `server`'s URL back at `origin` ("https://mcp.example.com"), path and query kept.
    static func fromProxy(_ text: Data, keys: [String], server: String, origin: String) -> Data? {
        toProxy(text, keys: keys, server: server, proxy: origin)?.text
    }

    /// The text with `tokenmeter mcp-wrap --name <server> --` put in front of `server`'s command.
    static func wrap(_ text: Data, keys: [String], server: String, tokenmeter: String) -> Data? {
        var bytes = [UInt8](text)
        guard let spec = spec(bytes, keys: keys, server: server), let words = words(spec), let first = words.list.first,
              let command = first.string, !isWrapped(words.list.map({ $0.string ?? "" })) else { return nil }
        let lead = ["mcp-wrap", "--name", server, "--", command].map { String(decoding: quoted($0), as: UTF8.self) }.joined(separator: ", ")
        if words.inCommand {
            // One list holds the command and its arguments: the wrapper goes in front, the command stays.
            let front = String(decoding: quoted(tokenmeter), as: UTF8.self) + ", " + ["mcp-wrap", "--name", server, "--"]
                .map { String(decoding: quoted($0), as: UTF8.self) }.joined(separator: ", ") + ", "
            bytes.insert(contentsOf: [UInt8](front.utf8), at: first.range.lowerBound)
            return Data(bytes)
        }
        // Later in the text first, so the earlier place still holds.
        var edits: [(Range<Int>, [UInt8])] = [(first.range, quoted(tokenmeter))]
        if let args = spec["args"], case .array(let elements, let range) = args {
            let at = range.lowerBound + 1
            edits.append((at..<at, [UInt8]((lead + (elements.isEmpty ? "" : ", ")).utf8)))
        } else if spec["args"] == nil {
            edits.append((first.range.upperBound..<first.range.upperBound, [UInt8](", \"args\": [\(lead)]".utf8)))
        } else {
            return nil
        }
        for (range, with) in edits.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) { bytes.replaceSubrange(range, with: with) }
        return Data(bytes)
    }

    /// The text with the wrapper taken off `server`'s command again.
    static func unwrap(_ text: Data, keys: [String], server: String) -> Data? {
        var bytes = [UInt8](text)
        guard let spec = spec(bytes, keys: keys, server: server), let words = words(spec) else { return nil }
        let texts = words.list.map { $0.string ?? "" }
        guard isWrapped(texts), let dashes = texts.firstIndex(of: "--") else { return nil }
        if words.inCommand {
            bytes.removeSubrange(words.list[0].range.lowerBound..<words.list[dashes + 1].range.lowerBound)
            return Data(bytes)
        }
        // words.list is the command followed by args: args[0..<dashes] are the wrapper's, args[dashes] the command.
        let original = words.list[dashes + 1]
        let after = dashes + 2 < words.list.count ? words.list[dashes + 2].range.lowerBound : nil
        let argsStart = words.list[1].range.lowerBound
        var edits: [(Range<Int>, [UInt8])] = []
        if let after {
            edits.append((argsStart..<after, []))
        } else if let args = spec["args"] {
            edits.append((args.range.lowerBound + 1..<args.range.upperBound - 1, []))
        }
        edits.append((words.list[0].range, [UInt8](bytes[original.range])))
        for (range, with) in edits.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) { bytes.replaceSubrange(range, with: with) }
        return Data(bytes)
    }

    // MARK: The agents' files

    /// An agent's settings file that Tokenmeter can change: JSON, in the home folder.
    struct Source: Equatable {
        var agent: String
        var title: String
        /// The file, from the home folder, and the keys its servers may be under.
        var path: String
        var keys: [String]
    }

    /// The files looked at. Codex and Vibe (TOML) and Hermes (YAML) keep theirs in formats Tokenmeter doesn't
    /// rewrite; a project's own `.mcp.json` isn't looked for.
    static let sources = [
        Source(agent: "claude-code", title: "Claude Code", path: ".claude.json", keys: ["mcpServers"]),
        Source(agent: "copilot-cli", title: "Copilot CLI", path: ".copilot/mcp-config.json", keys: ["mcpServers", "servers"]),
        Source(agent: "oh-my-pi", title: "oh-my-pi", path: ".omp/agent/mcp.json", keys: ["mcpServers", "servers"]),
        Source(agent: "pi", title: "Pi", path: ".pi/agent/mcp.json", keys: ["mcpServers", "servers"]),
        Source(agent: "opencode", title: "OpenCode", path: ".config/opencode/opencode.json", keys: ["mcp", "mcp.servers"]),
        Source(agent: "opencode", title: "OpenCode", path: ".config/opencode/opencode.jsonc", keys: ["mcp", "mcp.servers"]),
        Source(agent: "openclaw", title: "OpenClaw", path: ".openclaw/openclaw.json", keys: ["mcp.servers", "mcpServers"]),
    ]
    static let unsupported = "Codex and Vibe (config.toml), Hermes (config.yaml) and a project's own .mcp.json aren't changed by Tokenmeter: copy the MCP Proxy's address into them by hand."

    /// The home folder whose agents are set up: the user's, or `TOKENMETER_AGENT_HOME` for a test.
    static var home: URL {
        if let other = ProcessInfo.processInfo.environment["TOKENMETER_AGENT_HOME"], !other.isEmpty { return URL(fileURLWithPath: other) }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    /// Writes a settings file in one step, with the rights it had, keeping a copy of it as it was before
    /// Tokenmeter's first change.
    static func write(_ text: Data, to file: URL) -> String? {
        let manager = FileManager.default
        let backup = URL(fileURLWithPath: file.path + ".tokenmeter-backup")
        if !manager.fileExists(atPath: backup.path) {
            do { try manager.copyItem(at: file, to: backup) } catch { return "Couldn't keep a copy of \(file.lastPathComponent): \(error.localizedDescription)" }
        }
        let rights = (try? manager.attributesOfItem(atPath: file.path))?[.posixPermissions]
        do {
            try text.write(to: file, options: .atomic)
            if let rights { try? manager.setAttributes([.posixPermissions: rights], ofItemAtPath: file.path) }
        } catch {
            return "Couldn't change \(file.lastPathComponent): \(error.localizedDescription)"
        }
        return nil
    }
}

extension MCPProxyStore {
    /// A server in an agent's settings on this machine, for the Agents page.
    struct Wired: Encodable {
        let agent: String, title: String
        /// The settings file, with ~ for the home folder.
        let file: String
        let name: String, kind: String, shown: String
        let proxied: Bool
        /// For a server whose URL goes through an MCP Proxy, the proxy's port.
        var proxyPort: Int?
        /// "Time Through the MCP Proxy" or "Undo".
        let action: String
    }

    /// Every MCP server found in the agents' settings files here.
    func wired() -> [Wired] {
        let home = MCPRewire.home, ports = Set(routes.map(\.listenPort))
        var found: [Wired] = []
        for source in MCPRewire.sources {
            guard let text = try? Data(contentsOf: home.appendingPathComponent(source.path)), text.count < 20_000_000 else { continue }
            for entry in MCPRewire.entries(text, keys: source.keys, ports: ports) {
                found.append(Wired(agent: source.agent, title: source.title, file: "~/" + source.path, name: entry.name, kind: entry.kind,
                                   shown: entry.shown, proxied: entry.proxied, proxyPort: entry.proxyPort,
                                   action: entry.proxied ? "Undo" : "Time Through the MCP Proxy"))
            }
        }
        return found
    }

    /// Puts `server` of the settings file at `path` (from the home folder) behind the MCP Proxy, or takes it
    /// out again. Returns what went wrong, or nil.
    func rewire(path: String, server: String, on: Bool) -> String? {
        if ServiceLink.isClient {
            return ServiceMirror.change("POST", "/mcp-proxies/rewire", json: ["file": path, "server": server, "on": on], refresh: ["mcp-proxies"])
        }
        let relative = path.hasPrefix("~/") ? String(path.dropFirst(2)) : path
        guard let source = MCPRewire.sources.first(where: { $0.path == relative }) else { return "Tokenmeter doesn't change that file." }
        let file = MCPRewire.home.appendingPathComponent(source.path)
        guard let text = try? Data(contentsOf: file) else { return "\(path) can't be read." }
        let ports = Set(routes.map(\.listenPort))
        guard let entry = MCPRewire.entries(text, keys: source.keys, ports: ports).first(where: { $0.name == server }) else {
            return "\(server) isn't in \(path) any more."
        }
        guard entry.proxied != on else { return nil }
        if entry.kind == "command" {
            let program = Bundle.main.executablePath ?? CommandLine.arguments.first ?? "tokenmeter"
            guard let changed = on ? MCPRewire.wrap(text, keys: source.keys, server: server, tokenmeter: program)
                    : MCPRewire.unwrap(text, keys: source.keys, server: server) else { return "\(server)'s command in \(path) isn't written in a way Tokenmeter can change." }
            return MCPRewire.write(changed, to: file)
        }
        if on {
            guard let port = freePort() else { return "No free port was found for an MCP Proxy." }
            guard let changed = MCPRewire.toProxy(text, keys: source.keys, server: server, proxy: "http://127.0.0.1:\(port)") else {
                return "\(server)'s address in \(path) isn't written in a way Tokenmeter can change."
            }
            // One proxy for a server, whichever agents use it.
            let name = routes.contains { $0.name.lowercased() == server.lowercased() } ? "\(server)-\(source.agent)" : server
            if let problem = add(name: name, listenPort: port, url: changed.was) { return problem }
            if let problem = MCPRewire.write(changed.text, to: file) {
                if let route = routes.first(where: { $0.listenPort == port }) { remove(route.id) }
                return problem
            }
            return nil
        }
        guard let port = entry.proxyPort, let route = routes.first(where: { $0.listenPort == port }) else { return "The MCP Proxy \(server) went through is gone; put its address back by hand." }
        let shown = route.host.contains(":") ? "[\(route.host)]" : route.host
        guard let changed = MCPRewire.fromProxy(text, keys: source.keys, server: server, origin: "\(route.scheme)://\(shown):\(route.port)") else {
            return "\(server)'s address in \(path) isn't written in a way Tokenmeter can change."
        }
        if let problem = MCPRewire.write(changed, to: file) { return problem }
        // The proxy goes when no other settings file still names its port.
        if !wired().contains(where: { $0.proxied && $0.kind == "url" && $0.name == server }) { remove(route.id) }
        return nil
    }
}
