import Foundation

/// Every figure Gizmo can explain, the one list both windows, the web viewer and the command palette use: what
/// each figure is, in a sentence or two, by an id the pages put on the figure (an `objectName` of "figure:<id>" in
/// the KDE window, an `accessibilityIdentifier` on the Mac, a `data-figure` attribute on the web). Explain mode
/// shows the entry under the pointer with what Gizmo knows about it right now (`GizmoGuide.notes`); the palette
/// finds a figure by its words ("where is first token") and opens its page with Gizmo pointing at it.
enum GizmoGlossary {
    struct Figure: Encodable, Equatable {
        let id: String
        /// The command palette's page id.
        let page: String
        let title: String
        /// What it is, plainly.
        let what: String
        /// Words that find it besides its title.
        let keywords: String
    }

    static func figures(on page: String) -> [Figure] { all.filter { $0.page == page } }

    /// The figure with `id`; an id with a subject after a colon ("monitor.server:qwen3") finds its kind.
    static func figure(_ id: String) -> Figure? {
        let base = id.split(separator: ":", maxSplits: 1).first.map(String.init) ?? id
        return all.first { $0.id == base }
    }

    /// What was asked for without the asking: "where is the first token" is "first token".
    static func asked(_ query: String) -> String {
        query.replacingOccurrences(of: #"^\s*(where('s| is| are)?|what('s| is| are)?|find|show( me)?)(\s+|$)(the\s+)?"#,
                                   with: "", options: [.regularExpression, .caseInsensitive])
    }

    /// The figures matching every word typed, best first (scored as the command palette scores).
    static func search(_ query: String) -> [Figure] {
        let words = CommandPalette.words(asked(query))
        guard !words.isEmpty else { return [] }
        return all.enumerated().compactMap { order, figure -> (Figure, Int, Int)? in
            let item = CommandPalette.Item(id: figure.id, group: .pages, title: figure.title, detail: figure.page,
                                           keywords: figure.keywords, action: "")
            return CommandPalette.score(words, item).map { (figure, $0, order) }
        }
        .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 < $1.2 }
        .map(\.0)
    }

    static let all: [Figure] = {
        var list: [Figure] = []
        func add(_ id: String, _ title: String, _ what: String, _ keywords: String = "") {
            list.append(Figure(id: id, page: String(id.split(separator: ".")[0]), title: title, what: what, keywords: keywords))
        }
        // Monitor
        add("monitor.serversOnline", "Servers Online", "How many of the servers you picked are answering right now, out of all of them.", "online up down count")
        add("monitor.throughput", "Total Throughput", "Tokens written per second, added up over every server that reports it, this machine's and the others'.", "tok/s speed tokens per second writing")
        add("monitor.generated", "Tokens Generated", "Tokens the servers have written since they started, added up.", "output written total")
        add("monitor.prompt", "Prompt Tokens", "Tokens the servers have read from prompts since they started, added up.", "input read prompt total")
        add("monitor.active", "Active Requests", "Requests a server is answering this moment.", "running busy requests now")
        add("monitor.deferred", "Deferred Requests", "Requests waiting for a free slot. Anything above zero for long means a queue.", "waiting queue queued deferred")
        add("monitor.slots", "Slots", "How many requests a server can answer at once, and how many of them are busy.", "parallel slots busy concurrency")
        add("monitor.gpu", "GPU", "How busy the graphics card is, and how much of its memory is in use.", "gpu load graphics card vram memory")
        add("monitor.power", "Power", "What the processor and graphics draw now, and the tokens written per watt-hour.", "watts energy power tok/wh")
        add("monitor.gpuChart", "GPU Load Over Time", "Each machine's GPU load over the span you picked. Untick a line to hide it.", "gpu chart history load")
        add("monitor.speedChart", "Throughput Over Time", "Tokens written per second over the span you picked, per server. Switch to River for stacked bands: written above the line, read below it (cached hatched), with surges marked.", "speed chart history throughput river surge")
        add("monitor.servers", "Server Cards", "One card per server: its model, speed, first-token time, slots and how much of it Tokenmeter can see.", "server card model engine status first token")
        add("monitor.telemetry", "Telemetry", "How much of what a server does Tokenmeter can see: measured by the engine, timed by a proxy, or estimated.", "telemetry confidence measured estimated visibility")
        add("monitor.requests", "Named Requests", "Requests that came through the Engine Proxy or were reported by an agent, with who sent them.", "requests client agent named recent")
        add("monitor.machines", "Machine Cards", "Each machine: its memory, processor, heat and the network between them.", "machine memory cpu heat temperature swap network")
        add("monitor.live", "Agents Live", "Every call your agents make, as it happens.", "live calls feed failures")
        add("monitor.headline", "What Insights Noticed", "The most pressing thing Insights found, in one line. Open Insights for the evidence.", "insights headline anomaly")
        // Insights
        add("insights.attention", "Need Attention", "Findings still open: something that moved outside its own normal.", "open findings attention")
        add("insights.high", "High Priority", "Open findings that slow things down now or soon.", "priority urgent")
        add("insights.learning", "Still Learning", "Servers and models with too little history to know their normal yet.", "learning baseline history")
        add("insights.resolved", "Resolved Today", "Findings that went back to normal today.", "resolved fixed closed")
        add("insights.outlook", "Capacity Outlook", "How much more work this machine can take before it queues or runs out of memory.", "capacity headroom outlook room")
        add("insights.anomalies", "Anomalies", "Each finding with the figures it rests on, how sure it is, and what else it could be.", "anomaly finding evidence")
        add("insights.forecasts", "Forecasts", "Where a figure ends up if the trend continues, with a range and how it will be scored.", "forecast predict trend deadline memory disk")
        add("insights.history", "History", "What was found and what changed, day by day.", "history changes timeline log")
        add("insights.alerts", "Alerts", "The last alerts: how loud each was, which machine it was about, and where it went or why it didn't.", "alerts notifications sent held rate limit email webhook pushover gotify ntfy")
        add("insights.targets", "Targets", "What you declared good for a model, such as first token under 2 s for 95% of requests, with its error budget left and how fast it burns. Alerts when it burns too fast.", "targets slo error budget burn rate objective ttft tok/s uptime")
        add("insights.visibility", "Visibility", "What Tokenmeter can and can't see on each server, and what would let it see more.", "visibility telemetry blind spots")
        add("insights.sensitivity", "Sensitivity", "How far from normal something must move before it is flagged.", "sensitivity conservative aggressive threshold")
        // Usage
        add("usage.tokens", "Tokens", "Every token read and written in the range you picked, across all your machines.", "total tokens input output")
        add("usage.requests", "Requests", "Requests answered in the range, and on how many days.", "requests count days")
        add("usage.cache", "Prompt Cache", "The share of prompt tokens the servers took from their cache instead of reading again. Higher is faster.", "cache cached hit rate reuse")
        add("usage.streak", "Streak", "Days in a row with any use, and the longest run.", "streak days in a row")
        add("usage.busiest", "Busiest Day", "The day with the most tokens in the range.", "record busiest best day most")
        add("usage.chart", "Tokens by Day", "Tokens read and written each day.", "daily chart history")
        add("usage.models", "By Model", "Which models handled the tokens, biggest first.", "model share ranking")
        add("usage.spend", "Spend by Key", "What each key spent in the last 24 hours (as LiteLLM reports it) and what your local models' tokens would cost at their cloud twin's price. The two are kept apart.", "spend cost key api key litellm dollars budget would cost fingerprint")
        add("usage.clients", "By Client", "Which apps and agents sent the tokens, biggest first.", "client app agent share ranking")
        add("usage.cloud", "In the Cloud", "What the same tokens would cost on a cloud API, model by closest model.", "cost price cloud api dollars money")
        // Performance
        add("performance.live", "Watch Live", "Answers streaming through an Engine Proxy, piece by piece, with any stalls.", "waterfall stream live pieces stalls")
        add("performance.firstToken", "First Token", "How long a request waits before the first word comes back. Long prompts and queues make it longer.", "first token latency ttft wait")
        add("performance.writeSpeed", "Writing Speed", "Tokens written per second once the answer starts.", "writing speed decode tok/s")
        add("performance.readSpeed", "Reading Speed", "Prompt tokens read per second before the answer starts.", "reading speed prefill prompt tok/s")
        add("performance.promptReply", "Prompt and Reply", "The typical prompt and answer sizes, in tokens.", "prompt reply size length")
        add("performance.cacheSaved", "Cache Saved", "Time the prompt cache saved by not reading the same tokens again.", "cache saved time")
        add("performance.energy", "Energy", "Tokens per watt-hour: how much work each bit of power buys.", "energy efficiency watt tok/wh")
        add("performance.speedOverTime", "Writing Speed by Day", "Each model's writing speed day by day, so a change shows.", "speed over time chart history model")
        add("performance.models", "Models Compared", "Each model's speeds, first token, cache and energy, with how often it was slow.", "model table speeds slow")
        add("performance.clients", "By Client", "Each app or agent: how big its prompts are and how fast its answers come.", "client table agent")
        add("performance.servers", "Server Activity", "How long each server was online and busy, and its energy.", "server busy online share")
        add("performance.reliability", "Reliability", "How requests ended: finished on their own, cut off at the length limit, aborted or failed.", "reliability finish reason cut off aborted failed length")
        add("performance.grades", "How These Timings Were Measured", "Measured by the engine, timed from outside, averaged from totals, inferred, or unknown.", "measured timed averaged inferred grade")
        // Sessions
        add("sessions.list", "Recent Sessions", "Your coding agents' sittings: one per agent and project, split into tasks.", "sessions agents list")
        add("sessions.wait", "Where the Wait Went", "A task's time split into the model, tools, waiting for you, and what Tokenmeter couldn't see.", "wait waterfall model tools idle breakdown slow task")
        add("sessions.model", "Model", "Time the model spent reading and writing.", "model time")
        add("sessions.toolTime", "Tools", "Time spent in tools such as search or the shell, as the agent or the MCP Proxy saw it.", "tool time mcp")
        add("sessions.idle", "Waiting for You", "Time the agent waited for your answer or approval.", "idle waiting approval you")
        add("sessions.context", "Peak Context", "The largest prompt in the session. Big contexts make every turn slower.", "context peak tokens window")
        add("sessions.tasks", "Tasks", "Each task with how long it took and where the time went.", "tasks table took")
        add("sessions.tools", "Tools Used", "Each MCP server and tool: how often it ran, how long it took and how often it failed.", "tools mcp servers failed p90")
        add("sessions.trace", "Trace", "Every request and tool call of a task, in order or slowest first.", "trace x-ray calls order")
        // Tuning Lab
        add("lab.server", "Server to Test", "The server and model the Lab runs its tests against.", "server model pick test")
        add("lab.profiles", "Profiles", "Fastest, most throughput or quietest: what the Lab tries to find for you.", "profile fastest throughput quietest")
        add("lab.standard", "Standard Runs", "The same recipe on any machine, stamped only when the machine was quiet.", "standard benchmark recipe core-v2 quiet")
        add("lab.standardRuns", "Standard Run History", "Every standard run kept: review, export, note, compare or delete.", "standard history review export tmbench")
        add("lab.standardCompare", "Two Standard Runs", "Figure by figure, and whether the setups match.", "standard compare faster slower setup")
        add("lab.run", "Batch Test", "Short, cold, warm, reply and at-once tests, repeated to be sure.", "run test benchmark start")
        add("lab.results", "Runs", "Each run's figures against your baseline, with why they may be off.", "results baseline compare")
        add("lab.workload", "Workload Like This", "A test shaped like a stretch you picked from real use.", "workload replay stretch shaped")
        // Agents
        add("agents.connect", "Connect an Agent", "Shows which agents call your servers and sets up the ones that can report their tasks.", "connect setup agent reporter")
        add("agents.here", "Coding Agents on This Computer", "Each agent found here, whether it reports, and when it last did.", "agents claude codex reporting hooks plugins")
        add("agents.elsewhere", "Coding Agents Elsewhere", "Agents in Docker, a VM or another folder that report here.", "docker vm elsewhere folder")
        add("agents.mcp", "MCP Servers", "The MCP servers your agents use, and whether calls to them go through the MCP Proxy.", "mcp servers proxy tools")
        // Mesh
        add("mesh.members", "In the Mesh", "Your machines that share with each other, their versions and roles.", "machines members version fleet")
        add("mesh.found", "Found on This Network", "Tokenmeters nearby that aren't in the mesh yet.", "found discover nearby network")
        add("mesh.wants", "Wants to Join", "Machines asking to join. Let them in or turn them away.", "join request allow")
        add("mesh.viewers", "Viewers", "Phones and browsers that can view your machines, read-only.", "viewers phone browser web read-only")
        add("mesh.add", "Add by Address", "Adds a machine the network didn't find by itself.", "add address manual")
        add("mesh.install", "Install on Another Machine", "Puts Tokenmeter on another machine over SSH.", "install ssh remote")
        // Settings
        add("settings.gizmoPresence", "Gizmo on Pages", "How often Gizmo speaks up on the pages: Chatty, Helpful, Quiet or Off.", "gizmo quiet mode presence chatty helpful off")
        return list
    }()
}

extension GizmoGuide {
    /// What Gizmo says about a figure in Explain mode: what it is, and the notes about it right now.
    struct Explanation: Encodable {
        let figure: GizmoGlossary.Figure
        /// Plain sentences about the figure now; empty when nothing on it stands out.
        let now: [String]
    }

    static func explain(_ id: String, notes: [GizmoNote]) -> Explanation? {
        guard let figure = GizmoGlossary.figure(id) else { return nil }
        let base = figure.id
        let now = notes.filter { ($0.figure?.split(separator: ":").first.map(String.init) ?? $0.figure) == base }.map(\.text)
        return Explanation(figure: figure, now: now)
    }
}
