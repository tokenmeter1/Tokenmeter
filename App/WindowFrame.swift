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
            let movedNow = restore(window)
            // SwiftUI places a new window (centred, at its default size) as it first shows it, which can come after
            // this view joins it, so the saved frame is given back once more on the next turn of the run loop.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window else { return }
                let movedLater = self.restore(window)
                self.restored = true
                // A window resized while SwiftUI is still laying it out for the first time can keep its lists
                // scrolled as for the old size: the sidebar's first rows and the top of the page then sit under
                // the title bar, out of reach, until the window is closed and opened again (seen on a Mac after
                // an update, when the window opened at its default size and grew to the saved one). A window
                // that has just opened starts at the top of every list, so they are put back there.
                guard movedNow || movedLater else { return }
                WindowFrameKeeper.scrollToTop(window.contentView)
                Task { @MainActor [weak window] in
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    WindowFrameKeeper.scrollToTop(window?.contentView)
                }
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

        /// Gives the saved frame back; true when that moved or resized the window.
        @discardableResult
        private func restore(_ window: NSWindow) -> Bool {
            guard let text = UserDefaults.standard.string(forKey: key) else { return false }
            let saved = NSRectFromString(text)
            guard saved.width >= 200, saved.height >= 150 else { return false }
            let frame = WindowFrameKeeper.placed(saved, on: NSScreen.screens.map(\.visibleFrame),
                                                 main: (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame)
            guard window.frame != frame else { return false }
            window.setFrame(frame, display: true)
            return true
        }
    }

    /// Scrolls every vertical list under `view` to its top, below the title bar (the clip view's top inset).
    @MainActor static func scrollToTop(_ view: NSView?) {
        guard let view else { return }
        view.layoutSubtreeIfNeeded()
        topOfLists(in: view)
    }

    @MainActor private static func topOfLists(in view: NSView) {
        if let scroll = view as? NSScrollView, let document = scroll.documentView {
            let clip = scroll.contentView
            let top = document.isFlipped ? -clip.contentInsets.top
                : document.frame.maxY - clip.bounds.height + clip.contentInsets.top
            let wanted = clip.constrainBoundsRect(NSRect(origin: NSPoint(x: clip.bounds.origin.x, y: top), size: clip.bounds.size))
            if wanted.origin != clip.bounds.origin {
                clip.setBoundsOrigin(wanted.origin)
                scroll.reflectScrolledClipView(clip)
            }
        }
        for child in view.subviews { topOfLists(in: child) }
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
