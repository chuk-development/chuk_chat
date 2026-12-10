<#
.SYNOPSIS
  End-to-end test of the Windows tray icon's right-click menu.

.DESCRIPTION
  Windows counterpart of scripts/tray_menu_e2e.py (Linux). It starts the
  release build (built with --dart-define=FEATURE_SYSTEM_TRAY=true) and acts
  like Explorer does on a right click on the notification icon:

    PostMessage(host, WM_USER+1, <icon uID>, WM_RBUTTONUP)

  "host" is nativeapi's message-only window (class "NativeApiHostWindow",
  cnativeapi window_message_dispatcher.cpp) that owns every tray icon of the
  process. The icon uID is nativeapi's TrayIcon id: type tag 4 in the high
  8 bits, a 1-based sequence in the low 24 bits (foundation/id_allocator.h).
  The script tries sequence 1..8 until the menu opens.

  The app then runs its real code path: TrayIcon right-click callback ->
  OpenContextMenu -> Menu::Open -> TrackPopupMenu. The script finds that
  popup (class "#32768", owned by the app), reads its items from the
  popup's HMENU (MN_GETHMENU) and clicks them with the mouse.

  Checks (same list as the Linux test):
    1. the right click opens the menu
    2. the menu has New chat, Settings, Quit Chuk Chat and Show/Hide window
    3. "Hide window" hides the main window (FLUTTER_RUNNER_WIN32_WINDOW)
    4. "Show window" shows it again
    5. "Quit Chuk Chat" ends the process

  Writes menu screenshots and a log into -OutDir. Exit code 0 = all passed.

.EXAMPLE
  pwsh -File scripts/tray_menu_e2e_windows.ps1 -Exe build\windows\x64\runner\Release\chuk_chat.exe
#>
param(
  [string]$Exe = "build\windows\x64\runner\Release\chuk_chat.exe",
  [string]$OutDir = "_scratch\tray-e2e-windows",
  [int]$TrayTimeoutSec = 90
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

Add-Type -AssemblyName System.Drawing

Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class TrayE2E {
  public static readonly IntPtr HWND_MESSAGE = new IntPtr(-3);
  public const uint WM_USER = 0x0400;
  public const uint WM_RBUTTONUP = 0x0205;

  [StructLayout(LayoutKind.Sequential)]
  public struct RECT { public int Left, Top, Right, Bottom; }

  public delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lParam);

  [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
  public static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, string title);
  [DllImport("user32.dll")]
  public static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
  [DllImport("user32.dll", SetLastError = true)]
  public static extern bool PostMessage(IntPtr hwnd, uint msg, UIntPtr wParam, IntPtr lParam);
  [DllImport("user32.dll")]
  public static extern bool IsWindowVisible(IntPtr hwnd);
  [DllImport("user32.dll")]
  public static extern bool EnumWindows(EnumWindowsProc cb, IntPtr lParam);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)]
  public static extern int GetClassName(IntPtr hwnd, StringBuilder sb, int max);
  [DllImport("user32.dll")]
  public static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);
  [DllImport("user32.dll")]
  public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")]
  public static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extra);
  [DllImport("user32.dll")]
  public static extern int GetSystemMetrics(int index);

  static string ClassOf(IntPtr h) {
    var sb = new StringBuilder(256);
    GetClassName(h, sb, sb.Capacity);
    return sb.ToString();
  }

  static uint PidOf(IntPtr h) {
    uint pid;
    GetWindowThreadProcessId(h, out pid);
    return pid;
  }

  // Message-only windows are not enumerated by EnumWindows; walk them with
  // FindWindowEx(HWND_MESSAGE, ...).
  public static IntPtr MessageWindow(uint pid, string cls) {
    IntPtr h = IntPtr.Zero;
    while ((h = FindWindowEx(HWND_MESSAGE, h, cls, null)) != IntPtr.Zero) {
      if (PidOf(h) == pid) return h;
    }
    return IntPtr.Zero;
  }

  public static IntPtr[] TopLevel(uint pid, string cls, bool visibleOnly) {
    var found = new List<IntPtr>();
    EnumWindows((h, l) => {
      if (PidOf(h) == pid && ClassOf(h) == cls && (!visibleOnly || IsWindowVisible(h))) found.Add(h);
      return true;
    }, IntPtr.Zero);
    return found.ToArray();
  }

  // Menu contents straight from the popup's HMENU (MN_GETHMENU). This does
  // not depend on UI Automation, which may not expose a tracking popup of a
  // window that is not in the foreground.
  public const uint MN_GETHMENU = 0x01E1;
  public const uint MF_BYPOSITION = 0x400, MF_GRAYED = 0x1, MF_DISABLED = 0x2, MF_SEPARATOR = 0x800;
  [DllImport("user32.dll")]
  public static extern IntPtr SendMessage(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);
  [DllImport("user32.dll")]
  public static extern int GetMenuItemCount(IntPtr hmenu);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)]
  public static extern int GetMenuString(IntPtr hmenu, uint item, StringBuilder sb, int max, uint flags);
  [DllImport("user32.dll")]
  public static extern uint GetMenuState(IntPtr hmenu, uint item, uint flags);
  [DllImport("user32.dll")]
  public static extern bool GetMenuItemRect(IntPtr hwnd, IntPtr hmenu, uint item, out RECT rect);

  public static IntPtr MenuOf(IntPtr popup) {
    return SendMessage(popup, MN_GETHMENU, IntPtr.Zero, IntPtr.Zero);
  }

  public static string ItemText(IntPtr hmenu, uint i) {
    var sb = new StringBuilder(512);
    GetMenuString(hmenu, i, sb, sb.Capacity, MF_BYPOSITION);
    var t = sb.ToString();
    int tab = t.IndexOf('\t');
    if (tab >= 0) t = t.Substring(0, tab);
    return t.Replace("&&", "\u0001").Replace("&", "").Replace("\u0001", "&");
  }

  public static void Click(int x, int y) {
    SetCursorPos(x, y);
    mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);  // LEFTDOWN
    mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);  // LEFTUP
  }
}
"@

$TrayCallbackMessage = [TrayE2E]::WM_USER + 1   # cnativeapi kTrayCallbackMessage
$TrayIconTypeTag = 4                             # IdTypeTag<TrayIcon>::value
$failures = New-Object System.Collections.Generic.List[string]

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$OutDir = (Resolve-Path $OutDir).Path

function Check([bool]$ok, [string]$what) {
  if ($ok) { Write-Host "PASS $what" } else { Write-Host "FAIL $what"; $script:failures.Add($what) }
}

function Wait-For([scriptblock]$pred, [double]$timeoutSec, [int]$stepMs = 250) {
  $end = (Get-Date).AddSeconds($timeoutSec)
  while ((Get-Date) -lt $end) {
    if (& $pred) { return $true }
    Start-Sleep -Milliseconds $stepMs
  }
  return [bool](& $pred)
}

function Get-OpenMenu([uint32]$procId) {
  $menus = [TrayE2E]::TopLevel($procId, "#32768", $true)
  if ($menus.Count -gt 0) { return $menus[0] }
  return [IntPtr]::Zero
}

function Get-MainWindowVisible([uint32]$procId) {
  return ([TrayE2E]::TopLevel($procId, "FLUTTER_RUNNER_WIN32_WINDOW", $true).Count -gt 0)
}

function Get-MenuItems([IntPtr]$menuHwnd) {
  $out = @()
  $hmenu = [TrayE2E]::MenuOf($menuHwnd)
  if ($hmenu -eq [IntPtr]::Zero) { Write-Host "     (MN_GETHMENU returned no menu)"; return $out }
  $n = [TrayE2E]::GetMenuItemCount($hmenu)
  for ($i = 0; $i -lt $n; $i++) {
    $state = [TrayE2E]::GetMenuState($hmenu, [uint32]$i, [TrayE2E]::MF_BYPOSITION)
    if ($state -band [TrayE2E]::MF_SEPARATOR) { continue }
    $r = New-Object TrayE2E+RECT
    [void][TrayE2E]::GetMenuItemRect([IntPtr]::Zero, $hmenu, [uint32]$i, [ref]$r)
    $out += [pscustomobject]@{
      Name    = [TrayE2E]::ItemText($hmenu, [uint32]$i)
      Enabled = -not ($state -band ([TrayE2E]::MF_GRAYED -bor [TrayE2E]::MF_DISABLED))
      Rect    = $r
    }
  }
  return $out
}

function Save-MenuShot([IntPtr]$menuHwnd, [string]$name) {
  try {
    $r = New-Object TrayE2E+RECT
    [void][TrayE2E]::GetWindowRect($menuHwnd, [ref]$r)
    $pad = 40
    $x = [Math]::Max(0, $r.Left - $pad); $y = [Math]::Max(0, $r.Top - $pad)
    $w = ($r.Right - $r.Left) + 2 * $pad; $h = ($r.Bottom - $r.Top) + 2 * $pad
    $bmp = New-Object System.Drawing.Bitmap($w, $h)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($x, $y, 0, 0, $bmp.Size)
    $path = Join-Path $OutDir "$name.png"
    $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    Write-Host "     screenshot: $path"
  } catch {
    Write-Host "     (screenshot failed: $($_.Exception.Message))"
  }
}

# Right click the icon the way Explorer does. Returns the popup HWND or Zero.
$script:iconId = $null
function Open-TrayMenu([uint32]$procId, [IntPtr]$hostHwnd, [double]$timeoutSec = 4) {
  $ids = if ($null -ne $script:iconId) { @($script:iconId) } else { 1..8 | ForEach-Object { ($TrayIconTypeTag -shl 24) -bor $_ } }
  # Put the cursor where a tray icon sits, so the menu opens there as it does
  # for a real click (Menu::Open positions at GetCursorPos).
  [void][TrayE2E]::SetCursorPos([TrayE2E]::GetSystemMetrics(0) - 60, [TrayE2E]::GetSystemMetrics(1) - 20)
  foreach ($id in $ids) {
    [void][TrayE2E]::PostMessage($hostHwnd, $TrayCallbackMessage, [UIntPtr][uint64]$id, [IntPtr][int][TrayE2E]::WM_RBUTTONUP)
    $menu = [IntPtr]::Zero
    $opened = Wait-For { $script:m = Get-OpenMenu $procId; $script:m -ne [IntPtr]::Zero } $timeoutSec
    if ($opened) {
      if ($null -eq $script:iconId) { Write-Host ("     tray icon uID = 0x{0:X8}" -f $id) }
      $script:iconId = $id
      return $script:m
    }
  }
  return [IntPtr]::Zero
}

function Invoke-MenuItem($item) {
  # A real left click on the item, as a user would do it.
  $r = $item.Rect
  [TrayE2E]::Click([int](($r.Left + $r.Right) / 2), [int](($r.Top + $r.Bottom) / 2))
}

function Use-Item([uint32]$procId, [IntPtr]$hostHwnd, [string]$label, [string]$shot) {
  $menu = Open-TrayMenu $procId $hostHwnd
  if ($menu -eq [IntPtr]::Zero) { return $null }
  if ($shot) { Save-MenuShot $menu $shot }
  $items = Get-MenuItems $menu
  $item = $items | Where-Object { $_.Name -eq $label } | Select-Object -First 1
  if ($null -eq $item) {
    # Close the menu again so the next open starts clean.
    [System.Windows.Forms.SendKeys]::SendWait("{ESC}")
    return $false
  }
  Invoke-MenuItem $item
  [void](Wait-For { (Get-OpenMenu $procId) -eq [IntPtr]::Zero } 3)
  return $true
}

if (-not (Test-Path $Exe)) { Write-Host "no app at $Exe"; exit 2 }
$Exe = (Resolve-Path $Exe).Path
Add-Type -AssemblyName System.Windows.Forms

$app = Start-Process -FilePath $Exe -WorkingDirectory (Split-Path $Exe) -PassThru `
  -RedirectStandardOutput (Join-Path $OutDir "app.out.log") `
  -RedirectStandardError (Join-Path $OutDir "app.err.log")
$procId = [uint32]$app.Id
Write-Host "     app pid $procId"

try {
  # The app starts the tray about 1.2 s after its first frame.
  $hostHwnd = [IntPtr]::Zero
  $found = Wait-For { $script:hh = [TrayE2E]::MessageWindow($procId, "NativeApiHostWindow"); $script:hh -ne [IntPtr]::Zero } $TrayTimeoutSec 500
  $hostHwnd = $script:hh
  Check $found "tray host window (NativeApiHostWindow) exists"
  if (-not $found) { throw "stop" }

  Check (Wait-For { Get-MainWindowVisible $procId } 30) "window is shown at start"

  # First open: retry until the tray icon and its menu are set up.
  $menu = [IntPtr]::Zero
  $opened = Wait-For { $script:mm = Open-TrayMenu $procId $hostHwnd 2; $script:mm -ne [IntPtr]::Zero } $TrayTimeoutSec 1000
  $menu = $script:mm
  Check $opened "right click (WM_RBUTTONUP) opens the tray menu"
  if (-not $opened) { throw "stop" }
  Save-MenuShot $menu "1_menu_open"

  $items = Get-MenuItems $menu
  $labels = @($items | ForEach-Object { $_.Name })
  Write-Host ("     menu: " + ($labels -join " | "))
  $labels | Set-Content -Path (Join-Path $OutDir "menu_items.txt")
  foreach ($want in @("New chat", "Settings", "Quit Chuk Chat")) {
    Check ($labels -contains $want) "menu has '$want'"
  }
  Check (($labels -contains "Hide window") -or ($labels -contains "Show window")) "menu has Show/Hide window"

  $hide = $items | Where-Object { $_.Name -eq "Hide window" } | Select-Object -First 1
  Check ($null -ne $hide) "'Hide window' present while the window is shown"
  if ($null -ne $hide) {
    Invoke-MenuItem $hide
    Check (Wait-For { -not (Get-MainWindowVisible $procId) } 5) "'Hide window' hides the window"

    $shown = Use-Item $procId $hostHwnd "Show window" "2_menu_window_hidden"
    Check ($shown -eq $true) "label switches to 'Show window'"
    if ($shown -eq $true) {
      Check (Wait-For { Get-MainWindowVisible $procId } 5) "'Show window' shows the window"
    }
  } else {
    [System.Windows.Forms.SendKeys]::SendWait("{ESC}")
  }

  $quit = Use-Item $procId $hostHwnd "Quit Chuk Chat" $null
  Check ($quit -eq $true) "'Quit Chuk Chat' present"
  if ($quit -eq $true) {
    Check ($app.WaitForExit(10000)) "'Quit' ends the app"
  }
} catch {
  if ($_.Exception.Message -ne "stop") {
    Write-Host "ERROR $($_.Exception.Message)"
    $failures.Add("script error: $($_.Exception.Message)")
  }
} finally {
  if (-not $app.HasExited) { Stop-Process -Id $procId -Force -ErrorAction SilentlyContinue }
}

Write-Host ""
if ($failures.Count -eq 0) { Write-Host "ALL PASSED"; exit 0 }
Write-Host "$($failures.Count) FAILED"
exit 1
