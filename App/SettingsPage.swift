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
        // The command palette or Welcome asked for a part: its section, then the form scrolls to it.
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

/// A section's form scrolls to the part the command palette, Welcome or the search field asked for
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

/// General: opening at login, the background service, Welcome, the menu bar's speed, and Storage: what is kept on disk and for how long.
struct GeneralSettings: View {
    @State private var loginItem = SMAppService.mainApp.status == .enabled
    @State private var serviceAtLogin = BackgroundService.startsAtLogin
    @ObservedObject private var client = ServiceClient.shared
    @AppStorage("menuBarSpeed", store: Prefs.defaults) private var menuBarSpeed = false
    @AppStorage(TextLook.sizeKey, store: Prefs.defaults) private var textSize = TextLook.Size.standard.rawValue
    @AppStorage(TextLook.contrastKey, store: Prefs.defaults) private var highContrast = false
    /// Welcome is in the sidebar (see SetupChecklist).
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
                Toggle("Start the Service at Login", isOn: Binding(get: { serviceAtLogin }, set: { on in
                    do { try BackgroundService.setStartsAtLogin(on) } catch { AppStore.shared.errorMessage = error.localizedDescription }
                    serviceAtLogin = BackgroundService.startsAtLogin
                    store.setupRevision += 1
                }))
                .disabled(MacService.installedVersion == nil || FileManager.default.fileExists(atPath: MacService.systemPlist))
                LabeledContent("Now", value: client.connected ? "Running" : "Not answering")
                LabeledContent("App", value: "version " + StatusReport.appVersion)
                LabeledContent("Service", value: AppVersions.serviceText(running: client.serviceVersion, installed: MacService.installedVersion))
                if let service = client.serviceVersion ?? MacService.installedVersion, !service.isEmpty, service != StatusReport.appVersion {
                    Text(AppVersions.explanation(app: StatusReport.appVersion, service: service))
                        .font(.callout).foregroundStyle(Tone.amber)
                }
                Button("Restart the Service") {
                    Task.detached {
                        BackgroundService.restart()
                        _ = ClientMode.ensureRunning()
                    }
                }
                .disabled(MacService.installedVersion == nil)
                if let note = ClientMode.note { Text(note).font(.callout).foregroundStyle(.secondary) }
            } header: {
                Text("Background Service")
            } footer: {
                Text("Tokenmeter's service does the watching: counting, the Engine Proxies, agent reports, MCP, the status endpoint, alerts and the history, whether this window is open or not. This window only shows it, as on Linux. It is installed in ~/Library/Application Support/Tokenmeter/service, outside the app, so an update can replace it. With Start at Login off, it starts when Tokenmeter is opened and runs until you log out.")
            }
            .id("service")
            Section {
                Toggle("Show Welcome", isOn: Binding(get: { setupShown }, set: { on in
                    SetupChecklist.show(on)
                    setupShown = on
                    store.welcomeShown = on
                    store.setupRevision += 1
                }))
            } footer: {
                Text("The page a new install opens on: what Tokenmeter is for, and the service starting at login, servers, other machines, an agent and alerts, each ticking itself off. It leaves the sidebar once all five are done.")
            }
            .id("monitor")
            .onAppear {
                setupShown = SetupChecklist.current(platform: .mac, startsAtLogin: BackgroundService.startsAtLogin).shown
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
            StorageSettings().id("history")
            UpdatesSettings().id("updates")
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
                row("A Server Stops", .serverDown, $alertServerDown)
                row("Memory Pressure Turns Critical", .memoryPressure, $alertMemoryPressure)
                row("Swap Grows While a Model Is Working", .swapGrowth, $alertSwapGrowth)
                row("A Machine Runs Hot or Throttles", .tooHot, $alertTooHot)
                row("A Machine's Disk Is Nearly Full", .diskFull, $alertDiskFull)
                row("Another Machine Stops Answering", .machineOffline, $alertMachineOffline)
                row("Insights Finds Something High Priority", .insights, $alertInsights)
                row("A Trusted Forecast Is Made", .forecasts, $alertForecasts)
            } footer: {
                Text("Tokenmeter sends a notification when this happens, and the all clear once it has eased. A server counts as stopped once it has been up for 30 seconds and then silent for 10; swap counts as growing when it gains 1 GB within a minute. A machine runs hot at 95 °C (CPU) or 90 °C (GPU), or when it throttles; a disk is nearly full under 5% or 10 GB free. Insights notifies once per finding (also the worth-knowing ones at Aggressive sensitivity), and a forecast only once at least 3 of its kind have been scored and 60% of them held. macOS asks for permission the first time.")
            }
            .id("alerts")
            AlertRateSettings().id("rate")
            PhoneAlertSettings().id("phone")
            AlertChannelSettings().id("channels")
            HeartbeatSettings().id("heartbeat")
            OtherMachinesAlertSettings().id("everyMachine")
        }.formStyle(.grouped).scrollContentBackground(.hidden)
        .modifier(RevealsSettingsPart(.alerts))
    }

    /// One alert's switch, with how much it matters beside it.
    private func row(_ title: String, _ key: AlertCenter.Key, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: alert(value)) {
            HStack(spacing: 8) {
                Text(title)
                SeverityTag(label: key.severity.label)
            }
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

/// An alert's severity as a small outlined word: Critical red, Warning orange, Info blue, Clear green.
struct SeverityTag: View {
    let label: String

    private var tint: Color {
        switch label {
        case "Critical": return .red
        case "Warning": return .orange
        case "Clear": return .green
        default: return .blue
        }
    }

    var body: some View {
        Text(label)
            .font(.sized(.caption2).weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(tint, lineWidth: 1))
    }
}

/// Alerts › Rate Limit and Recent Alerts: at most so many alerts every so many minutes, which machine of the mesh
/// sends them, and the last ones with what happened to each. The service keeps the log; this asks it.
struct AlertRateSettings: View {
    @AppStorage(AlertThrottle.countKey, store: Prefs.defaults) private var count = AlertThrottle.defaultCount
    @AppStorage(AlertThrottle.minutesKey, store: Prefs.defaults) private var minutes = AlertThrottle.defaultMinutes
    @State private var recent: [Row] = []
    @State private var sender = ""
    @State private var senderIsHere = true

    /// One line of `GET /alerts/log`.
    struct Row: Decodable, Identifiable {
        let id: Int
        let time: Double
        let title: String
        let severity: String
        let resolved: Bool
        let machine: String?
        let outcomeText: String

        var tag: String { resolved ? "Clear" : (AlertSeverity(rawValue: severity) ?? .warning).label }
        var line: String { title + (machine.map { " (\($0))" } ?? "") + " · " + outcomeText }
        var when: String { Date(timeIntervalSince1970: time).formatted(date: .abbreviated, time: .shortened) }
    }

    var body: some View {
        Section {
            Stepper(value: $count, in: 1...60) { Text("At Most \(count) Alert\(count == 1 ? "" : "s")") }
            Stepper(value: $minutes, in: 0...60, step: 1) { Text(minutes == 0 ? "No Limit" : "Every \(Int(minutes)) Minute\(minutes == 1 ? "" : "s")") }
            ForEach(recent) { row in recentRow(row) }
        } header: {
            Text("Rate Limit and Recent Alerts")
        } footer: {
            Text(footer)
        }
        .onAppear(perform: load)
    }

    private func recentRow(_ row: Row) -> some View {
        HStack(spacing: 8) {
            Text(row.when).font(.sized(.caption).monospacedDigit()).foregroundStyle(.secondary)
            SeverityTag(label: row.tag)
            Text(row.line).font(.sized(.caption)).lineLimit(1).truncationMode(.tail).help(row.line)
        }
    }

    private var footer: String {
        let held = "Alerts that come faster are held, not dropped: when the time is up they go out together as one summary. 0 minutes sends each as it comes."
        guard !sender.isEmpty else { return held }
        if senderIsHere { return held + " This Mac sends the mesh's alerts; the others hand theirs to it." }
        return held + " \(sender) sends the mesh's alerts: this Mac hands its own to it, and sends them itself when it can't reach it. The rate limit and channels that count are \(sender)'s."
    }

    /// The log and the sender, from the service.
    private func load() {
        guard let answer = ServiceLink.request("GET", "/alerts/log?limit=8"), answer.code == 200,
              let log = try? JSONDecoder().decode(Log.self, from: answer.body) else { return }
        recent = log.entries
        sender = log.sender
        senderIsHere = log.sender == StatusReport.machineName
    }

    private struct Log: Decodable {
        let entries: [Row]
        let sender: String
    }
}

/// Alerts › On Your Phone: the ntfy topic each alert also goes to (App/PhoneAlerts.swift). The service sends them;
/// it reads the same settings.
struct PhoneAlertSettings: View {
    @AppStorage(PhoneAlerts.urlKey, store: Prefs.defaults) private var address = ""
    @AppStorage(PhoneAlerts.tokenKey, store: Prefs.defaults) private var token = ""
    @State private var typed = ""
    @State private var said: String?
    @State private var wrong = false
    @State private var sending = false

    var body: some View {
        Section {
            HStack {
                TextField("Topic", text: $typed, prompt: Text("https://ntfy.sh/your-topic"))
                    .onSubmit(save)
                Button("New Private Topic") {
                    typed = PhoneAlerts.newTopic()
                    save()
                }
            }
            SecureField("Access Token", text: $token, prompt: Text("Only for a ntfy server of your own"))
            HStack {
                Button(sending ? "Sending…" : "Send a Test", action: test).disabled(address.isEmpty || sending)
                if let said {
                    Text(said).font(.sized(.caption)).foregroundStyle(wrong ? Color.red : Color.secondary)
                }
            }
        } header: {
            Text("On Your Phone")
        } footer: {
            Text("Each alert above also goes to a ntfy topic, and the ntfy app on an iPhone or Android phone shows it, with a link to the web dashboard. Subscribe to the same topic in the app. A topic on ntfy.sh can be read by anyone who knows its name, so New Private Topic makes one nobody will guess; a ntfy server of your own can ask for an access token instead. Leave it empty to send nothing.")
        }
        .onAppear { typed = address }
    }

    /// Keeps the topic when it is one ntfy takes (or empty), and says why not otherwise.
    private func save() {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.isEmpty || PhoneAlerts.target(text) != nil else {
            said = "That isn't a topic's address: a server, then a topic of letters, digits, - and _."
            wrong = true
            return
        }
        address = text
        said = nil
    }

    private func test() {
        save()
        sending = true
        Task { @MainActor in
            let problem = await PhoneAlerts.test()
            sending = false
            wrong = problem != nil
            said = problem ?? "Sent. It should be on the phone now."
        }
    }
}

/// Alerts › Where Alerts Go: email, webhooks, Pushover and Gotify (App/AlertChannels.swift), each with its lowest
/// severity and quiet hours, and ntfy's. The service keeps them and their secrets, so this asks it: a secret is
/// sent once and never shown again.
struct AlertChannelSettings: View {
    /// One channel as `GET /settings` lists it, without its secret.
    struct Row: Decodable, Identifiable, Equatable {
        let id: String
        let kind: String
        let name: String
        let minSeverity: String
        let quietFrom: String?
        let quietTo: String?
        let summary: String
        let secretSet: Bool
        let status: String?
        let user: String?
    }

    private struct Answer: Decodable {
        let alertChannels: [Row]?
        let alertNtfyURL: String?
        let alertNtfyMinSeverity: String?
        let alertNtfyQuietFrom: String?
        let alertNtfyQuietTo: String?
    }

    @State private var rows: [Row] = []
    @State private var ntfy: Row?
    @State private var problem: String?
    @State private var kind = AlertChannel.Kind.email
    @State private var name = ""
    @State private var url = ""
    @State private var format = AlertChannel.Format.generic
    @State private var server = ""
    @State private var port = 587
    @State private var security = AlertChannel.Security.starttls
    @State private var from = ""
    @State private var to = ""
    @State private var user = ""
    @State private var secret = ""

    var body: some View {
        Section {
            if let ntfy { rules(ntfy) }
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(row.name).fontWeight(.semibold)
                        Spacer()
                        Button("Send a Test") { test(row.id) }
                        Button("Remove", role: .destructive) { change(["action": "remove", "id": row.id]) }
                    }
                    Text(line(row)).font(.sized(.caption)).foregroundStyle(.secondary).textSelection(.enabled)
                    if let status = row.status {
                        Text(status).font(.sized(.caption)).foregroundStyle(status.hasPrefix("Last try") ? Color.red : Color.secondary)
                    }
                    rules(row)
                }
            }
            adding
            if let problem {
                Text(problem).font(.sized(.caption)).foregroundStyle(.red)
            }
        } header: {
            Text("Where Alerts Go")
        } footer: {
            Text("Besides this Mac and ntfy, alerts can go by email, to a webhook (Slack, Discord, or plain JSON for your own tools), to Pushover or to Gotify. The service sends them, so they reach you from a machine with no screen. Each takes alerts from its lowest severity up, and in its quiet hours only Critical ones. Passwords and tokens are kept by the service and never shown again.")
        }
        .onAppear(perform: load)
    }

    private func line(_ row: Row) -> String {
        let kind = AlertChannel.Kind(rawValue: row.kind)?.title ?? row.kind
        let secret = row.secretSet ? "" : row.kind == "webhook" ? " · unsigned" : row.kind == "email" && row.user == nil ? "" : " · no token set"
        return kind + " · " + row.summary + secret
    }

    /// A channel's lowest severity and quiet hours ("ntfy" for the phone's topic).
    private func rules(_ row: Row) -> some View {
        ChannelRulesRow(row: row) { change in
            var body = change
            body["action"] = "update"
            body["id"] = row.id
            self.change(body)
        }
    }

    /// The new channel's fields, for its kind.
    @ViewBuilder private var adding: some View {
        Picker("Add", selection: $kind) {
            ForEach(AlertChannel.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        TextField("Name", text: $name, prompt: Text(kind.title))
        switch kind {
        case .webhook:
            TextField("Address", text: $url, prompt: Text("https://hooks.slack.com/services/…"))
            Picker("Format", selection: $format) {
                ForEach(AlertChannel.Format.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            SecureField("Signing Secret", text: $secret, prompt: Text("Optional"))
        case .pushover:
            TextField("User Key", text: $user, prompt: Text("From pushover.net"))
            SecureField("API Token", text: $secret, prompt: Text("An application's token, from pushover.net/apps"))
        case .gotify:
            TextField("Server", text: $url, prompt: Text("https://gotify.example.com"))
            SecureField("App Token", text: $secret, prompt: Text("From Gotify's Apps page"))
        case .email:
            TextField("Mail Server", text: $server, prompt: Text("smtp.gmail.com"))
            Picker("Security", selection: $security) {
                Text("STARTTLS").tag(AlertChannel.Security.starttls)
                Text("TLS").tag(AlertChannel.Security.tls)
                Text("None").tag(AlertChannel.Security.none)
            }
            .onChange(of: security) { _, value in port = value == .tls ? 465 : value == .starttls ? 587 : 25 }
            TextField("Port", value: $port, format: .number.grouping(.never))
            TextField("From", text: $from, prompt: Text("spark@example.com"))
            TextField("To", text: $to, prompt: Text("you@example.com, and others after commas"))
            TextField("User Name", text: $user, prompt: Text("If the server asks for one"))
            SecureField("Password", text: $secret, prompt: Text("An app password for Gmail or iCloud"))
        }
        HStack {
            Spacer()
            Button("Add \(kind.title)", action: add)
        }
    }

    private func add() {
        var body: [String: Any] = ["action": "add", "kind": kind.rawValue, "name": name, "secret": secret]
        switch kind {
        case .webhook: body["url"] = url; body["format"] = format.rawValue
        case .gotify: body["url"] = url
        case .pushover: body["user"] = user
        case .email:
            body["server"] = server; body["port"] = port; body["security"] = security.rawValue
            body["from"] = from; body["user"] = user
            body["to"] = to.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        if change(body) { name = ""; url = ""; server = ""; from = ""; to = ""; user = ""; secret = "" }
    }

    /// Sends a change to the service; true when it took it, else its reason shows.
    @discardableResult
    private func change(_ body: [String: Any]) -> Bool {
        guard let answer = ServiceLink.request("POST", "/alerts/channels", json: body) else {
            problem = "The service didn't answer. Is it running?"
            return false
        }
        guard answer.code == 200 else {
            problem = String(decoding: answer.body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return false
        }
        problem = nil
        show(answer.body)
        return true
    }

    private func test(_ id: String) {
        guard let answer = ServiceLink.request("POST", "/alerts/test", json: ["channel": id]), answer.code == 200 else {
            problem = "The service didn't send the test."
            return
        }
        problem = nil
        // What the channel said comes back with the settings a moment later (mail can take longer).
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            load()
        }
    }

    private func load() {
        guard let answer = ServiceLink.request("GET", "/settings"), answer.code == 200 else { return }
        show(answer.body)
    }

    private func show(_ body: Data) {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: body) else { return }
        rows = answer.alertChannels ?? []
        ntfy = (answer.alertNtfyURL ?? "").isEmpty ? nil
            : Row(id: "ntfy", kind: "ntfy", name: "ntfy", minSeverity: answer.alertNtfyMinSeverity ?? "info", quietFrom: answer.alertNtfyQuietFrom,
                  quietTo: answer.alertNtfyQuietTo, summary: "", secretSet: true, status: nil, user: nil)
    }
}

/// One channel's lowest severity and quiet hours, which go to the service as they change.
private struct ChannelRulesRow: View {
    let row: AlertChannelSettings.Row
    let change: ([String: Any]) -> Void
    @State private var quietFrom = ""
    @State private var quietTo = ""

    var body: some View {
        HStack(spacing: 8) {
            if row.id == "ntfy" { Text("ntfy").fontWeight(.semibold) }
            Picker("Lowest", selection: Binding(get: { row.minSeverity }, set: { change(["minSeverity": $0]) })) {
                Text("Info").tag("info")
                Text("Warning").tag("warning")
                Text("Critical").tag("critical")
            }
            .fixedSize()
            Text("Quiet").foregroundStyle(.secondary)
            TextField("From", text: $quietFrom, prompt: Text("23:00")).frame(width: 60)
                .onSubmit { change(["quietFrom": quietFrom, "quietTo": quietTo]) }
            Text("to").foregroundStyle(.secondary)
            TextField("To", text: $quietTo, prompt: Text("07:00")).frame(width: 60)
                .onSubmit { change(["quietFrom": quietFrom, "quietTo": quietTo]) }
        }
        .labelsHidden()
        .font(.sized(.caption))
        .onAppear { quietFrom = row.quietFrom ?? ""; quietTo = row.quietTo ?? "" }
        .onChange(of: row) { _, row in quietFrom = row.quietFrom ?? ""; quietTo = row.quietTo ?? "" }
    }
}

/// Alerts › Other Machines: another member's alerts, read and changed through this Mac's service (sealed between
/// the two, Linux/AlertRoutes.swift), and "Use These Channels on Every Machine". Shown only in a mesh.
struct OtherMachinesAlertSettings: View {
    private struct Machine: Decodable, Identifiable, Hashable { let id: String; let name: String; let here: Bool; let reachable: Bool }
    private struct Machines: Decodable { let machines: [Machine] }
    private struct CopyAnswer: Decodable {
        struct Row: Decodable { let name: String; let done: Bool; let problem: String? }
        let machines: [Row]
    }

    @State private var machines: [Machine] = []
    @State private var picked = ""
    /// The picked machine's settings, as `GET /settings` names them.
    @State private var theirs: [String: Any] = [:]
    @State private var problem: String?
    @State private var copied: String?
    @State private var copying = false

    private let switches: [(String, AlertCenter.Key)] = [
        ("A Server Stops", .serverDown), ("Memory Pressure Turns Critical", .memoryPressure), ("Swap Grows While a Model Is Working", .swapGrowth),
        ("A Machine Runs Hot or Throttles", .tooHot), ("A Machine's Disk Is Nearly Full", .diskFull),
        ("Another Machine Stops Answering", .machineOffline), ("Insights Finds Something High Priority", .insights), ("A Trusted Forecast Is Made", .forecasts),
    ]

    var body: some View {
        let others = machines.filter { !$0.here }
        if !others.isEmpty {
            Section {
                Picker("Machine", selection: $picked) {
                    Text("Choose a Machine").tag("")
                    ForEach(others) { Text($0.name + ($0.reachable ? "" : " (not answering)")).tag($0.id) }
                }
                .onChange(of: picked) { _, _ in theirs = [:]; problem = nil; ask("get", nil) }
                if !picked.isEmpty && !theirs.isEmpty {
                    ForEach(switches, id: \.1) { title, key in
                        Toggle(isOn: Binding(get: { theirs[key.rawValue] as? Bool == true }, set: { ask("settings", [key.rawValue: $0]) })) {
                            HStack(spacing: 8) {
                                Text(title)
                                SeverityTag(label: key.severity.label)
                            }
                        }
                    }
                    let count = theirs["alertRateCount"] as? Int ?? AlertThrottle.defaultCount
                    let minutes = (theirs["alertRateMinutes"] as? NSNumber)?.doubleValue ?? AlertThrottle.defaultMinutes
                    Text("Rate limit: " + AlertThrottle.Limit.clamped(count: count, minutes: minutes).text).foregroundStyle(.secondary)
                    ForEach(channelRows, id: \.id) { row in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(row.name).fontWeight(.semibold)
                                Text(row.line).font(.sized(.caption)).foregroundStyle(.secondary)
                                if let status = row.status {
                                    Text(status).font(.sized(.caption)).foregroundStyle(status.hasPrefix("Last try") ? Color.red : Color.secondary)
                                }
                            }
                            Spacer()
                            Button("Send a Test") { ask("test", ["channel": row.id]) }
                            Button("Remove", role: .destructive) { ask("channels", ["action": "remove", "id": row.id]) }
                        }
                    }
                    if channelRows.isEmpty && (theirs["alertNtfyURL"] as? String ?? "").isEmpty {
                        Text("No channel is set there, so it hands its alerts to the machine that sends for the mesh.").foregroundStyle(.secondary)
                    }
                }
                if let problem {
                    Text(problem).font(.sized(.caption)).foregroundStyle(.red)
                }
                HStack {
                    if let copied { Text(copied).font(.sized(.caption)).foregroundStyle(.secondary) }
                    Spacer()
                    Button(copying ? "Copying…" : "Use These Channels on Every Machine", action: copyToAll).disabled(copying)
                }
            } header: {
                Text("Other Machines")
            } footer: {
                Text("Another machine's alerts are kept by its own service; this Mac reads and changes them through the mesh. Use These Channels on Every Machine copies this Mac's channels, ntfy topic and rate limit, passwords and tokens included, to every machine of the mesh, sealed on the way. Each machine's switches stay its own.")
            }
        } else {
            EmptyView().onAppear(perform: load)
        }
    }

    private struct ChannelLine { let id: String; let name: String; let line: String; let status: String? }

    private var channelRows: [ChannelLine] {
        var rows: [ChannelLine] = []
        if let ntfy = theirs["alertNtfyURL"] as? String, !ntfy.isEmpty {
            rows.append(ChannelLine(id: "ntfy", name: "ntfy", line: ntfy, status: theirs["alertNtfyStatus"] as? String))
        }
        for channel in theirs["alertChannels"] as? [[String: Any]] ?? [] {
            let kind = AlertChannel.Kind(rawValue: channel["kind"] as? String ?? "")?.title ?? ""
            rows.append(ChannelLine(id: channel["id"] as? String ?? "", name: channel["name"] as? String ?? "",
                                    line: kind + " · " + (channel["summary"] as? String ?? ""), status: channel["status"] as? String))
        }
        return rows
    }

    private func load() {
        guard let answer = ServiceLink.request("GET", "/alerts/machines"), answer.code == 200,
              let list = try? JSONDecoder().decode(Machines.self, from: answer.body) else { return }
        machines = list.machines
    }

    /// Reads or changes the picked machine's alerts; a test's answer shows a moment later.
    private func ask(_ action: String, _ fields: [String: Any]?) {
        guard !picked.isEmpty else { return }
        guard let answer = ServiceLink.request("POST", "/alerts/remote", json: ["machine": picked, "action": action, "fields": fields ?? [:]], timeout: 15) else {
            problem = "The service didn't answer. Is it running?"
            return
        }
        guard answer.code == 200, let settings = (try? JSONSerialization.jsonObject(with: answer.body)) as? [String: Any] else {
            problem = String(decoding: answer.body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return
        }
        problem = nil
        theirs = settings
        if action == "test" {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                ask("get", nil)
            }
        }
    }

    private func copyToAll() {
        copying = true
        defer { copying = false }
        guard let answer = ServiceLink.request("POST", "/alerts/copy", json: [:], timeout: 60) else {
            copied = "The service didn't answer."
            return
        }
        guard answer.code == 200, let result = try? JSONDecoder().decode(CopyAnswer.self, from: answer.body) else {
            copied = String(decoding: answer.body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return
        }
        copied = result.machines.map { $0.done ? "\($0.name) now uses these channels." : "\($0.name): not copied. \($0.problem ?? "")" }.joined(separator: " ")
        if !picked.isEmpty { ask("get", nil) }
    }
}

/// Alerts › Heartbeat: an address at a monitoring service of your own that the service calls every 5 minutes,
/// so that service says when this machine stops (App/AlertChannels.swift).
struct HeartbeatSettings: View {
    @State private var address = ""
    @State private var status: String?
    @State private var problem: String?

    private struct Answer: Decodable {
        let alertHeartbeatURL: String?
        let alertHeartbeatStatus: String?
    }

    var body: some View {
        Section {
            TextField("Address", text: $address, prompt: Text("https://hc-ping.com/your-check"))
                .onSubmit(save)
            if let line = problem ?? status {
                Text(line).font(.sized(.caption)).foregroundStyle(problem != nil || line.contains(": ") ? Color.red : Color.secondary)
            }
        } header: {
            Text("Heartbeat")
        } footer: {
            Text("No alert can say that the machine itself lost power. Give the address of a check at a monitoring service (healthchecks.io, Uptime Kuma's push monitor, Better Stack) and the service calls it every 5 minutes; when the calls stop, that service tells you. Each machine calls its own.")
        }
        .onAppear { load() }
    }

    private func save() {
        guard let answer = ServiceLink.request("POST", "/settings", json: [AlertHeartbeat.key: address.trimmingCharacters(in: .whitespacesAndNewlines)]) else {
            problem = "The service didn't answer. Is it running?"
            return
        }
        problem = answer.code == 200 ? nil : String(decoding: answer.body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            load()
        }
    }

    private func load() {
        guard let answer = ServiceLink.request("GET", "/settings"), answer.code == 200,
              let settings = try? JSONDecoder().decode(Answer.self, from: answer.body) else { return }
        if address.isEmpty { address = settings.alertHeartbeatURL ?? "" }
        status = (settings.alertHeartbeatURL ?? "").isEmpty ? nil : settings.alertHeartbeatStatus
    }
}

/// Network › OpenTelemetry Export: the figures of `/metrics` sent to a collector of the user's own
/// (App/OTLP.swift). The service keeps the settings and does the sending (`GET` and `POST /otlp`).
struct OTLPSettings: View {
    @State private var answer: OTLPAnswer?
    @State private var address = ""
    @State private var headers = ""
    @State private var problem: String?

    private static let choices: [(seconds: Int, title: String)] = [(15, "15 seconds"), (30, "30 seconds"), (60, "Minute"), (300, "5 minutes")]

    var body: some View {
        let on = Binding<Bool>(get: { answer?.enabled ?? false }, set: { change(["enabled": $0]) })
        let every = Binding<Int>(get: { answer?.seconds ?? OTLPExport.usualSeconds }, set: { change(["seconds": $0]) })
        let names: [String] = answer?.headerNames ?? []
        let hint: String = names.isEmpty ? "x-honeycomb-team: your-key" : "Saved: " + names.joined(separator: ", ")
        return Section {
            Toggle("Send Metrics to a Collector", isOn: on).disabled((answer?.endpoint ?? "").isEmpty)
            TextField("Collector", text: $address, prompt: Text("http://localhost:4318"))
                .onSubmit { change(["endpoint": address.trimmingCharacters(in: .whitespacesAndNewlines)]) }
            SecureField("Headers", text: $headers, prompt: Text(hint))
                .onSubmit {
                    guard !headers.isEmpty else { return }
                    change(["headers": headers])
                    headers = ""
                }
            Picker("Send Every", selection: every) {
                ForEach(Self.choices, id: \.seconds) { choice in Text(choice.title).tag(choice.seconds) }
            }
            if !names.isEmpty {
                Button("Forget Headers") { change(["headers": ""]) }
            }
            if let line = problem ?? answer?.status {
                Text(line).font(.sized(.caption)).foregroundStyle(problem != nil || line.contains(": ") ? Color.red : Color.secondary)
            }
        } header: {
            Text("OpenTelemetry Export")
        } footer: {
            Text("Sends the figures of `/metrics` to a collector of your own (an OpenTelemetry Collector or Grafana Alloy, and through it Grafana, Datadog or Honeycomb) as OTLP over HTTP with a JSON body, under the same names, so one Grafana board reads either. Counts, speeds and sizes only: never a prompt, a reply or a client's name. This Mac's name and the model names are sent. Off until you switch it on; each machine sends its own.")
        }
        .onAppear { load() }
    }

    private func change(_ fields: [String: Any]) {
        guard let reply = ServiceLink.request("POST", "/otlp", json: fields) else {
            problem = "The service didn't answer. Is it running?"
            return
        }
        if reply.code == 200 {
            problem = nil
            answer = try? JSONDecoder().decode(OTLPAnswer.self, from: reply.body)
        } else {
            problem = String(decoding: reply.body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // What the first sending said shows a few seconds later.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 7_000_000_000)
            load()
        }
    }

    private func load() {
        guard let reply = ServiceLink.request("GET", "/otlp"), reply.code == 200,
              let now = try? JSONDecoder().decode(OTLPAnswer.self, from: reply.body) else { return }
        answer = now
        if address.isEmpty { address = now.endpoint }
    }
}

/// Network: the status endpoint and whether this Mac keeps to itself. Other machines and what they may read
/// are on the Mesh page.
struct MachineSettings: View {
    @AppStorage(StatusEndpoint.Key.enabled, store: Prefs.defaults) private var statusEndpoint = false
    @AppStorage(StatusEndpoint.Key.network, store: Prefs.defaults) private var statusNetwork = false
    @ObservedObject private var endpoint = StatusEndpoint.shared

    var body: some View {
        Form {
            Section {
                Toggle("Status Endpoint", isOn: $statusEndpoint)
                Toggle("Keep This Mac to Itself", isOn: Binding(get: { !statusNetwork }, set: { statusNetwork = !$0 })).disabled(!statusEndpoint)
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
                Text("Tokenmeter's figures can be read by other programs: `/status` (JSON) and `/metrics` (Prometheus), and by the `tokenmeter` command (`tokenmeter status`, `tokenmeter tps`). It is read-only and has no key, so anyone who can reach the port can read the model names, speeds and token counts. The machines of this Mac's mesh reach it the same way. Kept to itself, only this Mac can read it, and it is in no mesh.")
            }
            .id("status")
            .onChange(of: statusEndpoint) { endpoint.apply() }
            .onChange(of: statusNetwork) { endpoint.apply() }
            .onAppear {
                // The background service answers other machines unless it was told not to; the switch shows that.
                if ServiceLink.isClient, Prefs.defaults.object(forKey: StatusEndpoint.Key.network) == nil { statusNetwork = true }
            }
            OTLPSettings().id("otlp")
            Section {
                HStack {
                    Text("Adding machines, letting one in and what they may read are on the Mesh page now.")
                    Spacer(minLength: 8)
                    Button("Open Mesh") { AppStore.shared.page = .mesh }
                }
            } header: {
                Text("Other Machines")
            }
            .id("machines")
        }.formStyle(.grouped).scrollContentBackground(.hidden)
        .modifier(RevealsSettingsPart(.machines))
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
                            Button { AppStore.shared.copy(route.clientURL, "Engine Proxy URL copied.") } label: { Image(systemName: "doc.on.doc") }
                                .buttonStyle(.borderless)
                            Button { proxy.remove(route.id) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                        }
                        Toggle("Open to Docker, VMs and Other Machines", isOn: Binding(get: { route.network },
                                                                                         set: { proxy.setNetwork(route.id, $0) }))
                            .toggleStyle(.switch).controlSize(.mini).font(.sized(.caption))
                        ForEach(route.networkURLs(proxyAddresses), id: \.self) { url in
                            HStack {
                                Text(url).font(.sized(.caption).monospaced()).textSelection(.enabled)
                                Button { AppStore.shared.copy(url, "Engine Proxy URL copied.") } label: { Image(systemName: "doc.on.doc") }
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
            } header: {
                Text("Engine Proxy")
            } footer: {
                Text("Point an app at the Engine Proxy's address instead of the server's, and Tokenmeter passes its requests on unchanged while noting which app sent each, how long the first token took and how many tokens went by. That names the clients on the Usage page and counts use for servers that don't report it (Ollama, LM Studio). Nothing of the requests or answers is kept. An Engine Proxy answers this Mac only until you open it to Docker, VMs and other machines; then it also answers on the Mac's network addresses, to local and private addresses only.")
            }
            .id("proxy")
            MCPProxySection()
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
    @ObservedObject private var client = ServiceClient.shared
    /// What Tokenmeter itself costs this Mac, read when the tab opens and every ten seconds after.
    @State private var footprint: Footprint?

    private var footprintText: String {
        guard let footprint else { return "—" }
        return String(format: "%.1f%% of a core · %.0f MB · %d of %d files open", footprint.cpuPercent, footprint.memoryMB,
                      footprint.openFiles, footprint.fileLimit)
    }

    var body: some View {
        Form {
            LabeledContent("App", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"))").id("about")
            LabeledContent("Service", value: AppVersions.serviceText(running: client.serviceVersion, installed: MacService.installedVersion))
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

/// MCP Proxy: ports that pass an agent's MCP conversation on to its server and time each tool call.
struct MCPProxySection: View {
    @ObservedObject private var proxy = MCPProxyStore.shared
    @State private var name = ""
    @State private var target = ""
    @State private var addresses: [String] = []

    var body: some View {
        Section {
            ForEach(proxy.routes) { route in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(route.name).font(.sized(.callout).weight(.semibold))
                        Text(detail(route)).font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Button { AppStore.shared.copy(route.clientURL, "MCP Proxy URL copied.") } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.borderless)
                        Button { proxy.remove(route.id) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                    }
                    HStack {
                        Text(route.clientURL).font(.sized(.callout).monospaced()).textSelection(.enabled)
                        Image(systemName: "arrow.right").font(.sized(.caption)).foregroundStyle(.secondary)
                        Text(route.target).font(.sized(.callout).monospaced()).lineLimit(1).truncationMode(.middle)
                    }
                    Toggle("Open to Docker, VMs and Other Machines", isOn: Binding(get: { route.network },
                                                                                     set: { proxy.setNetwork(route.id, $0) }))
                        .toggleStyle(.switch).controlSize(.mini).font(.sized(.caption))
                    ForEach(route.networkURLs(addresses), id: \.self) { url in
                        HStack {
                            Text(url).font(.sized(.caption).monospaced()).textSelection(.enabled)
                            Button { AppStore.shared.copy(url, "MCP Proxy URL copied.") } label: { Image(systemName: "doc.on.doc") }
                                .buttonStyle(.borderless).controlSize(.small)
                        }
                    }
                    if let problem = proxy.problems[route.id] {
                        PortProblemRow(problem: problem) { port in
                            if let trouble = proxy.move(route.id, to: port) { AppStore.shared.errorMessage = trouble }
                        }
                    }
                }
            }
            .onAppear { addresses = AgentNetwork.addresses() }
            HStack {
                TextField("Server's Name", text: $name, prompt: Text("search")).frame(maxWidth: 190)
                TextField("Its URL", text: $target, prompt: Text("http://127.0.0.1:8931/mcp")).onSubmit(add)
                Button("Add", action: add).disabled(name.isEmpty || target.isEmpty)
            }
        } header: {
            Text("MCP Proxy")
        } footer: {
            Text("The same for a coding agent's tools. Give the agent the MCP Proxy's address instead of its MCP server's, and Tokenmeter passes everything on unchanged, sign-in and streams included, while timing each tool call: the tool, how long it took, how many bytes went each way and whether it failed. The agent is named by its own handshake. No arguments or results are kept. It works for any agent, with or without a reporter. For a server that is a local command, put tokenmeter mcp-wrap --name <server> -- in front of the command in the agent's settings.")
        }
        .id("mcpProxy")
    }

    private func detail(_ route: MCPRoute) -> String {
        guard let seen = proxy.seen[route.id], seen.calls > 0 else { return "No tool call has gone through it since Tokenmeter started." }
        var parts = ["\(seen.calls) \(seen.calls == 1 ? "call" : "calls")", CampusScene.toolTime(seen.seconds)]
        if seen.failed > 0 { parts.append("\(seen.failed) failed") }
        if !seen.client.isEmpty { parts.append(seen.client) }
        return parts.joined(separator: " · ")
    }

    private func add() {
        guard let port = proxy.freePort() else {
            AppStore.shared.errorMessage = "No free port was found for an MCP Proxy."
            return
        }
        if let problem = proxy.add(name: name, listenPort: port, url: target) {
            AppStore.shared.errorMessage = problem
        } else {
            name = ""
            target = ""
        }
    }
}
