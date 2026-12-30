# get the binaries which mORMot 2 links (SQLite3, zlib, the assembler of its
# hashes): its repository does not hold them, only their SHA-256
# - the archive is the one of the pinned lib/mORMot2, or nothing is extracted
# - the archive of the site follows the last mORMot 2, the one of the release
#   may be the one which is needed: each address is tried in turn
# - -Archive names a mormot2static.tgz which was already downloaded
# - -Url replaces the addresses
param([string] $Archive = '', [string[]] $Url = @(), [switch] $Force)
$ErrorActionPreference = 'Stop'
function Stop-Fetch([string] $why) {
  [Console]::Error.WriteLine($why)
  exit 1
}
$static = [IO.Path]::GetFullPath("$PSScriptRoot/../lib/mORMot2/static")
$folders = 'x86_64-win64', 'x86_64-linux', 'delphi'
if (-not $Url) {
  $Url = 'https://synopse.info/files/mormot2static.tgz',
    'https://github.com/synopse/mORMot2/releases/latest/download/mormot2static.tgz'
}
# its name changed in the mORMot 2 of the end of 2026
$sums = "$static/mormot2static.tgz.sha256", "$static/dev.sha256" | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $sums) {
  Stop-Fetch "$static has no SHA-256 of its archive: run git submodule update --init first"
}
if (-not $Force -and -not ($folders | Where-Object { -not (Test-Path "$static/$_") })) {
  "already there: $static"
  exit 0
}
$expected = (Select-String -Path $sums -Pattern '^([0-9a-f]{64})\s+\*?mormot2static\.tgz').Matches[0].Groups[1].Value
$temp = Join-Path ([IO.Path]::GetTempPath()) "mormot2static-$PID.tgz"
function Test-Archive([string] $file) { (Get-FileHash $file -Algorithm SHA256).Hash -eq $expected }
try {
  $good = ''
  if ($Archive) {
    if (Test-Archive $Archive) { $good = (Resolve-Path $Archive).Path }
  } else {
    foreach ($from in $Url) {
      "downloading $from"
      try {
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest $from -OutFile $temp -UseBasicParsing
        if (Test-Archive $temp) {
          $good = $temp
          "the archive of $from is the one which this mORMot 2 needs"
          break
        }
        'another archive than the one which this mORMot 2 needs'
      } catch { "failed: $($_.Exception.Message)" }
    }
  }
  if (-not $good) {
    Stop-Fetch ("no archive has the SHA-256 of $sums ($expected): nothing was extracted")
  }
  # the tar of Windows, not the one of Git, which takes C: for a computer
  & "$env:SystemRoot/System32/tar.exe" -xzf $good -C $static @folders
  if ($LASTEXITCODE -ne 0) { Stop-Fetch "tar failed with code $LASTEXITCODE" }
  "extracted to ${static}: $($folders -join ', ')"
} finally {
  if (Test-Path $temp) { Remove-Item $temp }
}
