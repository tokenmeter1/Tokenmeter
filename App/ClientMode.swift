import AppKit
import Foundation
import ServiceManagement

/// Whether this app does the work itself or shows Tokenmeter's background service (see ServiceMirror), decided
/// once at launch before any store starts.
///
/// The work has one owner, whoever holds `WorkLock`. With the background service on (Settings › General, on by
/// default), the app makes sure it runs, the version that came with this app, and shows it. Whatever the
/// setting, an app that finds the work already taken (a service started by hand) shows that one rather than
/// count every request twice. Only when the service can't be had does the window do the work itself.
enum ClientMode {
    /// Set once, when the background service was first switched on for this Mac, so turning it off sticks.
    static let offeredKey = "backgroundServiceOffered"

    /// What Settings says about how this launch went, when it isn't what the setting asks.
    nonisolated(unsafe) private(set) static var note: String?

    @MainActor static func decide() {
        ServiceLink.port = StatusEndpoint.port
        if BackgroundAgent.bundled {
            if !Prefs.defaults.bool(forKey: offeredKey) {
                Prefs.defaults.set(true, forKey: offeredKey)
                try? BackgroundAgent.agent.register()
            }
            if BackgroundAgent.enabled, ensureRunning() {
                ServiceLink.isClient = true
                return
            }
        }
        if WorkLock.take() {
            if BackgroundAgent.enabled, note == nil {
                note = "The background service didn't answer on port \(String(ServiceLink.port)), so this window is doing the work itself until Tokenmeter restarts."
            }
            return
        }
        ServiceLink.isClient = true
        if !BackgroundAgent.enabled {
            note = "A Tokenmeter service (\(WorkLock.holder ?? "another process")) already watches this Mac, so this window shows its figures."
        }
    }

    /// The service that came with this app, answering: restarted when an older one still runs (Tokenmeter was
    /// updated), started when none does. Waits a few seconds at most.
    private static func ensureRunning() -> Bool {
        if let running = serviceVersion() {
            if running == StatusReport.appVersion { return true }
            BackgroundAgent.kickstart(restart: true)
        } else {
            BackgroundAgent.kickstart(restart: false)
        }
        for _ in 0..<25 {
            usleep(200_000)
            if serviceVersion() == StatusReport.appVersion { return true }
        }
        // Only the service that came with this app is shown: another copy (an older build started by hand,
        // which keeps other settings and lacks the pages' answers) would leave every page empty.
        if let other = serviceVersion() {
            let who = PortCheck.holder(ServiceLink.port) ?? "another Tokenmeter service"
            note = "Port \(String(ServiceLink.port)) is held by \(who), version \(other.isEmpty ? "unknown" : other), not the service that came with this Tokenmeter (\(StatusReport.appVersion)). Stop it, and Tokenmeter's own service takes over within a few seconds."
        }
        return false
    }

    /// The version of the Tokenmeter service answering on this Mac, or nil when none does.
    static func serviceVersion() -> String? {
        guard let answer = ServiceLink.request("GET", "/status?watch=0", timeout: 0.5), answer.code == 200,
              let object = try? JSONSerialization.jsonObject(with: answer.body) as? [String: Any],
              object["app"] as? String == "Tokenmeter" else { return nil }
        return object["version"] as? String ?? ""
    }

    /// Starts the link: the window's visibility tells the service how often to look.
    @MainActor static func start(watched: @escaping @MainActor () -> Bool) {
        ServiceClient.shared.isWatched = watched
        ServiceClient.shared.start()
    }

    /// Opens Tokenmeter again, so a change of the setting takes effect.
    @MainActor static func relaunch() {
        let url = Bundle.main.bundleURL
        // The new copy waits for this one to have quit, so the two never hold the work at once.
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "while kill -0 \(getpid()) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"", url.path]
        try? task.run()
        NSApp.terminate(nil)
    }
}

/// The background service as macOS keeps it: a launch agent inside Tokenmeter.app (Contents/Library/LaunchAgents),
/// registered with `SMAppService`, which starts it at login and again if it stops by accident. It is listed
/// under System Settings › General › Login Items as Tokenmeter.
enum BackgroundAgent {
    static var agent: SMAppService { SMAppService.agent(plistName: MacService.plistName) }

    /// Whether this copy of Tokenmeter carries the service (one built by hand from App/ alone doesn't).
    static var bundled: Bool {
        let contents = Bundle.main.bundleURL.appendingPathComponent("Contents")
        return FileManager.default.isExecutableFile(atPath: contents.appendingPathComponent("MacOS/" + MacService.executable).path)
            && FileManager.default.fileExists(atPath: contents.appendingPathComponent("Library/LaunchAgents/" + MacService.plistName).path)
    }

    static var enabled: Bool { bundled && agent.status == .enabled }
    /// Switched on, but macOS waits for the person to allow it under Login Items.
    static var needsApproval: Bool { agent.status == .requiresApproval }

    static func set(_ on: Bool) throws {
        if on {
            try agent.register()
            kickstart(restart: false)
        } else {
            try agent.unregister()
        }
    }

    /// Starts the agent now, or with `restart` stops the running one first (to run the version just installed).
    static func kickstart(restart: Bool) {
        let target = "gui/\(getuid())/\(MacService.label)"
        _ = try? Kapitsa.runSync("/bin/launchctl", restart ? ["kickstart", "-k", target] : ["kickstart", target], timeout: 5)
    }
}
