import AppKit
import Charts
import SwiftUI

struct MainWindow: View {
    @ObservedObject var store = AppStore.shared
    @ObservedObject var monitor = EngineMonitor.shared
    @ObservedObject var engines = EngineConfigStore.shared
    @ObservedObject var fleet = FleetStore.shared
    @ObservedObject var client = ServiceClient.shared
    @ObservedObject var drill = DrillMode.shared

    /// The sidebar's selection: a page, a saved engine, whose row opens that engine's Usage, or an engine saved
    /// on another machine, whose row opens what that machine says about it.
    private var selection: Binding<SidebarItem?> {
        Binding(get: {
                    if let server = store.server { return .server(server) }
                    if let remote = store.remoteEngine { return .remoteEngine(machine: remote.machine, id: remote.id) }
                    return store.engine.map { .engine($0) } ?? .page(store.page)
                },
                set: { item in
                    // During a drill only the pages it has a recording for open.
                    if drill.active {
                        guard case .page(let page) = item, DrillMode.pages.contains(page) else { return }
                    }
                    switch item {
                    case .page(let page): store.page = page
                    case .engine(let id): store.engine = id
                    case .remoteEngine(let machine, let id):
                        store.engine = nil
                        store.remoteEngine = AppStore.RemoteEngine(machine: machine, id: id)
                    case .server(let id):
                        store.engine = nil
                        store.remoteEngine = nil
                        store.server = id
                    case nil: break
                    }
                })
    }

    var body: some View {
        NavigationSplitView {
            List(selection: selection) {
                // Welcome has its row until it is closed or done, and while it is being looked at.
                ForEach(Page.allCases.filter { $0.section == nil && ($0 != .welcome || store.welcomeShown || store.page == .welcome) }, id: \.self) { row($0) }
                EnginesSection()
                ServersSection()
                ForEach(Page.sections, id: \.self) { section in
                    Section(section) {
                        ForEach(Page.allCases.filter { $0.section == section }, id: \.self) { row($0) }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { sidebarFooter }
            // The Machine Room's darker plate behind the page list.
            .scrollContentBackground(.hidden)
            .background(RoomColors.sidebar)
            .engineSheets()
            .shareSheet()
            .navigationSplitViewColumnWidth(min: 200, ideal: 215, max: 260)
        } detail: {
            VStack(spacing: 0) {
                // While one of Gizmo's incident drills is played, the striped bar that says it isn't your machines.
                DrillBar()
                // The service does the watching; while it doesn't answer, the pages show what it last said.
                if client.failing {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(RoomColors.amber)
                        Text(ClientMode.note ?? "Tokenmeter's service isn't answering, so nothing is being counted and these pages show what it last said.")
                            .font(.sized(.callout)).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 12)
                        Button("Start the Service") { Task.detached { _ = ClientMode.ensureRunning() } }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(RoomColors.surface)
                    Divider()
                }
                Group {
                    if let server = store.server {
                        ServerView(machine: server).id(server)
                    } else if let remote = store.remoteEngine {
                        RemoteEngineView(remote: remote).id(remote)
                    } else if let id = store.engine, let engine = engines.engines.first(where: { $0.id == id }) {
                        EngineView(engine: engine).id(engine.id)
                    } else {
                        switch store.page {
                        case .welcome: WelcomePage()
                        case .home: HomeView()
                        case .insights: InsightsView()
                        case .usage: UsageView()
                        case .performance: PerformanceView()
                        case .sessions: SessionsView()
                        case .lab: LabView()
                        case .gizmo: GizmoView()
                        case .room: MachineRoomView()
                        case .agents: AgentsPage()
                        case .mesh: MeshPage()
                        case .settings: SettingsPage()
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                // Every page on the Machine Room's navy ground.
                .background(RoomColors.background)
                // Gizmo in the corner of the pages (not the Machine Room or his own page): what is worth knowing
                // here, pointed at, and Explain mode (?). Settings › Gizmo › Gizmo on Pages says how often he speaks up.
                .gizmoDock(page: store.server == nil && store.remoteEngine == nil && store.engine == nil ? GizmoGuide.page(store.page.rawValue) : "")
                // Gizmo's card while a drill is played, over the bottom right of the page.
                .overlay(alignment: .bottomTrailing) { DrillCard() }
                if !store.notice.isEmpty {
                    Divider()
                    HStack {
                        Text(store.notice).font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(2)
                        Spacer()
                        Button { store.notice = "" } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).font(.sized(.caption))
                    }.padding(.horizontal, 16).padding(.vertical, 8)
                }
            }
        }
        .frame(minWidth: 1000, minHeight: 680)
        // ⌘K: find any model, machine, page, setting or action.
        .overlay { CommandPaletteOverlay() }
        .alert("Tokenmeter", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("OK") { store.errorMessage = nil }
        } message: { Text(store.errorMessage ?? "") }
    }

    /// The tag must be the outermost modifier: a list matches rows to its selection by it, and a modifier
    /// applied after it (such as a badge) hides it, which leaves every row unclickable.
    private func row(_ page: Page) -> some View {
        Label(page.title, systemImage: page.symbol)
            .opacity(drill.active && !DrillMode.pages.contains(page) ? 0.35 : 1)
            .tag(SidebarItem.page(page))
    }

    /// "Tokenmeter 0.8.53", or, when an update through the mesh replaced the service but not this app, both
    /// versions in amber, one under the other ("App 0.8.1", then "Service 0.8.53"), with what to do on hover.
    @ViewBuilder private var versionLabel: some View {
        let app = StatusReport.appVersion
        if let service = client.serviceVersion, service != app {
            Text(AppVersions.label(app: app, service: service))
                .font(.sized(.caption2)).foregroundStyle(Tone.amber).monospacedDigit()
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .help(AppVersions.explanation(app: app, service: service))
                .textSelection(.enabled)
        } else {
            Text("Tokenmeter \(app)")
                .font(.sized(.caption2)).foregroundStyle(.tertiary).monospacedDigit()
                .textSelection(.enabled)
        }
    }

    /// This Mac's servers that are up, then those of the connected machines (their Monitor cards), so a model
    /// loaded on another machine counts here too.
    private var sidebarFooter: some View {
        let online = monitor.servers.filter { $0.isUp && $0.hasModel }.map { (model: $0.model, machine: String?.none, tps: $0.generationTPS ?? 0) }
            + fleet.remoteCards.filter { $0.server.isServing }
                .map { (model: $0.server.model, machine: Optional($0.machineName), tps: $0.server.generationTPS ?? 0) }
        let throughput = online.map(\.tps).reduce(0, +)
        let title = online.count == 1 ? online[0].model + (online[0].machine.map { " on \($0)" } ?? "")
            : online.isEmpty ? "No Server Running" : "\(online.count) Servers Online"
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(online.isEmpty ? Color.secondary.opacity(0.5) : Tone.green).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.sized(.caption).weight(.medium)).lineLimit(1)
                    Text(online.isEmpty ? "Watching for servers" : String(format: "%.1f tok/s", throughput))
                        .font(.sized(.caption2)).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
            }
            // The app's version, from its Info.plist (build-library-app.sh writes it; StatusReport.releaseVersion
            // where there is none), the same one Settings and the status JSON give.
            // Beside it, the search glass that opens the command palette (⌘K).
            HStack(alignment: .bottom, spacing: 6) {
                versionLabel
                Spacer(minLength: 4)
                PaletteButton()
            }
        }.padding(12)
    }
}

// MARK: - Menu bar

/// The panel under the menu bar gauge: every server with its speed over the last minutes, then Gizmo.
struct MenuBarPanel: View {
    @ObservedObject var store = AppStore.shared
    @ObservedObject var monitor = EngineMonitor.shared
    @Environment(\.openWindow) private var openWindow
    /// Rows shown before the rest are summed up in one line.
    private static let limit = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Tokenmeter").font(.sized(.headline))
                Spacer()
                Text(String(format: "%.1f tok/s", monitor.totalThroughput)).font(.sized(.callout).monospacedDigit()).foregroundStyle(.secondary)
            }
            if monitor.servers.isEmpty {
                Text("No Server Running").font(.sized(.callout)).foregroundStyle(.secondary)
            }
            ForEach(monitor.servers.prefix(Self.limit)) { server in
                MenuBarServerRow(server: server, history: monitor.history) {
                    store.copy(server.apiURL, "API URL copied.")
                }
            }
            if monitor.servers.count > Self.limit {
                Text("and \(monitor.servers.count - Self.limit) more").font(.sized(.caption)).foregroundStyle(.secondary)
            }
            InsightsBanner(compact: true) { store.page = .insights; openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
            GizmoMenuSection()
            Divider()
            HStack(spacing: 12) {
                Button("Open Monitor") { store.page = .home; openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
                OpenSettingsButton()
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }.controlSize(.small)
        }
        .padding(14)
        .frame(width: 340)
        .roomPage()
    }
}

/// One server in the menu bar panel: its colour, model, engine and port, speed now and over time.
private struct MenuBarServerRow: View {
    let server: ServerSnapshot
    let history: [EngineMonitor.Sample]
    let copy: () -> Void

    var body: some View {
        let color = ServerPalette.color(for: server.placeKey)
        HStack(spacing: 8) {
            Circle().fill(server.isUp ? color : Color.secondary.opacity(0.4)).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(server.model).font(.sized(.callout).weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text("\(server.engine)  ·  :\(String(server.port))").font(.sized(.caption2)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            if server.isUp, server.generationTPS != nil {
                Chart(history) { sample in
                    LineMark(x: .value("Time", sample.time), y: .value("tok/s", sample.throughput[server.id] ?? 0))
                        .foregroundStyle(color).interpolationMethod(.monotone)
                }
                .chartXAxis(.hidden).chartYAxis(.hidden)
                .frame(width: 64, height: 20)
            }
            Text(server.isUp ? (server.generationTPS.map { String(format: "%.0f tok/s", $0) } ?? "Online") : server.status.label)
                .font(.sized(.caption).monospacedDigit()).foregroundStyle(server.isUp ? .primary : .secondary)
                .frame(minWidth: 58, alignment: .trailing)
            Button(action: copy) { Image(systemName: "doc.on.doc") }
                .buttonStyle(.borderless).font(.sized(.caption)).disabled(!server.isUp)
                .help("Copy \(server.apiURL)")
        }
    }
}

/// The menu bar item: the gauge, and the speed of every server together when that is switched on in Settings.
struct MenuBarLabel: View {
    @ObservedObject var monitor = EngineMonitor.shared
    @AppStorage("menuBarSpeed", store: Prefs.defaults) private var showSpeed = false

    var body: some View {
        let active = monitor.servers.contains(where: \.isUp)
        if showSpeed, active, monitor.totalThroughput >= 0.5 {
            Label { Text(String(format: "%.0f tok/s", monitor.totalThroughput)).monospacedDigit() }
                icon: { Image(nsImage: MenuBarIcon.image(active: true)) }
                .labelStyle(.titleAndIcon)
        } else {
            Image(nsImage: MenuBarIcon.image(active: active))
        }
    }
}

/// Gizmo in the menu bar: its latest line, today's stars and mission progress.
struct GizmoMenuSection: View {
    @ObservedObject private var gizmo = GizmoStore.shared
    @ObservedObject private var store = AppStore.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let rewards = gizmo.todayRewards
        Divider()
        VStack(alignment: .leading, spacing: 4) {
            if let speech = gizmo.state.speech {
                Text("Gizmo: “\(speech.text)”").font(.sized(.callout)).fixedSize(horizontal: false, vertical: true)
            }
            Text("\(rewards.blue + rewards.purple) stars · \(rewards.gold + gizmo.missionGoldToday) gold today")
                .font(.sized(.caption)).foregroundStyle(.secondary)
            if let board = gizmo.board {
                ForEach(board.missions) { mission in
                    Text(mission.completedAt != nil ? "✓ \(mission.title)"
                         : "\(mission.title): \(Int(mission.fraction(gizmo.missionInputs) * 100))%")
                        .font(.sized(.caption)).foregroundStyle(.secondary)
                }
            }
            Button("Open Gizmo") { store.page = .gizmo; openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
                .buttonStyle(.link).font(.sized(.caption))
        }
    }
}

/// The app icon's gauge as an 18-point menu bar template glyph: the needle rests at zero while idle and swings up,
/// with the value arc filled, while a model is running.
enum MenuBarIcon {
    static func image(active: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let center = NSPoint(x: 9, y: 9.8), start: CGFloat = 135, sweep: CGFloat = 270
            let needle = start + sweep * (active ? 0.72 : 0)
            NSColor.black.set()
            let dial = NSBezierPath()
            dial.appendArc(withCenter: center, radius: 7, startAngle: start, endAngle: start + sweep)
            dial.lineWidth = 1.8; dial.lineCapStyle = .round
            dial.stroke()
            if active {
                let fill = NSBezierPath()
                fill.appendArc(withCenter: center, radius: 7, startAngle: start, endAngle: needle)
                fill.lineWidth = 3.2; fill.lineCapStyle = .round
                fill.stroke()
            }
            let angle = needle * .pi / 180
            let hand = NSBezierPath()
            hand.move(to: center)
            hand.line(to: NSPoint(x: center.x + 5.2 * cos(angle), y: center.y + 5.2 * sin(angle)))
            hand.lineWidth = 1.8; hand.lineCapStyle = .round
            hand.stroke()
            NSBezierPath(ovalIn: NSRect(x: center.x - 1.6, y: center.y - 1.6, width: 3.2, height: 3.2)).fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in AppStore.shared.bootstrap() }
    }

    /// Usage is saved a few seconds after each request; whatever is still waiting is saved before quitting.
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            // Shown from the background service, which keeps the files: nothing of the app's own to save.
            guard !ServiceLink.isClient else { return }
            // What follows is from when the app could do the work itself; it no longer runs.
            UsageStore.shared.save(wait: true)
            Saver.shared.flush(wait: true)
            EngineMonitor.shared.saveMinutes(wait: true)
            MachineMonitor.shared.save(wait: true)
            RequestLogStore.shared.flush(wait: true)
            RoomRecorder.shared.flush(wait: true)
            ActivityStore.shared.save(wait: true)
            DoctorLog.shared.save(wait: true)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// Run with a command (`tokenmeter status`), the binary answers in the terminal and exits; otherwise it is the app.
#if !TESTING
@main
#endif
enum Launch {
    @MainActor static func main() {
        if CommandLineTool.handles(CommandLine.arguments) { exit(CommandLineTool.run(CommandLine.arguments)) }
        ClientMode.decide()
        TokenmeterApp.main()
    }
}

struct TokenmeterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var monitor = EngineMonitor.shared

    var body: some Scene {
        Window("Tokenmeter", id: "main") {
            // Every page wears the Machine Room's colours, whatever the Mac's appearance: the window is always
            // dark, so its sheets, alerts and controls match the Room's navy and `Tone` gives the Room's own colours.
            // (Only the window and the panel: the menu bar glyph keeps following the menu bar.)
            MainWindow().tint(RoomColors.blue).preferredColorScheme(.dark).textLook()
                // Opens where it was left, at the size it was left (see WindowFrame.swift).
                .background(WindowFrameKeeper())
        }
        .defaultSize(width: 1180, height: 800)
        .windowResizability(.contentMinSize)
        .commands {
            // Settings is a page of the main window, so ⌘, opens it there.
            CommandGroup(replacing: .appSettings) { OpenSettingsButton() }
            CommandMenu("Go") {
                Button("Search…") { AppStore.shared.paletteOpen.toggle() }
                    .keyboardShortcut("k", modifiers: .command)
                Divider()
                ForEach(Array(Page.numbered.enumerated()), id: \.element) { index, page in
                    Button(page.title) { AppStore.shared.paletteOpen = false; AppStore.shared.page = page }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                }
                Button(Page.agents.title) { AppStore.shared.paletteOpen = false; AppStore.shared.page = .agents }
                Button(Page.mesh.title) { AppStore.shared.paletteOpen = false; AppStore.shared.page = .mesh }
            }
        }
        MenuBarExtra {
            MenuBarPanel()
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)
    }
}
