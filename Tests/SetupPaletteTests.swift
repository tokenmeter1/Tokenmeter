import Foundation

/// Welcome's checklist and the command palette.
extension Tests {
    static func setupChecklist() {
        typealias Inputs = SetupChecklist.Inputs
        var fresh = Inputs(platform: .linux, startsAtLogin: false)
        var steps = SetupChecklist.steps(fresh)
        equal(steps.map(\.id), ["login", "servers", "machines", "agent", "alerts"], "five steps, in Welcome's order")
        equal(steps.map(\.section), ["This computer", "This computer", "Your other machines", "Who is calling", "Alerts"], "each under its part of Welcome")
        expect(steps.allSatisfy { !$0.done }, "nothing is done on a fresh install")
        equal(steps.filter(\.primary).map(\.id), ["login"], "only the first open step's button is lit")
        equal(steps[0].action, "login", "the first step's button starts the service at login")
        equal(steps[3].action, "connect-agent", "the agent step opens Connect an Agent")
        equal(steps[2].action, "page:mesh", "the machines step opens the Mesh page")
        equal(steps[2].title, "Put Tokenmeter on your other machines", "with no other machine known, it says what Tokenmeter is for")

        fresh.startsAtLogin = true
        fresh.servers = [(engine: "llama.cpp", port: 8080, machine: ""), (engine: "vLLM", port: 8000, machine: "")]
        steps = SetupChecklist.steps(fresh)
        equal(steps[0].title, "The service is running and starts at login", "the mockup's first line on Linux")
        equal(steps[1].title, "2 servers found", "servers are counted")
        equal(steps[1].detail, "llama.cpp on port 8080, vLLM on port 8000", "and named with their ports")
        expect(steps[1].done && steps[1].button == "Add One on Another Port", "a done servers step still offers to add one")
        equal(steps.filter(\.primary).map(\.id), ["machines"], "the other machines are the next thing")
        equal(SetupChecklist.gizmoLine(steps, servers: 2), "Two servers found. Got more machines? Put me on each and I'll watch them all from here.",
              "Gizmo says what was found and what to do next")

        var mac = Inputs(platform: .mac, startsAtLogin: false)
        equal(SetupChecklist.steps(mac)[0].button, "Start at Login", "the Mac has the service start at login too")
        mac.savedEngines = ["Coder"]
        let saved = SetupChecklist.steps(mac)[1]
        expect(saved.done && saved.title == "1 server saved", "a saved engine counts while it isn't running")

        var heard = fresh
        heard.found = ["studio", "spark"]
        var step = SetupChecklist.steps(heard)[2]
        expect(!step.done && step.title == "2 machines running Tokenmeter found on this network" && step.button == "Add Them", "machines heard on the network are offered")
        equal(step.detail, "studio, spark. Add them and their servers show beside this computer's", "and named")
        heard.found = ["studio"]
        equal(SetupChecklist.steps(heard)[2].button, "Add It", "one machine is it")
        heard.asking = ["rack"]
        step = SetupChecklist.steps(heard)[2]
        expect(!step.done && step.title == "rack wants to join" && step.button == "Open Mesh", "a machine wanting in comes before the ones heard")
        heard.machines = [(name: "studio", online: true)]
        step = SetupChecklist.steps(heard)[2]
        expect(step.done && step.title == "1 other machine in the mesh" && step.detail == "studio. rack wants to join", "a member makes the step done, and who waits is still said")
        equal(SetupChecklist.steps(Inputs(platform: .mac, startsAtLogin: true))[0].section, "This Mac", "the Mac's own part")
        expect(SetupChecklist.intro(.linux).hasSuffix("starting with this computer."), "the intro says where to start")

        var all = fresh
        all.proxies = [9000]
        all.machines = [(name: "studio", online: true), (name: "rack", online: false)]
        all.alerts = ["A server stopping"]
        steps = SetupChecklist.steps(all)
        equal(steps[3].detail, "The Engine Proxy on port 9000 names its clients", "an Engine Proxy counts as seeing who calls")
        equal(steps[2].detail, "studio, rack (not answering)", "machines are named, the silent ones marked")
        let complete = SetupChecklist.answer(all, hidden: false, finished: false, kept: false)
        expect(complete.complete && complete.done == 5, "all five done")
        expect(!complete.shown && complete.finished, "Welcome goes away by itself once complete")
        expect(SetupChecklist.answer(all, hidden: false, finished: false, kept: true).shown, "unless it was brought back by hand")
        let open = SetupChecklist.answer(fresh, hidden: false, finished: true, kept: false)
        expect(!open.shown, "once finished it stays gone when a step comes undone (a server stopping)")
        expect(!SetupChecklist.answer(fresh, hidden: true, finished: false, kept: false).shown, "Close closes it")
        equal(SetupChecklist.sentence(["claude Code reports", "pi reports", "the Engine Proxy"]), "Claude Code reports, pi reports and the Engine Proxy", "a list as a sentence")
    }

    static func commandPalette() {
        typealias Sources = CommandPalette.Sources
        var sources = Sources(platform: .linux)
        sources.models = [
            Sources.Model(model: "Qwen3-Coder-30B", engine: "llama.cpp", machine: "here", machineName: "This PC", status: "online",
                          active: 4, slots: 4, tps: 61.2, apiURL: "http://127.0.0.1:8080/v1", labPlace: "llamacpp:8080"),
            Sources.Model(model: "Qwen3.8-Flash-Next", engine: "oMLX", machine: "studio.local", machineName: "studio", status: "loading",
                          active: nil, slots: nil, tps: nil, apiURL: nil, labPlace: nil),
            Sources.Model(model: "gemma-4-12b", engine: "Ollama", machine: "here", machineName: "This PC", status: "online",
                          active: 0, slots: nil, tps: nil, apiURL: "http://127.0.0.1:11434/v1", labPlace: "ollama:11434"),
        ]
        sources.machines = [Sources.Machine(address: "studio.local", name: "studio", online: true, servers: 1)]
        sources.engines = [Sources.Engine(id: "6F1E", name: "Coder", kind: "llama.cpp", address: "127.0.0.1:8080")]
        let items = CommandPalette.items(sources)

        let qwen = CommandPalette.search("qwen", in: items)
        equal(qwen.filter { $0.group == .models }.map(\.title), ["Qwen3-Coder-30B", "Qwen3.8-Flash-Next"], "both Qwen models, in order")
        equal(qwen.first?.detail, "llama.cpp on This PC · 4 of 4 busy · 61 tok/s", "a model says where it runs and how busy it is")
        equal(qwen.first?.action, "server:here", "a model opens its machine's server page")
        equal(qwen[1].detail, "oMLX on studio · loading", "a loading model says so")
        equal(qwen[1].tone, "blue", "and is blue")
        let actions = qwen.filter { $0.group == .actions }.map(\.title)
        expect(actions.contains("Why is Qwen3-Coder-30B slow?") && actions.contains("Test Qwen3-Coder-30B in the Tuning Lab")
               && actions.contains("Copy the API address of Qwen3-Coder-30B"), "a running model's actions are found by its name")
        expect(!actions.contains { $0.contains("Flash") }, "a model that isn't answering yet has no actions")
        expect(qwen.allSatisfy { $0.group != .pages || $0.title.lowercased().contains("qwen") || $0.keywords.contains("qwen") }, "nothing unrelated")
        expect(zip(qwen, qwen.dropFirst()).allSatisfy { CommandPalette.Group.allCases.firstIndex(of: $0.group)! <= CommandPalette.Group.allCases.firstIndex(of: $1.group)! },
               "sections in order: models, machines, actions, pages")

        equal(CommandPalette.search("usage", in: items).first { $0.group == .pages }?.action, "page:usage", "a page by its name")
        equal(CommandPalette.search("usage", in: items).first { $0.group == .pages }?.key, 3, "with its Ctrl number")
        equal(CommandPalette.search("coder usage", in: items).first { $0.group == .pages }?.action, "engine:6F1E", "a saved engine's Usage")
        equal(CommandPalette.search("mr", in: items).first { $0.group == .pages }?.title, "Machine Room", "letters in order find a page")
        equal(CommandPalette.search("notifications", in: items).first?.action, "settings:alerts", "a setting by a word it is about")
        equal(CommandPalette.search("docker", in: items).first?.action, "connect-agent", "Docker finds Connect an Agent first")
        equal(CommandPalette.search("studio", in: items).first { $0.group == .machines }?.action, "server:studio.local", "a machine by its name")
        expect(CommandPalette.search("zzzz", in: items).isEmpty, "nothing matches nonsense")
        let empty = CommandPalette.search("", in: items)
        expect(!empty.isEmpty && [CommandPalette.Group.models, .machines, .actions].allSatisfy { group in empty.filter { $0.group == group }.count <= 4 },
               "nothing typed lists a few of each")
        equal(empty.filter { $0.group == .pages }.compactMap(\.key), Array(1...9), "and the nine numbered pages")
        equal(empty.first { $0.group == .actions }?.title, "Connect an Agent", "the standing actions come before a model's")
        expect(!CommandPalette.search("test", in: items).contains { $0.action == "login" }, "a long word doesn't match scattered letters")
        expect(CommandPalette.pages(.linux).contains { $0.id == "engines" } && !CommandPalette.pages(.mac).contains { $0.id == "engines" },
               "Engines is a page on Linux only")
        equal(CommandPalette.pages(.mac).compactMap(\.key), Array(1...9), "Ctrl or Command 1 to 9 for the nine pages")
        equal(CommandPalette.words("Qwen3-Coder_30B"), ["qwen3", "coder", "30b"], "words split at punctuation")
    }
}
