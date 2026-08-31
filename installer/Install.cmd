@echo off
chcp 65001 >nul
title Install Sando Explorer Image Flip
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install.ps1"
set "INSTALL_EXIT=%ERRORLEVEL%"
echo.
if not "%INSTALL_EXIT%"=="0" echo Installation failed with exit code %INSTALL_EXIT%.
pause
exit /b %INSTALL_EXIT%
