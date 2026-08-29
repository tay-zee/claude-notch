import AppKit

/// Geometry for the notch (real or simulated) on the target screen.
struct NotchLayout {
    let screen: NSScreen
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let hasRealNotch: Bool

    /// Size of the content area that appears below the notch when expanded.
    static let expandedContentSize = CGSize(width: 400, height: 186)
    /// How far the collapsed "tongue" extends below the notch.
    static let collapsedTongue: CGFloat = 10

    init(screen: NSScreen) {
        self.screen = screen
        let safeTop = screen.safeAreaInsets.top
        if safeTop > 0 {
            hasRealNotch = true
            notchHeight = safeTop
            if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
                notchWidth = screen.frame.width - left.width - right.width
            } else {
                notchWidth = 200
            }
        } else {
            // No physical notch (external display): draw a small island over the
            // center of the menu bar instead.
            hasRealNotch = false
            notchHeight = 26
            notchWidth = 210
        }
    }

    var collapsedSize: CGSize {
        CGSize(width: notchWidth, height: notchHeight + Self.collapsedTongue)
    }

    var expandedWindowSize: CGSize {
        CGSize(width: Self.expandedContentSize.width,
               height: notchHeight + Self.expandedContentSize.height)
    }

    /// Window frame (AppKit coordinates, bottom-left origin) anchored to the
    /// top-center of the screen.
    func frame(for size: CGSize) -> CGRect {
        CGRect(x: screen.frame.midX - size.width / 2,
               y: screen.frame.maxY - size.height,
               width: size.width,
               height: size.height)
    }

    static func targetScreen() -> NSScreen? {
        NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }
}
