@echo off
chcp 65001 >nul
title Uninstall Sando Explorer Image Flip
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Uninstall.ps1"
set "UNINSTALL_EXIT=%ERRORLEVEL%"
echo.
if not "%UNINSTALL_EXIT%"=="0" echo Uninstallation failed with exit code %UNINSTALL_EXIT%.
pause
exit /b %UNINSTALL_EXIT%
