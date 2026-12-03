# Android ABI builds

ArtCraft Android historically shipped **arm64-v8a only**. This fork adds optional
**x86_64** and multi-ABI packaging for Bliss OS / emulators while keeping the
default arm64 behavior for upstream-compatible releases.

## Environment

| Variable | Default | Meaning |
|----------|---------|---------|
| `ANDROID_ABIS` | `arm64-v8a` | Comma-separated NDK ABIs: `arm64-v8a`, `x86_64` |
| `APK_ABI_MODE` | `universal` | `universal` = one fat APK; `split` = one APK per ABI |

## Examples

```bash
# Bliss OS / x86_64 tablet (local test)
ANDROID_ABIS=x86_64 ./build-launcher.sh

# Fat APK with both ABIs
ANDROID_ABIS=arm64-v8a,x86_64 ./build-launcher.sh

# Separate APKs for a release matrix
ANDROID_ABIS=arm64-v8a,x86_64 APK_ABI_MODE=split ./build-launcher.sh

# Same knobs for suite apps
ANDROID_ABIS=x86_64 ./build.sh -papercraft

# Matrix: keep going after individual failures (--fifo), then build a
# launcher whose catalog only lists apps that succeeded/skipped.
ANDROID_ABIS=x86_64 ./scripts/build_all_apps.sh --fifo --with-launcher
```

## GitHub Actions

`Build APKs` (`workflow_dispatch`) exposes dropdowns:

| Input | Meaning |
|-------|---------|
| `abi_target` | `arm64-v8a` (default), `x86_64`, or both |
| `apk_abi_mode` | `universal` or `split` when multiple ABIs |
| `build_strategy` | `matrix` (parallel jobs) or `fifo` (`scripts/build_all_apps.sh --fifo`) |
| `publish_release` + `release_tag` | Publish a GitHub Release from the manual run (e.g. `x86-v0.7.2`) |

Pushing tags `x86-*` / `bliss-*` also builds `x86_64` and publishes a prerelease.
Note: `workflow_dispatch` input UI is taken from the workflow file on the **default branch**.

## Per-app patch queues

When an app needs source overrides for Android or a specific ABI, drop
`git format-patch` files under `patches/<app>/common/` and/or
`patches/<app>/x86_64/` (see `patches/README.md`). `build.sh` applies them
after checkout via `lib/apply_app_patches.sh`.

## Outputs

- `…-arm64-v8a.apk` — single-ABI arm64
- `…-x86_64.apk` — single-ABI x86_64
- `…-universal.apk` — fat APK when multiple ABIs + `APK_ABI_MODE=universal`

Launcher copies also land as `output/Artcraft-launcher.apk` (primary) and
`output/Artcraft-launcher-<abi>.apk` when building multi/split.

## Notes

- Requires `rustup target add aarch64-linux-android` and/or `x86_64-linux-android`.
- Embedded FFmpeg (`lib/ffmpeg_android.sh`) is still arm64-oriented; video apps on
  x86_64 may need a follow-up to cross-compile ffmpeg for `x86_64-linux-android`.
- Default with no `ANDROID_ABIS` remains arm64-only for PR compatibility with upstream.
