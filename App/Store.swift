import AppKit
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case welcome, home, insights, usage, performance, models, sessions, lab, room, gizmo, setup, agents, mesh, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .welcome: return "Welcome"
        case .home: return "Monitor"
        case .insights: return "Insights"
        case .usage: return "Usage"
        case .performance: return "Performance"
        case .models: return "Models"
        case .sessions: return "Sessions"
        case .lab: return "Tuning Lab"
        case .gizmo: return "Gizmo"
        case .room: return "Machine Room"
        case .setup: return "Setup"
        case .agents: return "Agents"
        case .mesh: return "Mesh"
        case .settings: return "Settings"
        }
    }
    var symbol: String {
        switch self {
        case .welcome: return "flag"
        case .home: return "waveform.path.ecg"
        case .insights: return "lightbulb"
        case .usage: return "chart.bar.xaxis"
        case .performance: return "speedometer"
        case .models: return "square.stack.3d.up"
        case .sessions: return "timeline.selection"
        case .lab: return "flask"
        case .gizmo: return "star.circle"
        case .room: return "shippingbox"
        case .setup: return "arrow.triangle.branch"
        case .agents: return "terminal"
        case .mesh: return "point.3.connected.trianglepath.dotted"
        case .settings: return "gearshape"
        }
    }
    /// The sidebar group; nil for the pages at the top.
    var section: String? { self == .settings || self == .agents || self == .mesh || self == .setup ? "App" : nil }
    /// The pages ⌘1 to ⌘9 open, in the sidebar's order (Welcome, Models, Setup, Agents and Mesh have no number).
    static var numbered: [Page] { allCases.filter { $0 != .welcome && $0 != .models && $0 != .setup && $0 != .agents && $0 != .mesh } }
    static let sections = ["App"]
}

/// A row of the main window's sidebar.
enum SidebarItem: Hashable {
    case page(Page)
    case engine(UUID)
    /// An engine saved on another machine's Tokenmeter: that machine's address as it was added, and the
    /// engine's id there.
    case remoteEngine(machine: String, id: String)
    /// A machine of the Machines section: "here" for this Mac, else the address it was added by under Other Machines.
    case server(String)
}

/// App-wide state shared by the main window and the menu bar.
@MainActor
final class AppStore: ObservableObject {
    static let shared = AppStore()

    /// Choosing a page, from the sidebar, the Go menu or a link, leaves any engine's page.
    @Published var page = Page.home { didSet { engine = nil; remoteEngine = nil; server = nil } }
    /// The saved engine whose Usage the main window shows instead of `page`; nil for none.
    @Published var engine: UUID? { didSet { if engine != nil { remoteEngine = nil; server = nil } } }
    /// An engine saved on another machine, whose read-only page the main window shows instead; nil for none.
    @Published var remoteEngine: RemoteEngine? { didSet { if remoteEngine != nil { server = nil } } }
    /// The machine of the Machines section whose page the main window shows instead ("here" or an address); nil for none.
    @Published var server: String?

    struct RemoteEngine: Hashable {
        /// The machine's address as it was added under Other Machines, and the engine's id on that machine.
        let machine: String
        let id: String
    }
    /// The command palette is open (⌘K, or the search glass at the bottom of the sidebar).
    @Published var paletteOpen = false
    /// Connect an Agent was asked for from the Monitor or the palette: the Agents settings open its sheet.
    @Published var connectAgentAsked = false
    /// Where Connect an Agent opens: "docker" or "remote" when Insights found a caller that isn't named, else here.
    var connectAgentPlace = ""
    /// A task the Doctor linked to: the Sessions page opens its session, then clears it.
    @Published var taskAsked: DoctorFinding.TaskLink?
    /// A stretch picked on the Machine Room's replay to send again ("Test a Workload Like This"): the Tuning Lab sets
    /// a workload test up for it, and clears it once started or cancelled.
    @Published var workloadAsked: ClosedRange<Date>?
    /// The part of Settings to scroll to once it opens ("alerts", "machines"…, see SettingsIndex); nil once there.
    @Published var settingsPart: String?
    /// Bumped when Welcome is closed or brought back, so it is read again at once.
    @Published var setupRevision = 0
    /// Whether Welcome's row is in the sidebar: until it is closed or all its steps are done.
    @Published var welcomeShown = false
    /// Things to improve on the Setup page, for the dot by its row.
    @Published var setupImprove = 0
    /// Bumped by Replay the Tour (and the command palette's "tour"): Welcome shows the tour from its first step.
    @Published var tourAsked = 0
    @Published var notice = ""
    @Published var errorMessage: String?
    private var booted = false

    private init() {}

    func bootstrap() {
        guard !booted else { return }
        booted = true
        // The monitor refreshes less often while its window is closed, minimized or covered and no server is up.
        EngineMonitor.shared.isWatched = {
            NSApp.windows.contains { $0.canBecomeMain && $0.isVisible && $0.occlusionState.contains(.visible) }
        }
        // A window coming back on screen ends the slow wait at once, rather than at its next step.
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didBecomeMainNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in
                    if EngineMonitor.shared.isWatched() { EngineMonitor.shared.hurry() }
                }
            }
        }
        // A new install opens on Welcome; once it is closed or done, the window opens on the Monitor.
        Task { @MainActor in
            let welcome = await WelcomePage.read()
            self.welcomeShown = welcome.shown
            if welcome.shown, self.page == .home, self.engine == nil, self.remoteEngine == nil, self.server == nil { self.page = .welcome }
        }
        // The background service does the work; the app shows what it has and asks for more while seen.
        // Other machines are still read by the app itself, for the pages that list them.
        ClientMode.start { EngineMonitor.shared.isWatched() }
        FleetStore.shared.start()
    }

    func copy(_ text: String, _ message: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        notice = message
    }
}
