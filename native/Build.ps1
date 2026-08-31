[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$buildDirectory = Join-Path $scriptRoot 'build'
$objectOutputDirectory = $buildDirectory + [System.IO.Path]::DirectorySeparatorChar
$assetsDirectory = [System.IO.Path]::GetFullPath((Join-Path $scriptRoot '..\assets'))
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'

if (-not (Test-Path -LiteralPath $vswhere)) {
    throw "Visual Studio locator not found: $vswhere"
}

$visualStudioRoot = & $vswhere `
    -latest `
    -products '*' `
    -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 `
    -property installationPath
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($visualStudioRoot)) {
    throw 'Visual Studio C++ Build Tools were not found.'
}

$developerCommand = Join-Path $visualStudioRoot 'Common7\Tools\VsDevCmd.bat'
if (-not (Test-Path -LiteralPath $developerCommand)) {
    throw "VsDevCmd.bat not found: $developerCommand"
}

$environmentLines = & $env:ComSpec /d /s /c `
    "`"$developerCommand`" -no_logo -arch=x64 -host_arch=x64 && set"
if ($LASTEXITCODE -ne 0) {
    throw 'Failed to initialize the Visual Studio x64 build environment.'
}

foreach ($line in $environmentLines) {
    $separator = $line.IndexOf('=')
    if ($separator -gt 0) {
        $name = $line.Substring(0, $separator)
        $value = $line.Substring($separator + 1)
        [Environment]::SetEnvironmentVariable($name, $value, 'Process')
    }
}

function Find-BuildTool {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string[]]$FallbackPaths = @()
    )

    $command = Get-Command $Name -ErrorAction SilentlyContinue
    if ($null -ne $command) {
        return $command.Source
    }

    foreach ($fallbackPath in $FallbackPaths) {
        if (Test-Path -LiteralPath $fallbackPath -PathType Leaf) {
            return $fallbackPath
        }
    }

    throw "Build tool not found: $Name"
}

$windowsKitsRoot = (Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows Kits\Installed Roots' `
        -Name KitsRoot10).KitsRoot10
$rcFallbackPaths = @()
if (-not [string]::IsNullOrWhiteSpace($windowsKitsRoot)) {
    $sdkBinRoot = Join-Path $windowsKitsRoot 'bin'
    $rcFallbackPaths = @(Get-ChildItem -LiteralPath $sdkBinRoot -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^\d+\.\d+\.\d+\.\d+$' } |
            Sort-Object Name -Descending |
            ForEach-Object { Join-Path $_.FullName 'x64\rc.exe' })
}

$rcExe = Find-BuildTool -Name 'rc.exe' -FallbackPaths $rcFallbackPaths
$vcToolsRoot = Join-Path $visualStudioRoot 'VC\Tools\MSVC'
$clFallbackPaths = @(Get-ChildItem -LiteralPath $vcToolsRoot -Directory -ErrorAction SilentlyContinue |
        Sort-Object Name -Descending |
        ForEach-Object { Join-Path $_.FullName 'bin\Hostx64\x64\cl.exe' })
$clExe = Find-BuildTool -Name 'cl.exe' -FallbackPaths $clFallbackPaths

New-Item -ItemType Directory -Force -Path $buildDirectory | Out-Null

Push-Location $scriptRoot
try {
    $requiredIcons = @(
        'HorizontalFlip.Light.ico',
        'VerticalFlip.Light.ico',
        'HorizontalFlip.Dark.ico',
        'VerticalFlip.Dark.ico'
    )
    foreach ($iconName in $requiredIcons) {
        $iconPath = Join-Path $assetsDirectory $iconName
        if (-not (Test-Path -LiteralPath $iconPath -PathType Leaf)) {
            throw "Required Fluent icon was not found: $iconPath"
        }
    }

    & $rcExe /nologo /c65001 `
        "/fo$(Join-Path $buildDirectory 'ImageFlipShellExt.res')" `
        (Join-Path $scriptRoot 'ImageFlipShellExt.rc')
    if ($LASTEXITCODE -ne 0) {
        throw "Resource compilation failed with exit code $LASTEXITCODE."
    }

    & $clExe /nologo /std:c++17 /permissive- /EHsc /W4 /WX /utf-8 `
        /DUNICODE /D_UNICODE /DWIN32_LEAN_AND_MEAN /O2 /MT /LD `
        ('/Fo:' + $objectOutputDirectory) `
        (Join-Path $scriptRoot 'ImageFlipShellExt.cpp') `
        (Join-Path $buildDirectory 'ImageFlipShellExt.res') `
        /link "/DEF:$(Join-Path $scriptRoot 'ImageFlipShellExt.def')" `
        "/OUT:$(Join-Path $buildDirectory 'ImageFlipShellExt.dll')" `
        "/PDB:$(Join-Path $buildDirectory 'ImageFlipShellExt.pdb')" `
        "/IMPLIB:$(Join-Path $buildDirectory 'ImageFlipShellExt.lib')" `
        /DYNAMICBASE /NXCOMPAT /CETCOMPAT /guard:cf /Brepro `
        advapi32.lib ole32.lib shell32.lib
    if ($LASTEXITCODE -ne 0) {
        throw "DLL compilation failed with exit code $LASTEXITCODE."
    }

    & $clExe /nologo /std:c++17 /permissive- /EHsc /W4 /WX /utf-8 `
        /DUNICODE /D_UNICODE /DWIN32_LEAN_AND_MEAN /O2 /MT `
        ('/Fo:' + $objectOutputDirectory) `
        (Join-Path $scriptRoot 'NativeSmoke.cpp') `
        (Join-Path $scriptRoot 'ImageFlipShellExt.cpp') `
        "/Fe:$(Join-Path $buildDirectory 'NativeSmoke.exe')" `
        /link /DYNAMICBASE /NXCOMPAT /CETCOMPAT /guard:cf /Brepro `
        advapi32.lib ole32.lib shell32.lib user32.lib
    if ($LASTEXITCODE -ne 0) {
        throw "Smoke test compilation failed with exit code $LASTEXITCODE."
    }

    & (Join-Path $buildDirectory 'NativeSmoke.exe') `
        (Join-Path $buildDirectory 'ImageFlipShellExt.dll')
    if ($LASTEXITCODE -ne 0) {
        throw "Native smoke test failed with exit code $LASTEXITCODE."
    }

    Write-Output (Join-Path $buildDirectory 'ImageFlipShellExt.dll')
}
finally {
    Pop-Location
}
