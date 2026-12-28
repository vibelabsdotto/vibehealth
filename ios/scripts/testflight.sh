#!/bin/bash
# Archives the app, uploads it to App Store Connect with `asc` and waits until TestFlight has it.
# Needs an authenticated `asc`, a distribution certificate and the two App Store profiles named in project.yml.
set -euo pipefail
cd "$(dirname "$0")/.."
APP_ID="${ASC_APP_ID:?set ASC_APP_ID}"
BUILD="${1:-$(date +%y%m%d%H%M)}"
OUT=build/release

xcodegen generate --quiet
rm -rf "$OUT" && mkdir -p "$OUT"
xcodebuild archive -project VibeHealth.xcodeproj -scheme VibeHealth -destination 'generic/platform=iOS' \
  -archivePath "$OUT/VibeHealth.xcarchive" CURRENT_PROJECT_VERSION="$BUILD" -quiet
cat > "$OUT/export.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>iPhone Distribution</string>
  <key>provisioningProfiles</key><dict>
    <key>to.vibelabs.vibehealth</key><string>VibeHealth App Store</string>
    <key>to.vibelabs.vibehealth.widget</key><string>VibeHealth Widget App Store</string>
  </dict>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath "$OUT/VibeHealth.xcarchive" -exportOptionsPlist "$OUT/export.plist" \
  -exportPath "$OUT/export" -quiet
asc builds upload --app "$APP_ID" --ipa "$OUT/export/VibeHealth.ipa" --wait
echo "Uploaded build $BUILD"
