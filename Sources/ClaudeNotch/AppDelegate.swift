import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: NotchWindowController?
    private var fullscreenMonitor: FullscreenMonitor?
    private let model = UsageModel()
    private let sessions = SessionMonitor()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = NotchWindowController(model: model, sessions: sessions)
        self.controller = controller
        controller.show()

        fullscreenMonitor = FullscreenMonitor { [weak self] hidden in
            self?.controller?.setHidden(hidden)
            self?.model.setActive(!hidden)
            self?.sessions.setActive(!hidden)
        }

        NotificationManager.requestAuthorization()
        model.startAutoRefresh()
        sessions.start()

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak controller] _ in
            Task { @MainActor in
                controller?.repositionForScreenChange()
            }
        }
    }
}
