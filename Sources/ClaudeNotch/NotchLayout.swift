import AppKit

/// Geometry for the notch (real or simulated) on the target screen.
struct NotchLayout {
    let screen: NSScreen
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let hasRealNotch: Bool

    /// Width of the expanded panel. Its height follows the content
    /// (see `ExpandedContent.contentHeight`).
    static let expandedWidth: CGFloat = 400
    /// Padding between the notch and the content, and below the content.
    static let expandedTopInset: CGFloat = 6
    static let expandedBottomInset: CGFloat = 16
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

    func expandedWindowSize(contentHeight: CGFloat) -> CGSize {
        CGSize(width: Self.expandedWidth,
               height: notchHeight + Self.expandedTopInset + contentHeight + Self.expandedBottomInset)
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
