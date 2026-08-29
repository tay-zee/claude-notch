import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: NotchWindowController?
    private var fullscreenMonitor: FullscreenMonitor?
    private let model = UsageModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = NotchWindowController(model: model)
        self.controller = controller
        controller.show()

        fullscreenMonitor = FullscreenMonitor { [weak controller] hidden in
            controller?.setHidden(hidden)
        }

        NotificationManager.requestAuthorization()
        model.startAutoRefresh()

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
