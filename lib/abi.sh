#!/usr/bin/env bash
# Shared Android ABI helpers for ArtCraft Android builds.
#
# Env:
#   ANDROID_ABIS     Comma-separated NDK ABIs (default: arm64-v8a).
#                    Examples: x86_64 | arm64-v8a,x86_64
#   APK_ABI_MODE     universal (default) | split
#                    universal → one APK containing every ABI in ANDROID_ABIS
#                    split     → one APK per ABI (…-arm64-v8a.apk, …-x86_64.apk)
#
# Maps:
#   arm64-v8a ↔ aarch64-linux-android
#   x86_64    ↔ x86_64-linux-android

artcraft_normalize_abis() {
    local raw="${ANDROID_ABIS:-arm64-v8a}"
    local -a out=()
    local tok
    IFS=',' read -r -a toks <<<"$raw"
    for tok in "${toks[@]}"; do
        tok="$(echo "$tok" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')"
        case "$tok" in
            "" ) continue ;;
            arm64|arm64-v8a|aarch64) out+=("arm64-v8a") ;;
            x86_64|x86-64|amd64) out+=("x86_64") ;;
            x86|i686|i386)
                echo "error: ABI '$tok' is not supported (use arm64-v8a and/or x86_64)" >&2
                return 1
                ;;
            *)
                echo "error: unknown ANDROID_ABIS token '$tok' (use arm64-v8a, x86_64)" >&2
                return 1
                ;;
        esac
    done
    if [[ "${#out[@]}" -eq 0 ]]; then
        echo "error: ANDROID_ABIS resolved empty" >&2
        return 1
    fi
    # de-dupe while preserving order
    local -a uniq=()
    local a seen
    for a in "${out[@]}"; do
        seen=0
        for u in "${uniq[@]+"${uniq[@]}"}"; do
            [[ "$u" == "$a" ]] && { seen=1; break; }
        done
        [[ "$seen" -eq 0 ]] && uniq+=("$a")
    done
    printf '%s\n' "${uniq[@]}"
}

artcraft_abi_rust_target() {
    case "$1" in
        arm64-v8a) echo "aarch64-linux-android" ;;
        x86_64) echo "x86_64-linux-android" ;;
        *) return 1 ;;
    esac
}

artcraft_abi_libcxx() {
    # $1 = NDK root, $2 = ABI
    local ndk="$1" abi="$2"
    local triple
    triple="$(artcraft_abi_rust_target "$abi")" || return 1
    local prebuilt="$ndk/toolchains/llvm/prebuilt/linux-x86_64"
    local cand
    for cand in \
        "$prebuilt/sysroot/usr/lib/${triple}/libc++_shared.so" \
        "$prebuilt/sysroot/usr/lib/${triple}/28/libc++_shared.so" \
        "$prebuilt/sysroot/usr/lib/${triple}/24/libc++_shared.so"
    do
        if [[ -f "$cand" ]]; then
            echo "$cand"
            return 0
        fi
    done
    return 1
}

artcraft_abi_apk_suffix() {
    # For a list of ABIs (newline-separated on stdin or args): pick output suffix.
    local mode="${APK_ABI_MODE:-universal}"
    local -a abis=("$@")
    if [[ "${#abis[@]}" -eq 0 ]]; then
        mapfile -t abis < <(artcraft_normalize_abis)
    fi
    if [[ "${#abis[@]}" -eq 1 ]]; then
        echo "${abis[0]}"
        return 0
    fi
    case "$mode" in
        split)
            echo "error: artcraft_abi_apk_suffix: use per-ABI suffix in split mode" >&2
            return 1
            ;;
        universal|*)
            echo "universal"
            ;;
    esac
}

artcraft_cargo_ndk_target_args() {
    local -a abis
    mapfile -t abis < <(artcraft_normalize_abis)
    local a
    for a in "${abis[@]}"; do
        printf -- '-t %s ' "$a"
    done
}

artcraft_ensure_rust_android_targets() {
    command -v rustup >/dev/null 2>&1 || return 0
    local -a abis
    mapfile -t abis < <(artcraft_normalize_abis)
    local a rt
    for a in "${abis[@]}"; do
        rt="$(artcraft_abi_rust_target "$a")"
        if ! rustup target list --installed | grep -qx "$rt"; then
            echo "Installing Rust target $rt ..."
            rustup target add "$rt" || {
                echo "error: rustup target add $rt failed" >&2
                return 1
            }
        fi
    done
}

artcraft_bindgen_clang_target() {
    # Prefer first ABI for bindgen/clang triple (NDK 27+ needs a versioned triple).
    local first
    first="$(artcraft_normalize_abis | head -n1)"
    case "$first" in
        arm64-v8a) echo "aarch64-linux-android28" ;;
        x86_64) echo "x86_64-linux-android28" ;;
        *) echo "aarch64-linux-android28" ;;
    esac
}

artcraft_abi_mode() {
    echo "${APK_ABI_MODE:-universal}"
}
