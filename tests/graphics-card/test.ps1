#Requires -RunAsAdministrator
# Tries setup.ps1 and run.ps1. Only for a machine that is thrown away afterwards.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'This is for a machine at GitHub.' }

$folder = "$env:SystemDrive\Null9Test"
$temp = New-Item "$env:RUNNER_TEMP\card" -ItemType Directory -Force
$commit = 'a' * 40
$script:failed = 0

function Assert([string] $what, $is) {
    if ($is) { Write-Host "ok: $what" } else { Write-Host "::error::$what"; $script:failed++ }
}

# The owner and who may do what. Left out is the mark that Windows sets on any list that it passed
# on to the files below (AI), because that changes nobody's rights.
function Get-Rights([string[]] $paths) {
    foreach ($path in $paths) { (Get-Acl $path).Sddl -replace 'D:(P?)(AR)?(AI)?\(', 'D:$1(' }
}

# In a PowerShell of its own, as a person would start it.
function Invoke-Run([hashtable] $change = @{}) {
    $options = @{ Zip = "$temp\probe.zip"; Sha256 = $hash; Commit = $commit; Program = 'probe.exe' } + @{}
    foreach ($key in $change.Keys) { $options[$key] = $change[$key] }
    $list = foreach ($key in $options.Keys) { "-$key"; "$($options[$key])" }
    $before = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $script:said = (& powershell -NoProfile -ExecutionPolicy Bypass -File "$folder\run.ps1" @list 2>&1 | Out-String)
    $script:code = $LASTEXITCODE
    $ErrorActionPreference = $before
    Write-Host $script:said
}

Add-Type -Path "$PSScriptRoot\probe.cs" -OutputAssembly "$temp\probe.exe" -OutputType ConsoleApplication
Compress-Archive "$temp\probe.exe" "$temp\probe.zip" -Force
$hash = (Get-FileHash "$temp\probe.zip" -Algorithm SHA256).Hash

$mine = "$env:USERPROFILE\mine.txt"
$others = @([IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and "$($_.DriveType)" -eq 'Fixed' -and
    $_.Name -ne "$env:SystemDrive\" })
Assert 'there is a second drive to try' $others
$old = "$($others[0].Name)card-test\old.txt"
New-Item (Split-Path $old) -ItemType Directory -Force | Out-Null
Set-Content $mine 'x'; Set-Content $old 'x'
$env:NULL9_PRIVATE = 'yes'
$address = ([Net.Dns]::GetHostAddresses('github.com') | Where-Object AddressFamily -EQ 'InterNetwork')[0]
$client = New-Object Net.Sockets.TcpClient
$client.Connect($address, 443)
Assert 'this account reaches the network' $client.Connected
$client.Dispose()

$before = Get-Rights $others[0].Name, $old
& "$PSScriptRoot\setup.ps1"

# What is open on this machine, which has no person at it.
$open = @(Get-Process | Where-Object MainWindowHandle -NE 0 | Select-Object -ExpandProperty Name -Unique) -join ','
Write-Host "Open here: $open"
$probe = @{ Arguments = "$mine|$old $address" }
if ($open) { $probe.Allow = $open }

Invoke-Run $probe
Assert 'the exit code comes back' ($code -eq 7)
Assert 'it runs as the account' ($said -match 'account: null9test')
Assert 'it is no administrator' ($said -match 'administrator: no')
Assert 'it writes beside itself' ($said -match 'writes beside itself: yes')
Assert 'it does not read my files' ($said -match 'reads mine.txt: no, UnauthorizedAccess')
Assert 'it does not read other drives' ($said -match 'reads old.txt: no, UnauthorizedAccess')
Assert 'it does not change run.ps1' ($said -match 'writes to the folder: no')
Assert 'it does not reach the network' ($said -match 'network: no, SocketException')
Assert 'it does not see my settings' ($said -match 'private setting: no')
Assert 'the name of the computer is left out' ($said -notmatch [regex]::Escape($env:COMPUTERNAME))
Assert 'the result is kept' (@(Get-ChildItem "$folder\results").Count -eq 1)
Assert 'its folder is gone' (-not (Get-ChildItem "$folder\work"))

Invoke-Run ($probe + @{ Sha256 = 'b' * 64 })
Assert 'another hash is refused' ($code -ne 0 -and $said -match 'The zip file is')
Invoke-Run ($probe + @{ Program = 'other.exe' })
Assert 'a missing program is refused' ($code -ne 0 -and $said -match 'is not in the zip file')

$wait = @{ Arguments = 'wait'; Minutes = 1 }
if ($open) { $wait.Allow = $open }
Invoke-Run $wait
Assert 'a run that takes too long is stopped' ($code -eq 1 -and $said -match 'Stopped after 1 minutes')
Assert 'nothing is left running' (-not (Get-Process probe -ErrorAction SilentlyContinue))

$leave = @{ Arguments = 'leave' }
if ($open) { $leave.Allow = $open }
Invoke-Run $leave
Assert 'what it says is kept' ($code -eq 0 -and $said -match 'left one behind')
Assert 'a program that it left behind is ended' (-not (Get-Process probe -ErrorAction SilentlyContinue))

$window = Start-Process notepad -PassThru
Start-Sleep 5
Invoke-Run $probe
Assert 'an open app is refused' ($code -ne 0 -and $said -match 'Close these first')
Stop-Process $window -Force -ErrorAction SilentlyContinue
Get-Process notepad -ErrorAction SilentlyContinue | Stop-Process -Force

Disable-NetFirewallRule -DisplayName 'Null9 graphics card tests: no network (Outbound)'
Invoke-Run $probe
Assert 'a rule that is off is noticed' ($code -ne 0 -and $said -match 'Outbound connections is missing')
Enable-NetFirewallRule -DisplayName 'Null9 graphics card tests: no network (Outbound)'

Add-LocalGroupMember -SID 'S-1-5-32-544' -Member null9test
Invoke-Run $probe
Assert 'an administrator is refused' ($code -ne 0 -and $said -match 'is an administrator')

& "$PSScriptRoot\setup.ps1" -Remove
Assert 'the account is gone' (-not (Get-LocalUser | Where-Object Name -EQ null9test))
Assert 'the rules are gone' (-not (Get-NetFirewallRule -DisplayName 'Null9 graphics*' -ErrorAction SilentlyContinue))
Assert 'its profile is gone' (-not (Test-Path "$env:SystemDrive\Users\null9test"))
$after = Get-Rights $others[0].Name, $old
Write-Host "Before: $before`nAfter:  $after"
Assert 'the other drive is as before' ("$after" -eq "$before")
Assert 'results stay' (Get-ChildItem "$folder\results")
if ($script:failed) { exit 1 }
