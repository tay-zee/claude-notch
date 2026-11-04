import AppKit
import SwiftUI
import Combine

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class NotchWindowController {
    private let panel: NotchPanel
    private var layout: NotchLayout
    private let state: NotchState
    private var cancellables = Set<AnyCancellable>()
    private var collapseWorkItem: DispatchWorkItem?
    private var hiddenForFullscreen = false

    init(model: UsageModel, sessions: SessionMonitor) {
        guard let screen = NotchLayout.targetScreen() else {
            fatalError("No screens available")
        }
        layout = NotchLayout(screen: screen)
        state = NotchState(layout: layout)

        panel = NotchPanel(
            contentRect: layout.frame(for: layout.collapsedSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none

        let root = NotchRootView()
            .environmentObject(model)
            .environmentObject(sessions)
            .environmentObject(state)
        panel.contentView = NSHostingView(rootView: root)

        state.$expanded
            .removeDuplicates()
            .sink { [weak self] expanded in
                self?.applyExpansion(expanded)
            }
            .store(in: &cancellables)

        // The panel follows the content height while open.
        state.$expandedContentHeight
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                guard let self, self.state.expanded else { return }
                self.panel.setFrame(self.layout.frame(for: self.expandedSize), display: true)
            }
            .store(in: &cancellables)
    }

    func show() {
        panel.orderFrontRegardless()
    }

    private var expandedSize: CGSize {
        layout.expandedWindowSize(contentHeight: state.expandedContentHeight)
    }

    private func applyExpansion(_ expanded: Bool) {
        collapseWorkItem?.cancel()
        collapseWorkItem = nil
        if expanded {
            // Grow the window immediately; SwiftUI animates the shape into it.
            panel.setFrame(layout.frame(for: expandedSize), display: true)
        } else {
            // Let the SwiftUI collapse animation play before shrinking the window.
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.panel.setFrame(self.layout.frame(for: self.layout.collapsedSize), display: true)
            }
            collapseWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
        }
    }

    func setHidden(_ hidden: Bool) {
        guard hidden != hiddenForFullscreen else { return }
        hiddenForFullscreen = hidden
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.25
            panel.animator().alphaValue = hidden ? 0 : 1
        }
        panel.ignoresMouseEvents = hidden
    }

    func repositionForScreenChange() {
        guard let screen = NotchLayout.targetScreen() else { return }
        layout = NotchLayout(screen: screen)
        state.layout = layout
        let size = state.expanded ? expandedSize : layout.collapsedSize
        panel.setFrame(layout.frame(for: size), display: true)
    }
}
