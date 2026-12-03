#!/usr/bin/env bash
# Asset embedding, native compilation, and Gradle packaging for ArtCraft Android.
# Extracted from lib/build-common.sh as part of modularization (issue #73).

embed_craft_assets() {
    # Craft fonts
    local craft_fonts_dir="$ROOT/source/craft-fonts"
    if [[ -f "$craft_fonts_dir/fonts/manifest.txt" ]]; then
        echo "Reusing the craft-fonts checkout in $craft_fonts_dir"
    elif [[ -e "$craft_fonts_dir" ]]; then
        if [[ -d "$craft_fonts_dir" && -z "$(ls -A "$craft_fonts_dir" 2>/dev/null)" ]]; then
            rmdir "$craft_fonts_dir" 2>/dev/null || true
        fi
        if [[ -e "$craft_fonts_dir" ]]; then
            echo "The craft-fonts checkout at $craft_fonts_dir has no fonts/manifest.txt; leaving it alone." >&2
        fi
    fi
    if [[ ! -e "$craft_fonts_dir" ]]; then
        echo "Fetching craft-fonts (the shared faces the apps embed)..."
        git clone --depth 1 https://github.com/storytold/craft-fonts.git "$craft_fonts_dir" || {
            echo "Could not fetch craft-fonts; the apps will build without the shared faces." >&2
        }
    fi
    if [[ -f "$craft_fonts_dir/fonts/manifest.txt" ]]; then
        export CRAFT_FONTS_DIR="$craft_fonts_dir"
        echo "  -> embedding the craft-fonts faces ($(grep -cve '^#' -e '^$' "$craft_fonts_dir/fonts/manifest.txt") of them)"
    fi

    # Craft i18n
    local craft_i18n_dir="$ROOT/source/craft-i18n"
    if [[ -d "$craft_i18n_dir/locales" ]]; then
        echo "Reusing the craft-i18n checkout in $craft_i18n_dir"
    elif [[ -e "$craft_i18n_dir" ]]; then
        if [[ -d "$craft_i18n_dir" && -z "$(ls -A "$craft_i18n_dir" 2>/dev/null)" ]]; then
            rmdir "$craft_i18n_dir" 2>/dev/null || true
        fi
        if [[ -e "$craft_i18n_dir" ]]; then
            echo "The craft-i18n checkout at $craft_i18n_dir has no locales/; leaving it alone." >&2
        fi
    fi
    if [[ ! -e "$craft_i18n_dir" ]]; then
        echo "Fetching craft-i18n (the shared translations the apps embed)..."
        git clone --depth 1 https://github.com/storytold/craft-i18n.git "$craft_i18n_dir" || {
            echo "Could not fetch craft-i18n; the apps will build without the shared translations." >&2
        }
    fi
    if [[ -d "$craft_i18n_dir/locales" ]]; then
        export CRAFT_I18N_DIR="$craft_i18n_dir"
        echo "  -> embedding the craft-i18n catalogs"
    fi

    # PdfCraft OCR models
    if [[ "$APP" == "pdfcraft" ]]; then
        local models_dir="$ROOT/$SRC/assets/models"
        if [[ ! -f "$models_dir/text-detection.onnx" || ! -f "$models_dir/text-recognition.onnx" ]]; then
            echo "Fetching OCR models for PdfCraft..."
            mkdir -p "$models_dir"
            curl -sSL "https://ocrs-models.s3-accelerate.amazonaws.com/text-detection.onnx" -o "$models_dir/text-detection.onnx" || true
            curl -sSL "https://ocrs-models.s3-accelerate.amazonaws.com/text-recognition.onnx" -o "$models_dir/text-recognition.onnx" || true
        fi
        if [[ -f "$models_dir/text-detection.onnx" && -f "$models_dir/text-recognition.onnx" ]]; then
            echo "  -> packaging OCR models for PdfCraft"
        fi
    fi

    # Contributor credits
    if [[ -f "$ROOT/data/contributors/$APP.json" && -d "$ROOT/$SRC/contributors" ]]; then
        echo "  -> embedding refreshed contributor snapshot from data/contributors/$APP.json"
        cp "$ROOT/data/contributors/$APP.json" "$ROOT/$SRC/contributors/contributors.json"
    fi
}

build_native_library() {
    # Generate AndroidManifest.xml, themes.xml and Gradle project
    echo "  -> generating AndroidManifest.xml, the theme resource and the Gradle project"
    python3 "$ROOT/lib/android_project.py" "$ROOT" "$ANDROID_DIR" "$APP" "$APP_VERSION"

    # shellcheck source=/dev/null
    source "$ANDROID_DIR/.artcraft-gradle.properties"

    echo "  -> pre-fetching Cargo dependencies"
    cargo fetch --manifest-path "$ANDROID_DIR/Cargo.toml" || true

    echo "  -> patching wgpu for Adreno Vulkan swapchain support across the suite"
    python3 "$ROOT/lib/cargo_patches.py" patch-wgpu-registry

    # craft-platform compiles its Wayland/X11 clipboard backend on every Unix target, Android
    # included, and that backend needs the Linux-only wl_clipboard_rs crate. Route Android to
    # the no-op backend (the real clipboard goes through the patched egui-winit JNI bridge).
    python3 "$ROOT/lib/cargo_patches.py" patch-craft-libs

    if [[ "$MODE" == "release" ]]; then
        local var_sha="${APP_UPPER}_BUILD_SHA"
        if [[ -z "${!var_sha:-}" && -d "$ROOT/$SRC/.git" ]]; then
            local app_commit_sha
            app_commit_sha="$(git -C "$ROOT/$SRC" rev-parse HEAD 2>/dev/null || true)"
            if [[ -n "$app_commit_sha" ]]; then
                export "${APP_UPPER}_BUILD_SHA"="$app_commit_sha"
                export "${APP_UPPER}_BUILD_DATE"="$(date -u +%Y-%m-%d)"
                export BUILD_SHA="$app_commit_sha"
                export BUILD_DATE="$(date -u +%Y-%m-%d)"
            fi
        fi
    fi

    # shellcheck source=abi.sh
    source "$ROOT/lib/abi.sh"
    local -a build_abis
    mapfile -t build_abis < <(artcraft_normalize_abis)
    local ndk_targets=()
    local abi
    for abi in "${build_abis[@]}"; do
        ndk_targets+=(-t "$abi")
    done

    export RUST_FONTCONFIG_DLOPEN=1
    echo "  -> building the native library with cargo-ndk (${build_abis[*]}, API $MIN_SDK)"
    rm -rf "$ANDROID_DIR/jniLibs"

    # For apps using path dependencies from workspace root
    local ndk_jobs=""
    if [[ "$APP" == "solidcraft" ]]; then
        export CARGO_BUILD_JOBS=2
        ndk_jobs="-j 2"
    else
        export CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-4}"
        ndk_jobs="-j ${CARGO_BUILD_JOBS}"
    fi

    if [[ "$APP" == "solidcraft" || "$APP" == "pcbcraft" || "$APP" == "fieldcraft" || "$APP" == "ferrite" || "$APP" == "papercraft" || "$APP" == "pixelcraft" || "$APP" == "clothcraft" ]]; then
        local ndk_package="$APP-android"
        local ndk_manifest="$ROOT/$SRC/Cargo.toml"
        if [[ "$MODE" == "release" ]]; then
            if ! cargo ndk "${ndk_targets[@]}" -P "$MIN_SDK" -o "$ANDROID_DIR/jniLibs" --manifest-path "$ndk_manifest" build --release $ndk_jobs -p "$ndk_package" 2>&1 | tee "$ROOT/$LOG"; then
                fail "Release native build failed. Log: $ROOT/$LOG"
            fi
        else
            if ! cargo ndk "${ndk_targets[@]}" -P "$MIN_SDK" -o "$ANDROID_DIR/jniLibs" --manifest-path "$ndk_manifest" build $ndk_jobs -p "$ndk_package" 2>&1 | tee "$ROOT/$LOG"; then
                fail "Debug native build failed. Log: $ROOT/$LOG"
            fi
        fi
    else
        if [[ "$MODE" == "release" ]]; then
            if ! cargo ndk "${ndk_targets[@]}" -P "$MIN_SDK" -o "$ANDROID_DIR/jniLibs" build --release $ndk_jobs 2>&1 | tee "$ROOT/$LOG"; then
                fail "Release native build failed. Log: $ROOT/$LOG"
            fi
        else
            if ! cargo ndk "${ndk_targets[@]}" -P "$MIN_SDK" -o "$ANDROID_DIR/jniLibs" build $ndk_jobs 2>&1 | tee "$ROOT/$LOG"; then
                fail "Debug native build failed. Log: $ROOT/$LOG"
            fi
        fi
    fi

    # Bundle libc++_shared.so per ABI if needed
    local needs_libcxx
    needs_libcxx="$(find "$ANDROID_DIR/jniLibs" -name "*.so" -exec readelf -d {} + 2>/dev/null | grep 'Shared library: \[libc++_shared\.so\]' || true)"
    if [[ -n "$needs_libcxx" ]]; then
        echo "  -> bundling libc++_shared.so from NDK for ${build_abis[*]}..."
        local libcxx
        for abi in "${build_abis[@]}"; do
            if libcxx="$(artcraft_abi_libcxx "$NDK" "$abi")"; then
                mkdir -p "$ANDROID_DIR/jniLibs/$abi"
                cp -f "$libcxx" "$ANDROID_DIR/jniLibs/$abi/libc++_shared.so"
            else
                echo "  -> WARNING: NDK has no libc++_shared.so for $abi; that ABI may not start" >&2
            fi
        done
    fi
}

_artcraft_run_gradle_apk() {
    # Args: gradle_jdk abi_filter_csv final_apk_path
    local gradle_jdk="$1"
    local abi_csv="$2"
    local final_apk="$3"
    local gradle_task gradle_variant
    if [[ "$MODE" == "release" ]]; then
        gradle_task="assembleRelease"
        gradle_variant="release"
    else
        gradle_task="assembleDebug"
        gradle_variant="debug"
    fi

    echo "  -> packaging and signing with Gradle ($gradle_task, ABIs=$abi_csv)"
    (
        cd "$ANDROID_DIR/android" && \
        JAVA_HOME="$gradle_jdk" \
        ANDROID_ABIS="$abi_csv" \
        ARTCRAFT_KEYSTORE="$KEY" \
        ARTCRAFT_KEYSTORE_PASSWORD="$KEY_PASSWORD" \
        ARTCRAFT_KEY_ALIAS="$KEY_ALIAS" \
        ARTCRAFT_KEY_PASSWORD="$KEY_PASSWORD" \
        ./gradlew --console=plain "$gradle_task"
    ) 2>&1 | tee -a "$ROOT/$LOG"
    local gradle_status="${PIPESTATUS[0]}"
    if [[ "$gradle_status" -ne 0 ]]; then
        fail "Gradle $gradle_task failed (exit $gradle_status). Log: $ROOT/$LOG"
    fi

    local apk_dir="$ANDROID_DIR/android/build/outputs/apk/$gradle_variant"
    local built_apk
    built_apk="$(find "$apk_dir" -maxdepth 1 -type f -name '*.apk' ! -name '*-unsigned.apk' 2>/dev/null | head -n1)"
    [[ -n "$built_apk" && -f "$built_apk" ]] || {
        echo "Expected a Gradle APK under $apk_dir" >&2
        echo "Searching generated artifacts:" >&2
        find "$ANDROID_DIR/android/build/outputs" -type f -name '*.apk' -print >&2 || true
        fail "Gradle reported success but the APK artifact was not found. Log: $ROOT/$LOG"
    }
    cp -f "$built_apk" "${final_apk}.tmp" && mv -f "${final_apk}.tmp" "$final_apk"
    verify_apk_signature "$final_apk"
    verify_android_bridge "$APP" "$built_apk"
    echo "APK: $final_apk"
    echo "Size: $(du -h "$final_apk" | awk '{print $1}')"
    echo "SHA-256: $(sha256sum "$final_apk" | awk '{print $1}')"
}

package_and_sign_apk() {
    # shellcheck source=abi.sh
    source "$ROOT/lib/abi.sh"
    local -a build_abis
    mapfile -t build_abis < <(artcraft_normalize_abis)
    local abi_mode
    abi_mode="$(artcraft_abi_mode)"

    local gradle_jdk
    gradle_jdk="$(find_gradle_jdk || true)"
    if [[ -z "$gradle_jdk" ]]; then
        echo "  -> no JDK 17-23 found; downloading Temurin JDK 21 into .cache/jdk"
        gradle_jdk="$(bootstrap_gradle_jdk)"
    fi
    echo "  -> Gradle JDK: $gradle_jdk"

    local base_name suffix final_apk
    if [[ "$MODE" == "release" ]]; then
        base_name="$ROOT/output/$APP-$APP_VERSION"
    else
        base_name="$ROOT/output/$APP-$APP_VERSION-debug"
    fi

    say 7 "Verifying the Android file bridge and signature in the built APK..."

    if [[ "$abi_mode" == "split" && "${#build_abis[@]}" -gt 1 ]]; then
        local abi stash="$ANDROID_DIR/.jniLibs-all-abis"
        rm -rf "$stash"
        cp -a "$ANDROID_DIR/jniLibs" "$stash"
        for abi in "${build_abis[@]}"; do
            rm -rf "$ANDROID_DIR/jniLibs"
            mkdir -p "$ANDROID_DIR/jniLibs"
            cp -a "$stash/$abi" "$ANDROID_DIR/jniLibs/$abi"
            final_apk="${base_name}-${abi}.apk"
            _artcraft_run_gradle_apk "$gradle_jdk" "$abi" "$final_apk"
        done
        rm -rf "$ANDROID_DIR/jniLibs"
        mv "$stash" "$ANDROID_DIR/jniLibs"
    else
        suffix="$(artcraft_abi_apk_suffix "${build_abis[@]}")"
        # Keep legacy un-suffixed name when building the historical arm64-only default.
        if [[ "$suffix" == "arm64-v8a" && "${#build_abis[@]}" -eq 1 && -z "${ANDROID_ABIS:-}" ]]; then
            final_apk="${base_name}.apk"
        else
            final_apk="${base_name}-${suffix}.apk"
            # Also write the legacy path for single arm64 when ANDROID_ABIS is set explicitly.
            if [[ "$suffix" == "arm64-v8a" ]]; then
                :
            fi
        fi
        local abi_csv
        abi_csv="$(IFS=,; echo "${build_abis[*]}")"
        _artcraft_run_gradle_apk "$gradle_jdk" "$abi_csv" "$final_apk"
        # Compatibility copy for consumers that expect the unsuffixed name.
        if [[ "$suffix" == "arm64-v8a" && "$final_apk" != "${base_name}.apk" ]]; then
            cp -f "$final_apk" "${base_name}.apk"
        fi
    fi

    say 8 "Build succeeded."
    echo "App: $TITLE"
    echo "Mode: $MODE"
    echo "ABIs: ${build_abis[*]} ($abi_mode)"
    echo "Log: $ROOT/$LOG"
    echo
    echo "This is a locally signed build. Keep keys/artcraft-builder.jks for compatible future updates."
    echo "Public distribution should use a separately managed signing key."
}
