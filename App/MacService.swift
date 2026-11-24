import Foundation

/// Tokenmeter's background service on a Mac: the `tokenmeter serve` build of Package.swift (the same service as
/// on Linux), run by launchd so counting, the proxies, agent reports, MCP and the status endpoint keep going
/// while Tokenmeter.app is closed, or on a Mac that has no Tokenmeter.app at all.
///
/// It lives outside the app, in `~/Library/Application Support/Tokenmeter/service`, so the same service package
/// serves a Mac with the app and one without, and an update can swap the file without touching the app. The
/// app puts its own copy there when none is installed or the installed one is older (see `BackgroundService`);
/// `Mac/install-service.sh` of the service package does the same on a Mac without the app. launchd starts it
/// from a launch agent in `~/Library/LaunchAgents` (at login), or from a launch daemon in
/// `/Library/LaunchDaemons` on a Mac nobody logs in to.
///
/// The names and places here are shared by the app, the service and the installer.
enum MacService {
    /// The launchd label, and the name of its plist.
    static let label = "io.github.tokenmeter1.tokenmeter.service"
    static let plistName = label + ".plist"
    /// The service's program inside Tokenmeter.app (Contents/MacOS), from where the app installs it.
    static let executable = "tokenmeter-service"
    /// The app's settings domain, which the service shares: it asks for it by name.
    static let appDomain = "io.github.tokenmeter1.tokenmeter"

    /// Whether version `a` is later than `b`, by their numbers ("0.7.13" is later than "0.7.9"). A part that
    /// isn't a number counts as 0, and a missing part too.
    static func newer(_ a: String, than b: String) -> Bool {
        func parts(_ version: String) -> [Int] { version.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 } }
        let one = parts(a), other = parts(b)
        for index in 0..<max(one.count, other.count) {
            let left = index < one.count ? one[index] : 0, right = index < other.count ? other[index] : 0
            if left != right { return left > right }
        }
        return false
    }

    /// The launchd job: the program with `serve`, started when it is loaded and again if it stops by accident.
    /// `user` names who it runs as, for a launch daemon (which launchd would otherwise run as root) and gives
    /// it that user's home.
    static func plist(program: String, user: String? = nil, home: String? = nil) -> String {
        func escaped(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        var lines = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
            "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">",
            "<plist version=\"1.0\"><dict>",
            "<key>Label</key><string>\(label)</string>",
            "<key>ProgramArguments</key><array><string>\(escaped(program))</string><string>serve</string></array>",
            "<key>RunAtLoad</key><true/>",
            "<key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>",
            "<key>ProcessType</key><string>Interactive</string>",
        ]
        if let user {
            lines.append("<key>UserName</key><string>\(escaped(user))</string>")
            if let home { lines.append("<key>EnvironmentVariables</key><dict><key>HOME</key><string>\(escaped(home))</string></dict>") }
        }
        lines.append("</dict></plist>")
        return lines.joined(separator: "\n") + "\n"
    }

    #if os(macOS)
    /// Where the service is installed, with a `version` file saying which one.
    static var folder: URL { AppPaths.support.appendingPathComponent("service") }
    static var program: URL { folder.appendingPathComponent("tokenmeter") }
    static var versionFile: URL { folder.appendingPathComponent("version") }
    /// The launch agent that starts it at login, the copy kept beside the program for when it isn't to start
    /// at login (the app then loads it from there when it opens), and the launch daemon of a Mac nobody logs in to.
    static var loginPlist: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/" + plistName)
    }
    static var heldPlist: URL { folder.appendingPathComponent(plistName) }
    static let systemPlist = "/Library/LaunchDaemons/" + plistName

    /// The version of the installed service, or nil when none is.
    static var installedVersion: String? {
        guard FileManager.default.isExecutableFile(atPath: program.path) else { return nil }
        return (try? String(contentsOf: versionFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// Whether the Mac starts it without anyone opening Tokenmeter: at login, or when the Mac starts.
    static var registeredAtLogin: Bool {
        FileManager.default.fileExists(atPath: loginPlist.path) || FileManager.default.fileExists(atPath: systemPlist)
    }

    /// Whether launchd has the job now, in this login session or system-wide.
    static var loaded: Bool {
        for target in ["gui/\(getuid())/\(label)", "system/\(label)"] {
            if let answer = try? Kapitsa.runSync("/bin/launchctl", ["print", target], timeout: 3), answer.code == 0 { return true }
        }
        return false
    }
    #endif
}
