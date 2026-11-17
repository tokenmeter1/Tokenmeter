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

/// Installing reporters: files, and the marked block of lines some agents' settings get.
extension Tests {
    static func agentInstaller() {
        let start = AgentReporter.blockStart, end = AgentReporter.blockEnd
        equal(AgentReporter.replacingBlock(in: "", with: "a = 1"), "\(start)\na = 1\n\(end)\n", "a block in an empty file")
        let mine = "- name: mine\n  config: {}\n"
        let added = AgentReporter.replacingBlock(in: mine, with: "- insert: []")
        equal(added, mine + "\n\(start)\n- insert: []\n\(end)\n", "added after what is there, a blank line between")
        equal(AgentReporter.replacingBlock(in: added, with: "- insert: []"), added, "installing again changes nothing")
        equal(AgentReporter.replacingBlock(in: added, with: "- insert: [x]"), mine + "\n\(start)\n- insert: [x]\n\(end)\n", "an update replaces the block")
        equal(AgentReporter.replacingBlock(in: added, with: nil), mine, "removing leaves the file as it was")
        equal(AgentReporter.replacingBlock(in: "\(start)\nold\n\(end)\nafter: 1\n", with: nil), "after: 1\n", "a block at the start")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tokenmeter-agents-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let home = folder.appendingPathComponent(".agent")
        let plugin = home.appendingPathComponent("plugins/tokenmeter.js")
        let shared = folder.appendingPathComponent("shared.txt")
        let config = home.appendingPathComponent("config.yml")
        var reporter = AgentReporter(id: "test", title: "Test", home: home,
                                     files: [AgentReporter.File(url: plugin, source: "v1\n"), AgentReporter.File(url: shared, source: "s\n", shared: true)],
                                     hookup: .textBlock(file: config, lines: "- load: tokenmeter"), coverage: "Everything.")
        equal(reporter.state, .agentMissing, "no agent folder, no agent")
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        equal(reporter.state, .notInstalled, "the agent is there")
        equal(reporter.file, config, "the file shown is the settings it changes")
        do { try reporter.install() } catch { expect(false, "install: \(error)") }
        equal(reporter.state, .installed, "installed")
        equal(try? String(contentsOf: config, encoding: .utf8), "\(start)\n- load: tokenmeter\n\(end)\n", "the settings name the plugin")
        reporter = AgentReporter(id: "test", title: "Test", home: home,
                                 files: [AgentReporter.File(url: plugin, source: "v2\n"), AgentReporter.File(url: shared, source: "s\n", shared: true)],
                                 hookup: .textBlock(file: config, lines: "- load: tokenmeter"), coverage: "Everything.")
        equal(reporter.state, .outdated, "a newer file")
        do { try reporter.remove() } catch { expect(false, "remove: \(error)") }
        equal(reporter.state, .notInstalled, "removed")
        expect(!FileManager.default.fileExists(atPath: plugin.path), "its own file is gone")
        expect(FileManager.default.fileExists(atPath: shared.path), "a shared file stays")
        equal(try? String(contentsOf: config, encoding: .utf8), "", "the settings no longer name it")

        // DeepSeek Harness: one patch list per profile, and a new profile's list is `[]`.
        let template = "# Your patch layer\n[]\n"
        let entry = "- insert:\n    - id: tokenmeter\n      name: '/x.mjs'"
        let patched = AgentReporter.addingPatch(in: template, lines: entry)
        equal(patched, "# Your patch layer\n\n\(start)\n\(entry)\n\(end)\n", "an empty list loses its []")
        equal(AgentReporter.addingPatch(in: patched, lines: entry), patched, "patching again changes nothing")
        equal(AgentReporter.removingPatch(in: patched), "# Your patch layer\n[]\n", "removing gives the empty list back")
        let theirs = "- insert:\n    - id: theirs\n      name: theirs\n"
        let both = AgentReporter.addingPatch(in: theirs, lines: entry)
        equal(both, theirs + "\n\(start)\n\(entry)\n\(end)\n", "next to the user's own entries")
        equal(AgentReporter.removingPatch(in: both), theirs, "removing leaves the user's entries")
        equal(AgentReporter.removingPatch(in: theirs), theirs, "nothing to remove")

        let dsh = folder.appendingPathComponent(".dsh")
        let profiles = dsh.appendingPathComponent("profiles")
        for name in ["web", "acp"] {
            let profile = profiles.appendingPathComponent(name)
            try? FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
            try? "{}\n".write(to: profile.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
            try? template.write(to: profile.appendingPathComponent("cordis.patch.yml"), atomically: true, encoding: .utf8)
        }
        try? FileManager.default.createDirectory(at: profiles.appendingPathComponent("stray"), withIntermediateDirectories: true)
        let harness = AgentReporter(id: "dsh", title: "dsh", home: dsh,
                                    files: [AgentReporter.File(url: dsh.appendingPathComponent("tokenmeter/tokenmeter.mjs"), source: "p\n")],
                                    hookup: .profilePatches(profiles: profiles, lines: entry), coverage: "Everything.")
        equal(AgentReporter.profilePatchFiles(in: profiles).map { $0.deletingLastPathComponent().lastPathComponent }, ["acp", "web"],
              "only folders dsh made are profiles")
        equal(harness.state, .notInstalled, "dsh is there")
        do { try harness.install() } catch { expect(false, "install dsh: \(error)") }
        equal(harness.state, .installed, "dsh installed")
        equal(try? String(contentsOf: profiles.appendingPathComponent("acp/cordis.patch.yml"), encoding: .utf8), patched, "each profile names the plugin")
        try? template.write(to: profiles.appendingPathComponent("web/cordis.patch.yml"), atomically: true, encoding: .utf8)
        equal(harness.state, .outdated, "a profile without the plugin")
        do { try harness.remove() } catch { expect(false, "remove dsh: \(error)") }
        equal(harness.state, .notInstalled, "dsh removed")
        equal(try? String(contentsOf: profiles.appendingPathComponent("acp/cordis.patch.yml"), encoding: .utf8), template, "back to the empty list")
        equal(try? String(contentsOf: profiles.appendingPathComponent("web/cordis.patch.yml"), encoding: .utf8), template, "untouched without the block")
        expect(!FileManager.default.fileExists(atPath: profiles.appendingPathComponent("stray/cordis.patch.yml").path), "a stray folder is left alone")

        let ids = AgentReporter.all.map(\.id)
        equal(Set(ids).count, ids.count, "every reporter has its own name")
        expect(AgentReporter.all.allSatisfy { !$0.files.isEmpty && !$0.coverage.isEmpty }, "every reporter has a file and says what it reports")
    }
}
