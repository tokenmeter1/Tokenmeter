import SwiftUI

/// Mesh, a page of the App section: the machines running Tokenmeter that belong together. Who is in, who wants
/// in, what was found on the network, what this Mac asked, and who was put away; adding a machine by its
/// address; and what this Mac lets the others do. It took over Other Machines and sharing from Settings.
///
/// The background service keeps the mesh. The page shows its `GET /mesh` and decides with `POST /mesh`.
struct MeshPage: View {
    /// `GET /mesh`, as far as the page shows it.
    struct Answer: Decodable {
        struct Member: Decodable, Identifiable {
            let id: String
            let name: String
            let address: String
            let version: String
            let me: Bool
            let online: Bool
            let via: String?
        }
        struct Asking: Decodable, Identifiable {
            let id: String
            let name: String
            let address: String
            let version: String
        }
        struct Outgoing: Decodable, Identifiable {
            let address: String
            let name: String
            let state: String
            let invite: Bool
            let problem: String
            var id: String { address }
        }
        struct Found: Decodable, Identifiable {
            let id: String
            let name: String
            let address: String
            let version: String
            let members: Int
            let suggest: String
        }
        let open: Bool
        let members: [Member]
        let requests: [Asking]
        let later: [Asking]
        let ignored: [Asking]
        let asking: [Outgoing]
        let found: [Found]
        let discovery: Bool
        let discoveryProblem: String?
    }

    @AppStorage(SharedHistory.key, store: Prefs.defaults) private var shareHistory = false
    @AppStorage(MeshStore.invitationsKey, store: Prefs.defaults) private var invitations = true
    @AppStorage("meshDiscovery", store: Prefs.defaults) private var discovery = true
    @State private var mesh: Answer?
    @State private var newMachine = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Mesh").font(.system(size: TextLook.pt(28), weight: .bold))
                Text("The machines running Tokenmeter that belong together. Every one of them shows all the others.")
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.top, 28).padding(.bottom, 4)
            .frame(maxWidth: .infinity)
            Group {
                if let mesh {
                    lists(mesh)
                } else {
                    Form {
                        Section {
                            Text(ServiceLink.isClient ? "Asking Tokenmeter's background service…"
                                                      : "Tokenmeter's background service keeps the mesh, and it isn't running. Switch on Run in the Background in Settings.")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .formStyle(.grouped)
                }
            }
            .scrollContentBackground(.hidden)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        // The service's answer, read again every few seconds while the page shows.
        .task {
            while !Task.isCancelled {
                await reload()
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }

    @ViewBuilder
    private func lists(_ mesh: Answer) -> some View {
        Form {
            if let problem {
                Section { Text(problem).foregroundStyle(Tone.red) }
            }
            if !mesh.open {
                Section {
                    HStack {
                        Text("This Mac keeps to itself, so no other machine can reach it and it is in no mesh.")
                        Spacer(minLength: 8)
                        Button("Open Settings") { AppStore.shared.perform("settings:status") }
                    }
                }
            }
            if !mesh.requests.isEmpty {
                Section {
                    ForEach(mesh.requests) { request in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(request.name).fontWeight(.semibold)
                                Text(detail([request.address, "Tokenmeter " + request.version, "id " + String(request.id.prefix(8))]))
                                    .font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Button("Allow") { decide("allow", request.id) }.buttonStyle(.borderedProminent)
                            Button("Not Now") { decide("notNow", request.id) }
                            Button("Ignore") { decide("ignore", request.id) }
                        }
                    }
                } header: {
                    Text("Wants to Join")
                } footer: {
                    Text("Allow lets a machine in on every machine of the mesh. Not Now puts it away for an hour. Ignore puts it under Not Let In, where it can still be allowed.")
                }
            }
            Section {
                ForEach(mesh.members) { member in
                    HStack {
                        Circle().fill(member.online ? Tone.green : Color.secondary.opacity(0.5)).frame(width: 8, height: 8)
                        Text(member.name)
                        Spacer(minLength: 8)
                        Text(detail(member.me ? ["this Mac", "Tokenmeter " + member.version]
                                              : [member.online ? (member.via.map { "through " + $0 } ?? "online") : "not answering", member.address,
                                                 "Tokenmeter " + member.version]))
                            .font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(1)
                        if !member.me {
                            Button { decide("remove", member.id) } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless).help("Remove \(member.name) from the mesh, on every machine")
                        }
                    }
                }
            } header: {
                Text(mesh.members.count > 1 ? "In the Mesh · \(mesh.members.count) machines" : "In the Mesh")
            } footer: {
                Text(mesh.members.count > 1 ? "Removing a machine takes it out on every machine of the mesh. What it sent so far stays in the Machine Room's recordings."
                                            : "This Mac is alone. Add a machine below, or ask to join a mesh another machine is in.")
            }
            if mesh.open {
                Section {
                    if mesh.found.isEmpty, mesh.discovery, mesh.discoveryProblem == nil {
                        Text("No other Tokenmeter heard on this network.").foregroundStyle(.secondary)
                    }
                    ForEach(mesh.found) { machine in
                        HStack {
                            Text(machine.name)
                            Spacer(minLength: 8)
                            Text(detail([machine.address, machine.members > 1 ? "in a mesh of \(machine.members)" : "in no mesh"]))
                                .font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(1)
                            Button(machine.suggest == "join" ? "Join Its Mesh" : "Add") { decide(machine.suggest == "join" ? "join" : "add", machine.address) }
                        }
                    }
                } header: {
                    Text("Found on This Network")
                } footer: {
                    Text(mesh.discoveryProblem ?? (mesh.discovery
                        ? "Tokenmeter services on the same local network announce themselves and are listed here. Nothing is scanned. Machines on another network, behind a VPN or a firewall are added by address."
                        : "Finding is switched off below, so this Mac neither announces itself nor listens for others."))
                }
                Section {
                    HStack {
                        TextField("Address", text: $newMachine, prompt: Text("studio.local or 192.168.1.20:7733"))
                            .onSubmit { add(join: false) }
                        Button("Add") { add(join: false) }.disabled(typed.isEmpty)
                        Button("Join Its Mesh") { add(join: true) }.disabled(typed.isEmpty)
                    }
                    ForEach(mesh.asking) { asked in
                        HStack {
                            Text(asked.name.isEmpty ? asked.address : "\(asked.name) (\(asked.address))").lineLimit(1)
                            Spacer(minLength: 8)
                            Text(note(asked)).font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(1)
                            Button(asked.invite ? "Remove" : "Stop Asking") { forget(asked) }.buttonStyle(.borderless)
                        }
                    }
                } header: {
                    Text("Add by Address")
                } footer: {
                    Text("Add puts the machine at that address in this mesh: at once if it is in no mesh, else once someone there allows it. Join Its Mesh asks the mesh that machine is in to let this Mac in. Add a port after a colon if it isn't \(String(StatusReport.defaultPort)).")
                }
            }
            if !mesh.later.isEmpty || !mesh.ignored.isEmpty {
                Section {
                    ForEach(mesh.later) { request in putAway(request, "Not now") }
                    ForEach(mesh.ignored) { request in putAway(request, "Ignored") }
                } header: {
                    Text("Not Let In")
                }
            }
            if mesh.open {
                Section {
                    Toggle("Find Machines on This Network", isOn: $discovery)
                    Toggle("Join When Another Machine Adds This One", isOn: $invitations)
                    Toggle("Share Usage History Outside the Mesh", isOn: $shareHistory)
                } header: {
                    Text("This Mac")
                } footer: {
                    Text("Finding announces this Mac to the local network and lists the Tokenmeter services it hears. While this Mac is in no mesh, a machine that adds it takes it in without anyone allowing it here; switch that off to be asked instead. The machines of the mesh read each other's usage history either way; sharing it outside the mesh lets any machine that can reach this one read it too.")
                }
            }
        }
        .formStyle(.grouped)
    }

    private func putAway(_ request: Answer.Asking, _ state: String) -> some View {
        HStack {
            Text(request.name)
            Spacer(minLength: 8)
            Text(detail([state, request.address])).font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(1)
            Button("Allow After All") { decide("allow", request.id) }.buttonStyle(.borderless)
        }
    }

    private var typed: String { newMachine.trimmingCharacters(in: .whitespaces) }

    private func detail(_ parts: [String]) -> String {
        parts.filter { !$0.isEmpty && $0 != "Tokenmeter " }.joined(separator: " · ")
    }

    private func note(_ asked: Answer.Outgoing) -> String {
        switch asked.state {
        case "waiting": return asked.invite ? "is in another mesh: someone there has to allow this Mac" : "waiting for someone there to allow this Mac"
        case "old": return "runs an earlier Tokenmeter: read only until it is updated"
        default: return asked.problem.isEmpty ? "no answer yet" : asked.problem.lowercased()
        }
    }

    // MARK: Asking the service

    private static func fetch() async -> Answer? {
        guard ServiceLink.isClient else { return nil }
        return await Task.detached { () -> Answer? in
            guard let answer = ServiceLink.request("GET", "/mesh"), answer.code == 200 else { return nil }
            return try? JSONDecoder().decode(Answer.self, from: answer.body)
        }.value
    }

    private func reload() async {
        let answer = await Self.fetch()
        if answer != nil || !ServiceLink.isClient { mesh = answer }
    }

    /// One decision, made by the service; the page then shows the mesh as it now stands.
    private func decide(_ what: String, _ which: String) {
        problem = ServiceLink.isClient ? ServiceLink.change("POST", "/mesh", json: [what: which])
                                       : "Tokenmeter's background service keeps the mesh, and it isn't running."
        Task { await reload() }
    }

    private func add(join: Bool) {
        guard !typed.isEmpty else { return }
        decide(join ? "join" : "add", typed)
        if problem == nil { newMachine = "" }
    }

    /// Takes a machine this Mac added or asked off its list.
    private func forget(_ asked: Answer.Outgoing) {
        if asked.invite {
            FleetStore.shared.remove(asked.address)
            Task { await reload() }
        } else {
            decide("cancel", asked.address)
        }
    }
}
