#!/usr/bin/env bash
# Build every in-tree suite app (and optionally the launcher).
#
# Usage:
#   ./scripts/build_all_apps.sh
#   ./scripts/build_all_apps.sh --fifo
#   ./scripts/build_all_apps.sh --fifo --with-launcher
#   ANDROID_ABIS=x86_64 ./scripts/build_all_apps.sh --fifo --with-launcher
#
# Flags:
#   --fifo            Fail Individual, Finish Others: mark failures and continue
#   --with-launcher   After the app loop, build the launcher. With --fifo, the
#                     embedded catalog is filtered to apps that succeeded (or
#                     already had an APK) for this run.
#   -h, --help        Show this help
#
# Honors ANDROID_ABIS / APK_ABI_MODE the same way build.sh and build-launcher.sh do.

set -uo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

FIFO=0
WITH_LAUNCHER=0

usage() {
  sed -n '2,18p' "$0" | sed 's/^# \?//'
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --fifo)
      FIFO=1
      shift
      ;;
    --with-launcher)
      WITH_LAUNCHER=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

# In-tree apps buildable via ./build.sh -<id> (matches lib/catalog.sh).
APPS=(
  anicraft
  bimcraft
  cadcraft
  capsulecraft
  clothcraft
  coimanide
  deckcraft
  designcraft
  diagramcraft
  earthcraft
  effectcraft
  ferrite
  fieldcraft
  figcraft
  filmcraft
  gridcraft
  humanmotioncraft
  lightcraft
  mapcraft
  materialcraft
  notecraft
  paintcraft
  papercraft
  pcbcraft
  pdfcraft
  photocraft
  picassosuite
  pixelcraft
  prowave
  rustgis
  solidcraft
  soundcraft
  subcraft
  texturecraft
  tracedraw
  transit
  vectorcraft
  wordcraft
)

TOTAL="${#APPS[@]}"
CURRENT=0
SUCCEEDED=()
SKIPPED=()
FAILED=()
FAILED_RC=()

ABIS="${ANDROID_ABIS:-arm64-v8a}"
ABI_MODE="${APK_ABI_MODE:-universal}"
REPORT_DIR="$ROOT/logs"
REPORT_JSON="$REPORT_DIR/build-all-report.json"
mkdir -p "$REPORT_DIR" "$ROOT/output"

echo "Starting build of all $TOTAL apps..."
echo "  ANDROID_ABIS=$ABIS  APK_ABI_MODE=$ABI_MODE  fifo=$FIFO  with_launcher=$WITH_LAUNCHER"

for app in "${APPS[@]}"; do
  CURRENT=$((CURRENT + 1))
  echo ""
  echo "================================================================================"
  echo "[$CURRENT/$TOTAL] Building $app ($(date '+%Y-%m-%d %H:%M:%S'))"
  echo "================================================================================"

  # Skip when any ABI-tagged or legacy APK for this app is already present.
  if compgen -G "output/${app}-*.apk" > /dev/null; then
    echo "  -> output/${app}-*.apk already exists, skipping."
    SKIPPED+=("$app")
    continue
  fi

  set +e
  ANDROID_ABIS="$ABIS" APK_ABI_MODE="$ABI_MODE" bash build.sh -"$app"
  rc=$?
  set -e

  if [[ $rc -eq 0 ]]; then
    echo "  -> SUCCESS: $app built successfully!"
    SUCCEEDED+=("$app")
  else
    echo "  -> FAILED: $app build failed with exit code $rc!" >&2
    FAILED+=("$app")
    FAILED_RC+=("$rc")
    if [[ "$FIFO" -eq 0 ]]; then
      exit "$rc"
    fi
  fi
done

write_report() {
  REPORT_JSON="$REPORT_JSON" ABIS="$ABIS" ABI_MODE="$ABI_MODE" FIFO="$FIFO" \
  SUCCEEDED_CSV="${SUCCEEDED[*]-}" SKIPPED_CSV="${SKIPPED[*]-}" \
  FAILED_CSV="${FAILED[*]-}" FAILED_RC_CSV="${FAILED_RC[*]-}" \
  python3 <<'PY'
import json, os
from datetime import datetime, timezone

def split_csv(value):
    value = (value or "").strip()
    return value.split() if value else []

succeeded = split_csv(os.environ.get("SUCCEEDED_CSV"))
skipped = split_csv(os.environ.get("SKIPPED_CSV"))
failed = split_csv(os.environ.get("FAILED_CSV"))
failed_rc = split_csv(os.environ.get("FAILED_RC_CSV"))
out = os.environ["REPORT_JSON"]
report = {
    "updated_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "android_abis": os.environ.get("ABIS", ""),
    "apk_abi_mode": os.environ.get("ABI_MODE", ""),
    "fifo": os.environ.get("FIFO") == "1",
    "succeeded": succeeded,
    "skipped": skipped,
    "failed": [
        {"app": app, "exit_code": int(rc)}
        for app, rc in zip(failed, failed_rc)
    ],
    "catalog_apps": sorted(set(succeeded) | set(skipped)),
}
with open(out, "w", encoding="utf-8") as f:
    json.dump(report, f, indent=2)
    f.write("\n")
print(f"Wrote {out}")
PY
}

echo ""
echo "================================================================================"
if [[ "$FIFO" -eq 1 ]]; then
  write_report
  echo "SUCCEEDED (${#SUCCEEDED[@]}): ${SUCCEEDED[*]:-}"
  echo "SKIPPED   (${#SKIPPED[@]}): ${SKIPPED[*]:-}"
  echo "FAILED    (${#FAILED[@]}): ${FAILED[*]:-}"
else
  echo "ALL $TOTAL APKS BUILT SUCCESSFULLY!"
fi
echo "================================================================================"

filter_catalog_for_launcher() {
  local keep_json="$1"
  local catalog="$ROOT/launcher/apps/artcraft-launcher-android/app-catalog.json"
  local backup="$catalog.build-all.bak"
  cp "$catalog" "$backup"
  python3 - "$catalog" "$keep_json" <<'PY'
import json, sys
catalog_path, keep_path = sys.argv[1], sys.argv[2]
with open(keep_path, encoding="utf-8") as f:
    keep = set(json.load(f)["catalog_apps"])
with open(catalog_path, encoding="utf-8") as f:
    cat = json.load(f)
cat["official_apps"] = [a for a in cat.get("official_apps", []) if a.get("id") in keep]
cat["community_apps"] = [a for a in cat.get("community_apps", []) if a.get("id") in keep]
# Drop download-only community entries that were never part of this matrix.
with open(catalog_path, "w", encoding="utf-8") as f:
    json.dump(cat, f, indent=2)
    f.write("\n")
print(
    f"Filtered launcher catalog to {len(cat['official_apps']) + len(cat['community_apps'])} apps"
)
PY
  echo "$backup"
}

restore_catalog() {
  local backup="$1"
  local catalog="$ROOT/launcher/apps/artcraft-launcher-android/app-catalog.json"
  if [[ -f "$backup" ]]; then
    mv "$backup" "$catalog"
    echo "Restored app-catalog.json"
  fi
}

if [[ "$WITH_LAUNCHER" -eq 1 ]]; then
  echo ""
  echo "================================================================================"
  echo "Building launcher"
  echo "================================================================================"
  catalog_backup=""
  if [[ "$FIFO" -eq 1 ]]; then
    if [[ ! -f "$REPORT_JSON" ]]; then
      write_report
    fi
    if [[ ${#SUCCEEDED[@]} -eq 0 && ${#SKIPPED[@]} -eq 0 ]]; then
      echo "No successful apps to advertise; skipping launcher build." >&2
      exit 1
    fi
    catalog_backup="$(filter_catalog_for_launcher "$REPORT_JSON")"
  fi
  set +e
  ANDROID_ABIS="$ABIS" APK_ABI_MODE="$ABI_MODE" bash "$ROOT/build-launcher.sh"
  launcher_rc=$?
  set -e
  if [[ -n "$catalog_backup" ]]; then
    restore_catalog "$catalog_backup"
  fi
  if [[ $launcher_rc -ne 0 ]]; then
    echo "Launcher build failed with exit code $launcher_rc" >&2
    exit "$launcher_rc"
  fi
fi

if [[ "$FIFO" -eq 1 && ${#FAILED[@]} -gt 0 ]]; then
  exit 1
fi
exit 0
