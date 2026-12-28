#!/usr/bin/env bash
# ==============================================================================
# install_stray_ios.sh — End-to-end macOS -> iOS converter, patcher & installer
# ==============================================================================
# Accepts EITHER:
#   - Your raw macOS Stray.app (from Steam / Mac App Store) -> converts automatically!
#   - An already-converted Stray-iOS.app
#
# Usage:
#   ./scripts/install_stray_ios.sh \
#       --app "/path/to/Stray.app" \
#       [--out "/path/to/Stray-iOS.app"] \
#       [--bundle-id "com.strayonios.game"] \
#       [--patch-binary] \
#       [--sign "Apple Development: Your Name (TEAMID)"] \
#       [--profile "/path/to/embedded.mobileprovision"] \
#       [--entitlements "/path/to/entitlements.plist"] \
#       [--device "<UDID>"] \
#       [--deploy]
#
# Contains ZERO game files, credentials, or personal device IDs.
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

INPUT_APP=""
OUT_APP=""
BUNDLE_ID="com.strayonios.game"
SIGN_ID=""
DEVICE_ID=""
ENT_PLIST=""
PROFILE_PATH=""
PATCH_BIN=0
DEPLOY=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --app) INPUT_APP="$2"; shift 2 ;;
        --out) OUT_APP="$2"; shift 2 ;;
        --bundle-id) BUNDLE_ID="$2"; shift 2 ;;
        --sign) SIGN_ID="$2"; shift 2 ;;
        --device) DEVICE_ID="$2"; shift 2 ;;
        --profile) PROFILE_PATH="$2"; shift 2 ;;
        --entitlements) ENT_PLIST="$2"; shift 2 ;;
        --patch-binary) PATCH_BIN=1; shift ;;
        --deploy) DEPLOY=1; shift ;;
        -h|--help)
            sed -n '2,22p' "$0"
            exit 0
            ;;
        *)
            echo "ERROR: Unknown argument: $1" >&2
            exit 1
            ;;
    esac
done

if [[ -z "${INPUT_APP}" || ! -d "${INPUT_APP}" ]]; then
    echo "ERROR: Pass a valid Stray.app bundle via --app /path/to/Stray.app" >&2
    exit 1
fi
INPUT_APP="${INPUT_APP%/}"

if ! xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
    if [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
        export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
    else
        echo "ERROR: Xcode iOS SDK not found. Install Xcode from the Mac App Store first." >&2
        exit 1
    fi
fi

CLEANUP_TMP=()
cleanup() {
    for p in "${CLEANUP_TMP[@]:-}"; do
        [[ -n "$p" && -e "$p" ]] && rm -rf "$p"
    done
}
trap cleanup EXIT

APP_DIR="${INPUT_APP}"

# 0. Auto-convert raw macOS Stray.app if needed!
if [[ ! -f "${APP_DIR}/Stray-Mac-Shipping" ]]; then
    if [[ -f "${APP_DIR}/Contents/MacOS/Stray-Mac-Shipping" ]]; then
        if [[ -z "${OUT_APP}" ]]; then
            PARENT_DIR="$(dirname "${INPUT_APP}")"
            if [[ -w "${PARENT_DIR}" ]]; then
                OUT_APP="${PARENT_DIR}/Stray-iOS.app"
            else
                OUT_APP="${HOME}/Desktop/Stray-iOS.app"
            fi
        fi
        echo "=== STAGE: Converting macOS Stray.app -> ${OUT_APP} ==="
        python3 "${SCRIPT_DIR}/converter/convert_app.py" \
            "${INPUT_APP}" "${OUT_APP}" "${BUNDLE_ID}" \
            --no-metal-hud \
            --no-controller-replay \
            --working-dir "Contents/UE4/Hk_project/Binaries/Mac" \
            --redirect-app-parent "Documents/stray"
        APP_DIR="${OUT_APP}"
    else
        echo "ERROR: Could not find Stray-Mac-Shipping inside ${APP_DIR}" >&2
        exit 1
    fi
fi

FW_DIR="${APP_DIR}/Frameworks"
EXE="${APP_DIR}/Stray-Mac-Shipping"
mkdir -p "${FW_DIR}"

# 0b. Auto-extract ICU data (icudt64l) into the bundle if missing
ICU_DST="${APP_DIR}/Mac/Contents/UE4/Engine/Content/Internationalization"
PAK0="${APP_DIR}/Mac/Contents/UE4/Hk_project/Content/Paks/pakchunk0-MacNoEditor.pak"
if [[ ! -d "${ICU_DST}/icudt64l" && -f "${PAK0}" ]]; then
    echo "=== STAGE: Extracting ICU localization tables from pakchunk0 ==="
    PY310=""
    for cand in /opt/homebrew/bin/python3 python3.13 python3.12 python3.11 python3.10 /usr/local/bin/python3 python3; do
        if command -v "$cand" >/dev/null 2>&1; then
            if "$cand" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 10) else 1)' 2>/dev/null; then
                PY310="$(command -v "$cand")"
                break
            fi
        fi
    done
    if [[ -n "${PY310}" ]]; then
        ICU_VENV="${TMPDIR:-/tmp}/stray_icu_venv"
        if [[ ! -x "${ICU_VENV}/bin/python3" ]]; then
            "${PY310}" -m venv "${ICU_VENV}"
            "${ICU_VENV}/bin/pip" install --quiet --upgrade pip repak
        fi
        ICU_TMP="$(mktemp -d -t stray_icu.XXXXXX)"
        CLEANUP_TMP+=("${ICU_TMP}")
        "${ICU_VENV}/bin/python3" "${SCRIPT_DIR}/extract_icu.py" "${PAK0}" "${ICU_TMP}"
        mkdir -p "${ICU_DST}"
        mv "${ICU_TMP}/StrayICU/icudt64l" "${ICU_DST}/icudt64l"
        echo "  Bundled icudt64l into Engine/Content/Internationalization/icudt64l"
    else
        echo "  NOTE: Python 3.10+ not found (needed once to unpack Oodle ICU data via repak)."
        echo "        Install Python 3.12 ('brew install python') and re-run if the game asks for ICU data."
    fi
fi

echo "=== STAGE: Compiling Metal4FX, Frame Gen 2X, Touch HUD & Audio shims ==="
BUILD_SHIMS_DIR="$(mktemp -d -t stray_shims.XXXXXX)"
CLEANUP_TMP+=("${BUILD_SHIMS_DIR}")
"${SCRIPT_DIR}/compile_shims.sh" "${BUILD_SHIMS_DIR}"
cp -f "${BUILD_SHIMS_DIR}"/*.dylib "${FW_DIR}/"

echo "=== STAGE: Updating audio load commands ==="
if otool -L "${EXE}" | grep -q "/System/Library/Frameworks/CoreAudio.framework/CoreAudio"; then
    install_name_tool -change \
        "/System/Library/Frameworks/CoreAudio.framework/CoreAudio" \
        "@rpath/libShim_CoreAudio.dylib" "${EXE}"
fi
if otool -L "${EXE}" | grep -q "/System/Library/Frameworks/AudioToolbox.framework/AudioToolbox"; then
    install_name_tool -change \
        "/System/Library/Frameworks/AudioToolbox.framework/AudioToolbox" \
        "@rpath/libShim_AudioToolbox.dylib" "${EXE}"
fi

if [[ "${PATCH_BIN}" -eq 1 ]]; then
    echo "=== STAGE: Applying verified ARM64 binary patches (GFur=8, bone limit) ==="
    python3 "${SCRIPT_DIR}/apply_binary_patches.py" "${EXE}" --no-backup
fi

PLIST="${APP_DIR}/Info.plist"
if [[ -f "${PLIST}" ]]; then
    echo "=== STAGE: Configuring Info.plist ==="
    if [[ -n "${BUNDLE_ID}" ]]; then
        /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier ${BUNDLE_ID}" "${PLIST}" 2>/dev/null || true
    fi
    for key in SHIMAutoStartGame SHIMCaptureFrames SHIMControllerReplay MetalHudEnabled; do
        /usr/libexec/PlistBuddy -c "Set :${key} false" "${PLIST}" 2>/dev/null || \
            /usr/libexec/PlistBuddy -c "Add :${key} bool false" "${PLIST}"
    done
    /usr/libexec/PlistBuddy -c "Set :SHIMMacRoot Mac" "${PLIST}" 2>/dev/null || \
        /usr/libexec/PlistBuddy -c "Add :SHIMMacRoot string Mac" "${PLIST}"
    /usr/libexec/PlistBuddy -c "Set :SHIMWorkingDirectory Contents/UE4/Hk_project/Binaries/Mac" "${PLIST}" 2>/dev/null || \
        /usr/libexec/PlistBuddy -c "Add :SHIMWorkingDirectory string Contents/UE4/Hk_project/Binaries/Mac" "${PLIST}"
    /usr/libexec/PlistBuddy -c "Set :SHIMAppParentRedirect Documents/stray" "${PLIST}" 2>/dev/null || \
        /usr/libexec/PlistBuddy -c "Add :SHIMAppParentRedirect string Documents/stray" "${PLIST}"
fi

# Remove any stray backup files inside .app so code sealing stays valid
find "${APP_DIR}" -maxdepth 4 \( -name "*.bak" -o -name "*.orig" \) -delete

if [[ -z "${SIGN_ID}" ]]; then
    echo "=== STAGE: Complete (unsigned bundle at ${APP_DIR}) ==="
    exit 0
fi

# Handle .mobileprovision (auto-extracts entitlements if --entitlements wasn't passed separately!)
if [[ -n "${PROFILE_PATH}" && -f "${PROFILE_PATH}" ]]; then
    cp -f "${PROFILE_PATH}" "${APP_DIR}/embedded.mobileprovision"
    echo "Embedded provisioning profile: ${PROFILE_PATH}"
    if [[ -z "${ENT_PLIST}" ]]; then
        AUTO_ENT="$(mktemp -t stray_ent.XXXXXX.plist)"
        CLEANUP_TMP+=("${AUTO_ENT}")
        if security cms -D -i "${PROFILE_PATH}" 2>/dev/null | plutil -extract Entitlements xml1 -o "${AUTO_ENT}" - 2>/dev/null; then
            ENT_PLIST="${AUTO_ENT}"
            echo "Extracted entitlements from provisioning profile."
        fi
    fi
fi

ENT_ARGS=()
if [[ -n "${ENT_PLIST}" && -f "${ENT_PLIST}" ]]; then
    ENT_ARGS=(--entitlements "${ENT_PLIST}")
fi

echo "=== STAGE: Signing frameworks, UE4 libraries, and app bundle ==="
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

echo "=== STAGE: Verifying code signature ==="
codesign --verify --deep --strict --verbose=2 "${APP_DIR}"

if [[ "${DEPLOY}" -eq 1 ]]; then
    if [[ -z "${DEVICE_ID}" ]]; then
        echo "ERROR: --deploy requires --device <UDID>" >&2
        exit 1
    fi
    echo "=== STAGE: Installing Stray to iPhone ==="
    xcrun devicectl device install app --device "${DEVICE_ID}" "${APP_DIR}"
fi

echo "=== STAGE: Ready to play! (${APP_DIR}) ==="
