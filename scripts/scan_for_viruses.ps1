# Lets Microsoft Defender look at files or folders, and fails if it finds something or can't
# look. People would see its warnings, so we want to see them first. It doesn't know everything
# that Defender does on people's computers, where it also watches what a program does and asks
# Microsoft about it.
param([Parameter(Mandatory)] [string[]] $Paths)
$ErrorActionPreference = 'Stop'
$scanner = Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe'

# Old signatures still find something, so a failure here only gets a warning.
& $scanner -SignatureUpdate | Out-Host
if ($LASTEXITCODE) { Write-Warning 'Defender did not get newer signatures.' }
$about = Get-MpComputerStatus
Write-Host "Signatures $($about.AntivirusSignatureVersion) of $($about.AntivirusSignatureLastUpdated)"

# Without remediation, it leaves the files alone and also looks where it was told not to.
# 0 means that it found nothing, and 2 that it did.
function Scan([string] $path) {
  & $scanner -Scan -ScanType 3 -File $path -DisableRemediation | Out-Host
  return $LASTEXITCODE
}

# The harmless file that every scanner has to find: https://www.eicar.org. In two parts, so that
# nobody finds it in this script.
$known = Join-Path ([IO.Path]::GetTempPath()) 'null9-scan-check.txt'
[IO.File]::WriteAllText($known,
  'X5O!P%@AP[4\PZX54(P^)7CC)7}$EICAR-STANDARD-' + 'ANTIVIRUS-TEST-FILE!$H+H*')
$code = Scan $known
Remove-Item $known -ErrorAction SilentlyContinue
if ($code -ne 2) { throw "Defender doesn't find the file that it has to find ($code)." }

foreach ($path in $Paths) {
  $full = (Resolve-Path $path).Path
  if (Test-Path $full -PathType Leaf) { Get-FileHash $full | Format-List Path, Hash | Out-Host }
  $code = Scan $full
  if ($code -ne 0) { throw "Defender objects to $path, or could not look at it ($code)." }
}
Write-Host 'Defender found nothing.'
exit 0
