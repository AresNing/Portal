#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
if [[ ${1:-} == phase0 ]]; then
  shift
  exec python3 -B Tests/phase0.py "$@"
fi
dir=.swift-cache/perf
app=$dir/PortalTest.app
mkdir -p "$app/Contents/MacOS"
if [[ ! -x $dir/bench || ! -x $app/Contents/MacOS/PortalTest ]] || find *.swift Tests/Perf*.swift Tests/perf.sh -newer "$dir/bench" | grep -q .; then
  cp Tests/Fixture.plist "$app/Contents/Info.plist"
  swiftc -O Tests/PerfSource.swift -o "$app/Contents/MacOS/PortalTest"
  codesign -f -s - "$app"
  swiftc -module-cache-path "$PWD/.swift-cache" -swift-version 5 -target arm64-apple-macosx14.0 -O -D CAPTURE_E2E main.swift MirrorCore.swift CaptureHub.swift Panels.swift Library.swift Preferences.swift Localization.swift Tests/Perf.swift -o "$dir/bench"
fi
exec python3 Tests/perf.py "$@"
