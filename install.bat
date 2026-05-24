@echo off
setlocal
title TencentTranslation - install

set PKG=com.tencent.hunyuan.angelslim

rem Use a bundled adb.exe (next to this script, e.g. inside the release zip) if
rem present; otherwise fall back to adb on PATH.
if exist "%~dp0adb.exe" (set "ADB=%~dp0adb.exe") else (set "ADB=adb")

rem Install the APK shipped next to this script.
set "APK=%~dp0Hy-MT-demo-ru-server.apk"

echo ==========================================================
echo  TencentTranslation - install signed APK
echo ==========================================================
echo.

if not exist "%APK%" (
    echo   ERROR: APK not found at %APK%
    echo   Put Hy-MT-demo.apk next to this script, or build it with: bash _build.sh
    goto :end
)

echo [1/2] Checking device...
"%ADB%" get-state 1>nul 2>nul
if errorlevel 1 (
    echo   ERROR: no device. Connect it and enable USB debugging.
    goto :end
)
"%ADB%" devices

echo.
echo [2/2] Installing %APK% ...
"%ADB%" install -r "%APK%"
if errorlevel 1 (
    echo.
    echo   Install failed. If it is a signature/version conflict, uninstall first:
    echo     "%ADB%" uninstall %PKG%
    echo   then re-run this script.
    goto :end
)
echo.
echo   Installed. Next: run start_server.bat to start the translation server.

:end
echo.
pause
endlocal
