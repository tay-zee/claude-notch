import Foundation
import UserNotifications

/// Posts a macOS notification when a usage window crosses 80% or 95% — once
/// per window (re-arms when the window's reset time changes), so limits are
/// visible even while the focus filter is hiding the notch.
@MainActor
enum NotificationManager {
    private static let firedKey = "firedUsageNotifications"

    static func requestAuthorization() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func check(_ snap: UsageSnapshot) {
        guard Bundle.main.bundleIdentifier != nil else { return }

        var windows: [(name: String, info: UsageWindowInfo)] = []
        if let s = snap.session { windows.append(("5-hour session", s)) }
        if let w = snap.week { windows.append(("weekly", w)) }
        for scoped in snap.scopedWeeks {
            windows.append(("weekly \(scoped.name)", scoped.window))
        }

        var fired = (UserDefaults.standard.dictionary(forKey: firedKey) as? [String: Double]) ?? [:]
        let pruneCutoff = Date().timeIntervalSince1970 - 8 * 86400
        fired = fired.filter { $0.value > pruneCutoff }

        for (name, info) in windows {
            for threshold in [80.0, 95.0] where info.percent >= threshold {
                let windowID = info.resetsAt.map { String(Int($0.timeIntervalSince1970)) } ?? "static"
                let key = "\(name)-\(Int(threshold))-\(windowID)"
                guard fired[key] == nil else { continue }
                fired[key] = Date().timeIntervalSince1970

                let content = UNMutableNotificationContent()
                content.title = "Claude \(name) usage at \(Int(info.percent.rounded()))%"
                content.body = resetText(info.resetsAt) ?? "Approaching your plan limit."
                if threshold >= 95 { content.sound = .default }
                UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: key, content: content, trigger: nil)
                )
            }
        }
        UserDefaults.standard.set(fired, forKey: firedKey)
    }
}
