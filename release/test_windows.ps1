# Installs, starts, updates and removes the Windows app, as a person and the app would.
param([Parameter(Mandatory)] [string] $Installer)

$ErrorActionPreference = 'Stop'
$app = "$env:LOCALAPPDATA\Programs\Null9"
$silent = '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART'

function Invoke-Setup($Program, $Arguments) {
    $setup = Start-Process $Program $Arguments -PassThru
    if (-not $setup.WaitForExit(120000)) { throw "$Program did not finish." }
    if ($setup.ExitCode -ne 0) { throw "$Program ended with $($setup.ExitCode)." }
}

Invoke-Setup $Installer $silent
if (Get-Process null9 -ErrorAction Ignore) { throw 'A silent install started the app without being asked.' }

$first = Start-Process "$app\null9.exe" -PassThru
Start-Sleep 10
if ($first.HasExited) { throw "The app stopped by itself with $($first.ExitCode)." }

# The app starts this and closes. Here it stays open, so the installer has to close it.
Invoke-Setup $Installer ($silent + '/RELAUNCH=1')
Start-Sleep 5
if (-not $first.HasExited) { throw 'The old app is still running.' }
$second = Get-Process null9 -ErrorAction Ignore
if (-not $second) { throw 'The updated app did not start.' }
$second | Stop-Process -Force
$second | Wait-Process

Invoke-Setup "$app\unins000.exe" $silent
# The uninstaller finishes in a copy of itself.
for ($i = 0; (Test-Path "$app\null9.exe") -and $i -lt 30; $i++) { Start-Sleep 1 }
if (Test-Path "$app\null9.exe") { throw 'The app is still there after removing it.' }
'The Windows app installs, starts, updates and goes away.'
