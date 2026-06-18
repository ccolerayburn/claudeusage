# Claude Usage Widget

A tiny always-on-top desktop widget that mirrors Claude Code's `/usage` — session
(5-hour) and weekly (7-day) limit bars — so you can keep it visible on top of any app.

Zero install: pure PowerShell + WPF (the .NET that ships with Windows). No Node, no Electron.

## Run it

Double-click **`Claude Usage.bat`** (most reliable), or **`Claude Usage.vbs`**
(same thing, no console flash). The window appears at the **top-right of your primary
monitor** — on this machine that's the center landscape display (DISPLAY2). Drag it
wherever you like.

Or from a terminal:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\claude-usage-widget.ps1"
```

The window opens at the top-right of your primary screen, always on top.
- **Drag** anywhere to move it.
- **↻** refreshes immediately. **✕** closes it.
- Bars are color-coded: green < 70%, amber 70–90%, red ≥ 90%.
- The footer shows the last update time, or a warning if the token is stale.

## Custom icon & pinning to the taskbar

The widget uses a custom burnt-orange gauge icon (`claude-usage.ico`) instead of the
PowerShell icon — both for the running window's taskbar button and for the pinned shortcut.

One-time setup:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\setup-taskbar.ps1"
```

This creates a **Claude Usage** shortcut in the Start Menu (and this folder) that launches
the widget with no console window, uses the custom icon, and carries an
**AppUserModelID** (`ChaseCole.ClaudeUsage`) so the running window groups under the pinned
shortcut instead of showing a separate "PowerShell" button.

Then pin it (Windows 11 blocks *programmatic* taskbar pinning, so this last step is manual):

1. Open Start, search **Claude Usage**, and launch it (or double-click the new
   `Claude Usage.lnk` in this folder).
2. Right-click its **taskbar button → Pin to taskbar**.

The pinned button shows the gauge icon and relaunches the widget when clicked.
To regenerate the icon art, run `make-icon.ps1`.

## Start automatically at login

Press `Win+R`, type `shell:startup`, Enter, then drop a shortcut to
`Claude Usage.vbs` into that folder.

## How it works

- Reads your OAuth access token **fresh on every poll** from
  `%USERPROFILE%\.claude\.credentials.json`, then calls
  `https://api.anthropic.com/api/oauth/usage` — the exact endpoint `/usage` uses.
- **Auto-refresh every 5 minutes** (`$PollSeconds = 300`). Usage moves slowly, so this is
  plenty and keeps request volume low.
- **Rate-limit backoff:** if the endpoint returns HTTP 429 (Too Many Requests), the widget
  doubles its interval each time (up to `$MaxBackoff`, default 30 min) and shows
  "rate limited (429) — backing off to N min". A successful poll resets it to 5 min.
- **Single instance:** only one widget ever runs/polls — launching a second copy detects
  the first (via a named mutex) and exits immediately. This prevents several windows from
  hammering the endpoint in parallel (the usual cause of a 429).
- **Manual ↻** is throttled to once per 15 seconds (`$MinManual`).
- Because the token is re-read each poll, it transparently picks up refreshes that
  Claude Code performs while it's running.

All three knobs (`$PollSeconds`, `$MaxBackoff`, `$MinManual`) live in the Config block
near the top of `claude-usage-widget.ps1`.

## Troubleshooting (can't see the window?)

- It opens at the **top-right of the primary monitor** (center display here). It's now a
  solid, taskbar-listed window — look for a **"Claude Usage"** taskbar button or `Alt+Tab`
  to it.
- A startup log is written to **`%TEMP%\claude-usage-widget.log`** — it records the
  launch, the window position, a `window shown` line, and any fatal error. If the window
  never appears, check that log first.
- The window deliberately does **not** use a transparent/layered style, because those can
  render blank on managed or virtualized desktops without GPU acceleration.

## Notes / limits

- **Token expiry:** if the token expires and Claude Code isn't running to refresh it,
  the widget shows "Token expired — open/run Claude Code to refresh." It does **not**
  refresh the token itself (by design, to avoid interfering with Claude Code's session).
- Opus/Sonnet-specific weekly bars appear only when the API returns them (they're
  `null` on plans without separate model buckets, so that row stays hidden).
- The endpoint is an internal Claude Code OAuth API, not a documented public API — it
  could change. If the bars stop updating after a Claude Code update, re-check the
  response shape in `Get-Usage` / `Update-Widget`.
