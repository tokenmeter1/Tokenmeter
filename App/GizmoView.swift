import SwiftUI

/// Gizmo's colours: a star of each kind, and the hero card's night-blue.
enum GizmoColors {
    static let blue = Color(red: 0.29, green: 0.64, blue: 1.0)
    static let purple = Color(red: 0.65, green: 0.55, blue: 0.98)
    static let gold = Color(red: 0.96, green: 0.77, blue: 0.26)
    static let orange = Color(red: 0.94, green: 0.53, blue: 0.24)
    static let night = Color(red: 0.10, green: 0.11, blue: 0.18)
}

extension GizmoMood {
    var color: Color {
        switch self {
        case .asleep, .bored: return .secondary
        // The state colours, as the Machine Room draws them: the mood sits on Gizmo's dark banner.
        case .content: return RoomColors.green
        case .busy: return RoomColors.violet
        case .concerned: return RoomColors.amber
        case .overwhelmed: return RoomColors.red
        }
    }
}

/// The Gizmo page: today's stars, level, streak and achievements, with Gizmo's commentary.
struct GizmoView: View {
    @ObservedObject private var gizmo = GizmoStore.shared
    @ObservedObject private var usage = UsageStore.shared

    var body: some View {
        let ledger = gizmo.ledger, today = gizmo.today, rewards = gizmo.todayRewards
        let mood = GizmoMood(today: today.total, typical: gizmo.typicalDay)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                hero(ledger, mood: mood)
                if !gizmo.newAwards.isEmpty { newAwardsCard(gizmo.newAwards) }
                tiles(ledger, today: today, rewards: rewards)
                levelBar(ledger)
                if let board = gizmo.board { missionsCard(board).card() }
                HStack(alignment: .top, spacing: 14) {
                    streakCard(ledger).frame(maxWidth: .infinity, alignment: .topLeading).card()
                    achievementsCard(ledger).frame(maxWidth: .infinity, alignment: .topLeading).card()
                }
                announcement(today: today, ledger: ledger).card()
                if !gizmo.specialties.isEmpty { specialtiesCard(gizmo.specialties).card() }
                if let battle = gizmo.battle { battleCard(battle).card() }
                GizmoWardrobe().card()
                DrillsCard().card()
            }
            .frame(maxWidth: Metrics.column, alignment: .leading)
            .padding(.horizontal, Metrics.gutter)
            .padding(.top, 28)
            .padding(.bottom, 48)
            .frame(maxWidth: .infinity)
        }
        .onAppear { gizmo.pageOpened() }
        .onDisappear { gizmo.pageClosed() }
    }

    // MARK: Hero

    private func hero(_ ledger: GizmoLedger, mood: GizmoMood) -> some View {
        HStack(alignment: .center, spacing: 24) {
            GizmoAvatar(stage: ledger.stage, mood: mood, accessories: gizmo.outfit, reaction: gizmo.state.speech?.at)
                .frame(width: 120, height: 120)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("GIZMO").font(.system(size: TextLook.pt(28), weight: .heavy)).tracking(1)
                    Text(heroDetail(ledger)).font(.sized(.callout)).foregroundStyle(.white.opacity(0.7))
                    if !DrillMode.shared.active { ShareButton(kind: "gizmo") }
                }
                Text("“\(gizmo.state.speech?.text ?? mood.line)”").font(.sized(.title3)).foregroundStyle(.white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Chip(text: (gizmo.state.speech?.mode ?? gizmo.mode).title, color: GizmoColors.purple)
                    Chip(text: mood.rawValue, color: mood == .bored ? Color.white.opacity(0.7) : mood.color)
                    Chip(text: "\(ledger.blue + ledger.purple) stars lifetime", color: GizmoColors.gold)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 28).padding(.vertical, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(GizmoColors.night))
    }

    private func heroDetail(_ ledger: GizmoLedger) -> String {
        var parts = ["Stage \(ledger.stage + 1) of \(GizmoLevels.stages.count)", ledger.stageName]
        if let accessory = gizmo.outfit.last { parts.append("wearing the \(accessory.rawValue)") }
        return parts.joined(separator: " · ")
    }

    // MARK: Specialties

    /// Titles for working well, beside the stars for working much.
    private func specialtiesCard(_ specialties: [GizmoSpecialtyProgress]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Specialties")
            Text(GizmoSpecialtyText.note).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(specialties) { progress in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(progress.title ?? progress.specialty.titles[0]).font(.sized(.callout).weight(.semibold))
                            .foregroundStyle(progress.tier > 0 ? Color.primary : Color.secondary)
                        HStack(spacing: 3) {
                            ForEach(0..<3, id: \.self) { index in
                                Circle().fill(index < progress.tier ? GizmoColors.gold : Color.primary.opacity(0.15)).frame(width: 7, height: 7)
                            }
                        }
                        Spacer(minLength: 0)
                        Text(GizmoSpecialtyText.today(progress)).font(.sized(.caption2)).foregroundStyle(.secondary)
                    }
                    Text(progress.specialty.rule + ".").font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    ProgressView(value: progress.fraction).tint(.green)
                    Text(GizmoSpecialtyText.detail(progress)).font(.sized(.caption)).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Machine Cup

    /// This machine against the connected ones, a week at a time.
    private func battleCard(_ battle: BattleCard) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionHeader(title: "Machine Cup")
                Spacer(minLength: 0)
                Text(battle.headline).font(.sized(.callout).weight(.semibold)).foregroundStyle(GizmoColors.gold)
                if !battle.machines.isEmpty, !DrillMode.shared.active { ShareButton(kind: "cup") }
            }
            if !battle.waiting.isEmpty {
                Text(battle.waiting).font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !battle.machines.isEmpty {
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    ForEach(Array(battle.machines.enumerated()), id: \.offset) { _, name in
                        Text(name).font(.sized(.caption).weight(.semibold)).lineLimit(1).frame(width: 110, alignment: .trailing)
                    }
                }
            }
            ForEach(Array(battle.rounds.enumerated()), id: \.offset) { _, round in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(round.title).font(.sized(.callout).weight(.semibold)).lineLimit(1)
                        Spacer(minLength: 0)
                        ForEach(Array(round.values.enumerated()), id: \.offset) { index, value in
                            Text((index == round.winner ? "★ " : "") + value)
                                .font(.sized(.callout).weight(index == round.winner ? .semibold : .regular))
                                .foregroundStyle(index == round.winner ? GizmoColors.gold : Color.secondary)
                                .frame(width: 110, alignment: .trailing)
                        }
                    }
                    Text(round.rule + (round.note.isEmpty ? "" : ". " + round.note) + ".").font(.sized(.caption)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            let past = [battle.lastWeek, battle.cups].filter { !$0.isEmpty }.joined(separator: "  ·  ")
            if !past.isEmpty { Text(past).font(.sized(.caption)) }
            Text(battle.note).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: New since last visit

    private func newAwardsCard(_ awards: [GizmoAward]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: gizmo.state.backfilledAt.map { Date().timeIntervalSince($0) < 3600 } == true
                          ? "I’ve been keeping score while you were away" : "New since your last visit") {
                Button("Nice") { gizmo.markAllSeen() }
            }
            ForEach(awards.prefix(8)) { award in AwardRow(award: award, isNew: true) }
            if awards.count > 8 {
                Text("And \(awards.count - 8) more.").font(.sized(.caption)).foregroundStyle(.secondary)
            }
        }.card()
    }

    // MARK: Today

    private func tiles(_ ledger: GizmoLedger, today: DayUsage, rewards: GizmoLedger.Day) -> some View {
        let economy = ledger.economy
        return HStack(spacing: 12) {
            StarTile(title: "INPUT TODAY", value: today.prompt.formatted(), color: GizmoColors.blue,
                     detail: "\(rewards.blue) blue \(rewards.blue == 1 ? "star" : "stars") · 1 per \(compactTokens(economy.inputUnit))")
            StarTile(title: "OUTPUT TODAY", value: today.output.formatted(), color: GizmoColors.purple,
                     detail: "\(rewards.purple) purple \(rewards.purple == 1 ? "star" : "stars") · 1 per \(compactTokens(economy.outputUnit))")
            StarTile(title: "GOLD TODAY", value: (rewards.gold + gizmo.missionGoldToday).formatted(), color: GizmoColors.gold,
                     detail: rewards.capped ? "Star mint slowed for today"
                        : gizmo.missionGoldToday > 0 ? "\(rewards.gold) from stars, \(gizmo.missionGoldToday) from missions"
                        : "1 for every \(GizmoEconomy.starsPerGold) stars")
            StarTile(title: "LIFETIME", value: compactTokens(ledger.lifetime), color: nil,
                     detail: "\((ledger.gold + gizmo.missionGold + gizmo.specialtyGold).formatted()) gold · \(ledger.trophies) \(ledger.trophies == 1 ? "trophy" : "trophies")")
        }
    }

    // MARK: Level

    private func levelBar(_ ledger: GizmoLedger) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(ledger.nextLevel.map { "Next level: \($0.name)" } ?? "Top level: \(ledger.levelName)").font(.sized(.headline))
                Spacer()
                if let next = ledger.nextLevel, let end = ledger.levelEnd {
                    Text("Level \(ledger.level) · \(compactTokens(ledger.lifetime)) of \(compactTokens(end)) · "
                         + next.reward)
                        .font(.sized(.caption)).foregroundStyle(.secondary)
                }
            }
            HStack {
                Text("Level progress").foregroundStyle(.secondary)
                Spacer()
                Text("\(Int((ledger.levelProgress * 100).rounded(.down)))%").monospacedDigit()
            }.font(.sized(.callout))
            ProgressView(value: ledger.levelProgress).tint(GizmoColors.purple)
        }
    }

    // MARK: Missions

    private func missionsCard(_ board: GizmoBoard) -> some View {
        let inputs = gizmo.missionInputs
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        let left = max(0, Int(tomorrow.timeIntervalSinceNow / 60))
        return VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "Today’s missions",
                          detail: "\(board.done) of \(board.missions.count) done · new board in \(left / 60)h \(left % 60)m")
            ForEach(board.missions) { mission in
                let done = mission.completedAt != nil
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(mission.title).font(.sized(.body).weight(.semibold))
                                if mission.tier == .stretch {
                                    Text("STRETCH").font(.sized(.caption2).weight(.bold)).foregroundStyle(GizmoColors.orange)
                                }
                            }
                            Text(done ? mission.goal : "\(mission.goal) · \(mission.status(inputs))")
                                .font(.sized(.caption)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if done {
                            Badge(text: "Done · +\(mission.gold) gold", color: .green)
                        } else {
                            Badge(text: "\(Int(mission.fraction(inputs) * 100))% · +\(mission.gold) gold")
                        }
                    }
                    ProgressView(value: done ? 1 : mission.fraction(inputs)).tint(done ? .green : GizmoColors.purple)
                }
            }
            Divider()
            HStack {
                Text("Clear the board").foregroundStyle(.secondary)
                Spacer()
                Text(board.clearedAt == nil ? "+\(GizmoBoard.clearBonus) bonus gold" : "Cleared · +\(GizmoBoard.clearBonus) gold")
                    .foregroundStyle(GizmoColors.gold).fontWeight(.semibold)
            }.font(.sized(.callout))
            HStack {
                Text("This week: \(GizmoWeekly.title.lowercased())").foregroundStyle(.secondary)
                Spacer()
                Text(gizmo.weeklyDone ? "Done · +\(GizmoWeekly.gold) gold"
                     : "\(min(gizmo.weeklyActiveDays, GizmoWeekly.target)) of \(GizmoWeekly.target) · +\(GizmoWeekly.gold) gold")
                    .monospacedDigit()
            }.font(.sized(.callout))
        }
    }

    // MARK: Streak

    private func streakCard(_ ledger: GizmoLedger) -> some View {
        let calendar = Calendar.current, start = calendar.startOfDay(for: Date())
        let week: [Date] = (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: start) }
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: ledger.currentStreak == 1 ? "1-day streak" : "\(ledger.currentStreak)-day streak",
                          detail: ledger.nextStreakBadge.map { "\($0 - ledger.currentStreak) to the \($0)-day badge" } ?? "Every streak badge earned")
            HStack(spacing: 6) {
                ForEach(week, id: \.self) { day in
                    let key = UsageStore.dayFormat.string(from: day)
                    let active = ledger.days[key]?.active == true, isToday = day == start
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(active ? (isToday ? GizmoColors.gold : GizmoColors.purple) : Color.primary.opacity(0.08))
                            .frame(height: 28)
                        Text(isToday ? "Today" : day.formatted(.dateTime.weekday(.narrow)))
                            .font(.sized(.caption2)).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity)
                }
            }
            Text("Longest: \(ledger.longestStreak) days. A day counts once it earns a star.")
                .font(.sized(.caption)).foregroundStyle(.secondary)
        }
    }

    // MARK: Achievements

    private func achievementsCard(_ ledger: GizmoLedger) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Recent achievements")
            if ledger.awards.isEmpty {
                Text("Nothing yet. The first level comes at \(compactTokens(ledger.economy.lifetimeUnit)) lifetime tokens.")
                    .font(.sized(.callout)).foregroundStyle(.secondary)
            }
            ForEach(ledger.awards.prefix(4)) { award in
                AwardRow(award: award, isNew: !gizmo.state.seen.contains(award.id))
            }
            if let next = ledger.nextLevel, let end = ledger.levelEnd {
                LockedRow(symbol: next.evolution == nil ? "gift" : "sparkles",
                          title: next.lockedTitle,
                          detail: "At \(compactTokens(end)) lifetime tokens")
            }
            if let badge = ledger.nextStreakBadge {
                LockedRow(symbol: "flame", title: "\(badge)-day streak", detail: "\(badge - ledger.currentStreak) more days in a row")
            }
        }
    }

    // MARK: Announcement

    private func announcement(today: DayUsage, ledger: GizmoLedger) -> some View {
        let text = gizmo.announcement
        return VStack(alignment: .leading, spacing: 8) {
            Label("GIZMO ANNOUNCEMENT", systemImage: "megaphone.fill").font(.sized(.headline).weight(.heavy))
                .foregroundStyle(GizmoColors.orange)
            Text("“\(text)”").font(.sized(.body)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Pieces

private struct Chip: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.sized(.callout).weight(.semibold)).foregroundStyle(color)
            .padding(.horizontal, 12).padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(0.18)))
    }
}

private struct StarTile: View {
    let title: String, value: String
    let color: Color?
    let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.sized(.caption).weight(.semibold)).tracking(0.6).foregroundStyle(.secondary)
            Text(value).font(.system(size: TextLook.pt(26), weight: .heavy, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
            HStack(spacing: 5) {
                if let color { Image(systemName: "star.fill").foregroundStyle(color) }
                Text(detail).foregroundStyle(.secondary).lineLimit(2)
            }.font(.sized(.caption))
        }.card(padding: 16)
    }
}

private struct AwardRow: View {
    let award: GizmoAward
    let isNew: Bool
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: award.symbol).foregroundStyle(color).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(award.title)
                Text(detail).font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            if isNew { Badge(text: "New", color: GizmoColors.gold) } else { Badge(text: "Unlocked", color: .green) }
        }
    }

    private var color: Color {
        switch award.kind {
        case .trophy: return GizmoColors.gold
        case .streak: return GizmoColors.orange
        case .level: return GizmoColors.purple
        case .evolution: return GizmoColors.blue
        }
    }

    private var detail: String {
        let date = UsageStore.dayFormat.date(from: award.day)?.formatted(date: .abbreviated, time: .omitted) ?? award.day
        return "\(award.detail) · \(date)"
    }
}

private struct LockedRow: View {
    let symbol: String, title: String, detail: String
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.secondary)
                Text(detail).font(.sized(.caption)).foregroundStyle(.tertiary)
            }
            Spacer()
            Badge(text: "Locked")
        }
    }
}

// MARK: - Settings

/// "Gizmo on Pages": how often Gizmo speaks up in the corner of the pages, and what was muted.
struct GizmoPresenceSettings: View {
    @ObservedObject var gizmo: GizmoStore

    var body: some View {
        let guide = gizmo.state.guide
        Section {
            Picker("Gizmo on Pages", selection: Binding(get: { guide.presence }, set: { gizmo.setPresence($0) })) {
                ForEach(GizmoPresence.allCases) { Text($0.title).tag($0) }
            }
            .accessibilityIdentifier("figure:settings.gizmoPresence")
            Text(guide.presence.detail).font(.sized(.caption)).foregroundStyle(.secondary)
            // The Tour Guide title, earned by having figures explained.
            if gizmo.tourGuide {
                Text("\(GizmoGuide.tourGuide) · \(GizmoAccessory.laserPointer.rawValue) unlocked")
                    .font(.sized(.caption).weight(.semibold)).foregroundStyle(RoomColors.violet)
            } else {
                Text("Have \(GizmoGuide.tourGuideFigures) figures explained (press ?, or take a page's tour) to earn the Tour Guide title and the Laser Pointer: \(guide.explained.count) so far.")
                    .font(.sized(.caption)).foregroundStyle(.secondary)
            }
            Toggle("Ask Gizmo: answer questions about a page with a model on this Mac's servers",
                   isOn: Binding(get: { guide.ask }, set: { gizmo.guide("ask", $0 ? "on" : "off") }))
            if !muted(guide).isEmpty {
                HStack {
                    Text(muted(guide)).font(.sized(.callout))
                    Spacer()
                    Button("Unmute All") {
                        gizmo.guide("unmuteAll")
                        gizmo.guide("unsnooze")
                    }
                }
            }
        } header: {
            Text("Gizmo on Pages")
        } footer: {
            Text(Self.footer)
        }
    }

    static let footer = "Gizmo stands in the corner of every page except the Machine Room and his own, wearing what you picked in his wardrobe. Press ? on any page, or choose Explain This Page in the command palette, and he explains whatever the pointer rests on. The level, muted pages and tours taken sync with your other machines like the humor does."

    private func muted(_ guide: GizmoGuideState) -> String {
        var parts: [String] = []
        if !guide.mutedPages.isEmpty { parts.append("Not on " + guide.mutedPages.sorted().map(GizmoGuide.title).joined(separator: ", ")) }
        let kinds = guide.mutedKinds.values.filter { $0 > Date() }.count
        if kinds > 0 { parts.append("\(kinds) \(kinds == 1 ? "kind" : "kinds") of note quiet for a week") }
        if guide.snoozed(Date()) { parts.append("quiet until tomorrow") }
        return parts.joined(separator: " · ")
    }
}

struct GizmoSettings: View {
    @ObservedObject private var gizmo = GizmoStore.shared
    @State private var confirmingReset = false

    var body: some View {
        let economy = gizmo.state.economy
        Form {
            Section {
                Picker("Star Economy", selection: Binding(get: { economy.preset }, set: { gizmo.setPreset($0) })) {
                    ForEach(GizmoEconomy.Preset.allCases) { Text($0.title).tag($0) }
                }
                LabeledContent("Blue Star", value: "every \(compactTokens(economy.inputUnit)) input tokens")
                LabeledContent("Purple Star", value: "every \(compactTokens(economy.outputUnit)) output tokens")
                LabeledContent("Gold Star", value: "every \(GizmoEconomy.starsPerGold) stars")
                LabeledContent("First Level", value: "\(compactTokens(economy.lifetimeUnit)) lifetime tokens")
                if economy.preset == .auto {
                    HStack {
                        Text(economy.calibratedAt.map { "Set from your history on \($0.formatted(date: .abbreviated, time: .omitted))." }
                             ?? "Using Regular until there are \(GizmoEconomy.daysToCalibrate) active days of history.")
                            .font(.sized(.caption)).foregroundStyle(.secondary)
                        Spacer()
                        Button("Recalibrate") { gizmo.recalibrate() }
                    }
                }
            } header: {
                Text("Rewards")
            } footer: {
                Text("Auto sets the prices so a typical day earns about \(GizmoEconomy.starsPerTypicalDay) blue and \(GizmoEconomy.starsPerTypicalDay) purple stars, then keeps them, so busier days earn more. After \(GizmoEconomy.dailySoftCap) stars in a day, stars come at a quarter of the rate. Changing this recounts every reward from your history.")
            }
            .id("gizmo")
            Section {
                Picker("Humor", selection: Binding(get: { gizmo.state.humor }, set: { gizmo.setHumor($0) })) {
                    ForEach(GizmoPersonality.HumorSetting.allCases) { Text($0.title).tag($0) }
                }
            } header: {
                Text("Personality")
            } footer: {
                Text("Rotate daily switches between Sarcastic, Wholesome, Unhinged and Corporate parody each day. Gizmo doesn’t repeat any of the last \(GizmoPersonality.memory) lines it said.")
            }
            .id("humor")
            GizmoPresenceSettings(gizmo: gizmo)
                .id("gizmoPresence")
            Section {
                Toggle("Notify Me of Trophies, Levels and Evolutions", isOn: Binding(get: { gizmo.state.notify }, set: { gizmo.setNotify($0) }))
            } footer: {
                Text("Off by default, so only the rare moments interrupt you. Connected machines that share their usage history show one Gizmo: rewards count all their tokens together, and the economy, humor and outfit last chosen on any of them apply to all. Notifications stay on each machine.")
            }
            .id("gizmoNotify")
            let sync = gizmo.syncStatus
            if !sync.isEmpty {
                Section {
                    ForEach(sync, id: \.self) { Text($0).font(.sized(.callout)) }
                } header: {
                    Text("Other Machines")
                }
            }
            Section {
                Button("Reset Gizmo…", role: .destructive) { confirmingReset = true }
            } footer: {
                Text("Forgets which rewards you’ve seen and recounts them from your usage history, as on first launch. Accessories you’ve unlocked stay, and your usage isn’t touched.")
            }
            .id("gizmoReset")
        }
        .formStyle(.grouped).scrollContentBackground(.hidden)
        .modifier(RevealsSettingsPart(.gizmo))
        .confirmationDialog("Reset Gizmo?", isPresented: $confirmingReset) {
            Button("Reset", role: .destructive) { gizmo.reset() }
        } message: {
            Text("Rewards are recounted from your usage history and the economy is set again.")
        }
    }
}
