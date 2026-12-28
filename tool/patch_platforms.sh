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
  # The keyboard's play/pause, next and previous keys (see lib/media_keys.dart).
  if ! grep -q 'LemonMediaKeys' macos/Runner/MainFlutterWindow.swift; then
    sed -i '' 's/^\( *\)RegisterGeneratedPlugins(registry: flutterViewController)/&\
\1LemonMediaKeys.register(with: flutterViewController)/; s/^import FlutterMacOS$/&\
import MediaPlayer/' macos/Runner/MainFlutterWindow.swift
    cat tool/macos/MediaKeys.swift >> macos/Runner/MainFlutterWindow.swift
  fi
  grep -q 'LemonMediaKeys.register' macos/Runner/MainFlutterWindow.swift || { echo "::error::media keys patch did not apply"; exit 1; }
  # Dragging songs out of the window as files (see lib/file_drag.dart).
  if ! grep -q 'LemonFileDrag' macos/Runner/MainFlutterWindow.swift; then
    sed -i '' 's/^\( *\)RegisterGeneratedPlugins(registry: flutterViewController)/&\
\1LemonFileDrag.register(with: flutterViewController)/' macos/Runner/MainFlutterWindow.swift
    cat tool/macos/FileDrag.swift >> macos/Runner/MainFlutterWindow.swift
  fi
  grep -q 'LemonFileDrag.register' macos/Runner/MainFlutterWindow.swift || { echo "::error::file drag patch did not apply"; exit 1; }
  # In-app updates (Sparkle). Updates must be signed with the matching private key,
  # which lives only in the SPARKLE_PRIVATE_KEY secret on GitHub.
  plist=macos/Runner/Info.plist
  for kv in "SUFeedURL string https://lemonmusic.app/appcast.xml" \
            "SUPublicEDKey string ST1f8TIlTrXXWOmrG0puKXVNtu2e6LEty8Uprxblpnw=" \
            "SUEnableAutomaticChecks bool true" \
            "SUScheduledCheckInterval integer 3600" \
            "SUAllowsAutomaticUpdates bool false"; do
    # SUAllowsAutomaticUpdates=false: never download and wait silently for the
    # next quit. That left Check for Updates with no answer; Sparkle now always
    # shows its "Install and Relaunch" window instead.
    set -- $kv
    /usr/libexec/PlistBuddy -c "Delete :$1" "$plist" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :$1 $2 $3" "$plist"
  done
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
  # In-app updates: Lemon downloads the new APK and opens Android's installer.
  grep -q 'REQUEST_INSTALL_PACKAGES' android/app/src/main/AndroidManifest.xml || \
    sed -i.bak 's#<application#<uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES"/>\n    <application#' android/app/src/main/AndroidManifest.xml
  # Sign with Lemon's own key so each build can install over the last one.
  # Without the secrets the build falls back to a throwaway debug key.
  if [ -n "$ANDROID_KEYSTORE_B64" ] && [ -n "$ANDROID_KEYSTORE_PASSWORD" ] && [ -f android/app/build.gradle.kts ]; then
    echo "$ANDROID_KEYSTORE_B64" | base64 -d > android/app/lemon.jks
    python3 - android/app/build.gradle.kts <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
cfg = """    signingConfigs {
        create("lemon") {
            storeFile = file("lemon.jks")
            storePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")
            keyAlias = "lemon"
            keyPassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")
        }
    }

    buildTypes {"""
assert "    buildTypes {" in s and 'signingConfigs.getByName("debug")' in s, "unexpected build.gradle.kts layout"
s = s.replace("    buildTypes {", cfg, 1).replace('signingConfigs.getByName("debug")', 'signingConfigs.getByName("lemon")')
open(p, "w").write(s)
PY
    echo "Android: signing with Lemon's release key"
  else
    echo "::warning::Android release key secrets not set: signing with a debug key (in-app updates won't install over it)"
  fi
fi
if [ -f windows/runner/main.cpp ]; then
  # The program is Lemon.exe, its window says "Lemon" and opens at a comfortable
  # size for a library app.
  sed -i 's/^set(BINARY_NAME "lemon")/set(BINARY_NAME "Lemon")/' windows/CMakeLists.txt
  sed -i 's/window.Create(L"lemon"/window.Create(L"Lemon"/; s/Win32Window::Size size(1280, 720)/Win32Window::Size size(1280, 800)/' windows/runner/main.cpp
  sed -i -E 's/VALUE "(FileDescription|InternalName|ProductName)", "lemon"/VALUE "\1", "Lemon"/; s/"lemon\.exe"/"Lemon.exe"/; s/VALUE "CompanyName", "com\.kaimcbeth"/VALUE "CompanyName", "Lemon"/' windows/runner/Runner.rc
  grep -q 'BINARY_NAME "Lemon"' windows/CMakeLists.txt || echo "::warning::Windows program name patch did not apply"
  grep -q 'size(1280, 800)' windows/runner/main.cpp || echo "::warning::Windows window size patch did not apply"
fi
