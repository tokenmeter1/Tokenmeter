import SwiftUI

/// An empty page's card: what would fill the page and the buttons that lead there (`EmptyPages`). The buttons do
/// the command palette's actions, so Connect an Agent opens the Agents page's sheet and Set Up an Engine Proxy opens
/// Settings at the proxy.
struct EmptyPageView: View {
    let page: EmptyPages.Page
    var systemImage = "tray"
    /// Asked again when the page appears and whenever the app's figures change, so a button goes once it is done.
    @ObservedObject private var monitor = EngineMonitor.shared

    var body: some View {
        let state = EmptyPages.state(page, SetupChecklist.inputs(platform: .mac, startsAtLogin: false))
        ContentUnavailableView {
            // Gizmo, idle with nothing to watch yet, standing still; the one in the corner steps aside meanwhile.
            VStack(spacing: 8) {
                GizmoAvatar(stage: 1, mood: .bored, still: true).frame(width: 64, height: 78)
                Label(state.title, systemImage: systemImage)
            }
            .onAppear { GizmoDock.shared.emptyCards += 1 }
            .onDisappear { GizmoDock.shared.emptyCards = max(0, GizmoDock.shared.emptyCards - 1) }
        } description: {
            Text(LocalizedStringKey(state.text))
        } actions: {
            actions(state.actions)
        }
    }

    @ViewBuilder private func actions(_ list: [EmptyPages.Action]) -> some View {
        if !list.isEmpty {
            HStack(spacing: 10) {
                ForEach(Array(list.enumerated()), id: \.offset) { index, action in
                    button(action, primary: index == 0)
                }
            }
        }
    }

    @ViewBuilder private func button(_ action: EmptyPages.Action, primary: Bool) -> some View {
        if primary {
            Button(action.title) { AppStore.shared.perform(action.action) }.buttonStyle(.borderedProminent)
        } else {
            Button(action.title) { AppStore.shared.perform(action.action) }.buttonStyle(.bordered)
        }
    }
}
