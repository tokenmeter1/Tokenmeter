import Foundation

/// Tokenmeter's MCP server: the handshake and tool list, the guards on who may post, task reports written as a
/// reporter would, the answers in words, and tasks reported without requests joining the session they ran in.
extension Tests {
    @MainActor static func mcp() {
        // Handshake: the client's version when known, else the newest; the tool list stays small.
        let hello = MCP.common(["jsonrpc": "2.0", "id": 1, "method": "initialize",
                                "params": ["protocolVersion": "2025-03-26", "clientInfo": ["name": "claude-code"]]])
        let helloResult = hello?["result"] as? [String: Any]
        equal(helloResult?["protocolVersion"] as? String, "2025-03-26", "answers in the version the client asked for")
        let future = MCP.common(["jsonrpc": "2.0", "id": 2, "method": "initialize", "params": ["protocolVersion": "2099-01-01"]])
        equal((future?["result"] as? [String: Any])?["protocolVersion"] as? String, MCP.protocolVersions[0], "an unknown version gets the newest")
        expect(MCP.common(["jsonrpc": "2.0", "method": "notifications/initialized"]) == nil, "a notification gets no answer")
        let list = (MCP.common(["jsonrpc": "2.0", "id": 3, "method": "tools/list"])?["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
        equal(list.compactMap { $0["name"] as? String }, ["servers", "why_slow", "last_session", "task_receipt", "tuning_lab", "report_task", "tool_stats", "insights"], "eight tools")
        expect(list.allSatisfy { ($0["description"] as? String ?? "").count <= 100 }, "each description is one short line")
        let listed = (try? JSONSerialization.data(withJSONObject: list)).map(\.count) ?? 0
        expect(listed < 2700, "the tool list stays small in the prompt: \(listed) bytes")
        let unknown = MCP.common(["jsonrpc": "2.0", "id": 4, "method": "resources/list"])
        equal((unknown?["error"] as? [String: Any])?["code"] as? Int, -32601, "an unknown method is an error")

        // Who may post.
        expect(MCP.allowed(origin: nil), "no origin: a program, not a page")
        expect(MCP.allowed(origin: "http://localhost:3000"), "a local page")
        expect(!MCP.allowed(origin: "https://example.com"), "another site's page is refused")
        let remote = LocalRequest(method: "POST", path: MCP.path, query: "", headers: [LocalRequest.peerHeader: "remote"],
                                  body: Data(#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#.utf8))
        equal(MCP.respond(to: remote).code, 403, "another machine can't use it")
        let ping = LocalRequest(method: "POST", path: MCP.path, query: "", headers: [LocalRequest.peerHeader: "local"],
                                body: Data(#"{"jsonrpc":"2.0","id":7,"method":"ping"}"#.utf8))
        let pong = MCP.respond(to: ping)
        equal(pong.code, 200, "a local ping is answered")
        expect(String(decoding: pong.body, as: UTF8.self).contains("\"id\":7"), "with its id")
        let start = LocalRequest(method: "POST", path: MCP.path, query: "", headers: [LocalRequest.peerHeader: "local"],
                                 body: Data(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"Claude Code"}}}"#.utf8))
        expect(MCP.respond(to: start).headers["Mcp-Session-Id"] != nil, "initialize gives a session id")
        let note = LocalRequest(method: "POST", path: MCP.path, query: "", headers: [LocalRequest.peerHeader: "local"],
                                body: Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8))
        equal(MCP.respond(to: note).code, 202, "a notification is accepted with no body")
        expect(LocalResponse(code: 202, headers: ["Mcp-Session-Id": "x"]).head.contains("202 Accepted\r\n"), "202 has its reason")
        expect(LocalResponse(headers: ["Mcp-Session-Id": "abc"]).head.contains("Mcp-Session-Id: abc\r\n"), "extra headers are written")
        equal(MCP.agentName("Claude Code"), "claude-code", "client names become file-safe agent names")
        equal(MCP.agentName("  "), "mcp-client", "no name")

        // Task reports: format 2 lines in the reports folder, which the agent report reader takes.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tokenmeter-mcp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let (started, startFailed) = MCP.reportTask(["event": "start", "project": "/home/j/app"], agent: "codex", session: "s9", now: now, folder: folder)
        equal(startFailed, false, "start noted: \(started)")
        _ = MCP.reportTask(["event": "end", "ok": true], agent: "codex", session: "s9", now: now.addingTimeInterval(30), folder: folder)
        equal(MCP.reportTask(["event": "later"], agent: "codex", session: "s9", folder: folder).1, true, "an unknown event is refused")
        let written = (try? Data(contentsOf: folder.appendingPathComponent("mcp-codex.jsonl"))) ?? Data()
        let reports = written.split(separator: 0x0A).compactMap { AgentReport.parse(Data($0), now: now.addingTimeInterval(60)) }
        equal(reports.map(\.event), [.taskStart, .taskEnd], "both lines read back as task events")
        equal(reports.first?.session, "s9", "under the session")
        equal(reports.first?.project, "/home/j/app", "with the project")
        equal(reports.last?.ok, true, "and how it went")

        // The bridge, with Tokenmeter not running: the tool list and task reports still work.
        let bridge = MCPBridge(port: 1)
        expect(bridge.offline(["jsonrpc": "2.0", "id": 1, "method": "tools/list"], agent: "a", session: "s")?["result"] != nil, "tools listed offline")
        let offline = bridge.offline(["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": ["name": "servers"]], agent: "a", session: "s")
        equal((offline?["result"] as? [String: Any])?["isError"] as? Bool, true, "a query offline says Tokenmeter isn't running")

        // Servers in words: free and busy told apart, and the free ones named last.
        var report = StatusReport(host: "studio", time: now)
        report.system.memoryTotalGB = 64
        report.system.memoryAvailableGB = 20
        report.servers = [
            StatusReport.Server(id: "a", engine: "llama.cpp", model: "qwen3-coder", host: "127.0.0.1", port: 8080, status: "online",
                                generationTPS: 41, activeRequests: 1, slots: 2),
            StatusReport.Server(id: "b", engine: "oMLX", model: "gemma-3", host: "127.0.0.1", port: 8000, status: "online",
                                activeRequests: 0, averageGenerationTPS: 55),
            StatusReport.Server(id: "c", engine: "vLLM", model: "", host: "127.0.0.1", port: 8001, status: "offline"),
        ]
        let servers = MCP.serversText(here: report, others: [])
        expect(servers.contains("qwen3-coder · llama.cpp · 127.0.0.1:8080: busy (1 running of 2 slots, 41 tok/s now)"), "busy server: \(servers)")
        expect(servers.contains("gemma-3 · oMLX · 127.0.0.1:8000: free (usually 55 tok/s)"), "free server")
        expect(servers.contains("offline"), "a stopped server")
        expect(servers.hasSuffix("Free now: gemma-3 at 127.0.0.1:8000."), "the free one named last")
        expect(servers.hasPrefix("studio: 20 of 64 GB memory free"), "the machine first")

        // Nothing slow: says so rather than guessing.
        let calm = MCP.slowText(findings: [], report: nil, now: now)
        equal(calm, "No problems found now.\nNo request in the last day took much longer than usual.", "a calm machine")
        let finding = DoctorFinding(id: "x", kind: "memory", severity: 2, title: "Short of memory", evidence: "Swap 4 GB.",
                                    advice: "Close other apps. They hold 10 GB.", subject: nil)
        expect(MCP.slowText(findings: [PlacedFinding(finding: finding, machine: nil)], report: nil, now: now)
            .contains("- [slowing] Short of memory. Swap 4 GB. Try: Close other apps."), "a finding with its evidence and fix")

        equal(MCP.ago(now.addingTimeInterval(-30), now: now), "just now", "ago: seconds")
        equal(MCP.ago(now.addingTimeInterval(-600), now: now), "10 min ago", "ago: minutes")
        equal(MCP.ago(now.addingTimeInterval(-7200), now: now), "2 h ago", "ago: hours")
        expect(MCP.matches("qwen 8080", "qwen3-coder 127.0.0.1:8080"), "every word matches")
        expect(!MCP.matches("gemma", "qwen3-coder"), "a different model")

        // Tasks reported with no requests (an agent using only report_task) join the quiet-time session they ran in.
        func row(_ at: Double) -> LoggedRequest {
            var row = LoggedRequest(server: "localhost:8080", engine: "llama.cpp", model: "qwen3", requests: 1, prompt: 900, cached: 0,
                                    output: 120, at: now.addingTimeInterval(at))
            row.perRequest = true
            row.totalMs = 4000
            row.finish = "stop"
            return row
        }
        let rows = [row(10), row(20), row(40), row(200), row(215)]
        let events = reports.map { report -> SavedReply in
            var saved = SavedReply(report)
            saved.time = report.event == .taskStart ? now.addingTimeInterval(2).timeIntervalSince1970 : now.addingTimeInterval(45).timeIntervalSince1970
            return saved
        }
        let groups = XRay.groups(replies: events, rows: rows, since: now.addingTimeInterval(-60))
        equal(groups.count, 1, "one session, no empty agent session")
        equal(groups.first?.name, "codex", "told as the agent's")
        equal(groups.first?.project, "app", "in its project")
        let story = groups.first.map { XRay.story($0) }
        equal(story?.session.tasksReported, true, "the reported task is used")
        equal(story?.session.tasks, 1, "one task")
        if let story {
            let text = MCP.sessionText(story, now: now.addingTimeInterval(500))
            expect(text.hasPrefix("codex in app, 5 min ago, 3 min 29 s long, qwen3"), "session in words: \(text)")
            expect(text.contains("5 requests, 1 task (1 finished)"), "counts")
            expect(text.contains("Last task: 43 s, 3 requests, model 12 s, finished"), "the last task: \(text)")
            let receipt = MCP.receiptText(story, task: 1, similar: nil, now: now.addingTimeInterval(500))
            expect(receipt.hasPrefix("codex in app, task 1 of 1, "), "the receipt's head: \(receipt)")
            expect(receipt.contains("Turns: "), "its lines: \(receipt)")
            expect(receipt.hasSuffix("No alike task in the last week to compare with."), "nothing alike")
        }
    }
}
