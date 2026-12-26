# Updates the installed app by pressing its own buttons. $Trial is the folder that trial-build made.
param([Parameter(Mandatory)] [string] $Trial, [switch] $Blind)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
# Flutter tells what is on the screen through the older of Windows' two ways.
Add-Type -ReferencedAssemblies Accessibility -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using Accessibility;
public class Part { public string Name; public int X, Y, Width, Height; }
public static class Screen {
    [DllImport("oleacc.dll")] static extern int AccessibleObjectFromWindow(IntPtr window, uint id, ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out object found);
    [DllImport("oleacc.dll")] static extern int AccessibleChildren(IAccessible parent, int start, int count, [Out] object[] children, out int got);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string type, string name);
    public static List<Part> Read(IntPtr window) {
        var parts = new List<Part>();
        var iid = new Guid("618736e0-3c3d-11cf-810c-00aa00389b71");
        var view = FindWindowEx(window, IntPtr.Zero, "FLUTTERVIEW", null);
        object root;
        if (view != IntPtr.Zero && AccessibleObjectFromWindow(view, 0xFFFFFFFC, ref iid, out root) == 0) Walk(root as IAccessible, parts, 0);
        return parts;
    }
    static void Walk(IAccessible one, List<Part> parts, int depth) {
        if (one == null || depth > 60) return;
        try {
            var part = new Part { Name = one.get_accName(0) };
            one.accLocation(out part.X, out part.Y, out part.Width, out part.Height, 0);
            if (!string.IsNullOrEmpty(part.Name)) parts.Add(part);
        } catch (Exception) { }
        try {
            var children = new object[one.accChildCount];
            int got;
            if (children.Length > 0) AccessibleChildren(one, 0, children.Length, children, out got);
            foreach (var child in children) Walk(child as IAccessible, parts, depth + 1);
        } catch (Exception) { }
    }
}
'@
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
    @([Screen]::Read($process.MainWindowHandle))
}
function Wait-Part($Pattern, $Seconds = 60) {
    for ($i = 0; $i -lt $Seconds; $i++) {
        $found = Get-Parts | Where-Object { $_.Name -match $Pattern } | Select-Object -Last 1
        if ($found) { return $found }
        Start-Sleep 1
    }
    Save-Shot 'missing'
    Get-Parts | ForEach-Object { Write-Host "  [$($_.Name)] $($_.X),$($_.Y) $($_.Width)x$($_.Height)" }
    Write-Host "Installed: $(Get-Version)"
    Get-CimInstance Win32_Process | Where-Object Name -match 'null9' | ForEach-Object {
        $handle = (Get-Process -Id $_.ProcessId).MainWindowHandle
        Write-Host "  $($_.ProcessId) $($_.Name), window $handle, started $($_.CreationDate): $($_.CommandLine)"
    }
    Get-WinEvent -FilterHashtable @{LogName = 'Application'; Level = 1, 2; StartTime = (Get-Date).AddMinutes(-10)} -ErrorAction Ignore |
        Select-Object -First 5 | ForEach-Object { Write-Host "  $($_.ProviderName): $($_.Message)" }
    throw "Nothing on the screen says $Pattern."
}
$places = @{}
$script:unread = $false
function Push-Part($Pattern) {
    # Without reading the screen, press where it was the last time.
    if ($script:unread) { Start-Sleep 12; $part = $places[$Pattern] }
    else {
        [void](Wait-Part $Pattern)
        Start-Sleep 1
        $part = $places[$Pattern] = Wait-Part $Pattern
    }
    Save-Shot ($Pattern -replace '\W', '')
    [void][Win.Api]::SetCursorPos([int]($part.X + $part.Width / 2), [int]($part.Y + $part.Height / 2))
    Start-Sleep -Milliseconds 200
    [Win.Api]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero)
    [Win.Api]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
    Write-Host "Pressed $($part.Name)"
}
function Get-Version { (Get-Item "$app\null9.exe").VersionInfo.ProductVersion -replace '\+.*' }

$release = '[{"tag_name": "0.3.1", "draft": false, "prerelease": false, "body": "- A change"}]'
Set-Content "$Trial\releases" $release -NoNewline
$new = "$Trial\download\0.3.1\null9-windows-x64.exe"
Copy-Item $new "$Trial\right.exe"
$bytes = [IO.File]::ReadAllBytes($new)
$bytes[$bytes.Length - 1] = $bytes[$bytes.Length - 1] -bxor 1
[IO.File]::WriteAllBytes($new, $bytes)
Start-Process python -ArgumentList '-m', 'http.server', '8000', '--bind', '127.0.0.1', '-d', $Trial -RedirectStandardError server.log

# If the app crashes, say where.
$dumps = New-Item -ItemType Directory -Force dumps
$key = 'HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting\LocalDumps\null9.exe'
[void](New-Item $key -Force)
Set-ItemProperty $key DumpFolder $dumps.FullName
Set-ItemProperty $key DumpType 1 -Type DWord
$ProgressPreference = 'SilentlyContinue'
$engine = '9cd60c2018612c4602571f959abc20236181c996'
Invoke-WebRequest -UseBasicParsing "https://storage.googleapis.com/flutter_infra_release/flutter/$engine/windows-x64-release/windows-x64-flutter.zip" -OutFile engine.zip
$symbols = New-Item -ItemType Directory -Force symbols
tar -xf engine.zip -C $symbols.FullName flutter_windows.dll.pdb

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
if ($Blind) {
    $places['^Restart to update$'] = Wait-Part '^Restart to update$'
    $old.Kill()
    $old.WaitForExit()
    $old = Start-Process "$app\null9.exe" -PassThru
    Start-Sleep 5
    $old.Refresh()
    [void][Win.Api]::SetForegroundWindow($old.MainWindowHandle)
    $script:unread = $true
    Push-Part '^Null9 0\.3\.1 is out$'
    Push-Part '^Update$'
}
Push-Part '^Restart to update$'
$seen = @{}
$until = (Get-Date).AddSeconds(45)
while ((Get-Date) -lt $until) {
    foreach ($one in Get-Process null9*, is-*, WerFault -ErrorAction Ignore) {
        if (-not $seen[$one.Id]) {
            $seen[$one.Id] = $one
            [void]$one.Handle
            Write-Host "$(Get-Date -Format HH:mm:ss.f) started $($one.Id) $($one.Name)"
        }
    }
    foreach ($one in @($seen.Values)) {
        if ($one.HasExited -and -not $one.Tag) {
            $one | Add-Member Tag gone
            Write-Host "$(Get-Date -Format HH:mm:ss.f) ended $($one.Id) $($one.Name), code $($one.ExitCode)"
        }
    }
    Start-Sleep -Milliseconds 50
}
Write-Host "Installed: $(Get-Version)"
$cdb = "${env:ProgramFiles(x86)}\Windows Kits\10\Debuggers\x64\cdb.exe"
Get-ChildItem $dumps -ErrorAction Ignore | ForEach-Object {
    Write-Host "Crash: $($_.Name)"
    if (Test-Path $cdb) { & $cdb -z $_.FullName -y "$symbols" -c '.ecxr;r;kn 40;q' | Select-Object -Last 70 | Out-Host } else { Write-Host 'No cdb here.' }
}
$script:unread = $false
for ($i = 0; -not $old.HasExited -and $i -lt 60; $i++) { Start-Sleep 1 }
if (-not $old.HasExited) { throw 'The old version is still running.' }
Push-Part '^Updates$'
[void](Wait-Part 'You have Null9 0\.3\.1')
Save-Shot 'updated'
if ((Get-Version) -ne '0.3.1') { throw "Expected 0.3.1, got $(Get-Version)." }
Write-Host 'ok: the app updated itself to 0.3.1 and started again'
