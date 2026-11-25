import Foundation
#if canImport(UserNotifications)
import UserNotifications
#endif

/// Watches the monitor and posts a notification when a server stops, memory pressure turns critical or
/// swap grows while a model is working. Each alert is switched on in Settings; all are off until then. With a
/// ntfy topic set, each also goes to the phone (`PhoneAlerts`).
@MainActor
final class AlertCenter {
    static let shared = AlertCenter()

    enum Key: String, CaseIterable {
        case serverDown = "alertServerDown", memoryPressure = "alertMemoryPressure", swapGrowth = "alertSwapGrowth"
        case tooHot = "alertTooHot", diskFull = "alertDiskFull", machineOffline = "alertMachineOffline"
        /// Insights: a new high-priority finding (or worth knowing, at Aggressive), and a forecast whose kind has a
        /// track record trusted enough to notify.
        case insights = "alertInsights", forecasts = "alertForecasts"
    }

    /// Findings and forecasts already notified, so each is said once.
    private var notified: Set<String> = []
    /// Whether what was open at launch has been noted, so a restart doesn't repeat it all.
    private var primed = false

    private var rules = AlertRules()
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

    /// New findings and trusted forecasts, each said once.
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
        guard findings || predictions else { return }
        let alerts = InsightOutlet.due(insights: insights, forecasts: forecasts, record: Forecasts.record(forecasts, now: Date()),
                                       sensitivity: .current, notified: notified, findings: findings, predictions: predictions)
        for alert in alerts {
            notified.insert(alert.id)
            deliver(alert)
        }
        if notified.count > 500 { notified = Set(insights.map(\.id) + forecasts.map(\.id)) }
    }

    /// An alert on this desktop, and on the phone when a ntfy topic is set (`PhoneAlerts`).
    private func deliver(_ alert: MonitorAlert) {
        post(alert)
        PhoneAlerts.send(alert)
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
