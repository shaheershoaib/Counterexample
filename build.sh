#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
app=dist/Counterexample.app
icons=.build/Counterexample.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icons"
cp .build/release/Counterexample "$app/Contents/MacOS/Counterexample"
cp App/Info.plist "$app/Contents/Info.plist"
swift App/Icon.swift "$icons"
iconutil -c icns "$icons" -o "$app/Contents/Resources/Counterexample.icns"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --identifier local.counterexample.meetings "$app"
codesign --verify --strict --verbose=2 "$app"
echo "$PWD/$app"
