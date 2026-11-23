import AppKit
import ServiceManagement
import SwiftUI

// The Mac's command palette (⌘K, or the search glass at the bottom of the sidebar) and the Getting set up card
// on the Monitor. What they find and list is shared with the KDE window: App/CommandPalette.swift and
// App/SetupChecklist.swift.

extension AppStore {
    /// Does an action of the command palette or the Getting set up card (see `CommandPalette.Item.action`).
    func perform(_ action: String) {
        let parts = action.split(separator: ":", maxSplits: 1).map(String.init)
        let kind = parts.first ?? "", rest = parts.count > 1 ? parts[1] : ""
        switch kind {
        case "page":
            page = rest == "monitor" ? .home : Page(rawValue: rest) ?? .home
        case "server":
            engine = nil
            remoteEngine = nil
            server = rest
        case "engine":
            if let id = UUID(uuidString: rest) { engine = id }
        case "settings":
            openSettings(part: rest)
        case "connect-agent":
            connectAgentAsked = true
            page = .agents
        case "add-engine":
            EngineConfigStore.shared.editing = .init(original: nil)
        case "lab":
            UserDefaults.standard.set(rest, forKey: "labServer")
            page = .lab
        case "copy":
            copy(rest, "Copied \(rest)")
        case "login":
            do {
                try SMAppService.mainApp.register()
                notice = "Tokenmeter now opens when you log in."
            } catch {
                errorMessage = error.localizedDescription
            }
            setupRevision += 1
        case "setup":
            SetupChecklist.show(true)
            setupRevision += 1
            page = .home
        default:
            break
        }
    }

    /// Settings on the section that holds a part (SettingsIndex), scrolled to it; "agents" is the Agents page.
    private func openSettings(part: String) {
        guard part != "agents" else { page = .agents; return }
        // Other Machines moved from Settings to the Mesh page.
        guard part != "machines" else { page = .mesh; return }
        if let section = SettingsIndex.section(of: part, .mac) {
            UserDefaults.standard.set(section.rawValue, forKey: "settingsCategory")
            settingsPart = part
        }
        page = .settings
    }
}

// MARK: - Command palette

/// Over the whole window while open: the field, then the matches in sections, the chosen one lit.
struct CommandPaletteOverlay: View {
    @ObservedObject private var store = AppStore.shared

    var body: some View {
        if store.paletteOpen {
            ZStack(alignment: .top) {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture { store.paletteOpen = false }
                CommandPalettePanel()
                    .padding(.top, 70)
                    .padding(.horizontal, 32)
            }
        }
    }
}

private struct CommandPalettePanel: View {
    @ObservedObject private var store = AppStore.shared
    @State private var query = ""
    @State private var results: [CommandPalette.Item] = []
    @State private var current = 0
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            field
            Divider().overlay(RoomColors.line)
            list
            Divider().overlay(RoomColors.line)
            Text("↑↓ move      ↩ open      ⌘1 to ⌘9 pages      esc close")
                .font(.sized(.caption)).foregroundStyle(RoomColors.muted)
                .padding(.horizontal, 22).padding(.vertical, 10)
        }
        .frame(maxWidth: 720)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(RoomColors.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(RoomColors.line))
        .shadow(color: .black.opacity(0.4), radius: 24, y: 8)
        .onAppear {
            search("")
            focused = true
        }
    }

    private var field: some View {
        HStack {
            TextField("Search models, machines, pages, settings and actions", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: TextLook.pt(18)))
                .focused($focused)
                .onSubmit { choose(current) }
                .onChange(of: query) { search(query) }
                .onKeyPress(.downArrow) { move(1); return .handled }
                .onKeyPress(.upArrow) { move(-1); return .handled }
                .onKeyPress(.tab) { move(1); return .handled }
                .onKeyPress(.escape) { store.paletteOpen = false; return .handled }
            Text("⌘K").font(.sized(.caption)).foregroundStyle(RoomColors.muted)
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    @ViewBuilder private var list: some View {
        if results.isEmpty {
            Text("Nothing matches “\(query)”.").foregroundStyle(RoomColors.muted).padding(22)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                            row(index: index, item: item)
                        }
                    }.padding(.vertical, 6)
                }
                .frame(maxHeight: 460)
                .fixedSize(horizontal: false, vertical: true)
                .onChange(of: current) { proxy.scrollTo(results.indices.contains(current) ? results[current].id : "", anchor: nil) }
            }
        }
    }

    @ViewBuilder private func row(index: Int, item: CommandPalette.Item) -> some View {
        let first: Bool = index == 0 || results[index - 1].group != item.group
        if first {
            Text(item.group.title.uppercased())
                .font(.system(size: TextLook.pt(10), weight: .bold)).kerning(0.9).foregroundStyle(RoomColors.muted)
                .padding(.leading, 22).padding(.top, index == 0 ? 4 : 10).padding(.bottom, 4)
        }
        CommandPaletteRow(item: item, lit: index == current)
            .id(item.id)
            .contentShape(Rectangle())
            .onTapGesture { choose(index) }
            .onHover { inside in if inside { current = index } }
    }

    private func search(_ text: String) {
        results = CommandPalette.search(text, platform: .mac)
        current = 0
    }

    private func move(_ by: Int) {
        guard !results.isEmpty else { return }
        current = (current + by + results.count) % results.count
    }

    private func choose(_ index: Int) {
        guard results.indices.contains(index) else { return }
        let action = results[index].action
        store.paletteOpen = false
        store.perform(action)
    }
}

private struct CommandPaletteRow: View {
    let item: CommandPalette.Item
    let lit: Bool

    private var dot: Color {
        switch item.tone {
        case "green": return RoomColors.green
        case "blue": return RoomColors.blue
        case "violet": return RoomColors.violet
        default: return RoomColors.grey
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(dot).frame(width: 8, height: 8)
            Text(item.title).foregroundStyle(RoomColors.ink).lineLimit(1)
            Text(item.detail).font(.sized(.caption)).foregroundStyle(RoomColors.muted).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Text(hint).font(.sized(.caption)).foregroundStyle(RoomColors.muted)
        }
        .padding(.horizontal, 20)
        .frame(height: 32)
        .background(lit ? RoomColors.blue.opacity(0.14) : Color.clear)
        .overlay(alignment: .leading) {
            if lit { Rectangle().fill(RoomColors.blue).frame(width: 3) }
        }
    }

    private var hint: String {
        if lit { return "↩" }
        return item.key.map { "⌘\($0)" } ?? ""
    }
}

/// The search glass beside the version label at the bottom of the sidebar.
struct PaletteButton: View {
    @ObservedObject private var store = AppStore.shared
    @State private var hovered = false

    var body: some View {
        Button { store.paletteOpen = true } label: {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").font(.sized(.caption))
                    .foregroundStyle(hovered ? RoomColors.ink : RoomColors.blue)
                Text("⌘K").font(.sized(.caption2)).foregroundStyle(RoomColors.muted)
            }
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(hovered ? RoomColors.ink.opacity(0.08) : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(RoomColors.line))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("Search models, machines, pages, settings and actions (⌘K)")
        .accessibilityLabel("Search")
    }
}

// MARK: - Getting set up

/// The checklist at the top of the Monitor, with Gizmo's line under it. Read again every few seconds, since its
/// steps are about files and settings that change elsewhere (a reporter installed, a machine added).
struct SetupCard: View {
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var gizmo = GizmoStore.shared
    @State private var answer: SetupChecklist.Answer?

    var body: some View {
        Group {
            if let answer, answer.shown {
                VStack(alignment: .leading, spacing: 12) {
                    checklist(answer).card()
                    if !answer.gizmo.isEmpty { voice(answer.gizmo) }
                }
            }
        }
        .task(id: store.setupRevision) {
            while !Task.isCancelled {
                answer = SetupChecklist.current(platform: .mac, startsAtLogin: SMAppService.mainApp.status == .enabled)
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func checklist(_ answer: SetupChecklist.Answer) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Getting set up · \(answer.done) of \(answer.total)").font(.sized(.headline))
                Spacer()
                Button("Hide") {
                    SetupChecklist.show(false)
                    store.setupRevision += 1
                }
                .buttonStyle(.borderless).font(.sized(.caption))
                .help("It comes back under Settings, General.")
            }
            ProgressView(value: Double(answer.done), total: Double(max(answer.total, 1))).tint(RoomColors.blue)
            ForEach(answer.steps) { step in stepRow(step) }
        }
    }

    private func stepRow(_ step: SetupChecklist.Step) -> some View {
        HStack(alignment: .top, spacing: 12) {
            mark(step).frame(width: 16, height: 16).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title)
                if !step.detail.isEmpty {
                    Text(step.detail).font(.sized(.caption)).foregroundStyle(RoomColors.muted)
                }
            }
            Spacer(minLength: 12)
            if !step.button.isEmpty { stepButton(step) }
        }
    }

    @ViewBuilder private func mark(_ step: SetupChecklist.Step) -> some View {
        if step.done {
            Image(systemName: "checkmark").font(.sized(.caption).weight(.bold)).foregroundStyle(RoomColors.green)
        } else {
            Circle().strokeBorder(step.primary ? RoomColors.amber : RoomColors.grey, lineWidth: 1.6)
        }
    }

    @ViewBuilder private func stepButton(_ step: SetupChecklist.Step) -> some View {
        let button = Button(step.button) { store.perform(step.action) }.frame(minWidth: 180)
        if step.primary {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }

    private func voice(_ line: String) -> some View {
        HStack(alignment: .center, spacing: 10) {
            GizmoAvatar(stage: gizmo.ledger.stage, mood: GizmoMood(today: gizmo.today.total, typical: gizmo.typicalDay),
                        accessories: gizmo.outfit)
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text("GIZMO").font(.system(size: TextLook.pt(10), weight: .bold)).kerning(0.8).foregroundStyle(RoomColors.green)
                Text(line).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: 640, alignment: .leading)
        .background(RoomColors.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(RoomColors.line))
    }
}
