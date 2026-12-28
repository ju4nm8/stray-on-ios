#!/usr/bin/env bash
# ==============================================================================
# install_stray_ios.sh — Plug-and-play shim builder, patcher & iOS installer
# ==============================================================================
# Requires:
#   - macOS with Xcode + iphoneos SDK
#   - Your own legally purchased macOS copy of Stray.app (converted via macos-on-ios-public)
#   - An Apple Development signing identity (Xcode -> Settings -> Accounts)
#   - An iPhone (ARM64, iOS 17+; iPhone 17 Pro Max / A19 Pro recommended for Metal4FX)
#
# Usage:
#   ./scripts/install_stray_ios.sh \
#       --app "/path/to/converted/Stray.app" \
#       [--patch-binary] \
#       [--sign "Apple Development: Your Name (TEAMID)"] \
#       [--entitlements "/path/to/entitlements.plist"] \
#       [--device "<UDID>"] \
#       [--deploy]
#
# This script contains ZERO game files, credentials, or personal device IDs.
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

APP_DIR=""
SIGN_ID=""
DEVICE_ID=""
ENT_PLIST=""
PATCH_BIN=0
DEPLOY=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --app) APP_DIR="$2"; shift 2 ;;
        --sign) SIGN_ID="$2"; shift 2 ;;
        --device) DEVICE_ID="$2"; shift 2 ;;
        --entitlements) ENT_PLIST="$2"; shift 2 ;;
        --patch-binary) PATCH_BIN=1; shift ;;
        --deploy) DEPLOY=1; shift ;;
        -h|--help)
            sed -n '2,21p' "$0"
            exit 0
            ;;
        *)
            echo "ERROR: Unknown argument: $1" >&2
            exit 1
            ;;
    esac
done

if [[ -z "${APP_DIR}" || ! -d "${APP_DIR}" ]]; then
    echo "ERROR: Please pass a valid converted iOS bundle via --app /path/to/Stray.app" >&2
    exit 1
fi

# Strip trailing slash if passed
APP_DIR="${APP_DIR%/}"

if ! xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
    if [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
        export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
    else
        echo "ERROR: Xcode iphoneos SDK not found. Install Xcode from the Mac App Store." >&2
        exit 1
    fi
fi

FW_DIR="${APP_DIR}/Frameworks"
EXE="${APP_DIR}/Stray-Mac-Shipping"

if [[ ! -f "${EXE}" ]]; then
    if [[ -f "${APP_DIR}/Contents/MacOS/Stray-Mac-Shipping" ]]; then
        echo "====================================================================" >&2
        echo " ERROR: You selected an unconverted macOS Stray.app!" >&2
        echo "====================================================================" >&2
        echo "First convert it to an iOS layout using macos-on-ios-public:" >&2
        echo "  git clone https://github.com/zorrobyte/macos-on-ios-public.git" >&2
        echo "  python3 macos-on-ios-public/scripts/convert_app.py \\" >&2
        echo "      \"${APP_DIR}\" ./Stray-iOS.app com.example.strayios" >&2
        echo "Then re-run this patcher and select ./Stray-iOS.app." >&2
        exit 1
    fi
    echo "ERROR: Missing ${EXE}. Select a converted Stray.app containing Stray-Mac-Shipping at its root." >&2
    exit 1
fi

mkdir -p "${FW_DIR}"

echo "=== 1. Compiling compatibility shims (Metal4FX 2K + FG 2X + Touch HUD + Audio) ==="
BUILD_SHIMS_DIR="$(mktemp -d -t stray_shims.XXXXXX)"
trap 'rm -rf "${BUILD_SHIMS_DIR}"' EXIT
"${SCRIPT_DIR}/compile_shims.sh" "${BUILD_SHIMS_DIR}"
cp -f "${BUILD_SHIMS_DIR}"/*.dylib "${FW_DIR}/"

echo "=== 2. Rewriting CoreAudio & AudioToolbox load commands ==="
if otool -L "${EXE}" | grep -q "/System/Library/Frameworks/CoreAudio.framework/CoreAudio"; then
    install_name_tool -change \
        "/System/Library/Frameworks/CoreAudio.framework/CoreAudio" \
        "@rpath/libShim_CoreAudio.dylib" "${EXE}"
    echo "  CoreAudio -> @rpath/libShim_CoreAudio.dylib"
fi
if otool -L "${EXE}" | grep -q "/System/Library/Frameworks/AudioToolbox.framework/AudioToolbox"; then
    install_name_tool -change \
        "/System/Library/Frameworks/AudioToolbox.framework/AudioToolbox" \
        "@rpath/libShim_AudioToolbox.dylib" "${EXE}"
    echo "  AudioToolbox -> @rpath/libShim_AudioToolbox.dylib"
fi

if [[ "${PATCH_BIN}" -eq 1 ]]; then
    echo "=== 3. Applying 3 verified ARM64 binary patches (GFur=8, MaxGPUSkinBones NOP) ==="
    python3 "${SCRIPT_DIR}/apply_binary_patches.py" "${EXE}" --no-backup
fi

PLIST="${APP_DIR}/Info.plist"
if [[ -f "${PLIST}" ]]; then
    echo "=== 4. Setting clean production Info.plist flags ==="
    for key in SHIMAutoStartGame SHIMCaptureFrames SHIMControllerReplay MetalHudEnabled; do
        /usr/libexec/PlistBuddy -c "Set :${key} false" "${PLIST}" 2>/dev/null || \
            /usr/libexec/PlistBuddy -c "Add :${key} bool false" "${PLIST}"
    done
    # Ensure minimum keys exist for iOS launch
    /usr/libexec/PlistBuddy -c "Set :SHIMMacRoot Mac" "${PLIST}" 2>/dev/null || true
fi

# Remove any stray backup files inside .app so code sealing stays valid
find "${APP_DIR}" -maxdepth 4 \( -name "*.bak" -o -name "*.orig" \) -delete

if [[ -z "${SIGN_ID}" ]]; then
    echo "=== DONE (unsigned) ==="
    echo "Shims compiled, copied, and binary patched. Pass --sign \"Apple Development: ...\" to sign."
    exit 0
fi

ENT_ARGS=()
if [[ -n "${ENT_PLIST}" && -f "${ENT_PLIST}" ]]; then
    ENT_ARGS=(--entitlements "${ENT_PLIST}")
    echo "Using entitlements: ${ENT_PLIST}"
else
    echo "NOTE: No --entitlements file supplied. For large levels, use a provisioning profile with"
    echo "      com.apple.developer.kernel.increased-memory-limit (see configs/entitlements.template.plist)."
fi

echo "=== 5. Signing embedded UE4 dylibs, shims, executable, and .app bundle ==="
if [[ -d "${APP_DIR}/Mac/Contents/UE4" ]]; then
    find "${APP_DIR}/Mac/Contents/UE4" -name "*.dylib" -type f -print0 | while IFS= read -r -d '' dylib; do
        codesign -f -s "${SIGN_ID}" --timestamp=none "${dylib}"
    done
fi
for dylib in "${FW_DIR}"/*.dylib; do
    codesign -f -s "${SIGN_ID}" --timestamp=none "${dylib}"
done
if [[ "${#ENT_ARGS[@]}" -gt 0 ]]; then
    codesign -f -s "${SIGN_ID}" "${ENT_ARGS[@]}" --timestamp=none "${EXE}"
    codesign -f -s "${SIGN_ID}" "${ENT_ARGS[@]}" --timestamp=none "${APP_DIR}"
else
    codesign -f -s "${SIGN_ID}" --timestamp=none "${EXE}"
    codesign -f -s "${SIGN_ID}" --timestamp=none "${APP_DIR}"
fi

echo "=== 6. Verifying signature ==="
codesign --verify --deep --strict --verbose=2 "${APP_DIR}"

if [[ "${DEPLOY}" -eq 1 ]]; then
    if [[ -z "${DEVICE_ID}" ]]; then
        echo "ERROR: --deploy requires --device <UDID> (find yours with: xcrun devicectl list devices)" >&2
        exit 1
    fi
    echo "=== 7. Installing to iPhone ${DEVICE_ID} ==="
    xcrun devicectl device install app --device "${DEVICE_ID}" "${APP_DIR}"
fi

echo "=== ALL DONE — Stray is ready on your iPhone! ==="
echo "Tip: If Apple's Metal HUD stays visible with METAL HUD: OFF in the gear menu,"
echo "     turn OFF iOS Settings -> Developer -> Show Graphics HUD."
