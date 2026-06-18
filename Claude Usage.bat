@echo off
setlocal enabledelayedexpansion

REM Create a .lnk shortcut to this script in the current directory
powershell -NoProfile -Command ^
  "$ws = New-Object -ComObject WScript.Shell; ^
   $shortcut = $ws.CreateShortcut('%~dp0Claude Usage.lnk'); ^
   $shortcut.TargetPath = '%~dp0claude-usage-widget.ps1'; ^
   $shortcut.IconLocation = '%~dp0claude-usage.ico'; ^
   $shortcut.Arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden'; ^
   $shortcut.Save()"

REM Launch the Claude Usage widget
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0claude-usage-widget.ps1"
