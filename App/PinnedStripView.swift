import AppKit
import SwiftUI

/// The pinned strip: a small panel that floats above the other windows with the speed, the queue, the GPU and
/// the power, for watching a model while working somewhere else. The figures are the menu bar's. Drag it
/// anywhere; a click opens the main window; × puts it away. The command palette shows and hides it.
@MainActor
final class PinnedStrip {
    static let shared = PinnedStrip()
    private static let shownKey = "pinnedStripShown"
    private var panel: NSPanel?

    var isShown: Bool { panel?.isVisible ?? false }

    /// Back where it was left, when it was showing as Tokenmeter was last quit.
    func restore() {
        if Prefs.defaults.bool(forKey: Self.shownKey) { show() }
    }

    func toggle() {
        if isShown { hide() } else { show() }
    }

    func show() {
        let panel = self.panel ?? make()
        self.panel = panel
        panel.orderFrontRegardless()
        Prefs.defaults.set(true, forKey: Self.shownKey)
    }

    func hide() {
        panel?.orderOut(nil)
        Prefs.defaults.set(false, forKey: Self.shownKey)
    }

    private func make() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 430, height: 44),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.title = "Tokenmeter Strip"
        let host = NSHostingView(rootView: PinnedStripView().preferredColorScheme(.dark))
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        // Its place is kept by AppKit under this name; the first time it goes to the top right corner.
        if !panel.setFrameUsingName("TokenmeterPinnedStrip"), let screen = NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrameTopLeftPoint(NSPoint(x: frame.maxX - panel.frame.width - 24, y: frame.maxY - 24))
        }
        panel.setFrameAutosaveName("TokenmeterPinnedStrip")
        return panel
    }
}

struct PinnedStripView: View {
    @ObservedObject private var monitor = EngineMonitor.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let cells = PinnedStripFigures.cells(connected: true, serving: monitor.servers.filter(\.isUp).count, speed: monitor.totalThroughput,
                                             waiting: monitor.deferredRequests, gpuPercent: monitor.gpu.utilization, watts: monitor.power?.watts)
        HStack(spacing: 14) {
            ForEach(cells) { cell in
                HStack(spacing: 5) {
                    Circle().fill(RoomColors.of(cell.tone)).frame(width: 6, height: 6)
                    Text(cell.label).font(.system(size: 10)).foregroundStyle(RoomColors.muted)
                    Text(cell.value).font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundStyle(RoomColors.ink)
                    if !cell.unit.isEmpty { Text(cell.unit).font(.system(size: 10)).foregroundStyle(RoomColors.muted) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(cell.spoken)
            }
            Button {
                PinnedStrip.shared.hide()
            } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(RoomColors.muted)
            }
            .buttonStyle(.plain)
            .help("Put the strip away. The command palette (⌘K) brings it back.")
            .accessibilityLabel("Put the strip away")
        }
        .padding(.horizontal, 14).frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 10).fill(RoomColors.surface))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(RoomColors.line))
        .onTapGesture(count: 2) {
            // The main window if it is open somewhere; else a new one.
            if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) {
                window.makeKeyAndOrderFront(nil)
            } else {
                openWindow(id: "main")
            }
            NSApp.activate(ignoringOtherApps: true)
        }
        .help("Double-click to open Tokenmeter. Drag to move.")
    }
}
