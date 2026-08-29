import AppKit

/// Optionally restricts the notch to only appear while certain apps are
/// frontmost (VS Code and the Claude desktop app). Persisted in UserDefaults.
enum FocusFilter {
    private static let enabledKey = "focusFilterEnabled"

    static let allowedBundleIDs: Set<String> = [
        "com.microsoft.VSCode",
        "com.microsoft.VSCodeInsiders",
        "com.anthropic.claudefordesktop",
    ]

    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static func allows(_ app: NSRunningApplication?) -> Bool {
        guard isEnabled else { return true }
        guard let app else { return false }
        // Never hide because of our own process (e.g. context-menu clicks).
        if app.processIdentifier == ProcessInfo.processInfo.processIdentifier { return true }
        guard let id = app.bundleIdentifier else { return false }
        return allowedBundleIDs.contains(id)
    }
}
