' Launches the Claude Usage widget with no console window.
' Double-click this file (or pin a shortcut to it / drop in shell:startup).
Dim sh, fso, here, ps
Set sh  = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
here = fso.GetParentFolderName(WScript.ScriptFullName)
ps = """" & here & "\claude-usage-widget.ps1"""
sh.Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File " & ps, 0, False
