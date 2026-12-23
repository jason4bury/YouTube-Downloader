<#
    A stand-in for yt-dlp, for tests only (not in the release). The app runs it when YTD_YTDLP points here.
    It reads made-up videos from YTD_FAKE_DATA\videos.json and answers like yt-dlp does:
      --cookies <file>               a file with EXPIRED in it fails like cookies that have run out
      -J ...list=WL                  the cookies test: signed in with SIGNEDIN in the cookies file, OFFLINE = no internet
      --version                      2099.01.01
      -U                             "yt-dlp is up to date"
      -J ... <link>                  the look-up JSON (a video, a playlist, a channel's Videos tab)
      ... <link> (anything else)     a download: Destination lines, progress lines, [Merger] / [ExtractAudio],
                                     the finished file (a few bytes), --print-to-file and --download-archive
    Links with "private" in them fail like a private video; video id "BrokenVid01" fails part way.
    YTD_FAKE_SLOW=1 makes each download take about 8 seconds (for pause and picture tests).
    The arguments are read from the real command line (Environment.GetCommandLineArgs), so yt-dlp's
    "--" options reach it unchanged.
#>
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
$all = [Environment]::GetCommandLineArgs()
$me = $MyInvocation.MyCommand.Path
$i = [Array]::FindIndex($all, [Predicate[string]] { param($a) $a -eq $me -or $a -like '*Fake-YtDlp.ps1' })
$a = @($all | Select-Object -Skip ($i + 1))

function Get-Opt([string]$Name) { $k = [Array]::IndexOf($a, $Name); if ($k -ge 0 -and $k + 1 -lt $a.Count) { return $a[$k + 1] } return $null }
$data = Get-Content -LiteralPath (Join-Path $env:YTD_FAKE_DATA 'videos.json') -Raw -Encoding UTF8 | ConvertFrom-Json

if ($a -contains '--version') { '2099.01.01'; exit 0 }
if ($a -contains '-U') { 'Latest version: 2099.01.01 from yt-dlp/yt-dlp'; 'yt-dlp is up to date (2099.01.01 from yt-dlp/yt-dlp)'; exit 0 }
$url = $a[-1]

# A cookies file with EXPIRED in it acts like cookies YouTube has stopped taking.
$ck = Get-Opt '--cookies'
if ($ck -and (Test-Path -LiteralPath $ck) -and (Get-Content -LiteralPath $ck -Raw) -match 'EXPIRED') {
    [Console]::Error.WriteLine('WARNING: [youtube] The provided YouTube account cookies are no longer valid. They have likely been rotated in the browser as a security measure.')
    [Console]::Error.WriteLine('ERROR: [youtube] Wk3BirdBox1: Sign in to confirm you''re not a bot.')
    exit 1
}

if ($url -match 'private') {
    [Console]::Error.WriteLine('ERROR: [youtube] Priv4teVid0: Private video. Sign in if you''ve been granted access to this video')
    exit 1
}

function Get-Video([string]$Id) { return $data.videos | Where-Object { $_.id -eq $Id } | Select-Object -First 1 }

if ($a -contains '-J') {
    # The cookies test asks for Watch later: there with SIGNEDIN in the made-up cookies file, OFFLINE fails like no internet.
    if ($url -match 'list=WL') {
        $ckText = if ($ck -and (Test-Path -LiteralPath $ck)) { Get-Content -LiteralPath $ck -Raw } else { '' }
        if ($ckText -match 'OFFLINE') { [Console]::Error.WriteLine('ERROR: [youtube:tab] Unable to download webpage: <urlopen error [Errno 11001] getaddrinfo failed>'); exit 1 }
        if ($ckText -match 'SIGNEDIN') { '{"_type": "playlist", "id": "WL", "title": "Watch later", "entries": []}'; exit 0 }
        [Console]::Error.WriteLine('WARNING: [youtube:tab] YouTube said: The playlist does not exist.')
        [Console]::Error.WriteLine('ERROR: [youtube:tab] WL: YouTube said: The playlist does not exist.')
        exit 1
    }
    $pl = if ($a -contains '--no-playlist' -and $url -match 'v=') { $null } else { $data.playlists | Where-Object { $url -like "*$($_.match)*" } | Select-Object -First 1 }
    if ($pl) {
        $entries = @($pl.ids | ForEach-Object {
            $v = Get-Video $_
            [ordered]@{ _type = 'url'; ie_key = 'Youtube'; id = $v.id; title = $v.title; duration = $v.duration; channel = $v.channel; url = "https://www.youtube.com/watch?v=$($v.id)"; live_status = $v.live_status }
        })
        $o = [ordered]@{ _type = 'playlist'; id = $pl.id; title = $pl.title; channel = $pl.channel; webpage_url = $url; entries = $entries }
        ConvertTo-Json -InputObject $o -Depth 6 -Compress
        exit 0
    }
    $m = [regex]::Match($url, '(?:v=|youtu\.be/|shorts/)([A-Za-z0-9_-]{11})')
    $v = if ($m.Success) { Get-Video $m.Groups[1].Value } else { $null }
    if (-not $v) { [Console]::Error.WriteLine("ERROR: [youtube] $($m.Groups[1].Value): Video unavailable. This video is not available"); exit 1 }
    $formats = @(144, 240, 360, 480, 720, 1080, 1440, 2160 | Where-Object { $_ -le $v.maxheight } | ForEach-Object { [ordered]@{ format_id = "$_"; vcodec = 'avc1'; height = $_ } }) + @([ordered]@{ format_id = '140'; vcodec = 'none'; acodec = 'mp4a' })
    $o = [ordered]@{ _type = 'video'; id = $v.id; title = $v.title; channel = $v.channel; duration = $v.duration; webpage_url = "https://www.youtube.com/watch?v=$($v.id)"
                     formats = $formats; subtitles = $(if ($v.subs) { @{ en = @(@{ ext = 'vtt' }) } } else { @{} }); automatic_captions = @{ en = @(@{ ext = 'vtt' }) }; live_status = $v.live_status }
    ConvertTo-Json -InputObject $o -Depth 6 -Compress
    exit 0
}

# A download
$m = [regex]::Match($url, '(?:v=|youtu\.be/|shorts/)([A-Za-z0-9_-]{11})')
$v = Get-Video $m.Groups[1].Value
if (-not $v) { [Console]::Error.WriteLine("ERROR: [youtube] $($m.Groups[1].Value): Video unavailable"); exit 1 }
"[youtube] Extracting URL: $url"
"[youtube] $($v.id): Downloading webpage"
$archive = Get-Opt '--download-archive'
if ($archive -and (Test-Path -LiteralPath $archive) -and ((Get-Content -LiteralPath $archive) -contains "youtube $($v.id)")) {
    "[download] $($v.title) has already been recorded in the archive"
    exit 0
}
$folder = Get-Opt '-P'; $pattern = Get-Opt '-o'
$audio = $a -contains '-x'
$ext = if ($audio) { 'mp3' } else { 'mp4' }
$safe = ($v.title -replace '[\\/:*?"<>|]', ' -' -replace '\s+', ' ').Trim()   # yt-dlp also makes names safe for Windows
$name = $pattern.Replace('%(title)s', $safe).Replace('%(id)s', $v.id).Replace('%(channel)s', $v.channel).Replace('%(ext)s', $ext)
$final = Join-Path $folder $name
$dir = Split-Path -Parent $final
if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
$base = [IO.Path]::Combine($dir, [IO.Path]::GetFileNameWithoutExtension($final))
$parts = if ($audio) { @("$base.webm") } else { @("$base.f137.mp4", "$base.f140.m4a") }
$steps = if ($env:YTD_FAKE_SLOW) { 20 } else { 6 }
$wait = if ($env:YTD_FAKE_SLOW) { 200 } else { 60 }
"[info] $($v.id): Downloading 1 format(s): $(if ($audio) { '251' } else { '137+140' })"
foreach ($p in $parts) {
    "[download] Destination: $p"
    $total = if ($p -like '*.m4a' -or $p -like '*.webm') { 3400000 } else { 41000000 }
    [IO.File]::WriteAllText("$p.part", 'part')
    for ($s = 1; $s -le $steps; $s++) {
        Start-Sleep -Milliseconds $wait
        $got = [int64]($total * $s / $steps)
        if ($v.id -eq 'BrokenVid01' -and $s -gt 2) {
            [Console]::Error.WriteLine("ERROR: unable to download video data: <urlopen error [Errno 11001] getaddrinfo failed>")
            exit 1
        }
        "YTDL|downloading|$got|$total|NA|2516582.4|$([int](($steps - $s) * $wait / 1000))"
    }
    "YTDL|finished|$total|$total|NA|2516582.4|NA"
    Move-Item -LiteralPath "$p.part" -Destination $p -Force
}
if ($audio) {
    "[ExtractAudio] Destination: $final"
    Remove-Item -LiteralPath $parts[0] -Force
} else {
    "[Merger] Merging formats into ""$final"""
    foreach ($p in $parts) { "Deleting original file $p (pass -k to keep)"; Remove-Item -LiteralPath $p -Force }
}
[IO.File]::WriteAllText($final, "made-up $ext for $($v.title)")
if ($a -contains '--write-subs') { [IO.File]::WriteAllText("$base.en.srt", "1`r`n00:00:01,000 --> 00:00:02,000`r`nHello`r`n") }
if ($a -contains '--embed-subs') { "[EmbedSubtitle] Embedding subtitles in ""$final""" }
"[Metadata] Adding metadata to ""$final"""
if ($a -contains '--embed-thumbnail') { "[EmbedThumbnail] mutagen: Adding thumbnail to ""$final""" }
$pf = Get-Opt '--print-to-file'
if ($pf) { $k = [Array]::IndexOf($a, '--print-to-file'); $file = $a[$k + 2]; [IO.File]::AppendAllText($file, "$final`n", (New-Object Text.UTF8Encoding($false))) }
if ($archive) { [IO.File]::AppendAllText($archive, "youtube $($v.id)`n") }
exit 0
