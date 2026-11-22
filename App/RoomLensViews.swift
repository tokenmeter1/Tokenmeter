import SwiftUI

/// The Machine Room's Performance lens on the Mac. Everything it shows was worked out by `RoomMeasures`
/// (RoomLenses.swift), which the Linux service sends to the KDE app too, so this only lays it out.

// MARK: - The Performance lens

/// One measure per panel, so buildings and machines compare on a shared scale. A figure nobody reports is
/// named where its bar would be.
struct RoomMeasuresView: View {
    let measures: RoomMeasures
    /// The room the lens has, across.
    let width: Double

    private var empty: Bool { measures.panels.allSatisfy { $0.bars.isEmpty } }

    var body: some View {
        let inner = max(280, width - 32)
        let count = inner >= 780 ? 3 : inner >= 500 ? 2 : 1
        return VStack(alignment: .leading, spacing: 0) {
            Text("Performance").font(.system(size: TextLook.pt(16), weight: .bold)).foregroundStyle(RoomColors.ink).padding(.bottom, 6)
            Text("One measure per panel, so buildings compare on a shared scale. A figure an engine does not report is named, not drawn as zero.")
                .font(.system(size: TextLook.pt(13))).foregroundStyle(RoomColors.muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 620, alignment: .leading)
                .padding(.bottom, 14)
            if empty {
                Text("No engine is running yet.").font(.system(size: TextLook.pt(12))).foregroundStyle(RoomColors.muted)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 22, alignment: .top), count: count),
                          alignment: .leading, spacing: 22) {
                    ForEach(measures.panels) { panel in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(panel.title.uppercased()).font(.system(size: TextLook.pt(11), weight: .semibold)).kerning(1)
                                .foregroundStyle(RoomColors.muted).padding(.bottom, 8)
                            ForEach(panel.bars) { bar in row(bar) }
                        }
                    }
                }
                Button("These are the figures of this moment and the last hour. Open Performance for the history.") {
                    AppStore.shared.page = .performance
                }
                .buttonStyle(.plain)
                .font(.system(size: TextLook.pt(12))).foregroundStyle(RoomColors.muted)
                .padding(.top, 18)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoomColors.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(RoomColors.ink.opacity(0.08)))
    }

    /// A name, then its bar on the panel's scale and the figure, or the reason there is no figure.
    private func row(_ bar: RoomMeasures.Bar) -> some View {
        GeometryReader { geometry in
            let name = (Double(geometry.size.width) * 0.46).rounded(), figure = 58.0
            let track = max(0, Double(geometry.size.width) - name - figure)
            HStack(spacing: 0) {
                Text(bar.name).font(.system(size: TextLook.pt(12))).foregroundStyle(RoomColors.ink)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(width: max(0, name - 10), alignment: .leading)
                    .padding(.trailing, 10)
                if bar.share >= 0 {
                    ZStack(alignment: .leading) {
                        Capsule().fill(RoomColors.ink.opacity(0.07))
                        // Never so short that it can't be seen.
                        Capsule().fill(RoomColors.violet).frame(width: max(4, track * max(0.015, bar.share)))
                    }
                    .frame(width: track, height: 8)
                    Text(bar.text).font(.system(size: TextLook.pt(12)).monospacedDigit()).foregroundStyle(RoomColors.ink)
                        .frame(width: figure, alignment: .trailing)
                } else {
                    Text(bar.text).font(.system(size: TextLook.pt(11))).foregroundStyle(RoomColors.muted).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: 23)
        }
        .frame(height: 23)
        .help(bar.tip)
    }
}
