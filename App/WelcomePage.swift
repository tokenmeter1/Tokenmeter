import SwiftUI

/// Welcome: the page a new install opens on. What Tokenmeter is for (a service on every machine that runs models
/// or agents, a mesh of them, and this window showing them all), then the five things that make it useful, each
/// ticking itself off once it is true, with a button to where it is done and Gizmo's line under them. Close
/// puts it away until Settings brings it back; its row also leaves the sidebar once all five are done. It took
/// over the Getting set up card of the Monitor. The steps are shared with the KDE window: App/SetupChecklist.swift.
///
/// The background service is asked (`GET /setup`), since only it knows the mesh and what was heard on the network.
struct WelcomePage: View {
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var gizmo = GizmoStore.shared
    @State private var answer: SetupChecklist.Answer?
    /// Gizmo's tour (App/SetupPage.swift), from the Setup page's answer. Skipped or finished ("skipped",
    /// "done"), it stays away until Replay the Tour asks for it again.
    @State private var map: SetupAnswer?
    @State private var tourStep = 0
    @AppStorage("welcomeTour") private var tourState = ""
    private var touring: Bool { map?.tour != nil && tourState.isEmpty }

    /// Welcome as it stands now: the service's answer, or the app's own working out while it doesn't answer.
    @MainActor static func read() async -> SetupChecklist.Answer {
        let asked = await Task.detached { () -> SetupChecklist.Answer? in
            guard let reply = ServiceLink.request("GET", "/setup"), reply.code == 200 else { return nil }
            return try? JSONDecoder().decode(SetupChecklist.Answer.self, from: reply.body)
        }.value
        return asked ?? SetupChecklist.current(platform: .mac, startsAtLogin: BackgroundService.startsAtLogin)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Welcome to Tokenmeter").font(.system(size: TextLook.pt(28), weight: .bold))
                    Text(answer?.headline ?? SetupChecklist.headline).font(.system(size: TextLook.pt(15))).foregroundStyle(RoomColors.blue)
                    Text(answer?.intro ?? SetupChecklist.intro(.mac)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if touring, let tour = map?.tour {
                    SetupTourCard(tour: tour, step: $tourStep, skip: { tourState = "skipped" }, finish: {
                        tourState = "done"
                        store.page = .setup
                    })
                }
                HStack(alignment: .top, spacing: 22) {
                    idea("1", "A service on each machine", "On every inference server and wherever coding agents run. It needs no window and no desktop.")
                    idea("2", "The machines form a mesh", "They find each other on the same network, or you add one by its address. You allow a new one once.")
                    idea("3", "One window shows them all", "Open it on any machine of the mesh: every server, every machine and who is calling them.")
                }
                .card()
                if let answer {
                    checklist(answer).card()
                    if !answer.gizmo.isEmpty { voice(answer.gizmo) }
                    HStack(spacing: 10) {
                        if answer.complete {
                            Button("Go to the Monitor") { store.page = .home }.buttonStyle(.borderedProminent)
                        } else {
                            Button("Go to the Monitor") { store.page = .home }
                        }
                        if answer.shown {
                            Button("Close Welcome") {
                                SetupChecklist.show(false)
                                store.welcomeShown = false
                                store.setupRevision += 1
                                store.page = .home
                            }
                            .help("Takes Welcome out of the sidebar. It comes back under Settings, General.")
                        } else {
                            Text(answer.complete ? "All five are done, so Welcome has left the sidebar." : "Welcome is closed. Settings, General brings it back.")
                                .font(.sized(.caption)).foregroundStyle(RoomColors.muted)
                        }
                    }
                }
                // A demo that needs no hardware: one of Gizmo's incident drills.
                DrillsCard().card()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 28)
            .frame(maxWidth: touring ? 1180 : 820, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        // Read again every few seconds, since the steps are about files and settings that change elsewhere
        // (a reporter installed, a machine found).
        .onChange(of: store.tourAsked) { _, _ in
            tourState = ""
            tourStep = 0
        }
        .task(id: store.setupRevision) {
            while !Task.isCancelled {
                let now = await Self.read()
                answer = now
                map = await SetupLink.read(machine: "here")
                store.welcomeShown = now.shown
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func idea(_ number: String, _ title: String, _ line: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(number).font(.system(size: TextLook.pt(11), weight: .semibold)).foregroundStyle(RoomColors.blue)
                .frame(width: 20, height: 20)
                .overlay(Circle().strokeBorder(RoomColors.blue, lineWidth: 1.4))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).fontWeight(.semibold)
                Text(line).font(.sized(.caption)).foregroundStyle(RoomColors.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func checklist(_ answer: SetupChecklist.Answer) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Getting set up · \(answer.done) of \(answer.total)").font(.sized(.headline))
            ProgressView(value: Double(answer.done), total: Double(max(answer.total, 1))).tint(RoomColors.blue)
            ForEach(Array(answer.steps.enumerated()), id: \.element.id) { index, step in
                // The part of Welcome the step stands under, said once above its first step.
                if index == 0 || answer.steps[index - 1].section != step.section {
                    Text(step.section.uppercased()).font(.system(size: TextLook.pt(10), weight: .bold)).kerning(0.8)
                        .foregroundStyle(RoomColors.muted).padding(.top, index == 0 ? 0 : 4)
                }
                stepRow(step)
            }
        }
    }

    private func stepRow(_ step: SetupChecklist.Step) -> some View {
        HStack(alignment: .top, spacing: 12) {
            mark(step).frame(width: 16, height: 16).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title)
                if !step.detail.isEmpty {
                    Text(step.detail).font(.sized(.caption)).foregroundStyle(RoomColors.muted).fixedSize(horizontal: false, vertical: true)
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
