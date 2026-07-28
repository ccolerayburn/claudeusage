# Claude Usage Widget

A tiny always-on-top desktop widget that mirrors Claude Code's current usage model.
Usage-credit accounts show the real dollar amount available this month; older plan
accounts automatically fall back to session (5-hour) and weekly (7-day) limit bars.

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
- The main number is the current monthly amount available (`limit − spent`).
- The monthly spend bar is color-coded: green < 70%, amber 70–90%, red ≥ 90%.
- Accounts that still use rolling limits continue to get the legacy percentage view.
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

If the project folder moves, run `setup-taskbar.ps1` again. It also updates an existing
**Claude Usage** taskbar pin so it cannot keep launching a stale copy from the old path.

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

- Uses a current `CLAUDE_CODE_OAUTH_TOKEN` when Claude Code provides one, otherwise
  reads the OAuth access token from `%USERPROFILE%\.claude\.credentials.json`, then calls
  `https://api.anthropic.com/api/oauth/usage` — the exact endpoint `/usage` uses.
- Current usage-credit responses are read from `extra_usage`: `monthly_limit`,
  `used_credits`, `utilization`, and `currency`. Anthropic returns the money fields
  in minor units (cents), and the widget converts them for display.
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

- **Sign-in:** if no reusable OAuth token is available on this PC, the widget asks you
  to open Claude Code and run `/login`. It does **not** refresh tokens itself (by
  design, to avoid interfering with Claude Code's session).
- Sonnet/Opus-specific weekly bars appear only in legacy mode and only when returned.
- The endpoint is an internal Claude Code OAuth API, not a documented public API — it
  could change. If the bars stop updating after a Claude Code update, re-check the
  response shape in `Get-Usage` / `Update-Widget`.
