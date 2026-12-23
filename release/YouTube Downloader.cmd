@echo off
rem YouTube Downloader - double-click to start it.
rem Each time, this makes (or refreshes) the YouTube Downloader shortcut in this folder and in the Start menu,
rem then starts YouTube Downloader from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start YouTube Downloader without a console window.
rem The execution-policy bypass applies to YouTube Downloader's own run only; no Windows settings are changed.
rem If YouTube Downloader doesn't open, run   "YouTube Downloader.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0YouTube-Downloader.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-YouTubeDownloaderShortcut.ps1" -Launch
if errorlevel 1 pause
