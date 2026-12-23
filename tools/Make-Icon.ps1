<#
.SYNOPSIS
    Draws YouTube Downloader's icon: a white down arrow onto a white tray, on a solid YouTube-red tile.

.DESCRIPTION
    Writes assets\YouTube-Downloader.ico (16, 20, 24, 32, 40, 48, 64 and 256 pixels, each drawn at its own size so
    small ones stay sharp) and assets\YouTube-Downloader.png (256 pixels, for the README and About box). The tile
    fills the whole square, so the taskbar icon is full size and solid. Sizes up to 64 px are plain 32-bit
    bitmaps (the taskbar can show small PNG entries blank or faint); 256 px is PNG.
    It is a download sign on YouTube's red, not YouTube's logo (no play button).

.EXAMPLE
    .\tools\Make-Icon.ps1

.NOTES
    Copyright (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
#>

#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidatePattern('^#[0-9A-Fa-f]{6}$')][string]$Colour = '#FF0000',
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
if (-not $OutDir) { $OutDir = Join-Path $root 'assets' }
Add-Type -AssemblyName System.Drawing

function New-RoundRect([single]$X, [single]$Y, [single]$W, [single]$H, [single]$R) {
    $p = New-Object Drawing.Drawing2D.GraphicsPath
    $d = 2 * $R
    $p.AddArc($X, $Y, $d, $d, 180, 90); $p.AddArc($X + $W - $d, $Y, $d, $d, 270, 90)
    $p.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90); $p.AddArc($X, $Y + $H - $d, $d, $d, 90, 90); $p.CloseFigure()
    return $p
}

function New-IconImage([int]$Size) {
    $bmp = New-Object Drawing.Bitmap $Size, $Size, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
    $g.Clear([Drawing.Color]::Transparent)
    $s = [single]$Size
    $base = [Drawing.ColorTranslator]::FromHtml($Colour)
    $top  = [Drawing.Color]::FromArgb(255, [Math]::Min(255, $base.R + 10), [Math]::Min(255, $base.G + 40), [Math]::Min(255, $base.B + 40))
    $deep = [Drawing.Color]::FromArgb(255, [int]($base.R * 0.80), [int]($base.G * 0.80), [int]($base.B * 0.80))

    # The tile: the whole square, rounded corners (less rounded when tiny, so the corners stay filled).
    $r = if ($Size -le 24) { $s * 0.16 } else { $s * 0.22 }
    $brush = New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.RectangleF 0, 0, $s, $s), $top, $deep, 90.0
    $g.FillPath($brush, (New-RoundRect 0 0 $s $s $r))

    $white = [Drawing.Brushes]::White
    # The arrow: a thick shaft and a wide head, pointing down.
    $cx = $s / 2
    $shaftW = $s * $(if ($Size -le 24) { 0.20 } else { 0.17 })
    $shaftTop = $s * 0.15; $headTop = $s * 0.40; $tip = $s * 0.68
    $headW = $s * $(if ($Size -le 24) { 0.66 } else { 0.58 })
    $g.FillRectangle($white, [single]($cx - $shaftW / 2), [single]$shaftTop, [single]$shaftW, [single]($headTop - $shaftTop + 1))
    $head = New-Object Drawing.Drawing2D.GraphicsPath
    $pts = [Drawing.PointF[]]@(
        (New-Object Drawing.PointF ([single]($cx - $headW / 2)), ([single]$headTop)),
        (New-Object Drawing.PointF ([single]($cx + $headW / 2)), ([single]$headTop)),
        (New-Object Drawing.PointF ([single]$cx), ([single]$tip)))
    $head.AddPolygon($pts)
    $g.FillPath($white, $head)
    # The tray it lands in: a white bar near the bottom.
    $trayW = $s * 0.64; $trayH = [Math]::Max(2, $s * $(if ($Size -le 24) { 0.12 } else { 0.09 }))
    $g.FillPath($white, (New-RoundRect ($cx - $trayW / 2) ($s * 0.76) $trayW $trayH ([Math]::Max(1, $trayH / 2))))
    $g.Dispose()
    return $bmp
}

function ConvertTo-IconDib([Drawing.Bitmap]$Bmp) {
    <# A plain 32-bit bitmap entry (BITMAPINFOHEADER, rows bottom-up, then an empty AND mask). #>
    $size = $Bmp.Width
    $rect = New-Object Drawing.Rectangle 0, 0, $size, $size
    $data = $Bmp.LockBits($rect, 'ReadOnly', ([Drawing.Imaging.PixelFormat]::Format32bppArgb))
    $stride = $size * 4
    $px = New-Object byte[] ($stride * $size)
    for ($y = 0; $y -lt $size; $y++) { [Runtime.InteropServices.Marshal]::Copy([IntPtr]($data.Scan0.ToInt64() + $y * $data.Stride), $px, $y * $stride, $stride) }
    $Bmp.UnlockBits($data)
    $mask = [int]([Math]::Ceiling($size / 32.0) * 4) * $size
    $ms = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $ms
    $w.Write([uint32]40); $w.Write([int32]$size); $w.Write([int32]($size * 2)); $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]0); $w.Write([uint32]($px.Length + $mask)); $w.Write([int32]0); $w.Write([int32]0); $w.Write([uint32]0); $w.Write([uint32]0)
    for ($y = $size - 1; $y -ge 0; $y--) { $w.Write($px, $y * $stride, $stride) }
    $w.Write((New-Object byte[] $mask))
    $w.Flush()
    return , $ms.ToArray()
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 256
$entries = foreach ($sz in $sizes) {
    $img = New-IconImage $sz
    if ($sz -eq 256) {
        $img.Save((Join-Path $OutDir 'YouTube-Downloader.png'), [Drawing.Imaging.ImageFormat]::Png)
        $ms = New-Object IO.MemoryStream
        $img.Save($ms, [Drawing.Imaging.ImageFormat]::Png)
        $bytes = $ms.ToArray()
    } else { $bytes = ConvertTo-IconDib $img }
    $img.Dispose()
    , $bytes
}
$out = New-Object IO.MemoryStream
$bw = New-Object IO.BinaryWriter $out
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $sz = $sizes[$i]; $len = $entries[$i].Length
    $bw.Write([byte]($sz % 256)); $bw.Write([byte]($sz % 256)); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$len); $bw.Write([uint32]$offset)
    $offset += $len
}
foreach ($e in $entries) { $bw.Write($e) }
$bw.Flush()
[IO.File]::WriteAllBytes((Join-Path $OutDir 'YouTube-Downloader.ico'), $out.ToArray())
Write-Output "YouTube-Downloader.ico ($($sizes -join ', ') px) and YouTube-Downloader.png in $OutDir, colour $Colour"
