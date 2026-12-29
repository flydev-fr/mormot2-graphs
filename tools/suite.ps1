param([int]$Times = 1, [int]$Seconds = 90)
$exe = "$PSScriptRoot\..\bin\fpc\harness.tests.exe"
for ($i = 1; $i -le $Times; $i++) {
  $out = "$env:TEMP\ht$i.txt"
  $p = Start-Process -FilePath $exe -ArgumentList '--noenter' -RedirectStandardOutput $out -NoNewWindow -PassThru
  if (-not $p.WaitForExit($Seconds * 1000)) {
    Stop-Process -Id $p.Id -Force
    "run $i : HUNG after: " + (Get-Content $out -Tail 1)
  } else {
    "run $i : " + (Select-String -Path $out -Pattern 'Total assertions failed').Line
    $text = [IO.File]::ReadAllText($out)
    [regex]::Matches($text, '(?s)\n([A-Z][A-Za-z ]+: #\d+.{0,400}?)(?=\n[A-Z][A-Za-z ]+: #\d+|  !  - )') | ForEach-Object { '   ' + ($_.Groups[1].Value -replace '\s+', ' ') }
  }
}
