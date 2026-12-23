#!/bin/bash
# Wrapper to build SideKick Live ISO from Git Bash, WSL, or Linux.
# Usage:
#   ./build-iso/build.sh [BASE_ISO] [OUT_ISO]
# Env vars:
#   COMPRESSION=xz|zstd|gzip   (default: xz; use zstd for fast dev builds)
#   EXPORT_SQUASHFS=yes|no     (default: no)
#   VOLID="SideKick"           (optional ISO volume label)
#   BRAND_NAME="SideKick"      (optional UI/boot menu brand name)
#   ENGINE=auto|docker|podman  (default: auto)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
BASE_DIR="$SCRIPT_DIR/base"
OUT_DIR="$SCRIPT_DIR/out"
OVERLAY_DIR="$SCRIPT_DIR/iso-overlay"
IMAGE_NAME="sidekick-iso-builder:latest"

COMPRESSION="${COMPRESSION:-xz}"
EXPORT_SQUASHFS="${EXPORT_SQUASHFS:-no}"
VOLID="${VOLID:-SIDEKICK}"
BRAND_NAME="${BRAND_NAME:-SideKick}"
ENGINE="${ENGINE:-auto}"
SKIP_SYNTAX_CHECK="${SKIP_SYNTAX_CHECK:-no}"

mkdir -p "$BASE_DIR" "$OUT_DIR" "$OVERLAY_DIR"

# Detect Docker / Podman
check_engine() {
  command -v "$1" >/dev/null 2>&1 && "$1" info >/dev/null 2>&1
}

if [ "$ENGINE" = "auto" ]; then
  if check_engine docker; then
    ENGINE="docker"
  elif check_engine podman; then
    ENGINE="podman"
  else
    echo "[ERROR] Neither Docker nor Podman is currently running!" >&2
    echo "Start Docker Desktop or run 'podman machine start' first." >&2
    exit 1
  fi
fi

BASE_ISO="${1:-}"
if [ -z "$BASE_ISO" ]; then
  shopt -s nullglob
  isos=("$BASE_DIR"/*.iso)
  shopt -u nullglob
  if [ "${#isos[@]}" -eq 0 ]; then
    echo "[ERROR] No .iso file found in $BASE_DIR" >&2
    echo "Place 1 official Clonezilla Live ISO in $BASE_DIR or run:" >&2
    echo "  ./build-iso/build.sh /path/to/clonezilla-live-xxx.iso" >&2
    exit 1
  elif [ "${#isos[@]}" -gt 1 ]; then
    echo "[ERROR] Multiple .iso files found in $BASE_DIR. Pass the ISO path as the first argument." >&2
    exit 1
  fi
  BASE_ISO="${isos[0]}"
fi

[ -f "$BASE_ISO" ] || { echo "[ERROR] File not found: $BASE_ISO" >&2; exit 1; }

OUT_ISO="${2:-$OUT_DIR/sidekick-$(date +%Y%m%d-%H%M).iso}"
BASE_ISO_DIR="$(cd "$(dirname "$BASE_ISO")" && pwd)"
BASE_ISO_NAME="$(basename "$BASE_ISO")"
OUT_ISO_DIR="$(mkdir -p "$(dirname "$OUT_ISO")" && cd "$(dirname "$OUT_ISO")" && pwd)"
OUT_ISO_NAME="$(basename "$OUT_ISO")"

# Prevent Git Bash MSYS path conversion for container paths (/src, /base, /out)
export MSYS_NO_PATHCONV=1
export MSYS2_ARG_CONV_EXCL="*"

to_host_path() {
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -w "$1"
  else
    echo "$1"
  fi
}

echo "[build.sh] Engine      : $ENGINE"
echo "[build.sh] Base ISO    : $BASE_ISO"
echo "[build.sh] Output ISO  : $OUT_ISO_DIR/$OUT_ISO_NAME"
echo "[build.sh] Compression : $COMPRESSION"

"$ENGINE" build -t "$IMAGE_NAME" "$(to_host_path "$SCRIPT_DIR")"

"$ENGINE" run --rm \
  -v "$(to_host_path "$REPO_ROOT"):/src:ro" \
  -v "$(to_host_path "$BASE_ISO_DIR"):/base:ro" \
  -v "$(to_host_path "$OUT_ISO_DIR"):/out" \
  -v "$(to_host_path "$OVERLAY_DIR"):/overlay:ro" \
  -e "BASE_ISO=/base/$BASE_ISO_NAME" \
  -e "OUT_ISO=/out/$OUT_ISO_NAME" \
  -e "COMPRESSION=$COMPRESSION" \
  -e "EXPORT_SQUASHFS=$EXPORT_SQUASHFS" \
  -e "VOLID=$VOLID" \
  -e "BRAND_NAME=$BRAND_NAME" \
  -e "SKIP_SYNTAX_CHECK=$SKIP_SYNTAX_CHECK" \
  "$IMAGE_NAME"
