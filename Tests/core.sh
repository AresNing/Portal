#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -f "$work/check" "$work/hub"; rmdir "$work"' EXIT
swiftc -module-cache-path "$PWD/.swift-cache" -swift-version 5 -O Localization.swift MirrorCore.swift Tests/MirrorCoreChecks.swift -o "$work/check"
"$work/check"
if [[ $(uname -s) == Linux ]]; then
  swiftc -module-cache-path "$PWD/.swift-cache" -swift-version 5 -D CAPTURE_E2E \
    MirrorCore.swift CaptureHub.swift Tests/HubSimulation.swift -o "$work/hub"
  "$work/hub"
fi
