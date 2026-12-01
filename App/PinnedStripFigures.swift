import Foundation

/// What the pinned strip shows, cell by cell: the same words on the Mac and in the KDE app (ui/PinnedStrip.qml).
enum PinnedStripFigures {
    struct Cell: Identifiable, Equatable {
        /// "speed", "queue", "gpu" or "power".
        var id: String
        var label: String
        var value: String
        var unit: String
        /// A tone of the Machine Room: "green", "blue", "amber", "violet" or "grey".
        var tone: String
        /// For a screen reader: "Speed: 218.1 tok/s".
        var spoken: String { label + ": " + value + (unit.isEmpty ? "" : " " + unit) }
    }

    /// `serving` is how many servers are up with a model; a figure nobody reports is a dash, never a zero.
    static func cells(connected: Bool, serving: Int, speed: Double, waiting: Int, gpuPercent: Double?, watts: Double?) -> [Cell] {
        let none = "—"
        return [
            Cell(id: "speed", label: "Speed", value: !connected ? none : serving == 0 ? "idle" : String(format: "%.1f", speed),
                 unit: connected && serving > 0 ? "tok/s" : "", tone: connected && speed > 0 ? "green" : "grey"),
            Cell(id: "queue", label: "Queue", value: connected && serving > 0 ? String(waiting) : none, unit: connected && serving > 0 ? "waiting" : "",
                 tone: waiting >= 3 ? "amber" : waiting > 0 ? "blue" : "grey"),
            Cell(id: "gpu", label: "GPU", value: gpuPercent.map { String(format: "%.0f%%", $0) } ?? none, unit: "",
                 tone: (gpuPercent ?? 0) >= 90 ? "amber" : "violet"),
            Cell(id: "power", label: "Power", value: watts.map { String(format: "%.0f", $0) } ?? none, unit: watts == nil ? "" : "W", tone: "amber"),
        ]
    }
}
