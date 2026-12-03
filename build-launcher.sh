#!/usr/bin/env bash
# Build ArtCraft Launcher's Android APK and copy into output/.
#
# Usage:
#   ./build-launcher.sh                         # release, arm64-v8a (default)
#   ANDROID_ABIS=x86_64 ./build-launcher.sh     # Bliss OS / x86_64
#   ANDROID_ABIS=arm64-v8a,x86_64 ./build-launcher.sh
#   ANDROID_ABIS=arm64-v8a,x86_64 APK_ABI_MODE=split ./build-launcher.sh
#   PROFILE=dev ./build-launcher.sh
#   RELEASE_BUILD=3 ./build-launcher.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$SCRIPT_DIR"
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/abi.sh"
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/toolchain.sh"

LAUNCHER_DIR="$SCRIPT_DIR/launcher/apps/artcraft-launcher-android"
OUT_DIR="$SCRIPT_DIR/output"

export CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-4}"
# TITLE is referenced by check_cargo_ndk messaging
TITLE="${TITLE:-ArtCraft Launcher}"

# Discover or bootstrap SDK/NDK into $ROOT/android-sdk (same path as suite builds).
init_toolchain

mapfile -t BUILD_ABIS < <(artcraft_normalize_abis)
ABI_MODE="$(artcraft_abi_mode)"

cd "$LAUNCHER_DIR"
PROFILE="${PROFILE:-release}" RELEASE_BUILD="${RELEASE_BUILD:-0}" \
    ANDROID_HOME="$ANDROID_HOME" ANDROID_NDK_HOME="$ANDROID_NDK_HOME" \
    ANDROID_ABIS="${ANDROID_ABIS:-arm64-v8a}" APK_ABI_MODE="$ABI_MODE" \
    ./build.sh

VERSION=$(grep '^version' "$SCRIPT_DIR/launcher/Cargo.toml" | head -1 | sed -E 's/.*"([^"]+)".*/\1/')
RELEASE_BUILD="${RELEASE_BUILD:-0}"
if [[ "$RELEASE_BUILD" -gt 0 ]]; then
    APK_VERSION="${VERSION}-${RELEASE_BUILD}"
else
    APK_VERSION="${VERSION}"
fi

mkdir -p "$OUT_DIR"

copy_apk() {
    local suffix="$1"
    local built="$SCRIPT_DIR/launcher/target/android/artcraft-launcher-${APK_VERSION}-${suffix}.apk"
    if [[ ! -f "$built" ]]; then
        echo "error: built APK not found at $built" >&2
        exit 1
    fi
    local dest="$OUT_DIR/Artcraft-launcher-${suffix}.apk"
    cp "$built" "$dest"
    # Keep legacy name for the arm64-only / primary artifact.
    if [[ "$suffix" == "arm64-v8a" || "$suffix" == "universal" || "$suffix" == "x86_64" ]]; then
        if [[ "$suffix" == "arm64-v8a" ]] || [[ "${#BUILD_ABIS[@]}" -eq 1 ]]; then
            cp "$built" "$OUT_DIR/Artcraft-launcher.apk"
        fi
    fi
    echo "✓ APK ready: $dest"
    sha256sum "$dest"
}

if [[ "$ABI_MODE" == "split" && "${#BUILD_ABIS[@]}" -gt 1 ]]; then
    for abi in "${BUILD_ABIS[@]}"; do
        copy_apk "$abi"
    done
else
    suffix="$(artcraft_abi_apk_suffix "${BUILD_ABIS[@]}")"
    copy_apk "$suffix"
fi
