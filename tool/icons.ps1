# Draws the app icon and writes assets for Windows.
Add-Type -AssemblyName System.Drawing
$root = Split-Path $PSScriptRoot

function New-IconPng([int]$size) {
    $bitmap = New-Object System.Drawing.Bitmap $size, $size
    $g = [System.Drawing.Graphics]::FromImage($bitmap)
    $g.SmoothingMode = 'AntiAlias'
    $s = $size / 108.0
    $teal = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(15, 118, 110))
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = 44 * $s; $m = 2 * $s; $e = $size - $m - $d
    $path.AddArc($m, $m, $d, $d, 180, 90)
    $path.AddArc($e, $m, $d, $d, 270, 90)
    $path.AddArc($e, $e, $d, $d, 0, 90)
    $path.AddArc($m, $e, $d, $d, 90, 90)
    $path.CloseFigure()
    $g.FillPath($teal, $path)
    # Two opposite arrows, enlarged compared with the Android safe zone.
    foreach ($shape in @(
        @(40,28, 58,48, 46,48, 46,78, 34,78, 34,48, 22,48),
        @(68,80, 50,60, 62,60, 62,30, 74,30, 74,60, 86,60))) {
        $points = for ($i = 0; $i -lt $shape.Count; $i += 2) {
            New-Object System.Drawing.PointF ($shape[$i] * $s), ($shape[$i + 1] * $s)
        }
        $g.FillPolygon([System.Drawing.Brushes]::White, [System.Drawing.PointF[]]$points)
    }
    $g.Dispose()
    $stream = New-Object System.IO.MemoryStream
    $bitmap.Save($stream, [System.Drawing.Imaging.ImageFormat]::Png)
    $bitmap.Dispose()
    , $stream.ToArray()
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 256
$images = foreach ($size in $sizes) { , (New-IconPng $size) }
$out = New-Object System.IO.MemoryStream
$w = New-Object System.IO.BinaryWriter $out
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $dim = [byte]($sizes[$i] % 256)
    $w.Write($dim); $w.Write($dim); $w.Write([byte]0); $w.Write([byte]0)
    $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]$images[$i].Length); $w.Write([uint32]$offset)
    $offset += $images[$i].Length
}
foreach ($image in $images) { $w.Write([byte[]]$image) }
$icon = Join-Path $root 'windows\runner\resources\app_icon.ico'
New-Item -ItemType Directory -Force (Split-Path $icon) | Out-Null
[System.IO.File]::WriteAllBytes($icon, $out.ToArray())
[System.IO.File]::WriteAllBytes((Join-Path $root 'assets\icon.png'), (New-IconPng 256))
