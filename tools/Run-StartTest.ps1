<#
    Starts YouTube Downloader with tools\Test-Start.ps1 on made-up videos and a stand-in yt-dlp
    (tools\Fake-YtDlp.ps1), once in the light look and once in the dark, and prints the TEST lines from its log.
    Nothing is downloaded from the internet and nothing of yours is touched: the data folder, the
    downloads folder and the pictures are all in a new %TEMP% folder.
    -Pictures copies the pictures to docs\screenshots (and -CopyTo, such as E:\Downloads).
    Not in the release.
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'A console test: coloured pass and fail lines')]
param([switch]$Pictures, [string]$CopyTo = '', [switch]$Keep, [string[]]$Looks = @('Light', 'Dark'))
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$app = Join-Path (Split-Path -Parent $here) 'src\YouTube-Downloader.ps1'
$failed = 0
foreach ($look in $Looks) {
    $root = Join-Path (Join-Path $env:LOCALAPPDATA 'Temp') ("YtdStart-$look-" + [guid]::NewGuid().ToString('N').Substring(0, 6))
    $fake = Join-Path $root 'Fake'; $data = Join-Path $root 'Data'; $saves = Join-Path $root 'Downloads\YouTube'
    New-Item -ItemType Directory -Path $fake, $data, $saves | Out-Null
    & (Join-Path $here 'New-TestData.ps1') -Root $fake | Out-Null
    $ff = Join-Path $root 'ffmpeg.exe'; [IO.File]::WriteAllText($ff, 'stand-in')
    [ordered]@{ SaveFolder = $saves; Look = $look } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $data 'settings.json') -Encoding UTF8
    $env:YTD_DATA_DIR = $data; $env:YTD_SELFTEST = Join-Path $here 'Test-Start.ps1'; $env:YTD_LOOK = $look; $env:YTD_AUTO_ANSWER = 'yes'
    $env:YTD_YTDLP = Join-Path $here 'Fake-YtDlp.ps1'; $env:YTD_FFMPEG = $ff; $env:YTD_DENO = 'none'; $env:YTD_THUMBS = $fake; $env:YTD_FAKE_DATA = $fake
    $env:YTD_RELEASES = (New-Object Uri (Join-Path $fake 'release.json')).AbsoluteUri
    $env:YTD_TEST_SHOWPATH = $(if ($Pictures) { 'C:\Users\Sam\Downloads\YouTube' } else { '' })
    Write-Host "YouTube Downloader start test ($look)" -ForegroundColor Cyan
    $p = Start-Process powershell.exe -ArgumentList '-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', "`"$app`"" -PassThru
    if (-not $p.WaitForExit(300000)) { Stop-Process -Id $p.Id -Force; Write-Host '  FAIL  It did not finish in 5 minutes' -ForegroundColor Red; $failed++ }
    $log = Join-Path $data 'YouTube Downloader.log'
    $lines = if (Test-Path -LiteralPath $log) { @(Get-Content -LiteralPath $log -Encoding UTF8 | Where-Object { $_ -match '  TEST (PASS|FAIL|DONE)' }) } else { @() }
    foreach ($l in $lines) {
        $t = ($l -split '  TEST ', 2)[1]
        Write-Host "  $t" -ForegroundColor $(if ($t -like 'FAIL*') { 'Red' } elseif ($t -like 'DONE*') { 'Cyan' } else { 'Green' })
    }
    $done = $lines | Where-Object { $_ -match 'TEST DONE: (\d+) failed' } | Select-Object -Last 1
    if (-not $done) { Write-Host '  FAIL  The test did not reach its end' -ForegroundColor Red; $failed++; if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Tail 15 } }
    elseif ($done -match 'DONE: (\d+)') { $failed += [int]$Matches[1] }
    $errors = if (Test-Path -LiteralPath $log) { @(Get-Content -LiteralPath $log -Encoding UTF8 | Where-Object { $_ -match '  (Error|Tick):' }) } else { @() }
    foreach ($e in $errors) { Write-Host "  LOG  $e" -ForegroundColor Yellow }
    if ($Pictures) {
        $shots = Join-Path (Split-Path -Parent $here) 'docs\screenshots'
        $low = $look.ToLower()
        foreach ($n in 'main', 'video', 'history', 'settings', 'settings-cookies', 'help', 'about') {
            $src = Join-Path $data "shot-$n.png"
            if (-not (Test-Path -LiteralPath $src)) { continue }
            $name = if ($n -eq 'main') { "main-window-$low.png" } else { "$n-$low.png" }
            Copy-Item -LiteralPath $src -Destination (Join-Path $shots $name) -Force
            if ($CopyTo) { Copy-Item -LiteralPath $src -Destination (Join-Path $CopyTo "YouTube-Downloader-$name") -Force }
        }
    }
    if ($Keep) { Write-Host "  (kept: $root)" } else { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
}
foreach ($v in 'YTD_DATA_DIR', 'YTD_SELFTEST', 'YTD_LOOK', 'YTD_AUTO_ANSWER', 'YTD_YTDLP', 'YTD_FFMPEG', 'YTD_DENO', 'YTD_THUMBS', 'YTD_FAKE_DATA', 'YTD_RELEASES', 'YTD_TEST_SHOWPATH', 'YTD_FAKE_SLOW') { Remove-Item "Env:$v" -ErrorAction SilentlyContinue }
Write-Host $(if ($failed) { "$failed failed" } else { 'All passed' }) -ForegroundColor $(if ($failed) { 'Red' } else { 'Green' })
exit $failed
