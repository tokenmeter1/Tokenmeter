import SwiftUI

/// The Usage page: every server's use, or, opened from an engine in the sidebar, that engine's server alone.
struct UsageView: View {
    /// The engine whose use to show; nil for all of it.
    var engine: EngineConfig? = nil
    @ObservedObject var usage = UsageStore.shared
    @ObservedObject private var fleet = FleetStore.shared
    /// Whose use to show when other machines share theirs: "all", "here" or a machine's address. The Performance
    /// page follows the same choice.
    @AppStorage("historyMachine") private var machine = "all"
    /// The OpenRouter id of the cloud model to price use at. Older versions saved "sonnet" or "opus".
    @AppStorage("costModel") private var costModel = "sonnet"
    /// The time range, remembered across launches and shared by every Usage page.
    /// The range picked last here, and the one picked last on any history page (`SharedRange`), which wins.
    @AppStorage("usageRange") private var ownRange: UsageRange = .all
    @AppStorage(SharedRange.key) private var sharedRange = ""
    private var range: UsageRange { UsageRange(rawValue: sharedRange) ?? ownRange }
    private var rangePicked: Binding<UsageRange> {
        Binding(get: { range }, set: { ownRange = $0; sharedRange = $0.rawValue })
    }
    @ObservedObject private var prices = CloudPrices.shared
    @State private var choosingModel = false
    /// Whether this machine has a stretch on battery to share (`GET /battery`).
    @State private var hasBattery = false

    private var history: UsageHistory { engine.map { usage.history(server: $0.usageKey) } ?? fleet.usage(MachineScope(machine)) }

    private var subtitle: String {
        guard let engine else {
            guard !fleet.sharers.isEmpty else {
                return "Every token your local models read and wrote. Counted on this Mac, and kept here unless you share it with another machine in Settings."
            }
            switch fleet.resolved(MachineScope(machine)) {
            case .all: return "Every token local models read and wrote, on this Mac and the machines that share their usage history."
            case .here: return "Every token your local models read and wrote, counted on this Mac."
            case .machine(let address):
                let name = fleet.sharers.first { $0.address == address }?.name ?? address
                return "Every token local models read and wrote on \(name), as that machine counted them."
            }
        }
        return "\(engine.kind.displayName) · \(engine.address). Every token this server read and wrote, counted on this Mac."
    }

    private var emptyMessage: String {
        guard let engine else { return "Load a model and send it requests from any client. Every request is counted here from now on." }
        return "Nothing from \(engine.address) yet. Each request it serves while Tokenmeter runs is counted here. Use from before this version is only in the overall Usage page."
    }

    var body: some View {
        let history = self.history
        let shown = history.within(range)
        let all = shown.all
        PageScaffold(title: engine?.name ?? "Usage", subtitle: subtitle) {
            if history.all.requests == 0 {
                // The way back from a machine that has counted nothing yet.
                if engine == nil, !fleet.sharers.isEmpty { HStack { Spacer(minLength: 0); MachinePicker(selection: $machine) } }
                if engine == nil {
                    EmptyPageView(page: .usage, systemImage: "chart.bar.xaxis")
                        .frame(maxWidth: .infinity).padding(.vertical, 40).card()
                } else {
                    ContentUnavailableView("No Usage Yet", systemImage: "chart.bar.xaxis", description: Text(emptyMessage))
                        .frame(maxWidth: .infinity).padding(.vertical, 40).card()
                }
            } else if all.requests == 0 {
                rangeBar(history)
                ContentUnavailableView("No Usage \(range.title)", systemImage: "calendar",
                                       description: Text("Nothing was counted \(range.phrase). Pick a longer range to see earlier use."))
                    .frame(maxWidth: .infinity).padding(.vertical, 24).card()
                ActivityGrid(history: history, range: range)
            } else {
                rangeBar(history)
                tiles(all, shown, history)
                ActivityGrid(history: history, range: range)
                HStack(alignment: .top, spacing: 14) {
                    comparisonCard(all).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).card()
                    costCard(all).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).card()
                }.fixedSize(horizontal: false, vertical: true)
                if !all.models.isEmpty { twinsCard(all).card() }
                HStack(alignment: .top, spacing: 14) {
                    Breakdown(title: "By Model", symbol: "cpu", items: all.models).frame(maxWidth: .infinity, alignment: .topLeading).card().gizmoFigure("usage.models")
                    Breakdown(title: "By Client", symbol: "terminal", items: all.clients).frame(maxWidth: .infinity, alignment: .topLeading).card().gizmoFigure("usage.clients")
                }
                if engine == nil { SpendByKeyCard().card().gizmoFigure("usage.spend") }
            }
        }
        .task { await prices.refreshIfStale() }
        .task {
            let got = await Task.detached { ServiceLink.request("GET", "/battery", timeout: 5) }.value
            let sessions = got.flatMap { try? JSONSerialization.jsonObject(with: $0.body) as? [String: Any] }?["sessions"] as? [Any]
            hasBattery = !(sessions ?? []).isEmpty
        }
        .sheet(isPresented: $choosingModel) {
            CloudModelPicker(prices: prices, selection: $costModel).roomPage()
        }
    }

    /// The time range buttons, and the dates the chosen range covers. One line when the page is wide enough; when
    /// it is not, the dates, machine and share buttons go on a second line under the range buttons, so nothing is
    /// squeezed into tall, empty boxes.
    private func rangeBar(_ history: UsageHistory) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                rangePicker
                Spacer(minLength: 0)
                rangeTools(history)
            }
            VStack(alignment: .leading, spacing: 8) {
                rangePicker
                HStack(spacing: 12) {
                    Spacer(minLength: 0)
                    rangeTools(history)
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

    /// The dates the range covers, the machine picker and the share buttons, each at its own natural size.
    private func rangeTools(_ history: UsageHistory) -> some View {
        HStack(spacing: 12) {
            Text(span(history)).font(.sized(.caption)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                .fixedSize()
            if engine == nil {
                MachinePicker(selection: $machine)
                ShareButton(kind: "usage", params: ["range": range.rawValue, "machine": machine])
                ShareButton(kind: "week", params: ["machine": machine], title: "Week in Review")
                if hasBattery { ShareButton(kind: "battery", title: "Share On Battery") }
            }
        }
        .fixedSize()
    }

    /// "Since Mar 24, 2026", "Nov 4 – Nov 10, 2026", "Nov 10, 2026".
    private func span(_ history: UsageHistory) -> String {
        let today = Date()
        let short = Date.FormatStyle.dateTime.month(.abbreviated).day()
        let full = short.year()
        guard let start = range.start(now: today) else {
            return history.firstDay.map { "Since " + $0.formatted(full) } ?? ""
        }
        if range == .today { return today.formatted(full) }
        let sameYear = Calendar.current.isDate(start, equalTo: today, toGranularity: .year)
        return start.formatted(sameYear ? short : full) + " – " + today.formatted(full)
    }

    /// `all` and `shown` are the chosen range; the streak always counts from `history`, all of it.
    private func tiles(_ all: DayUsage, _ shown: UsageHistory, _ history: UsageHistory) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 14)], spacing: 14) {
            UsageTile(label: "Tokens", value: compactTokens(all.total),
                 detail: "\(compactTokens(all.prompt)) read · \(compactTokens(all.output)) written").gizmoFigure("usage.tokens")
            UsageTile(label: "Requests", value: all.requests.formatted(),
                 detail: days(shown.activeDays) + " active").gizmoFigure("usage.requests")
            UsageTile(label: "Prompt Cache", value: all.prompt > 0 ? "\(min(100, Int((Double(all.cached) / Double(all.prompt) * 100).rounded())))%" : "—",
                 detail: "\(compactTokens(all.cached)) tokens reused").gizmoFigure("usage.cache")
            UsageTile(label: "Streak", value: days(history.currentStreak), detail: "longest " + days(history.longestStreak)).gizmoFigure("usage.streak")
            if let busiest = shown.busiestDay {
                UsageTile(label: "Busiest Day", value: compactTokens(busiest.usage.total),
                     detail: busiest.date.formatted(.dateTime.month(.abbreviated).day().year())).gizmoFigure("usage.busiest")
            }
        }
    }

    private func comparisonCard(_ all: DayUsage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("That’s Like Reading", systemImage: "books.vertical").font(.sized(.headline))
            Text(TokenComparisons.headline(all.total)).font(.sized(.title2).weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            if let next = TokenComparisons.next(all.total) {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: next.progress).tint(Tone.violet)
                    Text("\(TokenComparisons.percent(next.progress)) of the way to \(next.work.name)")
                        .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                if all.output > 0 {
                    Text("Your models wrote \(TokenComparisons.phrase(all.output))")
                }
                if all.prompt > 0 {
                    Text("They read \(TokenComparisons.phrase(all.prompt))")
                }
            }.font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("That’s \(TokenComparisons.readingTime(all.total)) at 250 words a minute, counting about 1.3 tokens per English word.")
                .font(.sized(.caption)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func costCard(_ all: DayUsage) -> some View {
        let model = prices.model(costModel)
        let cost = model.cost(TokenSplit(prompt: all.prompt, cached: all.cached, output: all.output))
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("On a Cloud API", systemImage: "cloud").font(.sized(.headline))
                Spacer()
                if engine == nil { ShareButton(kind: "cloud", params: ["range": range.rawValue, "machine": machine]) }
                Menu {
                    ForEach(CloudPrices.featuredProviders, id: \.self) { provider in
                        let group = prices.featured.filter { $0.provider == provider }
                        if !group.isEmpty {
                            Section(provider.capitalized) {
                                ForEach(group) { option in
                                    Button {
                                        costModel = option.id
                                    } label: {
                                        if option.id == model.id { Label(option.name, systemImage: "checkmark") } else { Text(option.name) }
                                    }
                                }
                            }
                        }
                    }
                    if prices.featured.isEmpty {
                        ForEach(prices.models) { option in Button(option.name) { costModel = option.id } }
                    }
                    Divider()
                    Button("More Models…") { choosingModel = true }
                } label: {
                    Text(model.name)
                }.menuStyle(.borderlessButton).fixedSize()
            }
            Text(dollars(cost)).font(.system(size: TextLook.pt(34), weight: .bold)).monospacedDigit()
            Text("is what these tokens would have cost on \(model.name). On your Mac they cost nothing beyond electricity.")
                .font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(priceNote(model)).font(.sized(.caption)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if prices.isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Button { Task { await prices.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless).font(.sized(.caption)).foregroundStyle(.secondary).help("Fetch prices from OpenRouter again")
                }
            }
        }
    }

    /// Where the prices come from, and the chosen model's rates.
    private func priceNote(_ model: CloudModel) -> String {
        let cached = model.cachedInput.map { "\(perMillion($0)) cached input, " } ?? ""
        let rates = "\(perMillion(model.input)) input, \(cached)\(perMillion(model.output)) output per million tokens"
        let source: String
        if let updated = prices.updated {
            source = "OpenRouter prices, updated \(updated.formatted(.relative(presentation: .named)))"
        } else {
            source = "Built-in Anthropic list prices (October 2026) until OpenRouter can be reached"
        }
        let failure = prices.failure.map { " \($0); showing the last prices fetched." } ?? ""
        return "\(source): \(rates). Tokenizers differ, so this is an estimate.\(failure)"
    }

    /// Each local model priced at a cloud host of the same model.
    private func twinsCard(_ all: DayUsage) -> some View {
        let rows = LocalModelCost.all(all, prices: prices)
        let matched = rows.filter { $0.twin != nil }
        let total = matched.reduce(0) { $0 + $1.cost }
        return VStack(alignment: .leading, spacing: 10) {
            Label("Your Models in the Cloud", systemImage: "server.rack").font(.sized(.headline))
            if matched.isEmpty {
                Text(prices.isLive ? "None of your models has a match on OpenRouter."
                                   : "Matching your models needs OpenRouter’s model list, which hasn’t been fetched yet.")
                    .font(.sized(.callout)).foregroundStyle(.secondary)
            } else {
                Text(dollars(total)).font(.sized(.title2).weight(.semibold)).monospacedDigit()
                Text("is what the same models would have cost from the cheapest OpenRouter host.")
                    .font(.sized(.callout)).foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                ForEach(rows) { row in
                    GridRow {
                        Text(row.local).font(.sized(.callout)).lineLimit(1).truncationMode(.middle)
                        Text(compactTokens(row.tokens)).font(.sized(.callout)).monospacedDigit().foregroundStyle(.secondary)
                            .gridColumnAlignment(.trailing)
                        Text(row.twin.map { (row.closest ? "≈ " : "") + $0.name } ?? "No cloud match").font(.sized(.callout)).lineLimit(1)
                            .foregroundStyle(row.twin == nil ? .tertiary : .secondary)
                        Text(row.twin == nil ? "—" : dollars(row.cost) + (row.estimated ? "*" : ""))
                            .font(.sized(.callout)).monospacedDigit().gridColumnAlignment(.trailing)
                    }
                }
            }
            Text("Matched by Hugging Face repo or model name, ignoring quantization."
                + (rows.contains { $0.closest && $0.twin != nil }
                    ? " ≈ No exact match, so the closest model was used (e.g. the base model of a variant)." : "")
                + (rows.contains { $0.estimated && $0.twin != nil }
                    ? " * Includes use from before input and output were counted per model, split like your overall use." : ""))
                .font(.sized(.caption)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Every OpenRouter model, searchable, for the cost card.
private struct CloudModelPicker: View {
    @ObservedObject var prices: CloudPrices
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        let selected = prices.model(selection).id
        VStack(spacing: 0) {
            HStack {
                Text("Price Use As").font(.sized(.headline))
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }.padding()
            TextField("Search \(prices.models.count) models", text: $search)
                .textFieldStyle(.roundedBorder).padding(.horizontal)
            List(prices.search(search)) { option in
                Button {
                    selection = option.id
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.name)
                            Text(option.id).font(.sized(.caption)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(perMillion(option.input)) in · \(perMillion(option.output)) out")
                            .font(.sized(.caption)).monospacedDigit().foregroundStyle(.secondary)
                        Image(systemName: "checkmark").opacity(option.id == selected ? 1 : 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Text(prices.isLive ? "Prices per million tokens, from OpenRouter." : "Only built-in prices until OpenRouter can be reached.")
                .font(.sized(.caption)).foregroundStyle(.secondary).padding(10)
        }
        .frame(width: 520, height: 520)
    }
}

private struct UsageTile: View {
    let label: String
    let value: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.sized(.caption)).foregroundStyle(.secondary)
            Text(value).font(.sized(.title2).weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(detail).font(.sized(.caption)).foregroundStyle(.tertiary).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading).card(padding: 16)
    }
}

/// A year of daily use as a grid of weeks, like a GitHub contribution graph.
/// Use over time: a year of days for All, and zoomed in for the other ranges, one block per day
/// (This Month, Last 30 Days, Last 7 Days) or per hour (Last 3 Days, Today).
private struct ActivityGrid: View {
    let history: UsageHistory
    var range: UsageRange = .all
    /// The grid's width, measured, so the 53 weeks always fit the card.
    @State private var width: CGFloat = 800
    private let gap: CGFloat = 3, labelWidth: CGFloat = 26
    private var cell: CGFloat { max(6, min(16, (width - labelWidth - gap * 53) / 53)) }
    private let calendar = Calendar.current

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.sized(.headline))
                Spacer()
                legend
            }
            switch range {
            case .all: yearGrid
            case .thisMonth, .last30Days, .last7Days: dayStrip
            case .last3Days, .today: hourRows
            }
            if missingHours {
                Text("Hourly detail is counted from this update on. Days before it show their total but no hours.")
                    .font(.sized(.caption)).foregroundStyle(.tertiary)
            }
        }.card()
    }

    private var title: String {
        if range == .all {
            let year = weeks.joined().compactMap { $0 }.reduce(0) { $0 + (history.usage(on: $1)?.total ?? 0) }
            return "\(compactTokens(year)) tokens in the last year"
        }
        let by = range == .last3Days || range == .today ? "hour" : "day"
        return "\(compactTokens(history.within(range).all.total)) tokens \(range.phrase), by \(by)"
    }

    private var today: Date { calendar.startOfDay(for: Date()) }

    // MARK: Year

    private var yearGrid: some View {
        let weeks = self.weeks
        let used = weeks.joined().compactMap { $0 }.map { history.usage(on: $0)?.total ?? 0 }.filter { $0 > 0 }.sorted()
        return VStack(alignment: .leading, spacing: 6) {
            monthLabels(weeks)
            HStack(alignment: .top, spacing: gap) {
                weekdayLabels
                ForEach(weeks.indices, id: \.self) { index in
                    VStack(spacing: gap) {
                        ForEach(0..<7, id: \.self) { row in
                            if let date = weeks[index][row] {
                                let day = history.usage(on: date)
                                RoundedRectangle(cornerRadius: 2.5)
                                    .fill(color(Heatmap.level(day?.total ?? 0, among: used)))
                                    .frame(width: cell, height: cell)
                                    .help(tooltip(date, day))
                            } else {
                                Color.clear.frame(width: cell, height: cell)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { width = proxy.size.width }
                .onChange(of: proxy.size.width) { _, new in width = new }
        })
    }

    // MARK: Days

    /// The days the strip shows, oldest first: the whole month for This Month, days to come included.
    private var stripDays: [Date] {
        let today = self.today
        switch range {
        case .thisMonth:
            let start = calendar.dateInterval(of: .month, for: today)?.start ?? today
            let count = calendar.range(of: .day, in: .month, for: today)?.count ?? 30
            return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        case .last7Days:
            return (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        default:
            return (0..<30).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        }
    }

    private var dayStrip: some View {
        let days = stripDays, today = self.today
        let used = days.map { history.usage(on: $0)?.total ?? 0 }.filter { $0 > 0 }.sorted()
        let week = range == .last7Days
        return HStack(alignment: .top, spacing: week ? 10 : 4) {
            ForEach(days, id: \.self) { date in
                let day = history.usage(on: date)
                let future = date > today
                let first = date == days.first || calendar.component(.day, from: date) == 1
                VStack(spacing: 4) {
                    Text(week ? date.formatted(.dateTime.weekday(.abbreviated)) : first ? date.formatted(.dateTime.month(.abbreviated)) : " ")
                        .font(.system(size: TextLook.pt(10))).foregroundStyle(.secondary).fixedSize()
                    dayBlock(future ? nil : color(Heatmap.level(day?.total ?? 0, among: used)), week: week)
                        .help(future ? date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) + ": still to come" : tooltip(date, day))
                    Text(week ? date.formatted(.dateTime.month(.abbreviated).day()) : "\(calendar.component(.day, from: date))")
                        .font(.system(size: TextLook.pt(10))).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                    if week {
                        Text(day.map { $0.total > 0 ? compactTokens($0.total) : "—" } ?? "—")
                            .font(.sized(.caption)).monospacedDigit().fixedSize()
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    /// A day's block, filled with `fill`, or an outline for a day still to come (nil).
    @ViewBuilder private func dayBlock(_ fill: Color?, week: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: week ? 8 : 4)
        let block = Group {
            if let fill { shape.fill(fill) } else { shape.strokeBorder(Color.primary.opacity(0.1)) }
        }
        if week {
            block.frame(maxWidth: .infinity).frame(height: 64)
        } else {
            block.aspectRatio(1, contentMode: .fit).frame(maxWidth: .infinity)
        }
    }

    // MARK: Hours

    /// Today alone, or the last three days, oldest first.
    private var hourDays: [Date] {
        let count = range == .today ? 1 : 3
        return (0..<count).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
    }

    /// Some day in view has use but no hourly detail, because it was counted before hours were.
    private var missingHours: Bool {
        guard range == .last3Days || range == .today else { return false }
        return hourDays.contains { (history.usage(on: $0)?.total ?? 0) > 0 && history.usage(on: $0)?.hours.isEmpty == true }
    }

    private var hourRows: some View {
        let days = hourDays, today = self.today
        let currentHour = calendar.component(.hour, from: Date())
        let used = days.flatMap { history.usage(on: $0)?.hours ?? [] }.filter { $0 > 0 }.sorted()
        let height: CGFloat = range == .today ? 40 : 24
        let rowLabel: CGFloat = 84
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: gap) {
                Color.clear.frame(width: rowLabel, height: 10)
                ForEach(0..<24, id: \.self) { hour in
                    Text(hour % 3 == 0 ? hourName(hour, on: today) : "")
                        .font(.system(size: TextLook.pt(10))).foregroundStyle(.secondary).fixedSize()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            ForEach(days, id: \.self) { date in
                let day = history.usage(on: date)
                HStack(spacing: gap) {
                    Text(date == today ? "Today" : date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                        .font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(1)
                        .frame(width: rowLabel, alignment: .leading)
                    ForEach(0..<24, id: \.self) { hour in
                        let tokens = day.flatMap { $0.hours.isEmpty ? nil : $0.hours[hour] } ?? 0
                        let future = date == today && hour > currentHour
                        Group {
                            if future {
                                RoundedRectangle(cornerRadius: 3).strokeBorder(Color.primary.opacity(0.1))
                            } else {
                                RoundedRectangle(cornerRadius: 3).fill(color(Heatmap.level(tokens, among: used)))
                            }
                        }
                        .frame(maxWidth: .infinity).frame(height: height)
                        .help(hourTooltip(date, hour, tokens: tokens, day: day, future: future))
                    }
                }
            }
        }
    }

    /// "3 PM", in the user's clock style.
    private func hourName(_ hour: Int, on date: Date) -> String {
        (calendar.date(bySettingHour: hour, minute: 0, second: 0, of: date) ?? date).formatted(.dateTime.hour())
    }

    private func hourTooltip(_ date: Date, _ hour: Int, tokens: Int, day: DayUsage?, future: Bool) -> String {
        let label = date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) + ", " + hourName(hour, on: date)
        if future { return "\(label): still to come" }
        if let day, day.total > 0, day.hours.isEmpty { return "\(label): no hourly detail for this day" }
        return tokens > 0 ? "\(label): \(compactTokens(tokens)) tokens" : "\(label): no use"
    }

    /// 53 columns of 7 days, oldest first, ending with the current week; future days are nil.
    private var weeks: [[Date?]] {
        let today = calendar.startOfDay(for: Date())
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let start = calendar.date(byAdding: .weekOfYear, value: -52, to: thisWeek)!
        return (0..<53).map { week in
            (0..<7).map { day in
                let date = calendar.date(byAdding: .day, value: week * 7 + day, to: start)!
                return date > today ? nil : date
            }
        }
    }


    private func color(_ level: Int) -> Color {
        level == 0 ? Color.primary.opacity(0.07) : Tone.violet.opacity([0, 0.3, 0.5, 0.75, 1][level])
    }

    private func tooltip(_ date: Date, _ day: DayUsage?) -> String {
        let label = date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
        guard let day, day.total > 0 else { return "\(label): no use" }
        return "\(label): \(compactTokens(day.total)) tokens in \(day.requests) requests"
    }

    private var legend: some View {
        HStack(spacing: 4) {
            Text("Less").font(.sized(.caption2)).foregroundStyle(.secondary)
            ForEach(0..<5, id: \.self) { RoundedRectangle(cornerRadius: 2).fill(color($0)).frame(width: 10, height: 10) }
            Text("More").font(.sized(.caption2)).foregroundStyle(.secondary)
        }
    }

    private var weekdayLabels: some View {
        VStack(alignment: .leading, spacing: gap) {
            // Mon, Wed and Fri, as on GitHub, wherever the week starts in this locale.
            ForEach(0..<7, id: \.self) { row in
                let weekday = (calendar.firstWeekday - 1 + row) % 7   // 0 is Sunday
                Text([1, 3, 5].contains(weekday) ? calendar.shortWeekdaySymbols[weekday] : "")
                    .font(.system(size: TextLook.pt(9))).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                    .frame(width: labelWidth, height: cell, alignment: .leading)
            }
        }
    }

    private func monthLabels(_ weeks: [[Date?]]) -> some View {
        HStack(spacing: gap) {
            Color.clear.frame(width: labelWidth, height: 10)
            ForEach(weeks.indices, id: \.self) { index in
                let first = weeks[index].compactMap { $0 }.first
                // A month's name sits over its first week; none in the last two columns, where it would be cut off.
                let starts = index < weeks.count - 2 && (first.map { calendar.component(.day, from: $0) <= 7 } ?? false)
                Text(starts ? first!.formatted(.dateTime.month(.abbreviated)) : "")
                    .font(.system(size: TextLook.pt(9))).foregroundStyle(.secondary).fixedSize().frame(width: cell, alignment: .leading)
            }
        }
    }
}

private struct Breakdown: View {
    let title: String
    let symbol: String
    let items: [String: Int]

    var body: some View {
        let ordered = items.filter { $0.value > 0 }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        let sorted: [(key: String, value: Int)] = ordered.count <= 6 ? ordered.map { ($0.key, $0.value) }
            : ordered.prefix(5).map { ($0.key, $0.value) } + [("\(ordered.count - 5) others", ordered.dropFirst(5).reduce(0) { $0 + $1.value })]
        let top = max(1, sorted.map(\.value).max() ?? 1)
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol).font(.sized(.headline))
            if sorted.isEmpty {
                Text("Nothing yet.").font(.sized(.callout)).foregroundStyle(.secondary)
            }
            ForEach(sorted, id: \.key) { name, tokens in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(name).font(.sized(.callout)).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(compactTokens(tokens)).font(.sized(.callout)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    GeometryReader { proxy in
                        Capsule().fill(Color.accentColor.opacity(0.55))
                            .frame(width: max(4, proxy.size.width * CGFloat(tokens) / CGFloat(top)), height: 4)
                    }.frame(height: 4)
                }
            }
        }
    }
}
