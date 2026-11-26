import Foundation
#if canImport(Combine)
import Combine
#endif
#if canImport(UserNotifications)
import UserNotifications
#endif

/// Something Gizmo said, and why.
struct GizmoSpeech: Codable, Equatable {
    var text: String
    var trigger: GizmoPersonality.Trigger
    var mode: GizmoPersonality.HumorMode
    var at: Date
    /// Seen on the Gizmo page; a reaction already seen gives way to small talk the next time the page opens.
    var shown = false

    var expired: Bool { Date().timeIntervalSince(at) > trigger.lifetime }
}

/// What Gizmo remembers that can't be worked out from the usage history. Earned rewards aren't here: they are
/// recalculated from usage.json (see `GizmoLedger`).
struct GizmoState: Codable, Equatable {
    var economy = GizmoEconomy()
    /// Awards already shown; the rest show as new on the Gizmo page.
    var seen: Set<String> = []
    /// When Gizmo first filled in rewards from the existing history.
    var backfilledAt: Date?
    var humor = GizmoPersonality.HumorSetting.rotate
    /// Ids of the lines said lately, newest last, so Gizmo doesn't repeat itself.
    var recentLines: [String] = []
    var speech: GizmoSpeech?
    /// Sizes of recent requests, to tell what counts as a spike for this Mac.
    var promptSizes: [Int] = []
    var outputSizes: [Int] = []
    var lastActivity: Date?
    /// The streak before today, to notice when it breaks.
    var lastStreak = 0
    /// "yyyy-MM-dd" of the last day Gizmo remarked on each once-a-day thing.
    var notedStarDay: String?
    var notedCapDay: String?
    var notedLateNight: String?
    /// Each day's mission board, keyed "yyyy-MM-dd"; the last 90 days are kept.
    var boards: [String: GizmoBoard] = [:]
    /// Weeks whose weekly mission was finished, keyed "2026-W45".
    var weeksDone: [String: Date] = [:]
    /// What Gizmo wears in each slot, by slot: an accessory's name, or "none". A slot left out wears the newest one.
    var outfit: [String: String] = [:]
    /// Post a notification for trophies, levels and evolutions. This machine's alone: never synced.
    var notify = false
    /// When the economy, humor and outfit were last chosen by hand, here or on a connected machine, so the
    /// latest choice wins everywhere (see `GizmoShare`).
    var changed: [String: Date] = [:]
    /// Accessories ever unlocked, here or on a connected machine. They stay unlocked when the economy is repriced
    /// or a machine's history goes, so an accessory once earned is never taken away.
    var kept: Set<String> = []
    /// Gizmo's incident drills solved, by drill id: the case file (see `DrillCase`).
    var cases: [String: DrillCase] = [:]
    /// Gizmo as a guide on the pages: how often he speaks up, what was muted, what he said lately.
    var guide = GizmoGuideState()

    static let sizesKept = 200
    static let boardsKept = 90

    init() {}

    // Tolerates missing fields, so a file from an older or newer version still loads.
    private enum CodingKeys: String, CodingKey {
        case economy, seen, backfilledAt, humor, recentLines, speech, promptSizes, outputSizes, lastActivity, lastStreak
        case notedStarDay, notedCapDay, notedLateNight, boards, weeksDone, outfit, notify, changed, kept, cases, guide
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        economy = (try? c.decodeIfPresent(GizmoEconomy.self, forKey: .economy)) ?? GizmoEconomy()
        seen = (try? c.decodeIfPresent(Set<String>.self, forKey: .seen)) ?? []
        backfilledAt = try? c.decodeIfPresent(Date.self, forKey: .backfilledAt)
        humor = (try? c.decodeIfPresent(GizmoPersonality.HumorSetting.self, forKey: .humor)) ?? .rotate
        recentLines = (try? c.decodeIfPresent([String].self, forKey: .recentLines)) ?? []
        speech = try? c.decodeIfPresent(GizmoSpeech.self, forKey: .speech)
        promptSizes = (try? c.decodeIfPresent([Int].self, forKey: .promptSizes)) ?? []
        outputSizes = (try? c.decodeIfPresent([Int].self, forKey: .outputSizes)) ?? []
        lastActivity = try? c.decodeIfPresent(Date.self, forKey: .lastActivity)
        lastStreak = (try? c.decodeIfPresent(Int.self, forKey: .lastStreak)) ?? 0
        notedStarDay = try? c.decodeIfPresent(String.self, forKey: .notedStarDay)
        notedCapDay = try? c.decodeIfPresent(String.self, forKey: .notedCapDay)
        notedLateNight = try? c.decodeIfPresent(String.self, forKey: .notedLateNight)
        boards = (try? c.decodeIfPresent([String: GizmoBoard].self, forKey: .boards)) ?? [:]
        weeksDone = (try? c.decodeIfPresent([String: Date].self, forKey: .weeksDone)) ?? [:]
        outfit = (try? c.decodeIfPresent([String: String].self, forKey: .outfit)) ?? [:]
        notify = (try? c.decodeIfPresent(Bool.self, forKey: .notify)) ?? false
        changed = (try? c.decodeIfPresent([String: Date].self, forKey: .changed)) ?? [:]
        kept = (try? c.decodeIfPresent(Set<String>.self, forKey: .kept)) ?? []
        cases = (try? c.decodeIfPresent([String: DrillCase].self, forKey: .cases)) ?? [:]
        guide = (try? c.decodeIfPresent(GizmoGuideState.self, forKey: .guide)) ?? GizmoGuideState()
    }
}

/// Gizmo's rewards and voice, kept current as requests are counted.
@MainActor
final class GizmoStore: ObservableObject {
    typealias Trigger = GizmoPersonality.Trigger

    static let shared = GizmoStore()

    @Published private(set) var state = GizmoState()
    @Published private(set) var ledger = GizmoLedger()
    /// The median day of the last two weeks, for Gizmo's mood.
    @Published private(set) var typicalDay = 0
    /// The bottom card's line, picked each time the page opens.
    @Published private(set) var announcement = ""
    /// The efficiency specialties, counted from the histories of every connected machine.
    @Published private(set) var specialties: [GizmoSpecialtyProgress] = []
    /// The Machine Cup card; nil with no other machine connected.
    @Published private(set) var battle: BattleCard?
    private var battleAt = Date.distantPast

    /// On first launch, everything earned before Gizmo existed is marked seen except this many of the biggest
    /// awards, which Gizmo presents as a catch-up.
    static let catchUpCount = 5
    /// A request this many times the usual size, and at least a star's worth, is a spike.
    static let spikeFactor = 5
    /// Requests seen before Gizmo trusts what "usual" means.
    static let spikeSample = 20
    /// Away this long, and Gizmo notices you're back.
    static let gap: TimeInterval = 4 * 3600
    /// Quiet this long while the app runs, and Gizmo wonders where you went.
    static let quiet: TimeInterval = 2 * 3600

    private static var url: URL { AppPaths.support.appendingPathComponent("gizmo.json") }
    private var watching: Set<AnyCancellable> = []
    private var pageVisible = false
    private let launched = Date()
    #if canImport(Darwin)
    private var idleTimer: Timer?
    #else
    private var idleTask: Task<Void, Never>?
    #endif

    private init() {
        if let data = try? Data(contentsOf: Self.url) {
            if let saved = try? JSONDecoder().decode(GizmoState.self, from: data) {
                state = saved
            } else {
                // Unreadable: set it aside rather than overwrite it.
                let backup = Self.url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: Self.url, to: backup)
            }
        }
        // Shown from the background service, which earns and notifies: the app keeps what was saved last.
        if ServiceLink.isClient { return }
        let usage = UsageStore.shared
        if state.backfilledAt == nil { backfill(history) } else { refresh(history, react: false) }
        // Days first, so the ledger is current when the request's own reactions are worked out.
        usage.$days.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self else { return }
            self.refresh(self.history, react: true)
        }.store(in: &watching)
        usage.counted.receive(on: RunLoop.main).sink { [weak self] event in self?.handle(event) }.store(in: &watching)
        // Another machine's history (and its Gizmo) came in.
        FleetStore.shared.$historyVersion.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            self?.historiesChanged()
        }.store(in: &watching)
        #if canImport(Darwin)
        idleTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkQuiet() }
        }
        #else
        // The Linux service has no run loop for a timer to fire on.
        idleTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 600_000_000_000)
                self?.checkQuiet()
            }
        }
        #endif
    }

    /// Every connected machine's use that shares its history, with nothing counted twice, or this machine's alone
    /// when none does. Gizmo earns from all of it, so every machine shows the same Gizmo.
    var history: [String: DayUsage] {
        let fleet = FleetStore.shared
        return fleet.histories.isEmpty ? UsageStore.shared.days : fleet.usage(.all).days
    }

    /// Today's use, on every machine.
    var today: DayUsage { history[todayKey] ?? DayUsage() }
    var todayRewards: GizmoLedger.Day { ledger.days[todayKey] ?? GizmoLedger.Day() }
    var mode: GizmoPersonality.HumorMode { state.humor.mode() }
    private var todayKey: String { UsageStore.dayFormat.string(from: Date()) }

    /// What Gizmo is wearing.
    var outfit: [GizmoAccessory] { GizmoAccessory.outfit(unlocked: unlockedAccessories, choices: state.outfit) }

    /// What levels have unlocked, then what specialties have, then any earned before and kept (see `GizmoState.kept`).
    var unlockedAccessories: [String] {
        let earned = earnedAccessories
        return earned + GizmoAccessory.allCases.map(\.rawValue).filter { state.kept.contains($0) && !earned.contains($0) }
    }

    /// What the current rewards unlock.
    private var earnedAccessories: [String] {
        ledger.accessories + specialties.filter { $0.tier >= GizmoSpecialty.accessoryTier }.map(\.specialty.accessory.rawValue)
    }

    /// Keeps what is unlocked now, and what the levels already seen had unlocked: a level seen on any machine
    /// ("level-6") was earned, even if the economy has since been repriced past it.
    private func keepUnlocks() {
        var kept = state.kept.union(earnedAccessories)
        let seenLevel = state.seen.compactMap { $0.hasPrefix("level-") ? Int($0.dropFirst(6)) : nil }.max() ?? 0
        kept.formUnion(GizmoLevels.levels.prefix(min(seenLevel, GizmoLevels.levels.count)).compactMap(\.accessory))
        guard kept != state.kept else { return }
        state.kept = kept
        save()
    }
    /// Gold from specialty titles.
    var specialtyGold: Int { specialties.map(\.gold).reduce(0, +) }

    /// One of the incident drills solved (the right verdict): into the case file, and once every drill is solved
    /// with the evidence pinned, the Investigator's Magnifying Glass, kept for good.
    func solveDrill(_ id: String, seconds: Double, pinned: Bool) {
        guard Drills.pack(id) != nil, seconds.isFinite, seconds >= 0 else { return }
        if forwarded("drill", ["id": id, "seconds": seconds, "pinned": pinned] as [String: Any]) { return }
        state.cases[id] = Drills.better(state.cases[id], DrillCase(solvedAt: Date(), seconds: seconds, pinned: pinned))
        if Drills.isInvestigator(state.cases) { state.kept.insert(GizmoAccessory.magnifyingGlass.rawValue) }
        save()
    }

    /// Whether every drill has been solved with the evidence pinned: the Investigator title.
    var investigator: Bool { Drills.isInvestigator(state.cases) }

    /// Wears `accessory`, taking off whatever was in its slot; or takes it off if it's already worn.
    func toggle(_ accessory: GizmoAccessory) {
        if forwarded("wear", accessory.rawValue) { return }
        state.outfit[accessory.slot.rawValue] = outfit.contains(accessory) ? "none" : accessory.rawValue
        state.changed["outfit"] = Date()
        save()
    }

    /// Notifications for trophies, levels and evolutions, asking macOS for permission the first time.
    func setNotify(_ on: Bool) {
        if !forwarded("notify", on) {
            state.notify = on
            save()
        }
        #if canImport(UserNotifications) && !TOKENMETER_SERVICE
        if on { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
        #endif
    }

    /// Today's missions, drawn the first time they're needed each day.
    var board: GizmoBoard? { state.boards[todayKey] }
    var weeklyDone: Bool { state.weeksDone[GizmoWeekly.key()] != nil }
    var weeklyActiveDays: Int { GizmoWeekly.activeDays(ledger) }
    /// Gold from missions today, and in all.
    var missionGoldToday: Int { (board?.gold ?? 0) + (state.weeksDone[GizmoWeekly.key()].map { UsageStore.dayFormat.string(from: $0) == todayKey ? GizmoWeekly.gold : 0 } ?? 0) }
    var missionGold: Int { state.boards.values.map(\.gold).reduce(0, +) + state.weeksDone.count * GizmoWeekly.gold }

    var missionInputs: GizmoMissionInputs {
        let today = self.today, active = todayRewards.active, target = 3
        let servers = Self.serversUsed(on: todayKey)
        return GizmoMissionInputs(today: today, starStreak: active ? ledger.currentStreak : min(ledger.currentStreak, target - 1),
                                  serversToday: servers)
    }

    /// Awards not shown yet, biggest first.
    var newAwards: [GizmoAward] {
        ledger.awards.filter { !state.seen.contains($0.id) }.sorted { ($0.kind.rawValue, $0.day) > ($1.kind.rawValue, $1.day) }
    }

    // MARK: The page

    /// A reaction nobody has seen yet stays up; otherwise Gizmo says something new every time the page opens.
    func pageOpened() {
        if forwarded("open") { return }
        pageVisible = true
        ensureBoard()
        if var speech = state.speech, !speech.shown, !speech.expired, speech.trigger.priority > Trigger.inactivity.priority {
            speech.shown = true
            state.speech = speech
        } else if let worst = PlacedFinding.all.first {
            // Something is wrong right now: that comes before small talk.
            say(.diagnosis, force: true) { Self.describe(worst, in: &$0) }
        } else {
            let quiet = state.lastActivity.map { Date().timeIntervalSince($0) > Self.quiet } ?? false
            say(quiet && Bool.random() ? .inactivity : .pageOpen, force: true)
        }
        pickAnnouncement()
        save()
    }

    // MARK: The mechanic

    /// Findings Gizmo has already spoken up about, and when, so one that lasts isn't announced over and over.
    private var diagnosed: [String: Date] = [:]
    /// A lasting finding is brought up again on its own after this long.
    static let diagnosisQuiet: TimeInterval = 6 * 3600

    /// Looks at what the Doctor found, here and on the connected machines. Gizmo speaks up by itself about a new
    /// finding that is slowing things down, and stops talking about one that has gone. Called as the monitor samples.
    func checkDiagnosis() {
        let found = PlacedFinding.all
        if found.isEmpty {
            if state.speech?.trigger == .diagnosis {
                state.speech = nil
                save()
            }
            return
        }
        let now = Date()
        diagnosed = diagnosed.filter { now.timeIntervalSince($0.value) < Self.diagnosisQuiet }
        guard let news = found.first(where: { $0.finding.severity >= 2 && diagnosed[Self.diagnosisKey($0)] == nil }) else { return }
        diagnosed[Self.diagnosisKey(news)] = now
        say(.diagnosis) { Self.describe(news, in: &$0) }
        save()
    }

    /// Findings Insights opened that Gizmo has mentioned, so each is said once.
    private var noticed: Set<String> = []
    private var noticedPrimed = false

    /// Speaks up about a new high-priority finding of Insights (a drift from normal, never a guessed cause).
    /// What was open when Tokenmeter started is taken as already known. Called as the monitor samples.
    func checkInsights() {
        let open = InsightStore.shared.insights.filter { $0.isOpen && $0.priority >= 2 }
        guard noticedPrimed else { noticed = Set(open.map(\.id)); noticedPrimed = true; return }
        guard let news = open.first(where: { !noticed.contains($0.id) }) else { return }
        noticed.insert(news.id)
        let what = news.title.prefix(1).lowercased() + news.title.dropFirst()
        say(.insight) { $0.problem = news.model.isEmpty ? String(what) : "\(what) (\(news.model))" }
        save()
    }

    private static func diagnosisKey(_ found: PlacedFinding) -> String { "\(found.machine ?? "")/\(found.finding.id)" }

    private static func describe(_ found: PlacedFinding, in context: inout GizmoPersonality.Context) {
        context.problem = found.sentence
        context.fix = found.finding.fix
    }

    func pageClosed() {
        if forwarded("close") { return }
        pageVisible = false
        markAllSeen()
    }

    func markAllSeen() {
        if forwarded("seen") { return }
        let ids = Set(ledger.awards.map(\.id))
        guard !ids.isSubset(of: state.seen) else { return }
        state.seen.formUnion(ids)
        save()
    }

    // MARK: Settings

    /// Picks another economy. Everything is repriced from the history, so stars stay comparable.
    func setPreset(_ preset: GizmoEconomy.Preset) {
        if forwarded("preset", preset.rawValue) { return }
        state.economy = GizmoEconomy.make(preset, from: history)
        state.changed["economy"] = Date()
        refresh(history, react: false)
        say(.recalibration)
        save()
    }

    /// Sets Auto's units again from the latest history.
    func recalibrate() { setPreset(.auto) }

    func setHumor(_ humor: GizmoPersonality.HumorSetting) {
        if forwarded("humor", humor.rawValue) { return }
        state.humor = humor
        state.changed["humor"] = Date()
        say(.pageOpen, force: true)
        pickAnnouncement()
        save()
    }

    /// Forgets what was seen and fills in the history again, as on first launch.
    func reset() {
        if forwarded("reset") { return }
        let kept = state
        state = GizmoState()
        state.humor = kept.humor
        state.changed = kept.changed
        // Accessories once earned stay earned.
        state.kept = kept.kept
        backfill(history)
    }

    // MARK: Guiding

    /// `page` just opened: the note Gizmo pops up with there, if any (see `GizmoGuide.open`).
    func guideOpened(_ page: String, now: Date = Date()) -> GizmoNote? {
        let page = GizmoGuide.page(page)
        let facts = GizmoGuide.Facts.current(now: now)
        let notes = guideNotes(page, facts: facts)
        var context = GizmoPersonality.Context()
        context.tokens = today.total
        let smallTalk = GizmoPersonality.line(for: .pageOpen, mode: mode, context: context, recent: state.guide.said.keys.sorted())?.text
        let (pop, next) = GizmoGuide.open(page, notes: notes, state: state.guide, mode: mode, smallTalk: smallTalk, now: now)
        if next != state.guide {
            state.guide = next
            saveLater()
        }
        return pop
    }

    /// What Gizmo could say on `page`, without the kinds muted lately.
    func guideNotes(_ page: String, facts: GizmoGuide.Facts? = nil) -> [GizmoNote] {
        let facts = facts ?? GizmoGuide.Facts.current()
        let guide = state.guide
        guard !guide.mutedPages.contains(GizmoGuide.page(page)) else { return [] }
        return GizmoGuide.notes(GizmoGuide.page(page), facts).filter { !guide.kindMuted($0.kind, facts.now) }
    }

    func setPresence(_ presence: GizmoPresence) {
        if forwarded("presence", presence.rawValue) { return }
        changeGuide { $0.presence = presence; $0.snoozedUntil = nil }
    }

    /// One of the guide's buttons: "mutePage" or "unmutePage" (a page id), "snooze" or "unsnooze", "dismiss" (a
    /// note's kind), "explained" (a figure id) or "tour" (a page id whose tour was taken or turned down).
    @discardableResult
    func guide(_ action: String, _ value: String = "", now: Date = Date()) -> Bool {
        if forwarded(action, value) { return true }
        switch action {
        case "mutePage": changeGuide { $0.mutedPages.insert(GizmoGuide.page(value)) }
        case "unmutePage": changeGuide { $0.mutedPages.remove(GizmoGuide.page(value)) }
        case "unmuteAll": changeGuide { $0.mutedPages = []; $0.mutedKinds = [:] }
        case "snooze": changeGuide { $0.snoozedUntil = GizmoGuide.tomorrow(now) }
        case "unsnooze": changeGuide { $0.snoozedUntil = nil }
        case "dismiss":
            let next = GizmoGuide.dismiss(value, state: state.guide, now: now)
            // A kind going quiet is a choice the other machines should know; a single wave is this machine's.
            if next.mutedKinds != state.guide.mutedKinds { changeGuide { $0 = next } } else { state.guide = next; saveLater() }
        case "explained":
            guard let figure = GizmoGlossary.figure(value) else { return false }
            if state.guide.explained.insert(figure.id).inserted { earnTourGuide(); saveLater() }
        case "tour":
            // A tour taken: its stops count as explained.
            let page = GizmoGuide.page(value)
            state.guide.toursDone.insert(page)
            state.guide.explained.formUnion(GizmoGuide.tour(page).map(\.figure))
            earnTourGuide()
            saveLater()
        case "ask":
            // A choice the other machines follow, like the presence.
            changeGuide { $0.ask = value == "on" || value == "true" }
        case "tourSkip":
            if state.guide.toursDone.insert(GizmoGuide.page(value)).inserted { saveLater() }
        default: return false
        }
        return true
    }

    /// Enough figures explained: the Tour Guide title, and the Laser Pointer kept for good.
    private func earnTourGuide() {
        if GizmoGuide.isTourGuide(state.guide) { state.kept.insert(GizmoAccessory.laserPointer.rawValue) }
    }

    /// Whether enough figures have been explained for the Tour Guide title.
    var tourGuide: Bool { GizmoGuide.isTourGuide(state.guide) }

    private func changeGuide(_ change: (inout GizmoGuideState) -> Void) {
        change(&state.guide)
        state.changed["guide"] = Date()
        save()
    }

    // MARK: Rewards

    private func backfill(_ days: [String: DayUsage]) {
        state.economy = GizmoEconomy.make(state.economy.preset, from: days)
        refresh(days, react: false)
        let catchUp = ledger.awards.sorted { ($0.kind.rawValue, $0.day) > ($1.kind.rawValue, $1.day) }.prefix(Self.catchUpCount)
        state.seen = Set(ledger.awards.map(\.id)).subtracting(catchUp.map(\.id))
        state.backfilledAt = Date()
        state.lastStreak = ledger.currentStreak
        save()
    }

    /// Recounts the rewards; with `react`, Gizmo reacts to a record or a level earned just now.
    private func refresh(_ days: [String: DayUsage], react: Bool) {
        // Auto ran on a preset while history was short: calibrate once a week of it exists.
        if state.economy.preset == .auto, state.economy.calibratedAt == nil {
            let calibrated = GizmoEconomy.make(.auto, from: days)
            if calibrated.calibratedAt != nil { state.economy = calibrated; save() }
        }
        let next = GizmoLedger.compute(days, economy: state.economy)
        let before = Set(ledger.awards.map(\.id))
        if next != ledger { ledger = next }
        let typical = GizmoLedger.typicalDay(days)
        if typical != typicalDay { typicalDay = typical }
        ensureBoard()
        let finished = checkMissions()
        let titles = refreshSpecialties()
        defer { keepUnlocks() }
        guard react else {
            // Titles already earned when Gizmo first counts them are on the page, not announced one by one.
            if !titles.isEmpty { state.seen.formUnion(titles.map(\.id)); save() }
            // So is a cup already decided.
            if let cup = refreshBattle() { state.seen.insert(cup.id); save() }
            return
        }
        if let finished { say(finished) }
        // Until the histories are in, last week's result may still change.
        if let cup = refreshBattle(), historiesSettled, finished == nil, titles.isEmpty {
            state.seen.insert(cup.id)
            say(.cup) { $0.machine = cup.machine; $0.score = cup.score }
            save()
        }
        if historiesSettled, let best = titles.max(by: { $0.tier < $1.tier }) {
            state.seen.formUnion(titles.map(\.id))
            say(.specialty) { $0.title = best.title }
            save()
        }
        // Until the connected machines' histories are in, a new award may only be new because their usage is missing.
        guard historiesSettled else { return }
        let fresh = next.awards.filter { $0.day == todayKey && !before.contains($0.id) }
        defer { notify(fresh) }
        if fresh.contains(where: { $0.kind == .level || $0.kind == .evolution }) {
            say(.milestone)
        } else if fresh.contains(where: { $0.kind == .trophy }) {
            let previousBest = days.filter { $0.key < todayKey }.map(\.value.total).max()
            say(.dailyRecord) { $0.record = previousBest }
        }
    }

    /// Counts the specialties again, and answers the titles nobody has been told about yet.
    private func refreshSpecialties() -> [(id: String, tier: Int, title: String)] {
        let next = GizmoSpecialties.progress(GizmoSpecialties.Inputs(
            history: history, activity: FleetStore.shared.activity(.all), troubles: DoctorLog.shared.troubles,
            economy: state.economy, today: todayKey))
        if next != specialties { specialties = next }
        var fresh: [(id: String, tier: Int, title: String)] = []
        for progress in next where progress.tier > 0 {
            for tier in 1...progress.tier {
                let id = GizmoSpecialtyProgress.awardID(progress.specialty, tier: tier)
                if !state.seen.contains(id) { fresh.append((id, tier, progress.specialty.titles[tier - 1])) }
            }
        }
        return fresh
    }

    /// Works the Machine Cup out again, at most once a minute, and answers last week's winner when nobody has
    /// been told yet.
    private func refreshBattle() -> (id: String, machine: String, score: String)? {
        let now = Date()
        guard now.timeIntervalSince(battleAt) >= 60 else { return nil }
        battleAt = now
        guard !FleetStore.shared.peers.isEmpty else {
            if battle != nil { battle = nil }
            return nil
        }
        let machines = GizmoBattles.machines
        guard machines.count >= 2, let current = GizmoBattles.battle(machines, on: now, now: now, economy: state.economy) else {
            let waiting = BattleCard.waiting
            if battle != waiting { battle = waiting }
            return nil
        }
        let past = GizmoBattles.cups(machines, before: now, economy: state.economy)
        let card = BattleCard.make(current, machines: machines, past: past)
        if battle != card { battle = card }
        guard let last = past.last, let winner = last.leader, let name = machines.first(where: { $0.id == winner })?.name else { return nil }
        let id = "cup-\(last.week)"
        guard !state.seen.contains(id) else { return nil }
        let ranked = last.wins.values.sorted(by: >)
        return (id, name, "\(ranked[0]) to \(ranked.count > 1 ? ranked[1] : 0)")
    }

    // MARK: Other machines

    /// What this machine hands the others with its shared history.
    var share: GizmoShare { state.share }

    /// Whether every connected machine that shares its history has sent it once, or long enough has passed since
    /// launch to stop waiting. Gizmo holds back its reactions to new awards until then.
    private var historiesSettled: Bool {
        let fleet = FleetStore.shared
        if Date().timeIntervalSince(launched) > 120 { return true }
        return fleet.peers.filter(\.isOnline).allSatisfy { fleet.histories[$0.address] != nil || fleet.historyRefused.contains($0.address) }
    }

    /// Takes in the Gizmo choices the other machines sent and recounts the rewards from everyone's usage. Awards
    /// earned elsewhere show as new on the page, but Gizmo doesn't react or notify: the machine that earned them did.
    private func historiesChanged() {
        let fleet = FleetStore.shared
        var merged = false
        for peer in fleet.peers {
            guard let history = fleet.histories[peer.address], let share = history.gizmo else { continue }
            if state.merge(share, from: peer.report?.host ?? history.host, here: StatusReport.machineName) { merged = true }
        }
        refresh(history, react: false)
        if merged { save() }
    }

    /// The servers that counted tokens on `day` (or on any day), on this machine and the ones sharing their history.
    /// Another machine's own servers are told apart from this one's by its address.
    private static func serversUsed(on day: String?) -> Int {
        func used(_ days: [String: DayUsage]) -> Bool { day.map { (days[$0]?.total ?? 0) > 0 } ?? days.values.contains { $0.total > 0 } }
        var keys = Set(UsageStore.shared.servers.filter { used($0.value) }.keys)
        let fleet = FleetStore.shared
        for (address, history) in fleet.histories {
            for (server, days) in history.servers where used(days) {
                keys.insert(server.hasPrefix("localhost:") ? address + "/" + server : server)
            }
        }
        return keys.count
    }

    // MARK: Missions

    private func ensureBoard() {
        let key = todayKey
        guard state.boards[key] == nil else { return }
        let servers = Self.serversUsed(on: nil)
        state.boards[key] = GizmoBoard.make(day: key, history: history, servers: servers, economy: state.economy)
        // Keep the last few months.
        let kept = state.boards.keys.sorted().suffix(GizmoState.boardsKept)
        state.boards = state.boards.filter { kept.contains($0.key) }
        save()
    }

    /// Marks the missions finished just now; returns the reaction for the biggest news, if any.
    private func checkMissions() -> Trigger? {
        let key = todayKey
        guard var board = state.boards[key] else { return nil }
        let inputs = missionInputs, now = Date()
        var news: Trigger?
        for index in board.missions.indices where board.missions[index].completedAt == nil {
            let mission = board.missions[index]
            let streakNeedsToday = mission.kind == .consistencyClub && !todayRewards.active
            if mission.progress(inputs) >= mission.target, !streakNeedsToday {
                board.missions[index].completedAt = now
                news = .missionDone
            }
        }
        if board.clearedAt == nil, !board.missions.isEmpty, board.done == board.missions.count {
            board.clearedAt = now
            news = .boardCleared
        }
        let week = GizmoWeekly.key(now)
        if state.weeksDone[week] == nil, GizmoWeekly.activeDays(ledger, now: now) >= GizmoWeekly.target {
            state.weeksDone[week] = now
            news = news ?? .missionDone
        }
        guard board != state.boards[key] || news != nil else { return nil }
        state.boards[key] = board
        save()
        return news
    }

    // MARK: Reactions

    private func handle(_ event: UsageEvent) {
        let key = UsageStore.dayFormat.string(from: event.date)
        let prompt = event.prompt / event.requests, output = event.output / event.requests
        var reactions: [(Trigger, (inout GizmoPersonality.Context) -> Void)] = []

        if event.firstOfDay {
            let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: event.date))
                .map { UsageStore.dayFormat.string(from: $0) } ?? ""
            if state.lastStreak >= 3, ledger.days[yesterday]?.active != true {
                let lost = state.lastStreak
                state.lastStreak = 0
                reactions.append((.streakBroken, { $0.streak = lost }))
            } else {
                reactions.append((.firstOfDay, { _ in }))
            }
        } else if let last = state.lastActivity, event.date.timeIntervalSince(last) > Self.gap {
            let hours = Int(event.date.timeIntervalSince(last) / 3600)
            reactions.append((.returnAfterGap, { $0.hours = hours }))
        }
        let hour = Calendar.current.component(.hour, from: event.date)
        if hour >= 23 || hour < 4, state.notedLateNight != key {
            state.notedLateNight = key
            reactions.append((.lateNight, { _ in }))
        }
        if state.promptSizes.count >= Self.spikeSample, prompt >= state.economy.inputUnit,
           prompt > Self.spikeFactor * GizmoEconomy.median(state.promptSizes) {
            reactions.append((.inputSpike, { $0.input = prompt }))
        }
        if state.outputSizes.count >= Self.spikeSample, output >= state.economy.outputUnit,
           output > Self.spikeFactor * GizmoEconomy.median(state.outputSizes) {
            reactions.append((.hugeOutput, { $0.output = output; $0.comparison = TokenComparisons.phrase(output) }))
        }
        let rewards = ledger.days[key] ?? GizmoLedger.Day()
        if rewards.active, state.notedStarDay != key {
            state.notedStarDay = key
            if ledger.currentStreak >= 2 { reactions.append((.streakKept, { _ in })) }
        }
        if rewards.capped, state.notedCapDay != key {
            state.notedCapDay = key
            reactions.append((.softCap, { _ in }))
        }

        state.promptSizes = Array((state.promptSizes + [prompt]).suffix(GizmoState.sizesKept))
        state.outputSizes = Array((state.outputSizes + [output]).suffix(GizmoState.sizesKept))
        state.lastActivity = event.date
        if ledger.currentStreak > 0 { state.lastStreak = ledger.currentStreak }

        if let best = reactions.max(by: { $0.0.priority < $1.0.priority }) { say(best.0, best.1) }
        saveLater()
    }

    private func checkQuiet() {
        guard let last = state.lastActivity, Date().timeIntervalSince(last) > Self.quiet,
              state.speech?.trigger != .inactivity else { return }
        say(.inactivity)
        saveLater()
    }

    /// Says a line for `trigger`, unless Gizmo is in the middle of something more important.
    private func say(_ trigger: Trigger, force: Bool = false, _ extra: (inout GizmoPersonality.Context) -> Void = { _ in }) {
        if !force, let current = state.speech, !current.expired, !current.shown, current.trigger.priority > trigger.priority { return }
        var context = baseContext()
        extra(&context)
        let mode = self.mode
        guard let line = GizmoPersonality.line(for: trigger, mode: mode, context: context, recent: state.recentLines) else { return }
        remember(line.id)
        state.speech = GizmoSpeech(text: line.text, trigger: trigger, mode: mode, at: Date(), shown: pageVisible)
    }

    private func pickAnnouncement() {
        let output = today.output
        guard output > 0 else {
            announcement = ledger.lifetime > 0
                ? "Lifetime, you’ve put through \(TokenComparisons.phrase(ledger.lifetime)). Today: nothing. I’m not judging. I’m counting."
                : "No tokens yet. I’m ready when you are. I was born ready. I was born yesterday, but ready."
            return
        }
        var context = baseContext()
        context.comparison = TokenComparisons.phrase(output)
        if let line = GizmoPersonality.line(for: .announcement, mode: mode, context: context, recent: state.recentLines) {
            remember(line.id)
            announcement = line.text
        }
    }

    private func remember(_ id: String) {
        state.recentLines.removeAll { $0 == id }
        state.recentLines.append(id)
        if state.recentLines.count > GizmoPersonality.memory { state.recentLines.removeFirst(state.recentLines.count - GizmoPersonality.memory) }
    }

    private func baseContext() -> GizmoPersonality.Context {
        let today = self.today, rewards = todayRewards
        var context = GizmoPersonality.Context()
        if today.total > 0 { context.tokens = today.total }
        if today.prompt > 0 { context.input = today.prompt }
        if today.output > 0 {
            context.output = today.output
            context.comparison = TokenComparisons.phrase(today.output)
        }
        if ledger.currentStreak > 0 { context.streak = ledger.currentStreak }
        if let model = today.models.max(by: { $0.value < $1.value })?.key, !model.isEmpty { context.model = model }
        if rewards.blue + rewards.purple > 0 { context.stars = rewards.blue + rewards.purple }
        if ledger.level > 0 { context.next = ledger.levelName }
        return context
    }

    private func notify(_ awards: [GizmoAward]) {
        guard state.notify, !ServiceLink.isClient else { return }
        for award in awards {
            #if canImport(UserNotifications) && !TOKENMETER_SERVICE
            let content = UNMutableNotificationContent()
            content.title = award.title
            content.body = award.detail
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: award.id, content: content, trigger: nil))
            #else
            DesktopNotification.post(title: award.title, body: award.detail, id: award.id)
            #endif
        }
    }

    /// On disk within a few seconds, off the main thread; several changes close together are one write.
    private func save() {
        Saver.shared.schedule(Self.url, within: 5) { [weak self] in self?.state }
    }

    /// The same for what changes by itself while a model works, which can wait for the once-a-minute save.
    private func saveLater() {
        Saver.shared.schedule(Self.url) { [weak self] in self?.state }
    }
}

// MARK: Shown from the background service

extension GizmoStore: MirroredStore {
    struct Mirror: Codable {
        var state: GizmoState
        var ledger: GizmoLedger
        var typicalDay: Int
        var announcement: String
        var specialties: [GizmoSpecialtyProgress]
        var battle: BattleCard?
    }

    func mirror(since: Double?) -> Mirror {
        Mirror(state: state, ledger: ledger, typicalDay: typicalDay, announcement: announcement, specialties: specialties, battle: battle)
    }

    func adopt(_ mirror: Mirror) -> Double? {
        if state != mirror.state { state = mirror.state }
        if ledger != mirror.ledger { ledger = mirror.ledger }
        if typicalDay != mirror.typicalDay { typicalDay = mirror.typicalDay }
        if announcement != mirror.announcement { announcement = mirror.announcement }
        if specialties != mirror.specialties { specialties = mirror.specialties }
        if battle != mirror.battle { battle = mirror.battle }
        return nil
    }

    /// In the app shown from the background service, Gizmo lives in the service: the action goes there and
    /// Gizmo is read again. True when it went.
    fileprivate func forwarded(_ action: String, _ value: Any? = nil) -> Bool {
        guard ServiceLink.isClient else { return false }
        var fields: [String: Any] = ["action": action]
        if let value { fields["value"] = value }
        ServiceMirror.change("POST", "/gizmo", json: fields, refresh: ["gizmo"])
        return true
    }
}
