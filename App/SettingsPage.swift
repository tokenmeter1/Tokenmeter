import AppKit
import ServiceManagement
import SwiftUI

/// Settings, as a page of the main window: the title, a search field that finds any setting, and a row of buttons
/// for its six sections (SettingsIndex, the same sections the KDE window lists in its rail), then the chosen
/// section's form. Coding agents have their own page (AgentsPage).
struct SettingsPage: View {
    @AppStorage("settingsCategory") private var category = SettingsIndex.Section.general.rawValue
    @ObservedObject private var store = AppStore.shared
    @State private var query = ""
    @FocusState private var searching: Bool

    private var chosen: SettingsIndex.Section { SettingsIndex.Section(rawValue: category) ?? .general }
    private var matches: [SettingsIndex.Entry] { SettingsIndex.search(query, platform: .mac) }

    var body: some View {
        // One title and a row of buttons: the app's sidebar is the only sidebar.
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Settings").font(.system(size: TextLook.pt(28), weight: .bold))
                    Spacer()
                    searchField
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(SettingsIndex.Section.allCases, id: \.self) { item in sectionButton(item) }
                    }
                }
            }
            // Lined up with the forms' rows, which sit 20 points inside their own width.
            .padding(.horizontal, 20)
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.top, 28).padding(.bottom, 4)
            .frame(maxWidth: .infinity)
            Group {
                if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    results
                } else {
                    switch chosen {
                    case .general: GeneralSettings()
                    case .alerts: AlertSettings()
                    case .machines: MachineSettings()
                    case .proxy: ProxySettings()
                    case .gizmo: GizmoSettings()
                    case .about: AboutSettings()
                    }
                }
            }
            // The forms blend into the page instead of drawing their own background under the title bar.
            .scrollContentBackground(.hidden)
            .modifier(NoTopScrollEdge())
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        // The command palette or Getting set up asked for a part: its section, then the form scrolls to it.
        .onAppear(perform: followPart)
        .onChange(of: store.settingsPart) { followPart() }
    }

    private func followPart() {
        guard let part = store.settingsPart, let section = SettingsIndex.section(of: part, .mac) else { return }
        query = ""
        category = section.rawValue
    }

    private func sectionButton(_ item: SettingsIndex.Section) -> some View {
        let selected = query.isEmpty && chosen == item
        return Button { query = ""; category = item.rawValue } label: {
            Label(item.title, systemImage: item.symbol)
                .font(.sized(.callout).weight(selected ? .semibold : .regular))
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Capsule().fill(selected ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.05)))
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .contentShape(Capsule())
        }.buttonStyle(.plain)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Find a Setting", text: $query)
                .textFieldStyle(.plain).focused($searching)
                .onSubmit { if let first = matches.first { open(first) } }
                .onExitCommand { query = "" }
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
        .frame(width: 240)
    }

    /// While something is typed: the settings that match, each with its section; one opens its section on it.
    private var results: some View {
        let found = matches
        return Form {
            if found.isEmpty {
                Text("No setting matches “\(query)”.").foregroundStyle(.secondary)
            }
            ForEach(found, id: \.part) { entry in
                Button { open(entry) } label: {
                    HStack {
                        Text(entry.title)
                        Spacer()
                        Text(entry.section.title).font(.sized(.caption)).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.sized(.caption)).foregroundStyle(.tertiary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.formStyle(.grouped)
    }

    private func open(_ entry: SettingsIndex.Entry) {
        query = ""
        category = entry.section.rawValue
        store.settingsPart = entry.part
    }
}

/// macOS 26 and later blur scrolled content under the title bar; on a settings form that reads as an empty bar.
private struct NoTopScrollEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) { content.scrollEdgeEffectHidden(true, for: .top) } else { content }
    }
}

/// A section's form scrolls to the part the command palette, Getting set up or the search field asked for
/// (`.id(part)` on its rows), once it is showing.
struct RevealsSettingsPart: ViewModifier {
    /// The section this form shows: a part of another section is left for that section's form.
    let section: SettingsIndex.Section
    @ObservedObject private var store = AppStore.shared

    init(_ section: SettingsIndex.Section) { self.section = section }

    func body(content: Content) -> some View {
        ScrollViewReader { reader in
            content
                .onAppear { reveal(reader) }
                .onChange(of: store.settingsPart) { reveal(reader) }
        }
    }

    private func reveal(_ reader: ScrollViewProxy) {
        guard let part = store.settingsPart, SettingsIndex.section(of: part, .mac) == section else { return }
        DispatchQueue.main.async {
            withAnimation { reader.scrollTo(part, anchor: .top) }
            store.settingsPart = nil
        }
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

/// General: opening at login, Getting set up, the menu bar's speed and how long machine history is kept.
struct GeneralSettings: View {
    @State private var loginItem = SMAppService.mainApp.status == .enabled
    @State private var serviceOn = BackgroundAgent.enabled
    @AppStorage("menuBarSpeed", store: Prefs.defaults) private var menuBarSpeed = false
    @AppStorage(MachineHistoryLength.key, store: Prefs.defaults) private var machineHistoryDays = MachineHistoryLength.standard
    @AppStorage(TextLook.sizeKey, store: Prefs.defaults) private var textSize = TextLook.Size.standard.rawValue
    @AppStorage(TextLook.contrastKey, store: Prefs.defaults) private var highContrast = false
    /// The Monitor's Getting set up card is shown (see SetupChecklist).
    @State private var setupShown = false
    @ObservedObject private var store = AppStore.shared

    var body: some View {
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
                Toggle("Run in the Background", isOn: Binding(get: { serviceOn }, set: { on in
                    do { try BackgroundAgent.set(on) } catch { AppStore.shared.errorMessage = error.localizedDescription }
                    serviceOn = BackgroundAgent.enabled
                }))
                .disabled(!BackgroundAgent.bundled)
                LabeledContent("Now", value: ServiceLink.isClient ? "The background service does the work" : "This window does the work")
                if serviceOn != ServiceLink.isClient {
                    Button("Restart Tokenmeter") { ClientMode.relaunch() }
                }
                if BackgroundAgent.needsApproval {
                    Text("macOS asks you to allow it first, under Login Items.").font(.callout).foregroundStyle(.secondary)
                    Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                }
                if let note = ClientMode.note { Text(note).font(.callout).foregroundStyle(.secondary) }
            } header: {
                Text("Background Service")
            } footer: {
                Text(BackgroundAgent.bundled
                     ? "Tokenmeter's background service keeps the proxies, agent reports, MCP, the status endpoint, alerts and the history going while the window is closed or Tokenmeter has quit, and starts when you log in. This window only shows it, as on Linux. It is listed as Tokenmeter under Login Items."
                     : "This copy of Tokenmeter was built without its background service. Build it with build-library-app.sh to have it.")
            }
            .id("service")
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
            .id("menubar")
            Section {
                Picker("Text Size", selection: $textSize) {
                    ForEach(TextLook.Size.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented).fixedSize()
                Toggle("Higher Contrast", isOn: $highContrast)
            } header: {
                Text("Text")
            } footer: {
                Text("Small, Default or Large text on every page but the Machine Room's drawings. Higher Contrast draws the quieter second lines brighter.")
            }
            .id("text")
            Section {
                Stepper(value: $machineHistoryDays, in: MachineHistoryLength.range) {
                    LabeledContent("Keep Machine History", value: machineHistoryDays == 1 ? "1 day" : "\(machineHistoryDays) days")
                }
            } footer: {
                Text("A point a minute of memory pressure, swap, heat, power and processor use, so a slow request can be set against what the machine was doing at the time. 14 days take a few megabytes. Finished requests are kept for \(RequestLogStore.keepDays) days.")
            }
            .id("history")
        }.formStyle(.grouped).scrollContentBackground(.hidden)
        .modifier(RevealsSettingsPart(.general))
    }
}

/// Alerts: the notifications Tokenmeter sends.
struct AlertSettings: View {
    @AppStorage(AlertCenter.Key.serverDown.rawValue, store: Prefs.defaults) private var alertServerDown = false
    @AppStorage(AlertCenter.Key.memoryPressure.rawValue, store: Prefs.defaults) private var alertMemoryPressure = false
    @AppStorage(AlertCenter.Key.swapGrowth.rawValue, store: Prefs.defaults) private var alertSwapGrowth = false
    @AppStorage(AlertCenter.Key.tooHot.rawValue, store: Prefs.defaults) private var alertTooHot = false
    @AppStorage(AlertCenter.Key.diskFull.rawValue, store: Prefs.defaults) private var alertDiskFull = false
    @AppStorage(AlertCenter.Key.machineOffline.rawValue, store: Prefs.defaults) private var alertMachineOffline = false
    @AppStorage(AlertCenter.Key.insights.rawValue, store: Prefs.defaults) private var alertInsights = false
    @AppStorage(AlertCenter.Key.forecasts.rawValue, store: Prefs.defaults) private var alertForecasts = false

    var body: some View {
        Form {
            Section {
                Toggle("A Server Stops", isOn: alert($alertServerDown))
                Toggle("Memory Pressure Turns Critical", isOn: alert($alertMemoryPressure))
                Toggle("Swap Grows While a Model Is Working", isOn: alert($alertSwapGrowth))
                Toggle("A Machine Runs Hot or Throttles", isOn: alert($alertTooHot))
                Toggle("A Machine's Disk Is Nearly Full", isOn: alert($alertDiskFull))
                Toggle("Another Machine Stops Answering", isOn: alert($alertMachineOffline))
                Toggle("Insights Finds Something High Priority", isOn: alert($alertInsights))
                Toggle("A Trusted Forecast Is Made", isOn: alert($alertForecasts))
            } footer: {
                Text("Tokenmeter sends a notification when this happens. A server counts as stopped once it has been up for 30 seconds and then silent for 10; swap counts as growing when it gains 1 GB within a minute. A machine runs hot at 95 °C (CPU) or 90 °C (GPU), or when it throttles; a disk is nearly full under 5% or 10 GB free. Insights notifies once per finding (also the worth-knowing ones at Aggressive sensitivity), and a forecast only once at least 3 of its kind have been scored and 60% of them held. macOS asks for permission the first time.")
            }
            .id("alerts")
        }.formStyle(.grouped).scrollContentBackground(.hidden)
        .modifier(RevealsSettingsPart(.alerts))
    }

    /// An alert's switch, which asks macOS for permission to notify when it is turned on.
    fileprivate func alert(_ value: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue }, set: { on in
            value.wrappedValue = on
            if on { AlertCenter.requestPermission() }
        })
    }
}

/// Machines and Sharing: the status endpoint, what it shares, and the other machines this Mac watches.
struct MachineSettings: View {
    @AppStorage(StatusEndpoint.Key.enabled, store: Prefs.defaults) private var statusEndpoint = false
    @AppStorage(StatusEndpoint.Key.network, store: Prefs.defaults) private var statusNetwork = false
    @AppStorage(SharedHistory.key, store: Prefs.defaults) private var shareHistory = false
    @ObservedObject private var endpoint = StatusEndpoint.shared
    @ObservedObject private var fleet = FleetStore.shared
    @ObservedObject private var mesh = MeshStore.shared
    @State private var newMachine = ""
    /// Tokenmeter services the background service heard on the local network (`GET /mesh`).
    @State private var foundMachines: [FoundMachine] = []
    /// Why the last machine typed wasn't added, shown under the field until the address is edited.
    @State private var machineProblem: String?

    var body: some View {
        Form {
            Section {
                Toggle("Status Endpoint", isOn: $statusEndpoint)
                Toggle("Let Other Machines Read It", isOn: $statusNetwork).disabled(!statusEndpoint)
                Toggle("Share Usage History", isOn: $shareHistory).disabled(!statusEndpoint || !statusNetwork)
                    .help("Also lets those machines read this Mac's Usage and Performance history, so a Tokenmeter that has added this Mac can show it with its own.")
                if statusEndpoint {
                    LabeledContent("Address") {
                        Text("http://\(statusNetwork ? StatusEndpoint.machineName + ".local" : "127.0.0.1"):\(String(StatusEndpoint.port))/status")
                            .font(.sized(.callout).monospaced()).textSelection(.enabled)
                    }
                    LabeledContent("Command") {
                        Button("Copy Install Command") {
                            AppStore.shared.copy("sudo ln -sf \"\(Bundle.main.executablePath ?? "/Applications/Tokenmeter.app/Contents/MacOS/Tokenmeter")\" /usr/local/bin/tokenmeter",
                                                 "Paste the command in Terminal to install `tokenmeter`.")
                        }
                    }
                }
                if let problem = endpoint.problem { PortProblemRow(problem: problem) { endpoint.use(port: $0) } }
            } header: {
                Text("Status Endpoint")
            } footer: {
                Text("Lets other programs read Tokenmeter's figures: `/status` (JSON) and `/metrics` (Prometheus), and the `tokenmeter` command (`tokenmeter status`, `tokenmeter tps`). It is read-only and has no key. Other machines can read those two unless you switch that off, which also takes this Mac out of reach of its mesh. Share Usage History also hands machines outside its mesh this Mac's Usage and Performance history (tokens by day, model and client, and the log of finished requests); the machines of its mesh read it either way, and it is off unless you switch it on.")
            }
            .id("status")
            .onChange(of: statusEndpoint) { endpoint.apply() }
            .onChange(of: statusNetwork) { endpoint.apply() }
            Section {
                // Machines asking to join: allowed here once, they are in on every machine of the mesh.
                ForEach(waiting) { request in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(request.name) wants to join").fontWeight(.semibold)
                            Text(([request.addresses.first ?? "", "id \(String(request.id.prefix(8)))"] as [String])
                                .filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Button("Allow") { decide("allow", request.id) }.buttonStyle(.borderedProminent)
                        Button("Not Now") { decide("notNow", request.id) }
                        Button("Ignore") { decide("ignore", request.id) }
                    }
                }
                ForEach(fleet.peers) { peer in
                    HStack {
                        // The address always shows whole; the status gives way and truncates, whole on hover.
                        Text(peer.address).fixedSize().layoutPriority(1)
                        Spacer(minLength: 8)
                        let member = mesh.member(at: peer.address) != nil
                        let reached = peer.isOnline ? (peer.report?.host ?? "Online") + (!member && fleet.histories[peer.address] != nil ? " · shares usage history" : "")
                                                    : "No answer" + (peer.problem.map { ": " + $0 } ?? "")
                        let status = reached + meshNote(peer.address, member: member)
                        Text(status)
                            .font(.sized(.caption)).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.tail).help(status)
                        Button { fleet.remove(peer.address) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                    }
                }
                HStack {
                    TextField("Add a Machine", text: $newMachine, prompt: Text("studio.local"))
                        .onSubmit(addMachine)
                    Button("Add", action: addMachine).disabled(newMachine.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Join Its Mesh") {
                        decide("join", newMachine.trimmingCharacters(in: .whitespaces))
                        if machineProblem == nil { newMachine = "" }
                    }
                    .disabled(newMachine.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help("Asks the mesh that machine is in to let this Mac in. Someone allows it there, once.")
                }
                .onChange(of: newMachine) { machineProblem = nil }
                if let machineProblem { Text(machineProblem).font(.sized(.caption)).foregroundStyle(Tone.red) }
                // Tokenmeter services heard on the local network that aren't in this mesh.
                ForEach(foundMachines) { machine in
                    HStack {
                        Text(machine.name)
                        Spacer(minLength: 8)
                        Text("Found on this network · \(machine.address) · \(machine.members > 1 ? "in a mesh of \(machine.members)" : "in no mesh")")
                            .font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(1)
                        Button(machine.suggest == "join" ? "Join Its Mesh" : "Add") {
                            decide(machine.suggest == "join" ? "join" : "add", machine.address)
                            foundMachines.removeAll { $0.id == machine.id }
                        }
                    }
                }
                // Put away with Not Now or Ignore: either can be allowed after all, here or on any machine of the mesh.
                ForEach(putAway) { request in
                    HStack {
                        Text(request.name)
                        Spacer(minLength: 8)
                        Text(request.state == .ignored ? "Ignored" : "Not now").font(.sized(.caption)).foregroundStyle(.secondary)
                        Button("Allow After All") { decide("allow", request.id) }.buttonStyle(.borderless)
                    }
                }
            } header: {
                Text("Other Machines")
            } footer: {
                Text("Machines running Tokenmeter. Adding one puts it in this Mac's mesh: every machine of a mesh shows all the others, with their usage history and Machine Room recordings, and a machine added on one is added on all. Machines on the same local network find each other and are listed here to add; one on another network is added by its address. A machine can also ask from its side (Join Its Mesh there, or `tokenmeter join`); it then waits here until you allow it, once, on any machine of the mesh. Add a port after a colon if it isn't \(String(StatusReport.defaultPort)).")
            }
            .id("machines")
            // The service keeps the mesh; the window reads what it saved.
            .task {
                while !Task.isCancelled {
                    mesh.reloadIfStale()
                    foundMachines = await Self.found()
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                }
            }
            .onAppear {
                // The service answers other machines unless it was told not to; the switch shows that.
                if ServiceLink.isClient, Prefs.defaults.object(forKey: StatusEndpoint.Key.network) == nil { statusNetwork = true }
            }
        }.formStyle(.grouped).scrollContentBackground(.hidden)
        .modifier(RevealsSettingsPart(.machines))
    }

    /// The machines asking to join now, and the ones put away with Not Now or Ignore.
    private var waiting: [MeshRequest] {
        let now = Date().timeIntervalSince1970
        return mesh.state.requests.filter { $0.isOpen(at: now) }.sorted { $0.asked > $1.asked }
    }
    private var putAway: [MeshRequest] {
        let now = Date().timeIntervalSince1970
        return mesh.state.requests.filter { $0.state == .ignored || ($0.state == .later && !$0.isOpen(at: now)) }.sorted { $0.asked > $1.asked }
    }

    /// What a machine of the list is to this Mac's mesh, after its status.
    private func meshNote(_ address: String, member: Bool) -> String {
        if member { return " · in the mesh" }
        guard let asked = mesh.state.outgoing.first(where: { MeshLogic.same($0.address, address) }) else { return "" }
        switch asked.state {
        case .waiting: return " · waiting to be allowed there"
        case .asking: return " · being asked"
        case .old: return " · an earlier Tokenmeter, read only"
        }
    }

    /// One machine of `GET /mesh`'s `found`.
    struct FoundMachine: Decodable, Identifiable {
        let id: String
        let name: String
        let address: String
        let members: Int
        let suggest: String
    }
    private struct FoundAnswer: Decodable { let found: [FoundMachine] }

    /// What the service heard on the local network, asked off the main thread.
    private static func found() async -> [FoundMachine] {
        guard ServiceLink.isClient else { return [] }
        return await Task.detached {
            guard let answer = ServiceLink.request("GET", "/mesh"), answer.code == 200 else { return [] }
            return (try? JSONDecoder().decode(FoundAnswer.self, from: answer.body))?.found ?? []
        }.value
    }

    /// A decision about a machine asking to join, made by the service.
    private func decide(_ what: String, _ id: String) {
        machineProblem = ServiceLink.isClient ? ServiceLink.change("POST", "/mesh", json: [what: id])
                                              : "Tokenmeter's background service keeps the mesh, and it isn't running."
    }

    fileprivate func addMachine() {
        if let problem = fleet.add(newMachine) {
            machineProblem = problem
        } else {
            newMachine = ""
            machineProblem = nil
        }
    }
}

/// Proxy: ports that pass an app's requests on to a server and note who sent them.
struct ProxySettings: View {
    @ObservedObject private var proxy = ProxyStore.shared
    @State private var proxyPort = ""
    @State private var proxyTarget = ""
    /// This Mac's addresses, for the URLs of proxies open to Docker, VMs and the network.
    @State private var proxyAddresses: [String] = []

    var body: some View {
        Form {
            Section {
                ForEach(proxy.routes) { route in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(route.clientURL).font(.sized(.callout).monospaced()).textSelection(.enabled)
                            Image(systemName: "arrow.right").font(.sized(.caption)).foregroundStyle(.secondary)
                            Text(route.target).font(.sized(.callout).monospaced())
                            Spacer()
                            Button { AppStore.shared.copy(route.clientURL, "Proxy URL copied.") } label: { Image(systemName: "doc.on.doc") }
                                .buttonStyle(.borderless)
                            Button { proxy.remove(route.id) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                        }
                        Toggle("Open to Docker, VMs and Other Machines", isOn: Binding(get: { route.network },
                                                                                         set: { proxy.setNetwork(route.id, $0) }))
                            .toggleStyle(.switch).controlSize(.mini).font(.sized(.caption))
                        ForEach(route.networkURLs(proxyAddresses), id: \.self) { url in
                            HStack {
                                Text(url).font(.sized(.caption).monospaced()).textSelection(.enabled)
                                Button { AppStore.shared.copy(url, "Proxy URL copied.") } label: { Image(systemName: "doc.on.doc") }
                                    .buttonStyle(.borderless).controlSize(.small)
                            }
                        }
                        if route.network {
                            Text("Docker Desktop also reaches it at http://host.docker.internal:\(String(route.listenPort))/v1. A VM uses its bridge address, such as 192.168.64.1. Anyone on your local network can send requests through it to \(route.target).")
                                .font(.sized(.caption)).foregroundStyle(.secondary)
                        }
                        if let problem = proxy.problems[route.id] { PortProblemRow(problem: problem) { move(route.id, to: $0) } }
                    }
                }
                .onAppear { proxyAddresses = AgentNetwork.addresses() }
                HStack {
                    TextField("Listen on Port", text: $proxyPort, prompt: Text("9000")).frame(maxWidth: 190)
                    TextField("Server", text: $proxyTarget, prompt: Text("127.0.0.1:8080"))
                        .onSubmit(addProxy)
                    Button("Add", action: addProxy).disabled(proxyPort.isEmpty || proxyTarget.isEmpty)
                }
            } footer: {
                Text("Point an app at the proxy's address instead of the server's, and Tokenmeter passes its requests on unchanged while noting which app sent each, how long the first token took and how many tokens went by. That names the clients on the Usage page and counts use for servers that don't report it (Ollama, LM Studio). Nothing of the requests or answers is kept. A proxy answers this Mac only until you open it to Docker, VMs and other machines; then it also answers on the Mac's network addresses, to local and private addresses only.")
            }
            .id("proxy")
        }.formStyle(.grouped).scrollContentBackground(.hidden)
        .modifier(RevealsSettingsPart(.proxy))
    }

    fileprivate func move(_ id: UUID, to port: Int) {
        if let problem = proxy.move(id, to: port) { AppStore.shared.errorMessage = problem }
    }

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
}

/// Why a port couldn't be listened on, in red, with a button that moves to the free port it names.
struct PortProblemRow: View {
    let problem: PortProblem
    let use: (Int) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(problem.text).font(.sized(.caption)).foregroundStyle(Tone.red).fixedSize(horizontal: false, vertical: true)
            if let port = problem.suggestion, let action = problem.action {
                Button(action) { use(port) }.controlSize(.small)
            }
        }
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
            LabeledContent("Tokenmeter", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"))").id("about")
            LabeledContent("Its Own Footprint", value: footprintText).id("footprint")
            if let footprint, let slowest = footprint.slowestRefreshMs {
                LabeledContent("Slowest Refresh, Last 5 Minutes",
                               value: String(format: "%.0f ms", slowest) + (footprint.slowestEngine.map { " · \($0)" } ?? ""))
            }
            if let footprint {
                ForEach(footprint.notes, id: \.self) { note in
                    Text(note).font(.sized(.callout)).foregroundStyle(.orange)
                }
            }
            Text("A performance monitor for the inference servers on your Mac: \(EngineKind.allCases.map(\.displayName).formatted(.list(type: .and))). Tokenmeter is independent of those projects, and everything it counts stays on this Mac.")
                .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                Link("Tokenmeter on GitHub", destination: URL(string: "https://github.com/tokenmeter1/Tokenmeter")!)
            }.font(.sized(.callout))
        }
        .formStyle(.grouped).scrollContentBackground(.hidden)
        .modifier(RevealsSettingsPart(.about))
        .task {
            while !Task.isCancelled {
                footprint = SelfWatch.shared.footprint()
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }
}
