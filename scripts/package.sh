#!/bin/bash
# Reproducible steps for the public preview. Never touch a developer's Portal.app.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(cat VERSION)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 2
[[ "${1:-v$version}" == "v$version" ]] || { echo 'Tag and VERSION disagree' >&2; exit 2; }
[[ $(uname -m) == arm64 ]]
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app="$work/Portal.app"
bundle="$app/Contents"
mkdir -p "$bundle/MacOS" "$bundle/Resources" dist
cp figma/icons/Portal.icns "$bundle/Resources/"
cat > "$bundle/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.AresNing.Portal</string>
<key>CFBundleName</key><string>Portal</string>
<key>CFBundleExecutable</key><string>Portal</string>
<key>CFBundleIconFile</key><string>Portal.icns</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>2</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
plutil -lint "$bundle/Info.plist"
sources=(main.swift Panels.swift Library.swift Preferences.swift Localization.swift)
flags=(-module-cache-path "$PWD/.swift-cache" -swift-version 5 -target arm64-apple-macosx14.0)
swiftc "${flags[@]}" -D CAPTURE_E2E -typecheck "${sources[@]}" Tests/Capture.swift
swiftc "${flags[@]}" -O "${sources[@]}" -o "$bundle/MacOS/Portal"
codesign --force --sign - "$app"
name="Portal-$version-macOS-arm64.zip"
(cd "$work" && zip -Xqr "$name" Portal.app)
unzip -q "$work/$name" -d "$work/test"
cd "$work/test"
codesign --verify --strict Portal.app
exe=Portal.app/Contents/MacOS/Portal
lipo "$exe" -verify_arch arm64
"$exe" --test
cd - >/dev/null
cp "$work/$name" dist/
cd dist
shasum -a 256 "$name" > SHA256SUMS
shasum -a 256 -c SHA256SUMS
