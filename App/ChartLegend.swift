import SwiftUI

/// A chart's legend: a coloured dot and a name per line, in rows that wrap inside the card. A name too long for
/// the card is cut in the middle, and the full name shows on hover.
///
/// Swift Charts' own legend sets its entries on fixed columns and lets a long model name run past the card's
/// edge, so the charts that name models hide it (`.chartLegend(.hidden)`) and draw this one under the chart.
struct ChartLegend: View {
    struct Entry {
        let name: String
        let color: Color
    }

    let entries: [Entry]

    var body: some View {
        LegendFlow(spacing: 14, lineSpacing: 6) {
            ForEach(entries, id: \.name) { entry in
                HStack(spacing: 5) {
                    Circle().fill(entry.color).frame(width: 8, height: 8)
                    Text(entry.name).font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                .help(entry.name)
            }
        }
    }
}

/// Lays its views out in rows, starting a new row when one is full: the chart legends' entries. A view wider
/// than a whole row is offered the row's width, so its text truncates rather than running off the edge.
struct LegendFlow: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 6

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [[(index: Int, size: CGSize)]] {
        var rows: [[(index: Int, size: CGSize)]] = [[]], used: CGFloat = 0
        for (index, view) in subviews.enumerated() {
            var size = view.sizeThatFits(.unspecified)
            if size.width > width {
                size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
                size.width = min(size.width, width)
            }
            if !rows[rows.count - 1].isEmpty && used + spacing + size.width > width {
                rows.append([])
                used = 0
            }
            used += (rows[rows.count - 1].isEmpty ? 0 : spacing) + size.width
            rows[rows.count - 1].append((index, size))
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = rows(width, subviews)
        let heights: [CGFloat] = rows.map { row -> CGFloat in row.map(\.size.height).max() ?? 0 }
        let height: CGFloat = heights.reduce(0, +) + lineSpacing * CGFloat(max(0, rows.count - 1))
        // Typed step by step: as one expression the compiler can run out of time checking it.
        let widths: [CGFloat] = rows.map { row -> CGFloat in
            let items: CGFloat = row.map(\.size.width).reduce(0, +)
            let gaps: CGFloat = spacing * CGFloat(max(0, row.count - 1))
            return items + gaps
        }
        let widest: CGFloat = widths.max() ?? 0
        return CGSize(width: proposal.width ?? widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            let height = row.map(\.size.height).max() ?? 0
            var x = bounds.minX
            for item in row {
                subviews[item.index].place(at: CGPoint(x: x, y: y + (height - item.size.height) / 2), proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += height + lineSpacing
        }
    }
}
