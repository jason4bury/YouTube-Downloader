<p align="center">
  <img src="assets/YouTube-Downloader.png" alt="YouTube Downloader icon" width="128">
</p>

# YouTube Downloader

Download YouTube videos, playlists and channels as MP4 or MP3, with a queue.

![Version](https://img.shields.io/badge/version-v1.00-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/YouTube-Downloader)

## ✨ Features

YouTube Downloader is a PowerShell/WPF tool for saving YouTube videos, whole playlists and channels to your PC, as MP4 videos or MP3 sound files, so you can watch or listen without the internet, on any player or TV. It's a friendly window on [yt-dlp](https://github.com/yt-dlp/yt-dlp), the free, open-source downloader, which does the actual downloading, with [FFmpeg](https://ffmpeg.org/) putting the picture and sound together.

- **Paste a link**: a video, a playlist, a channel (or its Shorts tab), a Shorts, youtu.be, m.youtube.com or music.youtube.com link, or just a video's 11-letter id. **Paste**, **Clear** and **Look it up** (or press Enter) show the video's picture, channel, length, best quality and whether it has English subtitles.
- **Playlists and channels**: every video in a tick list with its picture, length and GOT IT / IN QUEUE marks. **Select all**, **Unselect all**, and **Find** as you type (with **Clear**). A video link from inside a playlist offers **Show the whole playlist**. Private and removed videos are greyed out.
- **MP4 or MP3**: video in the best quality there is, or up to 2160p (4K), 1440p, 1080p, 720p or 480p; sound as an MP3 at the best quality, 320k, 192k or 128k.
- **English subtitles**: inside the video (players can turn them on and off) or as a `.srt` file beside it, with YouTube's automatic subtitles when there are no proper ones.
- **The video's picture as the cover**, and the title, channel and date written into the file.
- **Downloads queue**: progress bar, size, speed and time left. **Pause** and **Resume** (it carries on from where it got to), **Cancel** (the half-done files are tidied away), **Move up** / **Move down**, **Remove**, **Play**, **Open folder** and **What happened** (what yt-dlp said). One, two or three at once. Waiting and paused downloads are still there the next time the app opens.
- **Never twice by mistake**: the app remembers every video it has downloaded and asks before getting one again (**Download again**).
- **History**: everything downloaded, newest first, with **Find**, **Play**, **Open folder**, **Download again** and **Remove from history**.
- **Plain words when it goes wrong**: private, age-restricted, members-only, taken down, not in your country, no internet, YouTube asking for an update, and more, each with what to do about it.
- **yt-dlp and FFmpeg looked after**: found by themselves (on the PATH, from winget, or wherever you point it), **Install with winget** when they're missing, and yt-dlp kept up to date (once a day, or **Update yt-dlp now**), because YouTube changes often and an old yt-dlp soon stops working.
- **Sign in to YouTube** (off to start with), for age-restricted or members-only videos: **Sign in with my browser**, or a **cookies file** (a `cookies.txt` you export yourself). If both are set, the cookies file is used. The app keeps only where the file is, never the file.
- Keys (**Enter**, **Ctrl+L**, **Ctrl+F**, **Space**, **Delete**), remembers the window's size and place; light and dark looks (or follow Windows), Help and an About box.

## 🖼️ Screenshots

![YouTube Downloader main window](docs/screenshots/main-window.png)

*The videos in the screenshot are made up.*

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- [yt-dlp](https://github.com/yt-dlp/yt-dlp) and [FFmpeg](https://ffmpeg.org/). The app can install both with winget (`yt-dlp.yt-dlp` and `Gyan.FFmpeg`).
- Optional: [Deno](https://deno.com/). Newer yt-dlp versions use it to work out some of YouTube's video links; without it a few videos may only come in lower quality. Settings has **Install Deno with winget**.

## 📦 Installation

1. Download `YouTube-Downloader-v1.00.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **YouTube Downloader.cmd** in the unzipped folder. It makes a **YouTube Downloader** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.
3. If yt-dlp or FFmpeg isn't installed, press **Install with winget** in the bar at the top of the window.

Nothing is installed by YouTube Downloader itself and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start YouTube Downloader.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry (if the version lives in a file of its own, add `"VersionFile": "src\\<file>.ps1"` to `build.json`; that file can call it `$script:<Name>Version`), runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\YouTube Downloader v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\YouTube Downloader.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

## 🚀 Usage

1. Start YouTube Downloader (the shortcut, the Start menu, or **YouTube Downloader.cmd**).
2. Copy a link from YouTube (the address bar, or **Share**, **Copy link**), then press **Paste** and **Look it up**.
3. Pick **Video (MP4)** or **Audio only (MP3)**, the quality, and whether you want English subtitles and the picture as the cover.
4. For one video, press **Download**. For a playlist or channel, tick the videos you want (all are ticked to start with) and press **Download**.
5. Downloads show on the right with how far they've got. When one is done, **Play** opens it and **Open folder** shows it.

Downloads go in `Downloads\YouTube` to start with, named after the video's title; videos from a playlist or channel go in a folder named after it. **Change...** or Settings picks another folder, and Settings can change the name pattern (it's a [yt-dlp output template](https://github.com/yt-dlp/yt-dlp#output-template), such as `%(channel)s - %(title)s.%(ext)s`).

If a download fails, pick it and press **What happened** to see what yt-dlp said. When YouTube changes something, downloads often fail until yt-dlp is updated: press **Update yt-dlp now** in Settings and try again.

Please only download videos you have the right to keep: your own, ones the owner allows, or ones the law where you live lets you save for yourself. YouTube's terms of service don't allow downloading except where YouTube offers a download button or link.

### Signing in with a cookies file

Most videos don't need signing in. For age-restricted or members-only videos, or YouTube's "confirm you're not a bot" check, yt-dlp needs your YouTube sign-in. New versions of Chrome and Edge lock their cookies, so **Sign in with my browser** often only works with Firefox; a cookies file works with any browser.

1. Add a cookies.txt add-on to your browser (search its add-on store for "cookies.txt" and pick one that exports **Netscape format** and doesn't send anything online).
2. Sign in to youtube.com, ideally with a spare Google account rather than your main one, and open youtube.com.
3. Use the add-on to export the cookies for youtube.com, and save the file somewhere private.
4. In YouTube Downloader, open **Settings**, press **Cookies file...** and pick it, then **Save**.

Keep the file private: it's your YouTube sign-in, so never share it, email it or put it online. This repo and its releases never contain a cookies file; everyone makes their own. When YouTube says the cookies have run out (it changes them now and then), export a new file and pick it again.

## ⚙️ Configuration

**Where settings live:** everything YouTube Downloader stores is in `%APPDATA%\YouTube Downloader\`. It stays on your PC and is never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch it.

- `settings.json`: the download folder, name pattern, MP4/MP3, quality, subtitles, cover picture, downloads at once, the browser or cookies file to sign in with (only the file's path, never the file), where yt-dlp and FFmpeg are, the yt-dlp update check, the look and the window.
- `queue.json`: downloads still waiting or paused when the app was closed.
- `history.json`: what has been downloaded, for the History tab.
- `archive.txt`: yt-dlp's list of video ids already downloaded, so nothing is downloaded twice by mistake.
- `Pictures\`: video pictures, kept for 60 days.
- `Jobs\`: yt-dlp's notes while a download runs (tidied away after).
- `YouTube Downloader.log`: what was downloaded and anything that went wrong.

**What goes over the internet:** yt-dlp talks to YouTube for the video details and the videos. The app fetches the video pictures from YouTube, and checks yt-dlp's GitHub page once a day for a newer version (you can turn that off). If you sign in (your browser or a cookies file), yt-dlp reads those YouTube cookies on this PC and sends them only to YouTube. Nothing about you is sent anywhere else.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

yt-dlp (Unlicense) and FFmpeg (LGPL/GPL) are separate programs by their own authors; they aren't included here. This app is not made by, or connected with, YouTube or Google. YouTube is a trade mark of Google LLC.

Created by Jason Rhodes, built with Claude (Anthropic).
