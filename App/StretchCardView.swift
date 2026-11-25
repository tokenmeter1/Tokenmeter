import SwiftUI

/// A stretch picked on the Machine Room's replay scrubber (`Stretch.Window`, App/Stretch.swift): the slowest tasks
/// that ran in it with where their time went and a button to each on the Sessions page, then the lanes (an agent
/// or client each, a chat or a batch), how their requests were timed, and how busy the engines were. The same as
/// the KDE app's StretchCard.qml, in the Machine Room's colours.
struct StretchCardView: View {
    let window: Stretch.Window?
    var close: () -> Void
    @State private var open: String?
    @AppStorage("historyMachine") private var historyMachine = "all"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let window {
                Text(window.sentence).font(.system(size: TextLook.pt(13))).foregroundStyle(RoomColors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(window.slowest.enumerated()), id: \.offset) { index, task in
                    slowRow(task, owner: "task\(index)")
                }
                if !window.lanes.isEmpty { Rectangle().fill(RoomColors.ink.opacity(0.08)).frame(height: 1) }
                ForEach(Array(window.lanes.enumerated()), id: \.offset) { index, lane in
                    laneRow(lane, owner: "lane\(index)")
                }
                Text(window.busy.line).font(.system(size: TextLook.pt(12)))
                    .foregroundStyle(window.busy.agrees == false ? RoomColors.amber : RoomColors.muted)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(window.notes, id: \.self) { note in
                    Text(note).font(.system(size: TextLook.pt(11))).foregroundStyle(RoomColors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Looking into the stretch…").font(.system(size: TextLook.pt(13))).foregroundStyle(RoomColors.muted)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoomColors.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(RoomColors.amber.opacity(0.5)))
    }

    private var header: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(RoomColors.amber).frame(width: 9, height: 9)
            Text("Picked Stretch").font(.system(size: TextLook.pt(14), weight: .bold)).foregroundStyle(RoomColors.ink)
            Spacer(minLength: 0)
            if let window, window.count > 0 {
                Button("Test a Workload Like This") {
                    AppStore.shared.workloadAsked = window.from...window.to
                    AppStore.shared.page = .lab
                }
                .buttonStyle(.plain)
                .font(.system(size: TextLook.pt(12), weight: .semibold))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(RoomColors.amber, in: RoundedRectangle(cornerRadius: 7))
                .foregroundStyle(RoomColors.color("#0B111E"))
                .help("Send this stretch again to a server with synthetic text, in the Tuning Lab: when each request came, its size, what ran at once. Your text and tools are never sent.")
            }
            Button("Close", action: close)
                .buttonStyle(.plain)
                .font(.system(size: TextLook.pt(12)))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(RoomColors.ink.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
                .foregroundStyle(RoomColors.ink)
        }
    }

    private func slowRow(_ task: Stretch.SlowTask, owner: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                Text(task.title).font(.system(size: TextLook.pt(12))).foregroundStyle(RoomColors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Open the Task") { openTask(task.link) }
                    .buttonStyle(.plain)
                    .font(.system(size: TextLook.pt(12), weight: .semibold))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(RoomColors.blue, in: RoundedRectangle(cornerRadius: 7))
                    .foregroundStyle(RoomColors.color("#0B111E"))
                    .help("The task on the Sessions page: where its wait went, part by part, and each call it made.")
            }
            strip(task.breakdown, owner: owner)
        }
    }

    private func laneTitle(_ lane: Stretch.Lane) -> String {
        var line = lane.servers.joined(separator: ", ")
        if let middle = lane.firstTokenMiddle, let high = lane.firstTokenHigh {
            line += " · first token \(shortDuration(middle)) middle, \(shortDuration(high)) slowest 5%"
        }
        return line
    }

    private func grades(_ lane: Stretch.Lane) -> String {
        var parts: [String] = []
        if lane.grades.measured > 0 { parts.append("\(lane.grades.measured) measured by the engine") }
        if lane.grades.timed > 0 { parts.append("\(lane.grades.timed) timed from outside") }
        if lane.grades.inferred > 0 { parts.append("\(lane.grades.inferred) inferred") }
        if lane.peak > 1 { parts.append("up to \(lane.peak) at once") }
        return parts.joined(separator: " · ")
    }

    private func laneRow(_ lane: Stretch.Lane, owner: String) -> some View {
        let batch = lane.kind == "batch"
        let tone: Color = batch ? RoomColors.amber : RoomColors.blue
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(lane.name).font(.system(size: TextLook.pt(13), weight: .semibold)).foregroundStyle(RoomColors.ink)
                Text(batch ? "Batch" : "Chat").font(.system(size: TextLook.pt(11), weight: .semibold)).foregroundStyle(tone)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(tone.opacity(0.2), in: RoundedRectangle(cornerRadius: 6))
                    .help(lane.why)
                Text(laneTitle(lane)).font(.system(size: TextLook.pt(11))).foregroundStyle(RoomColors.muted).lineLimit(1)
            }
            Text(lane.sentence).font(.system(size: TextLook.pt(12))).foregroundStyle(RoomColors.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let wait = lane.breakdown { strip(wait, owner: owner) }
            Text(grades(lane)).font(.system(size: TextLook.pt(11))).foregroundStyle(RoomColors.muted)
        }
    }

    // MARK: A breakdown's strip

    private func partKey(_ owner: String, _ part: XRay.Breakdown.Part) -> String { owner + ":" + part.key }

    private func strip(_ wait: XRay.Breakdown, owner: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            GeometryReader { geometry in
                HStack(spacing: 1) {
                    ForEach(wait.parts, id: \.key) { part in
                        segment(part, owner: owner, width: segmentWidth(part, wait, total: geometry.size.width))
                    }
                }
            }
            .frame(height: 14)
            HStack(spacing: 12) {
                ForEach(wait.parts, id: \.key) { part in legendItem(part, owner: owner) }
            }
            if let part = wait.parts.first(where: { open == partKey(owner, $0) }) { evidence(part) }
        }
    }

    private func segmentWidth(_ part: XRay.Breakdown.Part, _ wait: XRay.Breakdown, total: CGFloat) -> CGFloat {
        let room = max(0, total - CGFloat(wait.parts.count - 1))
        return max(3, room * CGFloat(part.seconds / max(0.001, wait.seconds)))
    }

    private func segment(_ part: XRay.Breakdown.Part, owner: String, width: CGFloat) -> some View {
        let id = partKey(owner, part)
        let dimmed = (open?.hasPrefix(owner + ":") ?? false) && open != id
        return RoundedRectangle(cornerRadius: 3)
            .fill(WaitBreakdownCard.color(part.key).opacity(dimmed ? 0.45 : 1))
            .frame(width: width)
            .help("\(part.label): \(shortDuration(part.seconds)) · click for the evidence")
            .onTapGesture { open = open == id ? nil : id }
    }

    private func legendItem(_ part: XRay.Breakdown.Part, owner: String) -> some View {
        let id = partKey(owner, part)
        return HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(WaitBreakdownCard.color(part.key)).frame(width: 9, height: 9)
            Text("\(part.label) \(shortDuration(part.seconds))").font(.system(size: TextLook.pt(11))).foregroundStyle(RoomColors.muted)
        }
        .contentShape(Rectangle())
        .onTapGesture { open = open == id ? nil : id }
    }

    private func evidence(_ part: XRay.Breakdown.Part) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(part.evidence.enumerated()), id: \.offset) { _, line in
                Text(line).font(.system(size: TextLook.pt(11), design: .monospaced)).foregroundStyle(RoomColors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The task on the Sessions page, with every machine in what it shows, since a stretch covers them all.
    private func openTask(_ link: DoctorFinding.TaskLink) {
        historyMachine = "all"
        AppStore.shared.taskAsked = link
        AppStore.shared.page = .sessions
    }
}
