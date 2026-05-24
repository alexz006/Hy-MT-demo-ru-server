#!/usr/bin/env bash
#
# make_release.sh — bundle the runtime files + a bundled adb + the signed APK
# into a single zip for a GitHub Release. Run AFTER _build.sh.
#
# Output: _out/Hy-MT-demo-server-<version>.zip  containing everything an end
# user needs to install and run the server without cloning the repo or having
# adb installed.
#
set -euo pipefail

PROJ_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Same BAT variable as _build.sh — path to your BatchApkTool install.
BAT="${BAT:-/d/BatchApkTool}"

winpath() { echo "$1" | sed -E 's#^/([a-zA-Z])/#\U\1:/#'; }

BIN="$BAT/bin"
APK="$BAT/_OUT_APK/Hy-MT-demo.apk"
YML="$BAT/_INPUT_APK/Hy-MT-demo/apktool.yml"
OUT="$PROJ_DIR/_out"

# ---- sanity -----------------------------------------------------------------
[ -f "$APK" ] || { echo "ERROR: APK not found at $APK — run 'bash _build.sh' first."; exit 1; }
for f in adb.exe AdbWinApi.dll AdbWinUsbApi.dll; do
  [ -f "$BIN/$f" ] || { echo "ERROR: missing $BIN/$f"; exit 1; }
done

# ---- version (from host apktool.yml, fallback to date) ----------------------
VN="$(sed -n 's/^  versionName: //p' "$YML" 2>/dev/null | head -1 | tr -d ' \r')"
[ -n "$VN" ] || VN="$(date +%Y%m%d)"

NAME="Hy-MT-demo-server"
STAGE="$OUT/release/$NAME"
rm -rf "$OUT/release"; mkdir -p "$STAGE"

# ---- stage files ------------------------------------------------------------
cp "$APK"                       "$STAGE/Hy-MT-demo-ru-server.apk"
cp "$PROJ_DIR/start_server.bat" "$STAGE/"
cp "$PROJ_DIR/install.bat"      "$STAGE/"
cp "$PROJ_DIR/_leash.ps1"       "$STAGE/"
cp "$PROJ_DIR/USAGE.txt"        "$STAGE/"
cp "$PROJ_DIR/README-RUN.txt"   "$STAGE/"
cp "$BIN/adb.exe"               "$STAGE/"
cp "$BIN/AdbWinApi.dll"         "$STAGE/"
cp "$BIN/AdbWinUsbApi.dll"      "$STAGE/"

# ---- zip (PowerShell Compress-Archive — always present on Windows) ----------
ZIP="$OUT/${NAME}-${VN}.zip"
rm -f "$ZIP"
powershell -NoProfile -Command \
  "Compress-Archive -Path '$(winpath "$STAGE")' -DestinationPath '$(winpath "$ZIP")' -Force"

echo
echo "DONE -> $ZIP"
echo "Contents:"
( cd "$STAGE" && for f in *; do echo "  $f"; done )
