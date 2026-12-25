#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d /private/tmp/PortalCapture.XXXXXX)
echo "$work"
mkdir -p "$work/PortalTest.app/Contents/MacOS"
cp Tests/Fixture.plist "$work/PortalTest.app/Contents/Info.plist"
swiftc -module-cache-path "$PWD/.swift-cache" -swift-version 5 Tests/Fixture.swift -o "$work/PortalTest.app/Contents/MacOS/PortalTest"
codesign --force -s - "$work/PortalTest.app"
codesign --verify --strict "$work/PortalTest.app"
swiftc -module-cache-path "$PWD/.swift-cache" -swift-version 5 -target arm64-apple-macosx14.0 -D CAPTURE_E2E main.swift MirrorCore.swift CaptureHub.swift Panels.swift Library.swift Preferences.swift Localization.swift Tests/Capture.swift -o "$work/PortalCapture"
mkfifo "$work/events"
exec 3<>"$work/events"
"$work/PortalTest.app/Contents/MacOS/PortalTest" <"$work/events" 3>&- &
fixture=$!
trap 'exec 3>&-; wait "$fixture" || true' EXIT
"$work/PortalCapture" "$fixture" 3>&-
