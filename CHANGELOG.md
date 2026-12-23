# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.00] - 2026-12-23
First release.

### Added
- Paste a YouTube link (video, playlist, channel, Shorts, youtu.be or a bare video id) and look it up with yt-dlp: picture, channel, length, best quality and English subtitles shown.
- Playlists and channels as a tick list with pictures, Select all / Unselect all, Find with Clear, GOT IT and IN QUEUE marks; private and removed videos greyed out; Show the whole playlist from a video link inside one.
- Video (MP4: Best, 2160p, 1440p, 1080p, 720p, 480p) or Audio only (MP3: Best, 320k, 192k, 128k); English subtitles inside the video or as a .srt file, with automatic subtitles as a fallback; the video's picture as the cover.
- Downloads queue with progress, size, speed and time left; Pause/Resume (carries on from the part file), Cancel (tidies half-done files), Move up/down, Remove, Play, Open folder, What happened, Clear finished; 1-3 at once; the queue is kept across restarts.
- Download archive so nothing is downloaded twice by mistake, with Download again.
- History tab with Find, Play, Open folder, Download again and Remove from history.
- yt-dlp's errors in plain words with what to do (private, age-restricted, members-only, taken down, not in your country, no internet, needs updating, too many requests and more).
- yt-dlp and FFmpeg found by themselves or picked by hand; Install with winget when missing (Deno too, optional); yt-dlp update check once a day and Update yt-dlp now.
- Optional Sign in with my browser (cookies from Firefox, Chrome, Edge, Brave and others), off to start with.
- Settings: download folder (Windows 11 folder picker), name pattern, playlist folders, downloads at once; Settings stays open after Save.
- YouTube's colours (red, white, near-black), light and dark looks or follow Windows, slim scrollbars, Help, About box, keys, remembered window size and place.
