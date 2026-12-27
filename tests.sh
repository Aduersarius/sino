#!/bin/bash
# Runs the unit assertions. No Xcode, no XCTest: swiftc + cc directly on the sources.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
SDK="$(xcrun --show-sdk-path)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/sino_tests.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

swiftc -O "$ROOT/Sources/FoldCore.swift" "$ROOT/Tests/FoldCoreTests.swift" -o "$TMP/foldcore"
"$TMP/foldcore"

swiftc -O "$ROOT/Sources/CoreParsers.swift" "$ROOT/Tests/CoreParsersTests.swift" -o "$TMP/coreparsers"
"$TMP/coreparsers"

swiftc -O "$ROOT/Sources/VPN/VpnCore.swift" "$ROOT/Tests/VpnCoreTests.swift" -o "$TMP/vpncore"
"$TMP/vpncore"

cc -Wall -Wextra -Werror -O2 \
  -isysroot "$SDK" -target arm64-apple-macos14.0 \
  -I"$ROOT/Sources" "$ROOT/Sources/SMC.c" "$ROOT/Tests/SMCDecodeTests.c" \
  -framework IOKit -framework CoreFoundation \
  -o "$TMP/smcdecode"
"$TMP/smcdecode"

cc -Wall -Wextra -Werror -O2 \
  -isysroot "$SDK" -target arm64-apple-macos14.0 \
  "$ROOT/Tests/vpndTests.c" \
  -framework CoreFoundation -framework Security -lbsm \
  -o "$TMP/vpndtests"
"$TMP/vpndtests"
