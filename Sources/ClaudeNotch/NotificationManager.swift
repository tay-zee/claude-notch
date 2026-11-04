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

        // `id` keys the once-per-window memory; `label` is what the user reads
        // (Claude Code itself says "5-hour limit", not "session", since 2.1.312).
        var windows: [(id: String, label: String, info: UsageWindowInfo)] = []
        if let s = snap.session { windows.append(("5-hour session", "5-hour limit", s)) }
        if let w = snap.week { windows.append(("weekly", "weekly limit", w)) }
        for scoped in snap.scopedWeeks {
            windows.append(("weekly \(scoped.name)", "weekly \(scoped.name) limit", scoped.window))
        }

        var fired = (UserDefaults.standard.dictionary(forKey: firedKey) as? [String: Double]) ?? [:]
        let pruneCutoff = Date().timeIntervalSince1970 - 8 * 86400
        fired = fired.filter { $0.value > pruneCutoff }

        for (id, label, info) in windows {
            for threshold in [80.0, 95.0] where info.percent >= threshold {
                let windowID = info.resetsAt.map { String(Int($0.timeIntervalSince1970)) } ?? "static"
                let key = "\(id)-\(Int(threshold))-\(windowID)"
                guard fired[key] == nil else { continue }
                fired[key] = Date().timeIntervalSince1970

                let content = UNMutableNotificationContent()
                content.title = "Claude \(label) at \(Int(info.percent.rounded()))%"
                var body = resetCaption(info.resetsAt) ?? "Approaching your plan limit."
                if threshold >= 95, snap.credits?.isEnabled == true {
                    body += " · usage credits take over at the limit"
                }
                content.body = body
                if threshold >= 95 { content.sound = .default }
                UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: key, content: content, trigger: nil)
                )
            }
        }
        UserDefaults.standard.set(fired, forKey: firedKey)
    }
}
