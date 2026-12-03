#!/usr/bin/env bash
# Apply per-app format-patch queues from patches/<app>/{common,<abi>}/.
#
# Usage (from build-common): bash lib/apply_app_patches.sh <src-abs> <app> <title>
#
# Honors ANDROID_ABIS. Skips missing queue dirs. Refuses to apply a patch that
# neither applies cleanly nor is already present (--reverse --check).

set -euo pipefail

SRC_ABS="${1:?src}"
APP="${2:?app}"
TITLE="${3:?title}"
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
PATCH_ROOT="$ROOT/patches/$APP"

if [[ ! -d "$PATCH_ROOT" ]]; then
    exit 0
fi

# shellcheck source=abi.sh
source "$ROOT/lib/abi.sh"

mapfile -t BUILD_ABIS < <(artcraft_normalize_abis)

list_patches() {
    local dir="$1"
    local series="$dir/series"
    if [[ -f "$series" ]]; then
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="${line%%#*}"
            line="$(echo "$line" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
            [[ -z "$line" ]] && continue
            printf '%s\n' "$dir/$line"
        done <"$series"
        return 0
    fi
    # No series: lexical order of numbered patches.
    find "$dir" -maxdepth 1 -type f -name '*.patch' | sort
}

apply_one() {
    local patch="$1"
    local rel="${patch#"$ROOT/"}"
    if [[ ! -f "$patch" ]]; then
        echo "ERROR: missing patch $rel" >&2
        return 1
    fi
    if git -C "$SRC_ABS" apply --reverse --check "$patch" >/dev/null 2>&1; then
        echo "  -> already applied: $rel"
        return 0
    fi
    if git -C "$SRC_ABS" apply --check "$patch" >/dev/null 2>&1; then
        echo "  -> applying $rel"
        git -C "$SRC_ABS" apply "$patch"
        return 0
    fi
    echo "ERROR: patch does not apply to $SRC_ABS: $rel" >&2
    echo "  git apply --check failed; refresh the format-patch against this upstream rev." >&2
    return 1
}

apply_queue() {
    local dir="$1"
    local label="$2"
    [[ -d "$dir" ]] || return 0
    local -a patches=()
    mapfile -t patches < <(list_patches "$dir")
    if [[ ${#patches[@]} -eq 0 ]]; then
        return 0
    fi
    echo "Applying $TITLE patch queue ($label): ${#patches[@]} patch(es)"
    local p
    for p in "${patches[@]}"; do
        apply_one "$p" || return 1
    done
}

# Source trees are often plain checkouts; ensure git metadata exists for apply.
if [[ ! -d "$SRC_ABS/.git" ]]; then
    echo "WARNING: $SRC_ABS has no .git; initializing for patch apply" >&2
    git -C "$SRC_ABS" init -q
    git -C "$SRC_ABS" add -A
    git -C "$SRC_ABS" -c user.email=builder@localhost -c user.name=builder \
        commit -qm "artcraft-android: baseline before ABI patches" || true
fi

apply_queue "$PATCH_ROOT/common" "common" || exit 1

# Deduplicate ABIs while preserving order.
declare -A SEEN=()
for abi in "${BUILD_ABIS[@]}"; do
    [[ -n "${SEEN[$abi]:-}" ]] && continue
    SEEN[$abi]=1
    apply_queue "$PATCH_ROOT/$abi" "$abi" || exit 1
done
