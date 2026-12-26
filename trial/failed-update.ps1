# Makes the installer with this branch's script from an app that trial-build made, and tests it.
param([Parameter(Mandatory)] [string] $Trial)
$ErrorActionPreference = 'Stop'
$app = "$env:LOCALAPPDATA\Programs\Null9"
$quiet = '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART'
$setup = Start-Process "$Trial\old\null9-windows-x64.exe" $quiet -PassThru -Wait
if ($setup.ExitCode -ne 0) { throw 'The old version was not installed.' }
Copy-Item $app built -Recurse
Remove-Item built\unins*
& "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe" /Qp /DVersion=0.3.1 "/DAppFolder=$PWD\built" release\windows.iss
if ($LASTEXITCODE -ne 0) { throw 'The installer was not made.' }
release\test_windows.ps1 out\null9-windows-x64.exe
