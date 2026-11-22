import AppKit
import Foundation

/// Whether this app does the work itself or shows Tokenmeter's background service (see ServiceMirror), decided
/// once at launch before any store starts.
///
/// The work has one owner, whoever holds `WorkLock`. With "Use the Background Service" on, the app shows the
/// service when it answers. Whatever the setting, an app that finds the work already taken (the service started
/// at login or by hand) shows that one rather than count every request twice.
enum ClientMode {
    static let preferenceKey = "useBackgroundService"

    /// The preview setting in Settings › General; it takes effect at the next launch.
    static var preferred: Bool { Prefs.defaults.bool(forKey: preferenceKey) }

    /// What Settings says about how this launch went, when it isn't what the setting asks.
    nonisolated(unsafe) private(set) static var note: String?

    @MainActor static func decide() {
        ServiceLink.port = StatusEndpoint.port
        if preferred, ServiceLink.serviceAnswers() {
            ServiceLink.isClient = true
            return
        }
        if WorkLock.take() {
            if preferred {
                note = "The background service didn't answer on port \(String(ServiceLink.port)), so Tokenmeter is doing the work itself this time."
            }
            return
        }
        ServiceLink.isClient = true
        if !preferred {
            note = "Tokenmeter's background service (\(WorkLock.holder ?? "another process")) already watches this Mac, so this window shows its figures."
        }
    }

    /// Starts the link: the window's visibility tells the service how often to look.
    @MainActor static func start(watched: @escaping @MainActor () -> Bool) {
        ServiceClient.shared.isWatched = watched
        ServiceClient.shared.start()
    }
}
