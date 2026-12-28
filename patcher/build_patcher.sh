#!/usr/bin/env bash
# Builds the standalone native SwiftUI macOS StrayIOSPatcher.app bundle.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
OUT_DIR="${1:-${REPO_ROOT}/build/patcher}"
APP="${OUT_DIR}/StrayIOSPatcher.app"
CONTENTS="${APP}/Contents"
MACOS="${CONTENTS}/MacOS"
RESOURCES="${CONTENTS}/Resources"
PAYLOAD="${RESOURCES}/payload"

rm -rf "${APP}"
mkdir -p "${MACOS}" "${PAYLOAD}"

echo "=== Compiling native SwiftUI StrayIOSPatcher (arm64 macOS 13+) ==="
swiftc -O -parse-as-library \
    -target arm64-apple-macos13.0 \
    -framework SwiftUI -framework AppKit -framework UniformTypeIdentifiers \
    "${SCRIPT_DIR}/StrayIOSPatcher.swift" \
    -o "${MACOS}/StrayIOSPatcher"

cat > "${CONTENTS}/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Stray on iOS Patcher</string>
    <key>CFBundleDisplayName</key>
    <string>Stray on iOS Patcher</string>
    <key>CFBundleExecutable</key>
    <string>StrayIOSPatcher</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.strayonios.patcher</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.3</string>
    <key>CFBundleVersion</key>
    <string>103</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

cp -R "${REPO_ROOT}/source" "${PAYLOAD}/"
cp -R "${REPO_ROOT}/scripts" "${PAYLOAD}/"
cp -R "${REPO_ROOT}/configs" "${PAYLOAD}/"
if [[ -f "${SCRIPT_DIR}/AppIcon.icns" ]]; then
    cp "${SCRIPT_DIR}/AppIcon.icns" "${RESOURCES}/AppIcon.icns"
fi
chmod +x "${PAYLOAD}/scripts/"*.sh "${PAYLOAD}/scripts/"*.py

codesign -f -s - --deep "${APP}"
codesign --verify --deep --strict "${APP}"
echo "=== Built standalone app: ${APP} ==="
