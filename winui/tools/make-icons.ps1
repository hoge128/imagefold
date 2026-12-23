# site/public/icon-512.png から、Windows 版のアイコンとロゴを作る（Windows の System.Drawing を使う）
Add-Type -AssemblyName System.Drawing
$source = [Drawing.Image]::FromFile((Resolve-Path "$PSScriptRoot/../../site/public/icon-512.png"))
$assets = (Resolve-Path "$PSScriptRoot/../Imanage/Assets").Path

# 幅 x 高さの透明な画像の中央に、size の大きさでアイコンを置いた PNG
function New-Png([int]$width, [int]$height, [int]$size) {
    $bitmap = [Drawing.Bitmap]::new($width, $height)
    $g = [Drawing.Graphics]::FromImage($bitmap)
    $g.InterpolationMode = 'HighQualityBicubic'
    $g.PixelOffsetMode = 'HighQuality'
    $g.DrawImage($source, [Drawing.Rectangle]::new(($width - $size) / 2, ($height - $size) / 2, $size, $size))
    $stream = [IO.MemoryStream]::new()
    $bitmap.Save($stream, [Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bitmap.Dispose()
    , $stream.ToArray()
}
function Save-Png([string]$name, [int]$width, [int]$height, [int]$size) {
    [IO.File]::WriteAllBytes("$assets/$name.png", (New-Png $width $height $size))
}

Save-Png 'StoreLogo' 50 50 50
Save-Png 'Square44x44Logo.scale-200' 88 88 88
Save-Png 'Square150x150Logo.scale-200' 300 300 160
Save-Png 'Wide310x150Logo.scale-200' 620 300 160
Save-Png 'SplashScreen.scale-200' 1240 600 256
foreach ($s in 16, 24, 32, 48, 256) {
    Save-Png "Square44x44Logo.targetsize-$s" $s $s $s
    Save-Png "Square44x44Logo.targetsize-${s}_altform-unplated" $s $s $s
    Save-Png "Square44x44Logo.targetsize-${s}_altform-lightunplated" $s $s $s
}

# .ico（PNG を並べたもの）
$sizes = 16, 20, 24, 32, 48, 64, 256
$images = $sizes | ForEach-Object { , (New-Png $_ $_ $_) }
$ico = [IO.MemoryStream]::new()
$w = [IO.BinaryWriter]::new($ico)
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $edge = [byte]($sizes[$i] % 256)
    $w.Write($edge); $w.Write($edge); $w.Write([uint16]0)
    $w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]$images[$i].Length); $w.Write([uint32]$offset)
    $offset += $images[$i].Length
}
$images | ForEach-Object { $w.Write([byte[]]$_) }
[IO.File]::WriteAllBytes("$assets/AppIcon.ico", $ico.ToArray())
$source.Dispose()
