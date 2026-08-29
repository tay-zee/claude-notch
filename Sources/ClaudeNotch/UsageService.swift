import Foundation
import Security

/// Fetches subscription usage from Anthropic's OAuth usage endpoint using the
/// credentials Claude Code stores in the macOS Keychain.
enum UsageService {
    struct Credentials {
        let accessToken: String
        let plan: String?
        let expiresAt: Date?
    }

    static func fetch() async -> UsageSnapshot {
        var snap = UsageSnapshot()
        snap.fetchedAt = Date()

        guard let creds = loadCredentials() else {
            snap.errorMessage = "No Claude Code credentials found. Sign in with the Claude Code CLI, then right-click → Refresh."
            return snap
        }
        snap.plan = creds.plan

        do {
            var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
            request.httpMethod = "GET"
            request.setValue("Bearer \(creds.accessToken)", forHTTPHeaderField: "Authorization")
            request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.timeoutInterval = 15

            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                if status == 401 || status == 403 {
                    snap.errorMessage = "Session token expired — run `claude` in a terminal to refresh it."
                } else if status == 429 {
                    snap.rateLimited = true
                    snap.errorMessage = "Rate limited by the usage API — retrying shortly."
                } else {
                    snap.errorMessage = "Anthropic API returned HTTP \(status)."
                }
                return snap
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                snap.errorMessage = "Unexpected response from the usage API."
                return snap
            }
            snap.session = window(from: json["five_hour"])
            snap.week = window(from: json["seven_day"])
            parseLimits(json["limits"], into: &snap)
            // Older payload shape: model-scoped weeklies as top-level keys.
            if snap.scopedWeeks.isEmpty, let opus = window(from: json["seven_day_opus"]) {
                snap.scopedWeeks.append(ScopedUsage(name: "Opus", window: opus))
            }
            if snap.session == nil && snap.week == nil {
                snap.errorMessage = "Usage API responded but no limit windows were found (API plans don't report subscription usage)."
            }
        } catch {
            snap.errorMessage = "Network error: \(error.localizedDescription)"
        }
        return snap
    }

    /// The `limits` array is the structured source of truth: session and
    /// weekly-all windows, plus one `weekly_scoped` entry per model-specific
    /// limit (e.g. Fable) named via `scope.model.display_name`.
    private static func parseLimits(_ any: Any?, into snap: inout UsageSnapshot) {
        guard let limits = any as? [[String: Any]] else { return }
        for entry in limits {
            guard let kind = entry["kind"] as? String,
                  let percent = (entry["percent"] as? NSNumber)?.doubleValue
            else { continue }
            var resets: Date?
            if let s = entry["resets_at"] as? String { resets = parseDate(s) }
            let w = UsageWindowInfo(percent: min(max(percent, 0), 100), resetsAt: resets)

            switch kind {
            case "session":
                if snap.session == nil { snap.session = w }
            case "weekly_all":
                if snap.week == nil { snap.week = w }
            case "weekly_scoped":
                let name = (((entry["scope"] as? [String: Any])?["model"]
                    as? [String: Any])?["display_name"] as? String) ?? "Model"
                snap.scopedWeeks.append(ScopedUsage(name: name, window: w))
            default:
                break
            }
        }
    }

    private static func window(from any: Any?) -> UsageWindowInfo? {
        guard let dict = any as? [String: Any],
              let raw = (dict["utilization"] as? NSNumber)?.doubleValue else { return nil }
        var resets: Date?
        if let s = dict["resets_at"] as? String {
            resets = parseDate(s)
        }
        return UsageWindowInfo(percent: min(max(raw, 0), 100), resetsAt: resets)
    }

    private static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    // MARK: - Credentials

    static func loadCredentials() -> Credentials? {
        let data = keychainData(service: "Claude Code-credentials") ?? fileCredentialsData()
        guard let data,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = root["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String else { return nil }

        var plan: String?
        if let sub = oauth["subscriptionType"] as? String, !sub.isEmpty {
            plan = sub.prefix(1).uppercased() + sub.dropFirst()
        }
        var expires: Date?
        if let ms = (oauth["expiresAt"] as? NSNumber)?.doubleValue {
            expires = Date(timeIntervalSince1970: ms / 1000)
        }
        return Credentials(accessToken: token, plan: plan, expiresAt: expires)
    }

    private static func keychainData(service: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess else { return nil }
        return item as? Data
    }

    private static func fileCredentialsData() -> Data? {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/.credentials.json")
        return try? Data(contentsOf: url)
    }
}
