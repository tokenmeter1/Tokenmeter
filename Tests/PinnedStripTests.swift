import Foundation

/// The pinned strip's four cells.
extension Tests {
    static func pinnedStrip() {
        let busy = PinnedStripFigures.cells(connected: true, serving: 2, speed: 218.13, waiting: 1, gpuPercent: 74.4, watts: 312.4)
        equal(busy.map(\.spoken), ["Speed: 218.1 tok/s", "Queue: 1 waiting", "GPU: 74%", "Power: 312 W"], "a busy machine, cell by cell")
        equal(busy.map(\.tone), ["green", "blue", "violet", "amber"], "each cell's tone")
        let queued = PinnedStripFigures.cells(connected: true, serving: 1, speed: 40, waiting: 3, gpuPercent: 96, watts: nil)
        equal(queued[1].tone, "amber", "three waiting is worth an amber dot")
        equal(queued[2].tone, "amber", "so is a GPU at its limit")
        equal(queued[3].spoken, "Power: —", "power nobody reports is a dash, not a zero")
        let idle = PinnedStripFigures.cells(connected: true, serving: 0, speed: 0, waiting: 0, gpuPercent: 3, watts: 41)
        equal(idle.prefix(2).map(\.spoken), ["Speed: idle", "Queue: —"], "no server up: idle, and no queue to speak of")
        let stopped = PinnedStripFigures.cells(connected: false, serving: 0, speed: 0, waiting: 0, gpuPercent: nil, watts: nil)
        equal(stopped.map(\.value), ["—", "—", "—", "—"], "the service stopped: nothing is known")
    }
}
