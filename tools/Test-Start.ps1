<#
    Start test (not in the release). Run it with tools\Run-StartTest.ps1, which makes made-up videos, a stand-in
    yt-dlp (tools\Fake-YtDlp.ps1) and a data folder. Dot-sourced by the app just before its window shows
    (YTD_SELFTEST). It works the app through its own buttons: looks up a video, a playlist, a channel and a
    private video, downloads, pauses, resumes, moves, cancels, downloads again, a failed download, History,
    every window (saving pictures of them to the data folder), and the saved queue. TEST lines go to the log.
#>
$script:TestStep = 0
$script:TestFails = 0
$script:TestWaitFor = $null
$script:TestWaitTicks = 0
$script:TestInDialog = $false
$script:TestShowPath = $env:YTD_TEST_SHOWPATH

function Save-TestShot([string]$Name, $Visual = $script:Window) {
    if ($Visual -is [Windows.Window]) { $Visual = [Windows.Media.VisualTreeHelper]::GetChild($Visual, 0) }
    $Visual.UpdateLayout()
    $w = [int]$Visual.ActualWidth; $h = [int]$Visual.ActualHeight
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap ($w * 2), ($h * 2), 192, 192, ([Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($Visual)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create((Join-Path $script:DataDir $Name)); $enc.Save($fs); $fs.Close()
    Write-AppLog "TEST picture saved: $Name"
}
function Test-Check([string]$What, [bool]$Ok, [string]$Detail = '') {
    $script:TestFails += [int](-not $Ok)
    Write-AppLog ("TEST {0}: {1}{2}" -f $(if ($Ok) { 'PASS' } else { 'FAIL' }), $What, $(if ($Detail) { " ($Detail)" } else { '' }))
}
function Wait-Test([scriptblock]$Until) { $script:TestWaitFor = $Until; $script:TestWaitTicks = 0 }
function Hide-TestPath {
    <# Pictures for the README: a plain folder name, not this PC's temp folder. #>
    if (-not $script:TestShowPath) { return }
    $real = Get-SaveFolder
    $ui = $script:UI
    $ui.TxtSaveTo.Text = $ui.TxtSaveTo.Text.Replace($real, $script:TestShowPath)
    $ui.TxtSummary.Text = $ui.TxtSummary.Text.Replace($real, $script:TestShowPath)
}
function Show-TestDialog([scriptblock]$Open, [string]$Name) {
    <# Opens a dialog, saves a picture of it a moment later and closes it. #>
    $script:TestShotName = $Name
    $script:TestInDialog = $true
    $dt = New-Object Windows.Threading.DispatcherTimer
    $dt.Interval = [TimeSpan]::FromMilliseconds(900)
    $dt.Add_Tick({
            $this.Stop()
            try {
                $w = @($script:Window.OwnedWindows)[-1]
                if ($script:TestShowPath -and $script:SetUI) { $script:SetUI.SetFolder.Text = $script:TestShowPath }
                if ($script:TestShowPath) {
                    foreach ($n in 'AboutData') { $t = $w.FindName($n); if ($t) { $t.Text = $t.Text.Replace($script:DataDir, '%APPDATA%\YouTube Downloader') } }
                    foreach ($n in 'SetYtdlp', 'SetFfmpeg', 'SetDeno') { if ($script:SetUI -and $script:SetUI[$n]) { $t = $script:SetUI[$n]; $t.Text = $t.Text -replace ' in [A-Z]:\\[^·]*?(  ·|$| \()', ' in C:\Users\Sam\AppData\Local\Microsoft\WinGet\Links$1' } }
                }
                if ($script:TestDialogCheck) { $c = $script:TestDialogCheck; $script:TestDialogCheck = $null; & $c $w }
                Save-TestShot $script:TestShotName $w
                Test-Check "Window opens: $script:TestShotName" $true $w.Title
                $w.Close()
            } catch { Test-Check "Window opens: $script:TestShotName" $false $_.Exception.Message }
        })
    $dt.Start()
    try { & $Open } catch { Test-Check "Window opens: $Name" $false $_.Exception.Message }
    $script:TestInDialog = $false
}
function Get-TestJob([string]$Id) { return @($script:Jobs | Where-Object { $_.Item.Id -eq $Id }) | Select-Object -Last 1 }
function Select-TestJob($Job) { $script:UI.LstJobs.SelectedItems.Clear(); [void]$script:UI.LstJobs.SelectedItems.Add($Job); Show-JobState }
function Start-TestLookup([string]$Url) { $script:UI.TxtLink.Text = $Url; Invoke-Click $script:UI.BtnLookup; Wait-Test { -not $script:LookRun } }
function Test-AllDone { return -not ($script:Jobs | Where-Object { $_.State -in 'Waiting', 'Downloading', 'Finishing' -or $_.Runner }) }

$script:Window.Add_ContentRendered({
        Test-Check 'Title bar shows the version' ($script:Window.Title -eq "$script:AppName v$script:AppVersion") $script:Window.Title
        Test-Check 'Window icon has every size' ($script:Window.Icon -and $script:Window.Icon.Decoder.Frames.Count -ge 8) "$($script:Window.Icon.Decoder.Frames.Count) frames"
        $t = New-Object Windows.Threading.DispatcherTimer
        $t.Interval = [TimeSpan]::FromMilliseconds(300)
        $t.Add_Tick({
                if ($script:TestInDialog) { return }
                if ($script:TestWaitFor) {
                    $ok = $false
                    try { $ok = [bool](& $script:TestWaitFor) } catch { $ok = $false }
                    if ($ok) { $script:TestWaitFor = $null }
                    elseif (++$script:TestWaitTicks -gt 200) { Test-Check "Step $script:TestStep finished in time" $false 'waited a minute'; $script:TestWaitFor = $null }
                    else { return }
                }
                $script:TestStep++
                try {
                    $ui = $script:UI
                    switch ($script:TestStep) {
                        1 {
                            Test-Check 'Stand-in yt-dlp and FFmpeg found, no tools bar' ($script:Ytdlp -like '*Fake-YtDlp.ps1' -and $script:Ffmpeg -and $ui.ToolBanner.Visibility -ne 'Visible') "$script:Ytdlp"
                            Wait-Test { $script:YtdlpVersion }
                        }
                        2 {
                            Test-Check 'yt-dlp version read' ($script:YtdlpVersion -eq '2099.01.01' -and $ui.TxtSummary.Text -like 'yt-dlp 2099.01.01*') $ui.TxtSummary.Text
                            Test-Check 'Download is off before a look-up' (-not $ui.BtnDownload.IsEnabled) ''
                            Start-TestLookup 'Have a look: https://youtu.be/Wk3BirdBox1?si=abc'
                        }
                        3 {
                            Test-Check 'Video looked up' ($script:Look -and $script:Look.Kind -eq 'video' -and $ui.TxtHeadTitle.Text -eq 'Making a bird box from one plank') "$($ui.TxtHeadTitle.Text)"
                            Test-Check 'Best quality and subtitles shown' ($ui.TxtHeadMore.Text -like '*2160p*English subtitles*') $ui.TxtHeadMore.Text
                            Test-Check 'Channel and length shown' ($ui.TxtHeadSub.Text -eq 'Weekend Workshop  ·  12:34') $ui.TxtHeadSub.Text
                            Test-Check 'Single video: no list, Download on' ($ui.ListPanel.Visibility -eq 'Collapsed' -and $ui.BtnDownload.IsEnabled -and $ui.TxtDownload.Text -eq 'Download') $ui.TxtDownload.Text
                            $ui.RadAudio.IsChecked = $true
                            Test-Check 'Audio: MP3 qualities, subtitles off' ($ui.CmbQuality.Items.Count -eq 4 -and -not $ui.ChkSubs.IsEnabled -and $script:Settings.Kind -eq 'Audio') "$($ui.CmbQuality.Items.Count)"
                            $ui.RadVideo.IsChecked = $true
                            Test-Check 'Video: six qualities, subtitles on' ($ui.CmbQuality.Items.Count -eq 6 -and $ui.ChkSubs.IsEnabled -and $script:Settings.Kind -eq 'Video') "$($ui.CmbQuality.Items.Count)"
                            $ui.ChkSubs.IsChecked = $true; Invoke-Click $ui.ChkSubs
                            $ui.ChkThumb.IsChecked = $true; Invoke-Click $ui.ChkThumb
                            $ui.CmbQuality.SelectedIndex = 3
                            Test-Check 'Choices saved' ($script:Settings.Subtitles -eq 'True' -and $script:Settings.KeepThumb -eq 'True' -and $script:Settings.VideoQuality -eq '1080') "$($script:Settings.VideoQuality)"
                            Hide-TestPath
                            Save-TestShot 'shot-video.png'
                            Invoke-Click $ui.BtnDownload
                            Wait-Test { Test-AllDone }
                        }
                        4 {
                            $j = Get-TestJob 'Wk3BirdBox1'
                            $args1 = Get-JobArgs $j
                            Test-Check 'Video downloaded' ($j.State -eq 'Done' -and $j.File -like '*\Making a bird box from one plank.mp4' -and (Test-Path -LiteralPath $j.File)) "$($j.State) $($j.Detail) $($j.File)"
                            Test-Check 'yt-dlp told 1080p, subtitles inside, cover picture' (($args1 -join ' ') -like '*-S res:1080,ext:mp4:m4a*--write-subs*--embed-subs*--embed-thumbnail*') ''
                            Test-Check 'Subtitle file beside it tidied away (they''re inside)' (-not (Test-Path -LiteralPath ($j.File -replace '\.mp4$', '.en.srt'))) ''
                            Test-Check 'In History and the archive' ($script:History.Count -eq 1 -and [YtCore.Archive]::Has('Wk3BirdBox1') -and (Get-Content -LiteralPath $script:ArchivePath) -contains 'youtube Wk3BirdBox1') "$($script:History.Count)"
                            Test-Check 'GOT IT on the looked-up video' ($script:Look.Items[0].Got) ''
                            $ui.ChkThumb.IsChecked = $false; Invoke-Click $ui.ChkThumb
                            Start-TestLookup 'https://www.youtube.com/playlist?list=PLbread'
                        }
                        5 {
                            $items = @($script:Look.Items)
                            Test-Check 'Playlist: 8 videos listed' ($script:Look.Kind -eq 'playlist' -and $items.Count -eq 8 -and $ui.ListPanel.Visibility -eq 'Visible') "$($items.Count)"
                            $priv = $items | Where-Object { $_.Id -eq 'Kt1Bread008' }
                            Test-Check 'Private one can''t be ticked' ($priv.Unavailable -and -not $priv.Ticked) ''
                            Test-Check 'Download ticked (7)' ($ui.TxtDownload.Text -eq 'Download ticked (7)' -and $ui.BtnDownload.IsEnabled) $ui.TxtDownload.Text
                            Test-Check 'Header says how many' ($ui.TxtHeadSub.Text -eq 'Sample Kitchen  ·  8 videos' -and $ui.TxtHeadMore.Text -like "*1 can't be downloaded*") "$($ui.TxtHeadSub.Text) / $($ui.TxtHeadMore.Text)"
                            $ui.TxtFindItems.Text = 'RYE loaf'
                            Wait-Test { -not $script:FindTimer.IsEnabled }
                        }
                        6 {
                            Test-Check 'Find: one shown, Clear on' (@($ui.LstItems.ItemsSource).Count -eq 1 -and $ui.BtnClearFind.IsEnabled -and $ui.TxtItemsCount.Text -eq '1 of 8 videos') $ui.TxtItemsCount.Text
                            Invoke-Click $ui.BtnClearFind
                            Wait-Test { -not $script:FindTimer.IsEnabled }
                        }
                        7 {
                            Test-Check 'Clear: all eight back' (@($ui.LstItems.ItemsSource).Count -eq 8 -and -not $ui.TxtFindItems.Text) ''
                            Invoke-Click $ui.BtnTickNone
                            Test-Check 'Unselect all: nothing ticked, Download off' ($ui.TxtDownload.Text -eq 'Download ticked (0)' -and -not $ui.BtnDownload.IsEnabled) $ui.TxtDownload.Text
                            Invoke-Click $ui.BtnTickAll
                            Test-Check 'Select all: seven ticked again' ($ui.TxtDownload.Text -eq 'Download ticked (7)') $ui.TxtDownload.Text
                            $env:YTD_FAKE_SLOW = '1'
                            Invoke-Click $ui.BtnDownload
                            Test-Check 'Seven added to Downloads' (@($script:Jobs | Where-Object { $_.Item.Playlist -eq 'Simple bread at home' }).Count -eq 7 -and $ui.TabDownloads.IsChecked) ''
                            Test-Check 'IN QUEUE on the list' (@($script:Look.Items | Where-Object Queued).Count -eq 7) ''
                            Wait-Test { $j = Get-TestJob 'Kt1Bread001'; $j.Active -and $j.Percent -gt 15 }
                        }
                        8 {
                            $j = Get-TestJob 'Kt1Bread001'
                            Test-Check 'Into a folder named after the playlist' ($j.Folder -like '*\Simple bread at home') $j.Folder
                            Test-Check 'Progress shown' ($j.Detail -match '^\d+%  ·  .* of .*  ·  .*/s') $j.Detail
                            Select-TestJob $j
                            Test-Check 'Pause on for a running download' ($ui.BtnPause.IsEnabled -and $ui.BtnCancel.IsEnabled -and -not $ui.BtnResume.IsEnabled) ''
                            Invoke-Click $ui.BtnPause
                            Wait-Test { (Get-TestJob 'Kt1Bread001').State -eq 'Paused' }
                        }
                        9 {
                            $j = Get-TestJob 'Kt1Bread001'
                            $part = @(Get-ChildItem -LiteralPath $j.Folder -Filter '*.part' -ErrorAction SilentlyContinue)
                            Test-Check 'Paused: part-done file kept' ($j.State -eq 'Paused' -and $part.Count -ge 1 -and $j.Detail -like 'Paused at*') "$($part.Count) $($j.Detail)"
                            Wait-Test { (Get-TestJob 'Kt1Bread002').Active }
                        }
                        10 {
                            Test-Check 'The next one started while it''s paused' ((Get-TestJob 'Kt1Bread002').Active) ''
                            $last = Get-TestJob 'Kt1Bread007'
                            $before = $script:Jobs.IndexOf($last)
                            Select-TestJob $last
                            Invoke-Click $ui.BtnUp
                            Test-Check 'Move up' ($script:Jobs.IndexOf($last) -eq $before - 1) "$before -> $($script:Jobs.IndexOf($last))"
                            Invoke-Click $ui.BtnDown
                            Test-Check 'Move down' ($script:Jobs.IndexOf($last) -eq $before) ''
                            $c = Get-TestJob 'Kt1Bread006'
                            Select-TestJob $c
                            Invoke-Click $ui.BtnCancel
                            Test-Check 'Cancel a waiting one' ($c.State -eq 'Cancelled' -and -not $c.Item.Queued) $c.State
                            Select-TestJob (Get-TestJob 'Kt1Bread001')
                            Invoke-Click $ui.BtnResume
                            Test-Check 'Resume: waiting again' ((Get-TestJob 'Kt1Bread001').State -eq 'Waiting') ''
                            $ui.LstJobs.SelectedItems.Clear()
                            Wait-Test { (Get-TestJob 'Kt1Bread002').State -eq 'Done' -and (Get-TestJob 'Kt1Bread001').Active -and (Get-TestJob 'Kt1Bread001').Percent -gt 30 }
                        }
                        11 {
                            Hide-TestPath
                            Save-TestShot 'shot-main.png'
                            Remove-Item Env:YTD_FAKE_SLOW -ErrorAction SilentlyContinue
                            Wait-Test { Test-AllDone }
                        }
                        12 {
                            $done = @($script:Jobs | Where-Object { $_.State -eq 'Done' -and $_.Item.Playlist })
                            Test-Check 'Six of the playlist downloaded (one cancelled)' ($done.Count -eq 6) "$($done.Count)"
                            $r = Get-TestJob 'Kt1Bread001'
                            Test-Check 'The paused one finished after Resume' ($r.State -eq 'Done' -and (Test-Path -LiteralPath $r.File)) $r.Detail
                            Test-Check 'History has seven' ($script:History.Count -eq 7 -and $ui.TabCountHistory.Text -eq '7') "$($script:History.Count)"
                            Test-Check 'GOT IT on the six' (@($script:Look.Items | Where-Object Got).Count -eq 6) ''
                            Test-Check 'Cancelled one left nothing behind' (-not (Get-ChildItem -LiteralPath $r.Folder -Filter 'Seeded*' -ErrorAction SilentlyContinue)) ''
                            Select-TestJob (Get-TestJob 'Kt1Bread003')
                            Test-Check 'Play and Open folder on for a finished one' ($ui.BtnPlayJob.IsEnabled -and $ui.BtnShowJob.IsEnabled -and $ui.BtnClearDone.IsEnabled) ''
                            Invoke-Click $ui.BtnClearDone
                            Test-Check 'Clear finished' ($script:Jobs.Count -eq 0 -and $ui.TxtNoJobs.Visibility -eq 'Visible') "$($script:Jobs.Count)"
                            Start-TestLookup 'https://www.youtube.com/watch?v=Priv4teVid0&private=1'
                        }
                        13 {
                            Test-Check 'Private video: said in plain words' ($ui.NoResult.Visibility -eq 'Visible' -and $ui.TxtNoResult.Text -like 'This video is private*' -and $ui.ResultPanel.Visibility -eq 'Collapsed') $ui.TxtNoResult.Text
                            Start-TestLookup 'https://www.youtube.com/watch?v=Wk3BirdBox1&list=PLbreadSample&index=2'
                        }
                        14 {
                            Test-Check 'Downloaded before: said so' ($ui.TxtHeadMore.Text -like "*you've downloaded this before*") $ui.TxtHeadMore.Text
                            Test-Check 'From a playlist link: Show the whole playlist' ($ui.BtnWholeList.Visibility -eq 'Visible' -and $script:Look.Kind -eq 'video') ''
                            Invoke-Click $ui.BtnDownload   # asks "Download again?": the test answers yes
                            Wait-Test { Test-AllDone }
                        }
                        15 {
                            $j = Get-TestJob 'Wk3BirdBox1'
                            Test-Check 'Download again' ($j.Again -and $j.State -eq 'Done' -and (Get-JobArgs $j) -contains '--force-overwrites') "$($j.State) $($j.Detail)"
                            Test-Check 'History still has seven (same video, same kind)' ($script:History.Count -eq 7) "$($script:History.Count)"
                            Start-TestLookup 'https://youtu.be/BrokenVid01'
                        }
                        16 {
                            Invoke-Click $ui.BtnDownload
                            Wait-Test { Test-AllDone }
                        }
                        17 {
                            $j = Get-TestJob 'BrokenVid01'
                            Test-Check 'Failed download: plain words, part file removed' ($j.State -eq 'Failed' -and $j.Detail -like 'The internet connection dropped*' -and -not (Get-ChildItem -LiteralPath (Get-SaveFolder) -Filter 'A video that stops*' -ErrorAction SilentlyContinue)) "$($j.Detail)"
                            Select-TestJob $j
                            Test-Check 'Resume (try again) on for a failed one' ($ui.BtnResume.IsEnabled) ''
                            Invoke-Click $ui.BtnRemove
                            Test-Check 'Remove' (-not (Get-TestJob 'BrokenVid01')) ''
                            $ui.TabHistory.IsChecked = $true
                            $ui.TxtFindHistory.Text = 'rolls'
                            Wait-Test { -not $script:HistTimer.IsEnabled }
                        }
                        18 {
                            Test-Check 'History tab and Find' ($ui.HistoryPanel.Visibility -eq 'Visible' -and @($ui.LstHistory.ItemsSource).Count -eq 1 -and $ui.BtnClearHistFind.IsEnabled) "$(@($ui.LstHistory.ItemsSource).Count)"
                            Invoke-Click $ui.BtnClearHistFind
                            Wait-Test { -not $script:HistTimer.IsEnabled }
                        }
                        19 {
                            Test-Check 'History Clear: all seven' (@($ui.LstHistory.ItemsSource).Count -eq 7) ''
                            $ui.LstHistory.SelectedIndex = 0
                            Test-Check 'History buttons on' ($ui.BtnPlayHist.IsEnabled -and $ui.BtnShowHist.IsEnabled -and $ui.BtnAgainHist.IsEnabled -and $ui.BtnRemoveHist.IsEnabled) ''
                            Hide-TestPath
                            Save-TestShot 'shot-history.png'
                            $gone = $ui.LstHistory.SelectedItem
                            $file = $gone.File
                            Invoke-Click $ui.BtnRemoveHist
                            Test-Check 'Remove from history: off the list and the archive, file kept' ($script:History.Count -eq 6 -and -not [YtCore.Archive]::Has($gone.Id) -and (Test-Path -LiteralPath $file)) "$($script:History.Count)"
                            $ui.TabDownloads.IsChecked = $true
                            Start-TestLookup 'youtube.com/@LittleGarden'
                        }
                        20 {
                            Test-Check 'Channel link: its videos listed' ($script:Look.Kind -eq 'playlist' -and $script:Look.Items.Count -eq 3) "$($script:Look.Items.Count)"
                            # Settings with a cookies file picked: shown, Clear works, the add-on buttons are there.
                            $ck = Join-Path (Split-Path -Parent $script:DataDir) 'made-up cookies.txt'
                            Set-Content -LiteralPath $ck -Encoding ASCII -Value @('# Netscape HTTP Cookie File', '# made up: SIGNEDIN', ".youtube.com`tTRUE`t/`tTRUE`t1900000000`tPREF`tmade-up", "#HttpOnly_.youtube.com`tTRUE`t/`tTRUE`t1900000000`tLOGIN_INFO`tmade-up")
                            $script:Settings.CookiesFile = $ck
                            Test-Check 'Cookies file passed as --cookies' (((Get-CookieArgs) -join ' ') -eq "--cookies $ck") ((Get-CookieArgs) -join ' ')
                            $script:TestDialogCheck = {
                                param($w)
                                $s = $script:SetUI
                                Test-Check 'Settings: no browser sign-in left' ($null -eq $w.FindName('SetBrowser')) ''
                                Test-Check 'Settings: cookies file shown' ($s.SetCookies.Text -eq $ck -and $s.SetCookiesClear.IsEnabled) $s.SetCookies.Text
                                Test-Check 'Settings: keep it private note' ($s.SetCookiesNote.Text -like 'Keep the file private*') $s.SetCookiesNote.Text
                                Test-Check 'Settings: Get cookies.txt LOCALLY buttons' ($s.SetCookiesChrome.Content -eq 'For Chrome or Edge' -and $s.SetCookiesFirefox.Content -eq 'For Firefox' -and $s.SetCookiesChrome.IsEnabled) ''
                                Invoke-Click $s.SetCookiesTest
                                $until = (Get-Date).AddSeconds(20)
                                while ($s.SetCookiesResult.Text -like 'Checking*' -and (Get-Date) -lt $until) { $w.Dispatcher.Invoke([Action]{}, [Windows.Threading.DispatcherPriority]::Background); Start-Sleep -Milliseconds 100 }
                                Test-Check 'Settings: Test cookies says signed in' ($s.SetCookiesResult.Text -eq 'Signed in OK: this cookies file works.' -and $s.SetCookiesResult.Visibility -eq 'Visible' -and $s.SetCookiesTest.IsEnabled) $s.SetCookiesResult.Text
                                $out = Join-Path (Split-Path -Parent $script:DataDir) 'made-up signed-out.txt'
                                Set-Content -LiteralPath $out -Encoding ASCII -Value @('# Netscape HTTP Cookie File', ".youtube.com`tTRUE`t/`tTRUE`t1900000000`tPREF`tmade-up")
                                $s.SetCookies.Text = $out
                                Invoke-Click $s.SetCookiesTest
                                Test-Check 'Settings: Test cookies says signed out' ($s.SetCookiesResult.Text -like 'Signed out:*') $s.SetCookiesResult.Text
                                $s.SetCookies.Text = $ck
                                Invoke-Click $s.SetCookiesTest
                                $until = (Get-Date).AddSeconds(20)
                                while ($s.SetCookiesResult.Text -like 'Checking*' -and (Get-Date) -lt $until) { $w.Dispatcher.Invoke([Action]{}, [Windows.Threading.DispatcherPriority]::Background); Start-Sleep -Milliseconds 100 }
                                $s.SetCookies.Text = 'C:\Users\Sam\Documents\Private\cookies.txt'   # made-up path for the picture
                                Save-TestShot 'shot-settings-cookies.png' $w
                                Invoke-Click $s.SetCookiesClear
                                Test-Check 'Settings: Clear empties the cookies file' (-not $s.SetCookies.Text -and -not $s.SetCookiesClear.IsEnabled) $s.SetCookies.Text
                                $s.SetFolder.Text = Get-SaveFolder   # not the picture's made-up path
                                Invoke-Click $s.SetSave
                                if ($script:TestShowPath) { $s.SetFolder.Text = $script:TestShowPath }
                                Test-Check 'Settings: saved with no sign-in' (-not $script:Settings.CookiesFile -and $s.SetCancel.Content -eq 'Close') "$($script:Settings.CookiesFile)"
                            }
                            Show-TestDialog { Show-Settings } 'shot-settings.png'
                        }
                        21 { Show-TestDialog { Show-Help } 'shot-help.png' }
                        22 { Show-TestDialog { Show-About -Owner $script:Window } 'shot-about.png' }
                        23 {
                            Test-Check 'Settings window closed cleanly' ($null -eq $script:SettingsWindow) ''
                            # The queue is kept: one waiting, one paused.
                            $env:YTD_FAKE_SLOW = '1'
                            Add-Download @($script:Look.Items[0])
                            Wait-Test { (Get-TestJob 'Ch2Garden01').Active }
                        }
                        24 {
                            Stop-Download -As Paused -Jobs @(Get-TestJob 'Ch2Garden01')
                            Wait-Test { (Get-TestJob 'Ch2Garden01').State -eq 'Paused' }
                        }
                        25 {
                            Remove-Item Env:YTD_FAKE_SLOW -ErrorAction SilentlyContinue
                            Save-Queue
                            $q = @(Get-Content -LiteralPath $script:QueuePath -Raw | ConvertFrom-Json)
                            Test-Check 'Queue saved with the paused one' ($q.Count -eq 1 -and $q[0].Paused -and $q[0].Id -eq 'Ch2Garden01') "$($q.Count)"
                            $saved = Get-Content -LiteralPath $script:SettingsPath -Raw | ConvertFrom-Json
                            Test-Check 'Settings file has the choices' ($saved.Subtitles -eq 'True' -and $saved.VideoQuality -eq '1080' -and $saved.Kind -eq 'Video') ''
                            $this.Stop()
                            Write-AppLog ("TEST DONE: {0} failed" -f $script:TestFails)
                            $script:Window.Close()
                        }
                    }
                } catch {
                    Test-Check "Step $script:TestStep ran" $false "$($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
                    $this.Stop()
                    Write-AppLog ("TEST DONE: {0} failed" -f $script:TestFails)
                    $script:Window.Close()
                }
            })
        $t.Start()
    })
