#!/usr/bin/env bash
# Build ArtCraft Launcher Android APK(s).
#
# Needs ANDROID_HOME (SDK with platform 35 + build-tools), ANDROID_NDK_HOME (r27+),
# JDK 17+, cargo-ndk, and rustup targets for the selected ABIs.
#
#   ANDROID_ABIS=x86_64 ./build.sh                 # Bliss OS / x86_64 emulator
#   ANDROID_ABIS=arm64-v8a,x86_64 ./build.sh       # universal (fat) APK
#   ANDROID_ABIS=arm64-v8a,x86_64 APK_ABI_MODE=split ./build.sh
#   PROFILE=dev ./build.sh
#   RELEASE_BUILD=3 ./build.sh
#
# Outputs under launcher/target/android/:
#   artcraft-launcher-<ver>-arm64-v8a.apk
#   artcraft-launcher-<ver>-x86_64.apk
#   artcraft-launcher-<ver>-universal.apk

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
REPO_ROOT="$(cd "$HERE/../../../" && pwd)"
PROFILE="${PROFILE:-release}"
API="${ANDROID_API:-24}"

# shellcheck source=../../../../lib/abi.sh
if [[ -f "$REPO_ROOT/lib/abi.sh" ]]; then
    # shellcheck disable=SC1091
    source "$REPO_ROOT/lib/abi.sh"
else
    echo "error: missing $REPO_ROOT/lib/abi.sh" >&2
    exit 1
fi

: "${ANDROID_HOME:?set ANDROID_HOME to the Android SDK}"
: "${ANDROID_NDK_HOME:?set ANDROID_NDK_HOME to the Android NDK (r27 or newer)}"
command -v cargo-ndk >/dev/null || { echo "error: cargo-ndk not found (cargo install cargo-ndk)" >&2; exit 1; }

mapfile -t BUILD_ABIS < <(artcraft_normalize_abis)
ABI_MODE="$(artcraft_abi_mode)"
artcraft_ensure_rust_android_targets

FEATURE_ARGS=()
if [[ -n "${FEATURES:-}" ]]; then
    FEATURE_ARGS=(--features "${FEATURES}")
fi

PROFILE_ARGS=()
if [[ "$PROFILE" == "release" ]]; then
    PROFILE_ARGS=(--release)
fi

VERSION=$(grep '^version' "$ROOT/Cargo.toml" | head -1 | sed -E 's/.*"([^"]+)".*/\1/')
RELEASE_BUILD="${RELEASE_BUILD:-0}"
if [[ "$RELEASE_BUILD" -gt 0 ]]; then
    APK_VERSION="${VERSION}-${RELEASE_BUILD}"
else
    APK_VERSION="${VERSION}"
fi

echo "Building ArtCraft Launcher ${APK_VERSION} (${PROFILE}) for ${BUILD_ABIS[*]} [$ABI_MODE]"

cd "$HERE"

if [[ -f "$HERE/app-catalog.json" ]]; then
    "$HERE/generate-catalog.sh"
    "$HERE/generate-about.sh"
fi

JNI_LIBS="$HERE/android/app/src/main/jniLibs"
rm -rf "$JNI_LIBS"
NDK_TARGETS=()
for abi in "${BUILD_ABIS[@]}"; do
    NDK_TARGETS+=(-t "$abi")
done

cargo ndk "${NDK_TARGETS[@]}" -o "$JNI_LIBS" \
    --platform "$API" --manifest-path "$HERE/Cargo.toml" build ${FEATURE_ARGS[@]+"${FEATURE_ARGS[@]}"} ${PROFILE_ARGS[@]+"${PROFILE_ARGS[@]}"}

for abi in "${BUILD_ABIS[@]}"; do
    so="$JNI_LIBS/$abi/libartcraft_launcher_android.so"
    if [[ ! -f "$so" ]]; then
        echo "error: Rust library not found at $so" >&2
        exit 1
    fi
    if [[ "$PROFILE" == "release" ]]; then
        "$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip" "$so" || true
    fi
done

cd "$HERE/android"

if [[ -z "${ARTCRAFT_KEYSTORE:-}" && -f "$REPO_ROOT/keys/artcraft-builder.jks" ]]; then
    export ARTCRAFT_KEYSTORE="$REPO_ROOT/keys/artcraft-builder.jks"
    if [[ -f "$REPO_ROOT/keys/.keystore-password" ]]; then
        export ARTCRAFT_KEYSTORE_PASSWORD="$(<"$REPO_ROOT/keys/.keystore-password")"
        export ARTCRAFT_KEY_PASSWORD="$ARTCRAFT_KEYSTORE_PASSWORD"
    fi
    export ARTCRAFT_KEY_ALIAS="artcraftbuilder"
fi

export APP_VERSION="${VERSION}"
export RELEASE_BUILD="${RELEASE_BUILD}"

OUT_DIR="$ROOT/target/android"
mkdir -p "$OUT_DIR"
APK_SOURCE="$HERE/android/app/build/outputs/apk/release/app-release.apk"

package_one() {
    local abi_csv="$1"
    local suffix="$2"
    export ANDROID_ABIS="$abi_csv"
    ./gradlew assembleRelease --no-daemon
    local dest="$OUT_DIR/artcraft-launcher-${APK_VERSION}-${suffix}.apk"
    cp "$APK_SOURCE" "$dest"
    echo "APK ready: $dest"
    sha256sum "$dest"
}

if [[ "$ABI_MODE" == "split" && "${#BUILD_ABIS[@]}" -gt 1 ]]; then
    stash="$HERE/android/.jniLibs-all"
    rm -rf "$stash"
    cp -a "$JNI_LIBS" "$stash"
    for abi in "${BUILD_ABIS[@]}"; do
        rm -rf "$JNI_LIBS"
        mkdir -p "$JNI_LIBS"
        cp -a "$stash/$abi" "$JNI_LIBS/$abi"
        package_one "$abi" "$abi"
    done
    rm -rf "$JNI_LIBS"
    mv "$stash" "$JNI_LIBS"
else
    suffix="$(artcraft_abi_apk_suffix "${BUILD_ABIS[@]}")"
    abi_csv="$(IFS=,; echo "${BUILD_ABIS[*]}")"
    package_one "$abi_csv" "$suffix"
    # Keep historical arm64 filename when that is the only ABI.
    if [[ "$suffix" == "arm64-v8a" ]]; then
        cp -f "$OUT_DIR/artcraft-launcher-${APK_VERSION}-arm64-v8a.apk" \
            "$OUT_DIR/artcraft-launcher-${APK_VERSION}-arm64-v8a.apk"
    fi
fi
