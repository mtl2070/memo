# The approved, full-bleed artwork is the source. Never overwrite it here.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$root = Split-Path -Parent $PSScriptRoot

function Export-MemoPng {
    param([Drawing.Image]$Source, [string]$RelativePath, [int]$Size)
    $bitmap = [Drawing.Bitmap]::new($Size, $Size)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    $attributes = [Drawing.Imaging.ImageAttributes]::new()
    try {
        $graphics.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $graphics.PixelOffsetMode = [Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $attributes.SetWrapMode([Drawing.Drawing2D.WrapMode]::TileFlipXY)
        $rect = [Drawing.Rectangle]::new(0, 0, $Size, $Size)
        $graphics.DrawImage($Source, $rect, 0, 0, $Source.Width, $Source.Height,
            [Drawing.GraphicsUnit]::Pixel, $attributes)
        $bitmap.Save((Join-Path $root $RelativePath), [Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $attributes.Dispose()
        $graphics.Dispose()
        $bitmap.Dispose()
    }
}

$art = [Drawing.Bitmap]::new((Join-Path $root 'assets/app_icon.png'))
if ($art.Width -ne $art.Height) { throw 'Memo artwork must be square.' }
$size = $art.Width
$rounded = [Drawing.Bitmap]::new($size, $size)
$brush = [Drawing.TextureBrush]::new($art, [Drawing.Drawing2D.WrapMode]::TileFlipXY)
$graphics = [Drawing.Graphics]::FromImage($rounded)
$path = [Drawing.Drawing2D.GraphicsPath]::new()
try {
    # Smooth corners for OS surfaces that do not provide their own mask.
    $r = $size * 0.32
    $c = $size * 0.073
    $end = $size - $r
    $edge = $size - $c
    $path.AddBezier($r, 0, $c, 0, 0, $c, 0, $r)
    $path.AddBezier(0, $end, 0, $edge, $c, $size, $r, $size)
    $path.AddBezier($end, $size, $edge, $size, $size, $edge, $size, $end)
    $path.AddBezier($size, $r, $size, $c, $edge, 0, $end, 0)
    $path.CloseFigure()
    $graphics.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $graphics.FillPath($brush, $path)
    Export-MemoPng $rounded 'assets/launch_logo.png' 352
    foreach ($scale in 1,2,3) {
        $suffix = if ($scale -eq 1) { '' } else { "@$($scale)x" }
        Export-MemoPng $rounded "ios/Runner/Assets.xcassets/LaunchImage.imageset/LaunchImage$suffix.png" (88 * $scale)
    }
    $res = 'android/app/src/main/res'
    $sizes = @{ mdpi = 88; hdpi = 132; xhdpi = 176; xxhdpi = 264; xxxhdpi = 352 }
    foreach ($density in $sizes.Keys) {
        Export-MemoPng $rounded "$res/drawable-$density/launch_logo.png" $sizes[$density]
    }

    # The launcher masks the central 72dp of a 108dp layer. Extend just the
    # edge pixels into the overscan area, without repeating the monogram.
    $padding = [int]($size / 4)
    $extent = $size + 2 * $padding
    $adaptive = [Drawing.Bitmap]::new($extent, $extent)
    $layer = [Drawing.Graphics]::FromImage($adaptive)
    try {
        $layer.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::NearestNeighbor
        $layer.PixelOffsetMode = [Drawing.Drawing2D.PixelOffsetMode]::Half
        # Source offset and length, then destination offset and length.
        $slices = @(
            @(4, 1, 0, $padding),
            @(0, $size, $padding, $size),
            @(($size - 5), 1, ($size + $padding), $padding)
        )
        foreach ($x in $slices) {
            foreach ($y in $slices) {
                $dest = [Drawing.Rectangle]::new($x[2], $y[2], $x[3], $y[3])
                $layer.DrawImage($art, $dest, $x[0], $y[0], $x[1], $y[1], [Drawing.GraphicsUnit]::Pixel)
            }
        }
        Export-MemoPng $adaptive 'assets/app_icon_foreground.png' 648
    } finally {
        $layer.Dispose()
        $adaptive.Dispose()
    }
} finally {
    $path.Dispose()
    $graphics.Dispose()
    $brush.Dispose()
    $rounded.Dispose()
    $art.Dispose()
}

Push-Location $root
try {
    dart run flutter_launcher_icons
    if ($LASTEXITCODE -ne 0) { throw 'Launcher icon generation failed.' }
} finally {
    Pop-Location
}
