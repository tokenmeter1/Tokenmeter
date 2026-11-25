import SwiftUI

/// The Machine Room's replay scrubber on the Mac: the last day along a track, with a mark where a queue formed,
/// a machine slowed down or something stopped answering. Dragging the handle back shows the room as it was
/// recorded at that moment; the right end is now. `RoomReplay.Timeline` (RoomReplay.swift) is the track, the
/// same one the Linux service sends to the KDE app.
struct RoomReplayBar: View {
    /// Room for the label before the track.
    private static let labelWidth: CGFloat = 200
    let timeline: RoomReplay.Timeline
    /// The moment being replayed; nil while the room is live.
    let at: Date?
    /// The line beside the track while a moment is replayed.
    let note: String
    /// One of Gizmo's incident drills: the track is its recording alone, the label says drill, and there is no
    /// live room to go back to.
    var drill = false
    /// Asks for a moment; nil asks for the live room.
    var move: (Date?) -> Void

    /// Where the handle is while it is dragged, 0 to 1.
    @State private var dragged: Double?
    /// When the room was last asked to follow the handle, so it follows a few times a second and not at
    /// every move.
    @State private var asked = Date.distantPast

    private var known: Bool { timeline.to > timeline.from }
    private var replaying: Bool { drill || at != nil || dragged != nil }
    /// Where the handle is: under the pointer while dragged, else at the replayed moment, else now.
    private var share: Double { dragged ?? at.map { timeline.share($0.timeIntervalSince1970) } ?? 1 }

    private var label: String {
        guard replaying, known else { return "Live" }
        if drill { return "Drill " + RoomReplay.time(Date(timeIntervalSince1970: timeline.moment(share)), now: Date(timeIntervalSince1970: timeline.to)) }
        return RoomReplay.label(Date(timeIntervalSince1970: timeline.moment(share)), now: Date(timeIntervalSince1970: timeline.to))
    }

    private var words: String {
        if !known || timeline.recordedShare >= 1 { return "Nothing is recorded yet. The room is recorded while Tokenmeter runs." }
        if replaying { return note.isEmpty ? "The room as it was recorded." : note }
        return "Drag back to replay the last 24 hours. A mark is a queue forming, a machine slowing down or something going away."
    }

    var body: some View {
        // The label and the track on one line, and the words and the button on the line under it, so the track
        // keeps one length across the page whatever the words say.
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .center, spacing: 14) {
                HStack(spacing: 7) {
                    Circle().fill(replaying ? RoomColors.amber : RoomColors.green).frame(width: 8, height: 8)
                    Text(label).font(.system(size: TextLook.pt(13), weight: .bold)).foregroundStyle(RoomColors.ink).fixedSize()
                }
                // As wide as the longest label ("Replaying yesterday 23:59"), so the track never starts elsewhere.
                .frame(width: Self.labelWidth, alignment: .leading)
                track
                    .frame(minWidth: 160, maxWidth: .infinity)
                    .frame(height: 26)
            }
            HStack(alignment: .center, spacing: 14) {
                // One line, so the bar keeps one height and the track never moves up or down either.
                Text(words).font(.system(size: TextLook.pt(12))).foregroundStyle(RoomColors.muted)
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // Keeps its place while the room is live, so the line is as tall live as replaying.
                Button("Back to live") { move(nil) }
                    .buttonStyle(.plain)
                    .font(.system(size: TextLook.pt(12), weight: .semibold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(RoomColors.blue, in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(RoomColors.color("#0B111E"))
                    .opacity(at != nil && !drill ? 1 : 0)
                    .disabled(at == nil || drill)
            }
            .padding(.leading, Self.labelWidth + 14 + 7)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoomColors.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(RoomColors.ink.opacity(0.08)))
    }

    /// The rail (dim where nothing was recorded, violet from where the recording starts to the handle), the
    /// marks above it and the handle.
    private var track: some View {
        GeometryReader { geometry in
            let width = Double(geometry.size.width), inner = max(1, width - 14)
            let start = known ? min(share, timeline.recordedShare) : share
            ZStack(alignment: .topLeading) {
                Capsule().fill(RoomColors.ink.opacity(0.1))
                    .frame(width: inner, height: 5)
                    .offset(x: 7, y: 15)
                Capsule().fill(RoomColors.violet)
                    .frame(width: max(0, (share - start) * inner), height: 5)
                    .offset(x: 7 + start * inner, y: 15)
                ForEach(known ? timeline.markers : []) { marker in
                    // A mark is small, so what answers the pointer round it is a little larger.
                    RoundedRectangle(cornerRadius: 1.5).fill(RoomColors.of(marker.tone))
                        .frame(width: 3, height: 8)
                        .frame(width: 11, height: 12)
                        .contentShape(Rectangle())
                        .help(marker.text)
                        .onTapGesture { move(Date(timeIntervalSince1970: marker.at)) }
                        .position(x: 7 + marker.share * inner, y: 6)
                }
                Circle().fill(RoomColors.violet)
                    .overlay(Circle().stroke(RoomColors.ink.opacity(dragged == nil ? 0 : 0.7), lineWidth: 1.5))
                    .frame(width: 14, height: 14)
                    .position(x: 7 + share * inner, y: 17.5)
            }
            .frame(width: width, height: 26, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let place = min(1, max(0, (Double(value.location.x) - 7) / inner))
                        dragged = place
                        // While the handle is dragged the room follows it, a few times a second.
                        if Date().timeIntervalSince(asked) > 0.18 {
                            asked = Date()
                            ask(place)
                        }
                    }
                    .onEnded { value in
                        ask(min(1, max(0, (Double(value.location.x) - 7) / inner)))
                        dragged = nil
                    }
            )
        }
    }

    /// The end of the track is now: letting go there goes back to the live room.
    private func ask(_ share: Double) {
        if drill {
            // A drill stays inside its recording: its end is its end, not the live room.
            if known { move(Date(timeIntervalSince1970: timeline.moment(min(1, max(0, share))))) }
            return
        }
        move(share >= 0.997 || !known ? nil : Date(timeIntervalSince1970: timeline.moment(share)))
    }
}
