import Foundation

/// The MCP Proxy: reading tool calls off a conversation passing by (an HTTP body, an event stream, a local
/// command's pipe), the report lines they become, a route from what a person typed, and `mcp-wrap`'s arguments.
extension Tests {
    static func mcpProxy() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }
        func json(_ text: String) -> Data { Data(text.utf8) }

        // MARK: HTTP, one answer as JSON.
        var sniffer = MCPSniffer()
        sniffer.read(request: json(#"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"clientInfo":{"name":"Claude Code","version":"2"}}}"#), at: t0)
        equal(sniffer.client, "Claude Code", "the handshake names the client")
        equal(sniffer.take().count, 0, "a handshake is no tool call")
        let ask = json(#"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"find","arguments":{"q":"SECRET"}}}"#)
        sniffer.read(request: ask, at: at(1))
        equal(sniffer.waiting, 1, "a call asked and not answered waits")
        sniffer.read(response: json(#"{"jsonrpc":"2.0","id":7,"#), eventStream: false, at: at(2))
        sniffer.read(response: json(#""result":{"content":[{"type":"text","text":"found"}]}}"#), eventStream: false, at: at(3))
        equal(sniffer.take().count, 0, "a JSON answer is read when it is whole")
        sniffer.endResponse(at: at(3.5))
        let first = sniffer.take()
        equal(first.count, 1, "one call")
        equal(first.first?.tool, "find", "its tool")
        equal(first.first.map { $0.end.timeIntervalSince($0.start) }, 2.5, "timed from the request to the end of the answer")
        equal(first.first?.ok, true, "it went well")
        equal(first.first?.bytesIn, ask.count, "the request's bytes")
        expect((first.first?.bytesOut ?? 0) > 40, "the answer's bytes")
        equal(sniffer.take().count, 0, "handed over once")

        // MARK: An event stream, a batch, an error and a tool's own failure.
        sniffer.read(request: json(#"[{"jsonrpc":"2.0","id":"a","method":"tools/call","params":{"name":"read"}},{"jsonrpc":"2.0","id":"b","method":"tools/call","params":{"name":"write"}},{"jsonrpc":"2.0","method":"notifications/progress"}]"#), at: at(10))
        equal(sniffer.waiting, 2, "a batch asks for each of its calls")
        sniffer.read(response: json("event: message\ndata: {\"jsonrpc\":\"2.0\",\"method\":\"notifications/message\",\"params\":{}}\n\ndata: {\"jsonrpc\":\"2.0\",\"id\":\"a\",\"res"), eventStream: true, at: at(11))
        equal(sniffer.take().count, 0, "half a line is no answer")
        sniffer.read(response: json("ult\":{\"isError\":true,\"content\":[]}}\r\n\r\n"), eventStream: true, at: at(12))
        let streamed = sniffer.take()
        equal(streamed.map(\.tool), ["read"], "the answer is read as soon as its line is whole")
        equal(streamed.first?.ok, false, "a tool that says it failed failed")
        sniffer.read(response: json("data: {\"jsonrpc\":\"2.0\",\"id\":\"b\",\"error\":{\"code\":-32000,\"message\":\"no\"}}\n\n"), eventStream: true, at: at(14))
        equal(sniffer.take().first.map { [$0.tool, "\($0.ok)", "\(Int($0.end.timeIntervalSince($0.start)))"] }, ["write", "false", "4"], "a JSON-RPC error is a failed call")
        sniffer.read(response: json("data: {\"jsonrpc\":\"2.0\",\"id\":\"zz\",\"result\":{}}\n\n"), eventStream: true, at: at(15))
        equal(sniffer.take().count, 0, "an answer to nothing asked is nothing")
        sniffer.read(request: json(#"{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"slow"}}"#), at: at(20))
        sniffer.finish(at: at(50))
        equal(sniffer.take().map { "\($0.tool) \($0.ok) \(Int($0.end.timeIntervalSince($0.start)))" }, ["slow false 30"], "a call cut off counts as failed, ending then")
        sniffer.read(request: json(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#), at: at(60))
        equal(sniffer.waiting, 0, "listing tools is no call")
        sniffer.read(request: json("not json"), at: at(61))
        equal(sniffer.waiting, 0, "what isn't JSON is passed over")

        // MARK: A local command's pipe: a message a line, in pieces.
        var pipe = MCPSniffer()
        pipe.read(toServer: json("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"clientInfo\":{\"name\":\"codex\"}}}\n{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"par"), at: t0)
        equal(pipe.waiting, 0, "half a line asks nothing yet")
        pipe.read(toServer: json("ams\":{\"name\":\"grep\"}}\n"), at: at(1))
        equal(pipe.client, "codex", "the client from the pipe's handshake")
        equal(pipe.waiting, 1, "the call, once its line is whole")
        pipe.read(fromServer: json("{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{}}\n{\"jsonrpc\":\"2.0\",\"id\":2,\"result\":{\"content\":[]}}\n"), at: at(4))
        equal(pipe.take().map { "\($0.tool) \($0.ok) \(Int($0.end.timeIntervalSince($0.start)))" }, ["grep true 3"], "timed on the pipe")

        // MARK: What is reported: ordinary tool reports, marked, with nothing of the call itself.
        equal(MCPReports.agent("Claude Code"), "claude-code", "a client's name as an agent's")
        equal(MCPReports.agent(""), "mcp-client", "a client that never said its name")
        let lines = MCPReports.lines(first[0], server: "search", client: "Claude Code", session: "abc", via: "mcp-proxy")
        expect(!String(decoding: lines, as: UTF8.self).contains("SECRET"), "no argument is in a report")
        let reports = lines.split(separator: 0x0A).compactMap { AgentReport.parse(Data($0), now: at(100)) }
        equal(reports.map(\.event.rawValue), ["tool_start", "tool_end"], "a start and an end")
        equal(reports.last?.tool, "mcp__search__find", "named as agents name MCP tools")
        equal(reports.last?.agent, "claude-code", "under the client's name")
        equal(reports.last?.via, "mcp-proxy", "marked as seen by the MCP Proxy")
        equal(reports.last?.bytesIn, ask.count, "with the call's bytes")
        equal(reports.last?.ok, true, "and how it went")
        equal(reports.first?.callId, reports.last?.callId, "the two share an id")
        let saved = reports.map { SavedReply($0) }
        equal(saved.last?.via, "mcp-proxy", "kept with its mark")
        equal(saved.last.map { $0.time - (saved.first?.time ?? 0) }, 2.5, "and its times")
        expect(AgentReport.parse(json(#"{"v":2,"event":"tool_end","agent":"a","tool":"t","via":"something-else"}"#))?.via == "", "another mark is not taken")

        // The same call seen by the agent's reporter and by the proxy is one call.
        func event(_ kind: String, _ call: String, ago: Double, via: String? = nil) -> SavedReply {
            var reply = SavedReply(time: t0.timeIntervalSince1970 - ago, agent: via == nil ? "claude-code" : "claude-code", session: via == nil ? "s1" : "mcp", server: "", model: "")
            reply.kind = kind; reply.tool = "mcp__search__find"; reply.callId = call; reply.ok = true; reply.via = via
            return reply
        }
        let both = [event("tool_start", "r1", ago: 100), event("tool_start", "p1", ago: 99.8, via: "mcp-proxy"),
                    event("tool_end", "p1", ago: 80.2, via: "mcp-proxy"), event("tool_end", "r1", ago: 80),
                    event("tool_start", "p2", ago: 40, via: "mcp-proxy"), event("tool_end", "p2", ago: 30, via: "mcp-proxy")]
        let calls = MCPTools.calls(both) { _ in ("search", "here", "here") }
        equal(calls.count, 3, "three calls were seen")
        let sites = MCPTools.sites([(MCPTools.Server(name: "search", host: "127.0.0.1", port: 8931), "claude-code", "here")], calls: calls, plots: ["here"], now: t0)
        equal(sites.first?.servers.first?.runs, 2, "the one both saw counts once, the one only the proxy saw counts too")
        equal(sites.first?.servers.first.map { Int($0.seconds.rounded()) }, 30, "with the reporter's time for the shared one")

        // MARK: A route from what was typed.
        let route = MCPRoute.parse(name: "search", listenPort: 9100, url: "https://mcp.example.com/mcp?x=1").route
        equal(route.map { [$0.scheme, $0.host, "\($0.port)", $0.path] }, ["https", "mcp.example.com", "443", "/mcp"], "a URL's parts, without its query")
        equal(route?.clientURL, "http://127.0.0.1:9100/mcp", "the address the agent uses instead keeps the path")
        equal(route?.target, "https://mcp.example.com/mcp", "the server's own address")
        equal(MCPRoute.parse(name: "files", listenPort: 9101, url: "127.0.0.1:8931/mcp").route?.target, "http://127.0.0.1:8931/mcp", "http when no scheme is given")
        expect(MCPRoute.parse(name: "", listenPort: 9100, url: "http://a/mcp").problem != nil, "a server needs its name")
        expect(MCPRoute.parse(name: "a__b", listenPort: 9100, url: "http://a/mcp").problem != nil, "a name can't hold the separator")
        expect(MCPRoute.parse(name: "a", listenPort: 80, url: "http://a/mcp").problem != nil, "a port under 1024 is refused")
        expect(MCPRoute.parse(name: "a", listenPort: 9100, url: "ftp://a/mcp").problem != nil, "only http and https")
        expect(MCPRoute.parse(name: "a", listenPort: 9100, url: "https://user:pw@a/mcp").problem != nil, "no sign-in inside the address")
        equal(route?.networkURLs(["10.0.0.5"]), [], "this machine only until it is opened")

        // MARK: mcp-wrap's arguments.
        let wrap = MCPWrap.parse(["--name", "files", "--", "npx", "-y", "files-server", "--name", "x"])
        equal(wrap?.name, "files", "the server's name")
        equal(wrap?.command ?? [], ["npx", "-y", "files-server", "--name", "x"], "everything after -- is the command, untouched")
        expect(MCPWrap.parse(["--", "npx"]) == nil, "no name, no wrapping")
        expect(MCPWrap.parse(["--name", "files"]) == nil, "no command, no wrapping")
        expect(MCPWrap.parse(["--name", "files", "--"]) == nil, "an empty command neither")
        let outlet = MCPWrap.Outlet.current(environment: ["TOKENMETER_REPORTS_DIR": "/tmp/r", "TOKENMETER_MACHINE": "dev-box"], home: "/nonexistent")
        equal([outlet.folder, outlet.machine, outlet.url], ["/tmp/r", "dev-box", ""], "reports go where the reporters' go")
    }
}

/// Changing one server in an agent's settings text and nothing else, and changing it back.
extension Tests {
    static func mcpRewire() {
        // Two proxies on one server: the averages are compared, whatever each one's count.
        equal(MCPTools.split(own: (4, 24.4), there: (10, 57), machine: "rack-2"), "A call takes 6.1 s on average: 5.7 s in the server on rack-2, 400 ms on the way there and back.", "a call's time split between two MCP Proxies")
        equal(MCPTools.split(own: (2, 1), there: (2, 3), machine: "rack-2")?.hasSuffix(", 0 ms on the way there and back."), true, "the server's share is never more than the whole")
        equal(MCPTools.split(own: (0, 0), there: (2, 3), machine: "rack-2"), nil, "no split before both proxies saw a call")

        let settings = """
        {
          // my servers
          "theme": "dark",
          "mcpServers": {
            "search": { "type": "http", "url": "https://mcp.example.com/mcp?key=SECRET", "headers": { "Authorization": "Bearer T" } },
            "files": {
              "command": "npx",
              "args": ["-y", "files-server", "/home/me"],  /* kept */
              "env": { "TOKEN": "T" }
            },
            "bare": { "command": "/usr/local/bin/bare-server" },
            "empty": { "command": "uvx", "args": [] },
        
            "odd": { "command": 5 }
          },
          "other": [1, 2, 3,]
        }
        """
        let text = Data(settings.utf8)
        let keys = ["mcpServers"]
        guard let root = JSONSpan.parse([UInt8](text)) else { return expect(false, "settings with comments and trailing commas are read") }
        equal(root["theme"]?.string, "dark", "a value by its key")
        equal(root["other"]?.elements.count, 3, "a list with a trailing comma")
        expect(JSONSpan.parse([UInt8]("{\"a\": ".utf8)) == nil, "half a text is not read")

        let entries = MCPRewire.entries(text, keys: keys, ports: [9100])
        equal(entries.map(\.name), ["search", "files", "bare", "empty"], "the servers, in the file's order; one that says neither where nor what is left out")
        equal(entries.first?.shown, "https://mcp.example.com/mcp", "a URL is shown without its query")
        equal(entries.map(\.kind), ["url", "command", "command", "command"], "by URL or by command")
        equal(entries[2].shown, "bare-server", "a command by its program's name")
        expect(!entries.contains { $0.proxied }, "none goes through the proxy yet")

        // MARK: A URL.
        guard let proxied = MCPRewire.toProxy(text, keys: keys, server: "search", proxy: "http://127.0.0.1:9100") else { return expect(false, "a URL is pointed at the proxy") }
        let after = String(decoding: proxied.text, as: UTF8.self)
        equal(proxied.was, "https://mcp.example.com/mcp?key=SECRET", "the server's own address is handed back for the proxy")
        expect(after.contains("\"url\": \"http://127.0.0.1:9100/mcp?key=SECRET\""), "the proxy's address, path and query kept: \(after)")
        equal(after.replacingOccurrences(of: "http://127.0.0.1:9100/mcp?key=SECRET", with: "https://mcp.example.com/mcp?key=SECRET"), settings, "and nothing else in the file changed")
        let listed = MCPRewire.entries(proxied.text, keys: keys, ports: [9100]).first
        equal(listed.map { [$0.shown, "\($0.proxied)", "\($0.proxyPort ?? 0)"] }, ["http://127.0.0.1:9100/mcp", "true", "9100"], "it now reads as going through the proxy")
        equal(MCPRewire.entries(proxied.text, keys: keys, ports: []).first?.proxied, false, "a local address on no proxy's port is just a local server")
        equal(MCPRewire.fromProxy(proxied.text, keys: keys, server: "search", origin: "https://mcp.example.com").map { String(decoding: $0, as: UTF8.self) }, settings, "undoing gives the file back exactly")
        expect(MCPRewire.toProxy(text, keys: keys, server: "files", proxy: "http://127.0.0.1:9100") == nil, "a command has no URL to change")

        // MARK: A command.
        guard let wrapped = MCPRewire.wrap(text, keys: keys, server: "files", tokenmeter: "/opt/tokenmeter") else { return expect(false, "a command is wrapped") }
        let wrappedText = String(decoding: wrapped, as: UTF8.self)
        expect(wrappedText.contains("\"command\": \"/opt/tokenmeter\","), "tokenmeter becomes the command")
        expect(wrappedText.contains("\"args\": [\"mcp-wrap\", \"--name\", \"files\", \"--\", \"npx\", \"-y\", \"files-server\", \"/home/me\"],  /* kept */"), "the old command leads its old arguments: \(wrappedText)")
        expect(wrappedText.contains("\"env\": { \"TOKEN\": \"T\" }") && wrappedText.contains("// my servers"), "the rest stays")
        let now = MCPRewire.entries(wrapped, keys: keys, ports: []).first { $0.name == "files" }
        equal(now.map { [$0.shown, "\($0.proxied)"] }, ["npx", "true"], "it reads as wrapped, still named after its own program")
        expect(MCPRewire.wrap(wrapped, keys: keys, server: "files", tokenmeter: "/opt/tokenmeter") == nil, "what is wrapped isn't wrapped again")
        equal(MCPRewire.unwrap(wrapped, keys: keys, server: "files").map { String(decoding: $0, as: UTF8.self) }, settings, "unwrapping gives the file back exactly")
        for name in ["bare", "empty"] {
            guard let once = MCPRewire.wrap(text, keys: keys, server: name, tokenmeter: "/opt/tokenmeter") else { expect(false, "\(name) is wrapped"); continue }
            expect(JSONSpan.parse([UInt8](once)) != nil, "\(name): still a settings file after wrapping")
            let entry = MCPRewire.entries(once, keys: keys, ports: []).first { $0.name == name }
            equal(entry?.proxied, true, "\(name): reads as wrapped")
            let back = MCPRewire.unwrap(once, keys: keys, server: name).flatMap { MCPRewire.entries($0, keys: keys, ports: []).first { $0.name == name } }
            equal(back.map { [$0.shown, "\($0.proxied)"] }, [name == "bare" ? "bare-server" : "uvx", "false"], "\(name): and as itself again after")
        }
        expect(MCPRewire.wrap(text, keys: keys, server: "odd", tokenmeter: "/opt/tokenmeter") == nil, "a command that isn't text is left alone")
        expect(MCPRewire.unwrap(text, keys: keys, server: "files") == nil, "what isn't wrapped isn't unwrapped")

        // OpenCode writes the command and its arguments as one list, under another key.
        let opencode = Data(#"{"mcp": {"files": {"type": "local", "command": ["npx", "-y", "files-server"]}, "web": {"type": "remote", "url": "http://10.0.0.2:8931/mcp"}}}"#.utf8)
        equal(MCPRewire.entries(opencode, keys: ["mcp", "mcp.servers"], ports: []).map(\.shown), ["npx", "http://10.0.0.2:8931/mcp"], "OpenCode's table")
        guard let list = MCPRewire.wrap(opencode, keys: ["mcp"], server: "files", tokenmeter: "/opt/tokenmeter") else { return expect(false, "a command list is wrapped") }
        expect(String(decoding: list, as: UTF8.self).contains(#""command": ["/opt/tokenmeter", "mcp-wrap", "--name", "files", "--", "npx", "-y", "files-server"]"#), "the wrapper goes in front in the list")
        equal(MCPRewire.unwrap(list, keys: ["mcp"], server: "files"), opencode, "and comes off again")
    }
}
