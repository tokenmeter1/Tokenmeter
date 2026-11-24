import SwiftUI

/// The MCP servers the coding agents are set up with and where each runs (`GET /tools` of the service), on the
/// Agents page. Hidden until an agent has sent its list.
struct ToolServersCard: View {
    /// `GET /tools`, as far as the card shows it.
    struct Answer: Decodable {
        struct Process: Decodable {
            let listening: Bool
        }
        struct Row: Decodable, Identifiable {
            let name: String
            let agents: [String]
            let host: String
            let kind: String
            let machine: String
            let process: Process?
            let detail: String
            var id: String { name + "|" + machine + "|" + host }
        }
        struct Hosted: Decodable, Identifiable {
            let name: String
            let port: Int
            let by: String
            let process: Process
            let detail: String
            var id: String { "\(name)|\(port)|\(by)" }
        }
        let servers: [Row]
        let hosted: [Hosted]
    }

    @State private var tools: Answer?

    var body: some View {
        Group {
            if let tools, !(tools.servers.isEmpty && tools.hosted.isEmpty) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("MCP Servers").font(.sized(.headline))
                    ForEach(tools.servers) { server in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(server.name)
                                Text(server.detail + "  ·  used by " + server.agents.joined(separator: ", "))
                                    .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Text(Self.label(server)).font(.sized(.caption)).foregroundStyle(Self.tone(server))
                        }
                    }
                    if !tools.hosted.isEmpty {
                        Text("On this Mac, for agents on other machines").font(.sized(.subheadline)).foregroundStyle(.secondary)
                        ForEach(tools.hosted) { server in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(server.name)
                                    Text("port \(server.port)  ·  \(server.detail)  ·  asked by \(server.by)")
                                        .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 8)
                                Text(server.process.listening ? "Listening" : "Not Listening").font(.sized(.caption))
                                    .foregroundStyle(server.process.listening ? Tone.green : Tone.amber)
                            }
                        }
                    }
                    Text("The servers your agents are set up with, as their reporters sent them: a name and where it runs, never arguments, headers or keys. Sessions splits tool time by these servers. A server on a machine of the mesh shows the process behind its port.")
                        .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
            }
        }
        .task {
            // Read again every ten seconds while the page shows; the task ends with it.
            while !Task.isCancelled {
                tools = await Self.fetch() ?? tools
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }

    private static func label(_ server: Answer.Row) -> String {
        switch server.kind {
        case "outside": return "Outside the Mesh"
        case "elsewhere": return "In No Mesh"
        default: return server.host.isEmpty ? "Started by the Agent" : server.kind == "member" ? "Tool Host" : "This Mac"
        }
    }

    private static func tone(_ server: Answer.Row) -> Color {
        if server.kind == "outside" || server.kind == "elsewhere" || server.host.isEmpty { return .secondary }
        return server.process?.listening == false ? Tone.amber : Tone.green
    }

    private static func fetch() async -> Answer? {
        guard ServiceLink.isClient else { return nil }
        return await Task.detached { () -> Answer? in
            guard let answer = ServiceLink.request("GET", "/tools"), answer.code == 200 else { return nil }
            return try? JSONDecoder().decode(Answer.self, from: answer.body)
        }.value
    }
}
