# Says what the check costs, without a capture and with ever more windows on the desktop.
param([string]$Program = "target\release\never-show-trial.exe")
$ErrorActionPreference = "Stop"
$path = (Resolve-Path $Program).Path
Write-Output "| Windows | Check in us, middle | 99 of 100 | longest | Of one processor core | Events in a second |"
Write-Output "| --- | --- | --- | --- | --- | --- |"
foreach ($more in 0, 100, 300) {
    $crowd = $null
    if ($more) {
        $crowd = Start-Process $path "crowd", $more -PassThru -NoNewWindow -RedirectStandardOutput "$env:TEMP\crowd.txt"
        Start-Sleep 5
    }
    & $path ordinary $path cost "C:\no-such-app.exe" 20
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
    if ($crowd) { Stop-Process -Id $crowd.Id }
}
