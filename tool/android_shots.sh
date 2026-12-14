#!/usr/bin/env bash
# Installs the APK on the emulator and screenshots each screen in demo mode.
APK="$1"
PKG=com.kaimcbeth.lemon
adb install -r -g "$APK" || exit 0
n=1
for s in main albums nowplaying menu playlist soulseek downloads walk1 vis0; do
  adb shell setprop debug.lemon.demo "$s"
  adb shell am force-stop $PKG
  adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
  sleep 14
  adb exec-out screencap -p > "Lemon-android-$n-$s.png"
  n=$((n+1))
done
adb shell setprop debug.lemon.demo ""
ls -la Lemon-android-*.png
