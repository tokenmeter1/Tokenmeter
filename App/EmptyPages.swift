import Foundation

/// What an empty page says (U9): what would fill it, and a button or two that go where that is done (Connect an
/// Agent, the proxy setting, Add an Engine), the same actions as the command palette's. The Mac app builds it in
/// process; the Linux service answers it as `GET /empty` for the KDE window, so both say the same.
enum EmptyPages {
    struct Action: Encodable, Equatable {
        let title: String
        /// The command palette's action string: "connect-agent", "settings:proxy", "add-engine"…
        let action: String
    }

    struct State: Encodable, Equatable {
        let title: String
        let text: String
        /// The first is the one to press, lit in the accent colour.
        let actions: [Action]
    }

    /// The pages that can be empty, as the KDE window names them.
    enum Page: String, CaseIterable {
        case monitor, usage, performance, sessions, dig, engines
    }

    static let connectAgent = Action(title: "Connect an Agent", action: "connect-agent")
    static let setUpProxy = Action(title: "Set Up an Engine Proxy", action: "settings:proxy")
    static let addEngine = Action(title: "Add an Engine", action: "add-engine")
    static let addMachine = Action(title: "Add Another Machine", action: "page:mesh")

    /// The commands that start a server Tokenmeter finds by itself on its usual port.
    static func startCommands(_ platform: SetupChecklist.Platform) -> String {
        platform == .mac
            ? "`kapitsa serve`, `omlx serve`, `mtplx serve`, `splash serve`, `vllm serve`, `llama-server`, `lms server start`, `ollama serve`, `lemonade-server serve` or `strata serve`"
            : "`llama-server`, `vllm serve`, `sglang serve`, `trtllm-serve`, `ollama serve`, `lemonade-server serve`, `litellm`, `ninfer-serve`, `basalt serve`, `strata serve` or LM Studio"
    }

    /// What a page says when it has nothing, worked out from the same facts as Welcome's steps.
    static func state(_ page: Page, _ inputs: SetupChecklist.Inputs) -> State {
        let here = inputs.platform == .mac ? "this Mac" : "this computer"
        let noServers = inputs.servers.isEmpty
        let agents = inputs.reporters + inputs.elsewhere
        let agentHelps = agents.isEmpty && !inputs.reportsSeen
        let proxyHelps = inputs.proxies.isEmpty
        let startOne = "No server is running yet. Start one with \(startCommands(inputs.platform)) and it shows up by itself, or add one on another port or machine under Engines."
        switch page {
        case .monitor:
            return State(title: "No Server Running",
                         text: "Start a model server with \(startCommands(inputs.platform)). Servers on \(here) show here on their usual ports, however they were started. Add a server on another port or machine under Engines, or another machine running Tokenmeter on the Mesh page.",
                         actions: [addEngine, addMachine])
        case .usage:
            if noServers { return State(title: "No Usage Yet", text: "Usage counts the tokens your servers report. " + startOne, actions: [addEngine]) }
            return State(title: "No Usage Yet",
                         text: "Send a model a request from any app and its tokens are counted here from then on. Servers that don't report their use (Ollama, LM Studio) are counted when apps reach them through Tokenmeter's Engine Proxy, and a coding agent connected to Tokenmeter names itself as the client.",
                         actions: (proxyHelps ? [setUpProxy] : []) + (agentHelps ? [connectAgent] : []))
        case .performance:
            if noServers { return State(title: "No Requests Yet", text: "Performance times the requests your servers finish. " + startOne, actions: [addEngine]) }
            return State(title: "No Requests Yet",
                         text: "Each request that finishes while Tokenmeter runs is timed here: how long the first token took and how fast the answer came. Engines that report totals only (oMLX, vLLM, llama.cpp) are timed one request at a time when apps go through Tokenmeter's Engine Proxy, or when a coding agent reports its requests.",
                         actions: (proxyHelps ? [setUpProxy] : []) + (agentHelps ? [connectAgent] : []))
        case .sessions:
            if agentHelps {
                return State(title: "No Sessions in This Time",
                             text: "Sessions are built from the requests that finish, grouped by the app that sent them and guessed from the gaps between them. A coding agent connected to Tokenmeter (Claude Code, Codex, Pi, OpenCode and others) names its own sessions, tasks and tools, so connect one to see where its time went.",
                             actions: [connectAgent] + (proxyHelps ? [setUpProxy] : []))
            }
            let named = agents.isEmpty ? "Your coding agents" : list(Array(agents.prefix(3)))
            return State(title: "No Sessions in This Time",
                         text: "No request finished in these days. \(named) report to Tokenmeter, so the next session shows here; pick more days to see earlier ones.",
                         actions: [])
        case .dig:
            return State(title: "No Timed Requests in This Time",
                         text: "Dig Deeper takes apart requests that have their own timings. Engines that report totals only (oMLX, vLLM, llama.cpp) get them when apps go through Tokenmeter's Engine Proxy, or when a coding agent reports its requests. Pick more days to see earlier ones.",
                         actions: (proxyHelps ? [setUpProxy] : []) + (agentHelps ? [connectAgent] : []))
        case .engines:
            return State(title: "No Engines Added",
                         text: "Servers on their usual ports on \(here) show on the Monitor by themselves, so most need nothing here. Add one when it listens on another port, runs on another machine, or to name it and keep its own Usage page.",
                         actions: [addEngine])
        }
    }

    /// Every page's state, for `GET /empty`.
    static func all(_ inputs: SetupChecklist.Inputs) -> [String: State] {
        Dictionary(uniqueKeysWithValues: Page.allCases.map { ($0.rawValue, state($0, inputs)) })
    }

    @MainActor static func current(platform: SetupChecklist.Platform) -> [String: State] {
        all(SetupChecklist.inputs(platform: platform, startsAtLogin: false))
    }

    /// "Claude Code", "Claude Code and Codex", "Claude Code, Codex and Pi".
    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names.last!
    }
}
