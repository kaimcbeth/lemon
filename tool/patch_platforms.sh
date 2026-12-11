#!/usr/bin/env bash
# Adjusts the generated platform folders for Lemon.
set -e
if [[ "$OSTYPE" == darwin* ]] && [ -d macos ]; then
  for f in macos/Runner/DebugProfile.entitlements macos/Runner/Release.entitlements; do
    # Lemon is not an App Store app: it needs to read your music folders freely.
    /usr/libexec/PlistBuddy -c "Set :com.apple.security.app-sandbox false" "$f"
    /usr/libexec/PlistBuddy -c "Add :com.apple.security.network.client bool true" "$f" 2>/dev/null \
      || /usr/libexec/PlistBuddy -c "Set :com.apple.security.network.client true" "$f"
  done
  sed -i '' 's/^PRODUCT_NAME = .*/PRODUCT_NAME = Lemon/' macos/Runner/Configs/AppInfo.xcconfig
fi
if [[ "$OSTYPE" != darwin* ]] && [ -f android/app/src/main/AndroidManifest.xml ]; then
  grep -q 'android.permission.INTERNET' android/app/src/main/AndroidManifest.xml || \
    sed -i.bak 's#<application#<uses-permission android:name="android.permission.INTERNET"/>\n    <application#' android/app/src/main/AndroidManifest.xml
  sed -i.bak 's/android:label="lemon"/android:label="Lemon"/' android/app/src/main/AndroidManifest.xml
fi
