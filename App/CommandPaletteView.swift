import AppKit
import ServiceManagement
import SwiftUI

// The Mac's command palette (⌘K, or the search glass at the bottom of the sidebar). What it finds and lists is
// shared with the KDE window: App/CommandPalette.swift.

extension AppStore {
    /// Does an action of the command palette or of Welcome (see `CommandPalette.Item.action`).
    func perform(_ action: String) {
        let parts = action.split(separator: ":", maxSplits: 1).map(String.init)
        let kind = parts.first ?? "", rest = parts.count > 1 ? parts[1] : ""
        // During one of Gizmo's incident drills only its pages open; another drill can be started.
        if DrillMode.shared.active {
            let opens = kind == "page" && DrillMode.pages.contains(Page(rawValue: rest) ?? .home)
            guard opens || kind == "drill" || kind == "copy" else { return }
        }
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
            connectAgentPlace = rest
            connectAgentAsked = true
            page = .agents
        case "add-engine":
            EngineConfigStore.shared.editing = .init(original: nil)
        case "pin-strip":
            PinnedStrip.shared.toggle()
        case "watch-live":
            LiveWatch.shared.set(on: true)
            page = .performance
        case "figure":
            // A figure found by its words: its page, with Gizmo pointing at it once the page has drawn.
            let pageId = String(rest.split(separator: ".").first ?? "")
            engine = nil
            remoteEngine = nil
            server = nil
            page = pageId == "monitor" ? .home : Page(rawValue: pageId) ?? .home
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 600_000_000)
                GizmoDock.shared.show(figure: rest)
            }
        case "gizmo-explain":
            GizmoDock.shared.explain(true)
        case "gizmo-presence":
            if let presence = GizmoPresence(rawValue: rest) { GizmoStore.shared.setPresence(presence) }
        case "lab":
            UserDefaults.standard.set(rest, forKey: "labServer")
            page = .lab
        case "copy":
            copy(rest, "Copied \(rest)")
        case "login":
            do {
                try BackgroundService.setStartsAtLogin(true)
                notice = "Tokenmeter's service now starts when you log in."
            } catch {
                errorMessage = error.localizedDescription
            }
            setupRevision += 1
        case "drill":
            DrillMode.shared.start(rest)
        case "setup-fix":
            Task { @MainActor in
                if let problem = await SetupLink.fix(rest) {
                    errorMessage = problem
                } else {
                    notice = rest.hasPrefix("engine|") ? "Engine Proxy made. Point the agent at its port." : "Routed through the MCP Proxy. Restart the agent to use it."
                }
                setupRevision += 1
            }
        case "tour":
            tourAsked += 1
            page = .welcome
        case "setup":
            SetupChecklist.show(true)
            welcomeShown = true
            setupRevision += 1
            page = .welcome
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
