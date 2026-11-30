import Foundation

/// One line in a drawer: a name on the left, a figure on the right, and underneath it where the figure came
/// from or why there isn't one. A line whose figure is missing keeps its place, so the drawer reads as a
/// complete account of the engine rather than a list of whatever happened to be reported.
struct DrawerRow: Encodable, Equatable {
    var name: String
    /// The figure, or "—" when nothing reports it.
    var text: String
    var tone: String = "ink"
    /// False greys the figure and means `detail` says why it is missing.
    var known: Bool = true
    /// Where it came from ("From llama.cpp /slots.") or what to switch on to get it.
    var detail: String = ""
    /// "Reported", "Not switched on", "Not supported", "Last known": shown as a small pill in the telemetry
    /// section, and empty everywhere else.
    var pill: String = ""
    /// Set on a row that stands for another facility or machine, so clicking it opens that drawer.
    var opens: String = ""
}

/// One part of a drawer. A section with no rows shows `empty` instead, which always says why it is empty.
struct DrawerSection: Encodable, Equatable, Identifiable {
    var id: String
    var title: String
    /// A sentence under the title, where the section needs one.
    var note: String = ""
    var rows: [DrawerRow] = []
    var empty: String = ""
}

/// Everything there is to say about one building or one plot, in the order the drawer shows it. Built once,
/// here, so the Mac's drawer and the KDE app's drawer hold the same account of a server.
struct RoomDrawer: Encodable, Equatable, Identifiable {
    var id: String
    /// "facility" or "machine".
    var kind: String
    var title: String
    var subtitle: String
    /// The one-line state: "2 of 4 desks busy · 3 waiting · 48 tok/s".
    var state: String
    var tone: String
    var badges: [String] = []
    /// What the Doctor found, and the first thing to try about it.
    var trouble: String = ""
    var advice: String = ""
    /// The Tuning Lab setting the finding can be tested against, when it has one.
    var lab: String = ""
    var sections: [DrawerSection] = []
}

// MARK: - Building the drawers

/// Turning the campus into drawers: one per building, one per plot. Everything the sections show comes from a
/// `Reading`, the engine capability table, the request log or the recorded frames, so a figure the engine
/// never reported is a dash with a reason rather than a blank.
enum RoomDrawers {
    /// Recent requests listed in the drawer at most.
    static let mostRequests = 6
    /// How far back the performance and trend sections look.
    static let span: TimeInterval = 3600

    /// A drawer for every facility and every plot on the campus.
    static func all(_ campus: CampusState, findings: [DoctorFinding] = [], requests: [LoggedRequest] = [],
                    frames: [RoomFrame] = [], now: Date = Date()) -> [RoomDrawer] {
        let plots = Dictionary(campus.plots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var drawers = campus.facilities.map { one in
            facility(one, on: plots[one.machineID], findings: findings, requests: requests, frames: frames,
                     beside: campus.facilities.filter { $0.group == one.group && $0.id != one.id && !one.group.isEmpty },
                     now: now)
        }
        drawers += campus.plots.map {
            machine($0, facilities: campus.facilities(on: $0.id), findings: findings, frames: frames, now: now)
        }
        // A prefill helper whose machine is on the campus has a building, so it has a drawer.
        let sites = CampusScene.helperSites(campus)
        drawers += sites.filter { !$0.plot.isEmpty }.map { helper($0, on: plots[$0.plot]) }
        for index in drawers.indices where drawers[index].kind == "facility" {
            guard let facility = campus.facilities.first(where: { $0.id == drawers[index].id }),
                  let paired = facility.helper else { continue }
            let site = sites.first { $0.serves.contains { $0.id == facility.id } }
            drawers[index].sections.insert(helperSection(paired, opens: site.map { $0.plot.isEmpty ? "" : $0.id } ?? "",
                                                         machine: site.flatMap { plots[$0.plot]?.name }),
                                           at: min(2, drawers[index].sections.count))
        }
        // So has the workshop of MCP servers on a machine.
        drawers += (campus.tools ?? []).filter { site in !site.servers.isEmpty && plots[site.plot] != nil }.map { tools($0, on: plots[$0.plot]) }
        return drawers
    }

    // MARK: MCP servers

    /// The drawer of a machine's workshop: each MCP server coding agents use there, who uses it, and its calls.
    static func tools(_ site: MCPTools.Site, on plot: PlotState?) -> RoomDrawer {
        let running = site.running, name = plot?.name ?? "this machine"
        let seconds = site.servers.map(\.seconds).reduce(0, +), runs = site.servers.map(\.runs).reduce(0, +)
        var drawer = RoomDrawer(id: CampusScene.toolID(site.plot), kind: "tools", title: "MCP servers · \(name)",
                                subtitle: site.servers.count == 1 ? "1 server coding agents use here" : "\(site.servers.count) servers coding agents use here",
                                state: plot?.online == false ? "\(name) doesn't answer"
                                    : running > 0 ? "\(running) \(running == 1 ? "call" : "calls") running now"
                                    : runs > 0 ? "\(runs) \(runs == 1 ? "call" : "calls") · \(CampusScene.toolTime(seconds)) in the last hour" : "No calls in the last hour",
                                tone: plot?.online == false ? "grey" : "teal")
        var servers = DrawerSection(id: "servers", title: "Servers")
        servers.note = "From the list each agent sends of the MCP servers it is set up with: a name and a place, never arguments, headers or keys."
        servers.rows = site.servers.map { server in
            DrawerRow(name: server.name, text: server.running > 0 ? "\(server.running) running" : server.detail.isEmpty ? "listed" : server.detail,
                      tone: server.running > 0 ? "teal" : "ink",
                      detail: "Used by \(server.agents.joined(separator: ", "))." + (server.running > 0 && !server.detail.isEmpty ? " \(server.detail.prefix(1).uppercased() + server.detail.dropFirst())." : ""))
        }
        drawer.sections.append(servers)
        var time = DrawerSection(id: "time", title: "Tool time, last hour")
        time.note = "As the agents reporting to this machine timed each call. Agents that report to another machine are counted there."
        time.rows = site.servers.filter { $0.runs > 0 }.map { server in
            DrawerRow(name: server.name, text: "\(server.runs) \(server.runs == 1 ? "call" : "calls") · \(CampusScene.toolTime(server.seconds))",
                      tone: server.failed > 0 ? "amber" : "ink",
                      detail: server.failed > 0 ? "\(server.failed) failed." : "")
        }
        time.empty = "No agent reporting to this machine called these servers in the last hour."
        drawer.sections.append(time)
        return drawer
    }

    // MARK: A prefill helper

    /// The drawer of a machine reading the first layers of prompts for models on another machine.
    static func helper(_ site: CampusScene.HelperSite, on plot: PlotState?) -> RoomDrawer {
        let helper = site.helper
        var drawer = RoomDrawer(id: site.id, kind: "helper", title: "Prefill helper · \(site.name)",
                                subtitle: "oMLX Prefill Accelerator · \(plot?.name ?? site.name)",
                                state: helper.line, tone: helper.reading ? "lime" : helper.isUp ? "green" : "grey")
        if helper.outOfMemory { drawer.badges.append("Out of memory") }
        if let reason = helper.reason, !reason.isEmpty { drawer.trouble = reason }
        drawer.sections = [helperSection(helper, opens: "", machine: plot?.name)]
        if let flows = plot?.helperFlows, !flows.isEmpty {
            var traffic = DrawerSection(id: "traffic", title: "Sending now")
            traffic.note = NetworkWords.helperMethod
            traffic.rows = flows.map { flow in
                DrawerRow(name: "To \(flow.peer)", text: "↑ \(NetworkWords.rate(flow.sentPerSecond))  ↓ \(NetworkWords.rate(flow.receivedPerSecond))",
                          tone: "lime", detail: "Port \(flow.port), measured on \(plot?.name ?? "the helper's machine").")
            }
            drawer.sections.append(traffic)
        }
        var serves = DrawerSection(id: "serves", title: "Reads prompts for")
        serves.note = "oMLX on these machines sends the first layers of each long prompt here. Prompts under 2,048 tokens, and prompts with images, stay on their own machine."
        serves.rows = site.serves.map { facility in
            DrawerRow(name: facility.modules.first?.model ?? facility.engine,
                      text: facility.helper?.reading == true ? "Reading now" : facility.machine,
                      tone: facility.helper?.reading == true ? "lime" : "ink", detail: facility.machine, opens: facility.id)
        }
        drawer.sections.append(serves)
        return drawer
    }

    /// What oMLX says about a prefill helper, and what it doesn't.
    static func helperSection(_ helper: PrefillHelper, opens: String, machine: String?) -> DrawerSection {
        var section = DrawerSection(id: "helper", title: "Prefill helper")
        section.note = "Another machine reads the first layers of each long prompt and sends what they made back as it goes. oMLX reports the helper's state and its last prompt, not how long each part took."
        func row(_ name: String, _ text: String?, tone: String = "ink", detail: String = "") -> DrawerRow {
            guard let text, !text.isEmpty else {
                return DrawerRow(name: name, text: "—", tone: "grey", known: false, detail: "oMLX doesn't say.")
            }
            return DrawerRow(name: name, text: text, tone: tone, detail: detail)
        }
        section.rows = [DrawerRow(name: "Helper", text: helper.name, tone: "lime",
                                  detail: machine.map { "Runs on \($0)." } ?? "Its machine isn't on the campus.", opens: opens),
                        row("State", helper.stateWords, tone: helper.reading ? "lime" : helper.isUp ? "green" : "amber",
                            detail: helper.reason ?? ""),
                        row("Graphics", helper.device),
                        row("Joined by", helper.linkName),
                        row("Layers", helper.held.map { held in helper.used.map { "\($0) of \(held)" } ?? "\(held)" }, tone: "lime",
                            detail: "Layers the helper reads; this machine reads the rest and keeps the whole cache."),
                        row("Last prompt", helper.lastLine, tone: "lime",
                            detail: helper.lastAt.map { "At \(clock(Date(timeIntervalSince1970: $0)))." } ?? "")]
        if helper.outOfMemory {
            section.rows.append(DrawerRow(name: "Memory", text: "Ran out", tone: "amber",
                                          detail: "A prompt went past the helper's graphics memory and was finished here."))
        }
        return section
    }

    // MARK: One engine

    static func facility(_ facility: FacilityState, on plot: PlotState?, findings: [DoctorFinding] = [],
                         requests: [LoggedRequest] = [], frames: [RoomFrame] = [], beside: [FacilityState] = [],
                         now: Date = Date()) -> RoomDrawer {
        let table = EngineCapabilities.of(Facility.kind(of: facility.engine))
        let models = facility.modules.map(\.model)
        var drawer = RoomDrawer(id: facility.id, kind: "facility",
                                title: models.first ?? facility.engine,
                                subtitle: "\(facility.engine) · \(facility.endpoint) · \(facility.machine)",
                                state: line(facility), tone: tone(facility))
        if models.count > 1 { drawer.title = "\(models[0]) +\(models.count - 1)" }
        if facility.connection == "loading" { drawer.badges.append("Loading") }
        if facility.connection == "failed" { drawer.badges.append("Failed") }
        if let warning = facility.warning { drawer.badges.append(warning) }
        if let finding = findings.first(where: { $0.title == facility.trouble && !facility.trouble.isEmpty }) {
            drawer.trouble = finding.title
            drawer.advice = finding.advice
            drawer.lab = finding.lab ?? ""
        } else {
            drawer.trouble = facility.trouble
        }

        // On a server that holds several models, only the requests this building's model answered are its own.
        let own = beside.isEmpty ? requests : requests.filter { $0.model == facility.modules.first?.model }
        drawer.sections = [overview(facility), activity(facility), modules(facility), performance(facility, own, now),
                           resources(facility, plot), recent(facility, own, now), telemetry(facility, table),
                           trends(facility, frames, now)]
        // The other models the same server holds, each a building of its own beside this one.
        if !beside.isEmpty {
            var section = DrawerSection(id: "server", title: "Also on this server")
            section.note = "One \(facility.engine) server holds these models. Each has its own building on the shared pad."
            section.rows = beside.map { other in
                DrawerRow(name: other.modules.first?.model ?? other.engine, text: line(other), tone: tone(other),
                          opens: other.id)
            }
            drawer.sections.insert(section, at: 3)
        }
        return drawer
    }

    /// What it is and where: the part of the drawer that doesn't change between polls.
    private static func overview(_ facility: FacilityState) -> DrawerSection {
        var section = DrawerSection(id: "overview", title: "Overview")
        section.rows = [DrawerRow(name: "Engine", text: facility.engine),
                        DrawerRow(name: "Address", text: facility.endpoint),
                        DrawerRow(name: "Machine", text: facility.machine,
                                  detail: facility.machineID == "here" ? "This machine." : "A connected machine."),
                        DrawerRow(name: "State", text: word(facility), tone: tone(facility),
                                  detail: facility.failure ?? "")]
        if let seen = facility.lastSeen, !facility.isUp {
            section.rows.append(DrawerRow(name: "Last answered", text: ago(seen), tone: "grey"))
        }
        section.rows.append(DrawerRow(name: "The room can show", text: shows(facility.mode), tone: "blue",
                                      detail: "What the engine reports decides which parts of the building are drawn."))
        return section
    }

    /// What the engine is doing at this poll.
    private static func activity(_ facility: FacilityState) -> DrawerSection {
        var section = DrawerSection(id: "activity", title: "Right now")
        section.rows = [row("Answering", facility.active, tone: "violet") { "\($0)" },
                        row("Serves at once", facility.desks, tone: "violet") { "\($0)" },
                        row("Waiting", facility.waiting, tone: "amber") { "\($0)" },
                        row("Writing", facility.throughput, tone: "blue") { String(format: "%.0f tok/s", $0) },
                        row("Reading the prompt", facility.promptThroughput, tone: "blue") { String(format: "%.0f tok/s", $0) },
                        row("Context used", facility.contextUsed, tone: "blue") { "\(Int(($0 * 100).rounded()))%" },
                        row("From the cache", facility.cacheShare, tone: "green") {
                            "\(Int(($0 * 100).rounded()))% of the prompt"
                        }]
        if facility.mode == "loaded" {
            section.note = "This engine reports what it holds, not the work on it, so the building shows no desks."
        }
        return section
    }

    /// The models the engine holds: the modules inside the building.
    private static func modules(_ facility: FacilityState) -> DrawerSection {
        var section = DrawerSection(id: "models", title: "Models loaded")
        section.empty = facility.isUp ? "This engine reports no loaded model." : "Nothing is loaded while the engine isn't running."
        section.rows = facility.modules.map { module in
            var parts: [String] = [module.state == "serving" ? "answering" : module.state]
            if module.memoryGB.known, let memory = module.memoryGB.value { parts.append(String(format: "%.1f GB", memory)) }
            if module.contextUsed.known, let used = module.contextUsed.value {
                parts.append("\(Int((used * 100).rounded()))% of its context")
            } else if module.context.known, let context = module.context.value {
                parts.append("\(context / 1024)k context")
            }
            if module.throughput.known, let flow = module.throughput.value, flow > 0.05 {
                parts.append(String(format: "%.0f tok/s", flow))
            }
            return DrawerRow(name: module.model, text: parts.joined(separator: " · "),
                             tone: module.state == "serving" ? "violet" : module.state == "loading" ? "blue" : "green")
        }
        return section
    }

    /// How this server has been doing, from the requests Tokenmeter has timed rather than the live poll.
    private static func performance(_ facility: FacilityState, _ requests: [LoggedRequest], _ now: Date) -> DrawerSection {
        var section = DrawerSection(id: "performance", title: "Performance, the last hour")
        let rows = mine(facility, requests, since: now.addingTimeInterval(-span))
        section.empty = facility.machineID == "here"
            ? "No request has been timed here in the last hour. Tokenmeter times a request when the engine lists it, or when the request goes through its proxy."
            : "Requests on a connected machine are timed on that machine."
        guard !rows.isEmpty else {
            section.rows = [row("Finished since it started", facility.served, tone: "green") { "\($0)" }]
            return section
        }
        let requestCount = rows.reduce(0) { $0 + $1.requests }
        let written = rows.reduce(0) { $0 + $1.output }
        section.rows = [DrawerRow(name: "Requests", text: "\(requestCount)", tone: "violet",
                                  detail: "Timed in the last hour."),
                        DrawerRow(name: "Tokens written", text: short(written), tone: "blue"),
                        middle("Typical speed", rows.compactMap(\.writeSpeed)) { String(format: "%.0f tok/s", $0) },
                        middle("First token", rows.compactMap(\.firstToken)) { String(format: "%.2f s", $0) },
                        middle("Waited for a desk", rows.compactMap { $0.queueMs }) { String(format: "%.0f ms", $0) },
                        row("Finished since it started", facility.served, tone: "green") { "\($0)" }]
        return section
    }

    /// The memory the model holds, and what the machine under it is doing.
    private static func resources(_ facility: FacilityState, _ plot: PlotState?) -> DrawerSection {
        var section = DrawerSection(id: "resources", title: "Memory and the machine")
        section.rows = [row("Model memory", facility.memoryGB, tone: "violet") { String(format: "%.1f GB", $0) }]
        guard let plot else { return section }
        section.rows += [sensor("Machine memory", plot.memoryUsedShare, tone: "violet") {
                             "\(Int(($0 * 100).rounded()))% in use"
                         },
                         sensor("Graphics card", plot.gpuPercent, tone: "blue") { "\(Int($0.rounded()))%" },
                         sensor("Power", plot.watts, tone: "amber") { "\(Int($0.rounded())) W" },
                         sensor("Hottest sensor", plot.hottestCelsius, tone: "red") { "\(Int($0.rounded()))°C" }]
        if plot.throttling {
            section.note = "The machine is slowing itself down to cool off, so speeds here are lower than the hardware can do."
        }
        return section
    }

    /// The last few requests, newest first.
    private static func recent(_ facility: FacilityState, _ requests: [LoggedRequest], _ now: Date) -> DrawerSection {
        var section = DrawerSection(id: "requests", title: "Recent requests")
        let rows = mine(facility, requests, since: now.addingTimeInterval(-86_400)).suffix(mostRequests).reversed()
        section.empty = facility.machineID == "here"
            ? "Nothing in the last day. An engine that lists its finished requests fills this; for one that doesn't, Tokenmeter's Engine Proxy can."
            : "Requests on a connected machine are listed on that machine."
        section.rows = rows.map { request in
            var parts: [String] = []
            if request.requests > 1 { parts.append("\(request.requests) requests") }
            parts.append("\(short(request.prompt)) in, \(short(request.output)) out")
            if let speed = request.writeSpeed { parts.append(String(format: "%.0f tok/s", speed)) }
            if let first = request.firstToken { parts.append(String(format: "%.2f s to the first token", first)) }
            var detail = request.model.isEmpty ? "" : request.model
            if let outside = request.outsideBy { detail += detail.isEmpty ? "Timed by \(outside)." : " · timed by \(outside)" }
            return DrawerRow(name: clock(request.date), text: parts.joined(separator: " · "), tone: "ink", detail: detail)
        }
        return section
    }

    /// Every figure the room could want, whether this engine reports it, and what to switch on when it could.
    /// The one section that is the same length for every engine: it is the answer to "why is that part missing".
    private static func telemetry(_ facility: FacilityState, _ table: EngineCapabilities) -> DrawerSection {
        var section = DrawerSection(id: "telemetry", title: "What this engine reports")
        section.note = "Tokenmeter draws a part of the building only when the engine reports it. This is the whole list for \(facility.engine)."
        section.rows = [told("Requests being answered", facility.active, table.active) { "\($0)" },
                        told("How many at once", facility.desks, table.desks) { "\($0)" },
                        told("Requests waiting", facility.waiting, table.waiting) { "\($0)" },
                        told("Tokens a second", facility.throughput, table.throughput) { String(format: "%.0f", $0) },
                        told("Requests finished", facility.served, table.served) { "\($0)" },
                        told("Memory held", facility.memoryGB, table.memory) { String(format: "%.1f GB", $0) },
                        told("Context used", facility.contextUsed, table.context) { "\(Int(($0 * 100).rounded()))%" },
                        told("Prompt cache", facility.cacheShare, table.cache) { "\(Int(($0 * 100).rounded()))%" },
                        couldSay("Each request listed", table.perRequest)]
        return section
    }

    /// What the recorder saw of this building in the last hour: the figures nothing else in Tokenmeter keeps.
    private static func trends(_ facility: FacilityState, _ frames: [RoomFrame], _ now: Date) -> DrawerSection {
        var section = DrawerSection(id: "trends", title: "The last hour")
        section.note = "From the Machine Room's own history, which is recorded whether the page is open or not."
        section.empty = "Nothing recorded yet. The first moment goes in at the next poll."
        let from = now.addingTimeInterval(-span)
        let mine = frames.filter { $0.at >= from }.compactMap { frame in
            frame.facilities.first { $0.id == facility.id }.map { (at: frame.at, facility: $0) }
        }
        guard !mine.isEmpty else { return section }
        var rows: [DrawerRow] = []
        let counted: [(at: Date, active: Int)] = mine.compactMap { moment in
            moment.facility.active.map { (at: moment.at, active: $0) }
        }
        if let busiest = counted.max(by: { $0.active < $1.active }) {
            rows.append(DrawerRow(name: "Busiest", text: busiest.active == 0 ? "nothing asked"
                                    : "\(busiest.active) at once, \(ago(busiest.at, now: now))", tone: "violet"))
        }
        if let queue = mine.compactMap({ $0.facility.waiting }).max() {
            rows.append(DrawerRow(name: "Longest queue", text: queue == 0 ? "never queued" : "\(queue) waiting",
                                  tone: queue > 0 ? "amber" : "green"))
        }
        if let fastest = mine.compactMap({ $0.facility.tps }).max(), fastest > 0.05 {
            rows.append(DrawerRow(name: "Fastest", text: String(format: "%.0f tok/s", fastest), tone: "blue"))
        }
        let online = mine.filter { $0.facility.state == "online" }.count
        rows.append(DrawerRow(name: "Answering", text: "\(online) of the \(mine.count) moments recorded",
                              tone: online == mine.count ? "green" : "amber",
                              detail: "A moment is recorded whenever something changed."))
        let models = Set(mine.flatMap { $0.facility.models })
        if models.count > 1 {
            rows.append(DrawerRow(name: "Models held", text: models.sorted().joined(separator: ", "), tone: "ink"))
        }
        section.rows = rows
        return section
    }

    // MARK: One machine

    static func machine(_ plot: PlotState, facilities: [FacilityState], findings: [DoctorFinding] = [],
                        frames: [RoomFrame] = [], now: Date = Date()) -> RoomDrawer {
        var drawer = RoomDrawer(id: plot.id, kind: "machine",
                                title: plot.remote ? plot.name : "This machine · \(plot.name)",
                                subtitle: plot.chip ?? (plot.remote ? "A connected machine" : ""),
                                state: plot.online ? "\(facilities.count) \(facilities.count == 1 ? "engine" : "engines") here"
                                    : "Not answering",
                                tone: !plot.online ? "grey" : plot.severity >= 3 || plot.throttling ? "red"
                                    : plot.severity >= 1 ? "amber" : "green")
        if plot.throttling { drawer.badges.append("Cooling off") }
        if let finding = findings.first(where: { $0.title == plot.trouble && !plot.trouble.isEmpty }) {
            drawer.trouble = finding.title
            drawer.advice = finding.advice
            drawer.lab = finding.lab ?? ""
        } else {
            drawer.trouble = plot.trouble
        }

        var engines = DrawerSection(id: "engines", title: "Engines on this machine")
        engines.empty = "No engine is running here."
        engines.rows = facilities.map {
            DrawerRow(name: $0.engine, text: line($0), tone: tone($0),
                      detail: "\($0.endpoint). Click to open it.", opens: $0.id)
        }

        var hardware = DrawerSection(id: "resources", title: "What the machine is doing")
        hardware.rows = [sensor("Graphics card", plot.gpuPercent, tone: "blue") { "\(Int($0.rounded()))%" },
                         sensor("Memory", plot.memoryUsedShare, tone: "violet") { "\(Int(($0 * 100).rounded()))% in use" },
                         sensor("Power", plot.watts, tone: "amber") { "\(Int($0.rounded())) W" },
                         sensor("Hottest sensor", plot.hottestCelsius, tone: "red") { "\(Int($0.rounded()))°C" },
                         DrawerRow(name: "Cooling off", text: plot.throttling ? "yes" : "no",
                                   tone: plot.throttling ? "red" : "green",
                                   detail: plot.throttling ? "The machine is slowing itself down to keep its temperature in hand."
                                       : "The machine isn't slowing itself down.")]

        var history = DrawerSection(id: "trends", title: "The last hour")
        history.empty = "Nothing recorded yet."
        let from = now.addingTimeInterval(-span)
        let mine = frames.filter { $0.at >= from }.compactMap { frame in
            frame.plots.first { $0.id == plot.id }.map { (at: frame.at, plot: $0) }
        }
        if !mine.isEmpty {
            var rows: [DrawerRow] = []
            if let gpu = mine.compactMap({ $0.plot.gpu }).max() {
                rows.append(DrawerRow(name: "Graphics card peak", text: "\(Int(gpu.rounded()))%", tone: "blue"))
            }
            if let watts = mine.compactMap({ $0.plot.watts }).max() {
                rows.append(DrawerRow(name: "Most power", text: "\(Int(watts.rounded())) W", tone: "amber"))
            }
            if let hottest = mine.compactMap({ $0.plot.hottest }).max() {
                rows.append(DrawerRow(name: "Hottest", text: "\(Int(hottest.rounded()))°C", tone: "red"))
            }
            let cooling = mine.filter { $0.plot.throttling }.count
            if cooling > 0 {
                rows.append(DrawerRow(name: "Cooled off", text: "in \(cooling) of the \(mine.count) moments recorded",
                                      tone: "red"))
            }
            let answering = mine.filter { $0.plot.online }.count
            rows.append(DrawerRow(name: "Answering", text: "\(answering) of the \(mine.count) moments recorded",
                                  tone: answering == mine.count ? "green" : "amber"))
            history.rows = rows
        }
        drawer.sections = [engines, hardware, history]
        return drawer
    }

    // MARK: Rows

    /// A figure as a row: its value where it was reported, else a dash and the reason.
    private static func row<Value: Codable & Equatable>(_ name: String, _ reading: Reading<Value>, tone: String,
                                                        text: (Value) -> String) -> DrawerRow {
        guard reading.known, let value = reading.value else {
            return DrawerRow(name: name, text: "—", tone: "grey", known: false, detail: reading.availability.detail())
        }
        var detail = reading.source.isEmpty ? "" : "From \(reading.source)."
        if case .stale = reading.availability { detail = reading.availability.detail() }
        if reading.grade == .inferred { detail += detail.isEmpty ? "Worked out, not reported." : " Worked out, not reported." }
        return DrawerRow(name: name, text: text(value), tone: tone, detail: detail)
    }

    /// A figure about the machine rather than the engine, so a missing one says the machine didn't report it.
    private static func sensor(_ name: String, _ reading: Reading<Double>, tone: String,
                               text: (Double) -> String) -> DrawerRow {
        var found = row(name, reading, tone: tone, text: text)
        if !found.known {
            found.detail = found.detail.replacingOccurrences(of: "This engine never reports it.",
                                                             with: "This machine doesn't report it.")
        }
        return found
    }

    /// A row for the telemetry section: the figure if there is one, and a pill saying where it stands.
    private static func told<Value: Codable & Equatable>(_ name: String, _ reading: Reading<Value>,
                                                         _ capability: Capability, text: (Value) -> String) -> DrawerRow {
        if reading.known, let value = reading.value {
            var row = DrawerRow(name: name, text: text(value), tone: "green",
                                detail: reading.source.isEmpty ? capability.note : "From \(reading.source).")
            row.pill = reading.availability.label
            if case .stale = reading.availability {
                row.tone = "amber"
                row.detail = reading.availability.detail()
            }
            return row
        }
        var row = couldSay(name, capability)
        row.detail = row.detail.isEmpty ? reading.availability.detail() : row.detail
        return row
    }

    /// A row for a figure with no reading of its own: what the engine could ever say about it.
    private static func couldSay(_ name: String, _ capability: Capability) -> DrawerRow {
        switch capability {
        case .reported(let source):
            return DrawerRow(name: name, text: "not this time", tone: "amber", known: false,
                             detail: source.isEmpty ? "" : "It usually comes from \(source).", pill: "Unavailable")
        case .needs(let hint, _):
            return DrawerRow(name: name, text: "switch it on", tone: "blue", known: false,
                             detail: hint, pill: "Not switched on")
        case .never(let why):
            return DrawerRow(name: name, text: "never", tone: "grey", known: false,
                             detail: why, pill: "Not supported")
        case .notApplicable(let why):
            return DrawerRow(name: name, text: "nothing to report", tone: "grey", known: false,
                             detail: why, pill: "Not applicable")
        }
    }

    /// The middle of a set of figures, so one slow request doesn't stand for the hour.
    private static func middle(_ name: String, _ values: [Double], text: (Double) -> String) -> DrawerRow {
        guard !values.isEmpty else {
            return DrawerRow(name: name, text: "—", tone: "grey", known: false,
                             detail: "No request in the last hour was timed for this.")
        }
        let sorted = values.sorted()
        return DrawerRow(name: name, text: text(sorted[sorted.count / 2]), tone: "blue",
                         detail: "The middle of \(values.count) \(values.count == 1 ? "request" : "requests").")
    }

    // MARK: Words and figures

    /// The requests logged for this facility's address, oldest first.
    private static func mine(_ facility: FacilityState, _ requests: [LoggedRequest], since: Date) -> [LoggedRequest] {
        let parts = facility.endpoint.split(separator: ":")
        guard let port = parts.last.flatMap({ Int($0) }) else { return [] }
        let key = UsageStore.serverKey(host: parts.dropLast().joined(separator: ":"), port: port)
        let after = since.timeIntervalSince1970
        return requests.filter { $0.time >= after && $0.server == key }
    }

    /// The one line about a facility's state, as the building's caption says it.
    private static func line(_ facility: FacilityState) -> String {
        guard facility.isUp else { return word(facility) }
        var parts: [String] = []
        if let active = facility.active.known ? facility.active.value : nil {
            if let desks = facility.desks.known ? facility.desks.value : nil {
                parts.append("\(active) of \(desks) \(desks == 1 ? "desk" : "desks") busy")
            } else {
                parts.append(active > 0 ? "\(active) being answered" : "nothing asked")
            }
        }
        if let waiting = facility.waiting.known ? facility.waiting.value : nil, waiting > 0 {
            parts.append("\(waiting) waiting")
        }
        if let flow = facility.throughput.known ? facility.throughput.value : nil, flow > 0.05 {
            parts.append(String(format: "%.0f tok/s", flow))
        }
        if parts.isEmpty { parts.append(facility.mode == "loaded" ? "loaded · activity not reported" : "running") }
        return parts.joined(separator: " · ")
    }

    private static func word(_ facility: FacilityState) -> String {
        switch facility.connection {
        case "online": return facility.isWorking ? "Answering" : "Running, nothing asked"
        case "loading": return "Loading the model"
        case "stopping": return "Stopping"
        case "failed": return facility.failure.map { "Failed: \($0)" } ?? "Failed"
        default: return "Not running"
        }
    }

    private static func tone(_ facility: FacilityState) -> String {
        guard facility.isUp else { return facility.connection == "failed" ? "red" : facility.connection == "loading" ? "blue" : "grey" }
        if facility.severity >= 3 { return "red" }
        if facility.severity >= 2 { return "amber" }
        return facility.isWorking ? "violet" : "green"
    }

    /// Which of the room's four modes a facility can be drawn in, in words.
    private static func shows(_ mode: String) -> String {
        switch mode {
        case "full": return "desks, the queue and the tokens leaving"
        case "flow": return "what it is doing, but not in how many places"
        case "loaded": return "what it holds, not the work on it"
        case "loading": return "that it is loading a model"
        default: return "that it isn't running"
        }
    }

    /// "1.2M", "4.5k", "860".
    static func short(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000) }
        if count >= 1_000 { return String(format: "%.1fk", Double(count) / 1_000) }
        return "\(count)"
    }

    /// "a moment ago", "4 min ago", "2 h ago".
    static func ago(_ when: Date, now: Date = Date()) -> String {
        let seconds = max(0, now.timeIntervalSince(when))
        if seconds < 45 { return "a moment ago" }
        if seconds < 3600 { return "\(Int((seconds / 60).rounded())) min ago" }
        if seconds < 86_400 { return "\(Int(seconds / 3600)) h ago" }
        return "\(Int(seconds / 86_400)) days ago"
    }

    /// Read from any thread: the formatter is never changed after it is set up.
    nonisolated static let clockFormat: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "HH:mm:ss"
        return format
    }()

    static func clock(_ when: Date) -> String { clockFormat.string(from: when) }
}

// MARK: - The activity feed

extension RoomEvents {
    /// One line of the feed as it is shown: when it happened, what happened, and which drawer it opens.
    struct Entry: Encodable, Equatable, Identifiable {
        var id: String
        /// "21:44:03".
        var time: String
        var at: Date
        var text: String
        var tone: String
        /// The facility the line is about, so clicking it opens that drawer; empty for a machine-wide line.
        var facility: String
        var machineID: String
        var severity: Int
        /// What happened ("requestFinished", "queueFormed", ...) and to how many requests, for the campus to
        /// move with: a finished request leaves its building as a parcel on the stream.
        var kind = ""
        var count = 1
    }

    /// The feed, newest first, at most `limit` lines.
    static func entries(_ events: [RoomEvent], limit: Int = 24) -> [Entry] {
        events.suffix(limit).reversed().map { event in
            Entry(id: event.id, time: RoomDrawers.clock(event.at), at: event.at, text: line(event),
                  tone: tone(event), facility: event.facility, machineID: event.machineID, severity: event.severity,
                  kind: event.kind, count: event.count)
        }
    }

    /// The colour of a line: the same state colours as the campus, so a violet line is a request and an amber
    /// one wants attention.
    static func tone(_ event: RoomEvent) -> String {
        if event.severity >= 3 { return "red" }
        switch event.kind {
        case "requestStarted", "requestFinished": return "violet"
        case "queueFormed": return "amber"
        case "queueCleared", "cameOnline": return "green"
        case "modelLoaded", "modelUnloaded": return "blue"
        case "failed", "throttling": return "red"
        case "wentOffline": return "grey"
        case "trouble", "machineTrouble": return event.severity >= 2 ? "amber" : "blue"
        default: return "ink"
        }
    }
}

// MARK: - This machine's drawers

extension RoomDrawers {
    /// The drawers for the campus as it is now, with the Doctor's advice, the request log and the recorded
    /// frames behind them. The Mac's Machine Room and the Linux service's `/room/campus` both read this.
    @MainActor static func current(_ campus: CampusState, now: Date = Date()) -> [RoomDrawer] {
        all(campus, findings: DoctorStore.shared.findings, requests: RequestLogStore.shared.rows(since: now.timeIntervalSince1970 - 8 * 86_400),
            frames: RoomRecorder.shared.recent, now: now)
    }
}
