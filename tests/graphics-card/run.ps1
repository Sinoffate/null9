# Runs one test program as the account that setup.ps1 made, and keeps what it says.
# Works in the PowerShell that comes with Windows.
param(
    # The zip file of the workflow run, as GitHub gives it.
    [Parameter(Mandatory)] [string] $Zip,
    # Its SHA-256, read from GitHub and not from the file.
    [Parameter(Mandatory)] [ValidatePattern('^[0-9a-fA-F]{64}$')] [string] $Sha256,
    # The commit that the workflow built and the security-engineer approved.
    [Parameter(Mandatory)] [ValidatePattern('^[0-9a-f]{40}$')] [string] $Commit,
    # The program in the zip file to start, such as hw-watch-test.exe.
    [Parameter(Mandatory)] [ValidatePattern('^[\w-]+\.exe$')] [string] $Program,
    [string] $Arguments = '',
    [ValidateRange(1, 60)] [int] $Minutes = 15,
    # Programs that may have a window open besides those of Windows and Claude, with commas between.
    [string] $Allow = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$account = 'null9test'
$folder = "$env:SystemDrive\Null9Test"
$rule = 'Null9 graphics card tests: no network'
$allowed = @('explorer', 'TextInputHost', 'ApplicationFrameHost', 'SystemSettings', 'ShellExperienceHost',
    'StartMenuExperienceHost', 'SearchHost', 'WindowsTerminal', 'OpenConsole', 'conhost', 'cmd',
    'powershell', 'pwsh', 'claude') + $Allow.Split(',')

function Get-OtherApps {
    Get-Process | Where-Object { $_.MainWindowHandle -ne 0 -and $_.Name -notin $allowed } |
        Select-Object -ExpandProperty Name -Unique
}

# The setup may have changed since, so look again at what keeps the account in.
$user = Get-LocalUser | Where-Object Name -EQ $account
if (-not $user) { throw 'Run setup.ps1 first.' }
$sid = $user.SID.Value
$admins = @(Get-LocalGroupMember -SID 'S-1-5-32-544' | ForEach-Object { $_.SID.Value })
if ($sid -in $admins) { throw "$account is an administrator." }
foreach ($direction in 'Outbound', 'Inbound') {
    $found = Get-NetFirewallRule -DisplayName "$rule ($direction)" -ErrorAction SilentlyContinue
    if (-not $found -or "$($found.Enabled)" -ne 'True' -or "$($found.Action)" -ne 'Block' -or
        ($found | Get-NetFirewallSecurityFilter).LocalUser -notlike "*$sid*") {
        throw "The firewall rule for $direction connections is missing or changed."
    }
}
if (Get-NetFirewallProfile -PolicyStore ActiveStore | Where-Object { "$($_.Enabled)" -ne 'True' }) {
    throw "Windows' firewall is off."
}
foreach ($drive in [IO.DriveInfo]::GetDrives()) {
    if (-not $drive.IsReady -or $drive.DriveType -notin 'Fixed', 'Removable') { continue }
    if ($drive.Name -eq "$env:SystemDrive\") { continue }
    $denied = $false
    if ($drive.DriveFormat -in 'NTFS', 'ReFS') {
        $denied = (Get-Acl $drive.Name).GetAccessRules($true, $false, [Security.Principal.SecurityIdentifier]) |
            Where-Object { $_.IdentityReference.Value -eq $sid -and "$($_.AccessControlType)" -eq 'Deny' }
    }
    if (-not $denied) { throw "$account can read drive $($drive.Name) Unplug it, or run setup.ps1 again." }
}
$apps = @(Get-OtherApps)
if ($apps) { throw "Close these first: $($apps -join ', ')" }

$actual = (Get-FileHash -LiteralPath $Zip -Algorithm SHA256).Hash
if ($actual -ne $Sha256) { throw "The zip file is $actual, not $Sha256." }

$name = '{0:yyyyMMdd-HHmmss}-{1}' -f (Get-Date), $Commit.Substring(0, 8)
$work = "$folder\work\$name"
# The hash was that of this file, so nothing may take its place in between.
$open = [IO.File]::Open((Resolve-Path -LiteralPath $Zip), 'Open', 'Read', 'Read')
try {
    if ((Get-FileHash -InputStream $open -Algorithm SHA256).Hash -ne $Sha256) { throw 'The zip file changed.' }
    Expand-Archive -LiteralPath $Zip -DestinationPath $work
} finally {
    $open.Dispose()
}
if (-not (Test-Path -LiteralPath "$work\$Program")) { throw "$Program is not in the zip file." }

$credential = Import-Clixml "$env:LOCALAPPDATA\Null9Test\account.xml"
function Start-AsAccount([string] $file, [string] $arguments) {
    $start = New-Object Diagnostics.ProcessStartInfo
    $start.FileName = $file
    $start.Arguments = $arguments
    $start.WorkingDirectory = $work
    $start.UserName = $account
    $start.Domain = '.'
    $start.Password = $credential.Password
    $start.LoadUserProfile = $true
    # It gets the settings of its own account, not ours, as long as nothing here reads Environment.
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    [Diagnostics.Process]::Start($start)
}

$ending = ''
$process = $null
try {
    $process = Start-AsAccount "$work\$Program" $Arguments
    $output = $process.StandardOutput.ReadToEndAsync()
    $errors = $process.StandardError.ReadToEndAsync()
    $until = (Get-Date).AddMinutes($Minutes)
    while (-not $process.WaitForExit(1000)) {
        if ((Get-Date) -gt $until) { $ending = "Stopped after $Minutes minutes." }
        elseif (@(Get-OtherApps)) { $ending = 'Stopped, because another app was opened.' }
        if ($ending) { $process.Kill(); break }
    }
    $process.WaitForExit()
    if (-not $ending) { $ending = "Ended with $($process.ExitCode)." }
    # Only the account itself may end what the program left behind, and that could hold the output open.
    $sweep = Start-AsAccount "$env:SystemRoot\System32\taskkill.exe" "/F /FI `"USERNAME eq $account`" /FI `"IMAGENAME ne taskkill.exe`""
    if (-not $sweep.WaitForExit(30000)) { $sweep.Kill() }
    $names = Get-ChildItem $work -Recurse -Filter *.exe | ForEach-Object { $_.BaseName }
    if (Get-Process | Where-Object Name -In $names) { $ending += ' Something is still running. Restart the computer.' }
    $said = foreach ($text in $output, $errors) { if ($text.Wait(10000)) { $text.Result } }
} catch {
    # Such as 0x800700E1, when Windows' virus protection blocks it. Nobody turns that off.
    $ending = "Did not run: $($_.Exception.GetBaseException().Message)"
    $said = ''
}

# The result goes into a public pull request.
$text = (@("Commit: $Commit", "SHA-256 of the zip file: $($Sha256.ToLower())",
    "Program: $Program $Arguments".TrimEnd(), $ending, '') + $said) -join "`r`n"
foreach ($private in $env:COMPUTERNAME, $env:USERNAME) {
    if ($private) { $text = $text -replace [regex]::Escape($private), '(name)' }
}
Set-Content "$folder\results\$name.txt" $text -Encoding UTF8
Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
Write-Output $text
if ($process -and $process.HasExited -and $ending -like 'Ended*') { exit $process.ExitCode }
exit 1
