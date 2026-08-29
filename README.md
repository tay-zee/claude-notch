# Claude Notch

A focus-aware macOS notch app that shows your Claude subscription usage.

- **Collapsed**: the notch grows a slim black tongue with a color-coded strip showing your 5-hour session usage (green → amber → red).
- **Hover the notch**: it springs open into an island showing your 5-hour session gauge with reset countdown, weekly limits (all models + Opus), your plan, and local token throughput over the last 24h.
- **Focus-aware**: by default it only appears while VS Code or the Claude desktop app is frontmost (toggle "Only Show in VS Code & Claude" in the right-click menu to show it everywhere), fades out whenever the frontmost app goes fullscreen, and never steals keyboard focus. A dot beside the session strip warns when weekly or Fable usage passes 75%, pulsing past 90%.

## How it gets your usage

Reads the OAuth credentials Claude Code stores in your macOS Keychain
(`Claude Code-credentials`, with `~/.claude/.credentials.json` as fallback) and
calls Anthropic's `api/oauth/usage` endpoint — the same data the `/usage`
command in Claude Code shows. Nothing is sent anywhere except api.anthropic.com.
Token throughput is computed locally from `~/.claude/projects/**/*.jsonl`.
Refreshes every 60 seconds.

## Build & run

```sh
./build.sh
open "build/Claude Notch.app"
```

First launch triggers a Keychain prompt ("ClaudeNotch wants to use your
confidential information…") — click **Always Allow** so it can read the Claude
Code token on every refresh.

## Controls

Right-click the notch: **Refresh Now**, **Launch at Login**, **Quit**.

## Requirements

macOS 13+, Claude Code signed in with a Pro/Max subscription. Works on
non-notched displays too (draws a small island at the top center).
