import Foundation

/// How often the monitor refreshes: quickly while someone looks or a server is up, slowly otherwise.
extension Tests {
    @MainActor static func pace() {
        func asked(_ method: String, _ path: String, _ query: String = "") -> LocalRequest {
            LocalRequest(method: method, path: path, query: query, headers: [:], body: Data())
        }
        let monitor = EngineMonitor()
        expect(!monitor.watched, "nobody looks at a monitor nothing has asked")
        equal(monitor.currentInterval, EngineMonitor.idleInterval, "so it rests")

        monitor.noteAsked(asked("GET", "/status", "history=1&watch=0"))
        expect(!monitor.watched, "a reader that says nobody is looking (the tray icon, a folded widget) doesn't wake it")
        monitor.noteAsked(asked("GET", "/metrics"))
        monitor.noteAsked(asked("GET", "/usage"))
        monitor.noteAsked(asked("POST", "/v1/agent-reports"))
        expect(!monitor.watched, "nor does a scrape, another page's read or an agent's report")

        monitor.noteAsked(asked("GET", "/status", "history=1"))
        expect(monitor.watched, "the app asking for the status report is someone looking")
        equal(monitor.currentInterval, EngineMonitor.interval, "so it refreshes at the quick pace")

        let window = EngineMonitor()
        window.isWatched = { true }
        expect(window.watched, "a window on screen counts by itself")
    }
}
