# compile and run the regression tests
# - set $env:mormot2 (the mORMot2 "src" folder) and $env:mormot2ai (the
#   mormot2-ai "src" folder), or define them in an untracked build.local.ps1
param(
  [ValidateSet('fpc', 'dcc64', 'dcc32')] [string] $Compiler = 'fpc',
  [string] $Project = 'tests/harness.tests.dpr',
  [switch] $NoRun)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
if (Test-Path "$root/build.local.ps1") { . "$root/build.local.ps1" }
if (-not $env:mormot2 -or -not $env:mormot2ai) { throw 'mormot2 and mormot2ai environment variables are required' }
$m = $env:mormot2
$static = Join-Path (Split-Path $m -Parent) 'static'
$units = @("$root/src/dom", "$root/src/infra", "$root/src/app", "$root/src/serv", "$root/tests", $env:mormot2ai) +
  ('core', 'lib', 'net', 'crypt', 'app', 'db', 'orm', 'rest', 'soa' | ForEach-Object { "$m/$_" })
$u = $units -join ';'
$out = "$root/bin/$Compiler"
New-Item -ItemType Directory -Force "$out/dcu" | Out-Null
$exe = "$out/" + [IO.Path]::GetFileNameWithoutExtension($Project) + '.exe'
if (Test-Path $exe) { Remove-Item $exe }
if ($Compiler -eq 'fpc') {
  $log = & fpc -MDelphi -Sci -Ci -O2 -g -gl -vew "-Fi$m;$m/core" "-Fu$u" "-Fl$static/i386-win32" "-FU$out/dcu" "-FE$out" "$root/$Project" 2>&1
} else {
  $log = & $Compiler -B -Q -GD "-NSSystem;Winapi;System.Win;Data" "-I$m;$m/core" "-U$u" "-O$static/delphi" "-NU$out/dcu" "-E$out" "$root/$Project" 2>&1
}
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $exe)) {
  $log | Select-String 'Error|Fatal' | Select-Object -First 20 | ForEach-Object { "$_" }
  exit 1
}
$log | Select-String -SimpleMatch 'harness.' | Select-String 'Warning|Hint' | ForEach-Object { "$_" }
if ($NoRun) { exit 0 }
& $exe --noenter
exit $LASTEXITCODE
