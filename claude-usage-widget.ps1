#requires -Version 5.1
param(
    [switch]$Preview,
    [string]$ScreenshotPath
)

<#
  Claude Usage Widget
  --------------------
  A tiny always-on-top WPF window that mirrors Claude Code's current usage model.
  Usage-credit accounts show the real dollar amount available this month. Older
  plan accounts fall back to the rolling session and weekly percentage bars.

  Data source: https://api.anthropic.com/api/oauth/usage  (the same endpoint /usage uses)
  Auth:        OAuth access token read fresh from %USERPROFILE%\.claude\.credentials.json
               on every poll, so it transparently picks up token refreshes that happen
               while Claude Code is running.

  Launch silently (no console window) with: Claude Usage.vbs
#>

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

# --- startup logging (so hidden/silent launches still leave a trace) ---
$script:LogPath = Join-Path $env:TEMP 'claude-usage-widget.log'
function Write-Log($msg) {
    try { Add-Content -Path $script:LogPath -Value ("{0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $msg) } catch {}
}
Write-Log "=== launch (PID $PID) ==="
trap { Write-Log "FATAL: $($_.Exception.Message)`n$($_.ScriptStackTrace)"; continue }

# --- distinct app identity so the taskbar button doesn't merge with other
#     PowerShell windows and so a pinned shortcut (same ID) resolves correctly ---
$script:AppId = 'ChaseCole.ClaudeUsage'
try {
    Add-Type -Namespace ChaseOS -Name Shell -MemberDefinition `
        '[System.Runtime.InteropServices.DllImport("shell32.dll")] public static extern int SetCurrentProcessExplicitAppUserModelID(string appID);' `
        -ErrorAction SilentlyContinue
    [ChaseOS.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId) | Out-Null
} catch { Write-Log "AUMID set failed: $($_.Exception.Message)" }

# --- single instance: only one widget should ever poll the endpoint ---
$createdNew = $false
$script:Mutex = New-Object System.Threading.Mutex($true, 'Local\ChaseOS.ClaudeUsageWidget', [ref]$createdNew)
if (-not $createdNew) {
    Write-Log "another instance is already running; exiting"
    return
}

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------
$script:CredPath    = Join-Path $env:USERPROFILE '.claude\.credentials.json'
$script:UsageUrl    = 'https://api.anthropic.com/api/oauth/usage'
$script:PollSeconds = 300    # base auto-refresh interval (usage moves slowly; 5 min is plenty)
$script:MaxBackoff  = 1800   # cap backoff at 30 min after repeated 429s
$script:MinManual   = 15     # ignore manual refresh clicks closer together than this (seconds)
$script:BarWidth    = 280    # must match Bar*Bg width in XAML

# adaptive-refresh / rate-limit state
$script:CurInterval  = $script:PollSeconds
$script:LastFetch    = [DateTime]::MinValue

# ---------------------------------------------------------------------------
# Data
# ---------------------------------------------------------------------------
function Get-Usage {
    if ($Preview) {
        if ($env:CLAUDE_USAGE_WIDGET_PREVIEW_MODE -eq 'legacy') {
            return [pscustomobject]@{
                five_hour = [pscustomobject]@{ utilization = 42; resets_at = (Get-Date).AddHours(2).ToString('o') }
                seven_day = [pscustomobject]@{ utilization = 68; resets_at = (Get-Date).AddDays(3).ToString('o') }
                seven_day_sonnet = [pscustomobject]@{ utilization = 21; resets_at = (Get-Date).AddDays(3).ToString('o') }
            }
        }
        if ($env:CLAUDE_USAGE_WIDGET_PREVIEW_MODE -eq 'unlimited') {
            return [pscustomobject]@{
                extra_usage = [pscustomobject]@{
                    is_enabled = $true
                    monthly_limit = $null
                    used_credits = 4137
                    utilization = 0
                    currency = 'USD'
                }
            }
        }
        return [pscustomobject]@{
            extra_usage = [pscustomobject]@{
                is_enabled   = $true
                monthly_limit = 15000
                used_credits  = 4137
                utilization   = 27.58
                currency      = 'USD'
            }
        }
    }

    # Claude Code can inject its OAuth token for child processes. Prefer that
    # current session token, then fall back to the legacy credentials file.
    $accessToken = $env:CLAUDE_CODE_OAUTH_TOKEN

    if (-not (Test-Path $script:CredPath)) {
        if (-not $accessToken) {
            throw "No Claude Code sign-in found. Run Claude Code and use /login on this PC."
        }
    }

    if (-not $accessToken) {
        $creds = Get-Content $script:CredPath -Raw | ConvertFrom-Json
        $o = $creds.claudeAiOauth
        if (-not $o -or -not $o.accessToken) {
            throw "No active Claude Code OAuth session. Open Claude Code and use /login on this PC."
        }

        if ($o.expiresAt -and ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() -gt [int64]$o.expiresAt)) {
            throw "Claude Code session expired. Open Claude Code to refresh it."
        }
        $accessToken = $o.accessToken
    }

    $headers = @{
        'Authorization'     = "Bearer $accessToken"
        'anthropic-beta'    = 'oauth-2025-04-20'
        'anthropic-version' = '2023-06-01'
    }
    return Invoke-RestMethod -Uri $script:UsageUrl -Headers $headers -Method Get -TimeoutSec 20
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
function Get-PctColor([double]$pct) {
    if ($pct -ge 90) { return '#FF5C5C' }   # red
    if ($pct -ge 70) { return '#FFB454' }   # amber
    return '#4ED6A1'                          # green
}

function Format-Reset($resetsAt) {
    if (-not $resetsAt) { return '' }
    try {
        $dt = [DateTimeOffset]::Parse($resetsAt).ToLocalTime()
        $span = $dt - [DateTimeOffset]::Now
        if ($span.TotalSeconds -le 0) { return "resets now" }
        $h = [math]::Floor($span.TotalHours)
        $m = $span.Minutes
        $rel = if ($h -gt 0) { "${h}h ${m}m" } else { "${m}m" }
        return ("resets in {0}  ({1:h:mm tt})" -f $rel, $dt.LocalDateTime)
    } catch { return '' }
}

function Format-Money([double]$minorUnits, [string]$currency = 'USD') {
    $amount = $minorUnits / 100.0
    $code = if ($currency) { $currency.ToUpperInvariant() } else { 'USD' }
    switch ($code) {
        'USD' { return ('$' + $amount.ToString('N2', [Globalization.CultureInfo]::GetCultureInfo('en-US'))) }
        'CAD' { return ('CA$' + $amount.ToString('N2', [Globalization.CultureInfo]::GetCultureInfo('en-CA'))) }
        'GBP' { return ([char]0x00A3 + $amount.ToString('N2', [Globalization.CultureInfo]::GetCultureInfo('en-GB'))) }
        'EUR' { return ([char]0x20AC + $amount.ToString('N2', [Globalization.CultureInfo]::GetCultureInfo('de-DE'))) }
        default { return ('{0} {1}' -f $code, $amount.ToString('N2', [Globalization.CultureInfo]::InvariantCulture)) }
    }
}

function Format-Month-Reset {
    $now = Get-Date
    $nextMonth = ([datetime]::new($now.Year, $now.Month, 1)).AddMonths(1)
    return ("resets {0:MMM d} at {0:h:mm tt}" -f $nextMonth)
}

# ---------------------------------------------------------------------------
# UI
# ---------------------------------------------------------------------------
[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Claude Usage" Width="324" SizeToContent="Height"
        WindowStyle="None" Background="#1E1F22"
        Topmost="True" ResizeMode="NoResize" ShowInTaskbar="True"
        WindowStartupLocation="Manual">
  <Border CornerRadius="0" Background="#1E1F22" BorderBrush="#3A3B3F" BorderThickness="1" Padding="16,12,16,14">
    <StackPanel>
      <!-- Title bar -->
      <Grid Margin="0,0,0,10">
        <StackPanel Orientation="Horizontal">
          <Ellipse Width="9" Height="9" Fill="#D97757" VerticalAlignment="Center"/>
          <TextBlock Text="CLAUDE USAGE" Foreground="#E6E6E6" FontFamily="Segoe UI Semibold"
                     FontSize="11" Margin="8,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
          <TextBlock x:Name="RefreshBtn" Text="&#x21bb;" Foreground="#8A8B8F" FontSize="14"
                     Margin="0,0,10,0" Cursor="Hand" ToolTip="Refresh now"/>
          <TextBlock x:Name="CloseBtn" Text="&#x2715;" Foreground="#8A8B8F" FontSize="13"
                     Cursor="Hand" ToolTip="Close"/>
        </StackPanel>
      </Grid>

      <!-- Current usage-credit accounts -->
      <StackPanel x:Name="CreditsPanel" Visibility="Collapsed">
        <TextBlock x:Name="AvailableAmount" Text="--" Foreground="#FFFFFF"
                   FontFamily="Segoe UI Semibold" FontSize="29" LineHeight="34"/>
        <TextBlock x:Name="AvailableLabel" Text="available this month" Foreground="#B8B9BD"
                   FontFamily="Segoe UI" FontSize="11.5" Margin="1,-1,0,12"/>
        <Grid x:Name="CreditsMeter">
          <StackPanel>
            <Grid Margin="0,0,0,2">
              <TextBlock Text="Monthly usage" Foreground="#B8B9BD" FontFamily="Segoe UI" FontSize="12"/>
              <TextBlock x:Name="SpentPct" Text="--%" Foreground="#FFFFFF"
                         FontFamily="Segoe UI Semibold" FontSize="12" HorizontalAlignment="Right"/>
            </Grid>
            <Border Width="280" Height="7" CornerRadius="4" Background="#33343A"
                    HorizontalAlignment="Left" Margin="0,3,0,5">
              <Border x:Name="CreditsFill" Width="0" Height="7" CornerRadius="4"
                      Background="#4ED6A1" HorizontalAlignment="Left"/>
            </Border>
          </StackPanel>
        </Grid>
        <TextBlock x:Name="SpentLine" Text="" Foreground="#9A9B9F" FontFamily="Segoe UI"
                   FontSize="10.5"/>
        <TextBlock x:Name="MonthReset" Text="" Foreground="#76777B" FontFamily="Segoe UI"
                   FontSize="10.5" Margin="0,2,0,0"/>
      </StackPanel>

      <!-- Legacy rolling-limit accounts -->
      <StackPanel x:Name="LimitsPanel">
        <Grid Margin="0,0,0,2">
          <TextBlock Text="Session (5h)" Foreground="#B8B9BD" FontFamily="Segoe UI" FontSize="12"/>
          <TextBlock x:Name="Pct5" Text="--%" Foreground="#FFFFFF" FontFamily="Segoe UI Semibold"
                     FontSize="12" HorizontalAlignment="Right"/>
        </Grid>
        <Border Width="280" Height="7" CornerRadius="4" Background="#33343A" HorizontalAlignment="Left" Margin="0,3,0,2">
          <Border x:Name="Bar5Fill" Width="0" Height="7" CornerRadius="4" Background="#4ED6A1" HorizontalAlignment="Left"/>
        </Border>
        <TextBlock x:Name="Reset5" Text="" Foreground="#76777B" FontFamily="Segoe UI" FontSize="10.5" Margin="0,0,0,10"/>

        <Grid Margin="0,0,0,2">
          <TextBlock Text="Weekly (7d)" Foreground="#B8B9BD" FontFamily="Segoe UI" FontSize="12"/>
          <TextBlock x:Name="Pct7" Text="--%" Foreground="#FFFFFF" FontFamily="Segoe UI Semibold"
                     FontSize="12" HorizontalAlignment="Right"/>
        </Grid>
        <Border Width="280" Height="7" CornerRadius="4" Background="#33343A" HorizontalAlignment="Left" Margin="0,3,0,2">
          <Border x:Name="Bar7Fill" Width="0" Height="7" CornerRadius="4" Background="#4ED6A1" HorizontalAlignment="Left"/>
        </Border>
        <TextBlock x:Name="Reset7" Text="" Foreground="#76777B" FontFamily="Segoe UI" FontSize="10.5"/>

        <StackPanel x:Name="ModelPanel" Visibility="Collapsed" Margin="0,10,0,0">
          <Grid Margin="0,0,0,2">
            <TextBlock x:Name="ModelLabel" Text="Weekly model" Foreground="#B8B9BD" FontFamily="Segoe UI" FontSize="12"/>
            <TextBlock x:Name="PctModel" Text="--%" Foreground="#FFFFFF" FontFamily="Segoe UI Semibold"
                       FontSize="12" HorizontalAlignment="Right"/>
          </Grid>
          <Border Width="280" Height="7" CornerRadius="4" Background="#33343A" HorizontalAlignment="Left" Margin="0,3,0,2">
            <Border x:Name="BarModelFill" Width="0" Height="7" CornerRadius="4" Background="#4ED6A1" HorizontalAlignment="Left"/>
          </Border>
        </StackPanel>
      </StackPanel>

      <!-- Status / footer -->
      <TextBlock x:Name="Status" Text="Loading..." Foreground="#76777B" FontFamily="Segoe UI"
                 FontSize="10" Margin="0,11,0,0" TextWrapping="Wrap"/>
    </StackPanel>
  </Border>
</Window>
"@

$reader = New-Object System.Xml.XmlNodeReader $xaml
$win    = [Windows.Markup.XamlReader]::Load($reader)

# Window/taskbar icon
$icoPath = Join-Path $PSScriptRoot 'claude-usage.ico'
if (Test-Path $icoPath) {
    try { $win.Icon = New-Object Windows.Media.Imaging.BitmapImage ([Uri]$icoPath) }
    catch { Write-Log "icon load failed: $($_.Exception.Message)" }
}

# Element refs
$els = @{}
foreach ($n in 'CreditsPanel','AvailableAmount','AvailableLabel','CreditsMeter',
                'SpentPct','CreditsFill','SpentLine','MonthReset','LimitsPanel',
                'Pct5','Bar5Fill','Reset5','Pct7','Bar7Fill','Reset7',
                'ModelPanel','ModelLabel','PctModel','BarModelFill',
                'Status','CloseBtn','RefreshBtn') {
    $els[$n] = $win.FindName($n)
}

# Position: top-right of primary working area
$wa = [System.Windows.SystemParameters]::WorkArea
$win.Left = $wa.Right - $win.Width - 16
$win.Top  = $wa.Top + 16
Write-Log ("positioned at Left={0} Top={1} (WorkArea right={2})" -f $win.Left, $win.Top, $wa.Right)

# Drag to move (anywhere on the window)
$win.Add_MouseLeftButtonDown({ param($s,$e) if ($e.ButtonState -eq 'Pressed') { $win.DragMove() } })

# Buttons - handle on button-DOWN and mark handled so the window's DragMove
# (which captures the mouse) never starts and swallows the click.
$els.CloseBtn.Add_MouseLeftButtonDown({ param($s,$e) $e.Handled = $true; $win.Close() })
$els.RefreshBtn.Add_MouseLeftButtonDown({ param($s,$e) $e.Handled = $true; Update-Widget -Manual })

function Set-Bar($fill, [double]$pct) {
    $p = [math]::Max(0, [math]::Min(100, $pct))
    $fill.Width = [math]::Round(($p / 100.0) * $script:BarWidth)
    $fill.Background = (New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString((Get-PctColor $p))))
}

function Set-Status([string]$text, [string]$color) {
    $els.Status.Foreground = (New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($color)))
    $els.Status.Text = $text
}

function Update-Widget([switch]$Manual) {
    # Throttle manual refresh spamming so we never hammer the endpoint.
    if ($Manual -and ([DateTime]::Now - $script:LastFetch).TotalSeconds -lt $script:MinManual) {
        Set-Status ("wait {0}s between manual refreshes" -f $script:MinManual) '#FFB454'
        return
    }
    $script:LastFetch = [DateTime]::Now
    try {
        $u = Get-Usage

        $extraProp = $u.PSObject.Properties['extra_usage']
        $extra = if ($extraProp) { $extraProp.Value } else { $null }
        $hasCreditNumbers = $extra -and
            ($null -ne $extra.monthly_limit -or $null -ne $extra.used_credits)

        if ($hasCreditNumbers) {
            $els.CreditsPanel.Visibility = 'Visible'
            $els.LimitsPanel.Visibility = 'Collapsed'

            $currency = if ($extra.currency) { [string]$extra.currency } else { 'USD' }
            $hasLimit = $null -ne $extra.monthly_limit
            $hasUsed = $null -ne $extra.used_credits

            if ($hasLimit -and $hasUsed) {
                $limit = [double]$extra.monthly_limit
                $used = [double]$extra.used_credits
                $available = [math]::Max(0, $limit - $used)
                $pct = if ($null -ne $extra.utilization) {
                    [double]$extra.utilization
                } elseif ($limit -gt 0) {
                    ($used / $limit) * 100
                } else {
                    100
                }

                $els.AvailableAmount.Text = Format-Money $available $currency
                $els.AvailableLabel.Text = 'available this month'
                $els.CreditsMeter.Visibility = 'Visible'
                $els.SpentPct.Text = "{0:0}%" -f $pct
                Set-Bar $els.CreditsFill $pct
                $els.SpentLine.Text = ("{0} of {1} spent" -f
                    (Format-Money $used $currency), (Format-Money $limit $currency))
                $els.MonthReset.Text = Format-Month-Reset
            } elseif (-not $hasLimit -and $hasUsed) {
                $els.AvailableAmount.Text = 'No limit'
                $els.AvailableLabel.Text = 'monthly spending is unlimited'
                $els.CreditsMeter.Visibility = 'Collapsed'
                $els.SpentLine.Text = ("{0} spent this month" -f (Format-Money ([double]$extra.used_credits) $currency))
                $els.MonthReset.Text = Format-Month-Reset
            } else {
                $els.AvailableAmount.Text = 'Not reported'
                $els.AvailableLabel.Text = 'available amount'
                $els.CreditsMeter.Visibility = 'Collapsed'
                $els.SpentLine.Text = ("monthly limit {0}" -f (Format-Money ([double]$extra.monthly_limit) $currency))
                $els.MonthReset.Text = Format-Month-Reset
            }
        } else {
            $els.CreditsPanel.Visibility = 'Collapsed'
            $els.LimitsPanel.Visibility = 'Visible'

            if ($u.five_hour -and $null -ne $u.five_hour.utilization) {
                $p5 = [double]$u.five_hour.utilization
                $els.Pct5.Text = "{0:0}%" -f $p5
                Set-Bar $els.Bar5Fill $p5
                $els.Reset5.Text = Format-Reset $u.five_hour.resets_at
            }

            if ($u.seven_day -and $null -ne $u.seven_day.utilization) {
                $p7 = [double]$u.seven_day.utilization
                $els.Pct7.Text = "{0:0}%" -f $p7
                Set-Bar $els.Bar7Fill $p7
                $els.Reset7.Text = Format-Reset $u.seven_day.resets_at
            }

            $modelUsage = $null
            $modelLabel = ''
            if ($u.seven_day_sonnet -and $null -ne $u.seven_day_sonnet.utilization) {
                $modelUsage = $u.seven_day_sonnet
                $modelLabel = 'Weekly Sonnet'
            } elseif ($u.seven_day_opus -and $null -ne $u.seven_day_opus.utilization) {
                $modelUsage = $u.seven_day_opus
                $modelLabel = 'Weekly Opus'
            }

            if ($modelUsage) {
                $pm = [double]$modelUsage.utilization
                $els.ModelPanel.Visibility = 'Visible'
                $els.ModelLabel.Text = $modelLabel
                $els.PctModel.Text = "{0:0}%" -f $pm
                Set-Bar $els.BarModelFill $pm
            } else {
                $els.ModelPanel.Visibility = 'Collapsed'
            }
        }

        # success -> return to the base interval
        $script:CurInterval = $script:PollSeconds
        Set-Status ("updated {0:h:mm:ss tt}" -f (Get-Date)) '#76777B'
    }
    catch {
        $resp = $_.Exception.Response
        $code = if ($resp) { [int]$resp.StatusCode } else { 0 }
        if ($code -eq 429 -or $_.Exception.Message -match '\(429\)') {
            # back off exponentially so we don't keep poking a rate limit
            $script:CurInterval = [math]::Min($script:CurInterval * 2, $script:MaxBackoff)
            Set-Status ("rate limited (429) - backing off to {0} min" -f [math]::Round($script:CurInterval/60,1)) '#FFB454'
            Write-Log "429 - backoff to $($script:CurInterval)s"
        } else {
            $script:CurInterval = $script:PollSeconds
            Set-Status $_.Exception.Message '#FFB454'
            Write-Log "error: $($_.Exception.Message)"
        }
    }
    # apply (possibly adjusted) interval for the next tick
    if ($script:Timer) { $script:Timer.Interval = [TimeSpan]::FromSeconds($script:CurInterval) }
}

# Poll timer (interval is adjusted dynamically by Update-Widget)
$script:Timer = New-Object System.Windows.Threading.DispatcherTimer
$script:Timer.Interval = [TimeSpan]::FromSeconds($script:PollSeconds)
$script:Timer.Add_Tick({ Update-Widget })

$win.Add_SourceInitialized({ Write-Log "window shown"; Update-Widget; $script:Timer.Start() })
$win.Add_Closed({ $script:Timer.Stop(); if ($script:Mutex) { $script:Mutex.ReleaseMutex() }; Write-Log "closed" })

# Bring to front on first show. ScreenshotPath is a deterministic QA hook that
# renders the real WPF visual without relying on screen-capture permissions.
$win.Add_ContentRendered({
    $win.Activate() | Out-Null
    if ($ScreenshotPath) {
        $win.UpdateLayout()
        $width = [int][math]::Ceiling($win.ActualWidth)
        $height = [int][math]::Ceiling($win.ActualHeight)
        $bitmap = New-Object Windows.Media.Imaging.RenderTargetBitmap(
            $width, $height, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
        $bitmap.Render($win)
        $encoder = New-Object Windows.Media.Imaging.PngBitmapEncoder
        $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
        $stream = [IO.File]::Open($ScreenshotPath, [IO.FileMode]::Create)
        try { $encoder.Save($stream) } finally { $stream.Dispose() }
        $win.Close()
    }
})

[void]$win.ShowDialog()
