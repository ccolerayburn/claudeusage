#requires -Version 5.1
<#
  Creates a "Claude Usage" shortcut (Start Menu + this folder) and updates an
  existing pinned taskbar shortcut so every launcher follows this project:
    - launches the widget with no console window
    - uses the custom claude-usage.ico
    - carries AppUserModelID 'ChaseCole.ClaudeUsage' so the taskbar pin resolves
      to this app and the running window groups under it (not under PowerShell).

  Run once:
    powershell -NoProfile -ExecutionPolicy Bypass -File ".\setup-taskbar.ps1"

  Then: Start menu -> search "Claude Usage" -> launch -> right-click its taskbar
  button -> Pin to taskbar.  (Windows 11 blocks programmatic taskbar pinning.)
#>

$ErrorActionPreference = 'Stop'
$here   = $PSScriptRoot
$script = Join-Path $here 'claude-usage-widget.ps1'
$ico    = Join-Path $here 'claude-usage.ico'
$appId  = 'ChaseCole.ClaudeUsage'
$psExe  = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'

if (-not (Test-Path $ico)) {
    Write-Host "Icon missing; generating it..."
    & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'make-icon.ps1')
}

# --- C# helper to stamp AppUserModelID onto a .lnk via its property store ---
if (-not ('ChaseOS.LnkAumid' -as [type])) {
Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace ChaseOS {
  [StructLayout(LayoutKind.Sequential)]
  struct PROPERTYKEY { public Guid fmtid; public uint pid; }

  [StructLayout(LayoutKind.Sequential)]
  struct PROPVARIANT { public ushort vt; ushort r1; ushort r2; ushort r3; public IntPtr p; public IntPtr p2; }

  [ComImport, Guid("0000010b-0000-0000-C000-000000000046"),
   InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IPersistFile {
    void GetClassID(out Guid g);
    [PreserveSig] int IsDirty();
    void Load([MarshalAs(UnmanagedType.LPWStr)] string f, int mode);
    void Save([MarshalAs(UnmanagedType.LPWStr)] string f, [MarshalAs(UnmanagedType.Bool)] bool remember);
    void SaveCompleted([MarshalAs(UnmanagedType.LPWStr)] string f);
    void GetCurFile([MarshalAs(UnmanagedType.LPWStr)] out string f);
  }

  [ComImport, Guid("886d8eeb-8cf2-4446-8d02-cdba1dbdcf99"),
   InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IPropertyStore {
    void GetCount(out uint c);
    void GetAt(uint i, out PROPERTYKEY k);
    void GetValue(ref PROPERTYKEY k, out PROPVARIANT v);
    void SetValue(ref PROPERTYKEY k, ref PROPVARIANT v);
    void Commit();
  }

  public static class LnkAumid {
    public static void Set(string lnkPath, string appId) {
      Type t = Type.GetTypeFromCLSID(new Guid("00021401-0000-0000-C000-000000000046")); // ShellLink
      object o = Activator.CreateInstance(t);
      ((IPersistFile)o).Load(lnkPath, 2 /*STGM_READWRITE*/);
      var ps = (IPropertyStore)o;
      var key = new PROPERTYKEY {
        fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"), pid = 5 }; // PKEY_AppUserModel_ID
      var pv = new PROPVARIANT { vt = 31 /*VT_LPWSTR*/, p = Marshal.StringToCoTaskMemUni(appId) };
      ps.SetValue(ref key, ref pv);
      ps.Commit();
      ((IPersistFile)o).Save(lnkPath, true);
      Marshal.FreeCoTaskMem(pv.p);
      Marshal.ReleaseComObject(o);
    }
  }
}
'@
}

function New-WidgetShortcut([string]$lnkPath) {
    $sh = New-Object -ComObject WScript.Shell
    $lnk = $sh.CreateShortcut($lnkPath)
    $lnk.TargetPath       = $psExe
    $lnk.Arguments        = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$script`""
    $lnk.WorkingDirectory = $here
    $lnk.IconLocation     = "$ico,0"
    $lnk.Description       = 'Claude usage credits and limits always-on-top widget'
    $lnk.WindowStyle      = 7   # minimized host (window itself is shown by WPF)
    $lnk.Save()
    [ChaseOS.LnkAumid]::Set($lnkPath, $appId)
    Write-Host "  created: $lnkPath"
}

$startMenu = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Claude Usage.lnk'
$folderLnk = Join-Path $here 'Claude Usage.lnk'
$pinnedLnk = Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar\Claude Usage.lnk'

Write-Host "Creating shortcuts (AppUserModelID = $appId)..."
New-WidgetShortcut $startMenu
New-WidgetShortcut $folderLnk
if (Test-Path -LiteralPath $pinnedLnk) {
    New-WidgetShortcut $pinnedLnk
}

Write-Host ""
Write-Host "Done. To pin to the taskbar:" -ForegroundColor Green
Write-Host "  1. Open Start and search 'Claude Usage' (or double-click the new"
Write-Host "     'Claude Usage' shortcut in this folder)."
Write-Host "  2. When the widget is running, right-click its taskbar button"
Write-Host "     -> Pin to taskbar."
Write-Host "  Any existing pinned shortcut was updated to this folder."
Write-Host "  The pinned button uses the custom gauge icon and relaunches the widget."
