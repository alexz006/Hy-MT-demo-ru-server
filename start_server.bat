@echo off
setlocal enabledelayedexpansion
title TencentTranslation - start server

set PKG=com.tencent.hunyuan.angelslim
set HTTP=8080
set CTL=7777
set CTLNAME=modbridge-ctl

rem Use a bundled adb.exe (next to this script, e.g. inside the release zip) if
rem present; otherwise fall back to adb on PATH.
if exist "%~dp0adb.exe" (set "ADB=%~dp0adb.exe") else (set "ADB=adb")

echo ==========================================================
echo  TencentTranslation - translation API
echo ==========================================================
echo.
echo  This starts the server in the BACKGROUND. You can CLOSE
echo  this window afterwards - the server keeps running. It
echo  stops ONLY when the USB cable is disconnected (the adb
echo  link is broken).
echo.

echo [1/4] Checking device...
"%ADB%" get-state 1>nul 2>nul
if errorlevel 1 (
    echo   ERROR: no device. Connect it and enable USB debugging.
    goto :end
)
"%ADB%" devices

echo.
echo [2/4] Launching app ^(opens the control socket^)...
"%ADB%" shell am start -n %PKG%/.MainActivity 1>nul 2>nul
rem allow notifications so the connect/disconnect toasts are shown (HyperOS)
"%ADB%" shell cmd appops set %PKG% POST_NOTIFICATION allow 1>nul 2>nul

echo.
echo [3/4] Setting up adb forwards...
"%ADB%" forward tcp:%HTTP% tcp:%HTTP% 1>nul
"%ADB%" forward tcp:%CTL% localabstract:%CTLNAME% 1>nul

rem --- device Wi-Fi IP (wlan0) for LAN access ---
rem Run adb to a temp file first: quoting a (possibly space-containing) exe path
rem together with a pipe inside for /f breaks cmd parsing on some systems.
set DEVIP=
set "MB_IPTMP=%TEMP%\modbridge_ip.txt"
"%ADB%" shell ip -f inet addr show wlan0 >"%MB_IPTMP%" 2>nul
for /f "tokens=2 delims= " %%a in ('findstr /c:"inet " "%MB_IPTMP%"') do (
    if not defined DEVIP for /f "tokens=1 delims=/" %%b in ("%%a") do set DEVIP=%%b
)
del "%MB_IPTMP%" 2>nul

echo.
echo [4/4] Starting the background leash holder...
rem Launch a DETACHED, hidden process that holds the control connection. It
rem runs independently of this window (closing this window does NOT stop it),
rem and exits only when the adb link dies (the USB cable is
rem disconnected).
start "modbridge-leash" powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0_leash.ps1" %CTL%

echo.
echo ----------------------------------------------------------
echo  Server is starting in the background. Verify with:
echo    curl http://127.0.0.1:%HTTP%/health
echo.
echo  From this PC ^(USB^):  http://127.0.0.1:%HTTP%
if defined DEVIP echo  Over network:        http://!DEVIP!:%HTTP%
echo.
echo  Examples:
echo    curl "http://127.0.0.1:%HTTP%/translate?text=Hello%%20world&to=Russian"
echo    curl -X POST "http://127.0.0.1:%HTTP%/translate?to=English" --data-binary "your text"
echo.
echo  You can CLOSE this window now - the server keeps running.
echo  To stop:  disconnect the USB cable.
echo  Full docs: USAGE.txt
echo ----------------------------------------------------------

:end
echo.
pause
endlocal
