# ExplorerImageFlip

[中文](#中文) | [English](#english)

ExplorerImageFlip adds image flip commands to Windows File Explorer, so you can flip selected images without opening Photoshop or another image editor.

The same release package supports both Windows 10 and Windows 11. The installer detects the OS version automatically:

- Windows 11: installs modern File Explorer context menu commands.
- Windows 10: installs a classic File Explorer context menu submenu.

## 中文

### 功能

- 在资源管理器中直接对图片执行“水平翻转”和“垂直翻转”。
- Windows 11：在新式右键菜单中显示两个一级命令。
- Windows 10：在传统右键菜单中显示“图片翻转”子菜单，子菜单里是“水平翻转”和“垂直翻转”。
- 支持一次选择多张图片批量处理。
- 支持 `PNG`、`JPG`、`JPEG`、`BMP`、`GIF`、`TIF`、`TIFF`。
- 支持中文路径、空格路径和透明 PNG。
- 本地运行，不安装后台服务，不联网。
- 使用 Windows/Fluent 风格图标。

### 系统要求

- Windows 10 或 Windows 11
- x64 系统
- Windows PowerShell 5.1
- Windows 11 安装和卸载时需要确认 UAC 管理员提示

### 安装

从 GitHub Releases 下载 `ExplorerImageFlip-Windows10-11.zip`，解压后运行：

```powershell
.\Install.cmd
```

也可以直接双击 `Install.cmd`。Windows 11 安装过程中会弹出 UAC 提示用于导入本地证书；请在当前正在使用的 Windows 账户下运行安装，不要切换到另一个管理员账户安装，否则右键菜单会注册到那个账户。

安装脚本会自动判断系统：

- Windows 11 Build 22000 或更高版本：安装两个已签名 MSIX 包：
  - `Sando.ExplorerImageFlip.Horizontal`
  - `Sando.ExplorerImageFlip.Vertical`
- Windows 10：复制后端程序到当前用户的 `%LOCALAPPDATA%\Programs\ExplorerImageFlip`，并写入当前用户的传统右键菜单注册表项。

如果右键菜单没有立刻刷新，请重启 `explorer.exe` 或重启电脑。

### 使用

Windows 11：

1. 在资源管理器中选择一张或多张图片。
2. 打开 Windows 11 新式右键菜单。
3. 点击“水平翻转”或“垂直翻转”。

Windows 10：

1. 在资源管理器中选择一张或多张图片。
2. 打开传统右键菜单。
3. 打开“图片翻转”子菜单。
4. 点击“水平翻转”或“垂直翻转”。

注意：操作会直接覆盖原图。处理重要图片前，请先备份。

### 卸载

在安装包目录运行：

```powershell
.\Uninstall.cmd
```

卸载脚本会自动清理当前系统对应的安装内容：

- Windows 11：移除 MSIX 包，并按证书指纹清理安装时导入的本地证书。
- Windows 10：删除当前用户的传统右键菜单注册表项，并删除 `%LOCALAPPDATA%\Programs\ExplorerImageFlip`。

### 右键菜单设计说明

Windows 11 会把同一个应用包里的多个资源管理器 Verb 自动合并成应用归属的子菜单。为了让“水平翻转”和“垂直翻转”都保持为 Windows 11 新式右键菜单一级命令，本项目把它们拆成两个独立签名的 MSIX 包，每个包只声明一个命令。

Windows 10 没有 Windows 11 的新式右键菜单扩展模型，所以本项目使用传统注册表级联菜单。安装位置是当前用户范围，不写入全局 HKLM 右键菜单。

### 从源码构建

准备环境：

- Visual Studio 2022 C++ Build Tools
- Windows 10/11 SDK，需包含 `makeappx.exe` 和 `signtool.exe`
- Windows PowerShell 5.1

在项目根目录运行：

```powershell
.\Build.ps1
```

构建输出：

```text
dist\ExplorerImageFlip-Windows10-11\
dist\ExplorerImageFlip-Windows10-11.zip
```

### 测试

先构建项目：

```powershell
.\Build.ps1
```

再运行后端回归测试：

```powershell
.\tests\Test-ImageFlip.ps1
```

`Build.ps1` 会同时编译并运行 native COM smoke test。

### 项目结构

```text
assets\       Fluent 风格图标和 MSIX logo
installer\    统一安装和卸载脚本
native\       Windows 11 IExplorerCommand 扩展
src\          C# 图像翻转后端和 MSIX manifest
tests\        图像处理回归测试
Build.ps1     一键构建脚本
```

### 许可

本项目使用 MIT License。详见 [LICENSE](LICENSE)。

## English

### Features

- Adds **Horizontal Flip** and **Vertical Flip** commands to Windows File Explorer.
- Windows 11: shows two top-level commands in the modern context menu.
- Windows 10: shows an **Image Flip** submenu in the classic context menu.
- Supports multi-select batch processing.
- Supports `PNG`, `JPG`, `JPEG`, `BMP`, `GIF`, `TIF`, and `TIFF`.
- Handles Unicode paths, paths with spaces, and transparent PNG files.
- Runs locally with no background service and no network access.
- Uses Windows/Fluent-style icons.

### Requirements

- Windows 10 or Windows 11
- x64 Windows
- Windows PowerShell 5.1
- Windows 11 install and uninstall require approval of the Windows UAC administrator prompt

### Installation

Download `ExplorerImageFlip-Windows10-11.zip` from GitHub Releases, extract it, then run:

```powershell
.\Install.cmd
```

You can also double-click `Install.cmd`. On Windows 11, the installer shows a UAC prompt to import the local certificate. Run it from the Windows account that will use Explorer; do not switch to a different administrator account, or the context menu will be registered for that account instead.

The installer detects the OS version automatically:

- Windows 11 Build 22000 or later: installs two signed MSIX packages:
  - `Sando.ExplorerImageFlip.Horizontal`
  - `Sando.ExplorerImageFlip.Vertical`
- Windows 10: copies the backend executable to `%LOCALAPPDATA%\Programs\ExplorerImageFlip` and writes current-user classic context menu registry entries.

If the context menu does not refresh immediately, restart `explorer.exe` or reboot Windows.

### Usage

Windows 11:

1. Select one or more image files in File Explorer.
2. Open the modern Windows 11 context menu.
3. Click **Horizontal Flip** or **Vertical Flip**.

Windows 10:

1. Select one or more image files in File Explorer.
2. Open the classic context menu.
3. Open the **Image Flip** submenu.
4. Click **Horizontal Flip** or **Vertical Flip**.

Warning: selected images are overwritten in place. Back up important files before processing them.

### Uninstall

From the extracted release package, run:

```powershell
.\Uninstall.cmd
```

The uninstaller cleans up the install type for the current OS:

- Windows 11: removes the MSIX packages and cleans up the imported certificate by thumbprint.
- Windows 10: removes the current-user classic context menu registry entries and deletes `%LOCALAPPDATA%\Programs\ExplorerImageFlip`.

### Context Menu Design

Windows 11 groups multiple File Explorer verbs from the same app package into an app-attributed flyout. To keep both commands as top-level modern context menu entries, ExplorerImageFlip ships two separately signed MSIX packages, each declaring exactly one command.

Windows 10 does not have the Windows 11 modern context menu extension model, so ExplorerImageFlip uses the traditional registry-based cascading menu. The Windows 10 integration is installed per user and does not write global HKLM context menu entries.

### Build From Source

Requirements:

- Visual Studio 2022 C++ Build Tools
- Windows 10/11 SDK with `makeappx.exe` and `signtool.exe`
- Windows PowerShell 5.1

Run from the repository root:

```powershell
.\Build.ps1
```

Build output:

```text
dist\ExplorerImageFlip-Windows10-11\
dist\ExplorerImageFlip-Windows10-11.zip
```

### Tests

Build first:

```powershell
.\Build.ps1
```

Then run the backend regression tests:

```powershell
.\tests\Test-ImageFlip.ps1
```

`Build.ps1` also compiles and runs the native COM smoke test.

### Repository Layout

```text
assets\       Fluent-style icons and MSIX logos
installer\    Unified install and uninstall scripts
native\       Windows 11 IExplorerCommand extension
src\          C# image flipping backend and MSIX manifests
tests\        Image processing regression tests
Build.ps1     One-command build script
```

### License

ExplorerImageFlip is released under the MIT License. See [LICENSE](LICENSE).
