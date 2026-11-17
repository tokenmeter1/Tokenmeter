import Foundation

/// Agent reports: reading a line, and reading the reports folder a little at a time.
extension Tests {
    static func agentReports() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let line = #"{"v":1,"agent":"oh-my-pi","event":"reply","time":1799999990000,"baseUrl":"http://127.0.0.1:8080/v1","provider":"kapitsa","model":"qwen3","promptTokens":1000,"cachedTokens":900,"outputTokens":50,"durationMs":2500,"ttftMs":500,"stop":"stop","session":"s1","project":"/Users/j/code/app"}"#
        let reply = AgentReport.parse(Data(line.utf8), now: now)
        equal(reply?.event, .reply, "a reply")
        equal(reply?.agent, "oh-my-pi", "the agent")
        equal(reply?.host, "127.0.0.1", "the host of the base URL")
        equal(reply?.port, 8080, "the port of the base URL")
        equal(reply?.server, "localhost:8080", "this Mac's servers are keyed as localhost")
        equal(reply?.prompt, 1000, "prompt tokens")
        equal(reply?.cached, 900, "cached tokens")
        equal(reply?.output, 50, "output tokens")
        equal(reply?.projectName, "app", "the project's folder name")
        equal(reply?.tokensPerSecond, 25, "speed after the first token")
        equal(reply?.time, Date(timeIntervalSince1970: 1_799_999_990), "times are milliseconds")

        let start = AgentReport.parse(Data(#"{"event":"start","agent":"a","baseUrl":"https://studio.local/v1","model":"m","time":9999999999999}"#.utf8), now: now)
        equal(start?.event, .start, "a start, without a version")
        equal(start?.port, 443, "https without a port")
        equal(start?.time, now, "a time in the future counts as now")
        if let reply, let start {
            expect(!reply.sameCaller(as: start), "another agent and server is another caller")
        }

        expect(AgentReport.parse(Data(#"{"v":3,"event":"reply","agent":"a","baseUrl":"http://h:1","model":"m"}"#.utf8)) == nil, "a newer format is left alone")
        expect(AgentReport.parse(Data(#"{"event":"reply","agent":"a","model":"m"}"#.utf8)) == nil, "no server, no report")
        expect(AgentReport.parse(Data(#"{"event":"other","agent":"a","baseUrl":"http://h:1","model":"m"}"#.utf8)) == nil, "an unknown event")
        expect(AgentReport.parse(Data("not json".utf8)) == nil, "not JSON")
        equal(AgentReport.endpoint(of: "localhost:1234")?.port, 1234, "a base URL without a scheme")

        // The reports folder: whole lines only, from where the last read stopped.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tokenmeter-reports-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("agent.jsonl")
        try? Data("one\ntwo\nthr".utf8).write(to: file)
        try? Data("ignored".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        let first = AgentReportStore.readNew(in: folder, offsets: [:])
        equal(first.chunks.map { String(decoding: $0, as: UTF8.self) }, ["one\ntwo\n"], "whole lines, and only .jsonl files")
        equal(first.offsets, ["agent.jsonl": 8], "the offset after the last whole line")
        try? Data("one\ntwo\nthree\n".utf8).write(to: file)
        let second = AgentReportStore.readNew(in: folder, offsets: first.offsets)
        equal(second.chunks.map { String(decoding: $0, as: UTF8.self) }, ["three\n"], "the line is read once it is whole")
        equal(AgentReportStore.readNew(in: folder, offsets: second.offsets).chunks.count, 0, "nothing new, nothing read")
        try? Data("x\n".utf8).write(to: file)
        equal(AgentReportStore.readNew(in: folder, offsets: second.offsets).chunks.map { String(decoding: $0, as: UTF8.self) }, ["x\n"],
              "a file that got shorter is read from its start")
        // A long file seen for the first time is read from near its end.
        try? Data((String(repeating: "a", count: 99) + "\n" + "last\n").utf8).write(to: file)
        equal(AgentReportStore.readNew(in: folder, offsets: [:], firstRead: 10).chunks.map { String(decoding: $0, as: UTF8.self) }, ["aaaa\nlast\n"],
              "only the end of a file seen for the first time")
    }
}
