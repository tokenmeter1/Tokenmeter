import SwiftUI

/// Agents, a page of the App section: the coding agents on this Mac and elsewhere that report to Tokenmeter,
/// and Connect an Agent. It was a section of Settings until Settings was split into its six sections.
struct AgentsPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Agents").font(.system(size: TextLook.pt(28), weight: .bold))
                Text("Coding agents that tell Tokenmeter who is calling your servers.")
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.top, 28).padding(.bottom, 4)
            .frame(maxWidth: .infinity)
            ToolServersCard()
                .gizmoFigure("agents.mcp")
                .padding(.horizontal, 20)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            AgentSettings()
                .gizmoFigure("agents.here")
                .scrollContentBackground(.hidden)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}
