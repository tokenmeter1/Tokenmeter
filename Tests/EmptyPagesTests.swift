import Foundation

/// Empty pages name what would fill them and lead there (U9).
extension Tests {
    static func emptyPages() {
        var fresh = SetupChecklist.Inputs(platform: .linux, startsAtLogin: false)
        let monitor = EmptyPages.state(.monitor, fresh)
        equal(monitor.actions.map(\.action), ["add-engine", "settings:machines"], "an empty Monitor leads to Add an Engine and Other Machines")
        expect(monitor.text.contains("`sglang serve`") && !monitor.text.contains("`omlx serve`"), "with the Linux servers' commands")
        expect(EmptyPages.state(.monitor, SetupChecklist.Inputs(platform: .mac, startsAtLogin: false)).text.contains("`omlx serve`"), "and the Mac's on a Mac")

        equal(EmptyPages.state(.performance, fresh).actions.map(\.action), ["add-engine"], "with no server, Performance asks for one first")
        fresh.servers = [(engine: "llama.cpp", port: 8080, machine: "")]
        equal(EmptyPages.state(.performance, fresh).actions.map(\.action), ["settings:proxy", "connect-agent"],
              "with a server, it offers the proxy and an agent, which time requests one by one")
        equal(EmptyPages.state(.usage, fresh).actions.map(\.action), ["settings:proxy", "connect-agent"], "Usage too")
        equal(EmptyPages.state(.sessions, fresh).actions.first?.action, "connect-agent", "Sessions leads with Connect an Agent")

        var set = fresh
        set.proxies = [9000]
        set.reporters = ["Claude Code", "Codex"]
        expect(EmptyPages.state(.performance, set).actions.isEmpty, "a button goes once what it leads to is done")
        let sessions = EmptyPages.state(.sessions, set)
        expect(sessions.actions.isEmpty && sessions.text.contains("Claude Code and Codex report"), "Sessions then names the agents that report")
        equal(Set(EmptyPages.all(set).keys), Set(EmptyPages.Page.allCases.map(\.rawValue)), "GET /empty answers every page")

        // Every action is one the command palette knows, so both windows can do it.
        let known: Set<String> = ["add-engine", "connect-agent", "settings:proxy", "settings:machines"]
        for page in EmptyPages.Page.allCases {
            for action in EmptyPages.state(page, fresh).actions + EmptyPages.state(page, SetupChecklist.Inputs(platform: .mac, startsAtLogin: false)).actions {
                expect(known.contains(action.action), "\(page.rawValue): \(action.action) is a palette action")
            }
        }
        // The KDE pages show it.
        for (file, name) in [("MonitorPage", "monitor"), ("UsagePage", "usage"), ("PerformancePage", "performance"),
                             ("SessionsPage", "sessions"), ("DigPage", "dig"), ("EnginesPage", "engines")] {
            let qml = (try? String(contentsOfFile: "Linux/kde/ui/\(file).qml", encoding: .utf8)) ?? ""
            expect(qml.contains("name: \"\(name)\""), "\(file).qml shows the \(name) empty state")
        }
    }
}
