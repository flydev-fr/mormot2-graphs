# compile and run the regression tests
# - targets: fpc (Win64), linux (x86_64 via WSL), dcc64 and dcc32 (Delphi)
# - requires FPC 3.2.3 or later: $env:fpc3 should be its root folder on Windows,
#   and its fpc command should be in the path of the default WSL distribution
# - set $env:mormot2 (the mORMot2 "src" folder), $env:mormot2ai (the
#   mormot2-ai "src" folder) and $env:mormot2ext (the root folder of
#   mormot2-extensions), or define them in an untracked build.local.ps1
param(
  [ValidateSet('fpc', 'linux', 'dcc64', 'dcc32')] [string] $Compiler = 'fpc',
  [string] $Project = 'tests/harness.tests.dpr',
  [switch] $NoRun)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
if (Test-Path "$root/build.local.ps1") { . "$root/build.local.ps1" }
if (-not $env:mormot2 -or -not $env:mormot2ai -or -not $env:mormot2ext) {
  throw 'mormot2, mormot2ai and mormot2ext environment variables are required'
}
$m = $env:mormot2
$static = Join-Path (Split-Path $m -Parent) 'static'
$ai = @($env:mormot2ai)
# the inference engine of mormot2-ai has its own folder
if (Test-Path "$env:mormot2ai/infer") { $ai += "$env:mormot2ai/infer" }
$oauth = "$env:mormot2ext/mormot-oauth2/src"
if (-not (Test-Path $oauth)) { throw "mormot2ext has no $oauth" }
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
    if (-not $env:fpc3) { throw 'fpc3 environment variable is required' }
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
