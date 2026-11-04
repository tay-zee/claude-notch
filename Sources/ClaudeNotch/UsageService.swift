import Foundation
import Security

/// Fetches subscription usage from Anthropic's OAuth usage endpoint using the
/// credentials Claude Code stores in the macOS Keychain. When the access token
/// expires it refreshes it itself, caching the rotated pair in an app-local
/// Keychain item so Claude Code's own entry is never modified.
enum UsageService {
    struct Credentials: Equatable {
        let accessToken: String
        /// Raw plan family from the credentials or profile: "pro", "max", …
        var subscriptionType: String?
        /// Server tier id, e.g. "default_claude_max_20x" — the only field
        /// that tells Ultra (formerly Max 20x) apart from Max (formerly 5x).
        var rateLimitTier: String?
        let expiresAt: Date?
        let refreshToken: String?
        /// True when this chain came from the app's own OAuth sign-in rather
        /// than a copy of Claude Code's tokens. Independent chains are never
        /// rotated out from under us, so they never fall back to reading
        /// Claude Code's Keychain item.
        var independent = false

        var planName: String? {
            UsageService.planDisplayName(subscriptionType: subscriptionType, rateLimitTier: rateLimitTier)
        }
    }

    private static let claudeCodeService = "Claude Code-credentials"
    private static let cacheService = "ClaudeNotch-cached-oauth"
    /// Anthropic's public OAuth client id for Claude Code.
    static let oauthClientID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"

    // MARK: - Fetch

    static func fetch() async -> UsageSnapshot {
        var snap = UsageSnapshot()
        snap.fetchedAt = Date()

        // Prefer the app-local token chain: reading our own Keychain item
        // never prompts, whereas Claude Code's item re-prompts every time
        // Claude Code rewrites it (each of its token refreshes resets the
        // access list). Its item is only touched when our chain can't serve.
        let cached = cachedCredentials()
        if let creds = await usableCredentials(from: cached) {
            let result = await performRequest(token: creds.accessToken)
            if result.status != 401 && result.status != 403 {
                apply(result, to: &snap)
                let enriched = result.status == 200 ? await enrichPlan(creds) : creds
                snap.plan = enriched.planName
                return snap
            }
            clearCachedCredentials()
            if creds.independent {
                snap.errorMessage = "Claude sign-in expired — right-click the notch → Sign In to Claude."
                return snap
            }
            // Borrowed chain is dead — fall back to Claude Code's.
        } else if let cached, cached.independent {
            // Independent chain couldn't refresh right now (transient network
            // issue, or genuinely revoked). Never silently fall back to
            // Claude Code's item — that's what triggers Keychain prompts.
            snap.errorMessage = "Couldn't refresh the Claude sign-in — retrying. If this persists, right-click → Sign In to Claude."
            return snap
        }

        guard var creds = claudeCodeCredentials() else {
            snap.errorMessage = "No Claude Code credentials found. Sign in with the Claude Code CLI, then right-click → Refresh."
            return snap
        }

        // Refresh proactively if the token is expired (or about to be).
        if let exp = creds.expiresAt, exp.timeIntervalSinceNow < 60,
           let rt = creds.refreshToken,
           let refreshed = await refreshAccessToken(rt, like: creds) {
            creds = refreshed
        }

        var result = await performRequest(token: creds.accessToken)

        // Stale token that thought it was valid: refresh once and retry.
        if result.status == 401, let rt = creds.refreshToken,
           let refreshed = await refreshAccessToken(rt, like: creds) {
            creds = refreshed
            result = await performRequest(token: creds.accessToken)
        }

        if result.status == 200 {
            creds = await enrichPlan(creds)
            // Seed the app-local chain so future fetches skip Claude Code's
            // item (and its prompts) entirely.
            saveCachedCredentials(creds)
        }
        snap.plan = creds.planName
        apply(result, to: &snap)
        return snap
    }

    /// Returns credentials ready to use without touching Claude Code's
    /// Keychain item: valid as-is, or refreshed via our own chain.
    private static func usableCredentials(from creds: Credentials?) async -> Credentials? {
        guard let creds else { return nil }
        if let exp = creds.expiresAt, exp.timeIntervalSinceNow > 60 { return creds }
        guard let rt = creds.refreshToken else { return nil }
        return await refreshAccessToken(rt, like: creds)
    }

    private static func apply(
        _ result: (status: Int, json: [String: Any]?, errorDescription: String?),
        to snap: inout UsageSnapshot
    ) {
        switch result.status {
        case 200:
            guard let json = result.json else {
                snap.errorMessage = "Unexpected response from the usage API."
                return
            }
            let parsed = parseUsage(json)
            snap.session = parsed.session
            snap.week = parsed.week
            snap.scopedWeeks = parsed.scopedWeeks
            snap.serverHeadline = parsed.serverHeadline
            snap.credits = parsed.credits
            snap.errorMessage = parsed.errorMessage
        case 401, 403:
            snap.errorMessage = "Couldn't refresh the session token — run `claude` in a terminal to sign in again."
        case 429:
            snap.rateLimited = true
            snap.errorMessage = "Rate limited by the usage API — retrying shortly."
        case 0:
            snap.errorMessage = "Network error: \(result.errorDescription ?? "unknown")"
        default:
            snap.errorMessage = "Anthropic API returned HTTP \(result.status)."
        }
    }

    private static func performRequest(token: String) async -> (status: Int, json: [String: Any]?, errorDescription: String?) {
        await getJSON(URL(string: "https://api.anthropic.com/api/oauth/usage")!, token: token)
    }

    private static func getJSON(_ url: URL, token: String) async -> (status: Int, json: [String: Any]?, errorDescription: String?) {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 15
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            return (status, json, nil)
        } catch {
            return (0, nil, error.localizedDescription)
        }
    }

    // MARK: - Parsing

    /// Builds the usage windows from a 200 payload.
    ///
    /// `five_hour` / `seven_day` carry the utilization; the `limits` array
    /// is the structured source of truth on top: one row per meter with the
    /// server's severity, its `is_active` headline pick, and one
    /// `weekly_scoped` row per model-specific limit (e.g. Fable) named via
    /// `scope.model.display_name`. Verified Ultra accounts send
    /// `five_hour: null` and no `session` row — that is a plan feature, not
    /// an error, so the snapshot simply has no session window.
    static func parseUsage(_ json: [String: Any]) -> UsageSnapshot {
        var snap = UsageSnapshot()
        snap.session = window(from: json["five_hour"])
        snap.week = window(from: json["seven_day"])
        parseLimits(json["limits"], into: &snap)
        // Older payload shape: model-scoped weeklies as top-level keys.
        if snap.scopedWeeks.isEmpty, let opus = window(from: json["seven_day_opus"]) {
            snap.scopedWeeks.append(ScopedUsage(name: "Opus", window: opus))
        }
        snap.credits = credits(from: json["extra_usage"])
        if !snap.hasAnyWindow {
            snap.errorMessage = "Usage API responded but no limit windows were found (API plans don't report subscription usage)."
        }
        return snap
    }

    private static func parseLimits(_ any: Any?, into snap: inout UsageSnapshot) {
        guard let limits = any as? [[String: Any]] else { return }
        var active: [Meter] = []
        for entry in limits {
            guard let kind = entry["kind"] as? String,
                  let percent = (entry["percent"] as? NSNumber)?.doubleValue
            else { continue }
            let resets = (entry["resets_at"] as? String).flatMap(parseDate)
            let severity = Severity(serverValue: entry["severity"])
            let w = UsageWindowInfo(percent: min(max(percent, 0), 100), resetsAt: resets, severity: severity)
            let isActive = (entry["is_active"] as? Bool) ?? false
            let meter: Meter

            switch kind {
            case "session":
                if snap.session == nil { snap.session = w } else { snap.session?.severity = severity }
                meter = .session
            case "weekly_all":
                if snap.week == nil { snap.week = w } else { snap.week?.severity = severity }
                meter = .week
            case "weekly_scoped":
                let name = scopeLabel(entry["scope"]) ?? "Model"
                snap.scopedWeeks.append(ScopedUsage(name: name, window: w))
                meter = .scoped(name)
            default:
                // Unknown meters still render when the server labels them:
                // the contract is that a new meter needs no client release.
                guard let name = scopeLabel(entry["scope"]) else { continue }
                snap.scopedWeeks.append(ScopedUsage(name: name, window: w))
                meter = .scoped(name)
            }
            if isActive { active.append(meter) }
        }

        if active.count == 1 {
            snap.serverHeadline = active[0]
        } else if active.contains(.session) {
            snap.serverHeadline = .session
        } else if active.contains(.week) {
            snap.serverHeadline = .week
        }
    }

    private static func scopeLabel(_ any: Any?) -> String? {
        guard let scope = any as? [String: Any] else { return nil }
        for key in ["model", "surface"] {
            if let name = (scope[key] as? [String: Any])?["display_name"] as? String, !name.isEmpty {
                return name
            }
        }
        return nil
    }

    private static func credits(from any: Any?) -> UsageCredits? {
        guard let dict = any as? [String: Any] else { return nil }
        return UsageCredits(
            isEnabled: (dict["is_enabled"] as? Bool) ?? false,
            usedDollars: (dict["used_credits"] as? NSNumber)?.doubleValue ?? 0,
            monthlyLimitDollars: (dict["monthly_limit"] as? NSNumber)?.doubleValue,
            utilization: (dict["utilization"] as? NSNumber)?.doubleValue,
            currency: (dict["currency"] as? String) ?? "USD"
        )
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

    // MARK: - Plan names

    /// Display name for the plan badge. Anthropic renamed the tiers on
    /// 2026-10-30 (Max 5x → Max, Max 20x → Ultra) but the credentials still
    /// say `subscriptionType: "max"` for both, so the rate-limit tier id is
    /// what tells them apart.
    static func planDisplayName(subscriptionType: String?, rateLimitTier: String?) -> String? {
        let tier = rateLimitTier?.lowercased() ?? ""
        if tier.contains("ultra") || tier.contains("max_20x") { return "Ultra" }
        if tier.contains("max_5x") { return "Max" }
        guard let sub = subscriptionType?.lowercased().trimmingCharacters(in: .whitespaces),
              !sub.isEmpty else { return nil }
        switch sub {
        case "max": return "Max"
        case "pro": return "Pro"
        case "ultra": return "Ultra"
        case "team": return "Team"
        case "enterprise": return "Enterprise"
        default: return sub.prefix(1).uppercased() + sub.dropFirst()
        }
    }

    /// `organization_type` from the OAuth profile ("claude_max") → "max".
    static func subscriptionType(fromOrganizationType orgType: String?) -> String? {
        guard var s = orgType?.lowercased(), !s.isEmpty else { return nil }
        if s.hasPrefix("claude_") { s.removeFirst("claude_".count) }
        return s.isEmpty ? nil : s
    }

    private static var profileCheckedAt: Date?

    /// Fills in the plan family and tier for chains that lack them (the
    /// app's own sign-in has no Claude Code credentials to copy them from)
    /// via the OAuth profile endpoint. At most one attempt per hour, and a
    /// failure never affects the usage data.
    private static func enrichPlan(_ creds: Credentials) async -> Credentials {
        guard creds.rateLimitTier == nil || creds.subscriptionType == nil else { return creds }
        if let last = profileCheckedAt, Date().timeIntervalSince(last) < 3600 { return creds }
        profileCheckedAt = Date()

        let result = await getJSON(URL(string: "https://api.anthropic.com/api/oauth/profile")!, token: creds.accessToken)
        guard result.status == 200, let org = result.json?["organization"] as? [String: Any] else { return creds }
        var updated = creds
        if updated.rateLimitTier == nil, let tier = org["rate_limit_tier"] as? String, !tier.isEmpty {
            updated.rateLimitTier = tier
        }
        if updated.subscriptionType == nil {
            updated.subscriptionType = subscriptionType(fromOrganizationType: org["organization_type"] as? String)
        }
        if updated != creds { saveCachedCredentials(updated) }
        return updated
    }

    // MARK: - Token refresh

    private static func refreshAccessToken(_ refreshToken: String, like template: Credentials) async -> Credentials? {
        var request = URLRequest(url: URL(string: "https://console.anthropic.com/v1/oauth/token")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 15
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
            "client_id": oauthClientID,
        ])
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = json["access_token"] as? String
        else { return nil }

        let expiresIn = (json["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        let creds = Credentials(
            accessToken: access,
            subscriptionType: template.subscriptionType,
            rateLimitTier: template.rateLimitTier,
            expiresAt: Date().addingTimeInterval(expiresIn),
            refreshToken: (json["refresh_token"] as? String) ?? refreshToken,
            independent: template.independent
        )
        saveCachedCredentials(creds)
        return creds
    }

    // MARK: - Credentials

    static func claudeCodeCredentials() -> Credentials? {
        (keychainData(service: claudeCodeService) ?? fileCredentialsData())
            .flatMap(parseCredentials)
    }

    static func cachedCredentials() -> Credentials? {
        keychainData(service: cacheService).flatMap(parseCredentials)
    }

    static func clearCachedCredentials() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: cacheService,
            kSecAttrAccount as String: "oauth",
        ]
        SecItemDelete(query as CFDictionary)
    }

    private static func parseCredentials(_ data: Data) -> Credentials? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = root["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String else { return nil }

        var expires: Date?
        if let ms = (oauth["expiresAt"] as? NSNumber)?.doubleValue {
            expires = Date(timeIntervalSince1970: ms / 1000)
        }
        let sub = (oauth["subscriptionType"] as? String).flatMap { $0.isEmpty ? nil : $0.lowercased() }
        let tier = (oauth["rateLimitTier"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return Credentials(
            accessToken: token,
            subscriptionType: sub,
            rateLimitTier: tier,
            expiresAt: expires,
            refreshToken: oauth["refreshToken"] as? String,
            independent: (oauth["independent"] as? Bool) ?? false
        )
    }

    static func saveCachedCredentials(_ creds: Credentials) {
        var oauth: [String: Any] = ["accessToken": creds.accessToken]
        if let rt = creds.refreshToken { oauth["refreshToken"] = rt }
        if let exp = creds.expiresAt { oauth["expiresAt"] = exp.timeIntervalSince1970 * 1000 }
        if let sub = creds.subscriptionType { oauth["subscriptionType"] = sub }
        if let tier = creds.rateLimitTier { oauth["rateLimitTier"] = tier }
        if creds.independent { oauth["independent"] = true }
        guard let data = try? JSONSerialization.data(withJSONObject: ["claudeAiOauth": oauth]) else { return }

        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: cacheService,
            kSecAttrAccount as String: "oauth",
        ]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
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
