#!/bin/zsh
# Builds a signed and notarized zip in build/release.
# Once, before the first release: xcrun notarytool store-credentials daumenkino
set -euo pipefail
cd "${0:A:h}/.."
out=build/release
rm -rf "$out" && mkdir -p "$out"
xcodegen -q
xcodebuild -quiet -scheme Daumenkino -configuration Release -derivedDataPath build -archivePath "$out/Daumenkino.xcarchive" \
  -destination 'generic/platform=macOS' archive
cat > "$out/options.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>method</key><string>developer-id</string></dict></plist>
P
xcodebuild -quiet -exportArchive -archivePath "$out/Daumenkino.xcarchive" -exportOptionsPlist "$out/options.plist" -exportPath "$out"
ditto -c -k --keepParent "$out/Daumenkino.app" "$out/Daumenkino.zip"
xcrun notarytool submit "$out/Daumenkino.zip" --keychain-profile daumenkino --wait
xcrun stapler staple "$out/Daumenkino.app"
ditto -c -k --keepParent "$out/Daumenkino.app" "$out/Daumenkino.zip"
echo "Ready: $out/Daumenkino.zip"
