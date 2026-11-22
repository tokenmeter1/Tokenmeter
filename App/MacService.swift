import Foundation

/// Tokenmeter's background service on a Mac: the `tokenmeter serve` build of Package.swift (the same service as
/// on Linux), run by launchd in the user's session so the proxies, agent reports, MCP and the status endpoint
/// keep answering while Tokenmeter.app is closed. The names here are shared by the app, which registers it, and
/// the service, which reports whether it starts at login.
enum MacService {
    /// The launchd label, and the agent's plist inside Tokenmeter.app (Contents/Library/LaunchAgents) that
    /// `SMAppService.agent(plistName:)` registers.
    static let label = "io.github.tokenmeter1.tokenmeter.service"
    static let plistName = label + ".plist"
    /// The service's program inside Tokenmeter.app, next to the app's own.
    static let executable = "tokenmeter-service"
    /// The app's settings domain, which the service shares: the service inside Tokenmeter.app has the app's
    /// bundle and so its domain already; one built and started by hand asks for it by name.
    static let appDomain = "io.github.tokenmeter1.tokenmeter"

    #if os(macOS)
    /// Whether launchd has the agent in this login session (registered by the app, or put in place by hand).
    static var registeredAtLogin: Bool {
        guard let answer = try? Kapitsa.runSync("/bin/launchctl", ["print", "gui/\(getuid())/\(label)"], timeout: 3) else { return false }
        return answer.code == 0
    }
    #endif
}
