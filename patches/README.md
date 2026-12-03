# Per-app ABI / Android patch queues

Store **git format-patch** series here when an upstream checkout needs overrides for
Android, Bliss OS, or a specific ABI (especially `x86_64`). Adapters under
`adapters/<app>/` remain the place for NativeActivity shells; this tree is for
**source-tree commits** applied onto `source/<app>/` during the build.

## Layout

```
patches/<app>/
  common/                 # always applied for Android builds of this app
    series                # optional; one patch filename per line
    0001-description.patch
  x86_64/                 # only when ANDROID_ABIS contains x86_64
    series
    0001-description.patch
  arm64-v8a/              # optional ABI-specific queue
    …
```

`lib/apply_app_patches.sh` runs after `checkout_app_source` and applies:

1. `patches/<app>/common/`
2. `patches/<app>/<abi>/` for each ABI in `ANDROID_ABIS` (order preserved)

## Authoring (required)

Do **not** hand-edit `.patch` files.

1. Check out / build once so `source/<app>/` exists at the intended upstream rev.
2. Make the fix in that git repo and **commit** it.
3. Export with `git format-patch -1 <sha>` (or `-N` for a range).
4. Move the file into the matching queue dir as `000N-description.patch`.
5. Optionally list it in `series` (otherwise `*.patch` is applied in sorted order).
6. Verify: `git apply --check` on a tree with prior patches applied;
   `git apply --reverse --check` when the change is already in the working tree.

Same rules as the Bliss / AOSP patch queues: the patch must match a real commit,
and the project must not be left with uncommitted copies of patched files.

## Examples

```bash
# After fixing papercraft for x86_64 in source/papercraft:
git -C source/papercraft format-patch -1 HEAD
mv 0001-*.patch patches/papercraft/x86_64/0001-fix-x86_64-link.patch

ANDROID_ABIS=x86_64 ./build.sh -papercraft
```
