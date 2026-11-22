import Charts
import SwiftUI

/// The detail an engine gives beyond its server card, laid out like MTPLX's own dashboard: speculative decoding by
/// depth, the latest request (speeds, time to first token, context window), where decoding time went, the prompt
/// cache, and tool-call parsing. Each panel shows only when the engine reports its figures.
struct EngineDetails: View {
    let extras: EngineExtras
    /// The latest finished requests, newest last.
    let requests: [RequestStat]
    /// The context window the model was loaded with, for the latest request's share of it.
    let usableContext: Int?

    init(snapshot: ServerSnapshot) {
        self.init(extras: snapshot.extras, requests: snapshot.recentRequests, usableContext: snapshot.usableContext)
    }

    /// A server another machine reports, from its status report.
    init(server: StatusReport.Server) {
        self.init(extras: server.extras ?? EngineExtras(), requests: server.requests ?? [], usableContext: server.usableContext)
    }

    init(extras: EngineExtras, requests: [RequestStat], usableContext: Int?) {
        self.extras = extras
        self.requests = requests
        self.usableContext = usableContext
    }

    static func hasDetail(_ snapshot: ServerSnapshot) -> Bool {
        hasDetail(extras: snapshot.extras, requests: snapshot.recentRequests)
    }

    static func hasDetail(_ server: StatusReport.Server) -> Bool {
        hasDetail(extras: server.extras ?? EngineExtras(), requests: server.requests ?? [])
    }

    static func hasDetail(extras: EngineExtras, requests: [RequestStat]) -> Bool {
        extras.speculation != nil || !extras.decodeBreakdown.isEmpty || extras.cache != nil
            || extras.toolParsing != nil || !requests.isEmpty
    }

    /// The width of every panel in the grid, padding included.
    static let panelWidth: CGFloat = 200

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let speculation = extras.speculation { SpeculationPanel(speculation: speculation).detailPanel() }
            // Each panel is a fixed, narrow box, so several sit side by side and a lone panel doesn't stretch.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: EngineDetails.panelWidth, maximum: EngineDetails.panelWidth), spacing: 12, alignment: .top)],
                      alignment: .leading, spacing: 12) {
                if requests.contains(where: { $0.tokensPerSecond > 0 }) {
                    RequestTrend(title: "Decode Throughput", unit: "tok/s", values: requests.map(\.tokensPerSecond),
                                 format: { String(format: "%.1f", $0) }).detailPanel()
                }
                let reads = requests.compactMap(\.promptSpeed)
                if !reads.isEmpty {
                    RequestTrend(title: "Prefill Throughput", unit: "tok/s", values: reads, format: { String(format: "%.0f", $0) }).detailPanel()
                }
                let waits = requests.compactMap { $0.firstTokenMs ?? $0.prefillMs }.map { $0 / 1000 }
                if !waits.isEmpty, let latest = requests.last {
                    RequestTrend(title: "Time to First Token", unit: nil, values: waits, format: shortDuration,
                                 rows: [("Decode elapsed", latest.decodeMs > 0 ? shortDuration(latest.decodeMs / 1000) : nil),
                                        ("Request total", latest.totalMs.map { shortDuration($0 / 1000) })]).detailPanel()
                }
                if let latest = requests.last, let window = usableContext, window > 0, latest.prompt > 0 {
                    ContextWindowPanel(request: latest, window: window).detailPanel()
                }
                if !extras.decodeBreakdown.isEmpty { DecodeBreakdownPanel(shares: extras.decodeBreakdown).detailPanel() }
                if let cache = extras.cache { CachePanel(cache: cache).detailPanel() }
                if let parsing = extras.toolParsing { ToolParsingPanel(parsing: parsing).detailPanel() }
            }
        }
    }
}

private extension View {
    func detailPanel() -> some View {
        padding(12)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.03)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
    }
}

/// A panel's small capitalised title.
private struct PanelTitle: View {
    let text: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text.uppercased()).font(.sized(.caption2).weight(.semibold)).tracking(0.8).foregroundStyle(.secondary)
            if let detail { Text(detail).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// A label and its value on one line, with a hairline under it.
private struct DetailRow: View {
    let label: String
    let value: String
    var tint: Color?

    var body: some View {
        VStack(spacing: 5) {
            HStack {
                if let tint { Circle().fill(tint).frame(width: 7, height: 7) }
                Text(label).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(value).monospacedDigit().fontWeight(.medium)
            }
            Divider().opacity(0.5)
        }
        .font(.sized(.caption))
    }
}

private func percent(_ share: Double) -> String { String(format: "%.0f%%", share * 100) }

/// A small line of values over the latest requests, oldest first.
private struct Sparkline: View {
    let values: [Double]
    var tint: Color = .accentColor
    var domain: ClosedRange<Double>?

    var body: some View {
        Chart {
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                AreaMark(x: .value("Request", index), y: .value("Value", value)).foregroundStyle(tint.opacity(0.12))
                LineMark(x: .value("Request", index), y: .value("Value", value)).foregroundStyle(tint)
                    .lineStyle(StrokeStyle(lineWidth: 1.5)).interpolationMethod(.monotone)
            }
            if let last = values.last {
                PointMark(x: .value("Request", values.count - 1), y: .value("Value", last)).foregroundStyle(tint).symbolSize(20)
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: domain ?? 0...max(values.max() ?? 1, 0.001))
        .frame(height: 44)
    }
}

// MARK: - Speculative decoding

private struct SpeculationPanel: View {
    let speculation: EngineExtras.Speculation

    private var stats: [(String, String)] {
        var rows: [(String, String)] = []
        if let share = speculation.acceptance { rows.append(("Overall acceptance", String(format: "%.1f%%", share * 100))) }
        if let value = speculation.drafted { rows.append(("Drafted tokens", value.formatted())) }
        if let value = speculation.accepted { rows.append(("Accepted tokens", value.formatted())) }
        if let value = speculation.bonus { rows.append(("Bonus tokens", value.formatted())) }
        if let value = speculation.corrections { rows.append(("Correction tokens", value.formatted())) }
        if let value = speculation.verifyCalls { rows.append(("Verify calls", value.formatted())) }
        if let value = speculation.depth { rows.append(("Draft depth", "\(value)")) }
        return rows
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PanelTitle(text: "Speculative Decoding",
                       detail: "Tokens drafted ahead, verified and committed per pass of the main model" +
                               (speculation.scope.isEmpty ? "" : " (\(speculation.scope))"))
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 24) {
                    summary.frame(width: 220)
                    depths.frame(minWidth: 240)
                    if speculation.recentAcceptance.count > 1 { recent.frame(width: 220) }
                }
                VStack(alignment: .leading, spacing: 16) {
                    summary
                    depths
                    if speculation.recentAcceptance.count > 1 { recent }
                }
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let perPass = speculation.tokensPerPass {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(String(format: "%.2f", perPass)).font(.system(size: TextLook.pt(34), weight: .semibold, design: .rounded)).monospacedDigit()
                    Text("tok / pass").font(.sized(.callout)).foregroundStyle(.secondary)
                }
                Text("Tokens committed per verify call; plain decoding yields 1.0.").font(.sized(.caption)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(stats.enumerated()), id: \.offset) { _, row in DetailRow(label: row.0, value: row.1) }
        }
    }

    @ViewBuilder private var depths: some View {
        let count = max(speculation.acceptedByDepth.count, speculation.acceptProbabilityByDepth.count)
        if count > 0 {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(0..<count, id: \.self) { index in depthRow(index) }
                HStack(spacing: 12) {
                    legend("accepted", Tone.blue)
                    legend("drafted, not accepted", Tone.blue.opacity(0.3))
                    if !speculation.acceptProbabilityByDepth.isEmpty {
                        Spacer()
                        Text("thin bar = mean accept probability").font(.sized(.caption2)).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func depthRow(_ index: Int) -> some View {
        let accepted = index < speculation.acceptedByDepth.count ? speculation.acceptedByDepth[index] : nil
        let drafted = index < speculation.draftedByDepth.count ? speculation.draftedByDepth[index] : nil
        let probability = index < speculation.acceptProbabilityByDepth.count ? speculation.acceptProbabilityByDepth[index] : nil
        let share = accepted.flatMap { a in drafted.flatMap { $0 > 0 ? Double(a) / Double($0) : nil } }
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Depth \(index + 1)").font(.sized(.callout).weight(.medium))
                Spacer()
                if let accepted {
                    (Text(accepted.formatted()).fontWeight(.semibold)
                     + Text(drafted.map { " of \($0.formatted()) accepted" } ?? " accepted").foregroundColor(.secondary)
                     + Text(share.map { " · \(percent($0))" } ?? "").fontWeight(.semibold))
                        .font(.sized(.caption).monospacedDigit())
                }
            }
            if let share {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3).fill(Tone.blue.opacity(0.3))
                        RoundedRectangle(cornerRadius: 3).fill(Tone.blue).frame(width: geometry.size.width * min(1, share))
                    }
                }
                .frame(height: 16)
            }
            if let probability {
                HStack(spacing: 8) {
                    Text("mean accept probability").font(.sized(.caption2)).foregroundStyle(.secondary)
                    ProgressView(value: min(1, max(0, probability))).tint(Tone.blue)
                    Text(percent(probability)).font(.sized(.caption2).monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func legend(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9)
            Text(text).font(.sized(.caption2)).foregroundStyle(.secondary)
        }
    }

    private var recent: some View {
        let values = speculation.recentAcceptance
        return VStack(alignment: .leading, spacing: 6) {
            Text("Acceptance rate, recent requests").font(.sized(.caption).weight(.medium))
            Sparkline(values: values, tint: Tone.blue, domain: 0...1)
            Text("last \(values.count) requests · min \(percent(values.min() ?? 0)) · max \(percent(values.max() ?? 0))")
                .font(.sized(.caption2)).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Latest requests

/// One per-request figure over the latest requests: the newest value large, a sparkline of them all, and rows.
private struct RequestTrend: View {
    let title: String
    let unit: String?
    let values: [Double]
    let format: (Double) -> String
    var rows: [(String, String?)] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelTitle(text: title)
            if let latest = values.last {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(format(latest)).font(.system(size: TextLook.pt(24), weight: .semibold, design: .rounded)).monospacedDigit()
                    if let unit { Text(unit).font(.sized(.caption)).foregroundStyle(.secondary) }
                }
            }
            if values.count > 1 { Sparkline(values: values) }
            Text("latest request; the line shows the last \(values.count)").font(.sized(.caption2)).foregroundStyle(.secondary)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                if let value = row.1 { DetailRow(label: row.0, value: value) }
            }
        }
    }
}

/// How much of the context window the latest request filled, split into prompt tokens the cache held and ones
/// read fresh, plus the reply.
private struct ContextWindowPanel: View {
    let request: RequestStat
    let window: Int

    var body: some View {
        let used = request.prompt + request.output
        let fresh = max(0, request.prompt - request.cached)
        VStack(alignment: .leading, spacing: 8) {
            PanelTitle(text: "Context Window")
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(compactTokens(used)).font(.system(size: TextLook.pt(24), weight: .semibold, design: .rounded)).monospacedDigit()
                Text("/ \(shortTokens(window)) tok").font(.sized(.caption)).foregroundStyle(.secondary)
            }
            ProgressView(value: min(1, Double(used) / Double(window))).tint(Tone.blue)
            HStack {
                Text(String(format: "%.1f%% used", Double(used) / Double(window) * 100))
                Spacer()
                Text("\(window.formatted()) max")
            }
            .font(.sized(.caption2).monospacedDigit()).foregroundStyle(.secondary)
            StackedBar(parts: [(Double(request.cached), Tone.blueSoft), (Double(fresh), Tone.blue), (Double(request.output), Tone.violet)])
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { keys(fresh) }
                VStack(alignment: .leading, spacing: 4) { keys(fresh) }
            }
            if let messages = request.messages {
                DetailRow(label: "Messages", value: messages.formatted())
            }
            if let thinking = request.thinkingTokens {
                DetailRow(label: "Thinking tokens", value: thinking.formatted())
            }
        }
    }

    @ViewBuilder private func keys(_ fresh: Int) -> some View {
        key("cached", compactTokens(request.cached), Tone.blueSoft)
        key("fresh prefill", compactTokens(fresh), Tone.blue)
        key("reply", compactTokens(request.output), Tone.violet)
    }

    private func key(_ label: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(label).foregroundStyle(.secondary)
            Text(value).fontWeight(.semibold)
        }
        .font(.sized(.caption2).monospacedDigit())
    }
}

/// A horizontal bar split into coloured parts by size.
private struct StackedBar: View {
    let parts: [(Double, Color)]

    var body: some View {
        let total = parts.map { $0.0 }.reduce(0, +)
        GeometryReader { geometry in
            HStack(spacing: 2) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    if part.0 > 0, total > 0 {
                        RoundedRectangle(cornerRadius: 3).fill(part.1)
                            .frame(width: max(2, (geometry.size.width - 2 * CGFloat(parts.count - 1)) * part.0 / total))
                    }
                }
            }
        }
        .frame(height: 14)
    }
}

// MARK: - Decode time

private struct DecodeBreakdownPanel: View {
    let shares: [EngineExtras.TimeShare]
    private static let colors = Tone.series

    var body: some View {
        let total = shares.map(\.seconds).reduce(0, +)
        VStack(alignment: .leading, spacing: 8) {
            PanelTitle(text: "Verify-Time Breakdown",
                       detail: "Where the latest request's decoding went, as a share of the measured parts (they can overlap the wall clock)")
            StackedBar(parts: shares.enumerated().map { ($0.element.seconds, Self.colors[$0.offset % Self.colors.count]) })
            ForEach(Array(shares.enumerated()), id: \.offset) { index, share in
                DetailRow(label: share.name,
                          value: shortDuration(share.seconds) + (total > 0 ? String(format: "   %.1f%%", share.seconds / total * 100) : ""),
                          tint: Self.colors[index % Self.colors.count])
            }
        }
    }
}

// MARK: - Cache

private struct CachePanel: View {
    let cache: EngineExtras.CacheDetail

    private var rows: [(String, String)] {
        var rows: [(String, String)] = []
        if let tokens = cache.cachedTokens { rows.append(("Cached tokens", compactTokens(tokens))) }
        if let seconds = cache.restoreSeconds { rows.append(("Restore time", shortDuration(seconds))) }
        if let reason = cache.missReason, cache.hit != true { rows.append(("Miss reason", reason)) }
        if let hit = cache.ssdHit { rows.append(("SSD cache hit", hit ? "yes" : "no")) }
        if let tokens = cache.ssdCachedTokens { rows.append(("SSD cached tokens", compactTokens(tokens))) }
        if let seconds = cache.ssdRestoreSeconds, seconds > 0 { rows.append(("SSD restore time", shortDuration(seconds))) }
        if let hits = cache.hits {
            let total = hits + (cache.misses ?? 0)
            rows.append(("Prefix hits", hits.formatted() + (total > 0 ? String(format: " (%.0f%%)", Double(hits) / Double(total) * 100) : "")))
        }
        if let misses = cache.misses { rows.append(("Cold misses", misses.formatted())) }
        if let entries = cache.entries { rows.append(("Entries", entries.formatted())) }
        if let bytes = cache.memoryBytes { rows.append(("In memory", String(format: "%.1f GB", bytes / 1_073_741_824))) }
        if let bytes = cache.diskBytes, cache.diskLimitBytes == nil { rows.append(("On disk", String(format: "%.1f GB", bytes / 1_073_741_824))) }
        return rows
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelTitle(text: "KV Cache")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { badges }
                VStack(alignment: .leading, spacing: 4) { badges }
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in DetailRow(label: row.0, value: row.1) }
            if let used = cache.diskBytes, let limit = cache.diskLimitBytes, limit > 0 {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("SSD cache").foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Text(String(format: "%.1f / %.0f GB", used / 1_073_741_824, limit / 1_073_741_824)).monospacedDigit().fontWeight(.medium)
                    }
                    .font(.sized(.caption))
                    ProgressView(value: min(1, used / limit)).tint(Tone.blue)
                }
            }
        }
    }
}

private extension CachePanel {
    @ViewBuilder var badges: some View {
        if let source = cache.source { Badge(text: "\(source.uppercased()) CACHE", color: Tone.blue) }
        if let hit = cache.hit { Badge(text: hit ? "SESSION HIT" : "MISS", color: hit ? Tone.green : Tone.amber) }
        if cache.ssdHit == true { Badge(text: "SSD HIT", color: Tone.green) }
    }
}

// MARK: - Tool calls

private struct ToolParsingPanel: View {
    let parsing: EngineExtras.ToolParsing

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelTitle(text: "Tool-Call Parsing")
            if let share = parsing.cleanShare {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(String(format: "%.1f%%", share * 100)).font(.system(size: TextLook.pt(24), weight: .semibold, design: .rounded)).monospacedDigit()
                    Text("clean").font(.sized(.caption)).foregroundStyle(.secondary)
                }
                StackedBar(parts: [(Double(parsing.clean), Tone.green), (Double(parsing.fallback), Tone.red)])
            }
            DetailRow(label: "Clean parses", value: parsing.clean.formatted(), tint: Tone.green)
            DetailRow(label: "Fallback parses", value: parsing.fallback.formatted(), tint: Tone.red)
            if parsing.unknownTool > 0 { DetailRow(label: "Unknown tool name", value: parsing.unknownTool.formatted(), tint: Tone.red) }
            if parsing.malformed > 0 { DetailRow(label: "Malformed call", value: parsing.malformed.formatted(), tint: Tone.red) }
            if parsing.unclosed > 0 { DetailRow(label: "Unclosed call", value: parsing.unclosed.formatted(), tint: Tone.red) }
        }
    }
}
