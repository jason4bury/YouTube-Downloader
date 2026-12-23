<#
    Makes made-up videos for the tests (not in the release): videos.json for tools\Fake-YtDlp.ps1 and a picture
    for each video (<id>.png, plain colours and a word, nothing real) in -Root.
#>
param([Parameter(Mandatory)][string]$Root)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
if (-not (Test-Path -LiteralPath $Root)) { New-Item -ItemType Directory -Path $Root -Force | Out-Null }

$videos = @(
    [ordered]@{ id = 'Wk3BirdBox1'; title = 'Making a bird box from one plank'; channel = 'Weekend Workshop'; duration = 754; maxheight = 2160; subs = $true; word = 'BIRD BOX'; c1 = '#3E6B48'; c2 = '#A3C68C' }
    [ordered]@{ id = 'Kt1Bread001'; title = 'Simple white loaf: flour, water, salt, yeast'; channel = 'Sample Kitchen'; duration = 612; maxheight = 1080; subs = $true; word = 'WHITE'; c1 = '#8A5A2B'; c2 = '#F1D9A7' }
    [ordered]@{ id = 'Kt1Bread002'; title = 'Soft bread rolls for beginners'; channel = 'Sample Kitchen'; duration = 498; maxheight = 1080; subs = $true; word = 'ROLLS'; c1 = '#9C4F1E'; c2 = '#F5C98B' }
    [ordered]@{ id = 'Kt1Bread003'; title = 'Rye and caraway loaf'; channel = 'Sample Kitchen'; duration = 731; maxheight = 1080; subs = $false; word = 'RYE'; c1 = '#4A3423'; c2 = '#B98B5E' }
    [ordered]@{ id = 'Kt1Bread004'; title = 'No-knead overnight bread'; channel = 'Sample Kitchen'; duration = 385; maxheight = 720; subs = $true; word = 'OVERNIGHT'; c1 = '#2F4858'; c2 = '#86BBD8' }
    [ordered]@{ id = 'Kt1Bread005'; title = 'Flatbreads in a frying pan'; channel = 'Sample Kitchen'; duration = 296; maxheight = 1080; subs = $true; word = 'FLAT'; c1 = '#7A2E2E'; c2 = '#E8A87C' }
    [ordered]@{ id = 'Kt1Bread006'; title = 'Seeded wholemeal tin loaf'; channel = 'Sample Kitchen'; duration = 842; maxheight = 1080; subs = $true; word = 'SEEDED'; c1 = '#5B5B2E'; c2 = '#D6CE93' }
    [ordered]@{ id = 'Kt1Bread007'; title = 'Keeping bread fresh for longer'; channel = 'Sample Kitchen'; duration = 254; maxheight = 1080; subs = $true; word = 'FRESH'; c1 = '#33415C'; c2 = '#9DB4C0' }
    [ordered]@{ id = 'Kt1Bread008'; title = '[Private video]'; channel = ''; duration = $null; maxheight = 0; subs = $false; word = ''; c1 = '#444444'; c2 = '#777777' }
    [ordered]@{ id = 'BrokenVid01'; title = 'A video that stops part way'; channel = 'Test Channel'; duration = 60; maxheight = 720; subs = $false; word = 'OOPS'; c1 = '#555555'; c2 = '#999999' }
    [ordered]@{ id = 'Ch2Garden01'; title = 'Planting spring bulbs in pots'; channel = 'Little Garden'; duration = 520; maxheight = 1080; subs = $true; word = 'BULBS'; c1 = '#4B6B2A'; c2 = '#E6D36B' }
    [ordered]@{ id = 'Ch2Garden02'; title = 'Pruning a young apple tree'; channel = 'Little Garden'; duration = 688; maxheight = 1080; subs = $true; word = 'APPLE'; c1 = '#5E2A2A'; c2 = '#C9D67A' }
    [ordered]@{ id = 'Ch2Garden03'; title = 'Building a compost bin'; channel = 'Little Garden'; duration = 901; maxheight = 1080; subs = $true; word = 'COMPOST'; c1 = '#3B2F22'; c2 = '#8FA35A' }
)
$playlists = @(
    [ordered]@{ match = 'list=PLbread'; id = 'PLbreadSample'; title = 'Simple bread at home'; channel = 'Sample Kitchen'; ids = @('Kt1Bread001', 'Kt1Bread002', 'Kt1Bread003', 'Kt1Bread004', 'Kt1Bread005', 'Kt1Bread006', 'Kt1Bread007', 'Kt1Bread008') }
    [ordered]@{ match = '@LittleGarden/videos'; id = 'UCgardenSample'; title = 'Little Garden - Videos'; channel = 'Little Garden'; ids = @('Ch2Garden01', 'Ch2Garden02', 'Ch2Garden03') }
)
ConvertTo-Json -InputObject ([ordered]@{ videos = $videos; playlists = $playlists }) -Depth 6 | Set-Content -LiteralPath (Join-Path $Root 'videos.json') -Encoding UTF8

foreach ($v in $videos) {
    if (-not $v.word) { continue }
    $bmp = New-Object Drawing.Bitmap 640, 360
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'AntiAliasGridFit'
    $c1 = [Drawing.ColorTranslator]::FromHtml($v.c1); $c2 = [Drawing.ColorTranslator]::FromHtml($v.c2)
    $br = New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.Rectangle 0, 0, 640, 360), $c1, $c2, 35.0
    $g.FillRectangle($br, 0, 0, 640, 360)
    $soft = New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(40, 255, 255, 255))
    $g.FillEllipse($soft, 380, -60, 360, 360); $g.FillEllipse($soft, -120, 200, 300, 300)
    $font = New-Object Drawing.Font 'Segoe UI', 54, ([Drawing.FontStyle]::Bold), ([Drawing.GraphicsUnit]::Pixel)
    $fmt = New-Object Drawing.StringFormat; $fmt.Alignment = 'Center'; $fmt.LineAlignment = 'Center'
    $g.DrawString($v.word, $font, ([Drawing.Brushes]::White), (New-Object Drawing.RectangleF 0, 0, 640, 360), $fmt)
    $g.Dispose()
    $bmp.Save((Join-Path $Root "$($v.id).png"), [Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
}
'{"tag_name": "2099.01.01"}' | Set-Content -LiteralPath (Join-Path $Root 'release.json') -Encoding ASCII
Write-Output "Test data in $Root"
