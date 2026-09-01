# Claude Notch

A focus-aware macOS notch app that shows your Claude subscription usage — session, weekly, and per-model limits — as a subtle extension of the notch that expands on hover.

Built for people who live in Claude Code and want to see their limits at a glance without breaking flow.

## Features

- **Notch-native** — a slim black tongue grows out of the notch with a color-coded strip showing your 5-hour session usage (green → amber → red). On non-notched displays it draws a small island at the top center.
- **Hover to expand** — springs open into a panel with your 5-hour session gauge and reset countdown, weekly limits (all models plus model-scoped ones like Fable/Opus, labeled straight from the API), your plan badge, and local token throughput over the last 24h.
- **Burn-rate forecast** — samples your session utilization over time and projects forward: *"pace 12%/h · caps out 40m before reset."* The collapsed strip shifts color when you're on pace to run out, even while the raw percentage still looks safe.
- **Threshold notifications** — macOS notifications at 80% and 95% for every usage window, fired once per window, so limits reach you even when the notch is hidden.
- **Focus-aware** — by default it only appears while VS Code or the Claude desktop app is frontmost (right-click → toggle to show everywhere), fades out when any app goes fullscreen, and never steals keyboard focus.
- **Weekly warning dot** — a small dot beside the session strip when weekly or model-scoped usage passes 75%, pulsing past 90%.
- **Polite polling** — refreshes every 60s only while visible, stops entirely when hidden, refreshes immediately when you switch back. Rate-limit responses degrade quietly to last-known data.
- **Token auto-refresh** — when the access token expires it refreshes via Anthropic's OAuth endpoint, caching the pair in an app-local Keychain item. Claude Code's own Keychain entry is never modified.

## Requirements

- macOS 13+
- [Claude Code](https://claude.com/claude-code) installed and signed in with a Claude subscription (Pro/Max). The app reads *your* credentials from *your* Keychain and shows your usage — without Claude Code it has nothing to display.

## Install

Grab the notarized build from [Releases](../../releases), unzip, and drag **Claude Notch.app** into /Applications.

On first launch:

1. macOS asks for Keychain access ("Claude Notch wants to use your confidential information…") — click **Always Allow**. This is the app reading the OAuth token Claude Code stores, so it can ask Anthropic for your usage.
2. Approve the notification prompt if you want the 80%/95% limit alerts.

Right-click the notch for: Refresh Now, Sign In to Claude, the focus-filter toggle, Launch at Login, and Quit.

**If macOS keeps asking for Keychain permission:** Claude Code rotates its tokens daily and resets its Keychain item's access list each time, which re-triggers the prompt for any app reading it. Right-click → **Sign In to Claude…** gives Claude Notch its own sign-in (browser approval, paste the code) and an independent token chain — after that it never reads Claude Code's Keychain item again and the prompts stop for good.

## Build from source

No Xcode project — it's a plain Swift Package:

```sh
./build.sh              # builds build/Claude Notch.app (ad-hoc signed)
./build.sh --install    # …and installs to /Applications, relaunching it
```

If a Developer ID or Apple Development certificate is in your Keychain, `build.sh` signs with it automatically (a stable signature makes the Keychain "Always Allow" stick across rebuilds). `scripts/release.sh` produces a notarized, stapled zip — see the comments in that file for the one-time `notarytool` credential setup.

The app icon is generated from code: `swift scripts/make-icon.swift && iconutil -c icns AppIcon.iconset -o AppIcon.icns`.

## How it works

- Reads the OAuth credentials Claude Code stores in the macOS Keychain (`Claude Code-credentials`, with `~/.claude/.credentials.json` as a fallback) and calls Anthropic's `api/oauth/usage` endpoint — the same data the `/usage` command in Claude Code shows. Usage windows are parsed from the structured `limits` array, so model-scoped weekly limits appear automatically with the API's own display names.
- Token throughput is computed locally from the JSONL transcripts under `~/.claude/projects`.
- Fullscreen detection uses the window list (no accessibility permissions needed); the focus filter matches frontmost-app bundle IDs.

**Privacy:** nothing is sent anywhere except `api.anthropic.com` / `console.anthropic.com`. No analytics, no third-party services, no data leaves your machine.

## License

[MIT](LICENSE) — free to download, use, copy, and modify.

---

*Built one-shot with [Claude Code](https://claude.com/claude-code), notch to notarization.*
