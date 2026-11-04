import AppKit
import CryptoKit

/// One-time OAuth sign-in (authorization code + PKCE, the same flow the
/// Claude Code CLI uses). Gives the app an independent token chain so it
/// never needs to read Claude Code's Keychain item — whose access list is
/// reset by Claude Code's daily token rotation, causing recurring prompts.
@MainActor
enum OAuthSignIn {
    private static let redirectURI = "https://console.anthropic.com/oauth/code/callback"
    private static var pendingVerifier: String?

    static func begin(onSuccess: @escaping () -> Void) {
        let verifier = randomURLSafeString()
        pendingVerifier = verifier
        let challenge = base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))

        var comps = URLComponents(string: "https://claude.ai/oauth/authorize")!
        comps.queryItems = [
            URLQueryItem(name: "code", value: "true"),
            URLQueryItem(name: "client_id", value: UsageService.oauthClientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "scope", value: "org:create_api_key user:profile user:inference"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: verifier),
        ]
        NSWorkspace.shared.open(comps.url!)
        promptForCode(onSuccess: onSuccess)
    }

    private static func promptForCode(onSuccess: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = "Paste your authorization code"
        alert.informativeText = "A Claude sign-in page opened in your browser. Approve access, copy the code it shows, and paste it here."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        field.placeholderString = "code#state"
        alert.accessoryView = field
        alert.addButton(withTitle: "Sign In")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let raw = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            if await exchange(raw) {
                onSuccess()
            } else {
                let fail = NSAlert()
                fail.messageText = "Sign-in failed"
                fail.informativeText = "The code couldn't be exchanged for a token. Try Sign In again and paste the full code, including the part after the # if present."
                fail.runModal()
            }
        }
    }

    private static func exchange(_ raw: String) async -> Bool {
        guard let verifier = pendingVerifier, !raw.isEmpty else { return false }
        let parts = raw.split(separator: "#", maxSplits: 1)
        let code = String(parts.first ?? "")
        let state = parts.count > 1 ? String(parts[1]) : verifier

        var request = URLRequest(url: URL(string: "https://console.anthropic.com/v1/oauth/token")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 20
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "grant_type": "authorization_code",
            "code": code,
            "state": state,
            "client_id": UsageService.oauthClientID,
            "redirect_uri": redirectURI,
            "code_verifier": verifier,
        ])
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = json["access_token"] as? String
        else { return false }

        let expiresIn = (json["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        UsageService.saveCachedCredentials(UsageService.Credentials(
            accessToken: access,
            subscriptionType: nil,
            rateLimitTier: nil,
            expiresAt: Date().addingTimeInterval(expiresIn),
            refreshToken: json["refresh_token"] as? String,
            independent: true
        ))
        pendingVerifier = nil
        return true
    }

    private static func randomURLSafeString() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
