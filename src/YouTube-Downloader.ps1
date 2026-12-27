<#
.SYNOPSIS
    YouTube Downloader - Download YouTube videos, playlists and channels as MP4 or MP3, with a queue.

.DESCRIPTION
    PowerShell/WPF tool for downloading YouTube videos, playlists and channels with yt-dlp.
    A friendly window on yt-dlp (the free downloader that does the work) and FFmpeg (which puts
    the picture and sound together and makes MP3s): paste a link, look it up, pick Video or Audio,
    the quality and subtitles, and the downloads queue up with progress, pause and resume.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Source\tools\         icon maker and tests (not in the release)
        <project>\Builds\               "YouTube Downloader v<version>\" release folders, their zips and
                                        "YouTube Downloader.lnk", made by Build.cmd (no exe)
    Settings and data: %APPDATA%\YouTube Downloader (settings, queue, history, the download archive, log)

    Test switches (environment, not in Settings): YTD_DATA_DIR, YTD_LOOK, YTD_SELFTEST, YTD_NO_SHOW,
    YTD_AUTO_ANSWER, YTD_YTDLP, YTD_FFMPEG, YTD_DENO (a path, or "none"), YTD_THUMBS, YTD_RELEASES.

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
    Not made by, or connected with, YouTube or Google.
#>

#Requires -Version 5.1
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'A GUI app: every change is asked for by a button')]
param()

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "YouTube Downloader v<version>".
$script:AppName     = 'YouTube Downloader'
$script:AppVersion  = '1.04'
$script:Description = 'PowerShell/WPF tool for downloading YouTube videos, playlists and channels with yt-dlp'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/YouTube-Downloader'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.YouTube-Downloader'   # taskbar ID; the shortcut made by New-YouTubeDownloaderShortcut.ps1 uses the same one

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\YouTube Downloader v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA' -and -not $env:YTD_NO_SHOW) {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    return
}

# One taskbar button with the tool's own icon (not PowerShell's), and pinning it pins the tool.
try {
    if (-not ('HomeTool.Shell' -as [type])) {
        Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    }
    if (-not $env:YTD_NO_SHOW) { [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId) }
} catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# %APPDATA%\YouTube Downloader: never inside Source\ (keeps personal data out of git) or a release
       folder (each version has its own, so data kept there would be left behind by the next version).
       YTD_DATA_DIR overrides it, for tests. #>
    if ($env:YTD_DATA_DIR) { return $env:YTD_DATA_DIR }
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
$script:QueuePath    = Join-Path $script:DataDir 'queue.json'      # downloads still to do when the app closed
$script:HistoryPath  = Join-Path $script:DataDir 'history.json'    # what has been downloaded (the History tab)
$script:ArchivePath  = Join-Path $script:DataDir 'archive.txt'     # yt-dlp's download archive: "youtube <id>" per video got
$script:ThumbDir     = Join-Path $script:DataDir 'Pictures'        # video pictures, kept 60 days
$script:JobDir       = Join-Path $script:DataDir 'Jobs'            # where each download says which file it made
foreach ($d in $script:DataDir, $script:ThumbDir, $script:JobDir) { if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null } }
# The cookies.txt add-on the app recommends (free, open source: github.com/kairi003/Get-cookies.txt-LOCALLY).
$script:CookiesAddonChrome = 'https://chrome.google.com/webstore/detail/get-cookiestxt-locally/cclelndahbckbenkjhflpdbgdldlbecc'
$script:CookiesAddonFirefox = 'https://addons.mozilla.org/firefox/addon/get-cookies-txt-locally/'
# A list YouTube only shows when you're signed in (your Watch later): the cookies test asks for it.
$script:SignInCheckUrl = 'https://www.youtube.com/playlist?list=WL'
$script:ReleaseApi = if ($env:YTD_RELEASES) { $env:YTD_RELEASES } else { 'https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest' }
$script:YtdlpWebsite = 'https://github.com/yt-dlp/yt-dlp#readme'

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms

# ---------------------------------------------------------------------------
#  Home Tools folder picker (shared helper, v1.00)
#
#  Windows' own Explorer-style "Select Folder" box (IFileOpenDialog with
#  FOS_PICKFOLDERS) in place of the old "Browse For Folder" tree.
#
#  HomeTools.FolderDialog has the same members as
#  System.Windows.Forms.FolderBrowserDialog, so a tool swaps
#      New-Object System.Windows.Forms.FolderBrowserDialog
#  for
#      New-Object HomeTools.FolderDialog
#  and keeps the rest of its code (Description, SelectedPath, ShowDialog,
#  Dispose, the "-eq 'OK'" checks).
#
#  - Description becomes the box's title; SelectedPath is where it opens
#    (or the nearest folder above it that still exists).
#  - ShowDialog() / ShowDialog($owner): $owner can be a WinForms form, a WPF
#    window, a window handle or nothing (then the active window owns it).
#  - Returns [System.Windows.Forms.DialogResult] OK / Cancel when WinForms is
#    loaded, or the text 'OK' / 'Cancel' when it isn't (compares the same).
#  - No generic collections, so it compiles in Windows PowerShell 5.1 and
#    PowerShell 7 alike.
#
#  Canonical copy: E:\Created\_shared\Folder-Picker\Folder-Picker.ps1.
#  Tools are single-file builds, so each tool carries its own copy of this block.
# ---------------------------------------------------------------------------
if (-not ('HomeTools.FolderDialog' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
namespace HomeTools {
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")] internal class FileOpenDialogCom { }
    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IShellItem {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }
    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFileOpenDialog {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
    }
    public class FolderDialog : IDisposable {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        private static extern void SHCreateItemFromParsingName(string pszPath, IntPtr pbc, ref Guid riid, out IShellItem ppv);
        [DllImport("user32.dll")] private static extern IntPtr GetActiveWindow();

        public string Description = "";
        public string SelectedPath = "";
        public string InitialDirectory = "";
        public string OkButtonLabel = "";
        public bool ShowNewFolderButton = true;      // kept for FolderBrowserDialog code; the new box always has New folder
        public bool UseDescriptionForTitle = true;
        public bool AutoUpgradeEnabled = true;      // kept for FolderBrowserDialog code; always the new box
        public object RootFolder;                    // kept for FolderBrowserDialog code; not used
        public object Tag;

        public object ShowDialog() { return ShowDialog(null); }

        public object ShowDialog(object owner) {
            IFileOpenDialog dlg = (IFileOpenDialog)new FileOpenDialogCom();
            try {
                uint options;
                dlg.GetOptions(out options);
                dlg.SetOptions(options | 0x20 | 0x40 | 0x800);   // pick folders, file system only, must exist
                if (!string.IsNullOrEmpty(Description)) { dlg.SetTitle(Description.Replace("\r", " ").Replace("\n", " ")); }
                if (!string.IsNullOrEmpty(OkButtonLabel)) { dlg.SetOkButtonLabel(OkButtonLabel); }
                string start = NearestFolder(string.IsNullOrEmpty(SelectedPath) ? InitialDirectory : SelectedPath);
                if (start != null) {
                    try { Guid g = typeof(IShellItem).GUID; IShellItem item; SHCreateItemFromParsingName(start, IntPtr.Zero, ref g, out item); dlg.SetFolder(item); }
                    catch (Exception) { }
                }
                if (dlg.Show(OwnerHandle(owner)) != 0) { return Result("Cancel"); }
                IShellItem result;
                dlg.GetResult(out result);
                string path;
                result.GetDisplayName(0x80058000, out path);   // SIGDN_FILESYSPATH
                SelectedPath = path;
                return Result("OK");
            } finally { Marshal.ReleaseComObject(dlg); }
        }

        public void Reset() { Description = ""; SelectedPath = ""; InitialDirectory = ""; OkButtonLabel = ""; }
        public void Dispose() { }

        private static string NearestFolder(string path) {
            try {
                string p = string.IsNullOrEmpty(path) ? null : path.Trim().Trim('"');
                while (!string.IsNullOrEmpty(p)) {
                    if (Directory.Exists(p)) { return p; }
                    p = Path.GetDirectoryName(p);
                }
            } catch (Exception) { }
            return null;
        }

        private static IntPtr OwnerHandle(object owner) {
            try {
                if (owner is IntPtr) { return (IntPtr)owner; }
                if (owner != null) {
                    PropertyInfo h = owner.GetType().GetProperty("Handle");
                    if (h != null && h.PropertyType == typeof(IntPtr)) { return (IntPtr)h.GetValue(owner, null); }
                    Type helper = FindType("System.Windows.Interop.WindowInteropHelper");   // WPF window
                    if (helper != null) {
                        object w = Activator.CreateInstance(helper, new object[] { owner });
                        return (IntPtr)helper.GetProperty("Handle").GetValue(w, null);
                    }
                }
            } catch (Exception) { }
            return GetActiveWindow();
        }

        private static object Result(string name) {
            Type t = FindType("System.Windows.Forms.DialogResult");
            if (t != null) { return Enum.Parse(t, name); }
            return name;
        }

        private static Type FindType(string fullName) {
            foreach (Assembly a in AppDomain.CurrentDomain.GetAssemblies()) {
                Type t = a.GetType(fullName, false);
                if (t != null) { return t; }
            }
            return null;
        }
    }
}
'@
}

try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { Write-Verbose 'TLS 1.2 already on' }

# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen BitmapImage for a WPF Image, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}

function Get-AppIcon {
    <# The window icon: every size of the .ico, so the taskbar and title bar get a sharp, solid, full-size icon. #>
    $path = Join-Path $script:AssetsDir 'YouTube-Downloader.ico'
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad')
}

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look = 'Light'
        SaveFolder = ''             # where downloads go (blank = Downloads\YouTube)
        NamePattern = ''            # yt-dlp file name pattern (blank = %(title)s.%(ext)s)
        PlaylistFolder = 'True'     # videos from a playlist or channel go in a folder named after it
        Kind = 'Video'              # Video (MP4) or Audio (MP3)
        VideoQuality = 'Best'       # Best, 2160, 1440, 1080, 720, 480
        AudioQuality = 'Best'       # Best, 320, 192, 128
        Subtitles = 'False'         # English subtitles too
        SubsMode = 'Embed'          # Embed (inside the video) or File (a .srt beside it)
        AutoSubs = 'True'           # YouTube's automatic subtitles when there are no proper ones
        KeepThumb = 'False'         # the video's picture as the file's cover
        AtOnce = '1'                # downloads at the same time
        CookiesFile = ''            # sign in with this cookies.txt (Netscape format; blank = don't). Only the path is kept.
        YtdlpPath = ''              # where yt-dlp is, when it isn't found by itself
        FfmpegPath = ''             # where ffmpeg is, when it isn't found by itself
        AutoUpdate = 'True'         # update yt-dlp by itself when a newer one is out
        LastUpdateCheck = ''
        LatestYtdlp = ''            # the newest yt-dlp seen at the last check
        Tab = 'Downloads'
        Window = ''                 # where the window was last: left,top,width,height,maximised
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) { if ($s.Contains($p.Name)) { $s[$p.Name] = [string]$p.Value } }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    try { ConvertTo-Json -InputObject ([pscustomobject]$script:Settings) -Depth 3 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8 }
    catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

function Get-DefaultFolder {
    <# Downloads\YouTube: the user's own Downloads folder (wherever Windows keeps it), then YouTube. #>
    $dl = ''
    try { $dl = [string](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -Name '{374DE290-123F-4565-9164-39C4925E467B}' -ErrorAction Stop).'{374DE290-123F-4565-9164-39C4925E467B}' }
    catch { $dl = '' }  # no Downloads setting: the usual place is used
    if ($dl) { $dl = [Environment]::ExpandEnvironmentVariables($dl) } else { $dl = Join-Path $env:USERPROFILE 'Downloads' }
    return (Join-Path $dl 'YouTube')
}
function Get-SaveFolder { if ($script:Settings.SaveFolder) { return $script:Settings.SaveFolder } return (Get-DefaultFolder) }
$script:DefaultPattern = '%(title)s.%(ext)s'
function Get-NamePattern { if ($script:Settings.NamePattern) { return $script:Settings.NamePattern } return $script:DefaultPattern }

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows). Used from the next start.
#  YouTube's own colours: red #FF0000, white, near-black #0F0F0F / #272727, greys #F2F2F2 / #606060.
#  Buttons are a deeper red (#CC0000) so their white writing reads clearly.
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'System' {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }  # no theme setting in the registry: use the light look
        }
        default { return $false }
    }
}
$script:Dark = Test-DarkLook
if ($env:YTD_LOOK -eq 'Dark') { $script:Dark = $true } elseif ($env:YTD_LOOK -eq 'Light') { $script:Dark = $false }   # only for tests and screenshots
$script:Palette = if ($script:Dark) {
    @{ Page = '#0F0F0F'; Card = '#1F1F1F'; Line = '#3A3A3A'; ScrollThumb = '#3A3A3A'; Ink = '#F1F1F1'; Soft = '#AAAAAA'; Accent = '#E60000'; AccentInk = '#FFFFFF'
       Field = '#121212'; Hover = '#272727'; Select = '#3A3A3A'; Good = '#3EC15A'; Warn = '#FFA64D'; Bad = '#FF6B63'; Band = '#3A3A3A'; Track = '#5C2626'; TrackPaused = '#6E6E6E'
       Red = '#FF0000'; Bar = '#CC0000'; BarInk = '#FFFFFF'; Tile = '#272727'; TileInk = '#AAAAAA'; Chip = '#272727'; ChipOn = '#F1F1F1'; ChipOnInk = '#0F0F0F' }
} else {
    @{ Page = '#F2F2F2'; Card = '#FFFFFF'; Line = '#E0E0E0'; ScrollThumb = '#898989'; Ink = '#0F0F0F'; Soft = '#606060'; Accent = '#CC0000'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Hover = '#F2F2F2'; Select = '#E5E5E5'; Good = '#1E8E3E'; Warn = '#B45300'; Bad = '#CC0000'; Band = '#E5E5E5'; Track = '#F6C4C4'; TrackPaused = '#9E9E9E'
       Red = '#FF0000'; Bar = '#FF0000'; BarInk = '#FFFFFF'; Tile = '#272727'; TileInk = '#AAAAAA'; Chip = '#F2F2F2'; ChipOn = '#0F0F0F'; ChipOnInk = '#FFFFFF' }
}
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('YtdDwm' -as [type])) { Add-Type -Namespace '' -Name 'YtdDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][YtdDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...). Longest names first ({ChipOnInk} before {ChipOn}). #>
    foreach ($k in ($script:Palette.Keys | Sort-Object { $_.Length } -Descending)) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}

# Shared styles: rounded buttons (normal, red and top-bar), slim rounded scroll bars, progress bars, text boxes,
# tick boxes, chips (like YouTube's), drop-down lists, list rows and tabs.
$script:Styles = @'
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="18" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Accent}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Accent}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="18" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BarButton" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Foreground" Value="{BarInk}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="#26FFFFFF" BorderBrush="#99FFFFFF" BorderThickness="1" CornerRadius="18" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#40FFFFFF"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="#59FFFFFF"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="11,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="SmallAccent" TargetType="Button" BasedOn="{StaticResource Accent}">
      <Setter Property="Padding" Value="11,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="YtThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="YtPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource YtPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource YtThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource YtPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource YtPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource YtThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource YtPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="ScrollViewer">
      <Style.Resources><SolidColorBrush x:Key="{x:Static SystemColors.ControlBrushKey}" Color="Transparent"/></Style.Resources>
    </Style>
    <Style TargetType="ProgressBar">
      <Setter Property="Foreground" Value="{Red}"/><Setter Property="Background" Value="{Track}"/><Setter Property="Height" Value="5"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ProgressBar">
        <Grid ClipToBounds="True">
          <Border x:Name="PART_Track" CornerRadius="2" Background="{TemplateBinding Background}"/>
          <Border x:Name="PART_Indicator" CornerRadius="2" Background="{TemplateBinding Foreground}" HorizontalAlignment="Left"/>
          <Border x:Name="Moving" CornerRadius="2" Background="{TemplateBinding Foreground}" Width="80" HorizontalAlignment="Left" Visibility="Collapsed">
            <Border.RenderTransform><TranslateTransform x:Name="Slide" X="0"/></Border.RenderTransform>
          </Border>
        </Grid>
        <ControlTemplate.Triggers>
          <Trigger Property="IsIndeterminate" Value="True">
            <Setter TargetName="PART_Indicator" Property="Visibility" Value="Collapsed"/>
            <Setter TargetName="Moving" Property="Visibility" Value="Visible"/>
            <Trigger.EnterActions><BeginStoryboard><Storyboard RepeatBehavior="Forever">
              <DoubleAnimation Storyboard.TargetName="Slide" Storyboard.TargetProperty="X" From="-80" To="700" Duration="0:0:1.6"/>
            </Storyboard></BeginStoryboard></Trigger.EnterActions>
          </Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="10,0"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="18">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Box" TargetType="TextBox" BasedOn="{StaticResource {x:Type TextBox}}">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="8">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Soft}" BorderThickness="1.5" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="9,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Accent}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ChipPick" TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Margin" Value="0,0,8,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <Border x:Name="P" Background="{Chip}" CornerRadius="8" Padding="13,6">
          <ContentPresenter VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="P" Property="Background" Value="{Select}"/></Trigger>
          <Trigger Property="IsChecked" Value="True"><Setter TargetName="P" Property="Background" Value="{ChipOn}"/><Setter Property="Foreground" Value="{ChipOnInk}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="8">
          <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="34"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}" ContentStringFormat="{TemplateBinding SelectionBoxItemStringFormat}" Margin="11,0,32,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="8" Padding="4" Margin="0,4,0,0"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="380" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
        <ControlTemplate.Triggers>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="6"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="8,6" CornerRadius="8" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ToolTip">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="MaxWidth" Value="460"/>
      <Setter Property="ContentTemplate"><Setter.Value><DataTemplate><TextBlock Text="{Binding}" TextWrapping="Wrap"/></DataTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="12"/>
    </Style>
    <Style x:Key="Badge" TargetType="Border">
      <Setter Property="CornerRadius" Value="4"/><Setter Property="Padding" Value="6,1"/><Setter Property="Margin" Value="6,0,0,0"/><Setter Property="VerticalAlignment" Value="Center"/><Setter Property="Visibility" Value="Collapsed"/>
    </Style>
    <Style x:Key="Tabs" TargetType="ListBoxItem">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="FontSize" Value="15"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="P" Background="Transparent" CornerRadius="8" Padding="10,5,10,3" Margin="0,0,6,4">
          <StackPanel><ContentPresenter Margin="0,0,0,4"/><Border x:Name="U" Height="3" CornerRadius="2" Background="Transparent"/></StackPanel>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="P" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter Property="FontWeight" Value="SemiBold"/><Setter TargetName="U" Property="Background" Value="{Red}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="540" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). YTD_AUTO_ANSWER answers it in tests. #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    if ($env:YTD_AUTO_ANSWER) { Write-AppLog "TEST message: $Text"; return ($env:YTD_AUTO_ANSWER -eq 'yes') }
    $w = New-XamlWindow $script:MessageXaml $Owner
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; $w.Close() })
    $no.Add_Click({ $w.Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}

function Show-LongText {
    <# A scrolling, read-only page of text (what yt-dlp said), with Copy. #>
    param([string]$Title, [string]$Text)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="780" Height="520" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="18,16,18,14">
    <StackPanel DockPanel.Dock="Bottom" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,12,0,0">
      <Button x:Name="LtCopy" Content="Copy"/>
      <Button x:Name="LtClose" Content="Close" MinWidth="80" Margin="0" IsCancel="True" IsDefault="True"/>
    </StackPanel>
    <TextBox x:Name="LtText" Style="{StaticResource Box}" IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" VerticalContentAlignment="Top" Padding="8,6"
             FontFamily="Consolas" FontSize="12.5" AcceptsReturn="True"/>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)
    $w = New-XamlWindow $x $script:Window
    $w.Title = $Title
    $w.FindName('LtText').Text = $Text
    $w.FindName('LtCopy').Add_Click({ [Windows.Clipboard]::SetText($Text) })
    $w.FindName('LtClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22" MaxWidth="460">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutTools" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,6,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Ink}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <TextBlock Text="Not made by, or connected with, YouTube or Google." Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'YouTube-Downloader.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = $script:Description
    $yv = if ($script:YtdlpVersion) { " $script:YtdlpVersion" } else { '' }
    $w.FindName('AboutTools').Text        = "Uses yt-dlp$yv (free, open-source, Unlicense) and FFmpeg (free, open-source, LGPL/GPL), which do the downloading and converting."
    $w.FindName('AboutData').Text         = "Settings and data: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  ·  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
YouTube Downloader saves YouTube videos to your PC, as a video (MP4) or just the sound (MP3), so you can watch or listen without the internet, on any player or TV. You can download one video, a whole playlist, or the videos of a channel.
It's a friendly window on yt-dlp, the free downloader that does the work, and FFmpeg, which puts the picture and sound together and makes the MP3s.
Only download videos you're allowed to: your own, ones under a Creative Commons licence, or ones the owner lets you save. YouTube's terms don't allow downloading other videos.
## yt-dlp and FFmpeg
- If yt-dlp or FFmpeg isn't on this PC, the app says so at the top. Install with winget fetches them with Windows' own installer (winget), from their official packages. If you have them somewhere else, I have it somewhere else... lets you show the app where.
- YouTube changes often, and old copies of yt-dlp stop working, so the app checks once a day for a newer yt-dlp and updates it by itself (you can turn that off in Settings, and Update yt-dlp now updates it straight away).
- Deno is optional: yt-dlp uses it to work out YouTube's newest tricks, so a few qualities can be missing without it. In Settings, Install Deno with winget gets it.

=== Downloading
## Getting a video
1. Copy a YouTube link (from the address bar, or Share, Copy link).
2. Press Paste (or click the box and press Ctrl+V), and Look it up (or Enter). Clear empties the box. The app shows the video's picture, name, channel, length and the best quality YouTube has.
3. Pick Video (MP4) or Audio only (MP3), the quality, whether you want English subtitles (videos only) and whether to keep the video's picture as the file's cover, then press Download.
Quality: Best gets the best there is; the others get that size, or the nearest smaller one when YouTube hasn't got it. For MP3s, Best is the highest quality setting (about 245k), or pick 320k, 192k or 128k.
## Playlists and channels
A playlist link, or a channel's link (like youtube.com/@name), lists all of its videos with a tick box each.
- Type in Find to show only the videos with all the words you type; Clear empties it.
- Tick the ones you want (Select all and Unselect all tick or untick every one shown), and press Download ticked.
- Videos from a playlist or channel go in a folder named after it (you can turn that off in Settings).
- GOT IT marks videos you've downloaded before, and IN QUEUE ones waiting to download.
## Downloads
The Downloads tab shows each download with a progress bar, its speed and the time left. They download one after another (or up to three at once, in Settings).
- Pause stops the picked downloads and keeps what's been got so far; Resume carries on from there.
- Cancel stops them and removes the part-done file.
- Move up and Move down change which comes next. Remove takes the picked ones off the list.
- Play opens a finished download, Open folder shows it in File Explorer, and What happened shows what yt-dlp said, which helps when one fails.
- Clear finished tidies the list.
If you close the app while downloads are waiting or going, they carry on from where they got to the next time it opens.
## Downloaded before
The app remembers every video it has downloaded (yt-dlp's download archive). When you ask for one again it says so, and asks whether to download it again.
## History
The History tab lists everything downloaded, newest first. Find (with Clear) searches it. Play, Open folder and Download again work on the picked one; Remove from history takes it off the list but keeps the file.
## When something goes wrong
The app explains in plain words when a video can't be downloaded: it's private, it's been removed, it's for members only, it's age-restricted, it's a live stream that hasn't started, or the internet dropped. Age-restricted videos, and the "confirm you're not a bot" message, need you signed in: see the Signing in page.
If downloads that used to work start failing, press Update yt-dlp now in Settings.

=== Signing in
## When you need it
Most videos don't need it. Age-restricted and members-only videos, and YouTube's "confirm you're not a bot" check, do. For those, the app signs in with a cookies file: a cookies.txt (Netscape format) that you export from your own browser. It's off to start with.
The add-on to use is Get cookies.txt LOCALLY. It's free, open source, and makes the file on your PC without sending anything anywhere. Settings, Sign in to YouTube, has buttons that open it for Chrome or Edge, and for Firefox.
## Setting it up
1. Install Get cookies.txt LOCALLY in your browser.
2. Sign in to youtube.com, ideally with a spare Google account rather than your main one.
3. With youtube.com open, click the add-on and press Export. It saves a cookies.txt (Netscape format).
4. Move the file somewhere private. In YouTube Downloader, open Settings, press Cookies file..., pick it, and press Save.
5. Press Test cookies to check it works. It looks inside the file on this PC (are YouTube's sign-in cookies there, and in date?), then asks YouTube, through yt-dlp, for your Watch later list, which only shows when you're signed in. It says Signed in OK, Signed out (export a new one), or Couldn't check (no internet or a yt-dlp problem). Nothing from the file is shown or logged.
## Keep the file private
Keep the file private: it's your YouTube sign-in. Never share it, email it or put it online. The app keeps only where the file is, in its settings on this PC; it never copies the file or writes what's in it to its log. If YouTube says the cookies have run out (it changes them now and then), export a new file and pick it again.

=== More
## Settings
- Where downloads go (Downloads\YouTube to start with).
- The file name (yt-dlp's pattern, %(title)s.%(ext)s to start with: Default puts it back).
- A folder for each playlist, and how many downloads at once.
- How subtitles are saved (Inside the video, or A .srt file beside the video) and whether YouTube's automatic subtitles are used when there are no proper ones (Automatic ones when there are no others).
- Signing in with a cookies file.
- Where yt-dlp, FFmpeg and Deno are. Find it again (beside yt-dlp or FFmpeg) forgets the file you picked and looks in the usual places again.
- Save keeps the window open, so you can check what you changed; Close shuts it.
## Keys
- Enter in the link box looks it up.
- Ctrl+L goes to the link box, Ctrl+F to Find.
- In Downloads, Delete removes the picked downloads, Space pauses or resumes them.
## Look
The Look button switches between Light, Dark and the same as Windows, from the next start.
## What's sent over the internet
yt-dlp talks to YouTube to look up and download videos. The app fetches video pictures from YouTube, and checks yt-dlp's page on GitHub once a day for a newer version. If you pick a cookies file, yt-dlp reads it on this PC and sends those YouTube cookies to YouTube only. Nothing about you is sent anywhere else. Your settings, history and the pictures it keeps stay on this PC.
This app is not made by, or connected with, YouTube or Google.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)
    $w = New-XamlWindow $x $Owner
    $w.Title = "$script:AppName Help"
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}


#region CORE
# ---------------------------------------------------------------------------
#  The parts in C#: videos and look-ups, running yt-dlp in the background,
#  reading its progress, the download archive and the pictures.
# ---------------------------------------------------------------------------
if (-not ('YtCore.Item' -as [type])) {
    Add-Type -ReferencedAssemblies System.Core, System.Web.Extensions -TypeDefinition @'
using System;
using System.Collections;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;

namespace YtCore
{
    public abstract class Notify : INotifyPropertyChanged
    {
        public event PropertyChangedEventHandler PropertyChanged;
        protected void Changed(string name)
        {
            PropertyChangedEventHandler h = PropertyChanged;
            if (h != null) h(this, new PropertyChangedEventArgs(name));
        }
    }

    // One video: from a look-up, a playlist or channel, the queue, or the history.
    public class Item : Notify
    {
        public Item()
        {
            Id = ""; Title = ""; Channel = ""; Url = ""; Playlist = ""; ThumbUrl = ""; File = ""; Kind = ""; Quality = "";
            GotAt = DateTime.MinValue;
        }
        public string Id { get; set; }
        public string Title { get; set; }
        public string Channel { get; set; }
        public string Url { get; set; }
        public string Playlist { get; set; }      // the playlist or channel it was listed in ("" for one video)
        public string ThumbUrl { get; set; }
        public int Seconds { get; set; }
        public int Index { get; set; }            // its number in the playlist
        public bool Unavailable { get; set; }     // [Private video], [Deleted video]
        public bool Live { get; set; }            // a live stream or premiere that hasn't finished
        // History only
        public string File { get; set; }
        public DateTime GotAt { get; set; }
        public string Kind { get; set; }          // Video or Audio
        public string Quality { get; set; }

        public string Length { get { return Format.Length(Seconds); } }
        public string Sub
        {
            get
            {
                var parts = new List<string>();
                if (Channel != "") parts.Add(Channel);
                if (Seconds > 0) parts.Add(Format.Length(Seconds));
                if (Live) parts.Add("live or not started yet");
                if (Unavailable) parts.Add("can't be downloaded");
                return string.Join("  ·  ", parts);
            }
        }
        public string When
        {
            get
            {
                if (GotAt == DateTime.MinValue) return "";
                string w = (Kind == "Audio" ? "MP3" : "MP4") + "  ·  downloaded " + Format.Day(GotAt) + " " + GotAt.ToString("HH:mm");
                if (File == "") return w;
                return w + (FileThere ? "" : "  ·  the file isn't there any more");
            }
        }
        public bool FileThere { get { try { return File != "" && System.IO.File.Exists(File); } catch { return false; /* deliberate: a bad path counts as "not there" */ } } }
        public string Tip
        {
            get
            {
                var sb = new StringBuilder(Title);
                if (Channel != "") sb.Append("\n").Append(Channel);
                if (File != "") sb.Append("\n\n").Append(File);
                else if (Url != "") sb.Append("\n\n").Append(Url);
                return sb.ToString();
            }
        }

        bool ticked; public bool Ticked { get { return ticked; } set { if (ticked != value) { ticked = value; Changed("Ticked"); } } }
        bool got; public bool Got { get { return got; } set { if (got != value) { got = value; Changed("Got"); } } }
        bool queued; public bool Queued { get { return queued; } set { if (queued != value) { queued = value; Changed("Queued"); } } }

        // The pictures: a file path, asked for the first time WPF shows the row, then fetched in the
        // background and kept on disk. Paths (not images) so a long list doesn't hold thousands of pictures.
        string thumbPath, bigPath; int thumbAsked, bigAsked;
        public string BigUrl { get { return ThumbUrl.Contains("/mqdefault.") ? ThumbUrl.Replace("/mqdefault.", "/hqdefault.") : ThumbUrl; } }
        public string ThumbPath
        {
            get
            {
                if (thumbPath == null && ThumbUrl != "" && Interlocked.Exchange(ref thumbAsked, 1) == 0) Thumbs.Ask(this, false);
                return thumbPath;
            }
        }
        public string BigPath
        {
            get
            {
                if (bigPath == null && ThumbUrl != "" && Interlocked.Exchange(ref bigAsked, 1) == 0) Thumbs.Ask(this, true);
                return bigPath ?? thumbPath;
            }
        }
        internal void SetThumb(string path, bool big)
        {
            if (big) { bigPath = path; Changed("BigPath"); }
            else { thumbPath = path; Changed("ThumbPath"); if (bigPath == null) Changed("BigPath"); }
        }
        public void Refresh() { Changed("When"); Changed("Sub"); Changed("Got"); }

        public static string ThumbFor(string id, string localDir)
        {
            if (id == "") return "";
            if (localDir != "")
            {
                foreach (string ext in new[] { ".png", ".jpg" })
                {
                    string f = Path.Combine(localDir, id + ext);
                    if (System.IO.File.Exists(f)) return new Uri(f).AbsoluteUri;
                }
                return "";
            }
            return "https://i.ytimg.com/vi/" + id + "/mqdefault.jpg";
        }
    }

    public static class Format
    {
        // YouTube's way: 3:45, 1:02:03
        public static string Length(int s)
        {
            if (s <= 0) return "";
            var t = TimeSpan.FromSeconds(s);
            if (t.TotalHours >= 1) return ((int)t.TotalHours) + ":" + t.Minutes.ToString("00") + ":" + t.Seconds.ToString("00");
            return t.Minutes + ":" + t.Seconds.ToString("00");
        }
        public static string Day(DateTime d)
        {
            DateTime t = DateTime.Today;
            if (d.Date == t) return "today";
            if (d.Date == t.AddDays(-1)) return "yesterday";
            return d.ToString(d.Year == t.Year ? "ddd d MMM" : "d MMM yyyy");
        }
        public static string Size(double bytes)
        {
            double mb = bytes / 1048576.0;
            if (mb >= 1000) return (mb / 1024).ToString("0.0", CultureInfo.InvariantCulture) + " GB";
            if (mb >= 10) return mb.ToString("0", CultureInfo.InvariantCulture) + " MB";
            if (mb < 0.1) return Math.Max(1, Math.Round(bytes / 1024.0)).ToString("0", CultureInfo.InvariantCulture) + " KB";
            return mb.ToString("0.0", CultureInfo.InvariantCulture) + " MB";
        }
        public static string Left(double seconds)
        {
            if (seconds < 60) return "under a minute left";
            if (seconds < 3600) return Math.Ceiling(seconds / 60) + " min left";
            return Math.Floor(seconds / 3600) + "h " + Math.Ceiling((seconds % 3600) / 60) + "m left";
        }
    }

    // Picture loader: a few at a time, kept on disk so they're there at once next time.
    public static class Thumbs
    {
        public static string Dir = "";
        static readonly ConcurrentQueue<KeyValuePair<Item, bool>> todo = new ConcurrentQueue<KeyValuePair<Item, bool>>();
        static int running;
        const int Max = 6;

        public static void Ask(Item p, bool big) { todo.Enqueue(new KeyValuePair<Item, bool>(p, big)); Pump(); }
        static void Pump()
        {
            while (true)
            {
                int r = running;
                if (r >= Max || todo.IsEmpty) return;
                if (Interlocked.CompareExchange(ref running, r + 1, r) != r) continue;
                ThreadPool.QueueUserWorkItem(delegate
                {
                    try
                    {
                        KeyValuePair<Item, bool> kv;
                        while (todo.TryDequeue(out kv)) Load(kv.Key, kv.Value);
                    }
                    finally { Interlocked.Decrement(ref running); }
                    if (!todo.IsEmpty) Pump();
                });
            }
        }
        public static string FileFor(string url)
        {
            using (var sha = SHA1.Create())
            {
                byte[] h = sha.ComputeHash(Encoding.UTF8.GetBytes(url));
                return Path.Combine(Dir, BitConverter.ToString(h).Replace("-", "").Substring(0, 20).ToLowerInvariant() + ".jpg");
            }
        }
        static void Load(Item p, bool big)
        {
            try
            {
                string url = big ? p.BigUrl : p.ThumbUrl;
                if (url.StartsWith("file:", StringComparison.OrdinalIgnoreCase))
                {
                    string local = new Uri(url).LocalPath;
                    if (System.IO.File.Exists(local)) p.SetThumb(local, big);
                    return;
                }
                if (Dir == "") return;
                string f = FileFor(url);
                if (!System.IO.File.Exists(f))
                {
                    byte[] bytes = Web.GetBytes(url, 15000);
                    if (bytes == null || bytes.Length < 100) return;
                    string tmp = f + ".part";
                    System.IO.File.WriteAllBytes(tmp, bytes);
                    if (!System.IO.File.Exists(f)) System.IO.File.Move(tmp, f); else System.IO.File.Delete(tmp);
                }
                else { try { System.IO.File.SetLastWriteTime(f, DateTime.Now); } catch { /* best effort: only keeps the picture from being pruned */ } }
                p.SetThumb(f, big);
            }
            catch { /* deliberate: one picture that won't download just stays blank; too many to log */ }
        }
        public static void Prune(int days)
        {
            try
            {
                if (Dir == "" || !Directory.Exists(Dir)) return;
                DateTime old = DateTime.Now.AddDays(-days);
                foreach (var f in new DirectoryInfo(Dir).GetFiles()) if (f.LastWriteTime < old || f.Name.EndsWith(".part")) { try { f.Delete(); } catch { /* best effort: a picture in use is pruned next time */ } }
            }
            catch { /* best effort: tidying old pictures; it tries again next start */ }
        }
    }

    public static class Web
    {
        public static string UserAgent = "YouTube-Downloader";
        public static byte[] GetBytes(string url, int timeoutMs)
        {
            var r = (HttpWebRequest)WebRequest.Create(url);
            r.UserAgent = UserAgent;
            r.Timeout = timeoutMs; r.ReadWriteTimeout = timeoutMs;
            r.AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate;
            using (var resp = r.GetResponse())
            using (var s = resp.GetResponseStream())
            using (var ms = new MemoryStream()) { s.CopyTo(ms); return ms.ToArray(); }
        }
    }

    // A web request in the background, polled by the app's timer.
    public class Fetch
    {
        public volatile bool Done;
        public string Text = "";
        public string Error = "";
        public static Fetch Start(string url)
        {
            var f = new Fetch();
            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    if (url.StartsWith("file:", StringComparison.OrdinalIgnoreCase)) f.Text = System.IO.File.ReadAllText(new Uri(url).LocalPath);
                    else f.Text = Encoding.UTF8.GetString(Web.GetBytes(url, 20000));
                }
                catch (Exception e) { f.Error = e.Message; }
                f.Done = true;
            });
            return f;
        }
        // "2025.11.12" from a release's tag_name.
        public static string Tag(string json)
        {
            Match m = Regex.Match(json ?? "", "\"tag_name\"\\s*:\\s*\"v?([^\"]+)\"");
            return m.Success ? m.Groups[1].Value : "";
        }
    }

    // A program run in the background (no window); its lines are picked up by the app's timer.
    public class Runner
    {
        public readonly ConcurrentQueue<string> Lines = new ConcurrentQueue<string>();
        public volatile bool Done;
        public int ExitCode = -1;
        public string Error = "";
        public bool KeepLines = true;
        public readonly List<string> All = new List<string>();
        Process proc;
        public int ProcessId { get { try { return proc != null ? proc.Id : 0; } catch { return 0; /* deliberate: not started or already gone */ } } }

        // Windows command-line quoting for one argument (the way yt-dlp, a Python program, reads it back).
        public static string Quote(string a)
        {
            if (a == null) a = "";
            if (a.Length > 0 && a.IndexOfAny(new[] { ' ', '\t', '"' }) < 0) return a;
            var sb = new StringBuilder("\"");
            int bs = 0;
            foreach (char c in a)
            {
                if (c == '\\') { bs++; continue; }
                if (c == '"') { sb.Append('\\', bs * 2 + 1); sb.Append('"'); bs = 0; continue; }
                sb.Append('\\', bs); bs = 0; sb.Append(c);
            }
            sb.Append('\\', bs * 2); sb.Append('"');
            return sb.ToString();
        }
        public static string Join(string[] args) { return string.Join(" ", args.Select(Quote).ToArray()); }

        // exe can be a .ps1 (a stand-in yt-dlp for tests): it's run with Windows PowerShell.
        public static Runner Start(string exe, string[] args, string pathAdd, string workDir)
        {
            var r = new Runner();
            try
            {
                string file = exe, line = Join(args);
                if (exe.EndsWith(".ps1", StringComparison.OrdinalIgnoreCase))
                {
                    file = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe");
                    line = "-NoProfile -ExecutionPolicy Bypass -File " + Quote(exe) + " " + line;
                }
                var psi = new ProcessStartInfo(file, line);
                psi.UseShellExecute = false; psi.CreateNoWindow = true;
                psi.RedirectStandardOutput = true; psi.RedirectStandardError = true;
                psi.StandardOutputEncoding = Encoding.UTF8; psi.StandardErrorEncoding = Encoding.UTF8;
                if (workDir != "" && Directory.Exists(workDir)) psi.WorkingDirectory = workDir;
                if (pathAdd != "") psi.EnvironmentVariables["PATH"] = pathAdd + ";" + Environment.GetEnvironmentVariable("PATH");
                psi.EnvironmentVariables["PYTHONIOENCODING"] = "utf-8";
                psi.EnvironmentVariables["PYTHONUTF8"] = "1";
                var p = new Process(); p.StartInfo = psi; p.EnableRaisingEvents = true;
                int open = 2;
                DataReceivedEventHandler take = delegate(object s, DataReceivedEventArgs e)
                {
                    if (e.Data == null) { if (Interlocked.Decrement(ref open) == 0) r.Finish(); return; }
                    r.Lines.Enqueue(e.Data);
                    if (r.KeepLines) lock (r.All) r.All.Add(e.Data);
                };
                p.OutputDataReceived += take; p.ErrorDataReceived += take;
                p.Start();
                r.proc = p;
                p.BeginOutputReadLine(); p.BeginErrorReadLine();
            }
            catch (Exception e) { r.Error = e.Message; r.Done = true; }
            return r;
        }
        void Finish()
        {
            // WaitForExit() with no time would wait for this very reader to finish: a deadlock.
            try { if (proc.WaitForExit(120000)) ExitCode = proc.ExitCode; } catch { /* deliberate: ExitCode stays -1, which the app reports as a failed run */ }
            Done = true;
        }
        public string[] Take()
        {
            var list = new List<string>(); string l;
            while (Lines.TryDequeue(out l)) list.Add(l);
            return list.ToArray();
        }
        public string[] Output() { lock (All) return All.ToArray(); }
        // Stops the program and what it started (ffmpeg).
        public void Kill()
        {
            int id = ProcessId;
            if (id == 0 || Done) return;
            try
            {
                var psi = new ProcessStartInfo("taskkill.exe", "/PID " + id + " /T /F");
                psi.UseShellExecute = false; psi.CreateNoWindow = true;
                using (var k = Process.Start(psi)) k.WaitForExit(10000);
            }
            catch { try { proc.Kill(); } catch { /* best effort: the program may have ended by itself */ } }
        }
    }

    // What a look-up found: one video, or a playlist / channel and its videos.
    public class Look
    {
        public string Kind = "";          // video or playlist
        public string Title = "";
        public string Channel = "";
        public string Url = "";
        public string Id = "";
        public int Seconds;
        public int MaxHeight;
        public bool HasSubs, HasAutoSubs, Live;
        public string Error = "";
        public string NextUrl = "";       // a channel's own page: look up its Videos tab instead
        public List<Item> Items = new List<Item>();
        public string Summary
        {
            get
            {
                var parts = new List<string>();
                if (Channel != "" && Kind == "playlist") parts.Add(Channel);
                if (Kind == "playlist") parts.Add(Items.Count + (Items.Count == 1 ? " video" : " videos"));
                return string.Join("  ·  ", parts);
            }
        }
    }

    public static class Info
    {
        static string S(Dictionary<string, object> d, string k)
        {
            object v; if (d == null || !d.TryGetValue(k, out v) || v == null) return "";
            return Convert.ToString(v, CultureInfo.InvariantCulture);
        }
        static double N(Dictionary<string, object> d, string k)
        {
            object v; if (d == null || !d.TryGetValue(k, out v) || v == null) return 0;
            try { return Convert.ToDouble(v, CultureInfo.InvariantCulture); } catch { return 0; /* deliberate: a field yt-dlp left odd counts as 0 */ }
        }
        static IEnumerable<object> A(Dictionary<string, object> d, string k)
        {
            object v; if (d == null || !d.TryGetValue(k, out v) || v == null) return new object[0];
            var e = v as IEnumerable; if (e == null || v is string) return new object[0];
            return e.Cast<object>();
        }
        static bool HasEnglish(Dictionary<string, object> d, string k)
        {
            object v; if (d == null || !d.TryGetValue(k, out v)) return false;
            var subs = v as Dictionary<string, object>;
            if (subs == null) return false;
            return subs.Keys.Any(x => x == "en" || x.StartsWith("en-", StringComparison.OrdinalIgnoreCase));
        }
        static bool IsLive(string status) { return status == "is_live" || status == "is_upcoming" || status == "post_live"; }
        public static bool IsVideoId(string s) { return Regex.IsMatch(s ?? "", "^[A-Za-z0-9_-]{11}$"); }

        // yt-dlp -J --flat-playlist output (the one line of JSON among its other lines).
        public static Look Parse(string[] lines, string thumbDir)
        {
            var look = new Look();
            string json = null;
            foreach (string l in lines) { if (l != null && l.StartsWith("{")) { json = l; break; } }
            if (json == null) { look.Error = Explain.FromLines(lines); return look; }
            Dictionary<string, object> d;
            try
            {
                var js = new JavaScriptSerializer(); js.MaxJsonLength = int.MaxValue; js.RecursionLimit = 200;
                d = js.DeserializeObject(json) as Dictionary<string, object>;
            }
            catch (Exception e) { look.Error = "yt-dlp's answer couldn't be read (" + e.Message + ")."; return look; }
            if (d == null) { look.Error = "yt-dlp didn't say anything about this link."; return look; }
            string type = S(d, "_type");
            look.Title = S(d, "title");
            look.Channel = S(d, "channel"); if (look.Channel == "") look.Channel = S(d, "uploader");
            look.Url = S(d, "webpage_url"); if (look.Url == "") look.Url = S(d, "original_url");
            look.Id = S(d, "id");
            if (type == "playlist")
            {
                look.Kind = "playlist";
                int n = 0;
                var tabs = new List<string>();
                foreach (object o in A(d, "entries"))
                {
                    var e = o as Dictionary<string, object>;
                    if (e == null) continue;
                    if (S(e, "ie_key") == "YoutubeTab" || S(e, "_type") == "playlist") { tabs.Add(S(e, "url")); continue; }
                    string id = S(e, "id");
                    var it = new Item();
                    it.Id = id;
                    it.Title = S(e, "title"); if (it.Title == "") it.Title = id;
                    it.Channel = S(e, "channel"); if (it.Channel == "") it.Channel = S(e, "uploader"); if (it.Channel == "") it.Channel = look.Channel;
                    it.Seconds = (int)Math.Round(N(e, "duration"));
                    it.Url = IsVideoId(id) ? "https://www.youtube.com/watch?v=" + id : S(e, "url");
                    it.Playlist = look.Title;
                    it.Index = ++n;
                    it.ThumbUrl = IsVideoId(id) ? Item.ThumbFor(id, thumbDir) : "";
                    it.Unavailable = Regex.IsMatch(it.Title, @"^\[(Private|Deleted|Unavailable)[^\]]*\]$", RegexOptions.IgnoreCase) || S(e, "availability") == "subscriber_only" || S(e, "availability") == "premium_only";
                    it.Live = IsLive(S(e, "live_status"));
                    it.Ticked = !it.Unavailable && !it.Live;
                    look.Items.Add(it);
                }
                if (look.Items.Count == 0 && tabs.Count > 0)
                    look.NextUrl = tabs.FirstOrDefault(t => t.EndsWith("/videos")) ?? tabs[0];
                return look;
            }
            look.Kind = "video";
            look.Seconds = (int)Math.Round(N(d, "duration"));
            look.Live = IsLive(S(d, "live_status"));
            foreach (object o in A(d, "formats"))
            {
                var f = o as Dictionary<string, object>;
                if (f == null || S(f, "vcodec") == "none") continue;
                // The shorter side, as yt-dlp counts it: a tall Shorts video (1080 x 1920) is 1080p.
                int h = (int)N(f, "height"), w = (int)N(f, "width");
                if (w > 0 && w < h) h = w;
                if (h > look.MaxHeight) look.MaxHeight = h;
            }
            look.HasSubs = HasEnglish(d, "subtitles");
            look.HasAutoSubs = HasEnglish(d, "automatic_captions");
            var one = new Item();
            one.Id = look.Id; one.Title = look.Title; one.Channel = look.Channel; one.Seconds = look.Seconds; one.Live = look.Live;
            one.Url = IsVideoId(look.Id) && (look.Url == "" || look.Url.Contains("youtube.com") || look.Url.Contains("youtu.be")) ? "https://www.youtube.com/watch?v=" + look.Id : look.Url;
            one.ThumbUrl = IsVideoId(look.Id) ? Item.ThumbFor(look.Id, thumbDir) : "";
            if (one.ThumbUrl == "" && thumbDir == "") { string t = S(d, "thumbnail"); if (t.EndsWith(".jpg") || t.Contains(".jpg?")) one.ThumbUrl = t; }
            one.Ticked = true;
            look.Items.Add(one);
            return look;
        }
    }

    // yt-dlp's errors, said in plain words.
    public static class Explain
    {
        public static string Problem(string line)
        {
            string t = Regex.Replace(line ?? "", @"^(ERROR|WARNING):\s*(\[[^\]]+\]\s*)?([A-Za-z0-9_-]{11}:\s*)?", "").Trim();
            string l = t.ToLowerInvariant();
            if (l.Contains("private video")) return "This video is private: only people the owner chose can watch it.";
            if (l.Contains("confirm your age") || l.Contains("age-restricted") || l.Contains("inappropriate for some users"))
                return "This video is age-restricted, so YouTube needs you signed in. In Settings, under Sign in to YouTube, pick a cookies file (Help says how to make one with Get cookies.txt LOCALLY).";
            if (l.Contains("not a bot")) return "YouTube wants to check you're not a robot. In Settings, under Sign in to YouTube, pick a cookies file (Help says how), or try again later.";
            if (l.Contains("members-only") || l.Contains("join this channel") || l.Contains("subscriber_only")) return "This video is for the channel's paying members only.";
            if (l.Contains("premieres in") || l.Contains("live event will begin") || l.Contains("this live event")) return "This is a live stream or premiere that hasn't started yet. Try again once it has finished.";
            if (l.Contains("removed by the uploader") || l.Contains("has been removed") || l.Contains("account associated with this video has been terminated")) return "This video has been taken down, so it can't be downloaded.";
            if (l.Contains("copyright")) return "YouTube has blocked this video because of a copyright claim.";
            if (l.Contains("not available in your country") || l.Contains("blocked it in your country") || l.Contains("geo restrict") || l.Contains("geo-restrict")) return "This video isn't available in your country.";
            if (l.Contains("video unavailable") || l.Contains("this video is unavailable") || l.Contains("does not exist")) return "YouTube says this video isn't available (it may have been removed, or the link is wrong).";
            if (l.Contains("unsupported url") || l.Contains("is not a valid url")) return "That doesn't look like a link yt-dlp can download. Copy the video's link from the address bar or from Share, Copy link.";
            if (l.Contains("requested format is not available")) return "The quality you picked isn't there for this video. Pick Best and try again.";
            if (l.Contains("ffmpeg") && (l.Contains("not found") || l.Contains("not installed"))) return "FFmpeg is needed to put the picture and sound together (and to make MP3s), and it wasn't found. Install it from the bar at the top or in Settings.";
            if (l.Contains("http error 403") || l.Contains("forbidden")) return "YouTube refused the download. This usually means yt-dlp needs updating: press Update yt-dlp now in Settings, then try again.";
            if (l.Contains("http error 429") || l.Contains("too many requests")) return "YouTube says too many downloads have been asked for. Wait a while (an hour or so) and try again.";
            if (l.Contains("getaddrinfo") || l.Contains("timed out") || l.Contains("unable to download webpage") || l.Contains("connection") || l.Contains("network") || l.Contains("urlopen error"))
                return "The internet connection dropped or YouTube couldn't be reached. Check you're online, then try again.";
            if (l.Contains("cookies are no longer valid") || l.Contains("have likely been rotated") || (l.Contains("cookies") && (l.Contains("expired") || l.Contains("invalid"))))
                return "The YouTube sign-in in your cookies file has run out (YouTube changes it now and then, often when you use that account in the browser). Export a new cookies.txt with Get cookies.txt LOCALLY and pick it in Settings with Cookies file....";
            if (l.Contains("netscape format") || (l.Contains("cookies") && l.Contains("no such file")))
                return "The cookies file can't be used: it's missing or isn't a cookies.txt in Netscape format. Export it again with Get cookies.txt LOCALLY and pick it in Settings (see Help).";
            if (l.Contains("cookies") && (l.Contains("could not") || l.Contains("failed") || l.Contains("permission") || l.Contains("decrypt")))
                return "The cookies file couldn't be read. Export it again with Get cookies.txt LOCALLY, pick it in Settings, and try again.";
            if (l.Contains("no space left") || l.Contains("disk full")) return "The drive is full. Free some space, or pick another folder in Settings.";
            if (l.Contains("permission denied") || l.Contains("access is denied")) return "The file couldn't be saved there (Windows didn't allow it). Pick another folder in Settings.";
            if (l.Contains("sign in")) return "YouTube needs you signed in for this one. In Settings, under Sign in to YouTube, pick a cookies file (Help says how to make one with Get cookies.txt LOCALLY).";
            return t;
        }
        public static string FromLines(string[] lines)
        {
            string last = "";
            foreach (string l in lines)
            {
                if (l == null) continue;
                if (l.Contains("cookies are no longer valid")) return Problem(l);
                if (l.StartsWith("ERROR:")) last = l;
            }
            if (last != "") return Problem(last);
            return "yt-dlp didn't find anything at that link.";
        }
    }

    // yt-dlp's download archive: "youtube <id>" for every video downloaded.
    public static class Archive
    {
        static HashSet<string> ids = new HashSet<string>();
        public static int Count { get { return ids.Count; } }
        // The last problem reading or rewriting the archive file ("" when none); the app writes it to its log.
        public static string LastError = "";
        public static void Load(string path)
        {
            LastError = "";
            var set = new HashSet<string>();
            try
            {
                if (System.IO.File.Exists(path))
                    foreach (string l in System.IO.File.ReadAllLines(path))
                    {
                        string[] p = l.Trim().Split(new[] { ' ' }, 2);
                        if (p.Length == 2) set.Add(p[1].Trim());
                    }
            }
            catch (Exception e) { LastError = "The download archive couldn't be read: " + e.Message; }
            ids = set;
        }
        public static bool Has(string id) { return id != "" && ids.Contains(id); }
        public static void Add(string id) { if (id != "") ids.Add(id); }
        // Takes a video out of the archive, so yt-dlp downloads it again.
        public static void Forget(string path, string id)
        {
            LastError = "";
            try
            {
                if (!System.IO.File.Exists(path)) return;
                var keep = System.IO.File.ReadAllLines(path).Where(l => { string[] p = l.Trim().Split(new[] { ' ' }, 2); return !(p.Length == 2 && p[1].Trim() == id); }).ToArray();
                System.IO.File.WriteAllLines(path, keep);
                ids.Remove(id);
            }
            catch (Exception e) { LastError = "The download archive couldn't be changed for " + id + ": " + e.Message; }
        }
    }

    // One download in the queue.
    public class Job : Notify
    {
        public Item Item { get; set; }      // a property, so the list can show its picture
        public string Kind = "Video";      // Video or Audio
        public string Quality = "Best";
        public bool Subs, Thumb, Again, CookiesRanOut;
        public string Folder = "";
        public string PrintFile = "";      // yt-dlp writes the finished file's path here
        public Runner Runner;
        public DateTime Started = DateTime.MinValue;
        public readonly List<string> Log = new List<string>();
        public readonly List<string> Dest = new List<string>();
        public string LastProblem = "";
        public bool AlreadyGot, Stopping;
        public string StopAs = "";         // Paused or Cancelled, while it's being stopped

        public string Name { get { return Item.Title; } }
        public string Format_
        {
            get
            {
                string q = Quality == "Best" ? "best quality" : (Kind == "Audio" ? Quality + "k" : Quality + "p");
                return (Kind == "Audio" ? "MP3" : "MP4") + ", " + q + (Subs && Kind != "Audio" ? ", subtitles" : "");
            }
        }
        public string Sub { get { return Item.Channel == "" ? Format_ : Item.Channel + "  ·  " + Format_; } }

        string state = "Waiting";
        // Waiting, Downloading, Finishing, Paused, Done, Failed, Cancelled
        public string State { get { return state; } set { if (state != value) { state = value; Changed("State"); Changed("Active"); Changed("Finished"); Changed("IsDone"); Changed("IsBad"); } } }
        public bool Active { get { return state == "Downloading" || state == "Finishing"; } }
        public bool Finished { get { return state == "Done" || state == "Failed" || state == "Cancelled"; } }
        public bool IsDone { get { return state == "Done"; } }
        public bool IsBad { get { return state == "Failed"; } }

        string detail = "Waiting"; public string Detail { get { return detail; } set { if (detail != value) { detail = value; Changed("Detail"); } } }
        double percent; public double Percent { get { return percent; } set { if (Math.Abs(percent - value) > 0.01) { percent = value; Changed("Percent"); } } }
        string file = ""; public string File { get { return file; } set { file = value ?? ""; Changed("File"); } }

        // --progress-template "download:YTDL|status|downloaded|total|estimate|speed|eta"
        public const string Template = "download:YTDL|%(progress.status)s|%(progress.downloaded_bytes)s|%(progress.total_bytes)s|%(progress.total_bytes_estimate)s|%(progress.speed)s|%(progress.eta)s";
        static double Num(string s) { double d; return double.TryParse(s, NumberStyles.Float, CultureInfo.InvariantCulture, out d) ? d : -1; }
        static readonly Regex Merger = new Regex("^\\[Merger\\] Merging formats into \"(.+)\"$");
        static readonly Regex Dst = new Regex(@"^\[(download|ExtractAudio)\] Destination: (.+)$");
        static readonly Regex Had = new Regex(@"^\[download\] (.+) has already been downloaded");

        // Reads one line of yt-dlp's output.
        public void Read(string line)
        {
            if (line == null) return;
            string l = line.TrimEnd();
            if (l.Trim() == "") return;
            if (l.StartsWith("YTDL|"))
            {
                string[] p = l.Split('|');
                if (p.Length < 7) return;
                double got = Num(p[2]), total = Num(p[3]), est = Num(p[4]), speed = Num(p[5]), eta = Num(p[6]);
                if (total <= 0) total = est;
                double pc = total > 0 && got >= 0 ? Math.Min(100, got * 100 / total) : 0;
                if (p[1] == "finished") pc = 100;
                bool second = Dest.Count >= 2 && Kind != "Audio";
                double all = Kind == "Audio" ? pc : (second ? 85 + pc * 0.15 : pc * 0.85);
                State = "Downloading";
                Percent = Math.Max(Percent, all);
                var parts = new List<string>();
                parts.Add(Math.Floor(Percent).ToString("0") + "%");
                if (total > 0 && got >= 0) parts.Add(Format.Size(got) + " of " + Format.Size(total));
                if (speed > 0) parts.Add(Format.Size(speed) + "/s");
                if (eta >= 0 && p[1] != "finished") parts.Add(Format.Left(eta));
                if (second) parts.Add("getting the sound");
                Detail = string.Join("  ·  ", parts);
                return;
            }
            if (Log.Count < 3000) Log.Add(l);
            Match m = Dst.Match(l);
            if (m.Success)
            {
                if (m.Groups[1].Value == "ExtractAudio") { State = "Finishing"; Percent = 100; Detail = "Making the MP3..."; File = m.Groups[2].Value; return; }
                Dest.Add(m.Groups[2].Value);
                State = "Downloading";
                if (Detail == "Starting..." || Detail == "Waiting") Detail = "Downloading...";
                return;
            }
            m = Merger.Match(l);
            if (m.Success) { State = "Finishing"; Percent = 100; Detail = "Putting the picture and sound together..."; File = m.Groups[1].Value; return; }
            m = Had.Match(l);
            if (m.Success) { File = m.Groups[1].Value; return; }
            if (l.Contains("has already been recorded in the archive")) { AlreadyGot = true; return; }
            if (l.StartsWith("[EmbedSubtitle]")) { State = "Finishing"; Percent = 100; Detail = "Putting the subtitles in..."; return; }
            if (l.StartsWith("[EmbedThumbnail]") || l.StartsWith("[ThumbnailsConvertor]")) { State = "Finishing"; Percent = 100; Detail = "Adding the cover picture..."; return; }
            if (l.StartsWith("[Metadata]") || l.StartsWith("[FixupM3u8]") || l.StartsWith("[FixupDuplicateMoov]") || l.StartsWith("[VideoConvertor]") || l.StartsWith("[SubtitlesConvertor]"))
            { State = "Finishing"; Percent = 100; Detail = "Finishing off..."; return; }
            if (l.StartsWith("[info] Writing video subtitles") || l.StartsWith("[info] Downloading subtitles")) { Detail = "Getting the subtitles..."; return; }
            if (l.Contains("cookies are no longer valid")) { CookiesRanOut = true; return; }
            if (l.StartsWith("ERROR:")) { LastProblem = CookiesRanOut ? Explain.Problem("cookies are no longer valid") : Explain.Problem(l); return; }
        }
    }

    public static class Version
    {
        // "2025.11.12", "2025.11.12.1" -> comparable
        public static System.Version Parse(string s)
        {
            Match m = Regex.Match(s ?? "", @"(\d+)\.(\d+)\.(\d+)(?:\.(\d+))?");
            if (!m.Success) return new System.Version(0, 0);
            return new System.Version(int.Parse(m.Groups[1].Value), int.Parse(m.Groups[2].Value), int.Parse(m.Groups[3].Value), m.Groups[4].Success ? int.Parse(m.Groups[4].Value) : 0);
        }
        public static bool Newer(string latest, string have) { return Parse(latest) > Parse(have) && Parse(have) > new System.Version(0, 0); }
    }
}
'@
}
#endregion CORE

#region TOOLS
# ---------------------------------------------------------------------------
#  yt-dlp, FFmpeg and Deno: finding them, installing them with winget,
#  keeping yt-dlp up to date.
# ---------------------------------------------------------------------------
$script:WingetIds = @{ 'yt-dlp' = 'yt-dlp.yt-dlp'; 'ffmpeg' = 'Gyan.FFmpeg'; 'deno' = 'DenoLand.Deno' }
$script:ToolNames = @{ 'yt-dlp' = 'yt-dlp'; 'ffmpeg' = 'FFmpeg'; 'deno' = 'Deno' }

function Find-Exe {
    <# Where a program is: the test override, the folder picked in Settings, PATH, winget's links and
       package folders, then the usual places. $null when it isn't found. #>
    param([string]$Name, [string]$Saved, [string]$Override)
    if ($Override) {
        if ($Override -eq 'none') { return $null }
        if (Test-Path -LiteralPath $Override -PathType Leaf) { return $Override }
        return $null
    }
    if ($Saved -and (Test-Path -LiteralPath $Saved -PathType Leaf)) { return $Saved }
    $c = Get-Command "$Name.exe" -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    $links = Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Links\$Name.exe"
    if (Test-Path -LiteralPath $links) { return $links }
    $id = $script:WingetIds[$Name]
    foreach ($root in (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'), (Join-Path $env:ProgramFiles 'WinGet\Packages')) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        foreach ($pkg in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "$($id)_*" })) {
            $hit = Get-ChildItem -LiteralPath $pkg.FullName -Recurse -Depth 4 -Filter "$Name.exe" -File -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($hit) { return $hit.FullName }
        }
    }
    foreach ($p in (Join-Path $env:ProgramFiles "$Name\bin\$Name.exe"), "C:\$Name\bin\$Name.exe", (Join-Path $env:USERPROFILE ".deno\bin\$Name.exe")) {
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return $null
}

function Find-Tools {
    $script:Ytdlp  = Find-Exe 'yt-dlp' $script:Settings.YtdlpPath $env:YTD_YTDLP
    $script:Ffmpeg = Find-Exe 'ffmpeg' $script:Settings.FfmpegPath $env:YTD_FFMPEG
    $script:Deno   = Find-Exe 'deno' '' $env:YTD_DENO
    Write-AppLog "Tools: yt-dlp=$($script:Ytdlp) ffmpeg=$($script:Ffmpeg) deno=$($script:Deno)"
}

function Get-PathAdd {
    <# Folders put in front of PATH for yt-dlp, so it finds FFmpeg and Deno even when Windows' PATH
       hasn't caught up with a fresh winget install. #>
    $dirs = @()
    foreach ($p in $script:Ffmpeg, $script:Deno) { if ($p) { $dirs += Split-Path -Parent $p } }
    $links = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links'
    if (Test-Path -LiteralPath $links) { $dirs += $links }
    return (($dirs | Select-Object -Unique) -join ';')
}

function Start-Ytdlp([string[]]$Arguments) {
    return [YtCore.Runner]::Start([string]$script:Ytdlp, $Arguments, (Get-PathAdd), $script:DataDir)
}

function Get-CookieArgs {
    <# The sign-in yt-dlp is given: the cookies file picked in Settings, if any.
       Only the file's path is passed on; the app never copies the file or logs what's in it. #>
    if ($script:Settings.CookiesFile) { return @('--cookies', [string]$script:Settings.CookiesFile) }
    return @()
}

function Get-CookieProblem {
    <# Plain words when the cookies file picked in Settings has gone (moved, renamed or deleted). #>
    $file = [string]$script:Settings.CookiesFile
    if ($file -and -not (Test-Path -LiteralPath $file -PathType Leaf)) {
        return "The cookies file picked in Settings isn't there any more (it may have been moved or deleted). In Settings, pick it again with Cookies file..., or press Clear to stop using one."
    }
    return ''
}

function Test-CookiesFile([string]$Path) {
    <# Does it look like a Netscape cookies.txt with YouTube in it? Reads only enough to tell; nothing is kept. #>
    try {
        $lines = @(Get-Content -LiteralPath $Path -TotalCount 400 -ErrorAction Stop)
        $netscape = ($lines | Select-Object -First 3) -match '^#\s*(Netscape\s+)?HTTP Cookie File'
        $rows = @($lines | Where-Object { $_ -notmatch '^\s*(#(?!HttpOnly_)|$)' -and ($_ -split "`t").Count -ge 7 })
        $youtube = @($rows | Where-Object { $_ -match '^(#HttpOnly_)?\.?(www\.)?youtube\.com\t' })
        if (-not $netscape -and -not $rows.Count) { return 'That file isn''t a cookies.txt in Netscape format. Export it again with Get cookies.txt LOCALLY (see Help).' }
        if (-not $youtube.Count) { return 'That cookies file has no YouTube cookies in it. Open youtube.com, signed in, then export cookies.txt again from that tab.' }
        return ''
    } catch { return "The cookies file couldn't be read: $($_.Exception.Message)" }
}

function Test-CookiesSignIn([string]$Path) {
    <# Looks inside the cookies file, on this PC only: are YouTube's sign-in cookies there, and still in date?
       Nothing from the file is kept, shown or logged. #>
    $basic = Test-CookiesFile $Path
    if ($basic) { return [pscustomobject]@{ Ok = $false; Text = $basic } }
    $names = @('SID', 'HSID', 'SSID', 'APISID', 'SAPISID', '__Secure-1PSID', '__Secure-3PSID', '__Secure-1PAPISID', '__Secure-3PAPISID', 'LOGIN_INFO')
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $login = @(Get-Content -LiteralPath $Path -ErrorAction SilentlyContinue | ForEach-Object {
        $p = $_ -split "`t"
        if ($p.Count -ge 7 -and $p[0] -match '^(#HttpOnly_)?\.?(www\.)?youtube\.com$' -and $names -contains $p[5]) {
            $exp = 0.0; [void][double]::TryParse($p[4], [ref]$exp); $exp
        }
    })
    if (-not $login.Count) {
        return [pscustomobject]@{ Ok = $false; Text = 'Signed out: this file has YouTube cookies but no sign-in (you weren''t signed in to YouTube when it was exported). Sign in on youtube.com, then export it again with Get cookies.txt LOCALLY.' }
    }
    if (-not @($login | Where-Object { $_ -eq 0 -or $_ -gt $now }).Count) {
        return [pscustomobject]@{ Ok = $false; Text = 'Signed out: the sign-in in this file has expired. Export a new one with Get cookies.txt LOCALLY, then pick it again.' }
    }
    return [pscustomobject]@{ Ok = $true; Text = '' }
}

function Start-CookieTest([string]$Path) {
    <# Asks YouTube, through yt-dlp, for your Watch later list: it's only there when you're signed in. #>
    $a = @('--no-update', '--color', 'never', '--flat-playlist', '--playlist-items', '1', '-J', '--cookies', $Path, $script:SignInCheckUrl)
    $script:CookieRun = [pscustomobject]@{ Runner = (Start-Ytdlp $a); Started = Get-Date }
    Write-AppLog 'Cookies test started'
}

function Get-CookieTestResult {
    <# What yt-dlp's answer means: Ok (signed in), Out (signed out) or Unknown (couldn't tell). #>
    param([string[]]$Lines, [int]$ExitCode, [string]$StartError, [switch]$TimedOut)
    if ($StartError) { return [pscustomobject]@{ State = 'Unknown'; Text = "Couldn't check: yt-dlp didn't start ($StartError)." } }
    if ($TimedOut) { return [pscustomobject]@{ State = 'Unknown'; Text = 'Couldn''t check: YouTube took too long to answer. Check you''re online and try again.' } }
    $all = (@($Lines) -join "`n").ToLowerInvariant()
    if ($all.Contains('cookies are no longer valid')) { return [pscustomobject]@{ State = 'Out'; Text = 'Signed out: YouTube says the sign-in in this file has run out. Export a new one with Get cookies.txt LOCALLY, then pick it again.' } }
    $json = @($Lines | Where-Object { $_ -and $_.TrimStart().StartsWith('{') }) | Select-Object -First 1
    if ($ExitCode -eq 0 -and $json -match '"id":\s*"WL"') { return [pscustomobject]@{ State = 'Ok'; Text = 'Signed in OK: this cookies file works.' } }
    if ($all -match 'playlist does not exist|sign in|log in|login|requires authentication|not signed in') {
        return [pscustomobject]@{ State = 'Out'; Text = 'Signed out: YouTube didn''t accept this cookies file. Sign in on youtube.com, export a new one with Get cookies.txt LOCALLY, then pick it again.' }
    }
    if ($all -match 'getaddrinfo|timed out|unable to download webpage|urlopen error|connection|network') {
        return [pscustomobject]@{ State = 'Unknown'; Text = 'Couldn''t check: YouTube couldn''t be reached. Check you''re online and try again.' }
    }
    return [pscustomobject]@{ State = 'Unknown'; Text = 'Couldn''t check: yt-dlp had a problem. Try Update yt-dlp now (below), then test again.' }
}

function Show-CookieResult([string]$State, [string]$Text) {
    <# The test's answer in Settings, when it's still open. #>
    $s = $script:SetUI
    if (-not $s -or -not $script:SettingsWindow) { return }
    $s.SetCookiesResult.Text = $Text
    $s.SetCookiesResult.Foreground = Get-Brush $(switch ($State) { 'Ok' { 'Good' } 'Out' { 'Bad' } 'Unknown' { 'Warn' } default { 'Soft' } })
    $s.SetCookiesResult.Visibility = if ($Text) { 'Visible' } else { 'Collapsed' }
    $s.SetCookiesTest.IsEnabled = ($State -ne 'Busy') -and [bool]$s.SetCookies.Text
}

function Complete-CookieTest([switch]$TimedOut) {
    $run = $script:CookieRun; $script:CookieRun = $null
    if ($TimedOut) { $run.Runner.Kill() }
    $r = Get-CookieTestResult -Lines @($run.Runner.Output()) -ExitCode $run.Runner.ExitCode -StartError $run.Runner.Error -TimedOut:$TimedOut
    Write-AppLog "Cookies test: $($r.State)"
    Show-CookieResult $r.State $r.Text
}

function Test-WingetTool([string]$Path) { return [bool]($Path -and $Path -like '*\Microsoft\WinGet\*') }

function Find-Winget {
    $c = Get-Command 'winget.exe' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    $p = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
    if (Test-Path -LiteralPath $p) { return $p }
    return $null
}

function Show-ToolBanner {
    <# The bar at the top when yt-dlp or FFmpeg is missing. #>
    $ui = $script:UI
    if (-not $ui) { return }
    $missing = @()
    if (-not $script:Ytdlp) { $missing += 'yt-dlp' }
    if (-not $script:Ffmpeg) { $missing += 'ffmpeg' }
    $script:Missing = $missing
    if (-not $missing.Count -or $script:BannerLater) { $ui.ToolBanner.Visibility = 'Collapsed'; return }
    $names = ($missing | ForEach-Object { $script:ToolNames[$_] }) -join ' and '
    $ui.TxtToolBanner.Text = if (-not $script:Ytdlp -and -not $script:Ffmpeg) {
        "yt-dlp and FFmpeg aren't on this PC. They're the free programs that do the work: yt-dlp downloads, FFmpeg puts the picture and sound together and makes MP3s."
    } elseif (-not $script:Ytdlp) { "yt-dlp isn't on this PC. It's the free program that does the downloading." }
    else { "FFmpeg isn't on this PC. Without it, videos only come in lower quality (YouTube keeps the best picture and sound apart) and MP3s can't be made." }
    $ui.BtnToolInstall.Content = "Install $names with winget"
    $ui.BtnToolInstall.IsEnabled = -not $script:ToolRun
    $ui.ToolBanner.Visibility = 'Visible'
}

function Start-ToolTask {
    <# One winget install or yt-dlp update at a time, in the background, with the work panel showing. #>
    param([string]$Label, [string]$Exe, [string[]]$Arguments, [string]$Then)
    if ($script:ToolRun) { Set-Status 'Please wait: something is already being installed or updated.' 'Warn'; return }
    $script:ToolRun = [pscustomobject]@{ Label = $Label; Then = $Then; Runner = [YtCore.Runner]::Start($Exe, $Arguments, '', $script:DataDir) }
    Write-AppLog "$Label ($Exe $($Arguments -join ' '))"
    Show-Busy; Show-ToolBanner
}

function Install-Tool {
    <# Installs the missing tools (or the one asked for) with winget, one after another. #>
    param([string[]]$Names)
    $winget = Find-Winget
    if (-not $winget) {
        [void](Show-AppMessage "winget (Windows' own app installer) isn't on this PC. Get ""App Installer"" from the Microsoft Store, then try again. Or download $(( $Names | ForEach-Object { $script:ToolNames[$_] }) -join ' and ') yourself and use ""I have it somewhere else..."".")
        return
    }
    $script:InstallQueue = New-Object Collections.Generic.List[string]
    foreach ($n in $Names) { $script:InstallQueue.Add($n) }
    Start-NextInstall
}

function Start-NextInstall {
    if (-not $script:InstallQueue -or -not $script:InstallQueue.Count) { return }
    $n = $script:InstallQueue[0]; $script:InstallQueue.RemoveAt(0)
    $a = @('install', '--id', $script:WingetIds[$n], '--exact', '--source', 'winget', '--accept-source-agreements', '--accept-package-agreements', '--disable-interactivity', '--silent')
    Start-ToolTask "Installing $($script:ToolNames[$n]) with winget... (this can take a minute or two)" (Find-Winget) $a "Installed:$n"
}

function Start-YtdlpUpdate([switch]$Quiet) {
    if (-not $script:Ytdlp) { return }
    if (Test-Busy) { if (-not $Quiet) { [void](Show-AppMessage 'Please wait for the downloads to finish (or pause them) first: yt-dlp can''t be updated while it''s downloading.') }; return }
    $script:QuietUpdate = [bool]$Quiet
    if ((Test-WingetTool $script:Ytdlp) -and (Find-Winget)) {
        $a = @('upgrade', '--id', 'yt-dlp.yt-dlp', '--exact', '--source', 'winget', '--accept-source-agreements', '--accept-package-agreements', '--disable-interactivity', '--silent')
        Start-ToolTask 'Updating yt-dlp with winget...' (Find-Winget) $a 'Updated'
    } else {
        Start-ToolTask 'Updating yt-dlp...' $script:Ytdlp @('-U') 'Updated'
    }
}

function Complete-ToolTask {
    $t = $script:ToolRun
    $script:ToolRun = $null
    $out = @($t.Runner.Output())
    $text = ($out | Where-Object { $_ -match '\w' } | Select-Object -Last 40) -join "`r`n"
    Write-AppLog "$($t.Label) finished, code $($t.Runner.ExitCode): $((($out | Where-Object { $_ -match '\w' }) | Select-Object -Last 4) -join ' / ')"
    Find-Tools
    if ($t.Then -like 'Installed:*') {
        $n = $t.Then.Substring(10)
        $have = switch ($n) { 'yt-dlp' { $script:Ytdlp } 'ffmpeg' { $script:Ffmpeg } default { $script:Deno } }
        if ($have) { Set-Status "$($script:ToolNames[$n]) is installed." 'Good' }
        else {
            Set-Status "$($script:ToolNames[$n]) didn't install." 'Bad'
            if (Show-AppMessage "$($script:ToolNames[$n]) didn't install (winget stopped with code $($t.Runner.ExitCode))." -YesText 'What winget said' -NoText 'Close') { Show-LongText 'What winget said' $text }
        }
        if ($n -eq 'yt-dlp' -and $script:Ytdlp) { Start-VersionRead }
        Start-NextInstall
    } elseif ($t.Then -eq 'Updated') {
        $said = $text
        $before = $script:YtdlpVersion
        $script:AfterUpdate = $true
        Start-VersionRead
        if ($t.Runner.ExitCode -ne 0 -and $said -notmatch 'up to date|No applicable upgrade|No available upgrade|already installed') {
            if ($said -match 'Permission|denied|administrator') { $said = "Windows didn't let yt-dlp update itself where it is ($script:Ytdlp). Move it to a folder of your own, or install it with winget, then try again.`r`n`r`n$said" }
            if ($script:QuietUpdate) { Set-Status "yt-dlp couldn't update itself (Settings, Update yt-dlp now shows why)." 'Warn' }
            elseif (Show-AppMessage "yt-dlp didn't update (code $($t.Runner.ExitCode))." -YesText 'What it said' -NoText 'Close') { Show-LongText 'Updating yt-dlp' $said }
        } else { Write-AppLog "yt-dlp was $before" }
    }
    Show-ToolBanner; Show-Busy; Show-Summary; Update-DownloadButton
    Start-NextJobs
}

function Start-VersionRead {
    if (-not $script:Ytdlp -or $script:VersionRun) { return }
    $script:VersionRun = Start-Ytdlp @('--version')
}

function Complete-VersionRead {
    $r = $script:VersionRun; $script:VersionRun = $null
    $v = @($r.Output() | Where-Object { $_ -match '^\d{4}\.\d+\.\d+' }) | Select-Object -First 1
    $script:YtdlpVersion = if ($v) { $v.Trim() } else { '' }
    Show-Summary
    if ($script:AfterUpdate) {
        $script:AfterUpdate = $false
        if ($script:YtdlpVersion) { Set-Status "yt-dlp is up to date ($script:YtdlpVersion)." 'Good' }
    } else { Start-UpdateCheck }
}

function Start-UpdateCheck([switch]$Now) {
    <# Once a day: is there a newer yt-dlp on GitHub? #>
    if (-not $script:Ytdlp -or $script:UpdateFetch) { return }
    if (-not $Now -and $script:Settings.LastUpdateCheck -eq (Get-Date).ToString('yyyy-MM-dd')) { Complete-UpdateCheck $null; return }
    $script:UpdateFetch = [YtCore.Fetch]::Start($script:ReleaseApi)
}

function Complete-UpdateCheck($Fetch) {
    if ($Fetch) {
        if ($Fetch.Error) { Write-AppLog "Update check: $($Fetch.Error)"; return }
        $tag = [YtCore.Fetch]::Tag($Fetch.Text)
        if (-not $tag) { return }
        $script:Settings.LatestYtdlp = $tag
        $script:Settings.LastUpdateCheck = (Get-Date).ToString('yyyy-MM-dd')
        Save-AppSetting
    }
    if ($script:YtdlpVersion -and $script:Settings.LatestYtdlp -and [YtCore.Version]::Newer($script:Settings.LatestYtdlp, $script:YtdlpVersion)) {
        if ($script:Settings.AutoUpdate -eq 'True' -and -not (Test-Busy)) {
            Write-AppLog "Updating yt-dlp $script:YtdlpVersion to $($script:Settings.LatestYtdlp) by itself"
            Start-YtdlpUpdate -Quiet
        } else { Set-Status "A newer yt-dlp is out ($($script:Settings.LatestYtdlp); you have $script:YtdlpVersion). Settings, Update yt-dlp now gets it." 'Warn' }
    }
    Show-Summary
}

function Select-ToolFile([string]$Name) {
    <# "I have it somewhere else...": pick the .exe. #>
    $d = New-Object Microsoft.Win32.OpenFileDialog
    $d.Title = "Where is $Name.exe?"
    $d.Filter = "$Name.exe|$Name.exe|Programs (*.exe)|*.exe"
    if ($d.ShowDialog($script:Window)) {
        if ($Name -eq 'yt-dlp') { $script:Settings.YtdlpPath = $d.FileName } else { $script:Settings.FfmpegPath = $d.FileName }
        Save-AppSetting
        Find-Tools; Show-ToolBanner; Show-Summary; Update-DownloadButton
        if ($Name -eq 'yt-dlp') { Start-VersionRead }
        return $true
    }
    return $false
}
#endregion TOOLS

#region LOOKUP
# ---------------------------------------------------------------------------
#  Looking up a link: one video, a playlist or a channel
# ---------------------------------------------------------------------------
function Get-CleanUrl {
    <# The link from what was pasted: the first web address in it, with https:// when it was left off,
       a bare 11-letter video id made into a link, and a channel's own page sent to its Videos tab. #>
    param([string]$Text)
    $t = ([string]$Text).Trim()
    if (-not $t) { return '' }
    $m = [regex]::Match($t, 'https?://\S+')
    if ($m.Success) { $t = $m.Value }
    elseif ($t -match '^(www\.|m\.|music\.)?(youtube\.com|youtu\.be)/') { $t = "https://$t" }
    elseif ([YtCore.Info]::IsVideoId($t)) { return "https://www.youtube.com/watch?v=$t" }
    $t = $t.TrimEnd('.', ',', ')', ']', '"', "'")
    if ($t -match '^https?://(www\.|m\.)?youtube\.com/(@[^/?#]+|channel/[^/?#]+|c/[^/?#]+|user/[^/?#]+)/?(\?.*)?$') {
        $t = ($t -replace '[?#].*$', '').TrimEnd('/') + '/videos'
    }
    return $t
}

function Get-ListId([string]$Url) {
    <# The playlist a watch link came from (not YouTube's endless "Mix" lists). #>
    $m = [regex]::Match($Url, '[?&]list=([A-Za-z0-9_-]+)')
    if ($m.Success -and $m.Groups[1].Value -notmatch '^(RD|UL|LL$|WL$)') { return $m.Groups[1].Value }
    return ''
}

function Start-Lookup([string]$Text) {
    $ui = $script:UI
    $url = Get-CleanUrl $(if ($PSBoundParameters.ContainsKey('Text')) { $Text } else { $ui.TxtLink.Text })
    if (-not $url) { Set-Status 'Paste a YouTube link in the box first (a video, a playlist or a channel).' 'Warn'; [void]$ui.TxtLink.Focus(); return }
    if (-not $script:Ytdlp) { Show-ToolBanner; [void](Show-AppMessage 'yt-dlp isn''t on this PC yet, so links can''t be looked up. Use Install with winget at the top first.'); return }
    if ($url -notmatch '^https?://') { Set-Status "That doesn't look like a link: copy the video's address from the address bar or from Share, Copy link." 'Warn'; return }
    $cp = Get-CookieProblem
    if ($cp) { Set-Status $cp 'Bad'; [void](Show-AppMessage $cp); return }
    Stop-Lookup -Quiet
    $isWatch = $url -match '(youtube\.com/(watch|shorts/|live/)|youtu\.be/)'
    $script:ListOfVideo = if ($isWatch) { Get-ListId $url } else { '' }
    $cookies = @(Get-CookieArgs)
    # With a sign-in, warnings are kept: yt-dlp says there when the cookies have run out.
    $a = @('-J', '--flat-playlist', '--no-update', '--color', 'never') + $(if ($cookies.Count) { $cookies } else { @('--no-warnings') })
    if ($isWatch) { $a += '--no-playlist' }
    $a += $url
    $script:LookRun = [pscustomobject]@{ Url = $url; Runner = (Start-Ytdlp $a); Started = Get-Date }
    Write-AppLog "Look up $url"
    Show-Busy
    Set-Status "Looking up $url ..."
}

function Stop-Lookup([switch]$Quiet) {
    if (-not $script:LookRun) { return }
    $script:LookRun.Runner.Kill()
    $script:LookRun = $null
    Show-Busy
    if (-not $Quiet) { Set-Status 'Look-up stopped.' }
}

function Complete-Lookup {
    $run = $script:LookRun; $script:LookRun = $null
    $thumbDir = if ($env:YTD_THUMBS) { $env:YTD_THUMBS } else { '' }
    $look = [YtCore.Info]::Parse([string[]]@($run.Runner.Output()), $thumbDir)
    Show-Busy
    if ($look.NextUrl -and -not $look.Error) { Start-Lookup $look.NextUrl; return }
    if ($look.Error -or ($look.Kind -eq 'playlist' -and -not $look.Items.Count)) {
        $msg = if ($look.Error) { $look.Error } else { 'That playlist or channel has no videos that can be listed.' }
        if ($run.Runner.Error) { $msg = "yt-dlp didn't start: $($run.Runner.Error)" }
        Write-AppLog "Look-up failed for $($run.Url): $(@($run.Runner.Output()) -match '^ERROR' -join ' / ')"
        Set-Result $null $msg
        Set-Status $msg 'Bad'
        return
    }
    Set-Result $look
    $what = if ($look.Kind -eq 'playlist') { "$($look.Title): $($look.Items.Count) videos" } else { $look.Title }
    Set-Status "Found $what." 'Good'
}

function Set-Result {
    param($Look, [string]$Problem = '')
    $ui = $script:UI
    $script:Look = $Look
    $ui.TxtFindItems.Text = ''
    if (-not $Look) {
        $ui.ResultPanel.Visibility = 'Collapsed'
        $ui.TxtNoResult.Text = $Problem
        $ui.TxtNoResult.Foreground = Get-Brush 'Bad'
        $ui.NoResult.Visibility = 'Visible'
        Update-DownloadButton
        return
    }
    foreach ($it in $Look.Items) { $it.Got = [YtCore.Archive]::Has($it.Id); $it.Queued = Test-Queued $it.Id }
    $one = $Look.Items[0]
    $ui.Header.DataContext = $one
    $ui.TxtHeadTitle.Text = $Look.Title
    $isList = $Look.Kind -eq 'playlist'
    $bits = @()
    if ($isList) { $bits += $Look.Summary }
    else {
        if ($one.Channel) { $bits += $one.Channel }
        if ($one.Seconds) { $bits += $one.Length }
    }
    $ui.TxtHeadSub.Text = $bits -join '  ·  '
    $more = @()
    if (-not $isList) {
        if ($Look.MaxHeight) { $more += "Best quality on YouTube: $($Look.MaxHeight)p" }
        $more += if ($Look.HasSubs) { 'English subtitles' } elseif ($Look.HasAutoSubs) { 'automatic English subtitles' } else { 'no English subtitles' }
        if ($one.Live) { $more += 'a live stream or premiere: it can be downloaded once it has finished' }
        if ($one.Got) { $more += "you've downloaded this before" }
    } else {
        $un = @($Look.Items | Where-Object { $_.Unavailable -or $_.Live }).Count
        $got = @($Look.Items | Where-Object { $_.Got }).Count
        if ($got) { $more += "$got downloaded before" }
        if ($un) { $more += "$un can't be downloaded (private, deleted or not finished)" }
    }
    $ui.TxtHeadMore.Text = $more -join '  ·  '
    $ui.TxtHeadMore.Visibility = if ($more.Count) { 'Visible' } else { 'Collapsed' }
    $ui.BtnWholeList.Visibility = if (-not $isList -and $script:ListOfVideo) { 'Visible' } else { 'Collapsed' }
    $ui.ListPanel.Visibility = if ($isList) { 'Visible' } else { 'Collapsed' }
    $ui.HeadPicture.Visibility = if ($isList) { 'Collapsed' } else { 'Visible' }
    $ui.HeadBadgeList.Visibility = if ($isList) { 'Visible' } else { 'Collapsed' }
    $ui.ResultPanel.Visibility = 'Visible'
    $ui.NoResult.Visibility = 'Collapsed'
    Show-Items
}

function Get-ShownItem {
    <# The videos of the look-up that match the Find box (all of its words). #>
    if (-not $script:Look) { return @() }
    $words = @(([string]$script:UI.TxtFindItems.Text).ToLowerInvariant() -split '\s+' | Where-Object { $_ })
    if (-not $words.Count) { return @($script:Look.Items) }
    return @($script:Look.Items | Where-Object { $hay = ($_.Title + ' ' + $_.Channel).ToLowerInvariant(); -not ($words | Where-Object { -not $hay.Contains($_) }) })
}

function Show-Items {
    $ui = $script:UI
    if (-not $script:Look -or $script:Look.Kind -ne 'playlist') { Update-DownloadButton; return }
    $shown = @(Get-ShownItem)
    $ui.LstItems.ItemsSource = [object[]]$shown
    $all = $script:Look.Items.Count
    $ui.TxtItemsCount.Text = if ($shown.Count -eq $all) { '{0:N0} videos' -f $all } else { '{0:N0} of {1:N0} videos' -f $shown.Count, $all }
    $ui.TxtNoItems.Visibility = if ($shown.Count) { 'Collapsed' } else { 'Visible' }
    Update-DownloadButton
}

function Set-Ticks([bool]$On) {
    foreach ($it in (Get-ShownItem)) { if (-not $it.Unavailable -and -not $it.Live) { $it.Ticked = $On } }
    Update-DownloadButton
}

function Get-TickedItem {
    if (-not $script:Look) { return @() }
    if ($script:Look.Kind -ne 'playlist') { return @($script:Look.Items | Where-Object { -not $_.Unavailable }) }
    return @($script:Look.Items | Where-Object { $_.Ticked -and -not $_.Unavailable -and -not $_.Live })
}

function Update-DownloadButton {
    $ui = $script:UI
    if (-not $ui) { return }
    $n = @(Get-TickedItem).Count
    $isList = $script:Look -and $script:Look.Kind -eq 'playlist'
    $ui.TxtDownload.Text = if ($isList) { "Download ticked ($n)" } else { 'Download' }
    $ui.BtnDownload.IsEnabled = [bool]($n -and $script:Ytdlp -and -not ($script:Look.Kind -eq 'video' -and $script:Look.Items[0].Live))
    $audio = $script:Settings.Kind -eq 'Audio'
    $ui.ChkSubs.IsEnabled = -not $audio
    $ui.ChkSubs.ToolTip = if ($audio) { 'Subtitles only go with videos' } else { 'English subtitles, when the video has some (Settings: inside the video or a .srt file)' }
}
#endregion LOOKUP

#region DOWNLOADS
# ---------------------------------------------------------------------------
#  The download queue
# ---------------------------------------------------------------------------
$script:VideoQualities = [ordered]@{ Best = 'Best there is'; '2160' = '2160p (4K)'; '1440' = '1440p'; '1080' = '1080p (Full HD)'; '720' = '720p (HD)'; '480' = '480p (smaller files)' }
$script:AudioQualities = [ordered]@{ Best = 'Best (about 245k)'; '320' = '320k'; '192' = '192k'; '128' = '128k (smaller files)' }

function Test-Queued([string]$Id) { return [bool]($script:Jobs | Where-Object { $_.Item.Id -eq $Id -and -not $_.Finished }) }
function Test-Busy { return [bool](@($script:Jobs | Where-Object { $_.Runner -and -not $_.Runner.Done }).Count) }

function Get-SafeName([string]$Name) {
    <# A playlist's name made safe for a folder name. #>
    $n = ([string]$Name) -replace '[\\/:*?"<>|\x00-\x1F]', '_'
    $n = ($n -replace '\s+', ' ').Trim().TrimEnd('.', ' ')
    if ($n.Length -gt 100) { $n = $n.Substring(0, 100).TrimEnd('.', ' ') }
    if (-not $n) { $n = 'Playlist' }
    return $n
}

function New-Job {
    param([YtCore.Item]$Item, [switch]$Again)
    $j = New-Object YtCore.Job
    $j.Item = $Item
    $j.Kind = $script:Settings.Kind
    $j.Quality = if ($j.Kind -eq 'Audio') { $script:Settings.AudioQuality } else { $script:Settings.VideoQuality }
    $j.Subs = ($script:Settings.Subtitles -eq 'True') -and $j.Kind -ne 'Audio'
    $j.Thumb = $script:Settings.KeepThumb -eq 'True'
    $j.Again = [bool]$Again
    $folder = Get-SaveFolder
    if ($Item.Playlist -and $script:Settings.PlaylistFolder -eq 'True') { $folder = Join-Path $folder (Get-SafeName $Item.Playlist) }
    $j.Folder = $folder
    return $j
}

function Get-JobArgs {
    <# What yt-dlp is told for one download. #>
    param([YtCore.Job]$Job)
    $a = New-Object Collections.Generic.List[string]
    foreach ($x in @('--newline', '--color', 'never', '--no-update', '--no-mtime', '--progress-template', [YtCore.Job]::Template,
                     '--print-to-file', 'after_move:%(filepath)s', $Job.PrintFile, '-P', $Job.Folder, '-o', (Get-NamePattern), '--embed-metadata')) { $a.Add($x) }
    if ($Job.Again) { $a.Add('--force-overwrites') } else { $a.Add('--download-archive'); $a.Add($script:ArchivePath) }
    if ($script:Ffmpeg) { $a.Add('--ffmpeg-location'); $a.Add($script:Ffmpeg) }
    foreach ($x in (Get-CookieArgs)) { $a.Add($x) }
    if ($Job.Kind -eq 'Audio') {
        $q = if ($Job.Quality -eq 'Best') { '0' } else { "$($Job.Quality)K" }
        foreach ($x in @('-f', 'ba/b', '-x', '--audio-format', 'mp3', '--audio-quality', $q)) { $a.Add($x) }
    } else {
        $sort = if ($Job.Quality -eq 'Best') { 'res,ext:mp4:m4a' } else { "res:$($Job.Quality),ext:mp4:m4a" }
        foreach ($x in @('-f', 'bv*+ba/b', '-S', $sort, '--merge-output-format', 'mp4')) { $a.Add($x) }
        if ($Job.Subs) {
            $a.Add('--write-subs')
            if ($script:Settings.AutoSubs -eq 'True') { $a.Add('--write-auto-subs') }
            foreach ($x in @('--sub-langs', 'en,en-GB,en-US', '--convert-subs', 'srt')) { $a.Add($x) }
            if ($script:Settings.SubsMode -ne 'File') { $a.Add('--embed-subs') }
        }
    }
    if ($Job.Thumb) { foreach ($x in @('--embed-thumbnail', '--convert-thumbnails', 'jpg')) { $a.Add($x) } }
    $a.Add('--no-playlist')
    $a.Add($Job.Item.Url)
    return , $a.ToArray()
}

function Add-Download {
    param([object[]]$Items, [switch]$Again)
    $items = @($Items | Where-Object { $_ -and -not $_.Unavailable -and -not $_.Live -and -not (Test-Queued $_.Id) })
    if (-not $items.Count) { Set-Status 'Those are already waiting in Downloads.' 'Warn'; return }
    if (-not $script:Ytdlp) { Show-ToolBanner; [void](Show-AppMessage 'yt-dlp isn''t on this PC yet. Use Install with winget at the top first.'); return }
    $againIds = @{}
    if (-not $Again) {
        $had = @($items | Where-Object { [YtCore.Archive]::Has($_.Id) })
        if ($had.Count) {
            $q = if ($items.Count -eq 1) { "You've downloaded ""$($had[0].Title)"" before. Download it again?" }
                 else { "You've downloaded $($had.Count) of these before. Download those again too?" }
            $yes = Show-AppMessage $q -YesText 'Download again' -NoText $(if ($items.Count -eq 1) { 'Cancel' } else { 'Leave them out' })
            if ($yes) { foreach ($h in $had) { $againIds[$h.Id] = $true } }
            else { $items = @($items | Where-Object { -not [YtCore.Archive]::Has($_.Id) }) }
        }
    }
    if (-not $items.Count) { return }
    foreach ($it in $items) {
        foreach ($old in @($script:Jobs | Where-Object { $_.Item.Id -eq $it.Id -and $_.Finished })) { [void]$script:Jobs.Remove($old) }
        $j = New-Job -Item $it -Again:($Again -or $againIds.ContainsKey($it.Id))
        $script:Jobs.Add($j)
        $it.Queued = $true
    }
    Save-Queue
    $name = if ($items.Count -eq 1) { """$($items[0].Title)""" } else { "$($items.Count) videos" }
    Set-Status "$name added to Downloads." 'Good'
    Select-RightTab 'Downloads'
    Start-NextJobs
    Show-JobState
}

function Start-NextJobs {
    if (-not $script:Ytdlp -or $script:ToolRun) { return }
    $max = [Math]::Max(1, [Math]::Min(3, [int]$script:Settings.AtOnce))
    $running = @($script:Jobs | Where-Object { $_.Runner }).Count
    foreach ($j in @($script:Jobs | Where-Object { $_.State -eq 'Waiting' -and -not $_.Runner })) {
        if ($running -ge $max) { break }
        Start-OneJob $j
        $running++
    }
}

function Start-OneJob([YtCore.Job]$Job) {
    try { if (-not (Test-Path -LiteralPath $Job.Folder)) { New-Item -ItemType Directory -Path $Job.Folder -Force | Out-Null } }
    catch { $Job.State = 'Failed'; $Job.Detail = "The folder $($Job.Folder) couldn't be made: $($_.Exception.Message)"; return }
    $cp = Get-CookieProblem
    if ($cp) { $Job.State = 'Failed'; $Job.Percent = 0; $Job.Detail = $cp; $Job.Item.Queued = $false; Save-Queue; return }
    $Job.PrintFile = Join-Path $script:JobDir ("{0}.txt" -f [guid]::NewGuid().ToString('N'))
    $Job.Log.Clear(); $Job.Dest.Clear(); $Job.LastProblem = ''; $Job.CookiesRanOut = $false; $Job.AlreadyGot = $false; $Job.Stopping = $false; $Job.StopAs = ''
    $Job.Started = Get-Date
    $Job.Percent = 0
    $Job.Detail = 'Starting...'
    $Job.State = 'Downloading'
    $Job.Runner = Start-Ytdlp (Get-JobArgs $Job)
    Write-AppLog "Download $($Job.Item.Id) ($($Job.Item.Title)) as $($Job.Format_) to $($Job.Folder)"
}

function Update-Downloads {
    foreach ($j in @($script:Jobs)) {
        $r = $j.Runner
        if (-not $r) { continue }
        foreach ($l in $r.Take()) { $j.Read($l) }
        if ($r.Done) { foreach ($l in $r.Take()) { $j.Read($l) }; Complete-OneJob $j }
    }
}

function Complete-OneJob([YtCore.Job]$Job) {
    $r = $Job.Runner
    $Job.Runner = $null
    $made = ''
    if ($Job.PrintFile -and (Test-Path -LiteralPath $Job.PrintFile)) {
        $made = @(Get-Content -LiteralPath $Job.PrintFile -Encoding UTF8 | Where-Object { $_ }) | Select-Object -Last 1
        Remove-Item -LiteralPath $Job.PrintFile -Force -ErrorAction SilentlyContinue
    }
    if ($Job.Stopping) {
        $Job.State = $Job.StopAs
        if ($Job.StopAs -eq 'Paused') { $Job.Detail = "Paused at $([Math]::Floor($Job.Percent))%: Resume carries on from there" }
        else { $Job.Detail = 'Cancelled'; $Job.Percent = 0; Remove-Partial $Job; $Job.Item.Queued = $false }
    } elseif ($made -and (Test-Path -LiteralPath $made)) {
        $Job.File = $made
        Complete-Done $Job
    } elseif ($Job.AlreadyGot) {
        $h = $script:History | Where-Object { $_.Id -eq $Job.Item.Id -and $_.FileThere } | Select-Object -First 1
        $Job.State = 'Done'; $Job.Percent = 100
        if ($h) { $Job.File = $h.File }
        $Job.Detail = if ($h) { "You'd already downloaded this ($([YtCore.Format]::Day($h.GotAt)))" } else { "You've downloaded this before (yt-dlp's archive says so). Download again in History gets it again." }
        $Job.Item.Got = $true
    } elseif ($r.ExitCode -eq 0 -and $Job.File -and (Test-Path -LiteralPath $Job.File)) {
        Complete-Done $Job
    } else {
        $Job.State = 'Failed'; $Job.Percent = 0
        $Job.Detail = if ($Job.LastProblem) { $Job.LastProblem } elseif ($r.Error) { "yt-dlp didn't start: $($r.Error)" } else { "It didn't download (yt-dlp stopped with code $($r.ExitCode)). What happened shows why." }
        Remove-Partial $Job
        Write-AppLog "Failed $($Job.Item.Id): $((@($Job.Log) | Select-Object -Last 6) -join ' / ')"
    }
    if ($Job.State -ne 'Paused') { $Job.Item.Queued = $false }
    foreach ($it in @(Get-LookItem $Job.Item.Id)) { $it.Queued = $Job.State -eq 'Paused'; if ($Job.State -eq 'Done') { $it.Got = $true } }
    if ($Job.State -eq 'Done') { Set-Status "Downloaded: $($Job.Name)" 'Good' }
    elseif ($Job.State -eq 'Failed') { Set-Status "$($Job.Name) didn't download: $($Job.Detail)" 'Bad' }
    Save-Queue
    Start-NextJobs
    Show-JobState
}

function Complete-Done([YtCore.Job]$Job) {
    $Job.State = 'Done'; $Job.Percent = 100
    $size = try { [YtCore.Format]::Size((Get-Item -LiteralPath $Job.File).Length) } catch { '' }  # the file may have been moved: no size shown
    $Job.Detail = (@('Done', $size, $Job.Item.Length) | Where-Object { $_ }) -join '  ·  '
    $Job.Item.Got = $true
    [YtCore.Archive]::Add($Job.Item.Id)
    if ($Job.Subs -and $script:Settings.SubsMode -ne 'File') { Remove-SubFile $Job }
    Add-HistoryEntry $Job
}

function Remove-SubFile([YtCore.Job]$Job) {
    <# Subtitles went inside the video: the .srt files yt-dlp left beside it go. #>
    try {
        $base = [IO.Path]::GetFileNameWithoutExtension($Job.File)
        $dir = Split-Path -Parent $Job.File
        Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like ([WildcardPattern]::Escape($base) + '.*.srt') -and $_.LastWriteTime -ge $Job.Started.AddMinutes(-1) } |
            ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }
    } catch { Write-AppLog "Subtitle tidy-up: $($_.Exception.Message)" }
}

function Remove-Partial([YtCore.Job]$Job) {
    <# The part-done files of a cancelled or failed download: only what yt-dlp said it was writing
       (its .part, .ytdl and fragment files, and the separate picture and sound before they're put
       together), plus the subtitle and picture files it got for it. Never a finished file from before. #>
    if (-not $Job.Dest.Count) { return }
    Start-Sleep -Milliseconds 300
    try {
        $dirs = @{}
        foreach ($d in @($Job.Dest)) {
            $dir = Split-Path -Parent $d; $leaf = Split-Path -Leaf $d
            if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { continue }
            $dirs[$dir] = $true
            $esc = [WildcardPattern]::Escape($leaf)
            Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -eq $leaf -or $_.Name -like "$esc.part*" -or $_.Name -like "$esc.ytdl" } |
                ForEach-Object { try { Remove-Item -LiteralPath $_.FullName -Force } catch { Write-AppLog "Couldn't remove $($_.FullName)" } }
            $base = $leaf -replace '\.f[0-9a-z-]+\.[^.]+$', '' -replace '\.[^.]+$', ''
            $eb = [WildcardPattern]::Escape($base)
            Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue |
                Where-Object { ($_.Name -like "$eb.*.vtt" -or $_.Name -like "$eb.*.srt" -or $_.Name -like "$eb.webp" -or $_.Name -like "$eb.jpg" -or $_.Name -like "$eb.temp.*") -and $_.LastWriteTime -ge $Job.Started.AddMinutes(-1) } |
                ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }
        }
        # A playlist folder this download made, if it's empty now.
        foreach ($dir in $dirs.Keys) {
            if ($dir.TrimEnd('\') -ne (Get-SaveFolder).TrimEnd('\') -and -not (Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue)) {
                Remove-Item -LiteralPath $dir -Force -ErrorAction SilentlyContinue
            }
        }
    } catch { Write-AppLog "Partial clean-up: $($_.Exception.Message)" }
    $Job.Dest.Clear()
}

function Get-LookItem([string]$Id) {
    if (-not $script:Look) { return @() }
    return @($script:Look.Items | Where-Object { $_.Id -eq $Id })
}

function Get-PickedJob { return @($script:UI.LstJobs.SelectedItems | Where-Object { $_ -is [YtCore.Job] }) }

function Stop-Download {
    <# Pause (keep what's been got) or Cancel (remove it) the picked downloads. #>
    param([ValidateSet('Paused', 'Cancelled')][string]$As, [YtCore.Job[]]$Jobs = (Get-PickedJob))
    foreach ($j in @($Jobs)) {
        if ($j.Runner -and -not $j.Runner.Done) { $j.Stopping = $true; $j.StopAs = $As; $j.Detail = $(if ($As -eq 'Paused') { 'Pausing...' } else { 'Cancelling...' }); $j.Runner.Kill() }
        elseif ($j.State -eq 'Waiting' -or ($j.State -eq 'Paused' -and $As -eq 'Cancelled')) {
            $j.State = $As
            if ($As -eq 'Paused') { $j.Detail = $(if ($j.Percent -gt 0) { "Paused at $([Math]::Floor($j.Percent))%: Resume carries on from there" } else { 'Paused: Resume starts it' }) }
            else { $j.Detail = 'Cancelled'; $j.Percent = 0; Remove-Partial $j; $j.Item.Queued = $false; foreach ($it in @(Get-LookItem $j.Item.Id)) { $it.Queued = $false } }
        }
    }
    Save-Queue; Show-JobState
}

function Resume-Download([YtCore.Job[]]$Jobs = (Get-PickedJob)) {
    foreach ($j in @($Jobs)) {
        if ($j.State -notin 'Paused', 'Failed', 'Cancelled') { continue }
        $j.State = 'Waiting'; $j.Detail = 'Waiting'
        $j.Item.Queued = $true
        foreach ($it in @(Get-LookItem $j.Item.Id)) { $it.Queued = $true }
    }
    Save-Queue; Start-NextJobs; Show-JobState
}

function Move-Job([int]$By) {
    $pick = @(Get-PickedJob)
    if (-not $pick.Count) { return }
    $order = if ($By -lt 0) { $pick | Sort-Object { $script:Jobs.IndexOf($_) } } else { $pick | Sort-Object { $script:Jobs.IndexOf($_) } -Descending }
    foreach ($j in $order) {
        $i = $script:Jobs.IndexOf($j); $n = $i + $By
        if ($n -lt 0 -or $n -ge $script:Jobs.Count -or $pick -contains $script:Jobs[$n]) { continue }
        $script:Jobs.Move($i, $n)
    }
    foreach ($j in $pick) { [void]$script:UI.LstJobs.SelectedItems.Add($j) }
    Save-Queue; Show-JobState
}

function Remove-Download {
    $pick = @(Get-PickedJob)
    if (-not $pick.Count) { return }
    $going = @($pick | Where-Object { $_.Runner -and -not $_.Runner.Done })
    $partly = @($pick | Where-Object { $_.State -eq 'Paused' -and $_.Percent -gt 0 })
    if ($going.Count -or $partly.Count) {
        $n = $going.Count + $partly.Count
        if (-not (Show-AppMessage "$(if ($n -eq 1) { 'One of these is' } else { "$n of these are" }) part-downloaded. Remove and delete what's been got so far?" -YesText 'Remove' -NoText 'Keep')) { return }
    }
    foreach ($j in $pick) {
        if ($j.Runner -and -not $j.Runner.Done) { $j.Stopping = $true; $j.StopAs = 'Cancelled'; $j.Runner.Kill(); $j.Runner.Done = $true; $j.Runner = $null; Remove-Partial $j }
        elseif (-not $j.Finished) { Remove-Partial $j }
        $j.Item.Queued = $false
        foreach ($it in @(Get-LookItem $j.Item.Id)) { $it.Queued = $false }
        [void]$script:Jobs.Remove($j)
    }
    Save-Queue; Start-NextJobs; Show-JobState
}

function Clear-Finished {
    foreach ($j in @($script:Jobs | Where-Object { $_.Finished })) { [void]$script:Jobs.Remove($j) }
    Save-Queue; Show-JobState
}

function Show-JobLog {
    $j = Get-PickedJob | Select-Object -First 1
    if (-not $j) { return }
    $text = if ($j.Log.Count) { ($j.Log -join "`r`n") } else { "yt-dlp hasn't said anything yet." }
    Show-LongText "What happened: $($j.Name)" $text
}

function Open-Path([string]$File, [string]$Folder, [switch]$ShowFolder) {
    if ($File -and (Test-Path -LiteralPath $File)) {
        if ($ShowFolder) { Start-Process explorer.exe "/select,`"$File`"" } else { Start-Process -FilePath $File }
    } elseif ($ShowFolder -and $Folder -and (Test-Path -LiteralPath $Folder)) { Start-Process explorer.exe "`"$Folder`"" }
    else { Set-Status "The file isn't there (it may have been moved or deleted)." 'Warn' }
}

function Save-Queue {
    $keep = @($script:Jobs | Where-Object { -not $_.Finished } | ForEach-Object {
        $i = $_.Item
        [ordered]@{ Id = $i.Id; Title = $i.Title; Channel = $i.Channel; Url = $i.Url; Playlist = $i.Playlist; ThumbUrl = $i.ThumbUrl; Seconds = $i.Seconds
                    Kind = $_.Kind; Quality = $_.Quality; Subs = $_.Subs; Thumb = $_.Thumb; Folder = $_.Folder; Again = $_.Again; Paused = ($_.State -eq 'Paused'); Percent = [int]$_.Percent }
    })
    try { ConvertTo-Json -InputObject $keep -Depth 3 | Set-Content -LiteralPath $script:QueuePath -Encoding UTF8 }
    catch { Write-AppLog "queue.json couldn't be saved: $($_.Exception.Message)" }
}

function Read-Queue {
    if (-not (Test-Path -LiteralPath $script:QueuePath)) { return }
    try {
        foreach ($q in @(Get-Content -LiteralPath $script:QueuePath -Raw -Encoding UTF8 | ConvertFrom-Json)) {
            if (-not $q -or -not $q.Url) { continue }
            $i = New-Object YtCore.Item
            $i.Id = [string]$q.Id; $i.Title = [string]$q.Title; $i.Channel = [string]$q.Channel; $i.Url = [string]$q.Url; $i.Playlist = [string]$q.Playlist
            $i.ThumbUrl = [string]$q.ThumbUrl; $i.Seconds = [int]$q.Seconds; $i.Queued = $true
            $j = New-Object YtCore.Job
            $j.Item = $i; $j.Kind = [string]$q.Kind; $j.Quality = [string]$q.Quality; $j.Subs = [bool]$q.Subs; $j.Thumb = [bool]$q.Thumb
            $j.Folder = [string]$q.Folder; $j.Again = [bool]$q.Again
            if (-not $j.Folder) { $j.Folder = Get-SaveFolder }
            if ($q.Paused) { $j.State = 'Paused'; $j.Percent = [double]$q.Percent; $j.Detail = $(if ($q.Percent) { "Paused at $($q.Percent)%: Resume carries on from there" } else { 'Paused: Resume starts it' }) }
            $script:Jobs.Add($j)
        }
    } catch { Write-AppLog "queue.json couldn't be read: $($_.Exception.Message)" }
}

function Show-JobState {
    $ui = $script:UI
    if (-not $ui) { return }
    $wait = @($script:Jobs | Where-Object { $_.State -eq 'Waiting' }).Count
    $act = @($script:Jobs | Where-Object { $_.Active }).Count
    $paused = @($script:Jobs | Where-Object { $_.State -eq 'Paused' }).Count
    $done = @($script:Jobs | Where-Object { $_.State -eq 'Done' }).Count
    $bits = @()
    if ($act) { $bits += "$act downloading" }
    if ($wait) { $bits += "$wait waiting" }
    if ($paused) { $bits += "$paused paused" }
    if ($done) { $bits += "$done done" }
    $ui.TxtJobsCount.Text = $bits -join '  ·  '
    $ui.TxtNoJobs.Visibility = if ($script:Jobs.Count) { 'Collapsed' } else { 'Visible' }
    $pick = @(Get-PickedJob)
    $one = $pick | Select-Object -First 1
    $ui.BtnPause.IsEnabled = [bool]($pick | Where-Object { $_.State -in 'Waiting', 'Downloading' -and -not $_.Stopping })
    $ui.BtnResume.IsEnabled = [bool]($pick | Where-Object { $_.State -in 'Paused', 'Failed', 'Cancelled' })
    $ui.BtnCancel.IsEnabled = [bool]($pick | Where-Object { -not $_.Finished -and -not $_.Stopping -and $_.State -ne 'Finishing' })
    $ui.BtnUp.IsEnabled = [bool]($pick.Count -and $script:Jobs.IndexOf($one) -gt 0)
    $ui.BtnDown.IsEnabled = [bool]($pick.Count -and ($pick | Where-Object { $script:Jobs.IndexOf($_) -lt $script:Jobs.Count - 1 }))
    $ui.BtnRemove.IsEnabled = [bool]$pick.Count
    $ui.BtnWhat.IsEnabled = [bool]$one
    $ui.BtnPlayJob.IsEnabled = [bool]($one -and $one.State -eq 'Done' -and $one.File)
    $ui.BtnShowJob.IsEnabled = [bool]($one -and ($one.File -or $one.Folder))
    $ui.BtnClearDone.IsEnabled = [bool]($script:Jobs | Where-Object { $_.Finished })
    $ui.TabCountDownloads.Text = if ($act + $wait) { [string]($act + $wait) } else { '' }
}
#endregion DOWNLOADS

#region HISTORY
# ---------------------------------------------------------------------------
#  History: everything downloaded, newest first
# ---------------------------------------------------------------------------
function Read-History {
    $list = New-Object 'Collections.Generic.List[YtCore.Item]'
    if (Test-Path -LiteralPath $script:HistoryPath) {
        try {
            foreach ($h in @(Get-Content -LiteralPath $script:HistoryPath -Raw -Encoding UTF8 | ConvertFrom-Json)) {
                if (-not $h -or -not $h.Id) { continue }
                $i = New-Object YtCore.Item
                $i.Id = [string]$h.Id; $i.Title = [string]$h.Title; $i.Channel = [string]$h.Channel; $i.Url = [string]$h.Url; $i.Playlist = [string]$h.Playlist
                $i.Seconds = [int]$h.Seconds; $i.File = [string]$h.File; $i.Kind = [string]$h.Kind; $i.Quality = [string]$h.Quality
                $i.ThumbUrl = if ($env:YTD_THUMBS) { [YtCore.Item]::ThumbFor($i.Id, $env:YTD_THUMBS) } elseif ([YtCore.Info]::IsVideoId($i.Id)) { [YtCore.Item]::ThumbFor($i.Id, '') } else { '' }
                try { $i.GotAt = [datetime]::Parse([string]$h.GotAt, [Globalization.CultureInfo]::InvariantCulture) } catch { $i.GotAt = Get-Date }  # an unreadable date: today is shown instead
                $i.Got = $true
                $list.Add($i)
            }
        } catch { Write-AppLog "history.json couldn't be read: $($_.Exception.Message)" }
    }
    $script:History = $list
}

function Save-History {
    $rows = @($script:History | Select-Object -First 3000 | ForEach-Object {
        [ordered]@{ Id = $_.Id; Title = $_.Title; Channel = $_.Channel; Url = $_.Url; Playlist = $_.Playlist; Seconds = $_.Seconds; File = $_.File
                    Kind = $_.Kind; Quality = $_.Quality; GotAt = $_.GotAt.ToString('s', [Globalization.CultureInfo]::InvariantCulture) }
    })
    try { ConvertTo-Json -InputObject $rows -Depth 3 | Set-Content -LiteralPath $script:HistoryPath -Encoding UTF8 }
    catch { Write-AppLog "history.json couldn't be saved: $($_.Exception.Message)" }
}

function Add-HistoryEntry([YtCore.Job]$Job) {
    $i = New-Object YtCore.Item
    $s = $Job.Item
    $i.Id = $s.Id; $i.Title = $s.Title; $i.Channel = $s.Channel; $i.Url = $s.Url; $i.Playlist = $s.Playlist; $i.Seconds = $s.Seconds
    $i.ThumbUrl = $s.ThumbUrl; $i.File = $Job.File; $i.Kind = $Job.Kind; $i.Quality = $Job.Quality; $i.GotAt = Get-Date; $i.Got = $true
    foreach ($old in @($script:History | Where-Object { $_.Id -eq $i.Id -and $_.Kind -eq $i.Kind })) { [void]$script:History.Remove($old) }
    $script:History.Insert(0, $i)
    Save-History
    if ($script:RightTab -eq 'History') { Show-History }
    Update-HistoryCount
}

function Get-ShownHistory {
    $words = @(([string]$script:UI.TxtFindHistory.Text).ToLowerInvariant() -split '\s+' | Where-Object { $_ })
    if (-not $words.Count) { return @($script:History) }
    return @($script:History | Where-Object { $hay = ($_.Title + ' ' + $_.Channel + ' ' + $_.Playlist).ToLowerInvariant(); -not ($words | Where-Object { -not $hay.Contains($_) }) })
}

function Show-History {
    $ui = $script:UI
    $keep = @($ui.LstHistory.SelectedItems | ForEach-Object { $_ })
    $shown = @(Get-ShownHistory)
    foreach ($h in $shown) { $h.Refresh() }
    $ui.LstHistory.ItemsSource = [object[]]$shown
    foreach ($k in $keep) { if ($shown -contains $k) { [void]$ui.LstHistory.SelectedItems.Add($k) } }
    $ui.TxtNoHistory.Text = if ($shown.Count) { '' } elseif ($script:History.Count) { 'Nothing matches. Try fewer words.' } else { 'Videos you download show here, newest first.' }
    $ui.TxtNoHistory.Visibility = if ($shown.Count) { 'Collapsed' } else { 'Visible' }
    $ui.TxtHistoryCount.Text = if ($shown.Count -eq $script:History.Count) { '{0:N0} downloaded' -f $script:History.Count } else { '{0:N0} of {1:N0}' -f $shown.Count, $script:History.Count }
    Show-HistoryButtons
}

function Update-HistoryCount { $script:UI.TabCountHistory.Text = if ($script:History.Count) { '{0:N0}' -f $script:History.Count } else { '' } }

function Show-HistoryButtons {
    $ui = $script:UI
    $pick = @($ui.LstHistory.SelectedItems)
    $one = $pick | Select-Object -First 1
    $ui.BtnPlayHist.IsEnabled = [bool]($one -and $one.FileThere)
    $ui.BtnShowHist.IsEnabled = [bool]($one -and $one.FileThere)
    $ui.BtnAgainHist.IsEnabled = [bool]$pick.Count
    $ui.BtnRemoveHist.IsEnabled = [bool]$pick.Count
}

function Get-AgainItem([YtCore.Item]$H) {
    <# A fresh copy of a history row to download again (the row itself stays in History). #>
    $i = New-Object YtCore.Item
    $i.Id = $H.Id; $i.Title = $H.Title; $i.Channel = $H.Channel; $i.Url = $H.Url; $i.Playlist = $H.Playlist; $i.Seconds = $H.Seconds; $i.ThumbUrl = $H.ThumbUrl
    return $i
}

function Remove-History {
    $pick = @($script:UI.LstHistory.SelectedItems | ForEach-Object { $_ })
    if (-not $pick.Count) { return }
    $what = if ($pick.Count -eq 1) { """$($pick[0].Title)""" } else { "these $($pick.Count) videos" }
    if (-not (Show-AppMessage "Take $what off the History list? The files stay where they are, and the app forgets it downloaded them (so it won't say ""downloaded before"")." -YesText 'Remove from history' -NoText 'Cancel')) { return }
    foreach ($p in $pick) {
        [void]$script:History.Remove($p)
        if (-not ($script:History | Where-Object { $_.Id -eq $p.Id })) {
            [YtCore.Archive]::Forget($script:ArchivePath, $p.Id)
            if ([YtCore.Archive]::LastError) { Write-AppLog ([YtCore.Archive]::LastError) }
            foreach ($it in @(Get-LookItem $p.Id)) { $it.Got = $false }
        }
    }
    Save-History; Show-History; Update-HistoryCount
    Set-Status "$($pick.Count) taken off History. The files weren't touched." 'Good'
}
#endregion HISTORY

#region VIEW
# ---------------------------------------------------------------------------
#  What's on screen
# ---------------------------------------------------------------------------
function Select-RightTab([string]$Key) {
    $ui = $script:UI
    $script:RightTab = $Key
    $ui.TabDownloads.IsChecked = $Key -eq 'Downloads'
    $ui.TabHistory.IsChecked = $Key -eq 'History'
    $ui.DownloadsPanel.Visibility = if ($Key -eq 'Downloads') { 'Visible' } else { 'Collapsed' }
    $ui.HistoryPanel.Visibility = if ($Key -eq 'History') { 'Visible' } else { 'Collapsed' }
    if ($Key -eq 'History') { Show-History }
}

function Show-Summary {
    $ui = $script:UI
    if (-not $ui) { return }
    $bits = @()
    $bits += if ($script:Ytdlp) { if ($script:YtdlpVersion) { "yt-dlp $script:YtdlpVersion" } else { 'yt-dlp' } } else { "yt-dlp isn't installed" }
    $bits += if ($script:Ffmpeg) { 'FFmpeg' } else { "no FFmpeg" }
    $bits += "saving to $(Get-SaveFolder)"
    $ui.TxtSummary.Text = $bits -join '  ·  '
}

function Show-Busy {
    <# The working panel: a look-up, or winget / yt-dlp at work. #>
    $ui = $script:UI
    if (-not $ui) { return }
    if ($script:ToolRun) { $ui.WorkLabel.Text = $script:ToolRun.Label; $ui.BtnStopWork.Visibility = 'Collapsed'; $ui.WorkPanel.Visibility = 'Visible'; return }
    if ($script:LookRun) { $ui.WorkLabel.Text = 'Looking it up... (a big playlist or channel can take a minute)'; $ui.BtnStopWork.Visibility = 'Visible'; $ui.WorkPanel.Visibility = 'Visible'; return }
    $ui.WorkPanel.Visibility = 'Collapsed'
}

function Update-Work {
    <# The timer: the look-up, downloads, the version read, the update check and winget. #>
    if ($script:LookRun -and $script:LookRun.Runner.Done) { Complete-Lookup }
    Update-Downloads
    if ($script:VersionRun -and $script:VersionRun.Done) { Complete-VersionRead }
    if ($script:UpdateFetch -and $script:UpdateFetch.Done) { $f = $script:UpdateFetch; $script:UpdateFetch = $null; Complete-UpdateCheck $f }
    if ($script:ToolRun -and $script:ToolRun.Runner.Done) { Complete-ToolTask }
    if ($script:CookieRun) {
        if ($script:CookieRun.Runner.Done) { Complete-CookieTest }
        elseif (((Get-Date) - $script:CookieRun.Started).TotalSeconds -gt 60) { Complete-CookieTest -TimedOut }
    }
}
#endregion VIEW

#region SETTINGS
# ---------------------------------------------------------------------------
#  Settings window. Save keeps it open (Cancel becomes Close), so you can see what you changed.
# ---------------------------------------------------------------------------

function Show-Settings {
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="760" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13.5" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="20,16,20,16">
    <Border Style="{StaticResource Card}" Padding="16,12">
      <StackPanel>
        <TextBlock Text="Where downloads go" FontWeight="SemiBold" FontSize="15" Margin="0,0,0,8"/>
        <Grid>
          <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
          <Grid.RowDefinitions><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
          <TextBlock Text="Folder" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,0,12,0"/>
          <TextBox x:Name="SetFolder" Grid.Column="1" Height="34" IsReadOnly="True"/>
          <StackPanel Grid.Column="2" Orientation="Horizontal" Margin="8,0,0,0">
            <Button x:Name="SetFolderPick" Content="Change..." Style="{StaticResource Small}"/>
            <Button x:Name="SetFolderOpen" Content="Open" Style="{StaticResource Small}" Margin="0"/>
          </StackPanel>
          <TextBlock Grid.Row="1" Text="File name" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,8,12,0"/>
          <TextBox x:Name="SetPattern" Grid.Row="1" Grid.Column="1" Height="34" Margin="0,8,0,0" FontFamily="Consolas"
                   ToolTip="yt-dlp's file name pattern. %(title)s is the video's name, %(channel)s the channel, %(upload_date)s the day it went up, %(ext)s mp4 or mp3. A / makes a folder."/>
          <StackPanel Grid.Row="1" Grid.Column="2" Orientation="Horizontal" Margin="8,8,0,0">
            <Button x:Name="SetPatternClear" Content="Clear" Style="{StaticResource Small}" ToolTip="Empty the box"/>
            <Button x:Name="SetPatternDefault" Content="Default" Style="{StaticResource Small}" Margin="0" ToolTip="Back to %(title)s.%(ext)s"/>
          </StackPanel>
        </Grid>
        <TextBlock x:Name="SetPatternNote" Foreground="{Soft}" FontSize="12" TextWrapping="Wrap" Margin="0,6,0,0"/>
        <CheckBox x:Name="SetPlaylistFolder" Content="Videos from a playlist or channel go in a folder named after it" Margin="0,10,0,0"/>
        <StackPanel Orientation="Horizontal" Margin="0,10,0,0">
          <TextBlock Text="Downloads at the same time" VerticalAlignment="Center" Margin="0,0,12,0"/>
          <ComboBox x:Name="SetAtOnce" Width="70"><ComboBoxItem Content="1"/><ComboBoxItem Content="2"/><ComboBoxItem Content="3"/></ComboBox>
        </StackPanel>
      </StackPanel>
    </Border>
    <Grid Margin="0,12,0,0">
      <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="12"/><ColumnDefinition/></Grid.ColumnDefinitions>
      <Border Style="{StaticResource Card}" Padding="16,12">
        <StackPanel>
          <TextBlock Text="Subtitles" FontWeight="SemiBold" FontSize="15" Margin="0,0,0,8"/>
          <RadioButton x:Name="SetSubsEmbed" Foreground="{Ink}" GroupName="Subs"><TextBlock Text="Inside the video (players can turn them on and off)" TextWrapping="Wrap"/></RadioButton>
          <RadioButton x:Name="SetSubsFile" Content="A .srt file beside the video" Foreground="{Ink}" GroupName="Subs" Margin="0,6,0,0"/>
          <CheckBox x:Name="SetAutoSubs" Content="Automatic ones when there are no others" ToolTip="Use the subtitles YouTube makes by itself when the video has no proper English ones" Margin="0,10,0,0"/>
        </StackPanel>
      </Border>
      <Border Grid.Column="2" Style="{StaticResource Card}" Padding="16,12">
        <StackPanel>
          <TextBlock Text="Sign in to YouTube" FontWeight="SemiBold" FontSize="15" Margin="0,0,0,4"/>
          <TextBlock Foreground="{Soft}" FontSize="12" TextWrapping="Wrap" Margin="0,0,0,8"
                     Text="Only for age-restricted or members-only videos and YouTube's &quot;not a bot&quot; check. Off to start with."/>
          <TextBlock Text="Cookies file" Margin="0,0,0,4"/>
          <TextBox x:Name="SetCookies" Height="34" IsReadOnly="True" ToolTip="A cookies.txt (Netscape format) you exported with Get cookies.txt LOCALLY"/>
          <WrapPanel Margin="0,6,0,0">
            <Button x:Name="SetCookiesPick" Content="Cookies file..." Style="{StaticResource Small}"/>
            <Button x:Name="SetCookiesTest" Content="Test cookies" Style="{StaticResource Small}" ToolTip="Checks the file is still signed in to YouTube (looks inside it on this PC, then asks YouTube through yt-dlp)"/>
            <Button x:Name="SetCookiesClear" Content="Clear" Style="{StaticResource Small}" Margin="0" ToolTip="Stop using a cookies file"/>
          </WrapPanel>
          <TextBlock x:Name="SetCookiesResult" FontSize="12" FontWeight="SemiBold" TextWrapping="Wrap" Margin="0,8,0,0" Visibility="Collapsed"/>
          <TextBlock x:Name="SetCookiesNote" Foreground="{Soft}" FontSize="12" TextWrapping="Wrap" Margin="0,8,0,0"/>
          <TextBlock Text="Make one with Get cookies.txt LOCALLY (free; it never sends anything online):" FontSize="12" TextWrapping="Wrap" Margin="0,10,0,4"/>
          <WrapPanel>
            <Button x:Name="SetCookiesChrome" Content="For Chrome or Edge" Style="{StaticResource Small}" ToolTip="Opens Get cookies.txt LOCALLY in the Chrome Web Store (Edge can use it too)"/>
            <Button x:Name="SetCookiesFirefox" Content="For Firefox" Style="{StaticResource Small}" Margin="0" ToolTip="Opens Get cookies.txt LOCALLY on Firefox Add-ons"/>
          </WrapPanel>
        </StackPanel>
      </Border>
    </Grid>
    <Border Style="{StaticResource Card}" Padding="16,12" Margin="0,12,0,0">
      <StackPanel>
        <TextBlock Text="yt-dlp, FFmpeg and Deno" FontWeight="SemiBold" FontSize="15" Margin="0,0,0,8"/>
        <TextBlock x:Name="SetYtdlp" TextWrapping="Wrap" Foreground="{Soft}"/>
        <WrapPanel Margin="0,6,0,0">
          <Button x:Name="SetYtdlpUpdate" Content="Update yt-dlp now" Style="{StaticResource Small}"/>
          <Button x:Name="SetYtdlpInstall" Content="Install with winget" Style="{StaticResource SmallAccent}"/>
          <Button x:Name="SetYtdlpPick" Content="Change..." Style="{StaticResource Small}" ToolTip="Show the app where yt-dlp.exe is"/>
          <Button x:Name="SetYtdlpFind" Content="Find it again" Style="{StaticResource Small}" ToolTip="Forget the picked file and look in the usual places"/>
          <Button x:Name="SetYtdlpWeb" Content="yt-dlp's website" Style="{StaticResource Small}" Margin="0"/>
        </WrapPanel>
        <CheckBox x:Name="SetAutoUpdate" Content="Update yt-dlp by itself when a newer one is out (checked once a day)" Margin="0,8,0,0"/>
        <TextBlock x:Name="SetFfmpeg" TextWrapping="Wrap" Foreground="{Soft}" Margin="0,14,0,0"/>
        <WrapPanel Margin="0,6,0,0">
          <Button x:Name="SetFfmpegInstall" Content="Install with winget" Style="{StaticResource SmallAccent}"/>
          <Button x:Name="SetFfmpegPick" Content="Change..." Style="{StaticResource Small}" ToolTip="Show the app where ffmpeg.exe is"/>
          <Button x:Name="SetFfmpegFind" Content="Find it again" Style="{StaticResource Small}" Margin="0"/>
        </WrapPanel>
        <TextBlock x:Name="SetDeno" TextWrapping="Wrap" Foreground="{Soft}" Margin="0,14,0,0"/>
        <WrapPanel Margin="0,6,0,0">
          <Button x:Name="SetDenoInstall" Content="Install Deno with winget" Style="{StaticResource Small}" Margin="0"/>
        </WrapPanel>
      </StackPanel>
    </Border>
    <DockPanel Margin="0,16,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="SetSave" Content="Save" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
        <Button x:Name="SetCancel" Content="Cancel" MinWidth="84" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="SetSaved" Foreground="{Good}" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)
    $w = New-XamlWindow $x $script:Window
    $w.Title = "$script:AppName Settings"
    $script:SettingsWindow = $w
    $f = @{}
    foreach ($n in 'SetFolder', 'SetFolderPick', 'SetFolderOpen', 'SetPattern', 'SetPatternClear', 'SetPatternDefault', 'SetPatternNote', 'SetPlaylistFolder', 'SetAtOnce',
                   'SetSubsEmbed', 'SetSubsFile', 'SetAutoSubs', 'SetCookies', 'SetCookiesPick', 'SetCookiesTest', 'SetCookiesResult', 'SetCookiesClear', 'SetCookiesNote', 'SetCookiesChrome', 'SetCookiesFirefox', 'SetYtdlp', 'SetYtdlpUpdate', 'SetYtdlpInstall', 'SetYtdlpPick', 'SetYtdlpFind', 'SetYtdlpWeb',
                   'SetAutoUpdate', 'SetFfmpeg', 'SetFfmpegInstall', 'SetFfmpegPick', 'SetFfmpegFind', 'SetDeno', 'SetDenoInstall', 'SetSave', 'SetCancel', 'SetSaved') { $f[$n] = $w.FindName($n) }
    $script:SetUI = $f
    $s = $script:Settings
    $f.SetFolder.Text = Get-SaveFolder
    $f.SetPattern.Text = Get-NamePattern
    $f.SetPlaylistFolder.IsChecked = $s.PlaylistFolder -eq 'True'
    $f.SetAtOnce.SelectedIndex = [Math]::Max(0, [Math]::Min(2, [int]$s.AtOnce - 1))
    $f.SetSubsEmbed.IsChecked = $s.SubsMode -ne 'File'; $f.SetSubsFile.IsChecked = $s.SubsMode -eq 'File'
    $f.SetAutoSubs.IsChecked = $s.AutoSubs -eq 'True'
    $f.SetAutoUpdate.IsChecked = $s.AutoUpdate -eq 'True'
    $f.SetCookies.Text = [string]$s.CookiesFile
    $noteCookies = {
        $file = $f.SetCookies.Text
        $f.SetCookiesClear.IsEnabled = [bool]$file
        $f.SetCookiesTest.IsEnabled = [bool]$file -and -not $script:CookieRun
        $f.SetCookiesResult.Visibility = 'Collapsed'
        $f.SetCookiesNote.Foreground = Get-Brush 'Soft'
        if ($file -and -not (Test-Path -LiteralPath $file -PathType Leaf)) {
            $f.SetCookiesNote.Foreground = Get-Brush 'Bad'
            $f.SetCookiesNote.Text = 'That cookies file isn''t there any more. Pick it again, or press Clear.'
        } else {
            $f.SetCookiesNote.Text = 'Keep the file private: it''s your YouTube sign-in, so never share it or put it online. A spare Google account is safer than your main one.'
        }
    }
    & $noteCookies
    $f.SetCookiesChrome.Add_Click({ Start-Process $script:CookiesAddonChrome })
    $f.SetCookiesFirefox.Add_Click({ Start-Process $script:CookiesAddonFirefox })
    $f.SetCookiesPick.Add_Click({ Invoke-Safely {
        $d = New-Object Microsoft.Win32.OpenFileDialog
        $d.Title = 'Pick your cookies.txt'
        $d.Filter = 'Cookies file (*.txt)|*.txt|All files (*.*)|*.*'
        if ($f.SetCookies.Text) { $d.InitialDirectory = Split-Path -Parent $f.SetCookies.Text }
        if ($d.ShowDialog($w)) {
            $problem = Test-CookiesFile $d.FileName
            if ($problem -and -not (Show-AppMessage "$problem`n`nUse it anyway?" -YesText 'Use it anyway' -NoText 'Cancel' -Owner $w)) { return }
            $f.SetCookies.Text = $d.FileName
            & $noteCookies
        }
    } })
    $f.SetCookiesClear.Add_Click({ $f.SetCookies.Text = ''; & $noteCookies })
    $f.SetCookiesTest.Add_Click({ Invoke-Safely {
        $file = $f.SetCookies.Text
        if (-not $file) { return }
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { Show-CookieResult 'Out' 'That cookies file isn''t there any more. Pick it again with Cookies file....'; return }
        $local = Test-CookiesSignIn $file
        if (-not $local.Ok) { Write-AppLog 'Cookies test: Out (file)'; Show-CookieResult 'Out' $local.Text; return }
        if (-not $script:Ytdlp) { Show-CookieResult 'Unknown' 'The file looks right, but yt-dlp isn''t on this PC yet, so YouTube can''t be asked. Install it below, then test again.'; return }
        Show-CookieResult 'Busy' 'Checking with YouTube... (a few seconds)'
        Start-CookieTest $file
    } })
    $notePattern = {
        $p = $f.SetPattern.Text
        $f.SetPatternClear.IsEnabled = [bool]$p
        $f.SetPatternNote.Text = if (-not $p.Trim()) { 'Empty: the default, %(title)s.%(ext)s, is used.' }
            elseif ($p -notmatch '%\(ext\)s') { 'The pattern needs %(ext)s (for mp4 or mp3); it will be added to the end.' }
            else { 'For example: ' + ($p -replace '%\(title\)s', 'My video' -replace '%\(channel\)s', 'Channel name' -replace '%\(uploader\)s', 'Channel name' -replace '%\(upload_date\)s', '20260115' -replace '%\(id\)s', 'dQw4w9WgXcQ' -replace '%\(ext\)s', 'mp4') }
    }
    & $notePattern
    $f.SetPattern.Add_TextChanged({ & $notePattern })
    $f.SetPatternClear.Add_Click({ $f.SetPattern.Text = ''; [void]$f.SetPattern.Focus() })
    $f.SetPatternDefault.Add_Click({ $f.SetPattern.Text = $script:DefaultPattern })
    $showTools = {
        $f.SetYtdlp.Text = if ($script:Ytdlp) { "yt-dlp $(if ($script:YtdlpVersion) { "$script:YtdlpVersion " })in $(Split-Path -Parent $script:Ytdlp)$(if ($script:Settings.LatestYtdlp) { "  ·  newest: $($script:Settings.LatestYtdlp)" })" } else { "yt-dlp isn't installed (or wasn't found). It does the downloading." }
        $f.SetFfmpeg.Text = if ($script:Ffmpeg) { "FFmpeg in $(Split-Path -Parent $script:Ffmpeg)" } else { "FFmpeg isn't installed (or wasn't found). It puts the best picture and sound together and makes MP3s." }
        $f.SetDeno.Text = if ($script:Deno) { "Deno in $(Split-Path -Parent $script:Deno) (yt-dlp uses it to get every quality YouTube has)." } else { "Deno isn't installed. It's optional: yt-dlp uses it to work out YouTube's newest tricks, so a few qualities can be missing without it." }
        $busy = [bool]$script:ToolRun
        $f.SetYtdlpUpdate.Visibility = if ($script:Ytdlp) { 'Visible' } else { 'Collapsed' }
        $f.SetYtdlpInstall.Visibility = if ($script:Ytdlp) { 'Collapsed' } else { 'Visible' }
        $f.SetFfmpegInstall.Visibility = if ($script:Ffmpeg) { 'Collapsed' } else { 'Visible' }
        $f.SetDenoInstall.Visibility = if ($script:Deno) { 'Collapsed' } else { 'Visible' }
        foreach ($b in $f.SetYtdlpUpdate, $f.SetYtdlpInstall, $f.SetFfmpegInstall, $f.SetDenoInstall) { $b.IsEnabled = -not $busy }
        if ($busy) { $f.SetSaved.Foreground = Get-Brush 'Soft'; $f.SetSaved.Text = $script:ToolRun.Label }
    }
    & $showTools
    # While Settings is open, keep the tool lines up to date (an install or update finishing).
    $tt = New-Object Windows.Threading.DispatcherTimer; $tt.Interval = [TimeSpan]::FromMilliseconds(500)
    $script:SetBusyWas = [bool]$script:ToolRun
    $tt.Add_Tick({
        try {
            $now = [bool]$script:ToolRun
            if ($now -ne $script:SetBusyWas) { $script:SetBusyWas = $now; & $showTools; if (-not $now) { $f.SetSaved.Text = '' } }
        } catch { Write-AppLog "Settings tool lines: $($_.Exception.Message)"; $this.Stop() }
    })
    $tt.Start()
    $w.Add_Closed({ $tt.Stop(); $script:SettingsWindow = $null })
    $f.SetFolderPick.Add_Click({
        $d = New-Object HomeTools.FolderDialog
        $d.Description = 'Where should downloads go?'
        $d.SelectedPath = $f.SetFolder.Text
        if ($d.ShowDialog($w) -eq 'OK') { $f.SetFolder.Text = $d.SelectedPath } })
    $f.SetFolderOpen.Add_Click({ $p = $f.SetFolder.Text; try { if (-not (Test-Path -LiteralPath $p)) { New-Item -ItemType Directory -Path $p -Force | Out-Null }; Start-Process explorer.exe "`"$p`"" } catch { [void](Show-AppMessage "The folder couldn't be opened: $($_.Exception.Message)" -Owner $w) } })
    $f.SetYtdlpUpdate.Add_Click({ Invoke-Safely { Start-YtdlpUpdate; & $showTools } })
    $f.SetYtdlpInstall.Add_Click({ Invoke-Safely { Install-Tool @('yt-dlp'); & $showTools } })
    $f.SetYtdlpPick.Add_Click({ Invoke-Safely { if (Select-ToolFile 'yt-dlp') { & $showTools } } })
    $f.SetYtdlpFind.Add_Click({ $script:Settings.YtdlpPath = ''; Save-AppSetting; Find-Tools; Start-VersionRead; Show-ToolBanner; Show-Summary; Update-DownloadButton; & $showTools })
    $f.SetYtdlpWeb.Add_Click({ Start-Process $script:YtdlpWebsite })
    $f.SetFfmpegInstall.Add_Click({ Invoke-Safely { Install-Tool @('ffmpeg'); & $showTools } })
    $f.SetFfmpegPick.Add_Click({ Invoke-Safely { if (Select-ToolFile 'ffmpeg') { & $showTools } } })
    $f.SetFfmpegFind.Add_Click({ $script:Settings.FfmpegPath = ''; Save-AppSetting; Find-Tools; Show-ToolBanner; Show-Summary; & $showTools })
    $f.SetDenoInstall.Add_Click({ Invoke-Safely { Install-Tool @('deno'); & $showTools } })
    $f.SetCancel.Add_Click({ $w.Close() })
    $f.SetSave.Add_Click({ Invoke-Safely {
        $folder = $f.SetFolder.Text
        $script:Settings.SaveFolder = if ($folder -eq (Get-DefaultFolder)) { '' } else { $folder }
        $p = $f.SetPattern.Text.Trim()
        if ($p -and $p -notmatch '%\(ext\)s') { $p = $p.TrimEnd('.') + '.%(ext)s'; $f.SetPattern.Text = $p }
        $script:Settings.NamePattern = if ($p -eq $script:DefaultPattern) { '' } else { $p }
        $script:Settings.PlaylistFolder = [string][bool]$f.SetPlaylistFolder.IsChecked
        $script:Settings.AtOnce = [string]($f.SetAtOnce.SelectedIndex + 1)
        $script:Settings.SubsMode = if ($f.SetSubsFile.IsChecked) { 'File' } else { 'Embed' }
        $script:Settings.AutoSubs = [string][bool]$f.SetAutoSubs.IsChecked
        $script:Settings.CookiesFile = [string]$f.SetCookies.Text
        $script:Settings.AutoUpdate = [string][bool]$f.SetAutoUpdate.IsChecked
        Save-AppSetting
        $f.SetSaved.Foreground = Get-Brush 'Good'
        $f.SetSaved.Text = 'Saved. Downloads that haven''t started yet use the new settings.'
        $f.SetCancel.Content = 'Close'
        Show-Summary; Show-SaveTo; Start-NextJobs
        Set-Status 'Settings saved.' 'Good'
    } })
    [void]$w.ShowDialog()
}
#endregion SETTINGS

# ---------------------------------------------------------------------------
#  Main window
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1320" Height="860" MinWidth="1080" MinHeight="660" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
    <Style x:Key="TabPick" TargetType="RadioButton">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="FontSize" Value="15"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <Border x:Name="P" Background="Transparent" CornerRadius="8" Padding="10,5,10,3" Margin="0,0,6,0">
          <StackPanel><ContentPresenter Margin="0,0,0,4"/><Border x:Name="U" Height="3" CornerRadius="2" Background="Transparent"/></StackPanel>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="P" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsChecked" Value="True"><Setter Property="FontWeight" Value="SemiBold"/><Setter TargetName="U" Property="Background" Value="{Red}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
  </Window.Resources>
  <DockPanel x:Name="Root">
    <Border DockPanel.Dock="Top" Background="{Bar}" Padding="18,12">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnSettings" Content="Settings" Style="{StaticResource BarButton}" Margin="0" ToolTip="Where downloads go, file names, subtitles, signing in, and yt-dlp, FFmpeg and Deno"/>
        </StackPanel>
        <StackPanel Orientation="Horizontal">
          <Border Background="#FFFFFF" CornerRadius="9" Padding="2" Margin="0,0,12,0" VerticalAlignment="Center">
            <Image x:Name="ImgLogo" Width="34" Height="34" RenderOptions.BitmapScalingMode="HighQuality"/>
          </Border>
          <StackPanel VerticalAlignment="Center">
            <TextBlock Text="YouTube Downloader" FontSize="20" FontWeight="SemiBold" Foreground="{BarInk}"/>
            <TextBlock x:Name="TxtSummary" Foreground="{BarInk}" Opacity="0.88" FontSize="12" TextTrimming="CharacterEllipsis"/>
          </StackPanel>
        </StackPanel>
      </DockPanel>
    </Border>
    <Border x:Name="ToolBanner" DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Warn}" BorderThickness="0,0,0,2" Padding="18,10" Visibility="Collapsed">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="12,0,0,0">
          <Button x:Name="BtnToolInstall" Style="{StaticResource Accent}" ToolTip="Install them with winget, Windows' own installer, from their official packages"/>
          <Button x:Name="BtnToolElse" Content="I have it somewhere else..." ToolTip="Show the app where yt-dlp.exe or ffmpeg.exe is"/>
          <Button x:Name="BtnToolLater" Content="Not now" Style="{StaticResource Small}" VerticalAlignment="Center" Margin="0"/>
        </StackPanel>
        <TextBlock Text="&#xE7BA;" FontFamily="Segoe MDL2 Assets" FontSize="18" Foreground="{Warn}" VerticalAlignment="Center" Margin="0,0,12,0"/>
        <TextBlock x:Name="TxtToolBanner" TextWrapping="Wrap" VerticalAlignment="Center"/>
      </DockPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,9">
      <DockPanel VerticalAlignment="Center">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnLook" Style="{StaticResource Small}"/>
          <Button x:Name="BtnHelp" Content="Help" Style="{StaticResource Small}"/>
          <Button x:Name="BtnAbout" Content="About" Style="{StaticResource Small}" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="{Soft}" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>
    <Grid Margin="16,14,16,14">
      <Grid.ColumnDefinitions><ColumnDefinition Width="1.3*" MinWidth="580"/><ColumnDefinition Width="16"/><ColumnDefinition Width="*" MinWidth="430"/></Grid.ColumnDefinitions>

      <!-- The link, what it is, and how to download it -->
      <DockPanel>
        <Border DockPanel.Dock="Top" Style="{StaticResource Card}" Padding="14,12">
          <DockPanel>
            <Button x:Name="BtnLookup" DockPanel.Dock="Right" Style="{StaticResource Accent}" Margin="8,0,0,0" ToolTip="Find out what's at the link (Enter)">
              <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Text="Look it up"/></StackPanel>
            </Button>
            <Button x:Name="BtnPaste" DockPanel.Dock="Right" Content="Paste" Margin="8,0,0,0" ToolTip="Put the copied link in the box and look it up"/>
            <Button x:Name="BtnClearLink" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="8,0,0,0" VerticalAlignment="Center" IsEnabled="False" ToolTip="Empty the box"/>
            <Grid>
              <TextBox x:Name="TxtLink" Height="38" ToolTip="A YouTube link: a video, a playlist or a channel (Ctrl+L)"/>
              <StackPanel x:Name="TxtLinkHint" Orientation="Horizontal" Margin="13,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False">
                <TextBlock Text="&#xE71B;" FontFamily="Segoe MDL2 Assets" FontSize="13" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,1,9,0"/>
                <TextBlock Text="Paste a YouTube link: a video, a playlist or a channel" Foreground="{Soft}" VerticalAlignment="Center"/>
              </StackPanel>
            </Grid>
          </DockPanel>
        </Border>

        <Border x:Name="WorkPanel" DockPanel.Dock="Top" Style="{StaticResource Card}" Padding="14,10" Margin="0,12,0,0" Visibility="Collapsed">
          <DockPanel>
            <Button x:Name="BtnStopWork" DockPanel.Dock="Right" Content="Stop" Style="{StaticResource Small}" Margin="12,0,0,0" VerticalAlignment="Center"/>
            <StackPanel VerticalAlignment="Center">
              <TextBlock x:Name="WorkLabel" FontWeight="SemiBold" TextWrapping="Wrap"/>
              <ProgressBar IsIndeterminate="True" Margin="0,8,0,0"/>
            </StackPanel>
          </DockPanel>
        </Border>

        <Border DockPanel.Dock="Bottom" Style="{StaticResource Card}" Padding="16,12" Margin="0,12,0,0">
          <StackPanel>
            <DockPanel>
              <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
                <TextBlock Text="Quality" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,0,10,0"/>
                <ComboBox x:Name="CmbQuality" Width="190" ToolTip="When YouTube hasn't got this size, the nearest smaller one is got"/>
              </StackPanel>
              <StackPanel Orientation="Horizontal">
                <RadioButton x:Name="RadVideo" Style="{StaticResource ChipPick}" GroupName="Kind">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE714;" FontFamily="Segoe MDL2 Assets" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Text="Video (MP4)"/></StackPanel>
                </RadioButton>
                <RadioButton x:Name="RadAudio" Style="{StaticResource ChipPick}" GroupName="Kind">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8D6;" FontFamily="Segoe MDL2 Assets" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Text="Audio only (MP3)"/></StackPanel>
                </RadioButton>
              </StackPanel>
            </DockPanel>
            <WrapPanel Margin="2,12,0,0">
              <CheckBox x:Name="ChkSubs" Content="English subtitles" Margin="0,0,22,0"/>
              <CheckBox x:Name="ChkThumb" Content="Keep the video's picture as the cover" ToolTip="The video's picture goes inside the file, so players and File Explorer show it"/>
            </WrapPanel>
            <DockPanel Margin="0,12,0,0">
              <Button x:Name="BtnDownload" DockPanel.Dock="Right" Style="{StaticResource Accent}" Margin="0" Padding="20,8" FontSize="15" IsEnabled="False">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE896;" FontFamily="Segoe MDL2 Assets" VerticalAlignment="Center" Margin="0,0,9,0"/><TextBlock x:Name="TxtDownload" Text="Download"/></StackPanel>
              </Button>
              <Button x:Name="BtnChangeFolder" DockPanel.Dock="Right" Content="Change..." Style="{StaticResource Small}" Margin="8,0,14,0" VerticalAlignment="Center" ToolTip="Where downloads go"/>
              <TextBlock x:Name="TxtSaveTo" Foreground="{Soft}" FontSize="12.5" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
            </DockPanel>
          </StackPanel>
        </Border>

        <Border Style="{StaticResource Card}" Padding="16,14" Margin="0,12,0,0">
          <Grid>
            <StackPanel x:Name="NoResult" VerticalAlignment="Center" HorizontalAlignment="Center" MaxWidth="460">
              <TextBlock Text="&#xE896;" FontFamily="Segoe MDL2 Assets" FontSize="40" Foreground="{Red}" HorizontalAlignment="Center"/>
              <TextBlock x:Name="TxtNoResult" TextWrapping="Wrap" TextAlignment="Center" Foreground="{Soft}" Margin="0,14,0,0" LineHeight="21"
                         Text="Copy a link to a YouTube video, a playlist or a channel, then press Paste. The video's picture, name and length show here, ready to download."/>
            </StackPanel>
            <DockPanel x:Name="ResultPanel" Visibility="Collapsed">
              <DockPanel x:Name="Header" DockPanel.Dock="Top">
                <Grid x:Name="HeadPicture" DockPanel.Dock="Left" Width="320" Height="180" Margin="0,0,16,0" VerticalAlignment="Top">
                  <Border CornerRadius="10" Background="{Tile}">
                    <TextBlock Text="&#xE768;" FontFamily="Segoe MDL2 Assets" FontSize="36" Foreground="{TileInk}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                  </Border>
                  <Image Source="{Binding BigPath}" Stretch="UniformToFill" RenderOptions.BitmapScalingMode="HighQuality">
                    <Image.Clip><RectangleGeometry Rect="0,0,320,180" RadiusX="10" RadiusY="10"/></Image.Clip>
                  </Image>
                  <Border x:Name="HeadLength" CornerRadius="4" Background="#CC000000" Padding="5,1" Margin="8" HorizontalAlignment="Right" VerticalAlignment="Bottom">
                    <TextBlock Text="{Binding Length}" Foreground="#FFFFFF" FontSize="12" FontWeight="SemiBold"/>
                  </Border>
                </Grid>
                <StackPanel VerticalAlignment="Top">
                  <Border x:Name="HeadBadgeList" Style="{StaticResource Badge}" Background="{Red}" HorizontalAlignment="Left" Margin="0,0,0,6">
                    <TextBlock Text="PLAYLIST" FontSize="10" FontWeight="Bold" Foreground="#FFFFFF"/>
                  </Border>
                  <TextBlock x:Name="TxtHeadTitle" FontSize="18" FontWeight="SemiBold" TextWrapping="Wrap" LineHeight="24"/>
                  <TextBlock x:Name="TxtHeadSub" Foreground="{Soft}" TextWrapping="Wrap" Margin="0,4,0,0"/>
                  <TextBlock x:Name="TxtHeadMore" Foreground="{Soft}" FontSize="12.5" TextWrapping="Wrap" Margin="0,6,0,0"/>
                  <Button x:Name="BtnWholeList" Content="Show the whole playlist" Style="{StaticResource Small}" HorizontalAlignment="Left" Margin="0,10,0,0" Visibility="Collapsed"
                          ToolTip="This video's link came from a playlist: list all of it"/>
                </StackPanel>
              </DockPanel>
              <DockPanel x:Name="ListPanel" Margin="0,12,0,0" Visibility="Collapsed">
                <DockPanel DockPanel.Dock="Top" Margin="0,0,0,8">
                  <TextBlock x:Name="TxtItemsCount" DockPanel.Dock="Right" Foreground="{Soft}" FontSize="12" VerticalAlignment="Center" Margin="10,0,2,0"/>
                  <Button x:Name="BtnTickNone" DockPanel.Dock="Right" Content="Unselect all" Style="{StaticResource Small}" Margin="6,0,0,0" ToolTip="Untick every video shown"/>
                  <Button x:Name="BtnTickAll" DockPanel.Dock="Right" Content="Select all" Style="{StaticResource Small}" Margin="8,0,0,0" ToolTip="Tick every video shown"/>
                  <Button x:Name="BtnClearFind" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="8,0,0,0" IsEnabled="False" ToolTip="Empty the find box"/>
                  <Grid>
                    <TextBox x:Name="TxtFindItems" Height="32" ToolTip="Show only videos with all these words in the name (Ctrl+F)"/>
                    <StackPanel x:Name="TxtFindHint" Orientation="Horizontal" Margin="12,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False">
                      <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,1,8,0"/>
                      <TextBlock Text="Find a video in this list" Foreground="{Soft}" VerticalAlignment="Center"/>
                    </StackPanel>
                  </Grid>
                </DockPanel>
                <Grid>
                  <TextBlock x:Name="TxtNoItems" Text="Nothing matches. Try fewer words." Foreground="{Soft}" Margin="8" Visibility="Collapsed"/>
                  <ListBox x:Name="LstItems" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled" SelectionMode="Extended"
                           VirtualizingPanel.IsVirtualizing="True" VirtualizingPanel.VirtualizationMode="Recycling" ScrollViewer.CanContentScroll="True">
                    <ListBox.ItemTemplate><DataTemplate>
                      <DockPanel ToolTip="{Binding Tip}">
                        <CheckBox x:Name="Tick" DockPanel.Dock="Left" IsChecked="{Binding Ticked, Mode=TwoWay}" VerticalAlignment="Center" Margin="2,0,10,0"/>
                        <TextBlock DockPanel.Dock="Left" Text="{Binding Index}" Foreground="{Soft}" FontSize="12" Width="30" TextAlignment="Right" VerticalAlignment="Center" Margin="0,0,10,0"/>
                        <Grid DockPanel.Dock="Left" Width="120" Height="68" Margin="0,0,12,0" VerticalAlignment="Center">
                          <Border CornerRadius="8" Background="{Tile}">
                            <TextBlock Text="&#xE768;" FontFamily="Segoe MDL2 Assets" FontSize="18" Foreground="{TileInk}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                          </Border>
                          <Image Source="{Binding ThumbPath}" Stretch="UniformToFill" RenderOptions.BitmapScalingMode="HighQuality">
                            <Image.Clip><RectangleGeometry Rect="0,0,120,68" RadiusX="8" RadiusY="8"/></Image.Clip>
                          </Image>
                          <Border x:Name="Len" CornerRadius="3" Background="#CC000000" Padding="4,0" Margin="5" HorizontalAlignment="Right" VerticalAlignment="Bottom">
                            <TextBlock Text="{Binding Length}" Foreground="#FFFFFF" FontSize="11" FontWeight="SemiBold"/>
                          </Border>
                        </Grid>
                        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="6,0,2,0">
                          <Border x:Name="BQueue" Style="{StaticResource Badge}" Background="{ChipOn}"><TextBlock Text="IN QUEUE" FontSize="10" FontWeight="Bold" Foreground="{ChipOnInk}"/></Border>
                          <Border x:Name="BGot" Style="{StaticResource Badge}" Background="{Good}"><TextBlock Text="GOT IT" FontSize="10" FontWeight="Bold" Foreground="#FFFFFF"/></Border>
                        </StackPanel>
                        <StackPanel x:Name="Words" VerticalAlignment="Center">
                          <TextBlock Text="{Binding Title}" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                          <TextBlock Text="{Binding Sub}" Foreground="{Soft}" FontSize="12.5" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
                        </StackPanel>
                      </DockPanel>
                      <DataTemplate.Triggers>
                        <DataTrigger Binding="{Binding Got}" Value="True"><Setter TargetName="BGot" Property="Visibility" Value="Visible"/></DataTrigger>
                        <DataTrigger Binding="{Binding Queued}" Value="True"><Setter TargetName="BQueue" Property="Visibility" Value="Visible"/></DataTrigger>
                        <DataTrigger Binding="{Binding Length}" Value=""><Setter TargetName="Len" Property="Visibility" Value="Collapsed"/></DataTrigger>
                        <DataTrigger Binding="{Binding Unavailable}" Value="True"><Setter TargetName="Tick" Property="IsEnabled" Value="False"/><Setter TargetName="Words" Property="Opacity" Value="0.5"/></DataTrigger>
                        <DataTrigger Binding="{Binding Live}" Value="True"><Setter TargetName="Tick" Property="IsEnabled" Value="False"/><Setter TargetName="Words" Property="Opacity" Value="0.5"/></DataTrigger>
                      </DataTemplate.Triggers>
                    </DataTemplate></ListBox.ItemTemplate>
                  </ListBox>
                </Grid>
              </DockPanel>
            </DockPanel>
          </Grid>
        </Border>
      </DockPanel>

      <!-- Downloads and History -->
      <Border Grid.Column="2" Style="{StaticResource Card}" Padding="14,10,14,12">
        <DockPanel>
          <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="0,0,0,8">
            <RadioButton x:Name="TabDownloads" Style="{StaticResource TabPick}" GroupName="Right">
              <StackPanel Orientation="Horizontal"><TextBlock Text="Downloads"/><TextBlock x:Name="TabCountDownloads" FontSize="12" FontWeight="Normal" Opacity="0.7" VerticalAlignment="Center" Margin="6,1,0,0"/></StackPanel>
            </RadioButton>
            <RadioButton x:Name="TabHistory" Style="{StaticResource TabPick}" GroupName="Right">
              <StackPanel Orientation="Horizontal"><TextBlock Text="History"/><TextBlock x:Name="TabCountHistory" FontSize="12" FontWeight="Normal" Opacity="0.7" VerticalAlignment="Center" Margin="6,1,0,0"/></StackPanel>
            </RadioButton>
          </StackPanel>

          <Grid>
            <DockPanel x:Name="DownloadsPanel">
              <TextBlock x:Name="TxtJobsCount" DockPanel.Dock="Top" Foreground="{Soft}" FontSize="12" Margin="4,0,0,6" TextTrimming="CharacterEllipsis"/>
              <StackPanel DockPanel.Dock="Bottom" Margin="0,8,0,0">
                <WrapPanel>
                  <Button x:Name="BtnPause" Content="Pause" Style="{StaticResource Small}" ToolTip="Pause the picked downloads, keeping what's been got (Space)"/>
                  <Button x:Name="BtnResume" Content="Resume" Style="{StaticResource Small}" ToolTip="Carry on with the picked downloads, or try a failed one again (Space)"/>
                  <Button x:Name="BtnCancel" Content="Cancel" Style="{StaticResource Small}" ToolTip="Stop the picked downloads and remove the part-done files"/>
                  <Button x:Name="BtnUp" Content="Move up" Style="{StaticResource Small}" ToolTip="Download the picked ones sooner"/>
                  <Button x:Name="BtnDown" Content="Move down" Style="{StaticResource Small}" ToolTip="Download the picked ones later"/>
                  <Button x:Name="BtnRemove" Content="Remove" Style="{StaticResource Small}" Margin="0" ToolTip="Take the picked ones off the list (Delete)"/>
                </WrapPanel>
                <WrapPanel Margin="0,6,0,0">
                  <Button x:Name="BtnPlayJob" Content="Play" Style="{StaticResource SmallAccent}" ToolTip="Open the finished download in its player"/>
                  <Button x:Name="BtnShowJob" Content="Open folder" Style="{StaticResource Small}" ToolTip="Show the file in File Explorer"/>
                  <Button x:Name="BtnWhat" Content="What happened" Style="{StaticResource Small}" ToolTip="What yt-dlp said about the picked download"/>
                  <Button x:Name="BtnClearDone" Content="Clear finished" Style="{StaticResource Small}" Margin="0"/>
                </WrapPanel>
              </StackPanel>
              <Grid>
                <TextBlock x:Name="TxtNoJobs" Text="Videos you download show here, with how far they've got. You can carry on using the app while they download." Foreground="{Soft}" FontSize="12.5" TextWrapping="Wrap" Margin="4,4" LineHeight="19"/>
                <ListBox x:Name="LstJobs" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled" SelectionMode="Extended">
                  <ListBox.ItemTemplate><DataTemplate>
                    <DockPanel ToolTip="{Binding Item.Tip}">
                      <Grid DockPanel.Dock="Left" Width="96" Height="54" Margin="0,2,10,0" VerticalAlignment="Top">
                        <Border CornerRadius="6" Background="{Tile}">
                          <TextBlock Text="&#xE768;" FontFamily="Segoe MDL2 Assets" FontSize="14" Foreground="{TileInk}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <Image Source="{Binding Item.ThumbPath}" Stretch="UniformToFill">
                          <Image.Clip><RectangleGeometry Rect="0,0,96,54" RadiusX="6" RadiusY="6"/></Image.Clip>
                        </Image>
                      </Grid>
                      <StackPanel>
                        <TextBlock Text="{Binding Name}" FontWeight="SemiBold" FontSize="13.5" TextTrimming="CharacterEllipsis"/>
                        <TextBlock Text="{Binding Sub}" Foreground="{Soft}" FontSize="12" TextTrimming="CharacterEllipsis"/>
                        <TextBlock x:Name="Det" Text="{Binding Detail}" Foreground="{Soft}" FontSize="12" TextWrapping="Wrap" Margin="0,2,0,0"/>
                        <ProgressBar x:Name="Bar" Value="{Binding Percent, Mode=OneWay}" Maximum="100" Margin="0,5,0,2"/>
                      </StackPanel>
                    </DockPanel>
                    <DataTemplate.Triggers>
                      <DataTrigger Binding="{Binding IsDone}" Value="True"><Setter TargetName="Det" Property="Foreground" Value="{Good}"/><Setter TargetName="Bar" Property="Visibility" Value="Collapsed"/></DataTrigger>
                      <DataTrigger Binding="{Binding IsBad}" Value="True"><Setter TargetName="Det" Property="Foreground" Value="{Bad}"/><Setter TargetName="Bar" Property="Visibility" Value="Collapsed"/></DataTrigger>
                      <DataTrigger Binding="{Binding State}" Value="Cancelled"><Setter TargetName="Bar" Property="Visibility" Value="Collapsed"/></DataTrigger>
                      <DataTrigger Binding="{Binding State}" Value="Waiting"><Setter TargetName="Bar" Property="Value" Value="0"/></DataTrigger>
                      <DataTrigger Binding="{Binding State}" Value="Paused"><Setter TargetName="Bar" Property="Foreground" Value="{TrackPaused}"/><Setter TargetName="Det" Property="Foreground" Value="{Warn}"/></DataTrigger>
                    </DataTemplate.Triggers>
                  </DataTemplate></ListBox.ItemTemplate>
                </ListBox>
              </Grid>
            </DockPanel>

            <DockPanel x:Name="HistoryPanel" Visibility="Collapsed">
              <DockPanel DockPanel.Dock="Top" Margin="0,0,0,8">
                <Button x:Name="BtnClearHistFind" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="8,0,0,0" IsEnabled="False" ToolTip="Empty the find box"/>
                <Grid>
                  <TextBox x:Name="TxtFindHistory" Height="32" ToolTip="Show only downloads with all these words (name, channel or playlist)"/>
                  <StackPanel x:Name="TxtFindHistHint" Orientation="Horizontal" Margin="12,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False">
                    <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,1,8,0"/>
                    <TextBlock Text="Find a download" Foreground="{Soft}" VerticalAlignment="Center"/>
                  </StackPanel>
                </Grid>
              </DockPanel>
              <TextBlock x:Name="TxtHistoryCount" DockPanel.Dock="Top" Foreground="{Soft}" FontSize="12" Margin="4,0,0,6"/>
              <WrapPanel DockPanel.Dock="Bottom" Margin="0,8,0,0">
                <Button x:Name="BtnPlayHist" Content="Play" Style="{StaticResource SmallAccent}"/>
                <Button x:Name="BtnShowHist" Content="Open folder" Style="{StaticResource Small}"/>
                <Button x:Name="BtnAgainHist" Content="Download again" Style="{StaticResource Small}" ToolTip="Get it again with the choices below the link box (for example in better quality, or if the file was deleted)"/>
                <Button x:Name="BtnRemoveHist" Content="Remove from history" Style="{StaticResource Small}" Margin="0" ToolTip="Take it off this list (the file stays)"/>
              </WrapPanel>
              <Grid>
                <TextBlock x:Name="TxtNoHistory" Foreground="{Soft}" FontSize="12.5" TextWrapping="Wrap" Margin="4,4"/>
                <ListBox x:Name="LstHistory" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled" SelectionMode="Extended"
                         VirtualizingPanel.IsVirtualizing="True" VirtualizingPanel.VirtualizationMode="Recycling" ScrollViewer.CanContentScroll="True">
                  <ListBox.ItemTemplate><DataTemplate>
                    <DockPanel ToolTip="{Binding Tip}">
                      <Grid DockPanel.Dock="Left" Width="96" Height="54" Margin="0,0,10,0" VerticalAlignment="Center">
                        <Border CornerRadius="6" Background="{Tile}">
                          <TextBlock Text="&#xE768;" FontFamily="Segoe MDL2 Assets" FontSize="14" Foreground="{TileInk}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <Image Source="{Binding ThumbPath}" Stretch="UniformToFill">
                          <Image.Clip><RectangleGeometry Rect="0,0,96,54" RadiusX="6" RadiusY="6"/></Image.Clip>
                        </Image>
                      </Grid>
                      <StackPanel VerticalAlignment="Center">
                        <TextBlock Text="{Binding Title}" FontWeight="SemiBold" FontSize="13.5" TextTrimming="CharacterEllipsis"/>
                        <TextBlock Text="{Binding Sub}" Foreground="{Soft}" FontSize="12" TextTrimming="CharacterEllipsis"/>
                        <TextBlock Text="{Binding When}" Foreground="{Soft}" FontSize="12" TextTrimming="CharacterEllipsis"/>
                      </StackPanel>
                    </DockPanel>
                  </DataTemplate></ListBox.ItemTemplate>
                </ListBox>
              </Grid>
            </DockPanel>
          </Grid>
        </DockPanel>
      </Border>
    </Grid>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $ui = $script:UI
    if (-not $ui) { return }
    $ui.TxtStatus.Text = $Text
    $ui.TxtStatus.Foreground = Get-Brush $Tone
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch {
        Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        [void](Show-AppMessage "Something went wrong:`n`n$($_.Exception.Message)")
    }
}

function Show-SaveTo {
    $ui = $script:UI
    if (-not $ui) { return }
    $ui.TxtSaveTo.Text = "Saves to $(Get-SaveFolder)"
    $ui.TxtSaveTo.ToolTip = "$(Get-SaveFolder)$(if ($script:Settings.PlaylistFolder -eq 'True') { ' (playlists and channels in a folder of their own)' })"
}

function Set-QualityList {
    <# The Quality list for Video or Audio, showing the saved choice. #>
    $ui = $script:UI
    $script:QualityLoading = $true
    if ($script:Settings.Kind -eq 'Audio') {
        $keys = @($script:AudioQualities.Keys); $ui.CmbQuality.ItemsSource = @($script:AudioQualities.Values)
        $ui.CmbQuality.SelectedIndex = [Math]::Max(0, [Array]::IndexOf($keys, [string]$script:Settings.AudioQuality))
    } else {
        $keys = @($script:VideoQualities.Keys); $ui.CmbQuality.ItemsSource = @($script:VideoQualities.Values)
        $ui.CmbQuality.SelectedIndex = [Math]::Max(0, [Array]::IndexOf($keys, [string]$script:Settings.VideoQuality))
    }
    $script:QualityLoading = $false
}

function Invoke-Click($Button) { $Button.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
if ($env:YTD_NO_SHOW) { $script:Jobs = New-Object 'System.Collections.ObjectModel.ObservableCollection[YtCore.Job]'; return }   # tests of the engine only
try {
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"   # name and version, so the title bar always shows which build is running
    $area = [Windows.SystemParameters]::WorkArea
    $window.Width  = [Math]::Min($area.Width, [Math]::Max(1320, $area.Width * 0.74))
    $window.Height = [Math]::Min($area.Height, [Math]::Max(860, $area.Height * 0.84))
    $saved = @("$($script:Settings.Window)" -split ',' | Where-Object { $_ -ne '' })
    if ($saved.Count -ge 4 -and -not $env:YTD_SELFTEST) {
        $l = [double]$saved[0]; $tp = [double]$saved[1]; $wd = [double]$saved[2]; $ht = [double]$saved[3]
        $vs = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
        $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
        if ($wd -ge 900 -and $ht -ge 500 -and $l -ge $vl - 50 -and $tp -ge $vt - 50 -and $l + 200 -le $vl + $vs -and $tp + 100 -le $vt + $vh) {
            $window.WindowStartupLocation = 'Manual'; $window.Left = $l; $window.Top = $tp; $window.Width = $wd; $window.Height = $ht
            if ($saved.Count -ge 5 -and $saved[4] -eq '1') { $window.WindowState = 'Maximized' }
        }
    }
    $zoom = [Math]::Max(1.0, [Math]::Min(1.3, $area.Width / 1900.0))
    if ($zoom -gt 1.01 -and -not $env:YTD_SELFTEST) { $window.FindName('Root').LayoutTransform = New-Object Windows.Media.ScaleTransform $zoom, $zoom }
    $icon = Get-AppIcon
    if ($icon) { $window.Icon = $icon }
    $ui = @{}
    foreach ($n in 'ImgLogo', 'TxtSummary', 'BtnSettings', 'ToolBanner', 'TxtToolBanner', 'BtnToolInstall', 'BtnToolElse', 'BtnToolLater',
                   'BtnLook', 'BtnHelp', 'BtnAbout', 'TxtStatus', 'BtnLookup', 'BtnPaste', 'BtnClearLink', 'TxtLink', 'TxtLinkHint', 'WorkPanel', 'BtnStopWork', 'WorkLabel',
                   'CmbQuality', 'RadVideo', 'RadAudio', 'ChkSubs', 'ChkThumb', 'BtnDownload', 'TxtDownload', 'BtnChangeFolder', 'TxtSaveTo',
                   'NoResult', 'TxtNoResult', 'ResultPanel', 'Header', 'HeadPicture', 'HeadBadgeList', 'TxtHeadTitle', 'TxtHeadSub', 'TxtHeadMore', 'BtnWholeList',
                   'ListPanel', 'TxtItemsCount', 'BtnTickNone', 'BtnTickAll', 'BtnClearFind', 'TxtFindItems', 'TxtFindHint', 'TxtNoItems', 'LstItems',
                   'TabDownloads', 'TabCountDownloads', 'TabHistory', 'TabCountHistory', 'DownloadsPanel', 'TxtJobsCount', 'BtnPause', 'BtnResume', 'BtnCancel', 'BtnUp', 'BtnDown', 'BtnRemove',
                   'BtnPlayJob', 'BtnShowJob', 'BtnWhat', 'BtnClearDone', 'TxtNoJobs', 'LstJobs',
                   'HistoryPanel', 'BtnClearHistFind', 'TxtFindHistory', 'TxtFindHistHint', 'TxtHistoryCount', 'BtnPlayHist', 'BtnShowHist', 'BtnAgainHist', 'BtnRemoveHist', 'TxtNoHistory', 'LstHistory') { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'YouTube-Downloader.png'
    $script:Jobs = New-Object 'System.Collections.ObjectModel.ObservableCollection[YtCore.Job]'
    $script:History = New-Object 'Collections.Generic.List[YtCore.Item]'

    $script:Timer = New-Object Windows.Threading.DispatcherTimer
    $script:Timer.Interval = [TimeSpan]::FromMilliseconds(250)
    $script:Timer.Add_Tick({ try { Update-Work } catch { Write-AppLog "Tick: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" } })

    $setLook = { $ui.BtnLook.Content = switch ($script:Settings.Look) { 'Dark' { 'Look: Dark' } 'System' { 'Look: Auto' } default { 'Look: Light' } } }
    & $setLook
    $ui.BtnLook.ToolTip = 'Light, dark, or the same as Windows. Used the next time the app starts.'
    $ui.BtnLook.Add_Click({
        $script:Settings.Look = switch ($script:Settings.Look) { 'Light' { 'Dark' } 'Dark' { 'System' } default { 'Light' } }
        Save-AppSetting; & $setLook
        Set-Status 'Look saved. It is used the next time the app starts.'
    })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })
    $ui.BtnSettings.Add_Click({ Invoke-Safely { Show-Settings } })

    # The tools bar
    $ui.BtnToolInstall.Add_Click({ Invoke-Safely { Install-Tool @($script:Missing) } })
    $ui.BtnToolElse.Add_Click({ Invoke-Safely { $n = if (-not $script:Ytdlp) { 'yt-dlp' } else { 'ffmpeg' }; [void](Select-ToolFile $n) } })
    $ui.BtnToolLater.Add_Click({ $script:BannerLater = $true; Show-ToolBanner })

    # The link
    $ui.TxtLink.Add_TextChanged({
        $ui.BtnClearLink.IsEnabled = [bool]$ui.TxtLink.Text
        $ui.TxtLinkHint.Visibility = if ($ui.TxtLink.Text) { 'Collapsed' } else { 'Visible' }
    })
    $ui.TxtLink.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { Invoke-Safely { Start-Lookup }; $e.Handled = $true } })
    $ui.BtnClearLink.Add_Click({ $ui.TxtLink.Text = ''; [void]$ui.TxtLink.Focus() })
    $ui.BtnPaste.Add_Click({ Invoke-Safely {
        $t = if ([Windows.Clipboard]::ContainsText()) { [Windows.Clipboard]::GetText() } else { '' }
        if (-not $t.Trim()) { Set-Status 'There''s no link copied yet. Copy one from the address bar, or from Share, Copy link on YouTube.' 'Warn'; return }
        $ui.TxtLink.Text = $t.Trim()
        Start-Lookup
    } })
    $ui.BtnLookup.Add_Click({ Invoke-Safely { Start-Lookup } })
    $ui.BtnStopWork.Add_Click({ Stop-Lookup })
    $ui.BtnWholeList.Add_Click({ Invoke-Safely { if ($script:ListOfVideo) { $u = "https://www.youtube.com/playlist?list=$script:ListOfVideo"; $ui.TxtLink.Text = $u; Start-Lookup } } })

    # Playlist list
    $ui.TxtFindItems.Add_TextChanged({
        $ui.BtnClearFind.IsEnabled = [bool]$ui.TxtFindItems.Text
        $ui.TxtFindHint.Visibility = if ($ui.TxtFindItems.Text) { 'Collapsed' } else { 'Visible' }
        $script:FindTimer.Stop(); $script:FindTimer.Start()
    })
    $script:FindTimer = New-Object Windows.Threading.DispatcherTimer
    $script:FindTimer.Interval = [TimeSpan]::FromMilliseconds(180)
    $script:FindTimer.Add_Tick({ $script:FindTimer.Stop(); Invoke-Safely { Show-Items } })
    $ui.BtnClearFind.Add_Click({ $ui.TxtFindItems.Text = ''; [void]$ui.TxtFindItems.Focus() })
    $ui.BtnTickAll.Add_Click({ Set-Ticks $true })
    $ui.BtnTickNone.Add_Click({ Set-Ticks $false })
    $ui.LstItems.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler]{ Update-DownloadButton })
    $ui.LstItems.Add_KeyDown({ param($s, $e)
        if ($e.Key -eq 'Space') {
            $pick = @($ui.LstItems.SelectedItems | Where-Object { -not $_.Unavailable -and -not $_.Live })
            if ($pick.Count) { $on = -not $pick[0].Ticked; foreach ($p in $pick) { $p.Ticked = $on }; Update-DownloadButton }
            $e.Handled = $true
        } })

    # Options
    $ui.RadVideo.IsChecked = $script:Settings.Kind -ne 'Audio'
    $ui.RadAudio.IsChecked = $script:Settings.Kind -eq 'Audio'
    $kindPicked = { $script:Settings.Kind = if ($ui.RadAudio.IsChecked) { 'Audio' } else { 'Video' }; Save-AppSetting; Set-QualityList; Update-DownloadButton }
    $ui.RadVideo.Add_Checked($kindPicked); $ui.RadAudio.Add_Checked($kindPicked)
    Set-QualityList
    $ui.CmbQuality.Add_SelectionChanged({
        if ($script:QualityLoading -or $ui.CmbQuality.SelectedIndex -lt 0) { return }
        if ($script:Settings.Kind -eq 'Audio') { $script:Settings.AudioQuality = @($script:AudioQualities.Keys)[$ui.CmbQuality.SelectedIndex] }
        else { $script:Settings.VideoQuality = @($script:VideoQualities.Keys)[$ui.CmbQuality.SelectedIndex] }
        Save-AppSetting })
    $ui.ChkSubs.IsChecked = $script:Settings.Subtitles -eq 'True'
    $ui.ChkSubs.Add_Click({ $script:Settings.Subtitles = [string][bool]$ui.ChkSubs.IsChecked; Save-AppSetting })
    $ui.ChkThumb.IsChecked = $script:Settings.KeepThumb -eq 'True'
    $ui.ChkThumb.Add_Click({ $script:Settings.KeepThumb = [string][bool]$ui.ChkThumb.IsChecked; Save-AppSetting })
    $ui.BtnDownload.Add_Click({ Invoke-Safely { Add-Download (Get-TickedItem) } })
    $ui.BtnChangeFolder.Add_Click({ Invoke-Safely {
        $d = New-Object HomeTools.FolderDialog
        $d.Description = 'Where should downloads go?'
        $d.SelectedPath = Get-SaveFolder
        if ($d.ShowDialog($window) -eq 'OK') {
            $script:Settings.SaveFolder = if ($d.SelectedPath -eq (Get-DefaultFolder)) { '' } else { $d.SelectedPath }
            Save-AppSetting; Show-SaveTo; Show-Summary
            Set-Status "Downloads that haven't started yet go to $(Get-SaveFolder)." 'Good'
        } } })

    # Downloads and History
    $ui.TabDownloads.Add_Checked({ Select-RightTab 'Downloads' })
    $ui.TabHistory.Add_Checked({ Invoke-Safely { Select-RightTab 'History' } })
    $ui.LstJobs.ItemsSource = $script:Jobs
    $ui.LstJobs.Add_SelectionChanged({ Show-JobState })
    $ui.LstJobs.Add_KeyDown({ param($s, $e)
        if ($e.Key -eq 'Delete') { Invoke-Safely { Remove-Download }; $e.Handled = $true }
        elseif ($e.Key -eq 'Space') {
            Invoke-Safely { $pick = @(Get-PickedJob); if ($pick | Where-Object { $_.State -in 'Waiting', 'Downloading' }) { Stop-Download -As Paused } else { Resume-Download } }
            $e.Handled = $true
        } })
    $ui.LstJobs.Add_MouseDoubleClick({ $j = $ui.LstJobs.SelectedItem; if ($j) { Invoke-Safely { if ($j.State -eq 'Done') { Open-Path $j.File $j.Folder } elseif ($j.Finished) { Show-JobLog } } } })
    $ui.BtnPause.Add_Click({ Invoke-Safely { Stop-Download -As Paused } })
    $ui.BtnResume.Add_Click({ Invoke-Safely { Resume-Download } })
    $ui.BtnCancel.Add_Click({ Invoke-Safely { Stop-Download -As Cancelled } })
    $ui.BtnUp.Add_Click({ Invoke-Safely { Move-Job -1 } })
    $ui.BtnDown.Add_Click({ Invoke-Safely { Move-Job 1 } })
    $ui.BtnRemove.Add_Click({ Invoke-Safely { Remove-Download } })
    $ui.BtnPlayJob.Add_Click({ $j = Get-PickedJob | Select-Object -First 1; if ($j) { Open-Path $j.File $j.Folder } })
    $ui.BtnShowJob.Add_Click({ $j = Get-PickedJob | Select-Object -First 1; if ($j) { Open-Path $j.File $j.Folder -ShowFolder } })
    $ui.BtnWhat.Add_Click({ Invoke-Safely { Show-JobLog } })
    $ui.BtnClearDone.Add_Click({ Invoke-Safely { Clear-Finished } })
    $script:Jobs.Add_CollectionChanged({ Show-JobState })

    $ui.TxtFindHistory.Add_TextChanged({
        $ui.BtnClearHistFind.IsEnabled = [bool]$ui.TxtFindHistory.Text
        $ui.TxtFindHistHint.Visibility = if ($ui.TxtFindHistory.Text) { 'Collapsed' } else { 'Visible' }
        $script:HistTimer.Stop(); $script:HistTimer.Start()
    })
    $script:HistTimer = New-Object Windows.Threading.DispatcherTimer
    $script:HistTimer.Interval = [TimeSpan]::FromMilliseconds(180)
    $script:HistTimer.Add_Tick({ $script:HistTimer.Stop(); Invoke-Safely { Show-History } })
    $ui.BtnClearHistFind.Add_Click({ $ui.TxtFindHistory.Text = ''; [void]$ui.TxtFindHistory.Focus() })
    $ui.LstHistory.Add_SelectionChanged({ Show-HistoryButtons })
    $ui.LstHistory.Add_MouseDoubleClick({ $h = $ui.LstHistory.SelectedItem; if ($h) { Open-Path $h.File '' } })
    $ui.LstHistory.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Delete') { Invoke-Safely { Remove-History }; $e.Handled = $true } })
    $ui.BtnPlayHist.Add_Click({ $h = $ui.LstHistory.SelectedItem; if ($h) { Open-Path $h.File '' } })
    $ui.BtnShowHist.Add_Click({ $h = $ui.LstHistory.SelectedItem; if ($h) { Open-Path $h.File (Split-Path -Parent $h.File) -ShowFolder } })
    $ui.BtnAgainHist.Add_Click({ Invoke-Safely { Add-Download @($ui.LstHistory.SelectedItems | ForEach-Object { Get-AgainItem $_ }) -Again } })
    $ui.BtnRemoveHist.Add_Click({ Invoke-Safely { Remove-History } })

    # Keys: Ctrl+L the link box, Ctrl+F Find
    $window.Add_PreviewKeyDown({ param($s, $e)
        if ([Windows.Input.Keyboard]::Modifiers -ne 'Control') { return }
        if ($e.Key -eq 'L') { [void]$ui.TxtLink.Focus(); $ui.TxtLink.SelectAll(); $e.Handled = $true }
        elseif ($e.Key -eq 'F') {
            $box = if ($ui.ListPanel.IsVisible) { $ui.TxtFindItems } else { Select-RightTab 'History'; $ui.TxtFindHistory }
            [void]$box.Focus(); $box.SelectAll(); $e.Handled = $true
        }
    })

    $window.Add_ContentRendered({ Invoke-Safely {
        [YtCore.Thumbs]::Dir = $script:ThumbDir
        [YtCore.Web]::UserAgent = "YouTube-Downloader/$script:AppVersion"
        [YtCore.Thumbs]::Prune(60)
        Get-ChildItem -LiteralPath $script:JobDir -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
        Find-Tools
        [YtCore.Archive]::Load($script:ArchivePath)
        if ([YtCore.Archive]::LastError) { Write-AppLog ([YtCore.Archive]::LastError) }
        Read-History
        Read-Queue
        Show-ToolBanner
        Show-Summary
        Show-SaveTo
        Select-RightTab $(if ($script:Settings.Tab -eq 'History') { 'History' } else { 'Downloads' })
        Show-JobState
        Update-HistoryCount
        Update-DownloadButton
        $script:Timer.Start()
        if ($script:Ytdlp) {
            Start-VersionRead
            Start-NextJobs
            if ($script:Jobs.Count) { Set-Status "$($script:Jobs.Count) download$(if ($script:Jobs.Count -ne 1) { 's' }) carried on from last time." }
            else { Set-Status 'Copy a YouTube link, then press Paste.' }
        } else { Set-Status "yt-dlp isn't installed: use Install with winget at the top." 'Warn' }
        [void]$ui.TxtLink.Focus()
    } })
    $window.Add_Closing({ param($s, $e)
        $busy = @($script:Jobs | Where-Object { $_.Runner -and -not $_.Runner.Done })
        if ($busy.Count -and -not $env:YTD_SELFTEST) {
            $who = if ($busy.Count -eq 1) { """$($busy[0].Name)"" is" } else { "$($busy.Count) videos are" }
            $go = Show-AppMessage "$who still downloading. Close anyway? They carry on from where they got to the next time the app opens." -YesText 'Close' -NoText 'Keep downloading'
            if (-not $go) { $e.Cancel = $true; return }
        }
        $script:Timer.Stop()
        Save-Queue
        foreach ($j in $busy) { $j.Runner.Kill() }
        if ($script:LookRun) { $script:LookRun.Runner.Kill() }
        if ($script:ToolRun) { Write-AppLog "Closed while: $($script:ToolRun.Label)" }
        $script:Settings.Tab = $script:RightTab
        $b = $window.RestoreBounds
        if ($b.Width -gt 0 -and $b.Height -gt 0 -and -not $env:YTD_SELFTEST) {
            $script:Settings.Window = '{0},{1},{2},{3},{4}' -f [int]$b.Left, [int]$b.Top, [int]$b.Width, [int]$b.Height, $(if ($window.WindowState -eq 'Maximized') { 1 } else { 0 })
        }
        Save-AppSetting
    })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    if ($env:YTD_SELFTEST -and (Test-Path -LiteralPath $env:YTD_SELFTEST)) { . $env:YTD_SELFTEST }   # tests only (tools\Test-Start.ps1, not in the release)
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void][Windows.MessageBox]::Show("$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath", $script:AppName, 'OK', 'Error')
    exit 1
}
