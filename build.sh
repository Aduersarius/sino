#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
# A stable signing identity keeps TCC grants (Screen Recording) across rebuilds; an ad-hoc
# signature hashes the binary, so every build looks like a new app and re-prompts.
SIGN_ID="Sino Dev"
if ! security find-identity -p codesigning -v 2>/dev/null | grep -q "\"$SIGN_ID\""; then
  SIGN_ID="-"
fi
SDK="$(xcrun --show-sdk-path)"
TARGET="arm64-apple-macos14.0"
CACHE="/tmp/sino_build_cache"
OBJ_DIR="$CACHE/obj"
DEPS_DIR="$CACHE/deps"
MOD_CACHE="$CACHE/module-cache"
mkdir -p "$OBJ_DIR" "$DEPS_DIR" "$MOD_CACHE"

APP="$ROOT/dist/Sino.app"
BIN="$APP/Contents/MacOS/Sino"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# Rebuild smcwrite helper only when its source changes.
HELPER_BIN="$CACHE/sino-smcwrite"
if [ ! -f "$HELPER_BIN" ] || [ "$ROOT/Sources/smcwrite.c" -nt "$HELPER_BIN" ]; then
  cc -O2 -o "$HELPER_BIN" "$ROOT/Sources/smcwrite.c" \
    -isysroot "$SDK" -target "$TARGET" \
    -framework IOKit -framework CoreFoundation -framework Security -lbsm
  codesign -s "$SIGN_ID" --force --identifier com.lov3u.sino.smcwrite "$HELPER_BIN" >/dev/null
  if [ "$SIGN_ID" = "-" ]; then echo 'warning: no "Sino Dev" identity — fan control will be refused by the helper'; fi
fi
cp "$HELPER_BIN" "$APP/Contents/Resources/sino-smcwrite"

# Rebuild vpnd helper only when its source changes.
VPND_BIN="$CACHE/sino-vpnd"
if [ ! -f "$VPND_BIN" ] || [ "$ROOT/Sources/vpnd.c" -nt "$VPND_BIN" ]; then
  cc -Wall -Wextra -Werror -O2 -o "$VPND_BIN" "$ROOT/Sources/vpnd.c" \
    -isysroot "$SDK" -target "$TARGET" \
    -framework CoreFoundation -framework Security -lbsm
  codesign -s "$SIGN_ID" --force --identifier com.lov3u.sino.vpnd "$VPND_BIN" >/dev/null
  if [ "$SIGN_ID" = "-" ]; then echo 'warning: no "Sino Dev" identity — TUN daemon will refuse unsigned callers'; fi
fi
cp "$VPND_BIN" "$APP/Contents/Resources/sino-vpnd"

# Rebuild SMC.o only when SMC.c or SMC.h changes.
SMC_OBJ="$CACHE/SMC.o"
if [ ! -f "$SMC_OBJ" ] || [ "$ROOT/Sources/SMC.c" -nt "$SMC_OBJ" ] || [ "$ROOT/Sources/SMC.h" -nt "$SMC_OBJ" ]; then
  cc -O2 -c -o "$SMC_OBJ" "$ROOT/Sources/SMC.c" \
    -isysroot "$SDK" -target "$TARGET" \
    -I"$ROOT/Sources"
fi

SWIFT_FILES=(
  "$ROOT/Sources/App/SinoApp.swift"
  "$ROOT/Sources/App/AppControls.swift"
  "$ROOT/Sources/App/StatusBarExtra.swift"
  "$ROOT/Sources/App/SystemHelpers.swift"
  "$ROOT/Sources/Dashboard/Dashboard.swift"
  "$ROOT/Sources/Dashboard/DashboardSections.swift"
  "$ROOT/Sources/Dashboard/DashboardV2.swift"
  "$ROOT/Sources/Dashboard/DashboardComponents.swift"
  "$ROOT/Sources/Dashboard/ChartsAndPower.swift"
  "$ROOT/Sources/Dashboard/HudControls.swift"
  "$ROOT/Sources/Dashboard/Tooltips.swift"
  "$ROOT/Sources/Sampler/SamplerModels.swift"
  "$ROOT/Sources/Sampler/Sampler.swift"
  "$ROOT/Sources/Sampler/SamplerProcs.swift"
  "$ROOT/Sources/Sampler/SamplerHelpers.swift"
  "$ROOT/Sources/Settings/Prefs.swift"
  "$ROOT/Sources/Settings/Updater.swift"
  "$ROOT/Sources/Settings/FanCurveView.swift"
  "$ROOT/Sources/Settings/Settings.swift"
  "$ROOT/Sources/Settings/SettingsTables.swift"
  "$ROOT/Sources/Settings/SettingsChrome.swift"
  "$ROOT/Sources/Settings/Onboarding.swift"
  "$ROOT/Sources/VPN/VpnCore.swift"
  "$ROOT/Sources/VPN/VpnDaemonClient.swift"
  "$ROOT/Sources/VPN/VpnManager.swift"
  "$ROOT/Sources/VPN/VpnSystemProxy.swift"
  "$ROOT/Sources/VPN/VpnViews.swift"
  "$ROOT/Sources/CoreParsers.swift"
  "$ROOT/Sources/FoldCore.swift"
  "$ROOT/Sources/LidSensor.swift"
  "$ROOT/Sources/FoldRender.swift"
  "$ROOT/Sources/FoldPreview.swift"
  "$ROOT/Sources/FoldSurface.swift"
  "$ROOT/Sources/DesktopCapture.swift"
  "$ROOT/Sources/FoldOverlay.swift"
  "$ROOT/Sources/LiveDesktop.swift"
  "$ROOT/Sources/LidFold.swift"
  "$ROOT/Sources/SkyLightProbe.swift"
  "$ROOT/Sources/BlurFold.swift"
)

# Invalidate Swift objects if toolchain, SDK, bridging header, or file list changed.
SIG_FILE="$CACHE/config.sig"
BRIDGING_SHA="$(shasum -a 256 "$ROOT/Sources/Bridging.h" | awk '{print $1}')"
CUR_SIG="$(printf '%s\n' "$(swiftc --version 2>&1 | head -n1)" "$SDK" "$TARGET" "$BRIDGING_SHA" "${SWIFT_FILES[@]}")"
if [ ! -f "$SIG_FILE" ] || [ "$(cat "$SIG_FILE")" != "$CUR_SIG" ]; then
  rm -rf "$OBJ_DIR" "$DEPS_DIR" "$CACHE/Sino.swiftmodule" "$CACHE/sino_bin"
  mkdir -p "$OBJ_DIR" "$DEPS_DIR"
  printf '%s' "$CUR_SIG" > "$SIG_FILE"
fi

MAP_FILE="$CACHE/output-file-map.json"
python3 - "$MAP_FILE" "$OBJ_DIR" "$DEPS_DIR" "${SWIFT_FILES[@]}" <<'EOF'
import json, os, sys
map_path, obj_dir, deps_dir, files = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
m = {"": {"swift-dependencies": os.path.join(deps_dir, "master.swiftdeps")}}
for f in files:
    stem = os.path.splitext(os.path.basename(f))[0]
    m[f] = {
        "object": os.path.join(obj_dir, f"{stem}.o"),
        "swift-dependencies": os.path.join(deps_dir, f"{stem}.swiftdeps"),
    }
with open(map_path, "w") as fp:
    json.dump(m, fp, indent=2)
EOF

JOBS="$(sysctl -n hw.ncpu)"
SINO_BIN="$CACHE/sino_bin"
swiftc -incremental -j"$JOBS" -parse-as-library -O -module-name Sino \
  -target "$TARGET" \
  -sdk "$SDK" \
  -module-cache-path "$MOD_CACHE" \
  -output-file-map "$MAP_FILE" \
  -import-objc-header "$ROOT/Sources/Bridging.h" \
  -framework SwiftUI -framework AppKit -framework IOKit -framework Combine -framework ServiceManagement -framework SystemConfiguration -framework CoreWLAN -framework CoreLocation -framework UserNotifications -framework Carbon -framework Metal -framework MetalKit -framework ScreenCaptureKit \
  -o "$SINO_BIN" \
  "$SMC_OBJ" "${SWIFT_FILES[@]}"

mkdir -p "$APP/Contents/MacOS"
cp "$SINO_BIN" "$BIN"
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/Sources/Fold.metal" "$APP/Contents/Resources/Fold.metal"
echo -n 'APPL????' > "$APP/Contents/PkgInfo"
find "$APP" -exec xattr -c {} + 2>/dev/null || true
codesign -s "$SIGN_ID" --force --deep "$APP" >/dev/null
ROOTAPP="/Applications/Sino.app"
rm -rf "$ROOT/Pulse.app" "$ROOT/dist/Pulse.app" "$ROOT/Sino.app"
mkdir -p "$ROOTAPP/Contents/MacOS" "$ROOTAPP/Contents/Resources"
cp "$BIN" "$ROOTAPP/Contents/MacOS/Sino"
cp "$HELPER_BIN" "$ROOTAPP/Contents/Resources/sino-smcwrite"
cp "$VPND_BIN" "$ROOTAPP/Contents/Resources/sino-vpnd"
cp "$ROOT/Info.plist" "$ROOTAPP/Contents/Info.plist"
cp "$ROOT/Assets/AppIcon.icns" "$ROOTAPP/Contents/Resources/AppIcon.icns"
cp "$ROOT/Sources/Fold.metal" "$ROOTAPP/Contents/Resources/Fold.metal"
echo -n 'APPL????' > "$ROOTAPP/Contents/PkgInfo"
find "$ROOTAPP" -exec xattr -c {} + 2>/dev/null || true
codesign -s "$SIGN_ID" --force --deep "$ROOTAPP" >/dev/null
LSREG="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
"$LSREG" -u "$APP" >/dev/null 2>&1 || true
"$LSREG" -f "$ROOTAPP" >/dev/null 2>&1 || true
rm -rf "$APP"
echo "built and installed to $ROOTAPP"
