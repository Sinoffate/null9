# Lets an update fail on a file that is in use, and then succeed. $Trial is the folder that
# trial-build made. The new installer holds the same app, made with this branch's script.
param([Parameter(Mandatory)] [string] $Trial)
$ErrorActionPreference = 'Stop'
$app = "$env:LOCALAPPDATA\Programs\Null9"
$quiet = '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART'

$setup = Start-Process "$Trial\old\null9-windows-x64.exe" $quiet -PassThru -Wait
if ($setup.ExitCode -ne 0) { throw 'The old version was not installed.' }
Copy-Item $app built -Recurse
Remove-Item built\unins*
$iscc = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
& $iscc /Q /DVersion=0.3.1 "/DAppFolder=$PWD\built" release\windows.iss
if ($LASTEXITCODE -ne 0) { throw 'The installer was not made.' }

function Update-App {
    $setup = Start-Process out\null9-windows-x64.exe ($quiet + '/RELAUNCH=1' + "/LOG=$PWD\setup.log") -PassThru
    [void]$setup.Handle
    if (-not $setup.WaitForExit(90000)) { throw 'The installer did not end.' }
    Start-Sleep 5
    $running = @(Get-Process null9 -ErrorAction Ignore)
    Write-Host "Exit code $($setup.ExitCode), copies of the app running: $($running.Count)"
    if ($running.Count -ne 1) { Get-Content setup.log | Select-Object -Last 40; throw 'Not one copy is running.' }
    Stop-Process $running -Force
    $running.WaitForExit()
    $setup.ExitCode
}

$held = [IO.File]::Open("$app\flutter_windows.dll", 'Open', 'Read', 'Read')
if ((Update-App) -eq 0) { throw 'The update was meant to fail.' }
$held.Close()
Write-Host 'ok: after a failed update, the app starts again'
if ((Update-App) -ne 0) { throw 'The update failed.' }
Write-Host 'ok: after an update, the app starts once'
