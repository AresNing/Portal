#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -f "$work/check"; rmdir "$work"' EXIT
swiftc -module-cache-path "$PWD/.swift-cache" -swift-version 5 -O MirrorCore.swift Tests/MirrorCoreChecks.swift -o "$work/check"
"$work/check"
