# Opens apps on a Windows desktop, uses them with real mouse and keyboard input, and keeps pictures of the screen in `out`.
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class Win {
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr w);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr w, ref System.Drawing.Point p);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint x, uint y, int data, UIntPtr extra);
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr w, int x, int y, int cx, int cy, bool paint);
}
"@ -ReferencedAssemblies System.Drawing.Primitives
[void][Win]::SetProcessDPIAware()
New-Item -ItemType Directory -Force out | Out-Null

function Shot($name) {
    $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $p = [System.Drawing.Bitmap]::new($b.Width, $b.Height)
    $g = [System.Drawing.Graphics]::FromImage($p)
    $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
    $p.Save("$PWD/out/$name.png")
}
function Start-App($entry) {
    blood build $entry -o "out/$entry.exe" | Out-Host
    if ($LASTEXITCODE) { throw "$entry does not build" }
    $p = Start-Process "out/$entry.exe" -PassThru -RedirectStandardError "out/$entry.txt"
    for ($i = 0; $i -lt 60 -and $p.MainWindowHandle -eq 0 -and !$p.HasExited; $i++) { Start-Sleep -Milliseconds 250; $p.Refresh() }
    if ($p.HasExited) { Get-Content "out/$entry.txt"; throw "$entry ended with code $($p.ExitCode)" }
    [void][Win]::MoveWindow($p.MainWindowHandle, 40, 40, 560, 520, $true)
    [void][Win]::SetForegroundWindow($p.MainWindowHandle)
    Start-Sleep 2
    $p
}
function Click($p, $x, $y) {
    $at = [System.Drawing.Point]::new($x, $y)
    [void][Win]::ClientToScreen($p.MainWindowHandle, [ref]$at)
    [void][Win]::SetCursorPos($at.X, $at.Y); Start-Sleep -Milliseconds 100
    [Win]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 50
    [Win]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 400
}
function Press($keys) { [System.Windows.Forms.SendKeys]::SendWait($keys); Start-Sleep -Milliseconds 400 }
function Close-App($p, $name) {
    [void]$p.CloseMainWindow()
    if (!$p.WaitForExit(5000)) { $p.Kill(); throw "$name did not close" }
    "$name closed with code $($p.ExitCode)"
}

$p = Start-App "lab.window.main"
Shot "window"
Click $p 60 97
Shot "window-clicked"
Close-App $p "lab.window"

$p = Start-App "guide.books.main"
Click $p 150 32
Press "Dune {+} Solaris"
Press "{ENTER}"
Press "Lem"
Press "^a"
Press "^c"
Shot "books"
$copied = Get-Clipboard
"copied: $copied"
if ($copied -ne "Lem") { throw "the clipboard has '$copied'" }
Close-App $p "guide.books"

$p = Start-App "lab.window_login.main"
Press "ada@example.org{TAB}secret"
Shot "login"
Close-App $p "lab.window_login"

$p = Start-App "studio.main"
Shot "studio"
Close-App $p "studio"

$p = Start-App "jot.main"
Shot "jot"
Close-App $p "jot"

"dropped here" | Set-Content -NoNewline "$env:RUNNER_TEMP/dropped.txt"
# Without a console window, and first, so that the app comes to the front after it.
$from = Start-Process conhost.exe -PassThru -ArgumentList "--headless", "pwsh", "-STA", "-File", "$PSScriptRoot/drag.ps1", "$env:RUNNER_TEMP\dropped.txt"
$p = Start-App "lab.platform_drop.main"
Start-Sleep 4
Shot "drag-ready"
[void][Win]::SetCursorPos(820, 220); Start-Sleep -Milliseconds 200
[Win]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 300
for ($x = 810; $x -ge 300; $x -= 30) { [void][Win]::SetCursorPos($x, 300); [Win]::mouse_event(1, 1, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 40 }
Shot "drag-over"
[Win]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep 1
Shot "dropped"
$from.Kill()
Close-App $p "lab.platform_drop"
