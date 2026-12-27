#!/bin/sh
# Builds dist/StageHand.app and dist/FixtureCRM.app (release, signed ad hoc for this Mac only),
# and copies the offline fixtures beside them. No network, no permissions, nothing installed.
set -eu
cd "$(dirname "$0")/.."
swift build -c release --product PassiveProofStage >/dev/null
swift build -c release --product FixtureCRM >/dev/null
swift build -c release --product FixtureTabs >/dev/null
BIN="$(swift build -c release --show-bin-path)"
rm -rf dist && mkdir -p dist

bundle() { # name, executable, identifier, extra plist keys
  APP="dist/$1.app"
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
  cp "$BIN/$2" "$APP/Contents/MacOS/$2"
  [ "$2" = PassiveProofStage ] && cp Sources/PassiveProofStage/sample-records.json "$APP/Contents/Resources/"
  cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key><string>$1</string>
	<key>CFBundleDisplayName</key><string>$1</string>
	<key>CFBundleExecutable</key><string>$2</string>
	<key>CFBundleIdentifier</key><string>$3</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>0.2</string>
	<key>CFBundleVersion</key><string>2</string>
	<key>LSMinimumSystemVersion</key><string>14.0</string>
	<key>NSHighResolutionCapable</key><true/>
	<key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
$4
</dict>
</plist>
PLIST
  true; codesign --force --sign - --timestamp=none "$APP" >/dev/null 2>&1
}

bundle "StageHand" PassiveProofStage local.passiveproof.stage "	<key>NSMicrophoneUsageDescription</key><string>StageHand listens only after you press Start Listening, recognises speech on this Mac, and never stores audio.</string>
	<key>NSSpeechRecognitionUsageDescription</key><string>Speech is recognised on this Mac only. If that isn’t possible, listening stays off.</string>"
bundle "FixtureCRM" FixtureCRM local.passiveproof.fixturecrm ""
bundle "FixtureTabs" FixtureTabs local.passiveproof.fixturetabs ""
cp -R Fixtures/web Fixtures/packs Fixtures/stage dist/
echo "Built: $(pwd)/dist"
ls dist
