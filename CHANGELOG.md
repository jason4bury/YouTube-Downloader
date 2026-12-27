# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.04] - 2026-12-27

### Changed
- **Help** has a new look, like Download Queue Board's: buttons along the top for each topic (Getting started, Downloading, Signing in and More), a big title for the page, headings in the app's colour, and lists with bullets and numbers so the steps are easier to follow. The wording is the same, just grouped into pages.

## [1.03] - 2026-12-26

### Changed
- Easier-to-see scrollbars in the light look: the scrollbar handle is darker, so it stands out clearly against the page. The dark look is unchanged.

## [1.02] - 2026-12-26

### Changed
- If the app can't read its list of downloaded videos (the download archive), or can't take a video off it after **Remove from history**, it now writes that in its log instead of saying nothing. The same goes for a problem keeping the tool lines in **Settings** up to date.
- Tidied the code: the few places where the app deliberately lets a small problem pass (for example when Windows has no light/dark setting to read) now say why. Nothing you see changes.

## [1.01] - 2026-12-25

### Changed
- **Help** now names every button: the subtitle choices (A .srt file beside the video, Automatic ones when there are no others), Find it again and Install Deno with winget.

## [1.00] - 2026-12-23
First release.

### Added
- Paste a YouTube link (video, playlist, channel or its Shorts tab, Shorts, youtu.be, m.youtube.com, music.youtube.com or a bare video id) and look it up with yt-dlp: picture, channel, length, best quality and English subtitles shown.
- Playlists and channels as a tick list with pictures, Select all / Unselect all, Find with Clear, GOT IT and IN QUEUE marks; private and removed videos greyed out; Show the whole playlist from a video link inside one.
- Video (MP4: Best, 2160p, 1440p, 1080p, 720p, 480p) or Audio only (MP3: Best, 320k, 192k, 128k); English subtitles inside the video or as a .srt file, with automatic subtitles as a fallback; the video's picture as the cover.
- Downloads queue with progress, size, speed and time left; Pause/Resume (carries on from the part file), Cancel (tidies half-done files), Move up/down, Remove, Play, Open folder, What happened, Clear finished; 1-3 at once; the queue is kept across restarts.
- Download archive so nothing is downloaded twice by mistake, with Download again.
- History tab with Find, Play, Open folder, Download again and Remove from history.
- yt-dlp's errors in plain words with what to do (private, age-restricted, members-only, taken down, not in your country, no internet, needs updating, too many requests and more).
- yt-dlp and FFmpeg found by themselves or picked by hand; Install with winget when missing (Deno too, optional); yt-dlp update check once a day and Update yt-dlp now.
- Optional Sign in to YouTube with a cookies file, off to start with (Netscape cookies.txt, passed to yt-dlp as --cookies), with buttons that open the recommended Get cookies.txt LOCALLY add-on for Chrome/Edge and Firefox, and Help and README steps for making the file. Test cookies checks the file: it looks inside it (sign-in cookies there and in date), then asks YouTube through yt-dlp for Watch later, and says Signed in OK, Signed out or Couldn't check. Plain words when the file is gone, has run out or isn't a cookies.txt. Only the file's path is kept; no cookies file is ever in the repo or a release (.gitignore, and Build.cmd stops if one is in the release).
- Shorts show at their real quality (1080p, not 1920p, for a tall video).
- Settings: download folder (Windows 11 folder picker), name pattern, playlist folders, downloads at once; Settings stays open after Save.
- YouTube's colours (red, white, near-black), progress bars with a faded track so you can see where they end, light and dark looks or follow Windows, slim scrollbars, Help, About box, keys, remembered window size and place.
