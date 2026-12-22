#!/usr/bin/env bash
# Generates android/ios folders and applies the native settings DocuAI needs.
set -euo pipefail
cd "$(dirname "$0")/.."

flutter create . --org com.docuai --project-name docu_ai --platforms android,ios

# ---- Android
GRADLE=android/app/build.gradle.kts
[ -f "$GRADLE" ] || GRADLE=android/app/build.gradle
# ML Kit + Syncfusion need minSdk 21+; document scanner works best on 24+
sed -i.bak -E 's/minSdk *= *flutter\.minSdkVersion/minSdk = 24/; s/minSdkVersion flutter\.minSdkVersion/minSdkVersion 24/' "$GRADLE" && rm -f "$GRADLE.bak"

MANIFEST=android/app/src/main/AndroidManifest.xml
if ! grep -q "android.permission.CAMERA" "$MANIFEST"; then
  sed -i.bak 's#<application#<uses-permission android:name="android.permission.INTERNET"/>\n    <uses-permission android:name="android.permission.CAMERA"/>\n    <uses-feature android:name="android.hardware.camera" android:required="false"/>\n    <application#' "$MANIFEST" && rm -f "$MANIFEST.bak"
fi

# ---- iOS (camera + photo library usage strings)
PLIST=ios/Runner/Info.plist
if ! grep -q NSCameraUsageDescription "$PLIST"; then
  python3 - "$PLIST" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
block = ('\n\t<key>NSCameraUsageDescription</key>\n\t<string>Scan documents with your camera.</string>'
         '\n\t<key>NSPhotoLibraryUsageDescription</key>\n\t<string>Import photos to turn them into PDFs or extract text.</string>')
open(p, 'w').write(s.replace('<dict>', '<dict>' + block, 1))
PY
fi
sed -i.bak -E 's/IPHONEOS_DEPLOYMENT_TARGET = [0-9.]+;/IPHONEOS_DEPLOYMENT_TARGET = 15.5;/g' ios/Runner.xcodeproj/project.pbxproj && rm -f ios/Runner.xcodeproj/project.pbxproj.bak
# ML Kit requires iOS 15.5+ (set above) and, after the first
# `pod install`, uncomment `platform :ios, '15.5'` in ios/Podfile.

flutter pub get
echo "Done. Run: flutter run --dart-define-from-file=config/dart_defines.json"
