@echo off
setlocal
title TencentTranslation - stop server

set CTL=7777
set HTTP=8080

rem Use a bundled adb.exe (next to this script) if present; else adb on PATH.
if exist "%~dp0adb.exe" (set "ADB=%~dp0adb.exe") else (set "ADB=adb")

echo ==========================================================
echo  TencentTranslation - stop server
echo ==========================================================
echo.
echo Stopping the translation server...

rem Removing the control forward drops the leash: the device stops the HTTP
rem server and the background holder process (_leash.ps1) exits on its own.
"%ADB%" forward --remove tcp:%CTL% 1>nul 2>nul
"%ADB%" forward --remove tcp:%HTTP% 1>nul 2>nul

echo Done. (Pulling the USB cable stops it too.)
echo.
pause
endlocal
