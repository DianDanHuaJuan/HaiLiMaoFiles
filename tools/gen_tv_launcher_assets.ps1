# TV 专用启动资源（与手机隔离）
# 直接使用安卓侧清晰原图 hailimao_logo_1024 / ic_launcher_foreground，
# 只抠掉绿底，不改白猫与黑描边像素，避免反复重绘导致发糊。
# Banner：绿底 + 左侧清晰白猫 + 右侧「海狸猫文件」（单行、较小字号）
# 方图标：与手机同款绿底白猫

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

$root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
Set-Location $root
Write-Host "root=$root"

# 优先用 branding 1024 原图；没有则回退到手机 xxxhdpi foreground
$logoCandidates = @(
  (Join-Path $root "assets\branding\hailimao_logo_1024.png"),
  (Join-Path $root "assets\branding\app_icon.png"),
  (Join-Path $root "android\app\src\main\res\drawable-xxxhdpi\ic_launcher_foreground.png")
)
$logoPath = $null
foreach ($c in $logoCandidates) {
  if (Test-Path $c) { $logoPath = $c; break }
}
if (-not $logoPath) { throw "No Android cat source found" }
Write-Host "source=$logoPath"

$outCat = Join-Path $root "assets\branding\hailimao_cat_transparent_1024.png"
$res = Join-Path $root "android\app\src\main\res"

# 与手机 ic_launcher_background 一致，避免描边抗锯齿露色差
$bgGreen = [System.Drawing.Color]::FromArgb(255, 74, 122, 84)  # #4A7A54
$textWhite = [System.Drawing.Color]::FromArgb(255, 255, 255, 255)

function Test-IsPlate([System.Drawing.Color]$c) {
  # 只判断绿底板；白/黑/描边抗锯齿一律保留原像素
  if ($c.A -lt 8) { return $true }
  $r = [int]$c.R; $g = [int]$c.G; $b = [int]$c.B
  # 主绿板（含轻微明暗）
  if ($g -gt ($r + 10) -and $g -gt ($b + 10) -and $g -gt 50 -and $r -lt 140 -and $b -lt 130) {
    # 排除偏灰的描边抗锯齿：描边附近常是低饱和深色
    $max = [Math]::Max($r, [Math]::Max($g, $b))
    $min = [Math]::Min($r, [Math]::Min($g, $b))
    if (($max - $min) -ge 12) { return $true }
  }
  return $false
}

function New-CatFromAndroid([string]$srcPath) {
  $src = [System.Drawing.Bitmap]::FromFile($srcPath)
  $out = New-Object System.Drawing.Bitmap $src.Width, $src.Height, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  for ($y = 0; $y -lt $src.Height; $y++) {
    for ($x = 0; $x -lt $src.Width; $x++) {
      $p = $src.GetPixel($x, $y)
      if (Test-IsPlate $p) {
        $out.SetPixel($x, $y, [System.Drawing.Color]::FromArgb(0, 0, 0, 0))
      } else {
        # 原样保留：白毛、黑描边、眼睛、胡须、抗锯齿
        $out.SetPixel($x, $y, $p)
      }
    }
  }
  $src.Dispose()
  return $out
}

function Save-Png([System.Drawing.Image]$img, [string]$path) {
  $dir = Split-Path $path -Parent
  if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  $img.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
  Write-Host "wrote $path $($img.Width)x$($img.Height)"
}

function New-ScaledCat([System.Drawing.Bitmap]$cat, [int]$targetH) {
  $w = [Math]::Max(1, [int]([Math]::Round($cat.Width * ($targetH / [double]$cat.Height))))
  $bmp = New-Object System.Drawing.Bitmap $w, $targetH, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceCopy
  $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
  $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
  $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
  $g.Clear([System.Drawing.Color]::Transparent)
  $g.DrawImage($cat, 0, 0, $w, $targetH)
  $g.Dispose()
  return $bmp
}

function New-TvBanner([System.Drawing.Bitmap]$cat, [int]$w, [int]$h, [string]$title) {
  $bmp = New-Object System.Drawing.Bitmap $w, $h, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
  $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
  $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
  $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
  $g.Clear($bgGreen)

  # 猫尽量大、偏左；从高清原图缩小，保留细节
  $catH = [Math]::Max(1, [int]([Math]::Round($h * 0.90)))
  $scaled = New-ScaledCat $cat $catH
  $leftPad = [Math]::Max(4, [int]([Math]::Round($w * 0.035)))
  $cy = [int](($h - $scaled.Height) / 2)
  $g.DrawImage($scaled, $leftPad, $cy)

  $textLeft = $leftPad + $scaled.Width + [Math]::Max(6, [int]([Math]::Round($w * 0.025)))
  $scaled.Dispose()

  $rightPad = [Math]::Max(6, [int]([Math]::Round($w * 0.04)))
  $textWidth = [Math]::Max(1, $w - $textLeft - $rightPad)
  $fontSize = [Math]::Max(10, [int]([Math]::Round($h * 0.15)))
  $fontFamily = "Microsoft YaHei UI"
  $fontStyle = [System.Drawing.FontStyle]::Bold
  $font = $null
  do {
    if ($null -ne $font) { $font.Dispose() }
    $font = New-Object System.Drawing.Font $fontFamily, $fontSize, $fontStyle, ([System.Drawing.GraphicsUnit]::Pixel)
    $measured = $g.MeasureString($title, $font)
    if ($measured.Width -le $textWidth -or $fontSize -le 9) { break }
    $fontSize -= 1
  } while ($true)

  $brush = New-Object System.Drawing.SolidBrush $textWhite
  $sf = New-Object System.Drawing.StringFormat
  $sf.Alignment = [System.Drawing.StringAlignment]::Near
  $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
  $sf.FormatFlags = [System.Drawing.StringFormatFlags]::NoWrap
  $textRect = New-Object System.Drawing.RectangleF $textLeft, 0, $textWidth, $h
  $g.DrawString($title, $font, $brush, $textRect, $sf)

  $font.Dispose(); $brush.Dispose(); $sf.Dispose(); $g.Dispose()
  return $bmp
}

function New-TvSquareIcon([System.Drawing.Bitmap]$srcLogo, [int]$size) {
  # 直接从安卓原图整图缩放（绿底白猫黑描边原样），最清晰
  $bmp = New-Object System.Drawing.Bitmap $size, $size, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
  $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
  $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
  $g.Clear($bgGreen)
  $g.DrawImage($srcLogo, 0, 0, $size, $size)
  $g.Dispose()
  return $bmp
}

function New-TvForeground([System.Drawing.Bitmap]$cat, [int]$size) {
  $bmp = New-Object System.Drawing.Bitmap $size, $size, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
  $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
  $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
  $g.Clear([System.Drawing.Color]::Transparent)
  # adaptive icon safe zone：约 72% 可视
  $inner = [Math]::Max(1, [int]([Math]::Round($size * 0.72)))
  $scaled = New-ScaledCat $cat $inner
  $ox = [int](($size - $scaled.Width) / 2)
  $oy = [int](($size - $scaled.Height) / 2)
  $g.DrawImage($scaled, $ox, $oy)
  $scaled.Dispose(); $g.Dispose()
  return $bmp
}

Write-Host "Extracting sharp cat from Android source (plate only)..."
$srcLogo = [System.Drawing.Bitmap]::FromFile($logoPath)
$cat = New-CatFromAndroid $logoPath
Save-Png $cat $outCat

$banners = @{
  "drawable"         = @(320, 180)
  "drawable-mdpi"    = @(160, 90)
  "drawable-hdpi"    = @(240, 135)
  "drawable-xhdpi"   = @(320, 180)
  "drawable-xxhdpi"  = @(480, 270)
  "drawable-xxxhdpi" = @(640, 360)
}
foreach ($kv in $banners.GetEnumerator()) {
  $banner = New-TvBanner $cat $kv.Value[0] $kv.Value[1] "海狸猫文件"
  Save-Png $banner (Join-Path $res "$($kv.Key)\tv_banner.png")
  $banner.Dispose()
}

$squares = @{
  "mipmap-television-mdpi"    = 80
  "mipmap-television-hdpi"    = 120
  "mipmap-television-xhdpi"   = 160
  "mipmap-television-xxhdpi"  = 240
  "mipmap-television-xxxhdpi" = 320
}
foreach ($kv in $squares.GetEnumerator()) {
  $icon = New-TvSquareIcon $srcLogo $kv.Value
  Save-Png $icon (Join-Path $res "$($kv.Key)\ic_launcher.png")
  $icon.Dispose()
}

$fgs = @{
  "drawable"                    = 432
  "drawable-television-mdpi"    = 108
  "drawable-television-hdpi"    = 162
  "drawable-television-xhdpi"   = 216
  "drawable-television-xxhdpi"  = 324
  "drawable-television-xxxhdpi" = 432
}
foreach ($kv in $fgs.GetEnumerator()) {
  $fg = New-TvForeground $cat $kv.Value
  Save-Png $fg (Join-Path $res "$($kv.Key)\ic_launcher_foreground_tv.png")
  $fg.Dispose()
}

$cat.Dispose()
$srcLogo.Dispose()
Write-Host "Done."
