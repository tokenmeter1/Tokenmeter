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

    #if os(macOS)
    /// The app's process, when Tokenmeter.app is open and doing the work itself: the service and the app
    /// mustn't both count the same requests or listen on the same ports.
    static func appDoingTheWork(excluding own: Int32 = getpid()) -> Int32? {
        SystemProcess.allPIDs().first { $0 != own && SystemProcess.name(of: $0) == "Tokenmeter" }
    }

    /// Whether launchd has the agent in this login session (registered by the app, or put in place by hand).
    static var registeredAtLogin: Bool {
        guard let answer = try? Kapitsa.runSync("/bin/launchctl", ["print", "gui/\(getuid())/\(label)"], timeout: 3) else { return false }
        return answer.code == 0
    }
    #endif
}
