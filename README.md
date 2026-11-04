# Claude Notch

A focus-aware macOS notch app that shows your Claude subscription usage — the 5-hour window, weekly and per-model limits, and usage credits — as a subtle extension of the notch that expands on hover.

Built for people who live in Claude Code and want to see their limits at a glance without breaking flow.

## Features

- **Notch-native** — a slim black tongue grows out of the notch with a color-coded strip (green → amber → red) showing the limit that matters: the 5-hour window on Pro and Max, or the weekly window on a verified Ultra account, which has no 5-hour limit. The server's own grading of each window is honoured on top. On non-notched displays it draws a small island at the top center.
- **Live Claude Code activity** — a cyan dot pulses beside the strip while any Claude Code session is working and turns green for two minutes after one finishes, so a glance says "your turn". The expanded panel lists your running sessions by project with working / done / idle and how long. Read from Claude Code's own session registry: no hooks are installed, nothing in your settings is touched.
- **Hover to expand** — springs open into a panel with a glowing gauge for the headline limit and its reset countdown, bars for every other window (weekly across all models, plus model-scoped ones like Fable, labeled straight from the API) with reset countdowns and clock times, your plan badge (Pro / Max / Ultra), your usage-credits spend when credits are on, an hourly token histogram for the last 24h with the split by model, and Claude's system status from status.claude.com.
- **Budget line** — a tick on the gauge and on every bar marks how far through the window you are. Usage past the tick means you're spending faster than the window refills; behind it, you have room.
- **Burn-rate forecast** — samples your utilization over time and projects forward. The 5-hour window reads per hour (*"pace 12%/h · caps out 40m before reset"*); the weekly window reads per day and averages over three days, surviving relaunches (*"weekly pace 9%/day · caps out 1d 4h before reset"*). The collapsed strip shifts color when you're on pace to run out, even while the raw percentage still looks safe.
- **Threshold notifications** — macOS notifications at 80% and 95% for every usage window, fired once per window, with the reset time and a note when usage credits will take over.
- **Focus-aware** — by default it only appears while VS Code or the Claude desktop app is frontmost (right-click → toggle to show everywhere), fades out when any app goes fullscreen, and never steals keyboard focus.
- **Warning dot** — a small dot beside the strip when any window it isn't showing passes 75%, pulsing past 90%.
- **Polite polling** — refreshes usage every 60s and the status page every 5 minutes, only while visible; session activity is a 3-second scan of a handful of local files. Everything stops when hidden and refreshes immediately when you switch back. Rate-limit responses degrade quietly to last-known data.
- **Token auto-refresh** — when the access token expires it refreshes via Anthropic's OAuth endpoint, caching the pair in an app-local Keychain item. Claude Code's own Keychain entry is never modified.

## Requirements

- macOS 13+
- [Claude Code](https://claude.com/claude-code) installed and signed in with a Claude subscription (Pro, Max or Ultra). The app reads *your* credentials from *your* Keychain and shows your usage — without Claude Code it has nothing to display.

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
swift test              # parsing, forecasting and formatting tests
```

If a Developer ID or Apple Development certificate is in your Keychain, `build.sh` signs with it automatically (a stable signature makes the Keychain "Always Allow" stick across rebuilds). `scripts/release.sh` produces a notarized, stapled zip — see the comments in that file for the one-time `notarytool` credential setup.

The app icon is generated from code: `swift scripts/make-icon.swift && iconutil -c icns AppIcon.iconset -o AppIcon.icns`.

## How it works

- Reads the OAuth credentials Claude Code stores in the macOS Keychain (`Claude Code-credentials`, with `~/.claude/.credentials.json` as a fallback) and calls Anthropic's `api/oauth/usage` endpoint — the same data the `/usage` command in Claude Code shows. Usage windows are parsed from the structured `limits` array: one row per meter with the server's severity and its headline pick, so model-scoped weekly limits appear automatically with the API's own display names and a verified Ultra account's missing 5-hour window is treated as what it is, not as an error.
- The plan badge comes from the rate-limit tier in the credentials (Anthropic renamed Max 20x to Ultra and Max 5x to Max on 2026-10-30; the tier id is what tells them apart). The app's own sign-in has no credentials file to copy it from, so it asks the OAuth profile endpoint once instead.
- Token throughput, the hourly histogram and the per-model split are computed locally from the JSONL transcripts under `~/.claude/projects`.
- Live sessions come from `~/.claude/sessions/<pid>.json`, which Claude Code maintains for every running session (status busy/idle, working directory, timestamps). A file only counts while its pid is a live Claude process.
- System status is the public Statuspage feed at `status.claude.com/api/v2/status.json`.
- Fullscreen detection uses the window list (no accessibility permissions needed); the focus filter matches frontmost-app bundle IDs.

**Privacy:** nothing is sent anywhere except `api.anthropic.com` / `console.anthropic.com` (your usage, with your token) and an unauthenticated read of `status.claude.com`. No analytics, no third-party services, no data leaves your machine.

## License

[MIT](LICENSE) — free to download, use, copy, and modify.

---

*Built one-shot with [Claude Code](https://claude.com/claude-code), notch to notarization.*
