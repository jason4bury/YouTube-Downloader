<#
    Engine tests for YouTube Downloader: no window, no internet, made-up data only.
    Run:  powershell -NoProfile -ExecutionPolicy Bypass -File tools\Test-Engine.ps1
#>
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$src = Join-Path (Split-Path -Parent $here) 'src\YouTube-Downloader.ps1'
$root = Join-Path ([IO.Path]::GetTempPath()) ('YtdEngine-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
New-Item -ItemType Directory -Path $root | Out-Null
& (Join-Path $here 'New-TestData.ps1') -Root $root | Out-Null

$env:YTD_DATA_DIR = Join-Path $root 'Data'
$env:YTD_NO_SHOW = '1'
$env:YTD_YTDLP = Join-Path $here 'Fake-YtDlp.ps1'
$env:YTD_FAKE_DATA = $root
$env:YTD_FFMPEG = ''
$env:YTD_DENO = ''
$env:USERPROFILE_TEST = $root

$script:Fails = 0
$script:Count = 0
function Test-That([string]$Name, [bool]$Ok, [string]$Got = '') {
    $script:Count++
    if ($Ok) { Write-Output "  PASS: $Name" } else { $script:Fails++; Write-Output "  FAIL: $Name  (got: $Got)" }
}

Write-Output 'YouTube Downloader engine tests'
. $src

# --- Links ---
$cases = [ordered]@{
    'https://www.youtube.com/watch?v=Wk3BirdBox1'                    = 'https://www.youtube.com/watch?v=Wk3BirdBox1'
    'www.youtube.com/watch?v=Wk3BirdBox1'                            = 'https://www.youtube.com/watch?v=Wk3BirdBox1'
    'Wk3BirdBox1'                                                    = 'https://www.youtube.com/watch?v=Wk3BirdBox1'
    'Look at this: https://youtu.be/Wk3BirdBox1 it''s good'          = 'https://youtu.be/Wk3BirdBox1'
    'https://www.youtube.com/@LittleGarden'                          = 'https://www.youtube.com/@LittleGarden/videos'
    'https://www.youtube.com/@LittleGarden/'                         = 'https://www.youtube.com/@LittleGarden/videos'
    'https://www.youtube.com/@LittleGarden/videos'                   = 'https://www.youtube.com/@LittleGarden/videos'
    '  '                                                             = ''
}
foreach ($k in $cases.Keys) { $g = Get-CleanUrl $k; Test-That "Clean link: '$k'" ($g -eq $cases[$k]) $g }
Test-That 'Playlist id from a watch link' ((Get-ListId 'https://www.youtube.com/watch?v=Kt1Bread001&list=PLbread123') -eq 'PLbread123')
Test-That 'Mix lists are not playlists' ((Get-ListId 'https://www.youtube.com/watch?v=Kt1Bread001&list=RDKt1Bread001') -eq '')
Test-That 'Safe folder name' ((Get-SafeName 'Bread: "the" basics?/ ') -eq 'Bread_ _the_ basics__') (Get-SafeName 'Bread: "the" basics?/ ')
Test-That 'Empty folder name' ((Get-SafeName '...') -eq 'Playlist')

# --- Quoting for yt-dlp ---
Test-That 'Quote plain' ([YtCore.Runner]::Quote('abc') -eq 'abc')
Test-That 'Quote spaces' ([YtCore.Runner]::Quote('a b') -eq '"a b"')
Test-That 'Quote trailing backslash' ([YtCore.Runner]::Quote('C:\My Folder\') -eq '"C:\My Folder\\"') ([YtCore.Runner]::Quote('C:\My Folder\'))
Test-That 'Quote inner quote' ([YtCore.Runner]::Quote('say "hi"') -eq '"say \"hi\""') ([YtCore.Runner]::Quote('say "hi"'))
Test-That 'Quote empty' ([YtCore.Runner]::Quote('') -eq '""')

# --- What yt-dlp is told ---
$item = New-Object YtCore.Item
$item.Id = 'Wk3BirdBox1'; $item.Url = 'https://www.youtube.com/watch?v=Wk3BirdBox1'; $item.Title = 'Bird box'
$script:Settings.Kind = 'Video'; $script:Settings.VideoQuality = '1080'; $script:Settings.Subtitles = 'True'; $script:Settings.KeepThumb = 'True'
$script:Settings.SubsMode = 'Embed'; $script:Settings.AutoSubs = 'False'; $script:Settings.CookiesFile = ''
$j = New-Job -Item $item
$a = Get-JobArgs $j
$line = $a -join ' '
Test-That 'Video: 1080p sort' ($line -match '-S res:1080,ext:mp4:m4a') $line
Test-That 'Video: merged to MP4' ($line -match '--merge-output-format mp4')
Test-That 'Video: subtitles embedded' ($line -match '--write-subs' -and $line -match '--embed-subs' -and $line -notmatch '--write-auto-subs')
Test-That 'Video: cover picture' ($line -match '--embed-thumbnail')
Test-That 'Video: archive used' ($line -match '--download-archive')
Test-That 'Video: one video only, link last' ($a[-2] -eq '--no-playlist' -and $a[-1] -eq $item.Url)
Test-That 'No cookies by default' ($line -notmatch 'cookies')
$script:Settings.SubsMode = 'File'; $script:Settings.AutoSubs = 'True'; $script:Settings.VideoQuality = 'Best'
$line = (Get-JobArgs (New-Job -Item $item)) -join ' '
Test-That 'Video: Best quality' ($line -match '-S res,ext:mp4:m4a') $line
Test-That 'Video: subtitles as file, auto subs on' ($line -notmatch '--embed-subs' -and $line -match '--write-auto-subs')
$script:Settings.Kind = 'Audio'; $script:Settings.AudioQuality = '192'; $script:Settings.KeepThumb = 'False'
$line = (Get-JobArgs (New-Job -Item $item -Again)) -join ' '
Test-That 'Audio: MP3 192K' ($line -match '-x --audio-format mp3 --audio-quality 192K') $line
Test-That 'Audio: no subtitles or picture' ($line -notmatch 'subs' -and $line -notmatch 'thumbnail')
Test-That 'Download again: overwrite, no archive' ($line -match '--force-overwrites' -and $line -notmatch '--download-archive')
$script:Settings['CookiesBrowser'] = 'firefox'   # an old setting from before: must be ignored
$line = (Get-JobArgs (New-Job -Item $item)) -join ' '
Test-That 'Old browser setting ignored: no browser sign-in' ($line -notmatch 'cookies') $line
$script:Settings.Remove('CookiesBrowser')
$item.Playlist = 'Simple bread at home'; $script:Settings.PlaylistFolder = 'True'
Test-That 'Playlist subfolder' ((New-Job -Item $item).Folder -like '*\Simple bread at home')
$script:Settings.PlaylistFolder = 'False'
Test-That 'No playlist subfolder when off' ((New-Job -Item $item).Folder -notlike '*\Simple bread at home')

# --- Reading yt-dlp's answers ---
$fake = $env:YTD_YTDLP
function Invoke-Fake([string[]]$A) { $ErrorActionPreference = 'Continue'; @(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $fake @A 2>&1 | ForEach-Object { "$_" }) }
$thumbs = Join-Path $root 'Thumbs'; New-Item -ItemType Directory -Path $thumbs -Force | Out-Null
$look = [YtCore.Info]::Parse((Invoke-Fake @('-J', '--flat-playlist', 'https://www.youtube.com/watch?v=Wk3BirdBox1')), $thumbs)
Test-That 'Video look-up' ($look.Kind -eq 'video' -and $look.Items.Count -eq 1 -and $look.MaxHeight -eq 2160 -and $look.Seconds -eq 754) "$($look.Kind) $($look.Items.Count) $($look.MaxHeight)"
$look = [YtCore.Info]::Parse((Invoke-Fake @('-J', '--flat-playlist', 'https://www.youtube.com/playlist?list=PLbread')), $thumbs)
Test-That 'Playlist look-up: 8 videos' ($look.Kind -eq 'playlist' -and $look.Items.Count -eq 8) "$($look.Kind) $($look.Items.Count)"
Test-That 'Playlist: private one marked' (@($look.Items | Where-Object Unavailable).Count -eq 1)
$look = [YtCore.Info]::Parse((Invoke-Fake @('-J', '--flat-playlist', 'https://www.youtube.com/@LittleGarden/videos')), $thumbs)
Test-That 'Channel look-up: 3 videos' ($look.Items.Count -eq 3) "$($look.Items.Count)"
$lines = Invoke-Fake @('-J', 'https://www.youtube.com/watch?v=Priv4teVid0&private=1')
Test-That 'Private video in plain words' ([YtCore.Explain]::FromLines($lines) -like 'This video is private*') ([YtCore.Explain]::FromLines($lines))
Test-That 'Nothing found message' ([YtCore.Explain]::FromLines(@('hello')) -like '*didn''t find anything*')
$probs = [ordered]@{
    'ERROR: [youtube] abcdefghijk: Sign in to confirm your age'              = 'age-restricted'
    'ERROR: unable to download video data: HTTP Error 403: Forbidden'       = 'needs updating'
    'ERROR: HTTP Error 429: Too Many Requests'                              = 'too many'
    'ERROR: Postprocessing: ffmpeg not found. Please install'               = 'FFmpeg is needed'
    'ERROR: [youtube] abcdefghijk: Video unavailable'                       = 'isn''t available'
    'ERROR: [Errno 28] No space left on device'                             = 'drive is full'
    'ERROR: Sign in to confirm you''re not a bot'                           = 'not a robot'
}
foreach ($k in $probs.Keys) { $g = [YtCore.Explain]::Problem($k); Test-That "Plain words: $($probs[$k])" ($g -like "*$($probs[$k])*") $g }

# --- Progress lines ---
$j = New-Object YtCore.Job; $j.Kind = 'Video'
$j.Read('[download] Destination: C:\x\Bird.f137.mp4')
$j.Read('YTDL|downloading|5000000|10000000|NA|1000000|5')
Test-That 'Progress: half the picture' ([int]$j.Percent -eq 42 -and $j.State -eq 'Downloading') "$($j.Percent) $($j.State)"
Test-That 'Progress: speed and time left' ($j.Detail -match '/s' -and $j.Detail -match 'MB of') $j.Detail
$j.Read('[download] Destination: C:\x\Bird.f140.m4a')
$j.Read('YTDL|finished|1000|1000|NA|NA|NA')
Test-That 'Progress: sound done = 100' ([int]$j.Percent -eq 100) "$($j.Percent)"
$j.Read('[Merger] Merging formats into "C:\x\Bird.mp4"')
Test-That 'Merger gives the final file' ($j.File -eq 'C:\x\Bird.mp4' -and $j.State -eq 'Finishing') $j.File
$j.Read('ERROR: unable to download video data: <urlopen error [Errno 11001] getaddrinfo failed>')
Test-That 'Error kept in plain words' ($j.LastProblem -like 'The internet connection*') $j.LastProblem
$a2 = New-Object YtCore.Job; $a2.Kind = 'Audio'
$a2.Read('[ExtractAudio] Destination: C:\x\Bird.mp3')
Test-That 'MP3 file noted' ($a2.File -eq 'C:\x\Bird.mp3')
$a2.Read('[download] Wk3BirdBox1: Bird has already been recorded in the archive')
Test-That 'Already downloaded noticed' $a2.AlreadyGot

# --- Archive and versions ---
$arc = Join-Path $root 'archive.txt'
[YtCore.Archive]::Load($arc)
Test-That 'Archive empty at first' (-not [YtCore.Archive]::Has('Wk3BirdBox1'))
Set-Content -LiteralPath $arc -Value @('youtube Kt1Bread001', 'youtube Wk3BirdBox1')   # yt-dlp writes these lines
[YtCore.Archive]::Load($arc)
Test-That 'Archive read like yt-dlp writes it' ([YtCore.Archive]::Has('Wk3BirdBox1') -and [YtCore.Archive]::Count -eq 2)
[YtCore.Archive]::Forget($arc, 'Wk3BirdBox1')
Test-That 'Forget takes only that line out' ((@(Get-Content $arc) -join ';') -eq 'youtube Kt1Bread001') ((Get-Content $arc) -join ';')
[YtCore.Archive]::Load($arc)
Test-That 'Archive forgets' (-not [YtCore.Archive]::Has('Wk3BirdBox1'))
Test-That 'Newer version seen' ([YtCore.Version]::Newer('2025.12.08', '2025.11.12'))
Test-That 'Same version not newer' (-not [YtCore.Version]::Newer('2025.11.12', '2025.11.12'))
Test-That 'Nightly build counts' ([YtCore.Version]::Newer('2025.11.12.1', '2025.11.12'))
Test-That 'Unknown version never nags' (-not [YtCore.Version]::Newer('2025.12.08', ''))

# --- Other kinds of YouTube link ---
$links = [ordered]@{
    'https://www.youtube.com/shorts/Wk3BirdBox1'                 = 'https://www.youtube.com/shorts/Wk3BirdBox1'
    'youtube.com/shorts/Wk3BirdBox1?feature=share'               = 'https://youtube.com/shorts/Wk3BirdBox1?feature=share'
    'm.youtube.com/watch?v=Wk3BirdBox1'                          = 'https://m.youtube.com/watch?v=Wk3BirdBox1'
    'https://music.youtube.com/watch?v=Wk3BirdBox1&feature=share' = 'https://music.youtube.com/watch?v=Wk3BirdBox1&feature=share'
    'https://youtu.be/Wk3BirdBox1?si=AbC123'                     = 'https://youtu.be/Wk3BirdBox1?si=AbC123'
    'https://m.youtube.com/@LittleGarden'                        = 'https://m.youtube.com/@LittleGarden/videos'
}
foreach ($k in $links.Keys) {
    $g = Get-CleanUrl $k
    Test-That "Link accepted: '$k'" ($g -eq $links[$k]) $g
    $look = [YtCore.Info]::Parse((Invoke-Fake @('-J', '--flat-playlist', '--no-playlist', $g)), $thumbs)
    $want = if ($k -like '*@LittleGarden*') { 3 } else { 1 }
    Test-That "Looked up: '$k'" ($look.Items.Count -eq $want -and -not $look.Error) "$($look.Kind) $($look.Items.Count) $($look.Error)"
}
$item.Url = 'https://www.youtube.com/shorts/Wk3BirdBox1'; $item.Playlist = ''
$script:Settings.Kind = 'Video'; $script:Settings.VideoQuality = '1080'
$dlDir = Join-Path $root 'ShortsDl'; New-Item -ItemType Directory -Path $dlDir | Out-Null
$j = New-Job -Item $item; $j.Folder = $dlDir; $j.PrintFile = Join-Path $dlDir 'done.txt'
$null = Invoke-Fake (Get-JobArgs $j)
Test-That 'A Shorts link downloads' (@(Get-ChildItem $dlDir -Filter *.mp4).Count -eq 1) ((Get-ChildItem $dlDir | ForEach-Object Name) -join ';')
$item.Url = 'https://www.youtube.com/watch?v=Wk3BirdBox1'

# --- Signing in with a cookies file (made-up cookies only) ---
$ckDir = Join-Path $root 'Private'; New-Item -ItemType Directory -Path $ckDir | Out-Null
$good = Join-Path $ckDir 'my cookies.txt'
Set-Content -LiteralPath $good -Encoding ASCII -Value @(
    '# Netscape HTTP Cookie File', '# made up for tests', '',
    ".youtube.com`tTRUE`t/`tTRUE`t1900000000`tPREF`tmade-up-value",
    "#HttpOnly_.youtube.com`tTRUE`t/`tTRUE`t1900000000`tLOGIN_INFO`tnot-a-real-sign-in")
$noYt = Join-Path $ckDir 'other.txt'
Set-Content -LiteralPath $noYt -Encoding ASCII -Value @('# Netscape HTTP Cookie File', ".example.com`tTRUE`t/`tFALSE`t1900000000`tid`tmade-up")
$notCk = Join-Path $ckDir 'notes.txt'
Set-Content -LiteralPath $notCk -Value 'Just some notes, not cookies.'
Test-That 'Good cookies.txt passes the check' ((Test-CookiesFile $good) -eq '') (Test-CookiesFile $good)
Test-That 'Cookies with no YouTube ones: said so' ((Test-CookiesFile $noYt) -like '*no YouTube cookies*') (Test-CookiesFile $noYt)
Test-That 'Not a cookies file: said so' ((Test-CookiesFile $notCk) -like '*Netscape format*') (Test-CookiesFile $notCk)
$script:Settings.CookiesFile = $good
$a = Get-JobArgs (New-Job -Item $item)
$k = [Array]::IndexOf($a, '--cookies')
Test-That 'Cookies file passed as --cookies <path>' ($k -ge 0 -and $a[$k + 1] -eq $good) ($a -join ' ')
Test-That 'Only --cookies, never the browser' ((Get-JobArgs (New-Job -Item $item)) -notcontains '--cookies-from-browser')
Test-That 'Cookie file there: no problem' ((Get-CookieProblem) -eq '')
$script:Settings.CookiesFile = Join-Path $ckDir 'gone.txt'
Test-That 'Cookie file gone: plain words' ((Get-CookieProblem) -like '*isn''t there any more*') (Get-CookieProblem)
$script:Settings.CookiesFile = ''
Test-That 'Off: no cookies at all' (@(Get-CookieArgs).Count -eq 0)
$expired = Join-Path $ckDir 'expired.txt'
Set-Content -LiteralPath $expired -Encoding ASCII -Value @('# Netscape HTTP Cookie File', '# EXPIRED (made up)', ".youtube.com`tTRUE`t/`tTRUE`t1900000000`tPREF`tmade-up")
$lines = Invoke-Fake @('-J', '--cookies', $expired, 'https://www.youtube.com/watch?v=Wk3BirdBox1')
Test-That 'Look-up with run-out cookies: plain words' ([YtCore.Explain]::FromLines($lines) -like '*has run out*') ([YtCore.Explain]::FromLines($lines))
$j = New-Object YtCore.Job
foreach ($l in $lines) { $j.Read($l) }
Test-That 'Download with run-out cookies: plain words' ($j.LastProblem -like '*has run out*') $j.LastProblem
Test-That 'Not a Netscape file (yt-dlp says): plain words' ([YtCore.Explain]::Problem('ERROR: ''C:\x\c.txt'' does not look like a Netscape format cookies file') -like '*Netscape format*')

# --- Test cookies (made-up cookies only) ---
$future = '1900000000'; $past = '1000000000'
function New-TestCookies([string]$Name, [string[]]$Rows, [string]$Note = '') {
    $p = Join-Path $ckDir $Name
    Set-Content -LiteralPath $p -Encoding ASCII -Value (@('# Netscape HTTP Cookie File', "# made up for tests $Note") + $Rows)
    return $p
}
$signedIn = New-TestCookies 'signed-in.txt' @(".youtube.com`tTRUE`t/`tTRUE`t$future`tPREF`tmade-up", "#HttpOnly_.youtube.com`tTRUE`t/`tTRUE`t$future`tLOGIN_INFO`tmade-up", ".youtube.com`tTRUE`t/`tTRUE`t$future`t__Secure-3PSID`tmade-up") 'SIGNEDIN'
$signedOut = New-TestCookies 'signed-out.txt' @(".youtube.com`tTRUE`t/`tTRUE`t$future`tPREF`tmade-up", ".youtube.com`tTRUE`t/`tTRUE`t$future`tVISITOR_INFO1_LIVE`tmade-up")
$oldIn = New-TestCookies 'old-sign-in.txt' @(".youtube.com`tTRUE`t/`tTRUE`t$future`tPREF`tmade-up", ".youtube.com`tTRUE`t/`tTRUE`t$past`tSID`tmade-up", "#HttpOnly_.youtube.com`tTRUE`t/`tTRUE`t$past`tLOGIN_INFO`tmade-up")
$refused = New-TestCookies 'refused.txt' @(".youtube.com`tTRUE`t/`tTRUE`t$future`tSID`tmade-up")
$offline = New-TestCookies 'offline.txt' @(".youtube.com`tTRUE`t/`tTRUE`t$future`tSID`tmade-up") 'OFFLINE'
$ranOut = New-TestCookies 'ran-out.txt' @(".youtube.com`tTRUE`t/`tTRUE`t$future`tSID`tmade-up") 'EXPIRED'
$r = Test-CookiesSignIn $signedIn; Test-That 'Look inside: sign-in cookies there and in date' $r.Ok $r.Text
$r = Test-CookiesSignIn $signedOut; Test-That 'Look inside: no sign-in cookies = signed out' (-not $r.Ok -and $r.Text -like 'Signed out: this file has YouTube cookies but no sign-in*') $r.Text
$r = Test-CookiesSignIn $oldIn; Test-That 'Look inside: sign-in out of date = expired' (-not $r.Ok -and $r.Text -like '*has expired*') $r.Text
$r = Test-CookiesSignIn $notCk; Test-That 'Look inside: not a cookies file' (-not $r.Ok -and $r.Text -like '*Netscape format*') $r.Text
function Test-AskYouTube([string]$Path) {
    $l = @(Invoke-Fake @('--no-update', '--color', 'never', '--flat-playlist', '--playlist-items', '1', '-J', '--cookies', $Path, $script:SignInCheckUrl))
    return Get-CookieTestResult -Lines $l -ExitCode $LASTEXITCODE -StartError ''
}
$r = Test-AskYouTube $signedIn; Test-That 'Ask YouTube: signed in OK' ($r.State -eq 'Ok' -and $r.Text -eq 'Signed in OK: this cookies file works.') "$($r.State) $($r.Text)"
$r = Test-AskYouTube $refused; Test-That 'Ask YouTube: not accepted = signed out' ($r.State -eq 'Out' -and $r.Text -like '*Get cookies.txt LOCALLY*') "$($r.State) $($r.Text)"
$r = Test-AskYouTube $ranOut; Test-That 'Ask YouTube: run out = signed out' ($r.State -eq 'Out' -and $r.Text -like '*has run out*') "$($r.State) $($r.Text)"
$r = Test-AskYouTube $offline; Test-That 'Ask YouTube: no internet = couldn''t check' ($r.State -eq 'Unknown' -and $r.Text -like '*couldn''t be reached*') "$($r.State) $($r.Text)"
$r = Get-CookieTestResult -Lines @() -ExitCode -1 -StartError '' -TimedOut; Test-That 'Ask YouTube: too slow = couldn''t check' ($r.State -eq 'Unknown' -and $r.Text -like '*too long*') $r.Text
$r = Get-CookieTestResult -Lines @('ERROR: something odd') -ExitCode 1 -StartError ''; Test-That 'Ask YouTube: other trouble = couldn''t check' ($r.State -eq 'Unknown' -and $r.Text -like '*yt-dlp had a problem*') $r.Text
$r = Get-CookieTestResult -Lines @() -ExitCode -1 -StartError 'file not found'; Test-That 'Ask YouTube: yt-dlp missing = couldn''t check' ($r.State -eq 'Unknown') $r.Text
Test-That 'Sign-in check asks for Watch later' ($script:SignInCheckUrl -eq 'https://www.youtube.com/playlist?list=WL')
$logText = Get-Content -LiteralPath (Join-Path $script:DataDir 'YouTube Downloader.log') -Raw -ErrorAction SilentlyContinue
Test-That 'Nothing from a cookies file in the log' (-not $logText -or $logText -notmatch 'made-up|LOGIN_INFO|__Secure') ''

# --- No browser sign-in left, and the add-on links ---
$code = Get-Content -LiteralPath (Join-Path (Split-Path -Parent $here) 'src\YouTube-Downloader.ps1') -Raw
Test-That 'No cookies-from-browser anywhere in the app' ($code -notmatch 'cookies-from-browser|CookiesBrowser|SetBrowser')
Test-That 'Get cookies.txt LOCALLY: store links' ($script:CookiesAddonChrome -like 'https://chrome.google.com/webstore/detail/get-cookiestxt-locally/*' -and $script:CookiesAddonFirefox -eq 'https://addons.mozilla.org/firefox/addon/get-cookies-txt-locally/')
$keep = Get-Content -LiteralPath $script:SettingsPath -Raw -ErrorAction SilentlyContinue
'{ "CookiesBrowser": "chrome", "CookiesFile": "", "Kind": "Audio" }' | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8
$old = Get-AppSetting
Test-That 'Settings file from before: browser key dropped, rest kept' (-not $old.Contains('CookiesBrowser') -and $old.Kind -eq 'Audio') (($old.Keys) -join ',')
if ($keep) { Set-Content -LiteralPath $script:SettingsPath -Value $keep -Encoding UTF8 } else { Remove-Item -LiteralPath $script:SettingsPath -ErrorAction SilentlyContinue }

# --- No cookies file ever goes in the repo or a release ---
$src = Split-Path -Parent $here
$ignored = @(git -C $src check-ignore 'cookies.txt' 'my-cookies.txt' 'youtube.cookies' 2>$null)
Test-That '.gitignore keeps cookies files out' ($ignored.Count -eq 3) ($ignored -join ';')
$tracked = @(git -C $src ls-files 2>$null | Where-Object { $_ -match 'cookie' -and $_ -notmatch '^tools/' })
Test-That 'No cookies file tracked by git' ($tracked.Count -eq 0) ($tracked -join ';')
$zip = Get-ChildItem (Join-Path (Split-Path -Parent $src) 'Builds') -Filter '*.zip' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1
if ($zip) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $z = [IO.Compression.ZipFile]::OpenRead($zip.FullName)
    try { $bad = @($z.Entries | Where-Object { $_.Name -match 'cookie' }) } finally { $z.Dispose() }
    Test-That "No cookies file in $($zip.Name)" ($bad.Count -eq 0) (($bad | ForEach-Object FullName) -join ';')
}

# --- Sizes and times ---
Test-That 'Length h:mm:ss' ([YtCore.Format]::Length(3725) -eq '1:02:05') ([YtCore.Format]::Length(3725))
Test-That 'Length m:ss' ([YtCore.Format]::Length(754) -eq '12:34') ([YtCore.Format]::Length(754))

Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
Write-Output ("  DONE: {0} of {1} passed" -f ($script:Count - $script:Fails), $script:Count)
if ($script:Fails) { exit 1 }
