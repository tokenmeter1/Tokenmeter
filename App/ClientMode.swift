import AppKit
import Foundation
import ServiceManagement

/// The app shows Tokenmeter's background service (see ServiceMirror) and never does the work itself: counting,
/// the proxies, agent reports, alerts and the history are the service's, on a Mac as on Linux. At launch, before
/// any store starts, the app makes sure the service is installed (its own copy, unless a later one is there),
/// loaded and answering. When it isn't, the window says so and offers to start it.
enum ClientMode {
    /// Why the service isn't answering, for the window and Settings; nil while it is.
    nonisolated(unsafe) private(set) static var note: String?

    @MainActor static func decide() {
        ServiceLink.port = StatusEndpoint.port
        ServiceLink.isClient = true
        _ = ensureRunning()
    }

    /// Whether a service this app can show is running: the app's own version, or a later one (an update that
    /// reached the service first).
    static func fits(_ version: String?) -> Bool {
        guard let version else { return false }
        return version == StatusReport.appVersion || MacService.newer(version, than: StatusReport.appVersion)
    }

    /// The service installed, loaded and answering: put in place or replaced when the app's copy is later,
    /// started when it isn't running, restarted when it was replaced. Waits a few seconds at most.
    @discardableResult static func ensureRunning() -> Bool {
        note = nil
        let replaced = BackgroundService.install()
        if replaced || !fits(serviceVersion()) { BackgroundService.load(restart: replaced || serviceVersion() != nil) }
        for _ in 0..<25 {
            if fits(serviceVersion()) { return true }
            usleep(200_000)
        }
        // Only a service of this version or later is shown: an older copy (a build started by hand, which
        // keeps other settings and lacks the pages' answers) would leave every page empty.
        if let other = serviceVersion() {
            let who = PortCheck.holder(ServiceLink.port) ?? "another Tokenmeter service"
            note = "Port \(String(ServiceLink.port)) is held by \(who), version \(other.isEmpty ? "unknown" : other), an earlier one than this Tokenmeter (\(StatusReport.appVersion)). Stop it, and Tokenmeter's own service takes over within a few seconds."
        } else if MacService.installedVersion == nil {
            note = "This copy of Tokenmeter was built without its service, and none is installed. Build it with build-library-app.sh, or install the service package."
        } else if FileManager.default.fileExists(atPath: MacService.systemPlist) {
            note = "Tokenmeter's service is set up for the whole Mac and isn't answering on port \(String(ServiceLink.port)). Start it again with: sudo launchctl kickstart -k system/\(MacService.label)"
        } else {
            note = "Tokenmeter's service isn't answering on port \(String(ServiceLink.port)). Its log is in ~/Library/Logs/Tokenmeter/service.log."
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
}

/// The background service as this app keeps it: installed outside the app (see `MacService`) from the copy the
/// app carries, and loaded into launchd from a plain launch agent. Before 0.7.13 it ran from inside
/// Tokenmeter.app, registered with `SMAppService`; that registration is taken back the first time this runs.
enum BackgroundService {
    /// The service this copy of Tokenmeter carries (one built by hand from App/ alone carries none).
    static var bundled: URL? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/" + MacService.executable)
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    /// Puts the app's copy in place when no service is installed, the installed one is older, or it is another
    /// build of the same version (a rebuilt app). A later one, which an update put there, is kept. True when
    /// the installed file changed.
    @discardableResult static func install() -> Bool {
        guard let source = bundled else { return false }
        let files = FileManager.default
        let target = MacService.program
        if let installed = MacService.installedVersion {
            if MacService.newer(installed, than: StatusReport.appVersion) { return false }
            if installed == StatusReport.appVersion, files.contentsEqual(atPath: source.path, andPath: target.path) { return false }
        }
        do {
            try files.createDirectory(at: MacService.folder, withIntermediateDirectories: true)
            // Copied beside it and moved over it, so a running service never sees half a file.
            let fresh = MacService.folder.appendingPathComponent("tokenmeter.new")
            try? files.removeItem(at: fresh)
            try files.copyItem(at: source, to: fresh)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fresh.path)
            // A downloaded app's files carry the quarantine mark, which would keep launchd from running the copy.
            removexattr(fresh.path, "com.apple.quarantine", 0)
            if files.fileExists(atPath: target.path) {
                _ = try files.replaceItemAt(target, withItemAt: fresh)
            } else {
                try files.moveItem(at: fresh, to: target)
            }
            try StatusReport.appVersion.write(to: MacService.versionFile, atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }

    /// Whether the service starts at login (or with the Mac), without Tokenmeter being opened.
    static var startsAtLogin: Bool { MacService.registeredAtLogin }

    /// Has the service start at login, or only when Tokenmeter opens. The running service is left running.
    static func setStartsAtLogin(_ on: Bool) throws {
        let files = FileManager.default
        let text = MacService.plist(program: MacService.program.path)
        if on {
            try files.createDirectory(at: MacService.loginPlist.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: MacService.loginPlist, atomically: true, encoding: .utf8)
            try? files.removeItem(at: MacService.heldPlist)
        } else {
            try files.createDirectory(at: MacService.folder, withIntermediateDirectories: true)
            try text.write(to: MacService.heldPlist, atomically: true, encoding: .utf8)
            try? files.removeItem(at: MacService.loginPlist)
        }
    }

    /// Loads the service into launchd and starts it; with `restart`, the running one is stopped first (to run
    /// the file just installed). A Mac whose service is system-wide (a launch daemon) is left to launchd.
    static func load(restart: Bool) {
        let files = FileManager.default
        guard MacService.installedVersion != nil else { return }
        if files.fileExists(atPath: MacService.systemPlist) { return }
        retireOldRegistration()
        // The first time, it is set to start at login; after that the choice made in Settings stands.
        if !files.fileExists(atPath: MacService.loginPlist.path), !files.fileExists(atPath: MacService.heldPlist.path) {
            try? setStartsAtLogin(true)
        }
        let plist = files.fileExists(atPath: MacService.loginPlist.path) ? MacService.loginPlist : MacService.heldPlist
        // Written again if the program moved (another user folder) or the job's shape changed with a version.
        let wanted = MacService.plist(program: MacService.program.path)
        if (try? String(contentsOf: plist, encoding: .utf8)) != wanted { try? wanted.write(to: plist, atomically: true, encoding: .utf8) }
        let domain = "gui/\(getuid())"
        let target = domain + "/" + MacService.label
        if restart {
            _ = try? Kapitsa.runSync("/bin/launchctl", ["bootout", target], timeout: 5)
        }
        // bootout returns before the job is gone, so loading is tried a few times.
        for _ in 0..<10 {
            if let answer = try? Kapitsa.runSync("/bin/launchctl", ["bootstrap", domain, plist.path], timeout: 5), answer.code == 0 { break }
            if !restart, MacService.loaded { break }
            usleep(300_000)
        }
        _ = try? Kapitsa.runSync("/bin/launchctl", ["kickstart", target], timeout: 5)
    }

    /// Stops the service and starts it again.
    static func restart() { load(restart: true) }

    /// Takes back the launch agent an earlier Tokenmeter registered from inside the app (it has the same
    /// label, and its program is gone from the app).
    private static func retireOldRegistration() {
        let key = "serviceMovedOutOfApp"
        guard !Prefs.defaults.bool(forKey: key) else { return }
        Prefs.defaults.set(true, forKey: key)
        try? SMAppService.agent(plistName: MacService.plistName).unregister()
        _ = try? Kapitsa.runSync("/bin/launchctl", ["bootout", "gui/\(getuid())/\(MacService.label)"], timeout: 5)
    }
}
