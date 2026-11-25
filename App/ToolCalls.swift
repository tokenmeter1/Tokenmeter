import Foundation

/// One tool call, put together from everyone who saw it: the agent's reporter (how long the agent waited, in
/// which session), the MCP Proxy or `tokenmeter mcp-wrap` on the agent's side (the call's own time, its bytes and
/// its outcome) and, when two MCP Proxies stand in a row, the one on the server's machine (the time inside the
/// server). Nothing saved is changed: the observations stay as each witness wrote them, and this works out
/// which of them are the same call whenever a page reads them, so a call counts once everywhere and each figure
/// comes from the witness closest to it.
///
/// Matching, from the surest:
/// 1. Two proxies: both pass the same `Mcp-Session-Id` and JSON-RPC id unchanged, so hashed session + id + tool
///    is the same call on any machine, whatever its clock says. The longer of the two is the one nearer the agent.
/// 2. Reporter and proxy on one machine: the same tool, the proxy's call inside the reporter's (0.5 s either way),
///    paired one to one in start order, agents' names agreeing.
/// 3. Session binding: once two calls of one MCP session matched calls of one agent session and none of another,
///    the proxy's other calls in that MCP session are that agent session's too.
/// 4. Reporter on one machine, proxy on another: as 2, after the other machine's clock is set by the median gap
///    of the calls that match without doubt, within 1.5 s.
/// 5. No match: the call stands as its one witness saw it.
enum ToolCalls {
    /// One witness's view of a call.
    struct Sighting: Equatable {
        enum Witness: String { case reporter, proxy, wrap }
        var witness: Witness
        /// Whose history and clock it comes from: "" for this machine, else that machine's name.
        var seenOn: String
        var agent: String
        /// The agent's session for a reporter; the hashed MCP session ("m:…") for a proxy, "" for none.
        var session: String
        var tool: String
        /// The JSON-RPC id the proxy saw ("n:7"), "" for a reporter.
        var rpc: String
        /// Seconds since 1970, on `seenOn`'s clock; no end while the call still runs.
        var start: Double
        var end: Double?
        var ok: Bool
        var bytesIn: Int?
        var bytesOut: Int?
        /// The agent's machine, where it runs somewhere else (reporters only).
        var machine: String
        /// A proxy's: to the answer's first byte, the answer coming in, and the round trip to the server's machine,
        /// in milliseconds (`WireSplit`).
        var firstMs: Double? = nil
        var backMs: Double? = nil
        var rttMs: Double? = nil
        /// A reporter's: the agent's id for the call (what its reply's `toolCalls` name), and whether a subagent ran it.
        var callId = ""
        var subagent = false
        var seconds: Double? { end.map { max(0, $0 - start) } }
        var isProxy: Bool { witness != .reporter }
    }

    /// A call, with every witness that saw it.
    struct Call: Equatable {
        var agent: String
        /// The agent's session, when its reporter saw the call or its MCP session is bound to one.
        var session: String?
        var mcpSession: String?
        var tool: String
        /// On the agent's clock: its reporter's machine, else the proxy's.
        var start: Double
        var end: Double?
        var ok: Bool
        var reporter: Sighting?
        /// The proxy nearest the agent, and the one on the server's machine when two stood in a row (or when the
        /// only proxy that saw it is on another machine than the agent's reporter).
        var near: Sighting?
        var far: Sighting?
        /// Joined to its agent session through the MCP session, not call by call.
        var bound = false
        /// The machine whose clock `start` and `end` are on ("" for this one), and the agent's own machine.
        var clock: String
        var machine: String

        var proxyObserved: Bool { near != nil || far != nil }
        var reporterConfirmed: Bool { reporter != nil }
        /// The agent's id for the call, when its reporter saw it, and whether a subagent ran it.
        var callId: String? { reporter.flatMap { $0.callId.isEmpty ? nil : $0.callId } }
        var subagent: Bool { reporter?.subagent ?? false }
        var bytesIn: Int? { near?.bytesIn ?? far?.bytesIn }
        var bytesOut: Int? { near?.bytesOut ?? far?.bytesOut }
        /// The answer's size as the agent's own reporter said, for a call no proxy saw.
        var reportedBytes: Int? { proxyObserved ? nil : reporter?.bytesOut }
        var seconds: Double? { end.map { max(0, $0 - start) } }
        /// What the agent waited, as its reporter clocked it.
        var waited: Double? { reporter?.seconds }
        /// Time inside the server: the proxy on the server's machine.
        var inServer: Double? { far?.seconds }
        /// Between the two proxies, there and back.
        var onTheWay: Double? {
            guard let whole = near?.seconds, let inside = far?.seconds else { return nil }
            return max(0, whole - inside)
        }
        /// The agent waited, but the call hadn't reached the proxy yet or had come back already: an approval
        /// prompt, the agent's own work around the call.
        var beforeServer: Double? {
            guard let waited, let seen = (near ?? far)?.seconds else { return nil }
            return max(0, waited - seen)
        }
    }

    // MARK: Reading the witnesses

    /// The sightings among saved events: a reporter's `tool_start` and `tool_end` paired by call id, a proxy's
    /// `tool_call` line (or the start and end lines of 0.8.16 and before). Other events are passed over.
    static func sightings(_ events: [SavedReply]) -> [Sighting] {
        var found: [Sighting] = []
        var open: [String: Int] = [:]
        for event in events.sorted(by: { $0.time < $1.time }) {
            let witness: Sighting.Witness = event.via == "mcp-proxy" ? .proxy : event.via == "mcp-wrap" ? .wrap : .reporter
            let seenOn = event.seenOn ?? ""
            let session = witness == .reporter ? (event.session ?? "") : MCPReports.sessionKey(event.session ?? "")
            let key = "\(seenOn)|\(event.agent)|\(session)|\(event.callId ?? event.tool ?? "")"
            switch event.kind {
            case "tool_call":
                let seconds = (event.durationMs ?? 0) / 1000
                found.append(Sighting(witness: witness, seenOn: seenOn, agent: event.agent, session: session, tool: event.tool ?? "",
                                      rpc: event.rpc ?? "", start: event.time - seconds, end: event.time, ok: event.ok != false,
                                      bytesIn: event.bytesIn, bytesOut: event.bytesOut, machine: event.machine ?? "",
                                      firstMs: event.firstMs, backMs: event.backMs, rttMs: event.rttMs))
            case "tool_start":
                open[key] = found.count
                var seen = Sighting(witness: witness, seenOn: seenOn, agent: event.agent, session: session, tool: event.tool ?? "",
                                    rpc: event.rpc ?? "", start: event.time, end: nil, ok: true, bytesIn: nil, bytesOut: nil,
                                    machine: event.machine ?? "")
                if witness == .reporter {
                    seen.callId = event.callId ?? ""
                    seen.subagent = event.subagent == true
                }
                found.append(seen)
            case "tool_end":
                guard let index = open.removeValue(forKey: key) else { continue }
                found[index].end = max(event.time, found[index].start)
                found[index].ok = event.ok != false
                found[index].bytesIn = event.bytesIn
                found[index].bytesOut = event.bytesOut
                found[index].firstMs = event.firstMs
                found[index].backMs = event.backMs
                found[index].rttMs = event.rttMs
                if found[index].machine.isEmpty { found[index].machine = event.machine ?? "" }
            default: continue
            }
        }
        return found
    }

    // MARK: Joining

    /// The same tool, however each witness spells it: `mcp__<server>__<tool>`, folded.
    static func sameTool(_ a: String, _ b: String) -> Bool {
        if a.lowercased() == b.lowercased() { return true }
        guard let left = MCPTools.split(tool: a, servers: []), let right = MCPTools.split(tool: b, servers: [left.server]) else { return false }
        return MCPTools.fold(left.server) == MCPTools.fold(right.server) && left.tool.lowercased() == right.tool.lowercased()
    }

    /// Whether a proxy's agent (the client's handshake name) and a reporter's agent can be the same agent.
    static func sameAgent(_ a: String, _ b: String) -> Bool {
        let a = a.lowercased(), b = b.lowercased()
        if a == b || a == "mcp-client" || b == "mcp-client" || a.contains(b) || b.contains(a) { return true }
        let first = { (name: String) in name.split(separator: "-").first.map(String.init) ?? name }
        return first(a) == first(b)
    }

    /// A proxy's call: the proxy nearest the agent, and the far one when two stood in a row.
    private struct Passing {
        var near: Sighting
        var far: Sighting?
    }

    /// The calls among `sightings`, oldest first. `offsets` sets a machine's clock to this one's
    /// (this machine's time = theirs + offset); those not given are worked out from the calls.
    static func join(_ sightings: [Sighting], offsets given: [String: Double] = [:]) -> [Call] {
        let reporters = sightings.filter { !$0.isProxy }.sorted { $0.start < $1.start }
        let passing = pair(sightings.filter(\.isProxy))
        var offsets = given
        offsets[""] = 0
        for (machine, offset) in learnOffsets(reporters, passing, known: offsets) where offsets[machine] == nil { offsets[machine] = offset }
        func local(_ time: Double, _ machine: String) -> Double { time + (offsets[machine] ?? 0) }

        // 2 and 4: each proxy call to the reporter's call it sits inside.
        var taken = Set<Int>()
        var matchOf: [Int: Int] = [:]
        for (index, call) in passing.enumerated() {
            let seen = call.near
            let start = local(seen.start, seen.seenOn), end = seen.end.map { local($0, seen.seenOn) }
            var best: (index: Int, gap: Double)?
            for (candidate, reporter) in reporters.enumerated() where !taken.contains(candidate) {
                let tolerance = reporter.seenOn == seen.seenOn ? 0.5 : 1.5
                let from = local(reporter.start, reporter.seenOn), to = reporter.end.map { local($0, reporter.seenOn) }
                guard from - tolerance <= start, from > start - 3600 else { continue }
                if let to {
                    guard let end, end <= to + tolerance else { continue }
                }
                guard sameAgent(reporter.agent, seen.agent), sameTool(reporter.tool, seen.tool) else { continue }
                // The latest reporter's call that started before the proxy's comes first; one that started a
                // little after (within the tolerance) only when no other fits.
                let gap = start >= from ? start - from : 1000 + (from - start)
                if best == nil || gap < best!.gap { best = (candidate, gap) }
            }
            if let best {
                taken.insert(best.index)
                matchOf[index] = best.index
            }
        }

        // 3: MCP sessions that matched one agent session only.
        var votes: [String: [String: Int]] = [:]
        for (index, reporterIndex) in matchOf {
            let seen = passing[index].near
            guard !seen.session.isEmpty else { continue }
            let reporter = reporters[reporterIndex]
            votes[bindingKey(seen), default: [:]]["\(reporter.seenOn)\u{1}\(reporter.agent)\u{1}\(reporter.session)\u{1}\(reporter.machine)", default: 0] += 1
        }
        var bound: [String: (seenOn: String, agent: String, session: String, machine: String)] = [:]
        for (key, sessions) in votes where sessions.count == 1 {
            guard let (target, count) = sessions.first, count >= 2 else { continue }
            let parts = target.components(separatedBy: "\u{1}")
            bound[key] = (parts[0], parts[1], parts[2], parts[3])
        }

        var calls: [Call] = []
        for (index, call) in passing.enumerated() {
            var near: Sighting? = call.near, far = call.far
            if let reporterIndex = matchOf[index] {
                let reporter = reporters[reporterIndex]
                // A lone proxy on another machine than the agent's reporter is the server's.
                if far == nil, call.near.seenOn != reporter.seenOn {
                    far = near
                    near = nil
                }
                calls.append(Call(agent: reporter.agent, session: reporter.session.isEmpty ? nil : reporter.session,
                                  mcpSession: call.near.session.isEmpty ? nil : call.near.session, tool: reporter.tool,
                                  start: reporter.start, end: reporter.end, ok: reporter.ok && call.near.ok && call.far?.ok != false,
                                  reporter: reporter, near: near, far: far, clock: reporter.seenOn, machine: reporter.machine))
                continue
            }
            let seen = call.near
            let owner = bound[bindingKey(seen)]
            let clock = owner?.seenOn ?? seen.seenOn
            let shift = (offsets[seen.seenOn] ?? 0) - (offsets[clock] ?? 0)
            calls.append(Call(agent: owner?.agent ?? seen.agent, session: owner.map(\.session).flatMap { $0.isEmpty ? nil : $0 },
                              mcpSession: seen.session.isEmpty ? nil : seen.session, tool: seen.tool,
                              start: seen.start + shift, end: seen.end.map { $0 + shift }, ok: seen.ok && call.far?.ok != false,
                              reporter: nil, near: near, far: far, bound: owner != nil, clock: clock, machine: owner?.machine ?? ""))
        }
        for (index, reporter) in reporters.enumerated() where !taken.contains(index) {
            calls.append(Call(agent: reporter.agent, session: reporter.session.isEmpty ? nil : reporter.session, mcpSession: nil,
                              tool: reporter.tool, start: reporter.start, end: reporter.end, ok: reporter.ok, reporter: reporter,
                              clock: reporter.seenOn, machine: reporter.machine))
        }
        return calls.sorted { $0.start != $1.start ? $0.start < $1.start : $0.tool < $1.tool }
    }

    private static func bindingKey(_ seen: Sighting) -> String { "\(seen.seenOn)|\(seen.agent)|\(seen.session)" }

    /// 1: the proxies' sightings of one call (same MCP session, JSON-RPC id and tool) as one, the longest the
    /// nearest; a sighting with no session or id stands alone. A third sighting of the same call adds nothing.
    private static func pair(_ proxies: [Sighting]) -> [Passing] {
        var groups: [String: [Sighting]] = [:]
        var order: [String] = []
        for (index, seen) in proxies.enumerated() {
            let key = seen.session.isEmpty || seen.rpc.isEmpty ? "alone\(index)" : "\(seen.session)|\(seen.rpc)|\(MCPTools.fold(seen.tool))"
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(seen)
        }
        var found: [Passing] = []
        for key in order {
            guard let group = groups[key], let first = group.first else { continue }
            // An id is used again only in another conversation: sightings far apart in time are other calls.
            let close = group.filter { abs($0.start - first.start) < 600 }
            let rest = group.filter { abs($0.start - first.start) >= 600 }
            let sorted = close.sorted { ($0.seconds ?? .infinity) > ($1.seconds ?? .infinity) }
            if let near = sorted.first {
                found.append(Passing(near: near, far: sorted.count > 1 ? sorted.last : nil))
            }
            for other in rest { found.append(Passing(near: other, far: nil)) }
        }
        return found.sorted { $0.near.start < $1.near.start }
    }

    /// Each other machine's clock against this one's, from proxy calls there that sit, without doubt, inside a
    /// reporter's call here (or the other way round): the median gap between their ends, which lie closest.
    private static func learnOffsets(_ reporters: [Sighting], _ passing: [Passing], known: [String: Double]) -> [String: Double] {
        var gaps: [String: [Double]] = [:]
        for call in passing {
            let seen = call.near
            guard let end = seen.end else { continue }
            let candidates = reporters.filter { reporter in
                reporter.seenOn != seen.seenOn && reporter.end != nil && sameTool(reporter.tool, seen.tool)
                    && sameAgent(reporter.agent, seen.agent) && abs(reporter.end! - end) < 120
                    && (known[reporter.seenOn] != nil || known[seen.seenOn] != nil)
                    && (reporter.seconds ?? 0) + 5 >= (seen.seconds ?? 0)
            }.sorted { abs($0.end! - end) < abs($1.end! - end) }
            // Without doubt: the nearest is 5 s nearer than any other.
            guard let reporter = candidates.first, let reporterEnd = reporter.end else { continue }
            if candidates.count > 1, abs(candidates[1].end! - end) - abs(reporterEnd - end) < 5 { continue }
            // Time here = time there + offset.
            if let base = known[reporter.seenOn], known[seen.seenOn] == nil {
                gaps[seen.seenOn, default: []].append(reporterEnd + base - end)
            } else if let base = known[seen.seenOn], known[reporter.seenOn] == nil {
                gaps[reporter.seenOn, default: []].append(end + base - reporterEnd)
            }
        }
        // Three calls at least, so one coincidence can't set a clock.
        return gaps.compactMapValues { values in
            guard values.count >= 3 else { return nil }
            let sorted = values.sorted()
            return sorted[sorted.count / 2]
        }
    }
}
