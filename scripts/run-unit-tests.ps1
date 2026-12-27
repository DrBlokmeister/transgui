$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
$fpc = 'C:\lazarus\fpc\3.2.2\bin\i386-win32\fpc.exe'
if (-not (Test-Path $fpc)) {
  $fpc = 'fpc'
}

Push-Location $root
try {
  New-Item -ItemType Directory -Force -Path 'units\tests' | Out-Null
  & $fpc '-B' '-Fu.' '-FUunits\tests' '-FEtests' 'tests\test_torrentupdate.lpr'
  if ($LASTEXITCODE -ne 0) {
    exit $LASTEXITCODE
  }
  & '.\tests\test_torrentupdate.exe'
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  $lazarus = if ($env:LAZARUS_DIR) { $env:LAZARUS_DIR } else { 'C:\lazarus' }
  & $fpc '-B' '-Fu.' "-Fu$lazarus\components\lazutils\lib\i386-win32" '-FUunits\tests' '-FEtests' 'tests\test_smartviews.lpr'
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  & '.\tests\test_smartviews.exe'
  exit $LASTEXITCODE
}
finally {
  Pop-Location
}
