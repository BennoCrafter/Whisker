#!/bin/zsh
# Builds a signed and notarized zip in build/release.
# Once, before the first release: xcrun notarytool store-credentials whisker
set -euo pipefail
cd "${0:A:h}/.."
out=build/release
rm -rf "$out" && mkdir -p "$out"
xcodegen -q
xcodebuild -quiet -scheme Whisker -configuration Release -derivedDataPath build -archivePath "$out/Whisker.xcarchive" \
  -destination 'generic/platform=macOS' archive
cat > "$out/options.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>method</key><string>developer-id</string></dict></plist>
P
xcodebuild -quiet -exportArchive -archivePath "$out/Whisker.xcarchive" -exportOptionsPlist "$out/options.plist" -exportPath "$out"
ditto -c -k --keepParent "$out/Whisker.app" "$out/Whisker.zip"
xcrun notarytool submit "$out/Whisker.zip" --keychain-profile whisker --wait
xcrun stapler staple "$out/Whisker.app"
ditto -c -k --keepParent "$out/Whisker.app" "$out/Whisker.zip"
echo "Ready: $out/Whisker.zip"
