#!/usr/bin/env bash
# Adjusts the generated platform folders for Lemon.
set -e
if [[ "$OSTYPE" == darwin* ]] && [ -d macos ]; then
  for f in macos/Runner/DebugProfile.entitlements macos/Runner/Release.entitlements; do
    # Lemon is not an App Store app: it needs to read your music folders freely.
    /usr/libexec/PlistBuddy -c "Set :com.apple.security.app-sandbox false" "$f"
    # The folder picker (file_picker) refuses to open without this entitlement,
    # even outside the sandbox.
    /usr/libexec/PlistBuddy -c "Add :com.apple.security.files.user-selected.read-write bool true" "$f" 2>/dev/null \
      || /usr/libexec/PlistBuddy -c "Set :com.apple.security.files.user-selected.read-write true" "$f"
    /usr/libexec/PlistBuddy -c "Add :com.apple.security.network.client bool true" "$f" 2>/dev/null \
      || /usr/libexec/PlistBuddy -c "Set :com.apple.security.network.client true" "$f"
  done
  sed -i '' 's/^PRODUCT_NAME = .*/PRODUCT_NAME = Lemon/' macos/Runner/Configs/AppInfo.xcconfig
  # Open at a comfortable size for a library app.
  sed -i '' 's/let windowFrame = self.frame/let windowFrame = NSRect(x: 80, y: 80, width: 1280, height: 800)/' macos/Runner/MainFlutterWindow.swift
  grep -q 'NSRect(x: 80' macos/Runner/MainFlutterWindow.swift || echo "::warning::window size patch did not apply"
fi
if [[ "$OSTYPE" != darwin* ]] && [ -f android/app/src/main/AndroidManifest.xml ]; then
  grep -q 'android.permission.INTERNET' android/app/src/main/AndroidManifest.xml || \
    sed -i.bak 's#<application#<uses-permission android:name="android.permission.INTERNET"/>\n    <uses-permission android:name="android.permission.MANAGE_EXTERNAL_STORAGE"/>\n    <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32"/>\n    <uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="29"/>\n    <uses-permission android:name="android.permission.READ_MEDIA_AUDIO"/>\n    <uses-permission android:name="android.permission.WAKE_LOCK"/>\n    <application#' android/app/src/main/AndroidManifest.xml
  # Older-style storage access on Android 10.
  sed -i.bak 's#<application#<application android:requestLegacyExternalStorage="true"#' android/app/src/main/AndroidManifest.xml
  sed -i.bak 's/android:label="lemon"/android:label="Lemon"/' android/app/src/main/AndroidManifest.xml
  # FFmpeg (for 128 kbps conversion) needs Android 7.0+.
  for g in android/app/build.gradle.kts android/app/build.gradle; do
    [ -f "$g" ] && sed -i.bak -E 's/minSdk( =|Version) flutter\.minSdkVersion/minSdk\1 24/' "$g" || true
  done
  grep -rq "minSdk.* 24" android/app/build.gradle* || echo "::warning::minSdk patch did not apply"
fi
