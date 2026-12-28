#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
WORKSPACE_DIR="$(cd "${PROJECT_DIR}/../.." && pwd)"
OUTPUT_APP="${1:-${WORKSPACE_DIR}/outputs/BurnMeter.app}"

cd "${PROJECT_DIR}"

if [[ $# -gt 0 ]]; then shift; fi
echo "[1/4] Building BurnMeter (release)..."
swift build -c release "$@"

BIN_DIR="$(swift build -c release "$@" --show-bin-path)"
BINARY_PATH="${BIN_DIR}/BurnMeter"
if [[ ! -x "${BINARY_PATH}" ]]; then
    echo "ERROR: release binary not found at ${BINARY_PATH}" >&2
    exit 1
fi

echo "[2/4] Assembling ${OUTPUT_APP}..."
rm -rf "${OUTPUT_APP}"
mkdir -p "${OUTPUT_APP}/Contents/MacOS"
mkdir -p "${OUTPUT_APP}/Contents/Resources"

cp "${BINARY_PATH}" "${OUTPUT_APP}/Contents/MacOS/BurnMeter"
chmod +x "${OUTPUT_APP}/Contents/MacOS/BurnMeter"

printf 'APPL????' > "${OUTPUT_APP}/Contents/PkgInfo"

cat > "${OUTPUT_APP}/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>BurnMeter</string>
    <key>CFBundleIdentifier</key>
    <string>com.burnmeter.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>BurnMeter</string>
    <key>CFBundleDisplayName</key>
    <string>BurnMeter</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.2.0</string>
    <key>CFBundleVersion</key>
    <string>3</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

echo "[3/4] Validating Info.plist..."
plutil -lint "${OUTPUT_APP}/Contents/Info.plist"

echo "[4/4] Ad-hoc signing ${OUTPUT_APP}..."
codesign --force --deep --sign - "${OUTPUT_APP}"

echo "Packaged successfully: ${OUTPUT_APP}"
