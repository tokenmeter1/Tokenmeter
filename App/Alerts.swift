import Foundation
#if canImport(UserNotifications)
import UserNotifications
#endif

/// Watches the monitor and posts a notification when a server stops, memory pressure turns critical or
/// swap grows while a model is working. Each alert is switched on in Settings; all are off until then.
@MainActor
final class AlertCenter {
    static let shared = AlertCenter()

    enum Key: String, CaseIterable {
        case serverDown = "alertServerDown", memoryPressure = "alertMemoryPressure", swapGrowth = "alertSwapGrowth"
        case tooHot = "alertTooHot", diskFull = "alertDiskFull", machineOffline = "alertMachineOffline"
    }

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
        let options = self.options
        // With every alert off there is nothing to remember either.
        guard options.any else { rules = AlertRules(); return }
        let alerts = rules.check(servers: EngineMonitor.shared.servers, pressure: SystemMemory.pressure(),
                                 availableGB: SystemMemory.availableGB(), swapGB: SystemMemory.swapUsedGB(), options: options)
        for alert in alerts { post(alert) }
        let name = StatusReport.machineName
        var machines = [AlertRules.Machine(id: "here", name: name, online: true, stats: MachineMonitor.shared.current)]
        for peer in FleetStore.shared.peers {
            machines.append(AlertRules.Machine(id: peer.address, name: peer.report?.host ?? peer.address, online: peer.isOnline,
                                               stats: peer.report?.machine))
        }
        for alert in rules.check(machines: machines, options: options) { post(alert) }
    }

    #if canImport(UserNotifications)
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
    /// On Linux the alert goes to the desktop's notification service (see `DesktopNotification`).
    private func post(_ alert: MonitorAlert) { DesktopNotification.post(title: alert.title, body: alert.body, id: alert.id) }
    #endif
}
