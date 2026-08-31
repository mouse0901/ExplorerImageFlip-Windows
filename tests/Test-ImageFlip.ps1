[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$projectRoot = Split-Path -Parent $PSScriptRoot
$exe = Join-Path $projectRoot 'build\package\ImageFlip.exe'
$artifactRoot = Join-Path $PSScriptRoot 'artifacts'
$resolvedArtifactRoot = [IO.Path]::GetFullPath($artifactRoot)
$resolvedTestsRoot = [IO.Path]::GetFullPath($PSScriptRoot)
if (-not $resolvedArtifactRoot.StartsWith($resolvedTestsRoot, [StringComparison]::OrdinalIgnoreCase)) {
    throw "测试输出目录不安全：$resolvedArtifactRoot"
}
if (Test-Path -LiteralPath $artifactRoot) {
    Remove-Item -LiteralPath $artifactRoot -Recurse -Force
}
[void](New-Item -ItemType Directory -Path $artifactRoot)

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        throw "断言失败：$Message"
    }
}

function New-AsymmetricImage {
    param([string]$Path, [Drawing.Imaging.ImageFormat]$Format)
    $bitmap = New-Object Drawing.Bitmap 3, 2, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
    try {
        $bitmap.SetPixel(0, 0, [Drawing.Color]::FromArgb(255, 255, 0, 0))
        $bitmap.SetPixel(1, 0, [Drawing.Color]::FromArgb(255, 0, 255, 0))
        $bitmap.SetPixel(2, 0, [Drawing.Color]::FromArgb(255, 0, 0, 255))
        $bitmap.SetPixel(0, 1, [Drawing.Color]::FromArgb(255, 255, 255, 0))
        $bitmap.SetPixel(1, 1, [Drawing.Color]::FromArgb(255, 255, 0, 255))
        $bitmap.SetPixel(2, 1, [Drawing.Color]::FromArgb(0, 0, 255, 255))
        $bitmap.Save($Path, $Format)
    }
    finally {
        $bitmap.Dispose()
    }
}

function Invoke-Flip {
    param([string]$Direction, [string[]]$Files)
    $arguments = New-Object Collections.Generic.List[string]
    $arguments.Add("--$Direction")
    $arguments.Add('--quiet')
    foreach ($file in $Files) {
        $arguments.Add('"' + $file + '"')
    }
    $process = Start-Process -FilePath $exe -ArgumentList $arguments -Wait -PassThru
    if ($process.ExitCode -ne 0) {
        throw "ImageFlip.exe 失败，退出码：$($process.ExitCode)"
    }
}

function Assert-ColorNear {
    param([Drawing.Color]$Actual, [Drawing.Color]$Expected, [int]$Tolerance, [string]$Message)
    $distance = [Math]::Abs([int]$Actual.R - [int]$Expected.R) +
                [Math]::Abs([int]$Actual.G - [int]$Expected.G) +
                [Math]::Abs([int]$Actual.B - [int]$Expected.B) +
                [Math]::Abs([int]$Actual.A - [int]$Expected.A)
    Assert-True ($distance -le $Tolerance) "$Message；颜色差：$distance"
}

if (-not (Test-Path -LiteralPath $exe)) {
    throw "请先运行 Build.ps1：$exe"
}

$png = Join-Path $artifactRoot 'alpha.png'
New-AsymmetricImage -Path $png -Format ([Drawing.Imaging.ImageFormat]::Png)
$fixedTimestamp = [DateTime]::SpecifyKind([DateTime]'2024-01-02 03:04:05', [DateTimeKind]::Utc)
[IO.File]::SetLastWriteTimeUtc($png, $fixedTimestamp)
Invoke-Flip -Direction 'horizontal' -Files @($png)
$pngResult = [Drawing.Bitmap]::FromFile($png)
try {
    Assert-ColorNear $pngResult.GetPixel(0, 0) ([Drawing.Color]::Blue) 0 'PNG 水平翻转左上角'
    Assert-ColorNear $pngResult.GetPixel(2, 0) ([Drawing.Color]::Red) 0 'PNG 水平翻转右上角'
    Assert-True ($pngResult.GetPixel(0, 1).A -eq 0) 'PNG 透明通道应保留'
}
finally {
    $pngResult.Dispose()
}
Assert-True ([IO.File]::GetLastWriteTimeUtc($png) -eq $fixedTimestamp) 'PNG 修改时间应保留'

$bmp = Join-Path $artifactRoot 'vertical.bmp'
New-AsymmetricImage -Path $bmp -Format ([Drawing.Imaging.ImageFormat]::Bmp)
Invoke-Flip -Direction 'vertical' -Files @($bmp)
$bmpResult = [Drawing.Bitmap]::FromFile($bmp)
try {
    Assert-ColorNear $bmpResult.GetPixel(0, 0) ([Drawing.Color]::Yellow) 0 'BMP 垂直翻转左上角'
    Assert-ColorNear $bmpResult.GetPixel(2, 1) ([Drawing.Color]::Blue) 0 'BMP 垂直翻转右下角'
}
finally {
    $bmpResult.Dispose()
}

$multiA = Join-Path $artifactRoot 'multi-a.png'
$multiB = Join-Path $artifactRoot 'multi-b.png'
New-AsymmetricImage -Path $multiA -Format ([Drawing.Imaging.ImageFormat]::Png)
New-AsymmetricImage -Path $multiB -Format ([Drawing.Imaging.ImageFormat]::Png)
Invoke-Flip -Direction 'horizontal' -Files @($multiA, $multiB)
foreach ($path in @($multiA, $multiB)) {
    $result = [Drawing.Bitmap]::FromFile($path)
    try {
        Assert-ColorNear $result.GetPixel(0, 0) ([Drawing.Color]::Blue) 0 "批量翻转 $path"
    }
    finally {
        $result.Dispose()
    }
}

$unicodePath = Join-Path $artifactRoot '中文 空格.png'
New-AsymmetricImage -Path $unicodePath -Format ([Drawing.Imaging.ImageFormat]::Png)
Invoke-Flip -Direction 'vertical' -Files @($unicodePath)
$unicodeResult = [Drawing.Bitmap]::FromFile($unicodePath)
try {
    Assert-ColorNear $unicodeResult.GetPixel(0, 0) ([Drawing.Color]::Yellow) 0 '中文和空格路径应正确传入'
}
finally {
    $unicodeResult.Dispose()
}

$jpeg = Join-Path $artifactRoot 'sample.jpg'
$jpegBitmap = New-Object Drawing.Bitmap 120, 80
$jpegGraphics = [Drawing.Graphics]::FromImage($jpegBitmap)
try {
    $jpegGraphics.Clear([Drawing.Color]::Red)
    $jpegGraphics.FillRectangle([Drawing.Brushes]::Blue, 80, 0, 40, 80)
    $jpegBitmap.Save($jpeg, [Drawing.Imaging.ImageFormat]::Jpeg)
}
finally {
    $jpegGraphics.Dispose()
    $jpegBitmap.Dispose()
}
Invoke-Flip -Direction 'horizontal' -Files @($jpeg)
$jpegResult = [Drawing.Bitmap]::FromFile($jpeg)
try {
    $left = $jpegResult.GetPixel(10, 40)
    $right = $jpegResult.GetPixel(110, 40)
    Assert-True ($left.B -gt $left.R) 'JPEG 翻转后左侧应为蓝色'
    Assert-True ($right.R -gt $right.B) 'JPEG 翻转后右侧应为红色'
}
finally {
    $jpegResult.Dispose()
}

$corrupt = Join-Path $artifactRoot 'corrupt.png'
[IO.File]::WriteAllText($corrupt, 'not an image')
$beforeHash = (Get-FileHash -LiteralPath $corrupt -Algorithm SHA256).Hash
$failed = Start-Process -FilePath $exe -ArgumentList @('--horizontal', '--quiet', ('"' + $corrupt + '"')) -Wait -PassThru
Assert-True ($failed.ExitCode -ne 0) '损坏图像应返回失败状态'
$afterHash = (Get-FileHash -LiteralPath $corrupt -Algorithm SHA256).Hash
Assert-True ($beforeHash -eq $afterHash) '损坏图像失败后不应修改原文件'

$orphanTemps = Get-ChildItem -LiteralPath $artifactRoot -Filter '*.imageflip-*.tmp' -Force
Assert-True ($orphanTemps.Count -eq 0) '不应遗留临时文件'

Write-Host '全部测试通过：PNG 透明度、水平/垂直翻转、批量、中文空格路径、JPEG、BMP、时间戳、失败回滚。'
