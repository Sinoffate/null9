# Installs, starts, updates and removes the Windows app, as a person and the app would.
param([Parameter(Mandatory)] [string] $Installer)

$ErrorActionPreference = 'Stop'
$app = "$env:LOCALAPPDATA\Programs\Null9"
$silent = '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART'

function Invoke-Setup($Program, $Arguments, [switch] $Fails) {
    $setup = Start-Process $Program $Arguments -PassThru
    if (-not $setup.WaitForExit(120000)) { throw "$Program did not finish." }
    if ($Fails -and $setup.ExitCode -eq 0) { throw "$Program was meant to fail." }
    if (-not $Fails -and $setup.ExitCode -ne 0) { throw "$Program ended with $($setup.ExitCode)." }
}

Add-Type -Name Window -Namespace Null9 -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window, out Rect rect);
[DllImport("user32.dll")] public static extern bool SetWindowPos(
    IntPtr window, IntPtr after, int x, int y, int width, int height, uint flags);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr window, int command);
[DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr window);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr window);
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, uint message, IntPtr wide, IntPtr other);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string kind, string title);
'@

function Get-Place($Process) {
    $Process.Refresh()
    $window = $Process.MainWindowHandle
    if ($window -eq [IntPtr]::Zero) { throw 'The app shows no window.' }
    if ([Null9.Window]::IsZoomed($window)) { return 'maximized' }
    $rect = New-Object Null9.Window+Rect
    [void][Null9.Window]::GetWindowRect($window, [ref] $rect)
    "$($rect.Left),$($rect.Top) to $($rect.Right),$($rect.Bottom)"
}

Invoke-Setup $Installer $silent
if (Get-Process null9 -ErrorAction Ignore) { throw 'A silent install started the app without being asked.' }

$first = Start-Process "$app\null9.exe" -PassThru
Start-Sleep 10
if ($first.HasExited) { throw "The app stopped by itself with $($first.ExitCode)." }

# A person moves the window, and it must be there again after the update.
[void][Null9.Window]::SetWindowPos($first.MainWindowHandle, [IntPtr]::Zero, 130, 60, 820, 560, 0x14)
Start-Sleep 2
$place = Get-Place $first
if ($place -ne '130,60 to 950,620') { throw "The window did not move, but is at $place." }

# The app starts this and closes. Here it stays open, so the installer has to close it.
Invoke-Setup $Installer ($silent + '/RELAUNCH=1')
Start-Sleep 5
if (-not $first.HasExited) { throw 'The old app is still running.' }
$second = Get-Process null9 -ErrorAction Ignore
if (-not $second) { throw 'The updated app did not start.' }
Start-Sleep 5
$place = Get-Place $second
if ($place -ne '130,60 to 950,620') { throw "After the update, the window is at $place." }
[void][Null9.Window]::ShowWindow($second.MainWindowHandle, 3)
Start-Sleep 2
$second | Stop-Process -Force
$second | Wait-Process

# An update that fails must not leave the person without the app.
$notices = "$app\data\flutter_assets\NOTICES.Z"
Remove-Item $notices
[void](New-Item -ItemType Directory $notices)
Invoke-Setup $Installer ($silent + '/RELAUNCH=1') -Fails
Start-Sleep 5
$third = Get-Process null9 -ErrorAction Ignore
if (@($third).Count -ne 1) { throw "After a failed update, $(@($third).Count) copies of the app run." }
Start-Sleep 5
if ((Get-Place $third) -ne 'maximized') { throw 'The window did not stay maximized.' }
[void][Null9.Window]::ShowWindow($third.MainWindowHandle, 9)
Start-Sleep 2
$place = Get-Place $third
if ($place -ne '130,60 to 950,620') { throw "No longer maximized, the window is at $place." }
$third | Stop-Process -Force
$third | Wait-Process
Remove-Item $notices

# winget says that it is the one, and then the app must not replace the same files.
Invoke-Setup $Installer ($silent + '/INSTALLEDBY=winget')
if ((Get-Content "$app\installed-by") -ne 'winget') { throw 'The app does not know that winget installed it.' }
Invoke-Setup $Installer $silent
if (Test-Path "$app\installed-by") { throw 'The app still leaves updates to winget after an install by hand.' }

# With the tray, minimizing and closing hide the window, and starting the app again brings
# it back.
function Assert-Hidden($Window, [bool] $Hidden, $When) {
    Start-Sleep 2
    if ([Null9.Window]::IsWindowVisible($Window) -eq $Hidden) { throw "$When, the window is wrongly shown or hidden." }
}
$settings = "$env:APPDATA\nullHybrid\Null9"
[void](New-Item -ItemType Directory -Force $settings)
Set-Content "$settings\settings.json" '{"choices":{"tray.minimize":true,"tray.close":true}}'
$tray = Start-Process "$app\null9.exe" -PassThru
Start-Sleep 10
$window = [Null9.Window]::FindWindow('FLUTTER_RUNNER_WIN32_WINDOW', 'Null9')
Assert-Hidden $window $false 'After the start'
$minimize = 0x112, [IntPtr] 0xF020
$close = 0x10, [IntPtr]::Zero
foreach ($message in $minimize, $close) {
    [void][Null9.Window]::PostMessage($window, $message[0], $message[1], [IntPtr]::Zero)
    Assert-Hidden $window $true "After message $($message[0])"
    if ($tray.HasExited) { throw 'The app ended instead of hiding in the tray.' }
    $again = Start-Process "$app\null9.exe" -PassThru
    if (-not $again.WaitForExit(10000)) { throw 'A second copy of the app runs.' }
    Assert-Hidden $window $false 'After starting the app again'
}
# The link of an invite goes to the copy that runs, also when that is hidden.
$command = (Get-Item 'HKCU:\Software\Classes\null9\shell\open\command').GetValue('')
if ($command -ne "`"$app\null9.exe`" `"%1`"") { throw "Links of invites open $command" }
[void][Null9.Window]::PostMessage($window, $close[0], $close[1], [IntPtr]::Zero)
Assert-Hidden $window $true 'Before the link'
Start-Process 'null9://voice.example.org/invite#aaaaaaaaaaaaaaaaaaaaaa'
Assert-Hidden $window $false 'After opening the link'
Start-Sleep 3
if (@(Get-Process null9).Count -ne 1) { throw 'The link started a second copy of the app.' }
# An installer can close it while it is hidden.
[void][Null9.Window]::PostMessage($window, $close[0], $close[1], [IntPtr]::Zero)
Assert-Hidden $window $true 'Before the update'
Invoke-Setup $Installer $silent
if (-not $tray.WaitForExit(5000)) { throw 'The app in the tray is still running after the update.' }
Remove-Item "$settings\settings.json"

Invoke-Setup "$app\unins000.exe" $silent
# The uninstaller finishes in a copy of itself.
for ($i = 0; (Test-Path "$app\null9.exe") -and $i -lt 30; $i++) { Start-Sleep 1 }
if (Test-Path "$app\null9.exe") { throw 'The app is still there after removing it.' }
if (Test-Path 'HKCU:\Software\Classes\null9') { throw 'Links of invites still lead to the removed app.' }
'The Windows app installs, starts, updates, comes back after a failed update and goes away.'
