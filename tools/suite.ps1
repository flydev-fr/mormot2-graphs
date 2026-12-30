param([int]$Times = 1, [int]$Seconds = 180)
$exe = "$PSScriptRoot\..\bin\fpc\harness.tests.exe"
if (-not (Test-Path $exe)) { "no ${exe}: build it first"; exit 1 }
$bad = 0
for ($i = 1; $i -le $Times; $i++) {
  $out = Join-Path ([IO.Path]::GetTempPath()) ("ht-$PID-$i.txt")
  $p = Start-Process -FilePath $exe -ArgumentList '--noenter' -RedirectStandardOutput $out -NoNewWindow -PassThru
  if (-not $p.WaitForExit($Seconds * 1000)) {
    Stop-Process -Id $p.Id -Force
    "run $i : HUNG after: " + (Get-Content $out -Tail 1)
    $bad++
  } else {
    $p.WaitForExit()
    $text = [IO.File]::ReadAllText($out)
    $passed = $text.Contains('All tests passed successfully') -and $p.ExitCode -eq 0
    if (-not $passed) { $bad++ }
    "run $i : " + $(if ($passed) { 'passed' } else { "NOT PASSED (exit $($p.ExitCode))" }) + ' - ' +
      (Select-String -Path $out -Pattern 'Total assertions failed').Line
    [regex]::Matches($text, '(?s)\n([A-Z][A-Za-z ]+: #\d+.{0,400}?)(?=\n[A-Z][A-Za-z ]+: #\d+|  !  - )') | ForEach-Object { '   ' + ($_.Groups[1].Value -replace '\s+', ' ') }
    if (-not $passed) { ($text -split "`n" | Select-String -Pattern '^\s*!' | Select-Object -First 10).Line }
  }
  Remove-Item $out -ErrorAction SilentlyContinue
}
exit $bad
