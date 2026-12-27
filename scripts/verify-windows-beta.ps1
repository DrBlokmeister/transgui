# Local verification only. Never read or package a user's working profile.
param(
  [string] $Version = (Get-Content (Join-Path $PSScriptRoot '..\VERSION.txt') -Raw).Trim()
)

$ErrorActionPreference = 'Stop'
if ($Version -notmatch '^\d+\.\d+\.\d+b\d+$') { throw 'Expected a beta version.' }
$root = Split-Path -Parent $PSScriptRoot
$stem = "TransGUI-$Version-win32"
$folder = Join-Path $root "Release\$stem"
$archive = "$folder.zip"
$exe = Get-Item -LiteralPath (Join-Path $folder 'transgui.exe')
if ($exe.VersionInfo.ProductVersion -ne $Version) { throw 'Wrong product version.' }

$required = @('transgui.exe', 'transgui.ini', 'flags.zip', 'LICENSE', 'history.txt',
              'libcrypto-1_1.dll', 'libssl-1_1.dll', 'lang/transgui.template')
$zip = [IO.Compression.ZipFile]::OpenRead($archive)
try {
  $files = @{}
  foreach ($entry in $zip.Entries) {
    $name = $entry.FullName.Replace('\', '/')
    if (-not $name.StartsWith("$stem/")) { throw "Unexpected archive root in $name" }
    $name = $name.Substring($stem.Length + 1)
    if ($name.EndsWith('/')) { continue }
    if ($name -notin $required -and $name -notmatch '^lang/transgui\.[a-zA-Z0-9_-]+$') {
      throw "Unexpected file in archive $name"
    }
    if ($files.ContainsKey($name)) { throw "Duplicate entry $name" }
    $stream = $entry.Open()
    try {
      if ($name -eq 'transgui.ini') {
        $reader = [IO.StreamReader]::new($stream)
        try {
          $ini = $reader.ReadToEnd().Trim().Replace("`r", '')
          if ($ini -ne "[Interface]`nLinksFromClipboard=0`nCheckNewVersion=0`nAskCheckNewVersion=0`n[MainForm]`nFirstRun=0") {
            throw 'Unexpected portable settings in archive.'
          }
        } finally { $reader.Dispose() }
      } else {
        $expected = Get-FileHash -LiteralPath (Join-Path $folder $name) -Algorithm SHA256
        $actual = Get-FileHash -InputStream $stream -Algorithm SHA256
        if ($expected.Hash -ne $actual.Hash) { throw "Hash mismatch for $name" }
      }
      $files[$name] = $true
    } finally { $stream.Dispose() }
  }
  foreach ($name in $required) {
    if (-not $files.ContainsKey($name)) { throw "Missing $name" }
  }
  foreach ($file in (Get-ChildItem (Join-Path $root 'lang') -Filter 'transgui.*' -File)) {
    if (-not $files.ContainsKey("lang/$($file.Name)")) { throw "Missing $($file.Name)" }
  }
} finally { $zip.Dispose() }
"Verified $Version with $($files.Count) files"
Get-FileHash -LiteralPath $archive, $exe.FullName -Algorithm SHA256 | Format-List Path, Hash
