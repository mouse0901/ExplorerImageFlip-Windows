#requires -Version 5.1
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
[Console]::InputEncoding = $utf8
[Console]::OutputEncoding = $utf8
$OutputEncoding = $utf8

$publisher = 'CN=Sando Explorer Image Flip'
$packageVersion = '2.1.0.0'
$certificateFileName = 'Sando.ExplorerImageFlip.cer'

$projectRoot = $PSScriptRoot
$sourceRoot = Join-Path $projectRoot 'src'
$nativeRoot = Join-Path $projectRoot 'native'
$assetsRoot = Join-Path $projectRoot 'assets'
$installerRoot = Join-Path $projectRoot 'installer'
$buildRoot = Join-Path $projectRoot 'build'
$backendBuildRoot = Join-Path $buildRoot 'package'
$distRoot = Join-Path $projectRoot 'dist'
$releaseName = 'ExplorerImageFlip-Windows10-11'
$releaseRoot = Join-Path $distRoot $releaseName
$zipPath = Join-Path $distRoot ($releaseName + '.zip')

$packageDefinitions = @(
    [pscustomobject]@{
        Label = '水平翻转'
        IdentityName = 'Sando.ExplorerImageFlip.Horizontal'
        FileName = "Sando.ExplorerImageFlip.Horizontal_${packageVersion}_x64.msix"
        ManifestPath = Join-Path $sourceRoot 'AppxManifest.Horizontal.xml'
        PackageRoot = Join-Path $buildRoot 'package-horizontal'
    },
    [pscustomobject]@{
        Label = '垂直翻转'
        IdentityName = 'Sando.ExplorerImageFlip.Vertical'
        FileName = "Sando.ExplorerImageFlip.Vertical_${packageVersion}_x64.msix"
        ManifestPath = Join-Path $sourceRoot 'AppxManifest.Vertical.xml'
        PackageRoot = Join-Path $buildRoot 'package-vertical'
    }
)

function Assert-File {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Description
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "$Description 尚未就绪：$Path"
    }
}

function Find-FrameworkAssembly {
    param([Parameter(Mandatory = $true)][string]$Name)

    $assembly = Get-ChildItem -Path (Join-Path $env:WINDIR 'Microsoft.NET\assembly') `
        -Filter ($Name + '.dll') -Recurse -ErrorAction SilentlyContinue |
        Sort-Object @{ Expression = { if ($_.FullName -like '*\GAC_MSIL\*') { 0 } else { 1 } } } |
        Select-Object -First 1

    if ($null -eq $assembly) {
        throw "未找到 .NET Framework 程序集：$Name"
    }

    return $assembly.FullName
}

function Find-WindowsSdkTools {
    $kitsRoot = (Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows Kits\Installed Roots' `
            -Name KitsRoot10).KitsRoot10
    if ([string]::IsNullOrWhiteSpace($kitsRoot)) {
        throw '未找到 Windows 10/11 SDK。'
    }

    $binRoot = Join-Path $kitsRoot 'bin'
    $versionDirectories = Get-ChildItem -LiteralPath $binRoot -Directory |
        Where-Object { $_.Name -match '^\d+\.\d+\.\d+\.\d+$' } |
        Sort-Object Name -Descending

    foreach ($directory in $versionDirectories) {
        $makeAppx = Join-Path $directory.FullName 'x64\makeappx.exe'
        $signTool = Join-Path $directory.FullName 'x64\signtool.exe'
        if ((Test-Path -LiteralPath $makeAppx -PathType Leaf) -and
            (Test-Path -LiteralPath $signTool -PathType Leaf)) {
            return [pscustomobject]@{
                Version = $directory.Name
                MakeAppx = $makeAppx
                SignTool = $signTool
            }
        }
    }

    throw "Windows SDK 中缺少 x64 makeappx.exe 或 signtool.exe：$binRoot"
}

function Get-OrCreateSigningCertificate {
    $minimumExpiry = (Get-Date).AddDays(30)
    $certificate = Get-ChildItem -Path Cert:\CurrentUser\My -CodeSigningCert |
        Where-Object {
            $_.Subject -eq $publisher -and
            $_.HasPrivateKey -and
            $_.NotBefore -le (Get-Date) -and
            $_.NotAfter -gt $minimumExpiry
        } |
        Sort-Object NotAfter -Descending |
        Select-Object -First 1

    if ($null -eq $certificate) {
        Write-Host '未找到可复用的签名证书，正在为当前用户生成自签代码签名证书...'
        $certificate = New-SelfSignedCertificate `
            -Type CodeSigningCert `
            -Subject $publisher `
            -FriendlyName 'Sando Explorer Image Flip MSIX Signing' `
            -CertStoreLocation 'Cert:\CurrentUser\My' `
            -KeyAlgorithm RSA `
            -KeyLength 3072 `
            -HashAlgorithm SHA256 `
            -KeySpec Signature `
            -NotAfter (Get-Date).AddYears(5)
    }
    else {
        Write-Host "复用当前用户签名证书：$($certificate.Thumbprint)"
    }

    if ($certificate.Subject -ne $publisher) {
        throw "签名证书主题与 AppxManifest Publisher 不一致：$($certificate.Subject)"
    }

    return $certificate
}

function New-PackageLogoFromIcon {
    param(
        [Parameter(Mandatory = $true)][string]$IconPath,
        [Parameter(Mandatory = $true)][string]$DestinationPath,
        [Parameter(Mandatory = $true)][int]$Size
    )

    Add-Type -AssemblyName System.Drawing
    $bitmap = New-Object System.Drawing.Bitmap $Size, $Size,
        ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $icon = New-Object System.Drawing.Icon $IconPath, 64, 64
    $iconBitmap = $icon.ToBitmap()
    try {
        $graphics.Clear([System.Drawing.Color]::Transparent)
        $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $graphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $inset = [Math]::Max(2, [int]($Size * 0.12))
        $drawSize = $Size - (2 * $inset)
        $graphics.DrawImage($iconBitmap, $inset, $inset, $drawSize, $drawSize)
        $bitmap.Save($DestinationPath, [System.Drawing.Imaging.ImageFormat]::Png)
    }
    finally {
        $iconBitmap.Dispose()
        $icon.Dispose()
        $graphics.Dispose()
        $bitmap.Dispose()
    }
}

$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$nativeBuildScript = Join-Path $nativeRoot 'Build.ps1'
$nativeDll = Join-Path $nativeRoot 'build\ImageFlipShellExt.dll'
$backendSource = Join-Path $sourceRoot 'ImageFlip.cs'
$backendManifest = Join-Path $sourceRoot 'app.manifest'
$backendConfig = Join-Path $sourceRoot 'ImageFlip.exe.config'
$horizontalIcon = Join-Path $assetsRoot 'HorizontalFlip.ico'

Assert-File -Path $csc -Description 'Windows 自带 C# 编译器'
Assert-File -Path $nativeBuildScript -Description 'native 构建脚本'
foreach ($packageDefinition in $packageDefinitions) {
    Assert-File -Path $packageDefinition.ManifestPath -Description "$($packageDefinition.Label) AppxManifest"
}
Assert-File -Path $backendSource -Description 'C# 图像处理后端源码'
Assert-File -Path $backendManifest -Description 'C# 应用清单'
Assert-File -Path $backendConfig -Description 'C# 配置文件'
Assert-File -Path $horizontalIcon -Description 'Windows 风格应用图标'

$sdk = Find-WindowsSdkTools
Write-Host "使用 Windows SDK：$($sdk.Version)"

Write-Host '编译 x64 native IExplorerCommand 扩展...'
& $nativeBuildScript
if (-not $?) {
    throw 'native 构建脚本执行失败。'
}
Assert-File -Path $nativeDll -Description 'native IExplorerCommand DLL'

if (Test-Path -LiteralPath $buildRoot) {
    Remove-Item -LiteralPath $buildRoot -Recurse -Force
}
[void](New-Item -ItemType Directory -Force -Path $backendBuildRoot)

$presentationCore = Find-FrameworkAssembly 'PresentationCore'
$presentationFramework = Find-FrameworkAssembly 'PresentationFramework'
$windowsBase = Find-FrameworkAssembly 'WindowsBase'
$systemXaml = Find-FrameworkAssembly 'System.Xaml'
$backendExe = Join-Path $backendBuildRoot 'ImageFlip.exe'
$compilerArguments = @(
    '/nologo',
    '/target:winexe',
    '/platform:x64',
    '/optimize+',
    '/codepage:65001',
    ('/out:' + $backendExe),
    ('/win32icon:' + $horizontalIcon),
    ('/win32manifest:' + $backendManifest),
    ('/reference:' + $presentationCore),
    ('/reference:' + $presentationFramework),
    ('/reference:' + $windowsBase),
    ('/reference:' + $systemXaml),
    $backendSource
)

Write-Host '编译 x64 C# 图像处理后端...'
& $csc $compilerArguments
if ($LASTEXITCODE -ne 0) {
    throw "C# 后端编译失败，退出码：$LASTEXITCODE"
}

Copy-Item -LiteralPath $backendConfig -Destination ($backendExe + '.config')
$logoSpecifications = @(
    [pscustomobject]@{ Name = 'Square44x44Logo.png'; Size = 44 },
    [pscustomobject]@{ Name = 'Square150x150Logo.png'; Size = 150 },
    [pscustomobject]@{ Name = 'StoreLogo.png'; Size = 50 }
)
$builtPackages = @()
foreach ($packageDefinition in $packageDefinitions) {
    $packageRoot = $packageDefinition.PackageRoot
    $packageAssetsRoot = Join-Path $packageRoot 'Assets'
    [void](New-Item -ItemType Directory -Force -Path $packageRoot)
    [void](New-Item -ItemType Directory -Force -Path $packageAssetsRoot)

    Copy-Item -LiteralPath $backendExe -Destination (Join-Path $packageRoot 'ImageFlip.exe')
    Copy-Item -LiteralPath ($backendExe + '.config') -Destination (Join-Path $packageRoot 'ImageFlip.exe.config')
    Copy-Item -LiteralPath $nativeDll -Destination (Join-Path $packageRoot 'ImageFlipShellExt.dll')
    Copy-Item -LiteralPath $packageDefinition.ManifestPath -Destination (Join-Path $packageRoot 'AppxManifest.xml')

    Get-ChildItem -LiteralPath $assetsRoot -File |
        Where-Object { $_.Extension -in @('.ico', '.png') } |
        Copy-Item -Destination $packageAssetsRoot

    foreach ($logo in $logoSpecifications) {
        $logoPath = Join-Path $packageAssetsRoot $logo.Name
        if (-not (Test-Path -LiteralPath $logoPath -PathType Leaf)) {
            Write-Host "assets 中没有 $($logo.Name)，从新版单色图标生成合规 PNG。"
            New-PackageLogoFromIcon -IconPath $horizontalIcon -DestinationPath $logoPath -Size $logo.Size
        }
    }

    $msixPath = Join-Path $buildRoot $packageDefinition.FileName
    Write-Host "生成 $($packageDefinition.Label) MSIX..."
    & $sdk.MakeAppx pack /d $packageRoot /p $msixPath /o
    if ($LASTEXITCODE -ne 0) {
        throw "$($packageDefinition.Label) MakeAppx 打包失败，退出码：$LASTEXITCODE"
    }
    Assert-File -Path $msixPath -Description "$($packageDefinition.Label) 未签名 MSIX"

    $builtPackages += [pscustomobject]@{
        Label = $packageDefinition.Label
        IdentityName = $packageDefinition.IdentityName
        FileName = $packageDefinition.FileName
        Path = $msixPath
    }
}

$certificate = Get-OrCreateSigningCertificate
foreach ($builtPackage in $builtPackages) {
    Write-Host "签名 $($builtPackage.Label) MSIX：$($certificate.Thumbprint)"
    & $sdk.SignTool sign /fd SHA256 /sha1 $certificate.Thumbprint /s My /v $builtPackage.Path
    if ($LASTEXITCODE -ne 0) {
        throw "$($builtPackage.Label) SignTool 签名失败，退出码：$LASTEXITCODE"
    }

    $signature = Get-AuthenticodeSignature -FilePath $builtPackage.Path
    if ($null -eq $signature.SignerCertificate -or
        $signature.SignerCertificate.Thumbprint -ne $certificate.Thumbprint) {
        throw "$($builtPackage.Label) MSIX 签名后的证书指纹与构建证书不一致。"
    }
}

$stagedReleaseRoot = Join-Path $distRoot ('.' + $releaseName + '.staging')
if (Test-Path -LiteralPath $stagedReleaseRoot) {
    Remove-Item -LiteralPath $stagedReleaseRoot -Recurse -Force
}
[void](New-Item -ItemType Directory -Force -Path $stagedReleaseRoot)

foreach ($builtPackage in $builtPackages) {
    Copy-Item -LiteralPath $builtPackage.Path -Destination (Join-Path $stagedReleaseRoot $builtPackage.FileName)
}
$cerPath = Join-Path $stagedReleaseRoot $certificateFileName
[void](Export-Certificate -Cert $certificate -FilePath $cerPath -Type CERT -Force)
Assert-File -Path $cerPath -Description '公钥证书'

foreach ($fileName in @('Install.ps1', 'Uninstall.ps1', 'Install.cmd', 'Uninstall.cmd')) {
    Copy-Item -LiteralPath (Join-Path $installerRoot $fileName) -Destination $stagedReleaseRoot
}
Copy-Item -LiteralPath (Join-Path $projectRoot 'README.md') -Destination $stagedReleaseRoot
Copy-Item -LiteralPath (Join-Path $projectRoot 'LICENSE') -Destination $stagedReleaseRoot

$classicPayloadRoot = Join-Path $stagedReleaseRoot 'Win10'
[void](New-Item -ItemType Directory -Force -Path $classicPayloadRoot)
foreach ($fileName in @(
        'ImageFlip.exe',
        'ImageFlip.exe.config'
    )) {
    Copy-Item -LiteralPath (Join-Path $backendBuildRoot $fileName) -Destination $classicPayloadRoot
}
foreach ($fileName in @(
        'HorizontalFlip.ico',
        'VerticalFlip.ico'
    )) {
    Copy-Item -LiteralPath (Join-Path $assetsRoot $fileName) -Destination $classicPayloadRoot
}

if (Test-Path -LiteralPath $releaseRoot) {
    Remove-Item -LiteralPath $releaseRoot -Recurse -Force
}
Move-Item -LiteralPath $stagedReleaseRoot -Destination $releaseRoot
$releaseCerPath = Join-Path $releaseRoot $certificateFileName

$legacyReleaseRoots = @(
    (Join-Path $distRoot 'ExplorerImageFlip'),
    (Join-Path $distRoot 'ExplorerImageFlip-Windows11')
)
foreach ($legacyReleaseRoot in $legacyReleaseRoots) {
    if (Test-Path -LiteralPath $legacyReleaseRoot) {
        Remove-Item -LiteralPath $legacyReleaseRoot -Recurse -Force
    }
}
$legacyZipPaths = @(
    (Join-Path $distRoot 'ExplorerImageFlip-Windows11.zip')
)
foreach ($legacyZipPath in $legacyZipPaths) {
    if (Test-Path -LiteralPath $legacyZipPath) {
        Remove-Item -LiteralPath $legacyZipPath -Force
    }
}
if (Test-Path -LiteralPath $zipPath) {
    Remove-Item -LiteralPath $zipPath -Force
}
Compress-Archive -LiteralPath $releaseRoot -DestinationPath $zipPath -CompressionLevel Optimal

Write-Host ''
Write-Host '构建完成。'
foreach ($builtPackage in $builtPackages) {
    $releasePackagePath = Join-Path $releaseRoot $builtPackage.FileName
    $msixHash = (Get-FileHash -LiteralPath $releasePackagePath -Algorithm SHA256).Hash
    Write-Host "$($builtPackage.Label) MSIX：$releasePackagePath"
    Write-Host "$($builtPackage.Label) MSIX SHA256：$msixHash"
}
Write-Host "CER：$releaseCerPath"
Write-Host "ZIP：$zipPath"
