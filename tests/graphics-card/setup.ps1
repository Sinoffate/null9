#Requires -RunAsAdministrator
# Makes, or with -Remove takes away, the account that graphics card tests run as.
# README.md says what it may and may not do. Works in the PowerShell that comes with Windows.
param([switch] $Remove)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$account = 'null9test'
$folder = "$env:SystemDrive\Null9Test"
$rule = 'Null9 graphics card tests: no network'
$secrets = "$env:LOCALAPPDATA\Null9Test"
$hidden = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList'

function Invoke-Icacls {
    & icacls.exe @args | Out-Null
    if ($LASTEXITCODE) { throw "icacls $args failed with $LASTEXITCODE" }
}

# Every drive with a letter but the one with Windows. Files there are often open to all accounts.
function Get-OtherDrives {
    [IO.DriveInfo]::GetDrives() |
        Where-Object { $_.IsReady -and $_.DriveType -in 'Fixed', 'Removable' } |
        Where-Object { $_.Name -ne "$env:SystemDrive\" }
}

$user = Get-LocalUser | Where-Object Name -EQ $account

if ($Remove) {
    if ($user) {
        $sid = $user.SID.Value
        foreach ($drive in Get-OtherDrives) {
            if ($drive.DriveFormat -in 'NTFS', 'ReFS') { Invoke-Icacls $drive.Name /remove:d "*$sid" }
        }
        Get-CimInstance Win32_UserProfile -Filter "SID='$sid'" | Remove-CimInstance
        Remove-LocalUser -SID $user.SID
    }
    Get-NetFirewallRule -DisplayName "$rule*" -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    Remove-ItemProperty $hidden $account -ErrorAction SilentlyContinue
    foreach ($path in "$folder\run.ps1", "$folder\work", "$secrets\account.xml") {
        if (Test-Path $path) { Remove-Item $path -Recurse -Force }
    }
    Write-Host "Removed. Results, if there are any, are still in $folder\results."
    return
}

if ($user) { throw "The account $account is already there. Run this with -Remove first." }
if (Test-Path "$folder\work") { throw "$folder is already there. Run this with -Remove first." }
foreach ($drive in Get-OtherDrives) {
    if ($drive.DriveFormat -notin 'NTFS', 'ReFS') {
        throw "Drive $($drive.Name) can't keep an account out of its files. Unplug it, then try again."
    }
}

# Nobody has to know the password. Only the person who runs this can read it back.
$bytes = New-Object byte[] 32
$random = [Security.Cryptography.RandomNumberGenerator]::Create()
$random.GetBytes($bytes)
$random.Dispose()
$password = ConvertTo-SecureString ([Convert]::ToBase64String($bytes) + 'aA1!') -AsPlainText -Force

$user = New-LocalUser $account -Password $password -PasswordNeverExpires -UserMayNotChangePassword `
    -Description 'Runs graphics card tests of Null9'
$sid = $user.SID.Value
# The group "Users". Its name depends on the language of Windows.
Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $user
if (-not (Test-Path $hidden)) { New-Item $hidden -Force | Out-Null }
New-ItemProperty $hidden $account -Value 0 -PropertyType DWord -Force | Out-Null

foreach ($direction in 'Outbound', 'Inbound') {
    New-NetFirewallRule -DisplayName "$rule ($direction)" -Direction $direction -Action Block `
        -Profile Any -LocalUser "D:(A;;CC;;;$sid)" | Out-Null
}

foreach ($path in $folder, "$folder\work", "$folder\results", $secrets) {
    New-Item $path -ItemType Directory -Force | Out-Null
}
$me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
Invoke-Icacls $folder /inheritance:r /grant:r "*S-1-5-18:(OI)(CI)F" "*S-1-5-32-544:(OI)(CI)F" "*${me}:(OI)(CI)F" "*${sid}:(X)"
# Each test writes beside itself, so it gets a folder of its own there.
Invoke-Icacls "$folder\work" /grant "*${sid}:(OI)(CI)M"
Copy-Item "$PSScriptRoot\run.ps1" "$folder\run.ps1"
New-Object Management.Automation.PSCredential $account, $password | Export-Clixml "$secrets\account.xml"

foreach ($drive in Get-OtherDrives) {
    Write-Host "Keeping the account out of $($drive.Name) This can take some minutes on a full drive."
    Invoke-Icacls $drive.Name /deny "*${sid}:(OI)(CI)F"
}
Write-Host "Ready. Tests run in $folder."
