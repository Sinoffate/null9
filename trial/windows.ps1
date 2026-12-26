# Updates the installed app by pressing its own buttons. $Trial is the folder that trial-build made.
param([Parameter(Mandatory)] [string] $Trial)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms, System.Drawing
Add-Type -Namespace Win -Name Api -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
[DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
[DllImport("user32.dll")] public static extern void mouse_event(uint flags, uint x, uint y, uint data, UIntPtr extra);
'@
[void][Win.Api]::SetProcessDPIAware()
$app = "$env:LOCALAPPDATA\Programs\Null9"
$shots = New-Item -ItemType Directory -Force shots
$script:number = 0

function Save-Shot($Name) {
    $script:number++
    $size = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $image = [System.Drawing.Bitmap]::new($size.Width, $size.Height)
    [System.Drawing.Graphics]::FromImage($image).CopyFromScreen(0, 0, 0, 0, $image.Size)
    $image.Save(("{0}\{1:d2}-{2}.png" -f $shots.FullName, $script:number, $Name))
}
function Get-Parts {
    $process = Get-Process null9 -ErrorAction Ignore | Where-Object MainWindowHandle -ne 0 | Select-Object -First 1
    if (-not $process) { return @() }
    [void][Win.Api]::SetForegroundWindow($process.MainWindowHandle)
    try {
        $window = [System.Windows.Automation.AutomationElement]::FromHandle($process.MainWindowHandle)
        @($window.FindAll('Descendants', [System.Windows.Automation.Condition]::TrueCondition) |
            ForEach-Object { [pscustomobject]@{ Name = $_.Current.Name; Box = $_.Current.BoundingRectangle } })
    } catch { @() }
}
function Wait-Part($Pattern, $Seconds = 60) {
    for ($i = 0; $i -lt $Seconds; $i++) {
        $found = Get-Parts | Where-Object { $_.Name -match $Pattern } | Select-Object -Last 1
        if ($found) { return $found }
        Start-Sleep 1
    }
    Save-Shot 'missing'
    Get-Parts | ForEach-Object { Write-Host "  [$($_.Name)] $($_.Box)" }
    throw "Nothing on the screen says $Pattern."
}
function Push-Part($Pattern) {
    [void](Wait-Part $Pattern)
    Start-Sleep 1
    $part = Wait-Part $Pattern
    Save-Shot ($Pattern -replace '\W', '')
    [void][Win.Api]::SetCursorPos($part.Box.X + $part.Box.Width / 2, $part.Box.Y + $part.Box.Height / 2)
    Start-Sleep -Milliseconds 200
    [Win.Api]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero)
    [Win.Api]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
    Write-Host "Pressed $($part.Name)"
}
function Get-Version { (Get-Content "$app\data\flutter_assets\version.json" | ConvertFrom-Json).version }

$release = '[{"tag_name": "0.3.1", "draft": false, "prerelease": false, "body": "- A change"}]'
Set-Content "$Trial\releases" $release -NoNewline
$new = "$Trial\download\0.3.1\null9-windows-x64.exe"
Copy-Item $new "$Trial\right.exe"
$bytes = [IO.File]::ReadAllBytes($new)
$bytes[$bytes.Length - 1] = $bytes[$bytes.Length - 1] -bxor 1
[IO.File]::WriteAllBytes($new, $bytes)
Start-Process python -ArgumentList '-m', 'http.server', '8000', '--bind', '127.0.0.1', '-d', $Trial -RedirectStandardError server.log

$setup = Start-Process "$Trial\old\null9-windows-x64.exe" '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART' -PassThru -Wait
if ($setup.ExitCode -ne 0) { throw 'The old version was not installed.' }
if ((Get-Version) -ne '0.3.0') { throw "Expected 0.3.0, got $(Get-Version)." }
$old = Start-Process "$app\null9.exe" -PassThru

Push-Part '^Check$'
Push-Part '^Null9 0\.3\.1 is out$'
Push-Part '^Update$'
[void](Wait-Part 'not the one that was signed')
Save-Shot 'changed-file-refused'
if ((Get-Version) -ne '0.3.0' -or $old.HasExited) { throw 'A changed file was not simply refused.' }
Write-Host 'ok: a changed file is refused, and the app goes on'

Copy-Item "$Trial\right.exe" $new -Force
Push-Part '^Update$'
Push-Part '^Restart to update$'
for ($i = 0; -not $old.HasExited -and $i -lt 60; $i++) { Start-Sleep 1 }
if (-not $old.HasExited) { throw 'The old version is still running.' }
Push-Part '^Updates$'
[void](Wait-Part 'You have Null9 0\.3\.1')
Save-Shot 'updated'
if ((Get-Version) -ne '0.3.1') { throw "Expected 0.3.1, got $(Get-Version)." }
Write-Host 'ok: the app updated itself to 0.3.1 and started again'
