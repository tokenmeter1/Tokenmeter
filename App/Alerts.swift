import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(UserNotifications)
import UserNotifications
#endif

/// Watches the monitor and posts a notification when a server stops, memory pressure turns critical or
/// swap grows while a model is working, and the all clear once each has eased. Each alert is switched on in
/// Settings; all are off until then.
///
/// This desktop shows its own alerts. The channels (ntfy today) are reached by one machine of the mesh only, the
/// sender (`AlertSender`): the others hand their alerts to it over the mesh (`POST /mesh/alert`), and when it
/// stops answering the next machine on the list takes over. The sender holds what comes faster than the rate
/// limit (`AlertThrottle`) and logs every alert (`AlertLog`). A machine in no mesh, or one that reaches no other
/// member, is its own sender.
@MainActor
final class AlertCenter {
    static let shared = AlertCenter()

    enum Key: String, CaseIterable {
        case serverDown = "alertServerDown", memoryPressure = "alertMemoryPressure", swapGrowth = "alertSwapGrowth"
        case tooHot = "alertTooHot", diskFull = "alertDiskFull", machineOffline = "alertMachineOffline"
        /// Insights: a new high-priority finding (or worth knowing, at Aggressive), and a forecast whose kind has a
        /// track record trusted enough to notify.
        case insights = "alertInsights", forecasts = "alertForecasts"

        /// How much each matters, for the channels' lowest severity and Settings' list.
        var severity: AlertSeverity {
            switch self {
            case .serverDown, .machineOffline: return .critical
            case .forecasts: return .info
            default: return .warning
            }
        }
    }

    /// The mesh path the sender takes alerts on.
    static let meshPath = "/mesh/alert"

    /// Findings and forecasts already notified, so each is said once.
    private var notified: Set<String> = []
    /// Findings notified and still open, with their alert: their closing is the all clear.
    private var notifiedOpen: [String: MonitorAlert] = [:]
    /// Whether what was open at launch has been noted, so a restart doesn't repeat it all.
    private var primed = false

    private var rules = AlertRules()
    private var throttle = AlertThrottle()
    /// The log entries of the alerts held, so the summary that carries them can say so.
    private var heldEntries: [Int] = []
    private var task: Task<Void, Never>?
    /// Seconds between checks.
    private static let interval: UInt64 = 5

    private init() {}

    var options: AlertRules.Options {
        let defaults = Prefs.defaults
        return AlertRules.Options(serverDown: defaults.bool(forKey: Key.serverDown.rawValue),
                                  memoryPressure: defaults.bool(forKey: Key.memoryPressure.rawValue),
                                  swapGrowth: defaults.bool(forKey: Key.swapGrowth.rawValue),
                                  tooHot: defaults.bool(forKey: Key.tooHot.rawValue),
                                  diskFull: defaults.bool(forKey: Key.diskFull.rawValue),
                                  machineOffline: defaults.bool(forKey: Key.machineOffline.rawValue))
    }

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.check()
                try? await Task.sleep(nanoseconds: Self.interval * 1_000_000_000)
            }
        }
    }

    private func check() {
        sendHeld()
        AlertHeartbeat.tick()
        OTLPExport.tick()
        TargetStore.shared.tick()
        SpendLedger.shared.tick()
        checkInsights()
        let options = self.options
        // With every alert off there is nothing to remember either.
        guard options.any else { rules = AlertRules(); return }
        let alerts = rules.check(servers: EngineMonitor.shared.servers, pressure: SystemMemory.pressure(),
                                 availableGB: SystemMemory.availableGB(), swapGB: SystemMemory.swapUsedGB(), options: options)
        for alert in alerts { deliver(alert) }
        let name = StatusReport.machineName
        var machines = [AlertRules.Machine(id: "here", name: name, online: true, stats: MachineMonitor.shared.current)]
        for peer in FleetStore.shared.peers {
            machines.append(AlertRules.Machine(id: peer.address, name: peer.report?.host ?? peer.address, online: peer.isOnline,
                                               stats: peer.report?.machine))
        }
        for alert in rules.check(machines: machines, options: options) { deliver(alert) }
    }

    /// New findings and trusted forecasts, each said once, and the all clear when a finding said closes.
    private func checkInsights() {
        let defaults = Prefs.defaults
        let findings = defaults.bool(forKey: Key.insights.rawValue), predictions = defaults.bool(forKey: Key.forecasts.rawValue)
        let insights = InsightStore.shared.insights
        let forecasts = ForecastStore.shared.forecasts
        guard primed else {
            notified = Set(insights.filter(\.isOpen).map(\.id) + forecasts.filter { $0.outcome == nil }.map(\.id))
            primed = true
            return
        }
        let open = Set(insights.filter(\.isOpen).map(\.id))
        for (id, alert) in notifiedOpen where !open.contains(id) {
            notifiedOpen[id] = nil
            guard findings else { continue }
            var clear = alert
            clear.title = "Eased: " + alert.title
            clear.body = "Insights no longer sees this."
            clear.resolved = true
            deliver(clear)
        }
        guard findings || predictions else { return }
        let alerts = InsightOutlet.due(insights: insights, forecasts: forecasts, record: Forecasts.record(forecasts, now: Date()),
                                       sensitivity: .current, notified: notified, findings: findings, predictions: predictions)
        for alert in alerts {
            notified.insert(alert.id)
            if open.contains(alert.id) { notifiedOpen[alert.id] = alert }
            deliver(alert)
        }
        if notified.count > 500 { notified = Set(insights.map(\.id) + forecasts.map(\.id)) }
    }

    // MARK: Delivering

    /// An alert seen here: shown on this desktop, then sent by the mesh's sender.
    func deliver(_ alert: MonitorAlert) {
        var alert = alert
        if alert.machine == nil { alert.machine = StatusReport.machineName }
        post(alert)
        let tries = AlertSender.tries(candidates, me: MeshStore.shared.state.machineID)
        guard tries.count > 1 else { dispatch(alert); return }
        Task { @MainActor in
            for candidate in tries {
                guard let address = candidate.address else { break }
                if await hand(alert, to: address) {
                    AlertLog.shared.add(alert, .handed, to: candidate.name)
                    return
                }
            }
            dispatch(alert)
        }
    }

    /// The mesh's members as the sender is chosen from, this machine included.
    private var candidates: [AlertSender.Candidate] {
        let mesh = MeshStore.shared
        var list = [AlertSender.Candidate(id: mesh.state.machineID, name: StatusReport.machineName, address: nil, reachable: true)]
        for member in mesh.others {
            list.append(AlertSender.Candidate(id: member.id, name: member.name, address: mesh.state.keys[member.id] ?? member.addresses.first,
                                              reachable: mesh.reaches(member.id)))
        }
        return list
    }

    /// Who sends the alerts now: this machine's name when it is the sender.
    var sender: String {
        let tries = AlertSender.tries(candidates, me: MeshStore.shared.state.machineID)
        return tries.count > 1 ? tries[0].name : StatusReport.machineName
    }

    /// Hands `alert` to the member at `address`; true when it took it (a sender with no channel set doesn't).
    private func hand(_ alert: MonitorAlert, to address: String) async -> Bool {
        guard let base = FleetStore.url(for: address), var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return false }
        parts.path = Self.meshPath
        parts.query = nil
        guard let url = parts.url else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 5
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(Handed(alerts: [alert]))
        guard let (data, response) = try? await MeshFetch.data(for: request, peer: address), (response as? HTTPURLResponse)?.statusCode == 200,
              let answer = try? JSONDecoder().decode(Taken.self, from: data) else { return false }
        return answer.taken > 0
    }

    struct Handed: Codable { var alerts: [MonitorAlert] }
    struct Taken: Codable { var taken: Int }

    /// Alerts another member of the mesh handed here: taken when a channel is set, else left for it to send itself.
    func receive(_ alerts: [MonitorAlert], from member: String) -> Taken {
        guard AlertChannels.any else { return Taken(taken: 0) }
        for var alert in alerts {
            if alert.machine == nil { alert.machine = member }
            dispatch(alert)
        }
        return Taken(taken: alerts.count)
    }

    /// Sends an alert to the channels, within the rate limit, and logs what happened.
    private func dispatch(_ alert: MonitorAlert) {
        let log = AlertLog.shared
        guard AlertChannels.any else { log.add(alert, .local); return }
        switch throttle.offer(alert, limit: AlertThrottle.limit, now: Date()) {
        case .send: send(alert, entry: log.add(alert, .sent))
        case .held: heldEntries.append(log.add(alert, .held))
        case .duplicate: log.add(alert, .duplicate)
        case .eased: log.add(alert, .eased)
        }
    }

    /// The held alerts, once the rate limit lets one more go: one summary for all of them.
    private func sendHeld() {
        guard let (summary, covers) = throttle.due(limit: AlertThrottle.limit, now: Date()) else { return }
        let log = AlertLog.shared
        let entries = heldEntries
        heldEntries = []
        // One held alert goes out as it is; more go out as one summary, which is logged on its own.
        if covers.count == 1, let only = entries.last {
            log.update(only, outcome: .sent)
            send(summary, entry: only)
            return
        }
        for id in entries { log.update(id, outcome: .summed) }
        send(summary, entry: log.add(summary, .sent))
    }

    private func send(_ alert: MonitorAlert, entry: Int) {
        Task { @MainActor in
            let results = await AlertChannels.send(alert)
            AlertLog.shared.update(entry, channels: results)
        }
    }

    #if canImport(UserNotifications) && !TOKENMETER_SERVICE
    /// Asks macOS for permission to notify, the first time an alert is switched on.
    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func post(_ alert: MonitorAlert) {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: alert.id, content: content, trigger: nil))
        // macOS doesn't show a banner for the app in front, so the window says it too.
        AppStore.shared.notice = "\(alert.title). \(alert.body)"
    }
    #else
    /// From the service the alert goes to the desktop's notification service: `notify-send` on Linux, Notification
    /// Center on a Mac (see `DesktopNotification`).
    private func post(_ alert: MonitorAlert) { DesktopNotification.post(title: alert.title, body: alert.body, id: alert.id) }
    #endif
}
