# compile and run the regression tests
# - targets: fpc (Win64), linux (x86_64 via WSL), dcc64 and dcc32 (Delphi)
# - requires FPC 3.2.3 or later: $env:fpc3 should be its root folder on Windows,
#   and its fpc command should be in the path of the default WSL distribution
# - the libraries are the submodules of lib/, and the binaries mORMot 2 links
#   come from tools/fetch-mormot-static.ps1
# - to use a library which is somewhere else, set $env:mormot2 (the mORMot 2
#   "src" folder), $env:mormot2ai (the mormot2-ai "src" folder) or
#   $env:mormot2ext (the root folder of mormot2-extensions), e.g. in an
#   untracked build.local.ps1
param(
  [ValidateSet('fpc', 'linux', 'dcc64', 'dcc32')] [string] $Compiler = 'fpc',
  [string] $Project = 'tests/harness.tests.dpr',
  [switch] $NoRun)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
if (Test-Path "$root/build.local.ps1") { . "$root/build.local.ps1" }
function Stop-Build([string] $why) {
  [Console]::Error.WriteLine($why)
  exit 1
}
function Get-Library([string] $variable, [string] $folder, [string] $needed) {
  $path = [Environment]::GetEnvironmentVariable($variable)
  $own = "the environment variable $variable is $path, where"
  if (-not $path) {
    $path = "$root/lib/$folder"
    $own = "the submodules are missing (git submodule update --init):"
  }
  if (-not (Test-Path "$path/$needed")) { Stop-Build "$own there is no $path/$needed" }
  $path
}
$m = Get-Library 'mormot2' 'mORMot2/src' 'mormot.defines.inc'
$static = Join-Path (Split-Path $m -Parent) 'static'
$binaries = switch ($Compiler) {
  'fpc' { 'x86_64-win64/sqlite3.o', 'delphi/crc32c64.obj' }
  'linux' { , 'x86_64-linux/sqlite3.o' }
  'dcc64' { , 'delphi/sqlite3.o' }
  'dcc32' { , 'delphi/sqlite3.obj' }
}
foreach ($binary in $binaries) {
  if (-not (Test-Path "$static/$binary")) {
    Stop-Build "mORMot 2 has no $static/$binary, which is not in its repository: run tools/fetch-mormot-static.ps1"
  }
}
$ai = @(Get-Library 'mormot2ai' 'mormot2-ai/src' 'mormot.ai.mcp.pas')
# the inference engine of mormot2-ai has its own folder
if (Test-Path "$($ai[0])/infer") { $ai += "$($ai[0])/infer" }
$oauth = "$(Get-Library 'mormot2ext' 'mormot2-extensions' 'mormot-oauth2/src/mormot.ext.oauth2.mcp.pas')/mormot-oauth2/src"
$units = @("$root/src/dom", "$root/src/infra", "$root/src/app", "$root/src/serv", "$root/tests") + $ai + $oauth +
  ('core', 'lib', 'net', 'crypt', 'app', 'db', 'orm', 'rest', 'soa' | ForEach-Object { "$m/$_" })
$u = $units -join ';'
$fpcopt = '-MDelphi', '-Sci', '-Ci', '-O2', '-g', '-gl', '-vew'
$out = "$root/bin/$Compiler"
New-Item -ItemType Directory -Force "$out/dcu" | Out-Null
$name = [IO.Path]::GetFileNameWithoutExtension($Project)
$exe = "$out/$name" + $(if ($Compiler -eq 'linux') { '' } else { '.exe' })
if (Test-Path $exe) { Remove-Item $exe }
function ConvertTo-Wsl([string] $path) {
  $p = [IO.Path]::GetFullPath($path).Replace('\', '/')
  '/mnt/' + $p.Substring(0, 1).ToLower() + $p.Substring(2)
}
function Assert-Fpc([string] $version) {
  if ([version] $version -lt [version] '3.2.3') { throw "FPC $version is too old: 3.2.3 is required" }
}
switch ($Compiler) {
  'fpc' {
    if (-not $env:fpc3) { Stop-Build 'the environment variable fpc3 should be the folder of Free Pascal: see build.ps1' }
    $cc = "$env:fpc3/bin/i386-win32/ppcrossx64.exe"
    Assert-Fpc (& $cc -iV)
    $rtl = Get-ChildItem "$env:fpc3/units/x86_64-win64" -Directory | ForEach-Object { "-Fu$($_.FullName)" }
    $log = & $cc -n -Twin64 @fpcopt @rtl "-Fi$m;$m/core" "-Fu$u" "-Fl$static/x86_64-win64" "-FU$out/dcu" "-FE$out" "$root/$Project" 2>&1
  }
  'linux' {
    Assert-Fpc (wsl -e fpc -iV)
    $w = $units | ForEach-Object { "-Fu$(ConvertTo-Wsl $_)" }
    $wm = ConvertTo-Wsl $m
    $wo = ConvertTo-Wsl $out
    $log = wsl -e fpc @fpcopt "-Fi$wm" "-Fi$wm/core" @w "-Fl$(ConvertTo-Wsl $static)/x86_64-linux" "-FU$wo/dcu" "-FE$wo" (ConvertTo-Wsl "$root/$Project") 2>&1
  }
  default {
    $log = & $Compiler -B -Q -GD "-NSSystem;Winapi;System.Win;Data" "-I$m;$m/core" "-U$u" "-O$static/delphi" "-NU$out/dcu" "-E$out" "$root/$Project" 2>&1
  }
}
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $exe)) {
  $log | Select-String 'Error|Fatal' | Select-Object -First 20 | ForEach-Object { "$_" }
  exit 1
}
$log | Select-String -SimpleMatch 'harness.' | Select-String 'Warning|Hint' | ForEach-Object { "$_" }
if ($NoRun) { exit 0 }
$result = if ($Compiler -eq 'linux') { wsl -e (ConvertTo-Wsl $exe) } else { & $exe --noenter }
$code = $LASTEXITCODE
$result
# just to be sure: a failure or an exception already sets the exit code to 1
if ($code -eq 0 -and (($result | Select-String '^! Raised') -or
    -not ($result | Select-String 'All tests passed successfully'))) { exit 1 }
exit $code
