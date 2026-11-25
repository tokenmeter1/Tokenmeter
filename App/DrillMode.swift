import SwiftUI

/// Gizmo's incident drills on the Mac (App/Drills.swift): while one is played the Machine Room and Sessions show
/// its recording in place of this Mac's, every other page is closed, a striped bar says it isn't your machines,
/// and Gizmo's card asks where the time went. A figure in a drawer, a part of a task's wait strip or a reply's
/// first token can be pinned as the evidence, then one of three verdicts. The same as the KDE and web drills;
/// the Mac reads the packs in the app itself, so nothing of a drill reaches the service.
@MainActor
final class DrillMode: ObservableObject {
    static let shared = DrillMode()

    /// The drill being played; nil when none is.
    @Published private(set) var pack: DrillPack?
    @Published private(set) var started = Date()
    struct Pin: Equatable { var anchor: String; var label: String }
    @Published private(set) var pin: Pin?
    @Published var hints = 0
    /// A wrong verdict gets one "look again" before the answer.
    @Published private(set) var lookAgain = false
    private var lookedAgain = false
    @Published private(set) var reveal: Drills.Reveal?
    @Published var folded = false

    /// The pages a drill has a recording for; the rest are closed while one is played.
    static let pages: Set<Page> = [.room, .sessions]

    var active: Bool { pack != nil }

    func start(_ id: String) {
        guard let found = Drills.pack(id) else { return }
        pack = found
        started = Date()
        pin = nil
        hints = 0
        lookAgain = false
        lookedAgain = false
        reveal = nil
        folded = false
        AppStore.shared.page = .room
    }

    func leave() {
        pack = nil
        pin = nil
        reveal = nil
        lookAgain = false
    }

    /// Pins a figure as the evidence, or unpins it when it is pinned already. Nothing while no drill is played
    /// or once it is answered.
    func toggle(_ anchor: String, _ label: String) {
        guard pack != nil, reveal == nil else { return }
        pin = pin?.anchor == anchor ? nil : Pin(anchor: anchor, label: label)
    }

    func pinned(_ anchor: String) -> Bool { pack != nil && pin?.anchor == anchor }

    func answer(_ verdict: String) {
        guard let pack else { return }
        let judged = Drills.judge(pack, verdict: verdict, pin: pin?.anchor)
        if !judged.right && !lookedAgain {
            lookAgain = true
            lookedAgain = true
        } else {
            reveal = judged
            lookAgain = false
            // Solved: into Gizmo's case file (the one thing a drill changes, and only Gizmo's).
            if judged.right {
                GizmoStore.shared.solveDrill(pack.drill.id, seconds: Date().timeIntervalSince(started).rounded(), pinned: judged.pinRight)
            }
        }
    }
}

// MARK: - The bar

/// The violet striped bar across the top of the window while a drill is played.
struct DrillBar: View {
    @ObservedObject var drill = DrillMode.shared

    var body: some View {
        if let pack = drill.pack {
            HStack(spacing: 12) {
                Text("DRILL").font(.system(size: TextLook.pt(12), weight: .black)).tracking(1.6)
                Text("A sample recording on made-up machines (\(pack.drill.machines.joined(separator: ", "))), not yours · Drill \(pack.drill.number): \(pack.drill.title)")
                    .font(.system(size: TextLook.pt(12), weight: .medium))
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                TimelineView(.periodic(from: drill.started, by: 1)) { context in
                    let seconds = max(0, Int(context.date.timeIntervalSince(drill.started)))
                    Text(String(format: "%d:%02d", seconds / 60, seconds % 60))
                        .font(.system(size: TextLook.pt(12)).monospacedDigit()).opacity(0.85)
                }
                Button("Leave Drill") { drill.leave() }
                    .buttonStyle(.plain)
                    .font(.system(size: TextLook.pt(12), weight: .semibold))
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(RoomColors.background, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityIdentifier("leaveDrill")
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(Self.stripes)
            .accessibilityIdentifier("drillBanner")
        }
    }

    /// Violet stripes, as on KDE and the web: the replay's bar is orange, a drill's is never mistaken for it.
    private static var stripes: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(RoomColors.color("#5B45B8")))
            var x = -size.height
            while x < size.width {
                var band = Path()
                band.move(to: CGPoint(x: x, y: size.height))
                band.addLine(to: CGPoint(x: x + 14, y: size.height))
                band.addLine(to: CGPoint(x: x + 14 + size.height, y: 0))
                band.addLine(to: CGPoint(x: x + size.height, y: 0))
                band.closeSubpath()
                context.fill(band, with: .color(RoomColors.color("#6B52D6")))
                x += 28
            }
        }
    }
}

// MARK: - Gizmo's card

/// Gizmo's card over the pages while a drill is played: the question, a hint when the player has looked a while
/// with nothing pinned, the figure pinned, the three verdicts, and after one of them the reveal.
struct DrillCard: View {
    @ObservedObject var drill = DrillMode.shared

    var body: some View {
        if let pack = drill.pack {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    GizmoAvatar(stage: 1, mood: drill.reveal.map { reveal -> GizmoMood in reveal.right ? .content : .concerned } ?? GizmoMood.busy)
                        .frame(width: 28, height: 28)
                    Text("Drill \(pack.drill.number): Where did the time go?")
                        .font(.system(size: TextLook.pt(13), weight: .bold)).foregroundStyle(RoomColors.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(drill.folded ? "+" : "−") { drill.folded.toggle() }
                        .buttonStyle(.plain).font(.system(size: TextLook.pt(14), weight: .semibold))
                        .foregroundStyle(RoomColors.ink)
                        .help(drill.folded ? "Show Gizmo's question" : "Fold it away while you look")
                }
                if !drill.folded {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            if let reveal = drill.reveal { revealed(reveal) } else { asking(pack) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 460)
                }
            }
            .padding(12)
            .frame(width: 320, alignment: .leading)
            .background(RoomColors.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(RoomColors.violet, lineWidth: 2))
            .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
            .padding(16)
        }
    }

    @ViewBuilder private func asking(_ pack: DrillPack) -> some View {
        let brief = Drills.brief(pack)
        text(brief.question, RoomColors.ink)
        if drill.lookAgain {
            text("Not quite. Look again: open the figures around the slow task and ask what it was waiting for.", RoomColors.amber, bold: true)
        }
        ForEach(Array(brief.hints.prefix(drill.hints).enumerated()), id: \.offset) { _, hint in
            text("Hint: " + hint, RoomColors.blue)
        }
        // The hint is offered once the player has looked a while with nothing pinned.
        TimelineView(.periodic(from: drill.started, by: 1)) { context in
            if drill.pin == nil, drill.hints < brief.hints.count, context.date.timeIntervalSince(drill.started) >= brief.hintAfter {
                Button("Stuck? A hint") { drill.hints += 1 }
            }
        }
        text(drill.pin.map { "Your evidence: \($0.label). Click it again to unpin." }
             ?? "Pin your evidence: click a figure in a Machine Room drawer, a part of a task's wait strip, or a reply's first token in Sessions.",
             RoomColors.ink)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoomColors.violet.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityIdentifier("drillPinned")
        text("The time went to…", RoomColors.muted, bold: true)
        ForEach(brief.verdicts, id: \.key) { verdict in
            Button { drill.answer(verdict.key) } label: {
                Text(verdict.label).frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .accessibilityIdentifier("verdict_" + verdict.key)
        }
    }

    @ViewBuilder private func revealed(_ reveal: Drills.Reveal) -> some View {
        text(reveal.gizmo, reveal.right ? RoomColors.green : RoomColors.ink, bold: true)
        text(reveal.pinNote, reveal.pinRight ? RoomColors.green : RoomColors.muted)
        heading("What proves it")
        ForEach(reveal.proofs, id: \.id) { proof in
            text("✓ " + proof.label + (proof.page == "room" ? " (Machine Room)" : " (Sessions)"), RoomColors.ink)
        }
        heading("The red herring")
        text(reveal.herring, RoomColors.muted)
        text((reveal.doctor.isEmpty ? "Live, the Doctor would have said nothing: it can't see inside this engine."
              : "Live, the Doctor would have said: “\(reveal.doctor)”.") + " " + reveal.fix, RoomColors.muted)
        text(reveal.lookHere, RoomColors.blue)
        HStack(spacing: 8) {
            Button("Play It Again") { if let id = drill.pack?.drill.id { drill.start(id) } }
            Button("Leave Drill") { drill.leave() }.keyboardShortcut(.defaultAction)
        }
    }

    private func text(_ words: String, _ color: Color, bold: Bool = false) -> some View {
        Text(words).font(.system(size: TextLook.pt(12), weight: bold ? .semibold : .regular)).foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func heading(_ words: String) -> some View {
        Text(words.uppercased()).font(.system(size: TextLook.pt(10), weight: .bold)).foregroundStyle(RoomColors.muted)
    }
}

// MARK: - The drills to start

/// The drills there are, each with a Start button: on Gizmo's page and on Welcome.
struct DrillsCard: View {
    @ObservedObject var drill = DrillMode.shared
    @ObservedObject var gizmo = GizmoStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Incident Drills").font(.sized(.headline))
                if gizmo.investigator {
                    Text("\(Drills.investigator) · \(Drills.reward) unlocked").font(.sized(.caption).weight(.semibold)).foregroundStyle(RoomColors.violet)
                }
            }
            Text("Gizmo replays a slow agent task on made-up machines and asks where the time went: the model, a tool, or somewhere Tokenmeter couldn't see. Find the figure that proves it, then answer. Nothing of a drill mixes with your machines.")
                .font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(Drills.packs, id: \.drill.id) { pack in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("Drill \(pack.drill.number)").font(.sized(.caption).weight(.bold)).foregroundStyle(RoomColors.violet)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pack.drill.title).font(.sized(.callout).weight(.semibold))
                        Text(pack.drill.summary).font(.sized(.caption)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        // The case file: how it was solved, if it was.
                        if let line = Drills.caseLine(gizmo.state.cases[pack.drill.id]) {
                            Text(line).font(.sized(.caption)).foregroundStyle(RoomColors.green)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Start") { drill.start(pack.drill.id) }
                        .accessibilityIdentifier("startDrill_" + pack.drill.id)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Replies in a drill's session

/// Each reply of the drill's session: when, how long, and its first token, which can be pinned.
struct DrillReplies: View {
    let story: XRay.Story
    @ObservedObject var drill = DrillMode.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Replies").font(.sized(.headline))
            ForEach(Array(story.calls.enumerated()), id: \.offset) { _, call in
                let at = call.start.formatted(date: .omitted, time: .standard)
                let seconds = call.end.timeIntervalSince(call.start)
                HStack(spacing: 12) {
                    Text(at).font(.sized(.caption)).foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
                    pinnable("call.seconds", "Reply at \(at): \(String(format: "%.1f s", seconds))",
                             String(format: "%.1f s · %@ written", seconds, compactTokens(call.output)))
                    Spacer(minLength: 0)
                    if let first = call.firstToken {
                        pinnable("call.firstToken", "Reply at \(at): \(String(format: "%.2f s", first)) to the first token",
                                 String(format: "%.2f s to the first token", first))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func pinnable(_ anchor: String, _ label: String, _ words: String) -> some View {
        Text(words).font(.sized(.caption))
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(RoomColors.violet.opacity(drill.pinned(anchor) ? 0.2 : 0), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(RoomColors.violet, lineWidth: drill.pinned(anchor) ? 1.5 : 0))
            .contentShape(Rectangle())
            .onTapGesture { drill.toggle(anchor, label) }
            .help("Pin as your evidence")
            .accessibilityIdentifier("anchor:" + anchor)
    }
}
