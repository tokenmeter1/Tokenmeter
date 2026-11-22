import AppKit
import ServiceManagement
import SwiftUI

/// Settings, as a page of the main window: categories on the left, the chosen one's form on the right.
struct SettingsPage: View {
    enum Category: String, CaseIterable, Identifiable {
        case general, agents, gizmo, about
        var id: String { rawValue }
        var title: String {
            switch self {
            case .general: return "General"
            case .agents: return "Agents"
            case .gizmo: return "Gizmo"
            case .about: return "About"
            }
        }
        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .agents: return "terminal"
            case .gizmo: return "star.circle"
            case .about: return "info.circle"
            }
        }
    }

    @AppStorage("settingsCategory") private var category = Category.general.rawValue

    var body: some View {
        // One title and a row of tabs: the app's sidebar is the only sidebar.
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Settings").font(.system(size: 28, weight: .bold))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Category.allCases) { item in
                            let selected = category == item.rawValue
                            Button { category = item.rawValue } label: {
                                Label(item.title, systemImage: item.symbol)
                                    .font(.callout.weight(selected ? .semibold : .regular))
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(Capsule().fill(selected ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.05)))
                                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                                    .contentShape(Capsule())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            // Lined up with the forms' rows, which sit 20 points inside their own width.
            .padding(.horizontal, 20)
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.top, 28).padding(.bottom, 4)
            .frame(maxWidth: .infinity)
            Group {
                switch Category(rawValue: category) ?? .general {
                case .general: GeneralSettings()
                case .agents: AgentSettings()
                case .gizmo: GizmoSettings()
                case .about: AboutSettings()
                }
            }
            // The forms blend into the page instead of drawing their own background under the title bar.
            .scrollContentBackground(.hidden)
            .modifier(NoTopScrollEdge())
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

/// macOS 26 and later blur scrolled content under the title bar; on a settings form that reads as an empty bar.
private struct NoTopScrollEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) { content.scrollEdgeEffectHidden(true, for: .top) } else { content }
    }
}

/// "Settings…" in the app menu (⌘,) and the menu bar: opens the Settings page in the main window.
struct OpenSettingsButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Settings…") {
            AppStore.shared.page = .settings
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }.keyboardShortcut(",", modifiers: .command)
    }
}

struct GeneralSettings: View {
    @State private var loginItem = SMAppService.mainApp.status == .enabled
    @AppStorage("menuBarSpeed", store: Prefs.defaults) private var menuBarSpeed = false
    @AppStorage(AlertCenter.Key.serverDown.rawValue, store: Prefs.defaults) private var alertServerDown = false
    @AppStorage(AlertCenter.Key.memoryPressure.rawValue, store: Prefs.defaults) private var alertMemoryPressure = false
    @AppStorage(AlertCenter.Key.swapGrowth.rawValue, store: Prefs.defaults) private var alertSwapGrowth = false
    @AppStorage(AlertCenter.Key.tooHot.rawValue, store: Prefs.defaults) private var alertTooHot = false
    @AppStorage(AlertCenter.Key.diskFull.rawValue, store: Prefs.defaults) private var alertDiskFull = false
    @AppStorage(AlertCenter.Key.machineOffline.rawValue, store: Prefs.defaults) private var alertMachineOffline = false
    @AppStorage(AlertCenter.Key.insights.rawValue, store: Prefs.defaults) private var alertInsights = false
    @AppStorage(AlertCenter.Key.forecasts.rawValue, store: Prefs.defaults) private var alertForecasts = false
    @AppStorage(StatusEndpoint.Key.enabled, store: Prefs.defaults) private var statusEndpoint = false
    @AppStorage(StatusEndpoint.Key.network, store: Prefs.defaults) private var statusNetwork = false
    @AppStorage(SharedHistory.key, store: Prefs.defaults) private var shareHistory = false
    @AppStorage(MachineHistoryLength.key, store: Prefs.defaults) private var machineHistoryDays = MachineHistoryLength.standard
    @ObservedObject private var endpoint = StatusEndpoint.shared
    @ObservedObject private var fleet = FleetStore.shared
    @State private var newMachine = ""
    /// Why the last machine typed wasn't added, shown under the field until the address is edited.
    @State private var machineProblem: String?
    @ObservedObject private var proxy = ProxyStore.shared
    @State private var proxyPort = ""
    @State private var proxyTarget = ""
    /// This Mac's addresses, for the URLs of proxies open to Docker, VMs and the network.
    @State private var proxyAddresses: [String] = []
    /// The Monitor's Getting set up card is shown (see SetupChecklist).
    @State private var setupShown = false
    @ObservedObject private var store = AppStore.shared

    var body: some View {
        // Scrolled to a part when the command palette or Getting set up opened Settings on it.
        ScrollViewReader { reader in
            form
                .onAppear { reveal(reader) }
                .onChange(of: store.settingsPart) { reveal(reader) }
        }
    }

    private func reveal(_ reader: ScrollViewProxy) {
        guard let part = store.settingsPart else { return }
        DispatchQueue.main.async {
            withAnimation { reader.scrollTo(part, anchor: .top) }
            store.settingsPart = nil
        }
    }

    private var form: some View {
        Form {
            Section {
                Toggle("Open at Login", isOn: Binding(get: { loginItem }, set: { on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch { AppStore.shared.errorMessage = error.localizedDescription }
                    loginItem = SMAppService.mainApp.status == .enabled
                }))
            } footer: {
                Text("Tokenmeter keeps running in the menu bar when its window is closed.")
            }
            .id("login")
            Section {
                Toggle("Show Getting Set Up", isOn: Binding(get: { setupShown }, set: { on in
                    SetupChecklist.show(on)
                    setupShown = on
                    store.setupRevision += 1
                }))
            } footer: {
                Text("The checklist at the top of the Monitor: opening at login, servers, an agent, other machines and alerts, each ticking itself off. It puts itself away once all five are done.")
            }
            .id("monitor")
            .onAppear {
                setupShown = SetupChecklist.current(platform: .mac, startsAtLogin: SMAppService.mainApp.status == .enabled).shown
            }
            Section {
                Toggle("Show Speed in the Menu Bar", isOn: $menuBarSpeed)
            } footer: {
                Text("Shows the tokens per second of every server together next to the gauge while a model is writing.")
            }
            Section {
                Stepper(value: $machineHistoryDays, in: MachineHistoryLength.range) {
                    LabeledContent("Keep Machine History", value: machineHistoryDays == 1 ? "1 day" : "\(machineHistoryDays) days")
                }
            } footer: {
                Text("A point a minute of memory pressure, swap, heat, power and processor use, so a slow request can be set against what the machine was doing at the time. 14 days take a few megabytes. Finished requests are kept for \(RequestLogStore.keepDays) days.")
            }
            .id("history")
            Section {
                Toggle("A Server Stops", isOn: alert($alertServerDown))
                Toggle("Memory Pressure Turns Critical", isOn: alert($alertMemoryPressure))
                Toggle("Swap Grows While a Model Is Working", isOn: alert($alertSwapGrowth))
                Toggle("A Machine Runs Hot or Throttles", isOn: alert($alertTooHot))
                Toggle("A Machine's Disk Is Nearly Full", isOn: alert($alertDiskFull))
                Toggle("Another Machine Stops Answering", isOn: alert($alertMachineOffline))
                Toggle("Insights Finds Something High Priority", isOn: alert($alertInsights))
                Toggle("A Trusted Forecast Is Made", isOn: alert($alertForecasts))
            } header: {
                Text("Alerts")
            } footer: {
                Text("Tokenmeter sends a notification when this happens. A server counts as stopped once it has been up for 30 seconds and then silent for 10; swap counts as growing when it gains 1 GB within a minute. A machine runs hot at 95 °C (CPU) or 90 °C (GPU), or when it throttles; a disk is nearly full under 5% or 10 GB free. Insights notifies once per finding (also the worth-knowing ones at Aggressive sensitivity), and a forecast only once at least 3 of its kind have been scored and 60% of them held. macOS asks for permission the first time.")
            }
            .id("alerts")
            Section {
                Toggle("Status Endpoint", isOn: $statusEndpoint)
                Toggle("Let Other Machines Read It", isOn: $statusNetwork).disabled(!statusEndpoint)
                Toggle("Share Usage History", isOn: $shareHistory).disabled(!statusEndpoint || !statusNetwork)
                    .help("Also lets those machines read this Mac's Usage and Performance history, so a Tokenmeter that has added this Mac can show it with its own.")
                if statusEndpoint {
                    LabeledContent("Address") {
                        Text("http://\(statusNetwork ? StatusEndpoint.machineName + ".local" : "127.0.0.1"):\(String(StatusEndpoint.port))/status")
                            .font(.callout.monospaced()).textSelection(.enabled)
                    }
                    LabeledContent("Command") {
                        Button("Copy Install Command") {
                            AppStore.shared.copy("sudo ln -sf \"\(Bundle.main.executablePath ?? "/Applications/Tokenmeter.app/Contents/MacOS/Tokenmeter")\" /usr/local/bin/tokenmeter",
                                                 "Paste the command in Terminal to install `tokenmeter`.")
                        }
                    }
                }
                if let problem = endpoint.problem { Text(problem).font(.caption).foregroundStyle(Tone.red) }
            } header: {
                Text("Status Endpoint")
            } footer: {
                Text("Lets other programs read Tokenmeter's figures: `/status` (JSON) and `/metrics` (Prometheus), and the `tokenmeter` command (`tokenmeter status`, `tokenmeter tps`). It is read-only and has no key. It answers this Mac only, unless you let other machines read it, which another machine's Tokenmeter needs to show this one. Share Usage History also hands those machines this Mac's Usage and Performance history (tokens by day, model and client, and the log of finished requests); it is off unless you switch it on.")
            }
            .id("status")
            .onChange(of: statusEndpoint) { endpoint.apply() }
            .onChange(of: statusNetwork) { endpoint.apply() }
            Section {
                ForEach(fleet.peers) { peer in
                    HStack {
                        Text(peer.address)
                        Spacer()
                        Text(peer.isOnline ? (peer.report?.host ?? "Online") + (fleet.histories[peer.address] != nil ? " · shares usage history" : "") : "No answer")
                            .font(.caption).foregroundStyle(.secondary)
                        Button { fleet.remove(peer.address) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                    }
                }
                HStack {
                    TextField("Add a Machine", text: $newMachine, prompt: Text("studio.local"))
                        .onSubmit(addMachine)
                    Button("Add", action: addMachine).disabled(newMachine.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .onChange(of: newMachine) { machineProblem = nil }
                if let machineProblem { Text(machineProblem).font(.caption).foregroundStyle(Tone.red) }
            } header: {
                Text("Other Machines")
            } footer: {
                Text("Machines running Tokenmeter with their status endpoint open to other machines. Each shows on the Monitor with its GPU, memory, speed and servers, and one that shares its usage history joins Usage and Performance. Add a port after a colon if it isn't \(String(StatusReport.defaultPort)).")
            }
            .id("machines")
            Section {
                ForEach(proxy.routes) { route in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(route.clientURL).font(.callout.monospaced()).textSelection(.enabled)
                            Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                            Text(route.target).font(.callout.monospaced())
                            Spacer()
                            Button { AppStore.shared.copy(route.clientURL, "Proxy URL copied.") } label: { Image(systemName: "doc.on.doc") }
                                .buttonStyle(.borderless)
                            Button { proxy.remove(route.id) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                        }
                        Toggle("Open to Docker, VMs and Other Machines", isOn: Binding(get: { route.network },
                                                                                         set: { proxy.setNetwork(route.id, $0) }))
                            .toggleStyle(.switch).controlSize(.mini).font(.caption)
                        ForEach(route.networkURLs(proxyAddresses), id: \.self) { url in
                            HStack {
                                Text(url).font(.caption.monospaced()).textSelection(.enabled)
                                Button { AppStore.shared.copy(url, "Proxy URL copied.") } label: { Image(systemName: "doc.on.doc") }
                                    .buttonStyle(.borderless).controlSize(.small)
                            }
                        }
                        if route.network {
                            Text("Docker Desktop also reaches it at http://host.docker.internal:\(String(route.listenPort))/v1. A VM uses its bridge address, such as 192.168.64.1. Anyone on your local network can send requests through it to \(route.target).")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let problem = proxy.problems[route.id] { Text(problem).font(.caption).foregroundStyle(Tone.red) }
                    }
                }
                .onAppear { proxyAddresses = AgentNetwork.addresses() }
                HStack {
                    TextField("Listen on Port", text: $proxyPort, prompt: Text("9000")).frame(maxWidth: 190)
                    TextField("Server", text: $proxyTarget, prompt: Text("127.0.0.1:8080"))
                        .onSubmit(addProxy)
                    Button("Add", action: addProxy).disabled(proxyPort.isEmpty || proxyTarget.isEmpty)
                }
            } header: {
                Text("Proxy")
            } footer: {
                Text("Point an app at the proxy's address instead of the server's, and Tokenmeter passes its requests on unchanged while noting which app sent each, how long the first token took and how many tokens went by. That names the clients on the Usage page and counts use for servers that don't report it (Ollama, LM Studio). Nothing of the requests or answers is kept. A proxy answers this Mac only until you open it to Docker, VMs and other machines; then it also answers on the Mac's network addresses, to local and private addresses only.")
            }
            .id("proxy")
        }.formStyle(.grouped).scrollContentBackground(.hidden)
    }
}

extension GeneralSettings {
    fileprivate func addProxy() {
        guard let port = Int(proxyPort.trimmingCharacters(in: .whitespaces)) else {
            AppStore.shared.errorMessage = "The port to listen on is a number, such as 9000."
            return
        }
        if let problem = proxy.add(listenPort: port, target: proxyTarget) {
            AppStore.shared.errorMessage = problem
        } else {
            proxyPort = ""
            proxyTarget = ""
        }
    }

    fileprivate func addMachine() {
        if let problem = fleet.add(newMachine) {
            machineProblem = problem
        } else {
            newMachine = ""
            machineProblem = nil
        }
    }

    /// An alert's switch, which asks macOS for permission to notify when it is turned on.
    fileprivate func alert(_ value: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue }, set: { on in
            value.wrappedValue = on
            if on { AlertCenter.requestPermission() }
        })
    }
}

struct AboutSettings: View {
    /// What Tokenmeter itself costs this Mac, read when the tab opens and every ten seconds after.
    @State private var footprint: Footprint?

    private var footprintText: String {
        guard let footprint else { return "—" }
        return String(format: "%.1f%% of a core · %.0f MB · %d of %d files open", footprint.cpuPercent, footprint.memoryMB,
                      footprint.openFiles, footprint.fileLimit)
    }

    var body: some View {
        Form {
            LabeledContent("Tokenmeter", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"))")
            LabeledContent("Its Own Footprint", value: footprintText)
            if let footprint, let slowest = footprint.slowestRefreshMs {
                LabeledContent("Slowest Refresh, Last 5 Minutes",
                               value: String(format: "%.0f ms", slowest) + (footprint.slowestEngine.map { " · \($0)" } ?? ""))
            }
            if let footprint {
                ForEach(footprint.notes, id: \.self) { note in
                    Text(note).font(.callout).foregroundStyle(.orange)
                }
            }
            Text("A performance monitor for the inference servers on your Mac: \(EngineKind.allCases.map(\.displayName).formatted(.list(type: .and))). Tokenmeter is independent of those projects, and everything it counts stays on this Mac.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                Link("Tokenmeter on GitHub", destination: URL(string: "https://github.com/tokenmeter1/Tokenmeter")!)
            }.font(.callout)
        }
        .formStyle(.grouped).scrollContentBackground(.hidden)
        .task {
            while !Task.isCancelled {
                footprint = SelfWatch.shared.footprint()
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }
}
