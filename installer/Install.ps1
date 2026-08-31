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
$certificatePath = Join-Path $PSScriptRoot 'Sando.ExplorerImageFlip.cer'
$win10PayloadRoot = Join-Path $PSScriptRoot 'Win10'
$classicInstallRoot = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)) 'Programs\ExplorerImageFlip'
$classicShellKey = 'HKCU:\Software\Classes\SystemFileAssociations\image\shell\ExplorerImageFlip'

$packageDefinitions = @(
    [pscustomobject]@{
        Label = '垂直翻转'
        IdentityName = 'Sando.ExplorerImageFlip.Vertical'
        Path = Join-Path $PSScriptRoot "Sando.ExplorerImageFlip.Vertical_${packageVersion}_x64.msix"
    },
    [pscustomobject]@{
        Label = '水平翻转'
        IdentityName = 'Sando.ExplorerImageFlip.Horizontal'
        Path = Join-Path $PSScriptRoot "Sando.ExplorerImageFlip.Horizontal_${packageVersion}_x64.msix"
    }
)
$identityNamesToRemove = @(
    'Sando.ExplorerImageFlip',
    'Sando.ExplorerImageFlip.Horizontal',
    'Sando.ExplorerImageFlip.Vertical'
)

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Invoke-ElevatedSelf {
    param([Parameter(Mandatory = $true)][string]$Reason)

    if (Test-IsAdministrator) {
        return
    }

    Write-Host $Reason
    $windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $arguments = '-NoLogo -NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $PSCommandPath
    try {
        $process = Start-Process `
            -FilePath $windowsPowerShell `
            -ArgumentList $arguments `
            -Verb RunAs `
            -Wait `
            -PassThru
    }
    catch {
        throw "未获得管理员权限，安装已取消。$($_.Exception.Message)"
    }

    exit $process.ExitCode
}

function Get-WindowsBuildNumber {
    return [int](Get-ItemPropertyValue `
            -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' `
            -Name CurrentBuildNumber)
}

function Assert-File {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Description
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "$Description 不存在：$Path"
    }
}

function Set-RegistryStringValue {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Value
    )

    [void](New-Item -Path $Path -Force)
    [void](New-ItemProperty -LiteralPath $Path -Name $Name -Value $Value -PropertyType String -Force)
}

function Set-RegistryDefaultValue {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Value
    )

    [void](New-Item -Path $Path -Force)
    $key = Get-Item -LiteralPath $Path
    $key.SetValue('', $Value, [Microsoft.Win32.RegistryValueKind]::String)
}

function Test-ClassicInstallRootSafe {
    $localPrograms = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)) 'Programs'
    $resolvedBase = [IO.Path]::GetFullPath($localPrograms).TrimEnd('\')
    $resolvedRoot = [IO.Path]::GetFullPath($classicInstallRoot).TrimEnd('\')
    return $resolvedRoot.StartsWith($resolvedBase + '\', [StringComparison]::OrdinalIgnoreCase) -and
        ((Split-Path -Leaf $resolvedRoot) -eq 'ExplorerImageFlip')
}

function Remove-Windows10ClassicInstall {
    if (Test-Path -LiteralPath $classicShellKey) {
        Remove-Item -LiteralPath $classicShellKey -Recurse -Force
    }

    if ((Test-Path -LiteralPath $classicInstallRoot) -and (Test-ClassicInstallRootSafe)) {
        Remove-Item -LiteralPath $classicInstallRoot -Recurse -Force
    }
}

function Update-ShellAssociations {
    try {
        Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class ExplorerImageFlipShellNotify
{
    [DllImport("shell32.dll")]
    public static extern void SHChangeNotify(int eventId, uint flags, IntPtr item1, IntPtr item2);
}
'@
        [ExplorerImageFlipShellNotify]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero)
    }
    catch {
        Write-Warning "未能通知 Explorer 刷新右键菜单：$($_.Exception.Message)"
    }
}

function Add-ClassicSubVerb {
    param(
        [Parameter(Mandatory = $true)][string]$ShellRoot,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Label,
        [Parameter(Mandatory = $true)][string]$IconPath,
        [Parameter(Mandatory = $true)][string]$Direction,
        [Parameter(Mandatory = $true)][string]$ExePath
    )

    $verbKey = Join-Path $ShellRoot $Name
    $commandKey = Join-Path $verbKey 'command'
    Set-RegistryStringValue -Path $verbKey -Name 'MUIVerb' -Value $Label
    Set-RegistryStringValue -Path $verbKey -Name 'Icon' -Value $IconPath
    Set-RegistryStringValue -Path $verbKey -Name 'MultiSelectModel' -Value 'Player'
    Set-RegistryDefaultValue -Path $commandKey -Value ('"{0}" --{1} --quiet "%1"' -f $ExePath, $Direction)
}

function Install-Windows10Classic {
    param([Parameter(Mandatory = $true)][int]$WindowsBuild)

    if ($WindowsBuild -lt 10240) {
        throw "此安装包仅支持 Windows 10/11；当前 Build：$WindowsBuild"
    }

    $payloadFiles = @(
        'ImageFlip.exe',
        'ImageFlip.exe.config',
        'HorizontalFlip.ico',
        'VerticalFlip.ico'
    )
    foreach ($payloadFile in $payloadFiles) {
        Assert-File -Path (Join-Path $win10PayloadRoot $payloadFile) -Description "Win10 传统菜单组件 $payloadFile"
    }

    Remove-Windows10ClassicInstall
    if (-not (Test-ClassicInstallRootSafe)) {
        throw "Win10 安装目录安全检查失败：$classicInstallRoot"
    }
    [void](New-Item -ItemType Directory -Force -Path $classicInstallRoot)

    foreach ($payloadFile in $payloadFiles) {
        Copy-Item -LiteralPath (Join-Path $win10PayloadRoot $payloadFile) -Destination $classicInstallRoot -Force
    }

    $exePath = Join-Path $classicInstallRoot 'ImageFlip.exe'
    $horizontalIconPath = Join-Path $classicInstallRoot 'HorizontalFlip.ico'
    $verticalIconPath = Join-Path $classicInstallRoot 'VerticalFlip.ico'
    $subCommandsShellRoot = Join-Path (Join-Path $classicShellKey 'ExtendedSubCommandsKey') 'Shell'

    Set-RegistryDefaultValue -Path $classicShellKey -Value ''
    Set-RegistryStringValue -Path $classicShellKey -Name 'MUIVerb' -Value '图片翻转'
    Set-RegistryStringValue -Path $classicShellKey -Name 'Icon' -Value $horizontalIconPath
    Set-RegistryStringValue -Path $classicShellKey -Name 'Position' -Value 'Top'
    Set-RegistryStringValue -Path $classicShellKey -Name 'MultiSelectModel' -Value 'Player'
    [void](New-Item -Path $subCommandsShellRoot -Force)

    Add-ClassicSubVerb `
        -ShellRoot $subCommandsShellRoot `
        -Name 'horizontal' `
        -Label '水平翻转' `
        -IconPath $horizontalIconPath `
        -Direction 'horizontal' `
        -ExePath $exePath
    Add-ClassicSubVerb `
        -ShellRoot $subCommandsShellRoot `
        -Name 'vertical' `
        -Label '垂直翻转' `
        -IconPath $verticalIconPath `
        -Direction 'vertical' `
        -ExePath $exePath

    Update-ShellAssociations

    Write-Host ''
    Write-Host '安装完成。'
    Write-Host '检测到 Windows 10，已安装传统右键菜单。'
    Write-Host '在资源管理器中右键图片，打开“图片翻转”子菜单即可使用“水平翻转”和“垂直翻转”。'
}

function Install-Windows11Packaged {
    foreach ($packageDefinition in $packageDefinitions) {
        Assert-File -Path $packageDefinition.Path -Description "$($packageDefinition.Label) MSIX"
    }
    Assert-File -Path $certificatePath -Description '签名证书'

    Remove-Windows10ClassicInstall

    Invoke-ElevatedSelf -Reason 'Windows 11 安装需要把签名证书加入本机 TrustedPeople，正在请求 UAC 管理员权限...'

    $certificate = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($certificatePath)
    if ($certificate.Subject -ne $publisher) {
        throw "证书主题与包 Publisher 不匹配：$($certificate.Subject)"
    }

    $certificateStorePath = 'Cert:\LocalMachine\TrustedPeople'
    $certificateImportedByThisRun = $false
    $storedCertificate = Get-ChildItem -Path $certificateStorePath |
        Where-Object { $_.Thumbprint -eq $certificate.Thumbprint } |
        Select-Object -First 1
    if ($null -eq $storedCertificate) {
        Write-Host "导入本机 TrustedPeople：$($certificate.Thumbprint)"
        [void](Import-Certificate `
                -FilePath $certificatePath `
                -CertStoreLocation $certificateStorePath)
        $certificateImportedByThisRun = $true
    }
    else {
        Write-Host "本机 TrustedPeople 已存在此证书：$($certificate.Thumbprint)"
    }

    $storedCertificate = Get-ChildItem -Path $certificateStorePath |
        Where-Object { $_.Thumbprint -eq $certificate.Thumbprint } |
        Select-Object -First 1
    if ($null -eq $storedCertificate) {
        throw '证书导入后未能在 LocalMachine\TrustedPeople 中找到对应指纹。'
    }

    foreach ($identityNameToRemove in $identityNamesToRemove) {
        $oldPackages = @(Get-AppxPackage -Name $identityNameToRemove -ErrorAction SilentlyContinue)
        foreach ($oldPackage in $oldPackages) {
            Write-Host "移除旧包：$($oldPackage.PackageFullName)"
            Remove-AppxPackage -Package $oldPackage.PackageFullName -ErrorAction Stop
        }
    }

    try {
        foreach ($packageDefinition in $packageDefinitions) {
            Write-Host "安装 $($packageDefinition.Label)：$($packageDefinition.Path)"
            Add-AppxPackage -Path $packageDefinition.Path -ForceApplicationShutdown -ErrorAction Stop

            $installedPackage = Get-AppxPackage -Name $packageDefinition.IdentityName -ErrorAction SilentlyContinue |
                Sort-Object Version -Descending |
                Select-Object -First 1
            if ($null -eq $installedPackage) {
                throw "Add-AppxPackage 已返回，但未找到已注册的 $($packageDefinition.IdentityName) 包。"
            }
            if ($installedPackage.Version.ToString() -ne $packageVersion) {
                throw "$($packageDefinition.Label) 安装后的版本不正确：$($installedPackage.Version)"
            }
        }
    }
    catch {
        $installError = $_
        foreach ($newIdentityName in @(
                'Sando.ExplorerImageFlip.Horizontal',
                'Sando.ExplorerImageFlip.Vertical'
            )) {
            $partiallyInstalledPackages = @(Get-AppxPackage -Name $newIdentityName -ErrorAction SilentlyContinue)
            foreach ($partiallyInstalledPackage in $partiallyInstalledPackages) {
                Remove-AppxPackage -Package $partiallyInstalledPackage.PackageFullName -ErrorAction SilentlyContinue
            }
        }

        $remainingNewPackages = @(foreach ($newIdentityName in @(
                    'Sando.ExplorerImageFlip.Horizontal',
                    'Sando.ExplorerImageFlip.Vertical'
                )) {
                Get-AppxPackage -Name $newIdentityName -ErrorAction SilentlyContinue
            })
        if ($remainingNewPackages.Count -gt 0) {
            throw "安装失败，且回滚后仍有包残留：$(($remainingNewPackages.PackageFullName) -join ', ')。原始错误：$installError"
        }

        if ($certificateImportedByThisRun) {
            $installedCertificate = Get-ChildItem -Path $certificateStorePath |
                Where-Object { $_.Thumbprint -eq $certificate.Thumbprint } |
                Select-Object -First 1
            if ($null -ne $installedCertificate) {
                Remove-Item -LiteralPath $installedCertificate.PSPath -Force
            }
        }
        throw $installError
    }

    Write-Host ''
    Write-Host '安装完成。'
    Write-Host '检测到 Windows 11，已安装新式资源管理器右键菜单扩展。'
    Write-Host '选择图片后打开新式右键菜单，即可看到“水平翻转”和“垂直翻转”。'
}

if (-not [Environment]::Is64BitOperatingSystem) {
    throw '此安装包仅支持 x64 Windows 10/11。'
}

$windowsBuild = Get-WindowsBuildNumber
if ($windowsBuild -ge 22000) {
    Install-Windows11Packaged
}
else {
    Install-Windows10Classic -WindowsBuild $windowsBuild
}
