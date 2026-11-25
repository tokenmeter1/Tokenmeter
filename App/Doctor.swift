import Foundation

/// One thing the Doctor found that is slowing inference down, or is about to: what it is, the figures that
/// show it, and one thing to try. Sent in the status report (`StatusReport.doctor`), so a machine watched from
/// another one shows its own findings there.
struct DoctorFinding: Codable, Equatable, Identifiable {
    /// Stable while the problem lasts: the kind, and the server and model it is about, if any.
    var id: String
    /// "thermal", "memory", "gpuMemory", "queue", "cache", "prompts", "slower", "draft", "context", "busy", "helper",
    /// "gpuPower" (a card held at a power limit someone lowered, or by the power supply), "gpuSlot" (a card on
    /// fewer lanes than fit), "gpuErrors" (a card's memory errors), "paging" (a server's memory coming back from
    /// swap), "clock" (the processor set to save power), "disk" (the disk with the models too hot), "memoryErrors"
    /// (the computer's memory), "network" (much of what is sent has to be sent again), "toolHost" (the agents
    /// wait on an MCP server, with what its machine was doing during the calls), "toolWay" (the calls to an MCP
    /// server spend their time between two MCP Proxies), "slowTask" (where the slowest agent task lately waited),
    /// "fasterSlower" (a model answers each turn faster but tasks take longer, needing more turns), "toolSlower"
    /// (a tool's p90 doubled against the week before), "toolFails" (a tool fails often), "toolContext" (a tool's
    /// answers fill the context) or
    /// "freezes" (answers through the Engine Proxy go quiet mid-answer, with what lined up with the stalls).
    var kind: String
    /// 1 worth knowing, 2 slowing things down now, 3 serious.
    var severity: Int
    var title: String
    var evidence: String
    var advice: String
    /// The model (or server) it is about; nil for the machine as a whole.
    var subject: String?
    /// The Tuning Lab setting to test this against (`LabSettings.stated`'s keys), where an experiment can tell.
    var lab: String?
    /// The agent task it is about, for a link to it on the Sessions page.
    var task: TaskLink?
    /// The stretch it is about, for "Test a Workload Like This" in the Tuning Lab.
    var stretch: StretchLink?

    struct StretchLink: Codable, Equatable {
        var from: Date
        var to: Date
    }

    /// A task on the Sessions page: its session by source and key (a session's id without its start, which depends
    /// on how far back the page looks), when the task ran, and its number in the session.
    struct TaskLink: Codable, Equatable {
        var session: String
        var start: Date
        var end: Date
        var number: Int

        /// The id of the session of `sessions` that the task falls in, or nil. A session's own span runs from its
        /// first request to its last, so the task only has to overlap it; sittings are hours apart.
        func session(in sessions: [XRay.Session]) -> String? {
            sessions.first { $0.id.hasPrefix(session + "|") && $0.start <= end.addingTimeInterval(1) && $0.end >= start.addingTimeInterval(-1) }?.id
        }
    }

    /// What to try, without the explanation after it: the advice's first sentence.
    var fix: String {
        advice.range(of: ". ").map { String(advice[..<$0.lowerBound]) + "." } ?? advice
    }
}

/// "Why is my server slow?": plain rules over what Tokenmeter already measures. No model is asked, so an answer
/// is always the same for the same figures, and each finding says which figures it rests on.
enum Doctor {
    struct Input {
        var stats: MachineStats?
        /// The machine's last five minutes (every refresh) and last day (a point a minute).
        var recent: [MachineSample] = []
        var minutes: [MachineSample] = []
        var servers: [StatusReport.Server] = []
        /// Finished requests of the last `baselineDays` days.
        var rows: [LoggedRequest] = []
        /// What this machine's coding agents waited on MCP servers in the last hour, and their slowest task that
        /// ended in it (`ToolServerStore.lately`).
        var toolWaits: [ToolWait] = []
        var slowTask: SlowTask?
        /// Alike tasks where the model that answered each turn faster made you wait longer (`TaskCompareSource`).
        var turnTraps: [TaskCompare.Comparison] = []
        /// Each tool's calls this week against the week before (`ToolStatsSource.lately`).
        var tools: ToolStats.Answer?
        /// The last hour as a picked stretch would show it (`StretchSource.window`), with its requests.
        var stretch: Stretch.Window?
        var now = Date()
    }

    /// What "lately" and "usually" mean for a server's requests.
    static let lately: TimeInterval = 3600
    static let baselineDays = 7.0
    /// Requests needed lately, and before, for a comparison to mean something.
    static let fewLately = 5
    static let fewBefore = 20
    /// Slower than this share of the usual speed counts as slower.
    static let slowShare = 0.75
    /// What the Doctor looks at, for the card when it finds nothing.
    static let checks = "heat and throttling, memory and swap, graphics memory, other programs, waiting requests, "
        + "the prompt cache, prompt sizes, each model's speed against its last week, draft models, full contexts, prefill helpers, "
        + "each graphics card's power limit, slot and memory errors, the processor's clock policy, the disk's temperature, "
        + "memory errors, network resends, the MCP servers your agents wait on and the way to them, where the slowest agent task waited, "
        + "models that answer each turn faster but make tasks slower, tools that got slower, fail often or fill the context, "
        + "and answers that freeze mid-stream through the Engine Proxy"

    static func diagnose(_ input: Input) -> [DoctorFinding] {
        var findings: [DoctorFinding] = []
        let up = input.servers.filter(\.isUp)
        let working = up.contains { ($0.activeRequests ?? 0) > 0 || ($0.generationTPS ?? 0) > 0.5 || ($0.promptTPS ?? 0) > 0.5 }
        if let stats = input.stats {
            findings += machine(stats, input: input, working: working, serving: !up.isEmpty)
        }
        for server in up { findings += live(server) }
        findings += toolHosts(input.toolWaits)
        findings += slowTask(input.slowTask)
        findings += turnTraps(input.turnTraps)
        findings += tools(input.tools)
        findings += freezes(input)
        findings += batchChats(input.stretch)
        findings += history(input, pressed: findings.contains { $0.kind == "thermal" || $0.kind == "memory" || $0.kind == "gpuMemory" || $0.kind == "gpuPower" || $0.kind == "paging" })
        // Most serious first; the order found otherwise.
        return findings.enumerated().sorted { ($1.element.severity, $0.offset) < ($0.element.severity, $1.offset) }.map { item in
            var finding = item.element
            finding.lab = LabAdvice.setting(for: finding.kind)
            return finding
        }
    }

    // MARK: Tool hosts

    /// A wait counts from a minute of calls that took this share of the agents' working time.
    static let toolShare = 0.4
    static let toolSeconds = 60.0
    /// A host this busy during the calls is what the agent waited on.
    static let hostBusy = 85.0

    /// "Waiting on a tool host": an MCP server took much of the agents' working time while the machine it runs
    /// on was busy. With the machine at ease, or out of sight, it is only said when the server took most of it.
    static func toolHosts(_ waits: [ToolWait]) -> [DoctorFinding] {
        var findings: [DoctorFinding] = []
        for wait in waits where wait.seconds >= toolSeconds && wait.share >= toolShare {
            let share = Int((wait.share * 100).rounded())
            let agents = wait.agents.sorted().joined(separator: ", ")
            let machine = wait.place.machine
            let on: String
            switch wait.place.kind {
            case "here": on = "this machine"
            case "member", "elsewhere": on = machine
            case "outside": on = "\(machine), outside the mesh"
            default: on = ""
            }
            var evidence = "\(share)% of \(agents.isEmpty ? "the agents" : agents)'s working time in the last hour, \(DigDeeper.duration(wait.seconds)) of \(DigDeeper.duration(wait.working)) in \(wait.runs) call\(wait.runs == 1 ? "" : "s"), waited on \(wait.server)"
            evidence += on.isEmpty ? "." : ", which runs on \(on)."
            if wait.failed > 0 { evidence += " \(wait.failed) of the calls failed." }
            if wait.unreportedRuns > 0 {
                evidence += " Agents with no reporter waited on it another \(DigDeeper.duration(wait.unreported)) in \(wait.unreportedRuns) call\(wait.unreportedRuns == 1 ? "" : "s") through the MCP Proxy."
            }
            evidence += leftOut(wait)
            let id = "toolHost:\(wait.server)@\(machine)"
            let squeezed = (wait.hostPressure ?? 0) >= 2
            if let cpu = wait.hostCPU, cpu >= hostBusy || squeezed {
                let name = wait.place.kind == "here" ? "This machine" : machine
                evidence += cpu >= hostBusy ? " \(name)'s processor was at \(Int(cpu.rounded()))% during those calls." : " \(name) was short of memory during those calls."
                findings.append(DoctorFinding(
                    id: id, kind: "toolHost", severity: 2, title: "Waiting on a tool host", evidence: evidence,
                    advice: "Give \(wait.server) more room: stop what else keeps \(wait.place.kind == "here" ? "this machine" : machine) busy, or run the server on a machine with free cores. The model isn't slow here; the agent waits for its tool.",
                    subject: wait.server))
            } else if wait.share >= 0.5 {
                if let cpu = wait.hostCPU {
                    evidence += " \(wait.place.kind == "here" ? "This machine" : machine)'s processor was at \(Int(cpu.rounded()))% during those calls, so the machine had room: the server itself, or what it calls, is what takes the time."
                } else if wait.place.kind == "member" {
                    evidence += " \(machine)'s history isn't here, so what it was doing during those calls isn't known."
                } else if wait.place.kind == "outside" || wait.place.kind == "elsewhere" {
                    evidence += " Tokenmeter doesn't run there, so what that machine was doing isn't known."
                }
                findings.append(DoctorFinding(
                    id: id, kind: "toolHost", severity: 1, title: "Most of the time goes to a tool", evidence: evidence,
                    advice: "Look at what \(wait.server) does with each call, or ask it for less at a time. The model isn't slow here; the agent waits for its tool.",
                    subject: wait.server))
            }
        }
        findings += toolWays(waits)
        return findings
    }

    /// What MCP Proxies took off a server's time, so it isn't blamed for it: " Left out: 25 s before the calls
    /// reached the MCP Proxy here and 2 min 10 s on the way there and back."
    static func leftOut(_ wait: ToolWait) -> String {
        var parts: [String] = []
        if wait.before >= 1 { parts.append("\(DigDeeper.duration(wait.before)) before the calls reached the MCP Proxy here") }
        if wait.way >= 1 { parts.append("\(DigDeeper.duration(wait.way)) on the way there and back") }
        return parts.isEmpty ? "" : " Left out: " + parts.joined(separator: " and ") + "."
    }

    /// "The way to the tool host is slow": with an MCP Proxy here and another on the server's machine, much of the
    /// calls' time went between the two, there and back, not in the server.
    static func toolWays(_ waits: [ToolWait]) -> [DoctorFinding] {
        waits.filter { $0.way >= toolSeconds && $0.way >= toolShare * $0.whole }.map { wait in
            let share = Int((wait.way / max(wait.whole, 0.001) * 100).rounded())
            let machine = wait.place.machine
            let to = wait.place.kind == "here" || machine.isEmpty ? "the MCP Proxy in front of it" : "the MCP Proxy on \(machine)"
            let runs = wait.runs + wait.unreportedRuns
            var evidence = "\(share)% of the time the agents waited on \(wait.server) in the last hour, \(DigDeeper.duration(wait.way)) of \(DigDeeper.duration(wait.whole)) in \(runs) call\(runs == 1 ? "" : "s"), went between the MCP Proxy here and \(to), there and back."
            evidence += " The server itself took \(DigDeeper.duration(wait.seconds + wait.unreported))."
            return DoctorFinding(
                id: "toolWay:\(wait.server)@\(machine)", kind: "toolWay", severity: 1, title: "The way to the tool host is slow", evidence: evidence,
                advice: "Look at the network between this machine and \(machine.isEmpty ? "the server's" : machine): Wi-Fi, a VPN or a busy link. Big answers take longer too; ask \(wait.server) for less at a time.",
                subject: wait.server)
        }
    }

    // MARK: The slowest task

    /// An agent task this long that ended in the last hour is told: where its wait went, part by part, as on the
    /// Sessions page, with a link to it there.
    static let slowTaskSeconds = 120.0

    /// The slowest agent task lately, with where its wait went.
    struct SlowTask: Equatable {
        var agent: String
        var link: DoctorFinding.TaskLink
        var end: Date
        var breakdown: XRay.Breakdown
        /// The MCP server that took most of the task's tool time, and the machine it runs on, if any.
        var server: String?
        var serverMachine: String?

        /// The slowest task of a story that ended in the hour before `now` and took at least `slowTaskSeconds`.
        static func slowest(_ story: XRay.Story, source: String, key: String, now: Date) -> SlowTask? {
            let from = now.addingTimeInterval(-Doctor.lately)
            let tasks = story.tasks.filter { $0.end >= from && $0.end <= now.addingTimeInterval(60) && ($0.breakdown?.seconds ?? 0) >= Doctor.slowTaskSeconds }
            guard let task = tasks.max(by: { ($0.breakdown?.seconds ?? 0) < ($1.breakdown?.seconds ?? 0) }), let breakdown = task.breakdown else { return nil }
            var byServer: [String: (seconds: Double, machine: String)] = [:]
            for run in story.tools {
                guard let server = run.server else { continue }
                let seconds = max(0, min(run.end, task.end).timeIntervalSince(max(run.start, task.start)))
                guard seconds > 0 else { continue }
                byServer[server, default: (0, run.place?.machine ?? "")].seconds += seconds
            }
            let top = byServer.max { $0.value.seconds != $1.value.seconds ? $0.value.seconds < $1.value.seconds : $0.key > $1.key }
            return SlowTask(agent: story.session.name, link: DoctorFinding.TaskLink(session: "\(source)|\(key)", start: task.start, end: task.end, number: task.id),
                            end: task.end, breakdown: breakdown, server: top?.key, serverMachine: top.map { $0.value.machine }.flatMap { $0.isEmpty ? nil : $0 })
        }
    }

    /// "A slow task waited mostly on search": the slowest task lately named by its biggest part, with the same
    /// sentence as the Sessions page and a link to it.
    static func slowTask(_ task: SlowTask?) -> [DoctorFinding] {
        guard let task, let biggest = task.breakdown.parts.max(by: { $0.seconds != $1.seconds ? $0.seconds < $1.seconds
            : (XRay.Breakdown.order.firstIndex(of: $0.key) ?? 0) > (XRay.Breakdown.order.firstIndex(of: $1.key) ?? 0) }) else { return [] }
        let server = task.server ?? "its tool"
        let machine = task.serverMachine.map { " on \($0)" } ?? ""
        let inServer = task.breakdown.seconds("server")
        let title: String
        let advice: String
        switch biggest.key {
        case "model":
            title = "A slow task waited mostly on the model"
            advice = "Look at the model's server: its findings here, or a smaller or faster model. The tools weren't what took the time."
        case "server", "proxy", "reporter":
            title = "A slow task waited mostly on \(server)"
            advice = "Look at what \(server)\(machine) does with each call, or ask it for less at a time. The task on the Sessions page lists each call with its time and bytes."
        case "way":
            title = "A slow task waited mostly on the way to \(server)"
            advice = "Look at the network between this machine and \(task.serverMachine ?? "the server's"): Wi-Fi, a VPN or a busy link. The server itself took \(DigDeeper.duration(inServer)) of it."
        case "before":
            title = "A slow task waited mostly before its tool calls went out"
            advice = "Look at what holds a call before it reaches the server: an approval prompt, the agent's own queue or the MCP Proxy. The server itself took \(DigDeeper.duration(inServer))."
        case "inferred":
            title = "A slow task waited mostly on its tools"
            advice = "Connect the agent's reporter on the Agents page to see which tools took the time."
        default:
            title = "Most of a slow task went unseen"
            advice = task.breakdown.missing ?? "Connect the agent's reporter on the Agents page, or put an MCP Proxy in front of its servers, to see where this time went."
        }
        let clock = DateFormatter()
        clock.dateFormat = "HH:mm"
        let evidence = "\(task.breakdown.sentence) Task \(task.link.number) of \(task.agent)'s session, ended at \(clock.string(from: task.end)). \(task.breakdown.watching)"
        var finding = DoctorFinding(id: "slowTask:\(task.agent)", kind: "slowTask", severity: 1, title: title, evidence: evidence, advice: advice, subject: task.agent)
        finding.task = task.link
        return [finding]
    }

    /// "A faster model made tasks slower": among tasks that started alike, one model answered each turn faster but
    /// you waited longer, because it needed more turns (or more tools).
    static func turnTraps(_ comparisons: [TaskCompare.Comparison]) -> [DoctorFinding] {
        comparisons.prefix(2).map { comparison in
            DoctorFinding(id: "fasterSlower:\(comparison.b)|\(comparison.a)", kind: "fasterSlower", severity: 1,
                          title: "A faster model made tasks slower",
                          evidence: comparison.sentence + " " + (comparison.notes.first ?? ""),
                          advice: "Compare the two on the Sessions page: look at turns and retries per task. A model that answers each turn faster but needs more of them can be the slower choice for this kind of task.",
                          subject: comparison.b)
        }
    }

    /// Calls of a tool needed for a finding about it.
    static let toolCallsNeeded = 20
    static let toolFailsNeeded = 10

    /// A tool that got slower, fails often, or whose answers fill the context, with a link to a call's trace.
    static func tools(_ answer: ToolStats.Answer?) -> [DoctorFinding] {
        guard let answer else { return [] }
        var findings: [DoctorFinding] = []
        func link(_ ref: ToolStats.Ref) -> DoctorFinding.TaskLink {
            // A session's id ends with its start, which depends on how far back the page looks.
            let key = ref.session.split(separator: "|").dropLast().joined(separator: "|")
            return DoctorFinding.TaskLink(session: key, start: ref.start, end: ref.start.addingTimeInterval(ref.seconds), number: ref.task)
        }
        func place(_ tool: ToolStats.Tool) -> String {
            tool.server.map { " at \($0)" + (tool.machine.map { " on \($0)" } ?? "") } ?? ""
        }
        for tool in answer.tools {
            let ended = tool.calls - tool.running
            if ended >= toolCallsNeeded, let before = tool.before, before.calls >= toolCallsNeeded, before.p90 > 0.2, tool.p90 >= 2 * before.p90 {
                var evidence = "Its p90 went from \(DigDeeper.duration(before.p90)) to \(DigDeeper.duration(tool.p90)) against the week before (\(ended) calls this week, \(before.calls) before); the median from \(DigDeeper.duration(before.median)) to \(DigDeeper.duration(tool.median))."
                if let split = tool.split, split.calls > 0 {
                    let parts = [("in the server", split.inServer), ("on the way", split.onTheWay), ("before the server", split.beforeServer)]
                    if let most = parts.max(by: { $0.1 < $1.1 }), most.1 > 0 {
                        evidence += " Most of its time is \(most.0) (\(split.calls) calls timed by the MCP Proxy)."
                    }
                }
                var finding = DoctorFinding(id: "toolSlower:\(tool.name)|\(tool.server ?? "")", kind: "toolSlower", severity: 1,
                                            title: "\(tool.name) got slower", evidence: evidence,
                                            advice: "Open its slowest call's trace from the Tools view on the Sessions page. Compare what it was asked with last week's calls\(place(tool).isEmpty ? "" : ", and what the server\(place(tool)) was doing")." ,
                                            subject: tool.name)
                finding.task = link(tool.slowest)
                findings.append(finding)
            }
            if ended >= toolFailsNeeded, tool.success <= 0.8 {
                let share = Int(((1 - tool.success) * 100).rounded())
                var evidence = "\(tool.failed) of \(ended) calls failed (\(share)%) in the last week."
                if tool.retries > 0 { evidence += " \(tool.retries) of them were run again right after." }
                var finding = DoctorFinding(id: "toolFails:\(tool.name)|\(tool.server ?? "")", kind: "toolFails", severity: tool.success <= 0.5 ? 2 : 1,
                                            title: "\(tool.name) fails \(share)% of the time", evidence: evidence,
                                            advice: "Open a failed call's trace from the Tools view on the Sessions page to see what it was asked. A tool that fails this often costs a step each time the agent tries again.",
                                            subject: tool.name)
                if let failed = tool.examples.first(where: { $0.ok == false }) { finding.task = link(failed) }
                findings.append(finding)
            }
            if tool.calls >= toolFailsNeeded, let back = tool.tokensBack, back >= 4_000 {
                var evidence = "Each answer added about \(XRay.tokens(back)) tokens to the next prompt (median of \(tool.calls) calls)"
                if let carried = tool.rereads, carried >= 2 { evidence += String(format: ", and %.1f prompts carried it on average", carried) }
                evidence += ". Inferred from how much the next prompt grew."
                var finding = DoctorFinding(id: "toolContext:\(tool.name)|\(tool.server ?? "")", kind: "toolContext", severity: 1,
                                            title: "\(tool.name)'s answers fill the context", evidence: evidence,
                                            advice: "Ask it for less at a time (a line range, a limit, a summary). Every token of its answers is read again by each later step until the context is compacted.",
                                            subject: tool.name)
                finding.task = link(tool.slowest)
                findings.append(finding)
            }
        }
        return findings
    }

    // MARK: The machine

    private static func machine(_ stats: MachineStats, input: Input, working: Bool, serving: Bool) -> [DoctorFinding] {
        var findings: [DoctorFinding] = []

        // Heat.
        let thermals = stats.thermals
        let cpu = thermals.cpu ?? 0, gpu = thermals.gpu ?? stats.gpu?.temperature ?? 0
        let critical = thermals.state == "critical"
        let throttled = thermals.throttling == true || critical || thermals.state == "serious"
        if throttled || cpu >= AlertRules.hotCPU || gpu >= AlertRules.hotGPU {
            var parts: [String] = []
            if cpu > 0 { parts.append(String(format: "CPU %.0f °C", cpu)) }
            if gpu > 0 { parts.append(String(format: "GPU %.0f °C", gpu)) }
            if let state = thermals.state, state != "nominal" { parts.append("thermal state \(state)") }
            var evidence = parts.joined(separator: ", ")
            if let drop = speedDrop(input) {
                evidence += (evidence.isEmpty ? "" : ". ") + String(format: "Writing at %.0f tok/s now against %.0f tok/s typical today", drop.now, drop.typical)
            }
            findings.append(DoctorFinding(
                id: "thermal", kind: "thermal", severity: critical ? 3 : throttled ? 2 : 1,
                title: throttled ? "Slowing down to cool off" : "Close to overheating",
                evidence: evidence.isEmpty ? "The system reports it is throttling" : evidence + ".",
                advice: "Give it air: clear the vents, lift it off the desk or raise the fan speed. Running fewer requests at once also lets it cool."))
        }

        // Memory.
        let memory = stats.memory
        let full = memory.totalGB > 0 ? memory.usedGB / memory.totalGB : 0
        if memory.pressure >= 4 || (memory.swapUsedGB >= 2 && full >= 0.9) {
            var evidence = String(format: "%.1f of %.0f GB in use, %.1f GB swapped out", memory.usedGB, memory.totalGB, memory.swapUsedGB)
            if let biggest = stats.processes?.max(by: { $0.memoryGB < $1.memoryGB }), biggest.memoryGB >= 1 {
                evidence += String(format: ". %@ holds %.1f GB", biggest.name, biggest.memoryGB)
            }
            findings.append(DoctorFinding(
                id: "memory", kind: "memory", severity: memory.pressure >= 4 ? 3 : 2,
                title: memory.pressure >= 4 ? "Out of memory" : "Memory is nearly full and swapping",
                evidence: evidence + ".",
                advice: "Unload a model, pick a smaller quantization or a shorter context, or close other apps. A model that gets swapped out runs many times slower."))
        }

        // A graphics card's own memory.
        if serving, let card = stats.gpu, let total = card.memoryTotalGB, total > 0, let used = card.memoryUsedGB {
            let free = stats.headroom?.gpuFreeGB ?? (total - used)
            if free < max(0.3, total * 0.03) {
                findings.append(DoctorFinding(
                    id: "gpuMemory", kind: "gpuMemory", severity: 2, title: "Graphics memory is full",
                    evidence: String(format: "%.1f of %.1f GB of graphics memory in use.", used, total),
                    advice: "Use a smaller quantization, shorten the context or unload another model. What doesn't fit on the card runs on the processor, far slower."))
            }
        }

        findings += cards(stats, heatFound: findings.contains { $0.kind == "thermal" })
        findings += system(stats, memoryFound: findings.contains { $0.kind == "memory" }, serving: serving)

        // The processor busy with something that isn't an inference server.
        if let processes = stats.processes, stats.info.cores > 0, stats.cpu.percent >= 85 {
            let engines = processes.map(\.cpu).reduce(0, +) / Double(stats.info.cores)
            if stats.cpu.percent - engines >= 50 {
                findings.append(DoctorFinding(
                    id: "busy", kind: "busy", severity: working ? 2 : 1, title: "Something else is using the processor",
                    evidence: String(format: "The processor is %.0f%% busy, and the inference servers account for %.0f points of that.", stats.cpu.percent, engines),
                    advice: "Look for a build, an indexer or a browser tab running alongside, and pause it while the model works."))
            }
        }
        return findings
    }

    /// Each graphics card on its own: what its driver says holds it back, the slot it sits in and its memory errors.
    private static func cards(_ stats: MachineStats, heatFound: Bool) -> [DoctorFinding] {
        var findings: [DoctorFinding] = []
        let cards = stats.gpus ?? []
        for (index, card) in cards.enumerated() {
            let name = card.name ?? (cards.count > 1 ? "Graphics card \(index + 1)" : "The graphics card")
            let key = cards.count > 1 ? ":\(index)" : ""
            let held = card.held ?? []

            // Slowed for heat, where the temperatures alone didn't already say so.
            if !heatFound, held.contains("heat") || held.contains("hardware") {
                var evidence = "\(name) says it is running under its full clock because of \(held.contains("heat") ? "heat" : "its own protection")"
                if let now = card.temperature {
                    evidence += String(format: ", at %.0f °C", now)
                    if let limit = card.slowdownTemperature { evidence += String(format: " (it slows down at %.0f °C)", limit) }
                }
                findings.append(DoctorFinding(
                    id: "thermal\(key)", kind: "thermal", severity: 2, title: "A graphics card is slowing down to cool off",
                    evidence: evidence + ".",
                    advice: "Give it air: clear the dust from its fans, leave a free slot under it or raise the case fans. A card held back for heat writes slower until it cools.",
                    subject: cards.count > 1 ? name : nil))
            }

            // The power supply asked it to back off.
            if held.contains("brake") {
                findings.append(DoctorFinding(
                    id: "gpuPower-brake\(key)", kind: "gpuPower", severity: 2, title: "The power supply is holding a graphics card back",
                    evidence: "\(name) says the power supply signalled it to draw less (power brake).",
                    advice: "Check the card's power cables and the power supply's rating against what the cards draw together. The card slows itself sharply while the signal lasts.",
                    subject: cards.count > 1 ? name : nil))
            }

            // At a power limit someone turned down. A card at the limit it shipped with is working as designed.
            if held.contains("power"), let limit = card.powerLimitWatts, let shipped = card.powerDefaultWatts, limit < shipped * 0.95 {
                let nvidia = card.vendor == "NVIDIA"
                findings.append(DoctorFinding(
                    id: "gpuPower\(key)", kind: "gpuPower", severity: 1, title: "A graphics card is held at a lowered power limit",
                    evidence: String(format: "%@ is at its power limit of %.0f W. The card shipped with %.0f W.", name, limit, shipped),
                    advice: (nvidia ? String(format: "Raise it with nvidia-smi -pl %.0f if the power supply and cooling allow. ", shipped)
                                    : "Raise the limit if the power supply and cooling allow. ")
                        + "A lower limit saves power and heat and costs some speed, so this may be what you want.",
                    subject: cards.count > 1 ? name : nil))
            }

            // Fewer lanes than the card and the slot could use. The generation is left alone: cards drop to an
            // older one by themselves while idle.
            if let link = card.link, let most = link.maxWidth, link.width < most {
                findings.append(DoctorFinding(
                    id: "gpuSlot\(key)", kind: "gpuSlot", severity: 1, title: "A graphics card runs on fewer lanes than fit",
                    evidence: "\(name) is connected at \(link.words) where x\(most) fits.",
                    advice: "Move it to the slot wired for \(most) lanes, or reseat it and check the riser cable. Fewer lanes slow loading a model and splitting one across cards; a model already loaded on one card writes at nearly the same speed.",
                    subject: cards.count > 1 ? name : nil))
            }

            // Memory errors the card could not put right.
            if let errors = card.memoryErrorsUncorrected, errors > 0 {
                findings.append(DoctorFinding(
                    id: "gpuErrors\(key)", kind: "gpuErrors", severity: 2, title: "A graphics card reports memory errors",
                    evidence: "\(name) counted \(errors) memory \(errors == 1 ? "error" : "errors") it could not correct since its driver loaded"
                        + ((card.memoryErrorsCorrected ?? 0) > 0 ? ", and \(card.memoryErrorsCorrected!) it corrected." : "."),
                    advice: "Restart the machine and watch whether the count comes back. Errors that return point at failing memory on the card, and can show up as garbled output or crashes.",
                    subject: cards.count > 1 ? name : nil))
            }
        }
        return findings
    }

    /// The rest of the machine: paging, the clock policy, the disk with the models, and the error counts.
    private static func system(_ stats: MachineStats, memoryFound: Bool, serving: Bool) -> [DoctorFinding] {
        var findings: [DoctorFinding] = []
        let memory = stats.memory

        // A server's memory in swap and coming back, or programs standing still for memory. Hard page faults
        // alone are left out: a model being loaded makes them by the thousand.
        let swapped = stats.processes?.filter { ($0.swapGB ?? 0) >= 0.5 }.max { ($0.swapGB ?? 0) < ($1.swapGB ?? 0) }
        let comingBack = (memory.swapInMBs ?? 0) >= 1 && swapped != nil
        let stalled = (memory.stallMemory ?? 0) >= 10
        if !memoryFound, comingBack || stalled {
            var parts: [String] = []
            if let swapped { parts.append(String(format: "%@ has %.1f GB of its memory in swap", swapped.name, swapped.swapGB ?? 0)) }
            if let rate = memory.swapInMBs, rate >= 0.1 { parts.append("\(MachineFact.rate(rate)) is being read back from swap") }
            if let share = memory.stallMemory, share >= 1 { parts.append(String(format: "programs stood still waiting for memory %.0f%% of the last ten seconds", share)) }
            let evidence = parts.joined(separator: ", ")
            findings.append(DoctorFinding(
                id: "paging", kind: "paging", severity: 2,
                title: comingBack ? "A server's memory is coming back from swap" : "Programs are waiting for memory",
                // A program's name keeps its own spelling; only the sentence about waiting gets a capital.
                evidence: (evidence.hasPrefix("programs") ? "P" + evidence.dropFirst() : evidence) + ".",
                advice: "Free memory: unload a model, pick a smaller quantization or close other apps. What sits in swap is read back from disk piece by piece, far slower than memory."))
        }

        // The clock held down to save power, on a machine that serves models.
        if serving, stats.cpu.savesPower {
            var evidence = "The clock policy is \(stats.cpu.governor ?? "powersave")"
            if stats.cpu.preference == "power" { evidence += " with the preference set to power" }
            if let driver = stats.cpu.driver { evidence += " (\(driver))" }
            if let now = stats.cpu.mhz, let most = stats.cpu.maxMHz, most > 0 { evidence += String(format: ". The cores average %.1f GHz of %.1f GHz", now / 1000, most / 1000) }
            findings.append(DoctorFinding(
                id: "clock", kind: "clock", severity: 1, title: "The processor is set to save power",
                evidence: evidence + ".",
                advice: "Switch to the performance profile: powerprofilesctl set performance, or pick Performance in the system's power settings. A model that runs on the processor, and reading prompts on any machine, go faster with the clock free."))
        }

        // The disk the models are on, too hot. NVMe disks slow themselves down sharply to cool.
        if let drive = stats.disk?.drives?.first(where: { $0.home && $0.isHot }) ?? stats.disk?.drives?.first(where: \.isHot), let now = drive.temperature {
            findings.append(DoctorFinding(
                id: "disk", kind: "disk", severity: 1, title: "A disk is too hot",
                evidence: String(format: "%@ is at %.0f °C", drive.model ?? drive.name, now)
                    + (drive.hotAt.map { String(format: " (its maker calls %.0f °C too hot).", $0) } ?? "."),
                advice: "Give it air or a heatsink: a disk under a graphics card gets the card's heat. A disk this hot slows itself down, so models load slower."))
        }

        // The computer's memory, and the graphics cards' links.
        if let health = stats.health {
            if let bad = health.memoryUncorrected, bad > 0 {
                findings.append(DoctorFinding(
                    id: "memoryErrors", kind: "memoryErrors", severity: 2, title: "The computer's memory reports errors",
                    evidence: "\(bad) memory \(bad == 1 ? "error" : "errors") could not be corrected since the machine started"
                        + ((health.memoryCorrected ?? 0) > 0 ? ", and \(health.memoryCorrected!) were corrected." : "."),
                    advice: "Test the memory and reseat or replace the module that fails. Errors like these can garble a model's output or crash its server."))
            } else if let fixed = health.memoryCorrected, fixed >= 100 {
                findings.append(DoctorFinding(
                    id: "memoryErrors", kind: "memoryErrors", severity: 1, title: "The computer's memory keeps correcting errors",
                    evidence: "\(fixed) memory errors were corrected since the machine started.",
                    advice: "Watch the count on this page. Corrected errors do no harm by themselves; a count that keeps climbing points at a module on its way out."))
            }
            if let bad = health.busUncorrected, bad > 0 {
                findings.append(DoctorFinding(
                    id: "gpuBus", kind: "gpuSlot", severity: 1, title: "A graphics card's slot reports errors",
                    evidence: "\(bad) \(bad == 1 ? "error" : "errors") on the graphics cards' PCIe links could not be corrected since the machine started.",
                    advice: "Reseat the card and check its riser cable. Errors on the link can hang a card or drop it from the system."))
            }
            if let share = health.retransmitPercent, share >= 5 {
                findings.append(DoctorFinding(
                    id: "network", kind: "network", severity: 1, title: "The network keeps resending",
                    evidence: String(format: "%.0f%% of what this machine sent over TCP in the last half minute had to be sent again.", share),
                    advice: "Check the cable or move off Wi-Fi. Resends make answers arrive in bursts on the machines that ask this one, and slow a model split between machines."))
            }
        }
        return findings
    }

    /// Tokens written per second while working in the last five minutes, when clearly under today's typical.
    private static func speedDrop(_ input: Input) -> (now: Double, typical: Double)? {
        let now = input.recent.compactMap(\.tps).filter { $0 > 0.5 }
        let before = input.minutes.filter { input.now.timeIntervalSince($0.time) > 600 }.compactMap(\.tps).filter { $0 > 0.5 }
        guard now.count >= 5, before.count >= 10, let typical = Stats.percentile(before, 0.5) else { return nil }
        let mean = now.reduce(0, +) / Double(now.count)
        return mean < typical * 0.8 ? (mean, typical) : nil
    }

    // MARK: A server now

    private static func live(_ server: StatusReport.Server) -> [DoctorFinding] {
        var findings: [DoctorFinding] = []
        let name = server.model.isEmpty ? server.engine : server.model
        let key = "\(server.id)"

        let waiting = server.deferredRequests ?? 0, wait = server.extras?.queueWait ?? 0
        if waiting > 0 || wait >= 1 {
            var parts: [String] = []
            if waiting > 0 {
                var line = "\(waiting) \(waiting == 1 ? "request is" : "requests are") waiting"
                if let active = server.activeRequests, active > 0 { line += " behind \(active) being answered" }
                if let slots = server.slots, slots > 0 { line += " (\(slots) \(slots == 1 ? "slot" : "slots"))" }
                parts.append(line)
            }
            if wait >= 1 { parts.append("Requests wait about \(shortDuration(wait)) before the server starts on them") }
            findings.append(DoctorFinding(
                id: "queue:\(key)", kind: "queue", severity: wait >= 5 || waiting >= 3 ? 2 : 1, title: "Requests are waiting in line",
                evidence: parts.joined(separator: ". ") + ".",
                advice: "Give the server more parallel slots if memory allows, or send some of the work to another server. The model isn't slow, it is busy.",
                subject: name))
        }

        if let used = server.contextUsedFraction, used >= 0.9 {
            var evidence = String(format: "The latest prompt filled %.0f%% of the context", min(1, used) * 100)
            if let context = server.usableContext ?? server.contextTokens, context > 0 { evidence += " (\(compactTokens(context)) tokens)" }
            findings.append(DoctorFinding(
                id: "context:\(key)", kind: "context", severity: 1, title: "Context is nearly full",
                evidence: evidence + ".",
                advice: "Start a fresh conversation or raise the context size. Once it overflows, the start of the conversation is cut and the whole prompt is read again, without the cache.",
                subject: name))
        }

        if let acceptance = server.extras?.draftAcceptance, acceptance < 0.35, (server.extras?.speculation?.drafted ?? 200) >= 200 {
            findings.append(DoctorFinding(
                id: "draft:\(key)", kind: "draft", severity: 1, title: "The draft model keeps guessing wrong",
                evidence: String(format: "Only %.0f%% of the tokens drafted ahead are accepted.", acceptance * 100),
                advice: "Try another draft model, or switch drafting off for this kind of work. A draft that misses this often costs more time than it saves.",
                subject: name))
        }
        findings += helper(server, name: name, key: key)
        return findings
    }

    /// oMLX's Prefill Accelerator: a helper machine that ran out of memory, stopped answering or is on Wi-Fi.
    static func helper(_ server: StatusReport.Server, name: String, key: String) -> [DoctorFinding] {
        guard let helper = server.extras?.prefillHelper, !helper.name.isEmpty else { return [] }
        var findings: [DoctorFinding] = []
        if helper.outOfMemory {
            findings.append(DoctorFinding(
                id: "helper-memory:\(key)", kind: "helper", severity: 2, title: "The prefill helper ran out of memory",
                evidence: "A prompt went past \(helper.name)'s graphics memory" + (helper.device.map { " (\($0))" } ?? "")
                    + ", so this machine finished reading it alone.",
                advice: "Give the helper fewer layers in the model's prefill helper settings, or pair a card with more memory. Until then long prompts fall back to this machine and read at its own speed.",
                subject: name))
        }
        if !helper.isUp, ["offline", "error", "stopped", "needs_files", "files_missing"].contains(helper.state) {
            let files = helper.state == "needs_files" || helper.state == "files_missing"
            findings.append(DoctorFinding(
                id: "helper-down:\(key)", kind: "helper", severity: 2,
                title: files ? "The prefill helper is missing the model's files" : "The prefill helper isn't helping",
                evidence: "oMLX says \(helper.name) is \(helper.stateWords.lowercased())" + (helper.reason.map { ": \($0)" } ?? "") + ".",
                advice: files ? "Copy the model to the helper from oMLX's admin page. Long prompts are read on this machine alone until it has them."
                    : "Check the helper on its machine (docker logs omlx-helper for the CUDA helper). Long prompts are read on this machine alone until it is back.",
                subject: name))
        }
        if helper.link?.lowercased() == "wifi" || helper.link?.lowercased() == "wi-fi" {
            findings.append(DoctorFinding(
                id: "helper-wifi:\(key)", kind: "helper", severity: 1, title: "The prefill helper is on Wi-Fi",
                evidence: "oMLX reaches \(helper.name) over Wi-Fi, and the helper sends a part of the cache back for every part of a prompt.",
                advice: "Join the two machines by cable (Ethernet or Thunderbolt). On Wi-Fi oMLX may keep prompts on this machine because sending them is slower than reading them here.",
                subject: name))
        }
        return findings
    }

    // MARK: A model against its own last week

    private struct Window {
        var requests = 0
        var prompt = 0
        var cached = 0
        var write: [Double] = []
        var read: [Double] = []
        var firstToken: [Double] = []
        var fresh: [Double] = []

        mutating func add(_ row: LoggedRequest) {
            requests += row.requests
            prompt += row.prompt
            cached += row.cached
            if let speed = row.writeSpeed { write.append(speed) }
            if let speed = row.readSpeed { read.append(speed) }
            if let wait = row.firstToken { firstToken.append(wait) }
            fresh.append(Double(row.prompt - row.cached) / Double(max(1, row.requests)))
        }

        var cachedShare: Double { prompt > 0 ? Double(cached) / Double(prompt) : 0 }
    }

    private static func history(_ input: Input, pressed: Bool) -> [DoctorFinding] {
        struct Key: Hashable { var server: String; var model: String }
        let now = input.now.timeIntervalSince1970
        var lately: [Key: Window] = [:], before: [Key: Window] = [:]
        var order: [Key] = []
        for row in input.rows where row.time <= now && row.time >= now - baselineDays * 86_400 {
            let key = Key(server: row.server, model: row.model)
            if row.time >= now - Self.lately {
                if lately[key] == nil { order.append(key) }
                lately[key, default: Window()].add(row)
            } else {
                before[key, default: Window()].add(row)
            }
        }

        var findings: [DoctorFinding] = []
        for key in order {
            guard let new = lately[key], let old = before[key], new.requests >= fewLately, old.requests >= fewBefore else { continue }
            let name = key.model.isEmpty ? key.server : key.model
            let id = "\(key.server):\(key.model)"

            // The cache stopped helping.
            var cacheLost = false
            if new.prompt >= 20_000, old.prompt >= 100_000, old.cachedShare >= 0.4, new.cachedShare <= old.cachedShare - 0.25 {
                cacheLost = true
                findings.append(DoctorFinding(
                    id: "cache:\(id)", kind: "cache", severity: 2, title: "The prompt cache stopped helping",
                    evidence: String(format: "%.0f%% of the last hour's input came from the cache, against %.0f%% over the last week.",
                                     new.cachedShare * 100, old.cachedShare * 100),
                    advice: "Keep the system prompt and tool list unchanged at the top of every request, and avoid hopping between conversations or models on one server. The cache only helps while a prompt starts the same way as the one before.",
                    subject: name))
            }

            // Prompts got longer, so the first token takes longer.
            let wait = median(new.firstToken, atLeast: fewLately), usualWait = median(old.firstToken, atLeast: fewBefore)
            let fresh = median(new.fresh, atLeast: fewLately) ?? 0, usualFresh = median(old.fresh, atLeast: fewBefore) ?? 0
            var longer = false
            if !cacheLost, let wait, let usualWait, wait >= 2, wait >= usualWait * 1.5, usualFresh > 0, fresh >= usualFresh * 1.5 {
                longer = true
                findings.append(DoctorFinding(
                    id: "prompts:\(id)", kind: "prompts", severity: wait >= 10 ? 2 : 1, title: "Prompts got longer",
                    evidence: "The first token takes \(shortDuration(wait)) against \(shortDuration(usualWait)) usually. Each request now brings "
                        + "\(compactTokens(Int(fresh))) tokens the cache doesn't hold, against \(compactTokens(Int(usualFresh))).",
                    advice: "Trim what is sent each turn (old tool results, whole files), or summarize long conversations. The model reads all of it before it writes a word.",
                    subject: name))
            }

            // The model itself reads or writes slower than it did.
            var parts: [String] = []
            if let speed = median(new.write, atLeast: fewLately), let usual = median(old.write, atLeast: fewBefore), speed < usual * slowShare {
                parts.append(String(format: "Writing at %.1f tok/s against %.1f tok/s over the last week", speed, usual))
            }
            if !longer, let speed = median(new.read, atLeast: fewLately), let usual = median(old.read, atLeast: fewBefore), speed < usual * slowShare {
                parts.append(String(format: "Reading prompts at %.0f tok/s against %.0f tok/s", speed, usual))
            }
            if !parts.isEmpty {
                findings.append(DoctorFinding(
                    id: "slower:\(id)", kind: "slower", severity: 2, title: "\(name) is slower than usual",
                    evidence: parts.joined(separator: ". ") + ".",
                    advice: pressed ? "Fix the machine findings here first, then see if the speed comes back."
                        : "Check the load and the server's settings. The machine itself looks fine, but several requests at once share the speed between them, and a changed context size, quantization or draft model slows it too.",
                    subject: name))
            }
        }
        return findings
    }

    // MARK: Freezes mid-answer

    /// A server's answers through the Engine Proxy that went quiet mid-answer in the last hour: how many, the
    /// longest, and what lined up with the stalls: another request starting on the same server (its prompt being
    /// read holds the model), memory pressure or swap, or the machine cooling off. Proxy-observed.
    static func freezes(_ input: Input) -> [DoctorFinding] {
        let now = input.now.timeIntervalSince1970
        let recent = input.rows.filter { $0.time <= now && $0.time >= now - lately && $0.stream?.streamed == true }
        var byServer: [String: [LoggedRequest]] = [:]
        for row in recent { byServer[row.server, default: []].append(row) }
        var findings: [DoctorFinding] = []
        for server in byServer.keys.sorted() {
            let rows = byServer[server] ?? []
            let stalled = rows.filter { ($0.stream?.stalls ?? 0) > 0 }
            guard rows.count >= fewLately, stalled.count >= 2, Double(stalled.count) >= Double(rows.count) * 0.2 else { continue }
            func start(_ row: LoggedRequest) -> Double {
                row.time - (row.outsideTotalMs ?? row.totalMs ?? 0) / 1000
            }
            // Every other request on this server lately, by when it started.
            let others = input.rows.filter { $0.server == server && $0.time >= now - lately - 600 }
            var overlapped = 0, pressed = 0, throttled = 0
            var longest: (gap: Double, at: Double, model: String) = (0, 0, "")
            for row in stalled {
                guard let beat = row.stream else { continue }
                let base = start(row)
                let stalls = XRay.stalls(beat).map { (from: base + $0.from, to: base + $0.to) }
                if let gap = beat.longestGapMs, gap / 1000 > longest.gap { longest = (gap / 1000, (beat.gapAtMs ?? 0) / 1000, row.model) }
                // Another request that started just before or during a stall.
                if stalls.contains(where: { stall in
                    others.contains { other in other != row && start(other) >= stall.from - 1 && start(other) <= stall.to }
                }) { overlapped += 1 }
                let minutes = input.minutes.filter { sample in
                    stalls.contains { sample.time.timeIntervalSince1970 >= $0.from - 60 && sample.time.timeIntervalSince1970 <= $0.to + 60 }
                }
                if minutes.contains(where: { ($0.pressure ?? 1) >= 2 || ($0.swap ?? 0) >= 1 }) { pressed += 1 }
                if minutes.contains(where: { ($0.throttled ?? 0) >= 0.2 }) { throttled += 1 }
            }
            let name = longest.model.isEmpty ? server : longest.model
            var evidence = "\(stalled.count) of the last hour's \(rows.count) answers through the Engine Proxy went quiet mid-answer; "
                + "the longest for \(DigDeeper.duration(longest.gap)), \(DigDeeper.duration(longest.at)) in."
            var lined: [String] = []
            if overlapped > 0 { lined.append("\(overlapped) began as another request started on the same server") }
            if pressed > 0 { lined.append("\(pressed) came with the machine short of memory") }
            if throttled > 0 { lined.append("\(throttled) came while it was slowing down to cool off") }
            evidence += lined.isEmpty ? " Nothing Tokenmeter watches lined up with them." : " Of those, " + lined.joined(separator: ", ") + "."
            evidence += " Seen at the proxy: the client may have waited longer."
            let advice: String
            if overlapped * 2 >= stalled.count {
                advice = "Give the server fewer requests at once (fewer parallel slots), or send long prompts to another server. While another prompt is read, the model stops writing yours."
            } else if pressed * 2 >= stalled.count {
                advice = "Free memory on this machine, or use a smaller context or model. The stalls come while memory is short, so the model waits on swap."
            } else if throttled * 2 >= stalled.count {
                advice = "Cool the machine down: the stalls come while it slows itself to cool off."
            } else {
                advice = "Look at the engine's own log around these times, and the network between the proxy and the server. Nothing on this machine explains them."
            }
            findings.append(DoctorFinding(
                id: "freezes:\(server)", kind: "freezes", severity: longest.gap >= 5 || stalled.count * 2 >= rows.count ? 2 : 1,
                title: "Answers freeze mid-stream", evidence: evidence, advice: advice, subject: name))
        }
        return findings
    }

    // MARK: A batch slowing the chats

    /// "A batch slowed your chats": over the stretch, a chat's requests that started while a batch ran on the same
    /// server waited at least twice as long for their first token (and 2 s or more) as those that ran alone.
    /// Each side needs three requests timed. The finding links to the stretch, for a workload test that caps the batch.
    static func batchChats(_ window: Stretch.Window?) -> [DoctorFinding] {
        guard let window else { return [] }
        var findings: [DoctorFinding] = []
        let batches = window.lanes.filter { $0.kind == "batch" }
        for chat in window.lanes where chat.kind != "batch" {
            for server in chat.servers {
                let timed = chat.requests.filter { $0.server == server && $0.firstToken != nil }
                guard timed.count >= 6 else { continue }
                for batch in batches {
                    let runs = batch.requests.filter { $0.server == server }.compactMap { request in
                        request.seconds.map { (start: request.offset, end: request.offset + $0) }
                    }.sorted { $0.start < $1.start }
                    guard runs.count >= 3 else { continue }
                    func busy(_ at: Double, _ wait: Double) -> Bool { runs.contains { $0.start < at + wait && $0.end > at } }
                    let during = timed.filter { busy($0.offset, $0.firstToken ?? 0) }.compactMap(\.firstToken)
                    let alone = timed.filter { !busy($0.offset, $0.firstToken ?? 0) }.compactMap(\.firstToken)
                    guard during.count >= 3, alone.count >= 3, let slow = Stats.percentile(during, 0.5), let usual = Stats.percentile(alone, 0.5),
                          slow >= 2, slow >= usual * 2 else { continue }
                    let first = runs.first?.start ?? 0, last = runs.map(\.end).max() ?? first
                    let from = max(window.from, window.from.addingTimeInterval(first - 60))
                    let to = min(window.to, window.from.addingTimeInterval(last + 60))
                    findings.append(DoctorFinding(
                        id: "batchChats:\(server):\(chat.id):\(batch.id)", kind: "batchChats", severity: slow >= 10 && slow >= usual * 5 ? 3 : 2,
                        title: "A batch slowed your chats",
                        evidence: "While \(batch.name) ran on \(server) (\(runs.count) requests, up to \(batch.peak) at once), \(chat.name) waited "
                            + "\(DigDeeper.duration(slow)) for its first token, against \(DigDeeper.duration(usual)) when it ran alone "
                            + "(the middle of \(during.count) and \(alone.count) requests).",
                        advice: "Cap the batch, or give the server fewer parallel slots. Test a Workload Like This sends the stretch again with the batch capped, and says whether the chats get faster and what the batch pays.",
                        subject: chat.models.first, stretch: DoctorFinding.StretchLink(from: from, to: to)))
                }
            }
        }
        return findings
    }

    private static func median(_ values: [Double], atLeast count: Int) -> Double? {
        values.count >= count ? Stats.percentile(values, 0.5) : nil
    }
}

/// This machine's findings, worked out again at most every `every` seconds: the status report, the Servers page
/// and Gizmo all ask.
@MainActor
final class DoctorStore {
    static let shared = DoctorStore()
    static let every: TimeInterval = 20

    private var at = Date.distantPast
    private var latest: [DoctorFinding] = []
    private var stretchAt = Date.distantPast
    private var stretch: Stretch.Window?

    private init() {}

    var findings: [DoctorFinding] {
        let now = Date()
        guard now.timeIntervalSince(at) >= Self.every else { return latest }
        at = now
        let machine = MachineMonitor.shared
        let earliest = now.timeIntervalSince1970 - Doctor.baselineDays * 86_400
        // The log is oldest first, so the last week is at its end.
        let rows = RequestLogStore.shared.rows
        let first = rows.lastIndex { $0.time < earliest }.map { $0 + 1 } ?? 0
        let lately = ToolServerStore.shared.lately(now: now)
        // The last hour's lanes: worked out every two minutes, since it reads every agent's replies.
        if now.timeIntervalSince(stretchAt) >= 120 {
            stretchAt = now
            stretch = StretchSource.window(from: now.addingTimeInterval(-Doctor.lately), to: now, frames: false)
        }
        latest = Doctor.diagnose(Doctor.Input(stats: machine.current, recent: machine.history.recent, minutes: machine.history.samples("day"),
                                              servers: EngineMonitor.shared.servers.map(StatusReport.server),
                                              rows: Array(rows[first...]), toolWaits: lately.waits, slowTask: lately.slowest,
                                              turnTraps: TaskCompareSource.turnTraps(now: now), tools: ToolStatsSource.lately(now: now),
                                              stretch: stretch, now: now))
        DoctorLog.shared.note(latest, at: now)
        return latest
    }
}

/// A finding with where it was found, for a page that shows several machines' findings together (Gizmo).
struct PlacedFinding: Equatable {
    var finding: DoctorFinding
    /// The other machine's name; nil for this one.
    var machine: String?

    /// This machine's findings, then the connected machines', most serious first.
    @MainActor static var all: [PlacedFinding] {
        var found = DoctorStore.shared.findings.map { PlacedFinding(finding: $0, machine: nil) }
        for peer in FleetStore.shared.peers where peer.isOnline {
            found += (peer.report?.doctor ?? []).map { PlacedFinding(finding: $0, machine: peer.report?.host ?? peer.address) }
        }
        return found.enumerated().sorted { ($1.element.finding.severity, $0.offset) < ($0.element.finding.severity, $1.offset) }.map(\.element)
    }

    /// "Slowing down to cool off", with the model and the machine it is about: "… (qwen3) on studio".
    var sentence: String {
        var text = finding.title
        if let subject = finding.subject, !text.contains(subject) { text += " (\(subject))" }
        if let machine { text += " on \(machine)" }
        return text
    }
}
