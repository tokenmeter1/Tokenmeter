import Foundation

/// The campus's Wire view: the same plots, buildings and roads, telling what the network carried instead of
/// the work. Each figure stays where it was measured:
///
/// - **A machine** (its plot): its network cards' bytes a second in and out, against their link speed (the
///   tower's bars), and the share of TCP it had to send again. Never split across its models or roads.
/// - **A road between two machines**: the round trip and jitter of the calls Tokenmeter already makes from one
///   to the other, as the link's colour and on the far machine's line.
/// - **A call**: each MCP call an MCP Proxy saw end lately, a parcel sized by its answer's bytes on the way from
///   the agent's building to the workshop, with where its time went (`WireSplit`).
///
/// The buildings dim: the work is on the Work side. Prefill helper tiles stay, since their bytes were counted.
/// Nothing is sent to measure any of it.
extension CampusScene {
    static let wireNote = "Wire: what the network carried. A machine's line and its tower are its network cards, in and out against their link speed, never split across its models. A road is green while the round trip of the calls Tokenmeter already makes there is steady, amber when it jitters or, where Linux counts them, its connections resend 2% or more. A teal parcel is one MCP call an MCP Proxy saw lately, as big as its answer. Nothing is sent to measure any of it."

    static let wireLegend = [LegendItem(tone: "teal", label: "A parcel is one MCP call through the MCP Proxy, as big as its answer"),
                             LegendItem(tone: "green", label: "A tower's bars are its network cards against their link speed"),
                             LegendItem(tone: "green", label: "A green road: a steady round trip; amber: it jitters or resends"),
                             LegendItem(tone: "lime", label: "Lime: a prefill helper's traffic, counted on its connections"),
                             LegendItem(tone: "grey", label: "Buildings are dim: the work is on the Work side")]

    /// The Wire view of this scene, from the campus it was made of. `live` is false for a replayed moment: the
    /// recording keeps no network figures, and the machines say so rather than showing none as quiet.
    func wired(_ campus: CampusState, live: Bool = true) -> CampusScene {
        var scene = self
        scene.note = Self.wireNote
        scene.legend = Self.wireLegend
        if !scene.couriers.contains(where: { $0.tone == "lime" }) { scene.legend.removeAll { $0.tone == "lime" } }
        scene.guide = CampusGuide()

        for index in scene.buildings.indices {
            var building = scene.buildings[index]
            building.lit = min(building.lit, 0.22)
            building.tone = "grey"
            building.busy = 0
            building.queue = min(building.queue, 0)
            building.stream = 0
            building.streamDots = 0
            building.inflow = 0
            building.inflowDots = 0
            building.badges = []
            building.trouble = ""
            building.line = building.engine
            scene.buildings[index] = building
        }

        let byID = Dictionary(campus.plots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let here = campus.plots.first
        for index in scene.plots.indices {
            var plot = scene.plots[index]
            let state = byID[plot.id]
            let wire = state?.wire
            let load = Self.cardLoad(wire?.cards ?? [])
            plot.hot = false
            plot.chip = ""
            plot.trouble = ""
            plot.load = plot.online ? load ?? 0 : 0
            plot.fan = plot.online ? 0.6 + 4 * (load ?? 0) : 0
            plot.towers = plot.towers.map { tower in
                var tower = tower
                tower.load = plot.load
                tower.fan = plot.fan
                return tower
            }
            plot.panels = plot.panels.map { panel in
                var panel = panel
                panel.cells = panel.cells.map { _ in 0 }
                return panel
            }
            plot.turbines = plot.turbines.map { turbine in
                var turbine = turbine
                turbine.load = 0
                turbine.spin = 0
                return turbine
            }
            var trip: NetworkTimings.Link?
            if let here, let state, state.id != here.id { trip = Self.trip(between: here, and: state) }
            plot.sub = !live ? "network figures aren't kept for replays"
                : plot.online ? Self.wireLine(wire, trip: trip, from: here?.name ?? "") : plot.sub
            if let resend = wire?.resendPercent, resend >= 2, plot.online {
                plot.chip = String(format: "Resending %.0f%%", resend)
                if resend >= 5 { plot.hot = true }
            }
            plot.meters = Self.wireMeters(wire, trip: trip, from: here?.name ?? "") + plot.meters
            scene.plots[index] = plot
        }

        // A road between two machines: steady or jittery, from either end's calls to the other.
        for index in scene.links.indices where index + 1 < scene.plots.count {
            let child = index + 1
            guard let parent = CampusScene.linkedTo(child), parent < scene.plots.count,
                  let a = byID[scene.plots[child].id], let b = byID[scene.plots[parent].id] else { continue }
            let trip = Self.trip(between: b, and: a) ?? Self.trip(between: a, and: b)
            // Resends either kernel counted on its connections to the other end make the road amber too.
            let resend = [Self.flow(between: b, and: a)?.resendPercent, Self.flow(between: a, and: b)?.resendPercent].compactMap { $0 }.max()
            guard trip != nil || resend != nil else { continue }
            scene.links[index].tone = (trip.map(Self.jittery) ?? false) || (resend ?? 0) >= 2 ? "amber" : "green"
        }

        scene.totals = Array(scene.totals.prefix(1)) + Self.wireTotals(campus, live: live)
        scene.couriers = scene.couriers.filter { $0.tone == "lime" } + Self.parcels(campus, scene: scene)
        scene.busy = scene.couriers.contains { $0.sizes == nil }
        scene.moving = scene.busy || scene.plots.contains { $0.online }
        return scene
    }

    /// The tally above the Wire view: the MCP calls seen lately and their answers' bytes, the busiest card, and
    /// the machine resending most where one resends 2% or more. The machines' count stays first, as on Work.
    static func wireTotals(_ campus: CampusState, live: Bool) -> [Total] {
        guard live else { return [Total(tone: "", figure: "", text: "network figures aren't kept for replays")] }
        var found: [Total] = []
        let calls = (campus.tools ?? []).flatMap { $0.servers.flatMap { $0.wire ?? [] } }
        if !calls.isEmpty {
            let back = calls.compactMap(\.bytesOut).reduce(0, +)
            found.append(Total(tone: "teal", figure: "\(calls.count)",
                               text: (calls.count == 1 ? "MCP call" : "MCP calls") + ", \(XRay.bytes(back)) back in 2 min"))
        }
        let online = campus.plots.filter(\.online)
        let busiest = online.compactMap { plot in plot.wire?.cards.first.map { (plot.name, $0) } }
            .max { max($0.1.receivedPerSecond, $0.1.sentPerSecond) < max($1.1.receivedPerSecond, $1.1.sentPerSecond) }
        if let (name, card) = busiest {
            let rate = max(card.receivedPerSecond, card.sentPerSecond)
            found.append(Total(tone: "green", figure: NetworkWords.rate(rate),
                               text: "\(card.receivedPerSecond >= card.sentPerSecond ? "in" : "out") on \(name), the busiest card"))
        }
        let resending = online.compactMap { plot in plot.wire?.resendPercent.map { (plot.name, $0) } }.max { $0.1 < $1.1 }
        if let (name, resend) = resending, resend >= 2 {
            found.append(Total(tone: resend >= 5 ? "red" : "amber", figure: String(format: "%.1f%%", resend), text: "resent on \(name)"))
        }
        if found.isEmpty { found.append(Total(tone: "", figure: "", text: "no network figures reported yet")) }
        return found
    }

    /// How full the busiest card is, in and out together against its link speed, 0 to 1; nil when no card
    /// says its speed.
    static func cardLoad(_ cards: [NetworkCard]) -> Double? {
        let shares = cards.compactMap { card -> Double? in
            guard let speed = card.speedMbps, speed > 0 else { return nil }
            return min(1, max(card.receivedPerSecond, card.sentPerSecond) / (Double(speed) * 125_000))
        }
        return shares.max()
    }

    /// The round trip from `from`'s machine to `to`'s, from the calls `from` made there lately.
    static func trip(between from: PlotState, and to: PlotState) -> NetworkTimings.Link? {
        let target = host(of: to.id)
        guard !target.isEmpty else { return nil }
        return from.wire?.links.first { host(of: $0.host) == target }
    }

    /// What `from`'s kernel counted on its connections to `to`'s machine lately (Linux).
    static func flow(between from: PlotState, and to: PlotState) -> PeerFlow? {
        let target = host(of: to.id)
        guard !target.isEmpty else { return nil }
        return from.wire?.peers?.first { host(of: $0.peer) == target }
    }

    /// "studio.local" of "studio.local:7733", "fe80::1" of "[fe80::1]:7733", lowercased.
    static func host(of address: String) -> String {
        var text = address.lowercased()
        if text.hasPrefix("["), let close = text.firstIndex(of: "]") { return String(text[text.index(after: text.startIndex)..<close]) }
        if text.filter({ $0 == ":" }).count == 1, let colon = text.lastIndex(of: ":") { text = String(text[..<colon]) }
        return text
    }

    /// Jitter past three times the round trip, and past 2 ms, is jittery.
    static func jittery(_ trip: NetworkTimings.Link) -> Bool { trip.jitterMs >= 2 && trip.jitterMs >= trip.roundTripMs * 3 }

    /// "10 GbE · ↓ 412 MB/s ↑ 38 MB/s · resends 0.1% · 0.4 ms from Forge".
    static func wireLine(_ wire: PlotWire?, trip: NetworkTimings.Link?, from: String) -> String {
        var parts: [String] = []
        if let card = wire?.cards.first {
            if let link = card.linkName { parts.append(link) }
            parts.append("↓ \(NetworkWords.rate(card.receivedPerSecond)) ↑ \(NetworkWords.rate(card.sentPerSecond))")
        }
        if let resend = wire?.resendPercent { parts.append(String(format: "resends %.1f%%", resend)) }
        if let trip { parts.append("\(NetworkWords.milliseconds(trip.roundTripMs)) from \(from.isEmpty ? "here" : from)") }
        return parts.isEmpty ? "network not reported" : parts.joined(separator: " · ")
    }

    /// The machine's hover rows for the Wire view, before its work rows.
    static func wireMeters(_ wire: PlotWire?, trip: NetworkTimings.Link?, from: String) -> [Meter] {
        var rows: [Meter] = []
        for card in wire?.cards ?? [] {
            let load = cardLoad([card])
            rows.append(Meter(name: card.name, text: "↓ \(NetworkWords.rate(card.receivedPerSecond)) ↑ \(NetworkWords.rate(card.sentPerSecond))",
                              fill: load, tone: "green", known: true,
                              detail: (card.linkName.map { "\($0) link. " } ?? "") + "Counted by the system for the whole card: every program's traffic, not one model's."))
        }
        if let resend = wire?.resendPercent {
            rows.append(Meter(name: "Resends", text: String(format: "%.1f%%", resend), fill: min(1, resend / 10),
                              tone: resend >= 5 ? "red" : resend >= 2 ? "amber" : "green", known: true,
                              detail: "Share of what this machine sent over TCP lately that it had to send again, counted by the system."))
        }
        if let trip {
            rows.append(Meter(name: "Round trip", text: "\(NetworkWords.milliseconds(trip.roundTripMs)) ±\(NetworkWords.milliseconds(trip.jitterMs))",
                              fill: nil, tone: jittery(trip) ? "amber" : "green", known: true,
                              detail: "From \(from.isEmpty ? "this machine" : from): " + NetworkWords.linkMethod))
        }
        for flow in (wire?.peers ?? []).prefix(3) {
            var text = "↑ \(NetworkWords.rate(flow.sentPerSecond)) ↓ \(NetworkWords.rate(flow.receivedPerSecond))"
            if let resend = flow.resendPercent { text += String(format: " · resends %.1f%%", resend) }
            rows.append(Meter(name: "To \(flow.peer)", text: text, fill: nil,
                              tone: (flow.resendPercent ?? 0) >= 5 ? "red" : (flow.resendPercent ?? 0) >= 2 ? "amber" : "green", known: true,
                              detail: NetworkWords.peerMethod))
        }
        if rows.isEmpty {
            rows.append(Meter(name: "Network", text: "—", fill: nil, tone: "grey", known: false,
                              detail: "This machine's Tokenmeter doesn't report its network cards (an older version)."))
        }
        return rows
    }

    /// A parcel's size, 0 to 1, from its bytes: 1 KB is small, 100 MB the largest drawn.
    static func parcelSize(_ bytes: Int?) -> Double {
        guard let bytes, bytes > 0 else { return 0.15 }
        return min(1, max(0.15, (log10(Double(bytes)) - 3) / 5))
    }

    /// The teal parcels: for each workshop, the calls an MCP Proxy saw end lately, from the agent's building
    /// along the roads to the workshop, one box each, as big as its answer.
    static func parcels(_ campus: CampusState, scene: CampusScene) -> [Courier] {
        var found: [Courier] = []
        for site in campus.tools ?? [] {
            guard let target = scene.buildings.first(where: { $0.id == toolID(site.plot) }), target.art == "tools",
                  let into = scene.plots.firstIndex(where: { $0.id == target.plot }) else { continue }
            let calls = site.servers.flatMap { server in (server.wire ?? []).map { (server: server.name, call: $0) } }
            var origins: [String] = []
            for entry in calls where !origins.contains(entry.call.from) { origins.append(entry.call.from) }
            let host = campus.plots.first { $0.id == site.plot }?.name ?? ""
            for origin in origins {
                let here = calls.filter { $0.call.from == origin }.sorted { $0.call.end < $1.call.end }
                let from = scene.buildings.first { $0.plot == origin && !standsAlone($0.id) && $0.art != "dark" }
                let start = from.flatMap { building in scene.plots.firstIndex { $0.id == building.plot } }
                var path: [Spot]
                if let from, let start {
                    path = route(from: from, at: start, to: target, at: into, in: scene)
                } else {
                    let plot = scene.plots[into], y = road(of: target)
                    path = [Spot(x: plot.x - 1.4, y: y), Spot(x: door(of: target).x, y: y), door(of: target)]
                }
                let away = campus.plots.first { $0.id == origin }?.name ?? ""
                let total = here.compactMap(\.call.bytesOut).reduce(0, +)
                let biggest = here.max { ($0.call.bytesOut ?? 0) < ($1.call.bytesOut ?? 0) }
                var rows = here.suffix(4).reversed().map { entry in
                    [entry.call.bytesOut.map(XRay.bytes) ?? "—", wireRow(entry.server, entry.call)]
                }
                if here.count > 4 { rows.append(["+\(here.count - 4)", "older calls in the last two minutes"]) }
                found.append(Courier(id: "\(target.id)|\(origin)|wire", from: from?.id ?? "", path: tidy(path),
                                     dots: here.count, speed: 0,
                                     title: here.count == 1 ? "\(biggest?.call.tool ?? "A call") · \(XRay.bytes(total))"
                                         : "\(here.count) MCP calls · \(XRay.bytes(total)) back",
                                     sub: away.isEmpty || away == host ? "On \(host)" : "\(away) → \(host)",
                                     rows: rows,
                                     foot: "Calls an MCP Proxy saw end in the last two minutes, each a parcel as big as its answer. Sizes are the messages as JSON, not what the network added around them. Where the proxy noted when the answer began, each says whether it was mostly the tool or mostly the answer coming back.",
                                     tone: "teal", sizes: here.map { parcelSize($0.call.bytesOut) }, opens: target.id))
            }
        }
        return found
    }

    /// "search_code · 2.9 s · mostly a large transfer".
    static func wireRow(_ server: String, _ call: MCPTools.WireCall) -> String {
        var text = "\(call.tool.isEmpty ? server : call.tool) · \(DigDeeper.duration(call.seconds))"
        if !call.ok { text += " · failed" }
        if let verdict = call.verdict.flatMap(WireSplit.Verdict.init(rawValue:)) {
            text += " · \(verdict.words)"
        } else {
            text += call.via == "mcp-wrap" ? " · local pipe" : " · split not noted"
        }
        return text
    }
}
