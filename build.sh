#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
bash Scripts/speakers.sh
swift build -c release
app=dist/Counterexample.app
icons=.build/Counterexample.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icons"
cp .build/release/Counterexample "$app/Contents/MacOS/Counterexample"
ditto .build/Speakers.mlmodelc "$app/Contents/Resources/Speakers.mlmodelc"
install -m 644 .build/checkouts/FluidAudio/LICENSE "$app/Contents/Resources/FluidAudio-LICENSE"
cp App/Speakers-LICENSE "$app/Contents/Resources/Speakers-LICENSE"
install -m 644 LICENSE NOTICE "$app/Contents/Resources/"
cp App/Info.plist "$app/Contents/Info.plist"
swift App/Icon.swift "$icons"
iconutil -c icns "$icons" -o "$app/Contents/Resources/Counterexample.icns"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign "${COUNTEREXAMPLE_SIGN_IDENTITY:--}" --identifier local.counterexample.meetings "$app"
codesign --verify --strict --verbose=2 "$app"
echo "$PWD/$app"
