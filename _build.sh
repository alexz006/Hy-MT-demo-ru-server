#!/usr/bin/env bash
#
# _build.sh — compile the helper, inject it as smali into the decompiled
# Hy-MT-demo app, rebuild the APK and sign it with the platform key.
#
# Run from git-bash (the environment's Bash). Prerequisite: open this project
# in Android Studio once and let it sync (so the Gradle wrapper jar + Android
# SDK are in place), OR have a `gradle` on PATH.
#
set -euo pipefail

# ---- configuration ----------------------------------------------------------
PROJ_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# >>> EDIT THIS <<< — path to your BatchApkTool install: the folder that holds
# bin/, _INPUT_APK/ and _OUT_APK/. Use git-bash form (/d/...), NOT D:\... .
# You can also override it per run:   BAT=/c/tools/BatchApkTool bash _build.sh
BAT="${BAT:-/d/BatchApkTool}"

# /d/foo -> D:/foo  (for args passed to Windows java.exe / *.exe)
winpath() { echo "$1" | sed -E 's#^/([a-zA-Z])/#\U\1:/#'; }

# ---- derived paths (no need to edit below) ----------------------------------
BIN="$BAT/bin"                                        # shell ops
BIN_W="$(winpath "$BIN")"                             # java/exe args
APP="$BAT/_INPUT_APK/Hy-MT-demo"                      # decompiled host app
APP_W="$(winpath "$APP")"
OUT_APK="$BAT/_OUT_APK"                               # final signed APK lands here

PKG_PATH="org/modbridge"
SERVICE="org.modbridge.ApiService"

BAKSMALI="$BIN_W/baksmali-3.0.5_20240226.jar"
APKTOOL="$BIN_W/apktool_2.10.0_20240226.jar"
APKSIGNER="$BIN_W/apksigner.jar"
ZIPALIGN="$BIN/zipalign.exe"
FRAMEWORK="$BIN_W/framework"
PK8="$BIN_W/platform.pk8"
CERT="$BIN_W/platform.x509.pem"

OUT="$PROJ_DIR/_out"                                  # intermediates (dex/smali/unsigned)
mkdir -p "$OUT" "$OUT_APK"

# ---- 0. sanity --------------------------------------------------------------
[ -d "$BAT" ] || { echo "ERROR: BatchApkTool not found at BAT=$BAT  (edit BAT at the top of _build.sh, or pass BAT=/path bash _build.sh)"; exit 1; }
[ -d "$APP/smali" ] || { echo "ERROR: host smali not found at $APP/smali"; exit 1; }
for f in "$BAKSMALI" "$APKTOOL" "$APKSIGNER" "$PK8" "$CERT"; do
  [ -f "$(winpath "$f")" ] || { echo "ERROR: missing tool/key: $f"; exit 1; }
done

# ---- 1. compile helper -> APK (gradle) --------------------------------------
echo "==> [1/6] Gradle build (assembleRelease)"
if [ -f "$PROJ_DIR/gradle/wrapper/gradle-wrapper.jar" ] && [ -f "$PROJ_DIR/gradlew" ]; then
  GRADLE="$PROJ_DIR/gradlew"
elif command -v gradle >/dev/null 2>&1; then
  GRADLE="gradle"
else
  echo "ERROR: no Gradle wrapper jar and no 'gradle' on PATH."
  echo "       Open the project in Android Studio once (it generates the wrapper),"
  echo "       or run 'gradle wrapper' in $PROJ_DIR, then re-run this script."
  exit 1
fi
( cd "$PROJ_DIR" && "$GRADLE" :app:assembleRelease )

# Release build is unsigned (no signing config) — we only need its dex anyway.
HELPER_APK="$(ls -t "$PROJ_DIR"/app/build/outputs/apk/release/*.apk 2>/dev/null | head -1)"
[ -n "$HELPER_APK" ] || { echo "ERROR: helper APK not produced"; exit 1; }
echo "    helper apk: $HELPER_APK"

# ---- 2. dex -> smali --------------------------------------------------------
echo "==> [2/6] baksmali helper dex"
rm -rf "$OUT/dex" "$OUT/smali"; mkdir -p "$OUT/dex"
unzip -o -q "$HELPER_APK" 'classes*.dex' -d "$OUT/dex"
for d in "$OUT/dex"/classes*.dex; do
  java -jar "$BAKSMALI" d "$(winpath "$d")" -o "$(winpath "$OUT/smali")"
done
[ -d "$OUT/smali/$PKG_PATH" ] || { echo "ERROR: $PKG_PATH not found in helper dex"; exit 1; }

# ---- 3. inject our package into host smali tree -----------------------------
echo "==> [3/6] copy smali -> host"
rm -rf "$APP/smali/$PKG_PATH"
mkdir -p "$APP/smali/$(dirname "$PKG_PATH")"
cp -r "$OUT/smali/$PKG_PATH" "$APP/smali/$PKG_PATH"
echo "    injected: $APP/smali/$PKG_PATH"

# ---- 4. wire host (manifest + App.onCreate), idempotent ---------------------
echo "==> [4/6] patch host manifest + App.smali"
MANIFEST="$APP/AndroidManifest.xml"
APPSMALI="$APP/smali/com/tencent/hunyuan/angelslim/App.smali"

# 4a. permissions (Android 14 foreground-service-data-sync) + INTERNET is already present
if ! grep -q 'FOREGROUND_SERVICE_DATA_SYNC' "$MANIFEST"; then
  sed -i 's#<application #<uses-permission android:name="android.permission.FOREGROUND_SERVICE"/><uses-permission android:name="android.permission.FOREGROUND_SERVICE_DATA_SYNC"/><application #' "$MANIFEST"
fi
# 4b. <service> declaration
if ! grep -q "$SERVICE" "$MANIFEST"; then
  sed -i "s#</application>#    <service android:name=\"$SERVICE\" android:exported=\"false\" android:foregroundServiceType=\"dataSync\"/></application>#" "$MANIFEST"
fi
# 4c. start the service from Application.onCreate
if ! grep -q 'Lorg/modbridge/ApiService;->start' "$APPSMALI"; then
  sed -i 's#\(invoke-super {p0}, Landroid/app/Application;->onCreate()V\)#\1\n\n    invoke-static {p0}, Lorg/modbridge/ApiService;->start(Landroid/content/Context;)V#' "$APPSMALI"
fi
grep -q "$SERVICE" "$MANIFEST" && grep -q 'Lorg/modbridge/ApiService;->start' "$APPSMALI" \
  || { echo "ERROR: host patching failed (check App.smali onCreate signature)"; exit 1; }

# ---- 4d. bump versionCode so the patched apk can update an installed build --
# Epoch seconds: strictly increases on every build (so reinstall is always seen
# as an update) and stays under Android's versionCode int max (2.1e9, until 2038).
# Hour-precision dates collided across rebuilds in the same hour -> stale installs.
YML="$APP/apktool.yml"
VC="$(date +%s)"
VN="1.0.$(date +%y%m%d.%H%M%S)"
sed -i "s/^  versionCode: .*/  versionCode: $VC/" "$YML"
sed -i "s/^  versionName: .*/  versionName: $VN/" "$YML"
echo "    versionCode=$VC versionName=$VN"

# ---- 5. rebuild APK ---------------------------------------------------------
echo "==> [5/6] apktool build"
UNSIGNED="$OUT/Hy-MT-demo.unsigned.apk"
rm -f "$UNSIGNED"
java -jar "$APKTOOL" b "$APP_W" -o "$(winpath "$UNSIGNED")" -p "$FRAMEWORK" --use-aapt2

# ---- 6. zipalign + sign with platform key -----------------------------------
echo "==> [6/6] zipalign + apksigner (platform)"
ALIGNED="$OUT/Hy-MT-demo.aligned.apk"
SIGNED="$OUT_APK/Hy-MT-demo.apk"
rm -f "$ALIGNED" "$SIGNED"
"$ZIPALIGN" -f -p 4 "$(winpath "$UNSIGNED")" "$(winpath "$ALIGNED")"
java -jar "$APKSIGNER" sign \
  --key "$PK8" --cert "$CERT" \
  --out "$(winpath "$SIGNED")" "$(winpath "$ALIGNED")"
java -jar "$APKSIGNER" verify --print-certs "$(winpath "$SIGNED")" >/dev/null

# apksigner emits a v4 .idsig next to the output — not needed, drop it
rm -f "$SIGNED.idsig"

echo
echo "DONE -> $SIGNED"
echo "Install:  install.bat   (or: adb install -r \"$(winpath "$SIGNED")\")"
echo "Test:     curl \"http://<device-ip>:8080/translate?text=hello&to=Russian\""
