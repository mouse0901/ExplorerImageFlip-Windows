#requires -Version 5.1
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
[Console]::InputEncoding = $utf8
[Console]::OutputEncoding = $utf8
$OutputEncoding = $utf8

$certificatePath = Join-Path $PSScriptRoot 'Sando.ExplorerImageFlip.cer'
$classicInstallRoot = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)) 'Programs\ExplorerImageFlip'
$classicShellKey = 'HKCU:\Software\Classes\SystemFileAssociations\image\shell\ExplorerImageFlip'
$identityNames = @(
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
    if (Test-IsAdministrator) {
        return
    }

    Write-Host 'Windows 11 卸载需要清理本机 TrustedPeople 证书，正在请求 UAC 管理员权限...'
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
        throw "未获得管理员权限，卸载已取消。$($_.Exception.Message)"
    }

    exit $process.ExitCode
}

function Get-WindowsBuildNumber {
    return [int](Get-ItemPropertyValue `
            -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' `
            -Name CurrentBuildNumber)
}

function Test-ClassicInstallRootSafe {
    $localPrograms = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)) 'Programs'
    $resolvedBase = [IO.Path]::GetFullPath($localPrograms).TrimEnd('\')
    $resolvedRoot = [IO.Path]::GetFullPath($classicInstallRoot).TrimEnd('\')
    return $resolvedRoot.StartsWith($resolvedBase + '\', [StringComparison]::OrdinalIgnoreCase) -and
        ((Split-Path -Leaf $resolvedRoot) -eq 'ExplorerImageFlip')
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

function Remove-Windows10ClassicInstall {
    $removedAnything = $false
    if (Test-Path -LiteralPath $classicShellKey) {
        Write-Host "删除 Win10 传统菜单注册表项：$classicShellKey"
        Remove-Item -LiteralPath $classicShellKey -Recurse -Force
        $removedAnything = $true
    }

    if ((Test-Path -LiteralPath $classicInstallRoot) -and (Test-ClassicInstallRootSafe)) {
        Write-Host "删除 Win10 本地文件：$classicInstallRoot"
        Remove-Item -LiteralPath $classicInstallRoot -Recurse -Force
        $removedAnything = $true
    }
    elseif ((Test-Path -LiteralPath $classicInstallRoot) -and -not (Test-ClassicInstallRootSafe)) {
        throw "Win10 安装目录安全检查失败，已拒绝删除：$classicInstallRoot"
    }

    if ($removedAnything) {
        Update-ShellAssociations
    }

    return $removedAnything
}

function Remove-Windows11PackagedInstall {
    Invoke-ElevatedSelf

    $packages = @(foreach ($identityName in $identityNames) {
            Get-AppxPackage -Name $identityName -ErrorAction SilentlyContinue
        })
    foreach ($package in $packages) {
        Write-Host "移除包：$($package.PackageFullName)"
        Remove-AppxPackage -Package $package.PackageFullName -ErrorAction Stop
    }

    $removedCertificateCount = 0
    if (Test-Path -LiteralPath $certificatePath -PathType Leaf) {
        $certificate = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($certificatePath)
        $certificateThumbprint = $certificate.Thumbprint
        $certificateStorePath = 'Cert:\LocalMachine\TrustedPeople'
        $storedCertificates = @(Get-ChildItem -Path $certificateStorePath |
                Where-Object { $_.Thumbprint -eq $certificateThumbprint })
        foreach ($storedCertificate in $storedCertificates) {
            Write-Host "从本机 TrustedPeople 删除证书：$($storedCertificate.Thumbprint)"
            Remove-Item -LiteralPath $storedCertificate.PSPath -Force
            $removedCertificateCount++
        }

        $remainingCertificate = Get-ChildItem -Path $certificateStorePath |
            Where-Object { $_.Thumbprint -eq $certificateThumbprint } |
            Select-Object -First 1
        if ($null -ne $remainingCertificate) {
            throw "卸载后仍检测到本机 TrustedPeople 证书：$certificateThumbprint"
        }
    }
    else {
        Write-Warning "未找到签名证书文件，已跳过证书清理：$certificatePath"
    }

    $remainingPackages = @(foreach ($identityName in $identityNames) {
            Get-AppxPackage -Name $identityName -ErrorAction SilentlyContinue
        })
    if ($remainingPackages.Count -gt 0) {
        throw "卸载后仍检测到包：$(($remainingPackages.PackageFullName) -join ', ')"
    }

    return [pscustomobject]@{
        RemovedPackageCount = $packages.Count
        RemovedCertificateCount = $removedCertificateCount
    }
}

$classicRemoved = Remove-Windows10ClassicInstall
$windowsBuild = Get-WindowsBuildNumber
$windows11Result = $null
if ($windowsBuild -ge 22000) {
    $windows11Result = Remove-Windows11PackagedInstall
}

Write-Host ''
if ($classicRemoved) {
    Write-Host 'Win10 传统右键菜单已清理。'
}
else {
    Write-Host '未检测到 Win10 传统右键菜单。'
}

if ($null -ne $windows11Result) {
    if ($windows11Result.RemovedPackageCount -eq 0) {
        Write-Host '未检测到已安装的 Windows 11 MSIX 包。'
    }
    else {
        Write-Host 'Windows 11 MSIX 包已卸载。'
    }

    if ($windows11Result.RemovedCertificateCount -eq 0) {
        Write-Host '未检测到对应的本机 TrustedPeople 证书。'
    }
    else {
        Write-Host '对应的本机 TrustedPeople 证书已清理。'
    }
}

Write-Host '资源管理器图像翻转卸载完成。'
