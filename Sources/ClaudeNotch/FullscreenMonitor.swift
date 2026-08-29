import AppKit

/// Watches the frontmost app and reports when the notch should hide: either
/// the app is fullscreen (videos, presentations, games), or the focus filter
/// is on and the app isn't one the notch should appear over.
@MainActor
final class FullscreenMonitor {
    static private(set) weak var shared: FullscreenMonitor?

    private var timer: Timer?
    private let onChange: (Bool) -> Void
    private var lastHidden = false

    init(onChange: @escaping (Bool) -> Void) {
        self.onChange = onChange
        FullscreenMonitor.shared = self

        let timer = Timer(timeInterval: 1.5, repeats: true) { _ in
            Task { @MainActor in self.check() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(somethingChanged),
                           name: NSWorkspace.didActivateApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(somethingChanged),
                           name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)

        check()
    }

    /// Re-evaluate immediately (e.g. after the focus filter is toggled).
    func recheckNow() {
        check()
    }

    @objc private func somethingChanged() {
        Task { @MainActor in self.check() }
    }

    private func check() {
        let frontmost = NSWorkspace.shared.frontmostApplication
        let hidden = !FocusFilter.allows(frontmost) || Self.frontmostAppIsFullscreen()
        if hidden != lastHidden {
            lastHidden = hidden
            onChange(hidden)
        }
    }

    static func frontmostAppIsFullscreen() -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let screen = NotchLayout.targetScreen()
        else { return false }

        let sf = screen.frame
        // Fullscreen windows on notched displays sit below the safe area, so
        // accept heights within the safe-area inset of the full screen height.
        let minHeight = sf.height - screen.safeAreaInsets.top - 2

        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as NSArray? as? [[String: Any]] else { return false }

        for info in list {
            guard let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  pid == app.processIdentifier,
                  let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  layer == 0,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary)
            else { continue }
            if bounds.width >= sf.width - 1, bounds.height >= minHeight {
                return true
            }
        }
        return false
    }
}
