import Charts
import SwiftUI

/// The Performance page: how fast the servers answer, worked out from every finished request in the request
/// log and from how long each server was busy. Speeds are given as the middle request ("typical") and a slow
/// one, rather than averages a single long request can skew.
struct PerformanceView: View {
    @ObservedObject private var log = RequestLogStore.shared
    @ObservedObject private var activity = ActivityStore.shared
    /// The range picked last here, and the one picked last on any history page (`SharedRange`), which wins.
    @AppStorage("performanceRange") private var ownRange: UsageRange = .last30Days
    @AppStorage(SharedRange.key) private var sharedRange = ""
    private var range: UsageRange { UsageRange(rawValue: sharedRange) ?? ownRange }
    private var rangePicked: Binding<UsageRange> {
        Binding(get: { range }, set: { ownRange = $0; sharedRange = $0.rawValue })
    }
    @ObservedObject private var fleet = FleetStore.shared
    /// Whose requests to count when other machines share theirs; the Usage page's choice.
    @AppStorage("historyMachine") private var machine = "all"
    /// One server's requests (its key), or "" for every server's together.
    @AppStorage("performanceServer") private var server = ""

    /// False until the saved requests are read (a moment after the app opens; longer the first time after an
    /// update that moved the history into the database).
    @State private var loaded = RequestLogStore.shared.loaded

    var body: some View {
        content.onReceive(RequestLogStore.shared.$loaded) { loaded = $0 }
    }

    @ViewBuilder private var content: some View {
        let scope = MachineScope(machine)
        let rows = fleet.requests(scope, since: 0)
        let choices = RequestServers.choices(rows)
        // A server no longer in the log reads as all of them.
        let shown = choices.contains { $0.id == server } ? server : ""
        let picked = shown.isEmpty ? (rows: rows, activity: fleet.activity(scope))
            : RequestServers.only(shown, rows: rows, activity: fleet.activity(scope))
        let analysis = RequestAnalysis(rows: picked.rows, activity: picked.activity, since: range.start())
        PageScaffold(title: "Performance",
                     subtitle: "How fast your models answer, from every request Tokenmeter has seen finish. Kept on this Mac for \(RequestLogStore.keepDays) days, and only sent to another machine if you share your usage history in Settings.") {
            if rows.isEmpty, !loaded {
                ContentUnavailableView("Reading History", systemImage: "clock.arrow.circlepath",
                                       description: Text("Tokenmeter is reading the requests it has saved. This takes a few seconds."))
            } else if rows.isEmpty {
                // The way back from a machine that has logged nothing yet.
                if !fleet.sharers.isEmpty { HStack { Spacer(minLength: 0); MachinePicker(selection: $machine) } }
                EmptyPageView(page: .performance, systemImage: "speedometer")
                    .frame(maxWidth: .infinity).padding(.vertical, 40).card()
            } else {
                rangeBar(analysis, servers: choices, shown: shown)
                LiveWaterfallCard().card().gizmoFigure("performance.live")
                if analysis.rows == 0 {
                    ContentUnavailableView("No Requests \(range.title)", systemImage: "calendar",
                                           description: Text("Nothing finished \(range.phrase). Pick a longer range."))
                        .frame(maxWidth: .infinity).padding(.vertical, 24).card()
                } else {
                    tiles(analysis)
                    HStack(alignment: .top, spacing: 14) {
                        SpeedTrendChart(points: analysis.trend).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).card().gizmoFigure("performance.speedOverTime")
                        PromptLengthChart(buckets: analysis.buckets).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).card()
                    }.fixedSize(horizontal: false, vertical: true)
                    modelsCard(analysis).card().gizmoFigure("performance.models")
                    if analysis.clients.count > 1 || analysis.clients.first?.id != DayUsage.unidentified {
                        clientsCard(analysis).card().gizmoFigure("performance.clients")
                    }
                    HistoryCards(scope: scope, server: shown.isEmpty ? nil : shown)
                }
                if !analysis.servers.isEmpty { serversCard(analysis).card().gizmoFigure("performance.servers") }
                if analysis.reliability.requests > 0 { ReliabilityCard(ended: analysis.reliability).card().gizmoFigure("performance.reliability") }
                if let streams = analysis.streams { StreamsCard(streams: streams).card() }
                if analysis.coverage.total > 0 { EvidenceCard(coverage: analysis.coverage).card().gizmoFigure("performance.grades") }
            }
        }
    }

    /// One line when the page is wide enough; otherwise the request count, pickers and Share go on a second line
    /// under the range buttons, so nothing is squeezed.
    private func rangeBar(_ analysis: RequestAnalysis, servers: [RequestServers.Choice], shown: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                rangePicker
                Spacer(minLength: 0)
                rangeTools(analysis, servers: servers, shown: shown)
            }
            VStack(alignment: .leading, spacing: 8) {
                rangePicker
                HStack(spacing: 12) {
                    Spacer(minLength: 0)
                    rangeTools(analysis, servers: servers, shown: shown)
                }
            }
        }
    }

    private var rangePicker: some View {
        Picker("Time Range", selection: rangePicked) {
            ForEach(UsageRange.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
    }

    private func rangeTools(_ analysis: RequestAnalysis, servers: [RequestServers.Choice], shown: String) -> some View {
        HStack(spacing: 12) {
            Text("\(analysis.all.requests.formatted()) requests").font(.sized(.caption)).foregroundStyle(.secondary).monospacedDigit()
                .lineLimit(1)
            if !servers.isEmpty {
                Picker("Server", selection: Binding(get: { shown }, set: { server = $0 })) {
                    Text("All Servers").tag("")
                    ForEach(servers) { Text($0.name).tag($0.id) }
                }
                .labelsHidden().fixedSize()
                .help("All Servers puts every server's requests together; pick one to see only how fast it answers.")
            }
            MachinePicker(selection: $machine)
            ShareButton(kind: "speed", params: ["range": range.rawValue], title: "Share Speed")
        }
        .fixedSize()
    }

    private func tiles(_ analysis: RequestAnalysis) -> some View {
        let all = analysis.all
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 14)], spacing: 14) {
            Tile("First Token", all.typicalFirstToken.map(shortDuration),
                 all.slowFirstToken.map { "slow ones wait \(shortDuration($0))" } ?? "typical wait")
                .help("How long a request waits for its first token: the middle request, and one in twenty waits longer than the slow figure.").card()
                .gizmoFigure("performance.firstToken")
            Tile("Writing Speed", all.typicalWrite.map { String(format: "%.1f tok/s", $0) },
                 all.slowWrite.map { String(format: "slow ones %.1f tok/s", $0) } ?? "typical request")
                .help("Tokens written per second: the middle request, and one in twenty is slower than the slow figure.").card()
                .gizmoFigure("performance.writeSpeed")
            Tile("Reading Speed", (all.typicalRead ?? all.overallRead).map { String(format: "%.0f tok/s", $0) }, "prompt tokens per second")
                .help("How fast prompts are read, leaving out tokens the cache already held.").card()
                .gizmoFigure("performance.readSpeed")
            Tile("Prompt and Reply", all.averagePrompt.map { compactTokens(Int($0)) + " → " + compactTokens(Int(all.averageReply ?? 0)) },
                 all.promptPerReply.map { String(format: "%.0f read per token written", $0) } ?? "average request")
                .help("The average prompt and reply in tokens, and how many tokens are read for each one written.").card()
            Tile("Cache Saved", analysis.cacheSavedSeconds.map(shortDuration),
                 "\(compactTokens(all.cached)) tokens not read again")
                .help("The time reading the cached prompt tokens would have taken at each model's reading speed.").card()
            if let efficiency = analysis.tokensPerWattHour {
                Tile("Energy", compactTokens(Int(efficiency)) + " tok/Wh", String(format: "%.1f Wh while writing", analysis.wattHours))
                    .help("Tokens written for each watt-hour the chip (CPU, GPU and neural engine) drew while a server was busy. The display, memory and drives are not counted.").card()
            }
        }
    }

    // MARK: Tables

    private func speed(_ value: Double?, _ format: String = "%.1f") -> String { value.map { String(format: format, $0) } ?? "—" }

    private func modelsCard(_ analysis: RequestAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Models Compared", systemImage: "cpu").font(.sized(.headline))
            Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 8) {
                GridRow {
                    Text("Model").gridColumnAlignment(.leading)
                    Text("Requests"); Text("Write tok/s"); Text("Slow"); Text("Read tok/s"); Text("First Token"); Text("Slow")
                    Text("Cache"); Text("Prompt → Reply"); Text("Tok/Wh")
                }.foregroundStyle(.secondary)
                ForEach(analysis.models.prefix(12)) { model in
                    GridRow {
                        Text(model.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: 220, alignment: .leading)
                        Text(model.requests.formatted())
                        Text(speed(model.typicalWrite)).fontWeight(.semibold)
                        Text(speed(model.slowWrite))
                        Text(speed(model.typicalRead ?? model.overallRead, "%.0f"))
                        Text(model.typicalFirstToken.map(shortDuration) ?? "—")
                        Text(model.slowFirstToken.map(shortDuration) ?? "—")
                        Text(model.cacheRate.map { String(format: "%.0f%%", $0 * 100) } ?? "—")
                        Text(model.averagePrompt.map { compactTokens(Int($0)) + " → " + compactTokens(Int(model.averageReply ?? 0)) } ?? "—")
                        Text(model.tokensPerWattHour.map { compactTokens(Int($0)) } ?? "—")
                    }
                }
            }.font(.sized(.callout).monospacedDigit())
            Text("Write and read speeds and first token are the middle request; Slow is the one request in twenty at the bad end. Prompt → Reply is the average tokens read and written per request.")
                .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func clientsCard(_ analysis: RequestAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("By Client", systemImage: "terminal").font(.sized(.headline))
            Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 8) {
                GridRow {
                    Text("Client").gridColumnAlignment(.leading)
                    Text("Requests"); Text("Avg. Prompt"); Text("Avg. Reply"); Text("Read per Written"); Text("Cache"); Text("Write tok/s")
                }.foregroundStyle(.secondary)
                ForEach(analysis.clients.prefix(10)) { client in
                    GridRow {
                        Text(client.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: 220, alignment: .leading)
                        Text(client.requests.formatted())
                        Text(client.averagePrompt.map { compactTokens(Int($0)) } ?? "—")
                        Text(client.averageReply.map { compactTokens(Int($0)) } ?? "—")
                        Text(client.promptPerReply.map { String(format: "%.0f : 1", $0) } ?? "—")
                        Text(client.cacheRate.map { String(format: "%.0f%%", $0 * 100) } ?? "—")
                        Text(speed(client.typicalWrite))
                    }
                }
            }.font(.sized(.callout).monospacedDigit())
        }
    }

    private func serversCard(_ analysis: RequestAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Server Activity", systemImage: "server.rack").font(.sized(.headline))
            Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 8) {
                GridRow {
                    Text("Server").gridColumnAlignment(.leading)
                    Text("Online"); Text("Busy"); Text("Busy Share"); Text("Energy"); Text("Tok/Wh")
                }.foregroundStyle(.secondary)
                ForEach(analysis.servers.prefix(12)) { server in
                    GridRow {
                        Text("\(server.activity.model)  ·  \(server.activity.engine) :\(String(server.activity.port))")
                            .lineLimit(1).truncationMode(.middle).frame(maxWidth: 320, alignment: .leading)
                        Text(shortDuration(server.activity.up))
                        Text(shortDuration(server.activity.busy))
                        Text(server.busyShare.map { String(format: $0 > 0 && $0 < 0.01 ? "<1%%" : "%.0f%%", $0 * 100) } ?? "—")
                        Text(server.activity.wattHours > 0.01 ? String(format: "%.1f Wh", server.activity.wattHours) : "—")
                        Text(server.tokensPerWattHour.map { compactTokens(Int($0)) } ?? "—")
                    }
                }
            }.font(.sized(.callout).monospacedDigit())
            Text("Counted while Tokenmeter runs. Busy is the time a server had a request in hand; Energy is what the chip drew in that time.")
                .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The middle writing speed of each model, day by day: a drop after an update or a new setting shows here.
private struct SpeedTrendChart: View {
    let points: [RequestAnalysis.TrendPoint]

    /// Swift Charts' own first colours, one per model in order of name, for the chart and its legend alike.
    private static let colors = Tone.series

    var body: some View {
        let models = Set(points.map(\.model)).sorted()
        let colors = models.indices.map { Self.colors[$0 % Self.colors.count] }
        VStack(alignment: .leading, spacing: 12) {
            Text("Writing Speed by Day (tok/s)").font(.sized(.headline))
            Chart(points) { point in
                LineMark(x: .value("Day", point.day, unit: .day), y: .value("tok/s", point.speed), series: .value("Model", point.model))
                    .foregroundStyle(by: .value("Model", point.model))
                    .interpolationMethod(.monotone)
                PointMark(x: .value("Day", point.day, unit: .day), y: .value("tok/s", point.speed))
                    .foregroundStyle(by: .value("Model", point.model))
                    .symbolSize(24)
            }
            .chartForegroundStyleScale(domain: models, range: colors)
            .chartLegend(.hidden)
            .frame(height: 200)
            .overlay { if points.isEmpty { Text("No timed requests yet").font(.sized(.caption)).foregroundStyle(.secondary) } }
            ChartLegend(entries: zip(models, colors).map { ChartLegend.Entry(name: $0.0, color: $0.1) })
            Text("The typical request of each day, for the five most used models.").font(.sized(.caption)).foregroundStyle(.secondary)
        }
        .said("Writing speed by day, in tokens a second",
              Said.lines(models.map { model in (name: model, values: points.filter { $0.model == model }.sorted { $0.day < $1.day }.map(\.speed)) }))
    }
}

/// Writing speed against prompt length: speed falls as the context fills, and this shows by how much.
private struct PromptLengthChart: View {
    let buckets: [RequestAnalysis.Bucket]

    var body: some View {
        let timed = buckets.filter { $0.group.typicalWrite != nil }
        VStack(alignment: .leading, spacing: 12) {
            Text("Writing Speed by Prompt Length (tok/s)").font(.sized(.headline))
            Chart(timed) { bucket in
                BarMark(x: .value("Prompt", bucket.label), y: .value("tok/s", bucket.group.typicalWrite ?? 0))
                    .foregroundStyle(Color.accentColor.opacity(0.7))
                    .annotation(position: .top) {
                        Text(bucket.group.typicalFirstToken.map { "first token " + shortDuration($0) } ?? "")
                            .font(.sized(.caption2)).foregroundStyle(.secondary)
                    }
            }
            .chartXScale(domain: timed.map(\.label))
            .frame(height: 200)
            .overlay { if timed.isEmpty { Text("No timed requests yet").font(.sized(.caption)).foregroundStyle(.secondary) } }
            Text("The typical request in each range of prompt tokens, with its wait for the first token.").font(.sized(.caption)).foregroundStyle(.secondary)
        }
        .said("Writing speed by prompt length, in tokens a second",
              Said.bars(timed.map { (label: $0.label + " prompt tokens", value: $0.group.typicalWrite ?? 0) }))
    }
}

/// How the timings on the page were obtained: requests whose own timings the engine reported, that the proxy or
/// an agent clocked, or that only have averages, with how to get better ones when most are averaged.
struct EvidenceCard: View {
    let coverage: EvidenceCoverage

    private var grades: [(Evidence, Int)] {
        [(.measured, coverage.measured), (.timed, coverage.timed), (.averaged, coverage.averaged),
         (.inferred, coverage.inferred), (.unknown, coverage.unknown)].filter { $0.1 > 0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("How These Timings Were Measured").font(.sized(.headline))
            HStack(alignment: .top, spacing: 18) {
                ForEach(grades, id: \.0) { grade, count in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            GradeMark(grade: grade, size: 7)
                            Text(grade.label).font(.sized(.caption)).foregroundStyle(GradeStyle.word(grade))
                        }
                        Text(count.formatted()).font(.sized(.title3).weight(.semibold)).monospacedDigit()
                        Text(String(format: "%.0f%%", Double(count) / Double(max(1, coverage.total)) * 100))
                            .font(.sized(.caption2)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .help(grade.meaning)
                }
                Spacer(minLength: 0)
            }
            Text("Measured: the engine reported the request's own times. Timed: Tokenmeter's Engine Proxy or a coding agent clocked it. Averaged: the engine reports totals, so requests that finished between two readings share them. Inferred: worked out from the prompt time.")
                .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if coverage.needsProxyHint {
                Text(EvidenceCoverage.proxyHint).font(.sized(.caption)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// How requests ended in the range: finished on their own, cut off at the length limit, aborted or failed, as one
/// bar, by day, by model and by who asked (see `Reliability`). Requests with no finish reason are left out of the
/// shares, and the first line says how many are covered.
private struct ReliabilityCard: View {
    let ended: Reliability

    private static let kinds: [(name: String, color: Color, count: (Endings) -> Int)] = [
        ("Finished", Tone.green, { $0.finished }),
        ("Cut off at the length limit", Tone.amber, { $0.cut }),
        ("Aborted", Tone.grey, { $0.aborted }),
        ("Failed", Tone.red, { $0.failed }),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Reliability", systemImage: "checkmark.seal").font(.sized(.headline))
            Text(ended.said).fixedSize(horizontal: false, vertical: true)
            if ended.all.known > 0 {
                GeometryReader { space in
                    HStack(spacing: 0) {
                        ForEach(Self.kinds, id: \.name) { kind in
                            kind.color.frame(width: space.size.width * CGFloat(kind.count(ended.all)) / CGFloat(ended.all.known))
                        }
                    }
                }
                .frame(height: 10).clipShape(Capsule())
                .said("How requests ended", ended.said)
                HStack(spacing: 16) {
                    ForEach(Self.kinds, id: \.name) { kind in
                        HStack(spacing: 6) {
                            Circle().fill(kind.color).frame(width: 8, height: 8)
                            Text("\(kind.name) \(kind.count(ended.all).formatted())").font(.sized(.caption)).foregroundStyle(.secondary)
                        }
                    }
                }
                if ended.days.count > 1 {
                    Text("Not Finished by Day (%)").font(.sized(.caption)).foregroundStyle(.secondary)
                    Chart(ended.days) { day in
                        BarMark(x: .value("Day", String(day.id.dropFirst(5))), y: .value("Not finished", (day.endings.share ?? 0) * 100))
                            .foregroundStyle(Tone.amber)
                    }
                    .frame(height: 130)
                    .said("Share of answers that didn't finish on their own, by day, in percent",
                          ended.days.map { "\($0.id): \(Endings.percent($0.endings.share ?? 0))" }.joined(separator: ", "))
                }
                table("Model", ended.models)
                if ended.clients.count > 1 || ended.clients.first?.id != DayUsage.unidentified { table("Client", ended.clients) }
            }
            Text("From the finish reason each saved request carries, where its engine, the Engine Proxy or a coding agent gave one. Insights notices when a model's share rises above its own normal.")
                .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func table(_ first: String, _ rows: [Reliability.Named]) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 8) {
            GridRow {
                Text(first).gridColumnAlignment(.leading)
                Text("Known"); Text("Finished"); Text("Cut Off"); Text("Aborted"); Text("Failed"); Text("Not Finished")
            }.foregroundStyle(.secondary)
            ForEach(rows.prefix(10)) { row in
                GridRow {
                    Text(row.id).lineLimit(1).truncationMode(.middle).frame(maxWidth: 260, alignment: .leading)
                    Text(row.endings.known.formatted())
                    Text(row.endings.finished.formatted())
                    Text(row.endings.cut.formatted()).foregroundStyle(row.endings.cut > 0 ? Tone.amber : Color.primary)
                    Text(row.endings.aborted.formatted()).foregroundStyle(row.endings.aborted > 0 ? Tone.amber : Color.primary)
                    Text(row.endings.failed.formatted()).foregroundStyle(row.endings.failed > 0 ? Tone.red : Color.primary)
                    Text(Endings.percent(row.endings.share ?? 0)).fontWeight(.semibold)
                }
            }
        }.font(.sized(.callout).monospacedDigit())
    }
}

/// How the answers through an Engine Proxy streamed: the wait to start, stalls, cancelled and failed.
private struct StreamsCard: View {
    let streams: StreamSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("How Answers Streamed").font(.sized(.headline))
            Text(streams.sentence).fixedSize(horizontal: false, vertical: true)
            Text(Self.explanation).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static let explanation = "From the Engine Proxy's heartbeat of each streamed answer. A stall is a quiet stretch over 2 s and ten times the stream's usual beat. A piece is not a token, and passing it on is not proof the client got it. Cancelled and failed requests stay out of the speeds above."
}
