#requires -Version 5.1
# Generates claude-usage.ico — a burnt-orange rounded square with a white usage-gauge arc.
Add-Type -AssemblyName System.Drawing

$sizes = 16,24,32,48,64,128,256
$orange = [System.Drawing.Color]::FromArgb(255, 217, 119, 87)   # #D97757
$white  = [System.Drawing.Color]::FromArgb(255, 245, 245, 245)
$pngs = @()

foreach ($s in $sizes) {
    $bmp = New-Object System.Drawing.Bitmap $s, $s
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode    = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.Clear([System.Drawing.Color]::Transparent)

    # rounded-square background
    $pad = [math]::Max(1, [int]($s * 0.05))
    $w = $s - 2*$pad
    $d = [int]($s * 0.42)   # corner diameter
    if ($d -lt 2) { $d = 2 }
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $path.AddArc($pad,            $pad,            $d, $d, 180, 90)
    $path.AddArc($pad+$w-$d,      $pad,            $d, $d, 270, 90)
    $path.AddArc($pad+$w-$d,      $pad+$w-$d,      $d, $d,   0, 90)
    $path.AddArc($pad,            $pad+$w-$d,      $d, $d,  90, 90)
    $path.CloseFigure()
    $brush = New-Object System.Drawing.SolidBrush $orange
    $g.FillPath($brush, $path)

    # white gauge arc
    $penW = [math]::Max(1.5, [single]($s * 0.11))
    $pen = New-Object System.Drawing.Pen $white, $penW
    $pen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $pen.EndCap   = [System.Drawing.Drawing2D.LineCap]::Round
    $inset = [single]($s * 0.30)
    $arcSize = [single]($s - 2*$inset)
    $rectF = New-Object System.Drawing.RectangleF $inset, $inset, $arcSize, $arcSize
    $g.DrawArc($pen, $rectF, 130, 280)   # open-bottom gauge

    $pen.Dispose(); $brush.Dispose(); $path.Dispose(); $g.Dispose()

    $ms = New-Object System.IO.MemoryStream
    $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    $pngs += ,($ms.ToArray())
    $ms.Dispose(); $bmp.Dispose()
}

# assemble multi-size ICO (PNG-compressed entries)
$out = Join-Path $PSScriptRoot 'claude-usage.ico'
$fs = [System.IO.File]::Create($out)
$bw = New-Object System.IO.BinaryWriter $fs
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)   # ICONDIR
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $s = $sizes[$i]; $len = $pngs[$i].Length
    $dim = if ($s -ge 256) { 0 } else { $s }
    $bw.Write([byte]$dim); $bw.Write([byte]$dim)   # width, height
    $bw.Write([byte]0);    $bw.Write([byte]0)      # palette, reserved
    $bw.Write([uint16]1);  $bw.Write([uint16]32)   # planes, bpp
    $bw.Write([uint32]$len); $bw.Write([uint32]$offset)
    $offset += $len
}
foreach ($p in $pngs) { $bw.Write($p) }
$bw.Flush(); $fs.Close()
Write-Host "Wrote $out ($([math]::Round((Get-Item $out).Length/1kb,1)) KB, $($sizes.Count) sizes)"
