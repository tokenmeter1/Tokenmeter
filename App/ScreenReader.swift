import SwiftUI

/// What charts and drawings say to a screen reader (VoiceOver): a sentence that sums each one up, since a line
/// across a canvas says nothing by itself. The KDE app says the same through Format.js (`saidLines`).
enum Said {
    /// A number said plainly: "218", "42.5", "0.37".
    static func number(_ value: Double) -> String {
        let size = abs(value)
        if size >= 100 { return String(format: "%.0f", value) }
        if size >= 10 { return String(format: "%.1f", value) }
        return String(format: "%g", (value * 100).rounded() / 100)
    }

    /// A chart of lines: each line's latest value and the range it moved in. The values are oldest first.
    static func lines(_ lines: [(name: String, values: [Double])], unit: String = "") -> String {
        let parts: [String] = lines.compactMap { line -> String? in
            guard let last = line.values.last, let low = line.values.min(), let high = line.values.max() else { return nil }
            return (line.name.isEmpty ? "" : line.name + ": ") + "now \(number(last))\(unit), between \(number(low)) and \(number(high))\(unit)"
        }
        if parts.isEmpty { return "No data yet." }
        return (parts.count == 1 ? "" : "\(parts.count) lines. ") + parts.joined(separator: ". ") + "."
    }

    /// A chart of bars: how many, the highest and the latest.
    static func bars(_ bars: [(label: String, value: Double)], unit: String = "") -> String {
        guard let last = bars.last, let top = bars.max(by: { $0.value < $1.value }) else { return "No data yet." }
        return "\(bars.count) bars. Highest: \(top.label), \(number(top.value))\(unit). Latest: \(last.label), \(number(last.value))\(unit)."
    }

    /// The Machine Room's campus in words: what is running, each machine, then each building with its label's line.
    static func campus(_ scene: CampusScene) -> String {
        var said = [scene.totals.map { ($0.figure.isEmpty ? "" : $0.figure + " ") + $0.text }.joined(separator: ", ")]
        for plot in scene.plots {
            said.append("Machine \(plot.name)" + (plot.sub.isEmpty ? "" : ", \(plot.sub)") + (plot.trouble.isEmpty ? "" : ", \(plot.trouble)"))
        }
        for building in scene.buildings {
            said.append(building.model + (building.line.isEmpty ? "" : ": \(building.line)") + (building.trouble.isEmpty ? "" : ", \(building.trouble)"))
        }
        return said.filter { !$0.isEmpty }.joined(separator: ". ") + "."
    }
}

extension View {
    /// Names a chart or a drawing for a screen reader and gives it the sentence that sums it up. What is inside
    /// (a chart's own marks, a legend's check boxes) stays reachable.
    func said(_ about: String, _ summary: String) -> some View {
        accessibilityElement(children: .contain).accessibilityLabel(about).accessibilityValue(summary)
    }

    /// A caption and its figure as one thing to a screen reader: "Total Throughput: 218.1 tok/s".
    func saidFigure(_ title: String, _ value: String?) -> some View {
        accessibilityElement(children: .combine).accessibilityLabel("\(title): \(value ?? "not known")")
    }
}
