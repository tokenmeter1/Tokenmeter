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
    @MainActor static func agentInstaller() {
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
        equal(ids, AgentReporter.usualFolders.map(\.id), "every agent has a reporter")
        agentsElsewhere()
    }

    /// An agent in another folder, a container or a VM.
    @MainActor static func agentsElsewhere() {
        // Another folder: every file and setting moves with it, and the hook script hears of it through the agent's variable.
        let custom = URL(fileURLWithPath: "/work/claude", isDirectory: true)
        let claude = AgentReporter.make("claude-code", home: custom, custom: true)
        equal(claude?.file.path, "/work/claude/settings.json", "the settings in the chosen folder")
        if case .hookScript(_, _, let env)? = claude?.hookup {
            equal(env, ["CLAUDE_CONFIG_DIR": "/work/claude"], "the hook script is told the folder")
        } else { expect(false, "Claude Code runs the hook script") }
        if case .hookScript(_, _, let env)? = AgentReporter.make("claude-code", home: custom)?.hookup {
            expect(env.isEmpty, "the usual folder needs no variable")
        }
        equal(AgentReporter.make("copilot-cli", home: custom)?.file.path, "/work/claude/hooks/tokenmeter.json", "Copilot's own hooks file")
        equal(AgentReporter.make("oh-my-pi", home: URL(fileURLWithPath: "/x/omp"))?.files.first?.url.path,
              "/x/omp/agent/extensions/tokenmeter.ts", "a plugin in the chosen folder")
        if case .profilePatches(_, let lines)? = AgentReporter.make("deepseek-harness", home: URL(fileURLWithPath: "/x/dsh"))?.hookup {
            expect(lines.contains("'/x/dsh/tokenmeter/tokenmeter.mjs'"), "dsh loads the plugin from its chosen folder")
        }
        expect(AgentReporter.make("nope", home: custom) == nil, "an unknown agent")
        let user = FileManager.default.homeDirectoryForCurrentUser
        equal(AgentReporter.all.first { $0.id == "opencode" }?.usualHome, user.appendingPathComponent(".config/opencode", isDirectory: true),
              "the usual folder is kept for Settings")

        let env = "noise from a profile\n__tokenmeter_env__\nPATH=/bin\nCODEX_HOME=/work/codex\nCLAUDE_CONFIG_DIR=/a=b\n"
        equal(AgentFolders.parseEnvironment(env), ["CODEX_HOME": "/work/codex", "CLAUDE_CONFIG_DIR": "/a=b"], "the agents' variables from the login shell")
        expect(AgentFolders.parseEnvironment("CODEX_HOME=/x\n").isEmpty, "nothing before the marker")

        // A container's name for this machine counts as this machine.
        equal(UsageStore.serverKey(host: "host.docker.internal", port: 8080), "localhost:8080", "Docker's name for the host")
        equal(UsageStore.serverKey(host: "host.containers.internal", port: 8080), "localhost:8080", "Podman's name for the host")
        equal(UsageStore.serverKey(host: "studio.example", port: 8080), "studio.example:8080", "another machine stays itself")

        // The setup script says hello; reports from there carry the machine's name.
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let hello = AgentReport.parse(Data(#"{"v":2,"event":"hello","agent":"claude-code","machine":"dev-box","place":"Docker","time":1799999990000}"#.utf8), now: now)
        equal(hello?.event, .hello, "a hello")
        equal(hello?.machine, "dev-box", "the machine")
        equal(hello?.place, "docker", "the place, in lower case")
        expect(AgentReport.parse(Data(#"{"v":2,"event":"hello","agent":"claude-code"}"#.utf8)) == nil, "a hello names its machine")
        let store = ElsewhereStore.shared
        store.reset()
        if let hello { store.note(hello) }
        equal(store.agents.map(\.id), ["claude-code@dev-box"], "the agent is elsewhere")
        equal(store.agents.first?.placeTitle, "Docker container", "in a Docker container")
        expect(store.agents.first?.reporting == false, "not reporting yet")
        expect(store.agents.first?.status(now: now).contains("waiting") == true, "waiting for the first request")
        let reply = AgentReport.parse(Data(#"{"v":2,"event":"reply","agent":"claude-code","machine":"dev-box","baseUrl":"http://host.docker.internal:8080","model":"m","outputTokens":5,"time":1799999995000}"#.utf8), now: now)
        if let reply { store.note(reply) }
        equal(reply?.server, "localhost:8080", "its server is this machine's")
        expect(store.agents.first?.reporting == true, "reporting")
        equal(store.agents.first?.status(now: now), "Last request 5 s ago", "when it last reported")
        if let local = AgentReport.parse(Data(#"{"event":"reply","agent":"claude-code","baseUrl":"http://127.0.0.1:8080","model":"m"}"#.utf8), now: now) {
            store.note(local)
        }
        equal(store.agents.count, 1, "a report without a machine is this machine's own")
        store.forget("claude-code@dev-box")
        expect(store.agents.isEmpty, "forgotten")

        // The kit a container installs from.
        let kit = FileManager.default.temporaryDirectory.appendingPathComponent("tokenmeter-kit-\(UUID().uuidString)/kit")
        defer { try? FileManager.default.removeItem(at: kit.deletingLastPathComponent()) }
        do { try AgentKit.write(to: kit) } catch { expect(false, "write the kit: \(error)") }
        equal(try? String(contentsOf: kit.appendingPathComponent("setup.py"), encoding: .utf8), AgentReporterSources.setupScript + "\n", "the setup script")
        expect(FileManager.default.fileExists(atPath: kit.appendingPathComponent("openclaw/openclaw.plugin.json").path), "every reporter file")
        expect(FileManager.default.fileExists(atPath: kit.deletingLastPathComponent().appendingPathComponent("reports").path), "the reports folder")
        equal(AgentKit.dockerCommand("codex"), "python3 /tokenmeter/kit/setup.py install codex", "the command")
        equal(AgentKit.dockerCommand("codex", name: "my box"), "python3 /tokenmeter/kit/setup.py install codex --name 'my box'", "a name is quoted")
        equal(AgentKit.quoted("it's"), "'it'\\''s'", "a quote in a name")
        agentNetwork()
    }

    /// Reports from a VM or another computer: only with the key, and only while they are accepted.
    @MainActor static func agentNetwork() {
        let wasAccepting = AgentNetwork.accepting
        defer { AgentNetwork.accepting = wasAccepting }
        let key = AgentNetwork.newKey()
        expect(key.count == 32, "a key of 16 random bytes")
        func request(_ path: String, query: String = "", local: Bool, headers: [String: String] = [:]) -> LocalRequest {
            var all = headers
            all[LocalRequest.peerHeader] = local ? "local" : "remote"
            return LocalRequest(method: "GET", path: path, query: query, headers: all, body: Data())
        }
        AgentNetwork.accepting = false
        expect(AgentNetwork.allows(request("/v1/agent-reports", local: true)), "this machine needs no key")
        expect(!AgentNetwork.allows(request("/v1/agent-reports", local: false, headers: ["authorization": "Bearer \(key)"])),
               "nothing from other machines until they are accepted")
        AgentNetwork.accepting = true
        expect(AgentNetwork.allows(request("/v1/agent-reports", local: false, headers: ["authorization": "Bearer \(key)"])), "the key as a bearer")
        expect(AgentNetwork.allows(request("/agents/kit", query: "file=pi/tokenmeter.ts&key=\(key)", local: false)), "the key in the query")
        expect(!AgentNetwork.allows(request("/v1/agent-reports", local: false)), "no key")
        expect(!AgentNetwork.allows(request("/v1/agent-reports", local: false, headers: ["x-tokenmeter-key": String(key.dropLast())])), "a wrong key")

        let served = AgentNetwork.setupScript(for: request("/agents/setup.py", query: "key=\(key)", local: false, headers: ["host": "192.168.1.30:7733"]))
        let script = String(decoding: served.body, as: UTF8.self)
        equal(served.code, 200, "the setup script")
        expect(script.contains("SERVER = \"http://192.168.1.30:7733\"\n"), "with the address the machine reached this one at")
        expect(script.contains("KEY = \"\(key)\"\n"), "and the key")
        equal(AgentNetwork.setupScript(for: request("/agents/setup.py", local: false)).code, 403, "not without the key")
        let file = AgentNetwork.kitFile(for: request("/agents/kit", query: "file=hooks%2Ftokenmeter_hook.py&key=\(key)", local: false))
        equal(String(decoding: file.body, as: UTF8.self), AgentReporterSources.hookScript + "\n", "a file of the kit")
        equal(AgentNetwork.kitFile(for: request("/agents/kit", query: "file=../etc/passwd&key=\(key)", local: false)).code, 404, "only the kit's files")

        equal(AgentNetwork.command("pi", address: "192.168.1.30", port: 7733),
              "curl -fsS 'http://192.168.1.30:7733/agents/setup.py?key=\(key)' | python3 - install pi", "the command")
        expect(AgentNetwork.command("pi", address: "fe80::1", port: 7733).contains("http://[fe80::1]:7733/"), "an IPv6 address in brackets")
        expect(AgentNetwork.command("pi", address: "a", port: 1, name: "my vm").hasSuffix(" --name 'my vm'"), "a name")
        expect(!AgentNetwork.addresses().contains { $0.hasPrefix("127.") }, "not this machine's loopback")
    }
}
