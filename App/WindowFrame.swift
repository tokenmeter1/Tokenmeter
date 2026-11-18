import AppKit
import SwiftUI

/// Keeps the main window where it was left: its size and place are saved as it moves, resizes and closes, and given
/// back when it opens again, whether the app was quit or the window was only closed and reopened from the menu bar.
/// A place that is no longer on any screen (a display unplugged since) is not used: the window keeps its size, made
/// to fit, and opens in the middle of the main screen instead.
struct WindowFrameKeeper: NSViewRepresentable {
    /// The defaults key the frame is kept under, as `NSStringFromRect` gives it.
    var key = "mainWindowFrame"

    func makeNSView(context: Context) -> KeeperView { KeeperView(key: key) }
    func updateNSView(_ view: KeeperView, context: Context) {}

    final class KeeperView: NSView {
        let key: String
        private weak var watched: NSWindow?
        /// Saving waits until the saved frame has been given back, so the frame SwiftUI opens with doesn't replace it.
        private var restored = false

        init(key: String) {
            self.key = key
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window !== watched else { return }
            NotificationCenter.default.removeObserver(self)
            watched = window
            restored = false
            restore(window)
            // SwiftUI places a new window (centred, at its default size) as it first shows it, which can come after
            // this view joins it, so the saved frame is given back once more on the next turn of the run loop.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window else { return }
                self.restore(window)
                self.restored = true
            }
            let center = NotificationCenter.default
            for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.willCloseNotification,
                         NSWindow.didEndLiveResizeNotification] {
                center.addObserver(self, selector: #selector(frameChanged(_:)), name: name, object: window)
            }
        }

        deinit { NotificationCenter.default.removeObserver(self) }

        @objc private func frameChanged(_ note: Notification) {
            guard restored, let window = note.object as? NSWindow else { return }
            // Full screen is a mode, not a place: the frame from before it is the one worth keeping.
            guard !window.styleMask.contains(.fullScreen), !window.isMiniaturized else { return }
            UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: key)
        }

        private func restore(_ window: NSWindow) {
            guard let text = UserDefaults.standard.string(forKey: key) else { return }
            let saved = NSRectFromString(text)
            guard saved.width >= 200, saved.height >= 150 else { return }
            let frame = WindowFrameKeeper.placed(saved, on: NSScreen.screens.map(\.visibleFrame),
                                                 main: (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame)
            if window.frame != frame { window.setFrame(frame, display: true) }
        }
    }

    /// Where a saved frame goes, given the screens there are now (their visible frames, menu bar and Dock left out).
    /// It goes back as it was when enough of its title bar is still on a screen to drag it by; otherwise it keeps
    /// its size, made no bigger than the main screen, and is centred there.
    static func placed(_ saved: NSRect, on screens: [NSRect], main: NSRect?) -> NSRect {
        // The strip along the top that holds the title bar.
        let titleBar = NSRect(x: saved.minX, y: saved.maxY - 28, width: saved.width, height: 28)
        let reachable = screens.contains { screen in
            let seen = screen.intersection(titleBar)
            return !seen.isNull && seen.width >= min(120, saved.width) && seen.height >= 8
        }
        if reachable {
            // On a screen, but perhaps taller or wider than the one it is on now (a smaller display in its place).
            guard let screen = screens.max(by: { $0.intersection(saved).area < $1.intersection(saved).area }) else { return saved }
            var frame = saved
            frame.size.width = min(frame.width, screen.width)
            frame.size.height = min(frame.height, screen.height)
            if frame.maxY > screen.maxY { frame.origin.y = screen.maxY - frame.height }
            return frame
        }
        guard let main else { return saved }
        let width = min(saved.width, main.width), height = min(saved.height, main.height)
        return NSRect(x: main.midX - width / 2, y: main.midY - height / 2, width: width, height: height).integral
    }
}

private extension NSRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
