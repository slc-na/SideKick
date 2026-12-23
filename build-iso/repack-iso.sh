#!/bin/bash
# Repack an official Clonezilla Live ISO with local Clonezilla source modifications.
# Runs inside the builder container (or natively on Debian/Ubuntu Linux as root).

set -euo pipefail

BASE_ISO="${BASE_ISO:-}"
OUT_ISO="${OUT_ISO:-/out/sidekick.iso}"
SRC_DIR="${SRC_DIR:-/src}"
OVERLAY_DIR="${OVERLAY_DIR:-/overlay}"
COMPRESSION="${COMPRESSION:-xz}"
EXPORT_SQUASHFS="${EXPORT_SQUASHFS:-no}"
VOLID="${VOLID:-SIDEKICK}"
BRAND_NAME="${BRAND_NAME:-SideKick}"
SKIP_SYNTAX_CHECK="${SKIP_SYNTAX_CHECK:-no}"

log() {
  echo "[sidekick-iso] $*"
}

die() {
  echo "[sidekick-iso] ERROR: $*" >&2
  exit 1
}

[ -n "$BASE_ISO" ] || die "BASE_ISO is required."
[ -f "$BASE_ISO" ] || die "Base ISO not found: $BASE_ISO"
[ -d "$SRC_DIR" ] || die "Source directory not found: $SRC_DIR"
[ -f "$SRC_DIR/Makefile" ] || die "Makefile not found in $SRC_DIR"

WORKDIR="$(mktemp -d /tmp/sidekick-iso.XXXXXX)"
cleanup() {
  rm -rf "$WORKDIR"
}
trap cleanup EXIT

log "Base ISO     : $BASE_ISO"
log "Output ISO   : $OUT_ISO"
log "Compression  : $COMPRESSION"
log "Export sqfs  : $EXPORT_SQUASHFS"
[ -n "$VOLID" ] && log "Volume label : $VOLID"

# 1. Copy repo into container-local Linux FS and normalize CRLF -> LF on text scripts
log "1/7 Preparing source tree (stripping CRLF on text files)..."
mkdir -p "$WORKDIR/src"
rsync -a \
  --exclude='.git' \
  --exclude='build-iso' \
  --exclude='*.iso' \
  --exclude='*.squashfs' \
  "$SRC_DIR/" "$WORKDIR/src/"

# Strip CRLF -> LF on all non-NUL text/script files (uses perl so scripts
# containing literal control bytes like ASCII BEL 0x07 in ocs-live-boot-menu
# are still normalized, while real binaries containing NUL bytes are skipped).
find "$WORKDIR/src/sbin" \
     "$WORKDIR/src/bin" \
     "$WORKDIR/src/scripts" \
     "$WORKDIR/src/conf" \
     "$WORKDIR/src/setup/files/ocs" \
     "$WORKDIR/src/samples" \
     -type f -exec perl -0777 -i -pe 's/\r\n/\n/g if index($_, "\0") == -1' {} +
perl -0777 -i -pe 's/\r\n/\n/g if index($_, "\0") == -1' "$WORKDIR/src/Makefile"

# 2. Optional bash syntax check so typos fail fast before repacking squashfs
if [ "$SKIP_SYNTAX_CHECK" != "yes" ]; then
  log "2/7 Checking Bash syntax on scripts..."
  syntax_fail=0
  for f in \
    "$WORKDIR/src"/sbin/* \
    "$WORKDIR/src"/bin/* \
    "$WORKDIR/src"/scripts/sbin/* \
    "$WORKDIR/src"/setup/files/ocs/ocs-live.d/* \
    "$WORKDIR/src"/setup/files/ocs/live-hook/start-ocs-live \
    "$WORKDIR/src"/setup/files/ocs/live-hook/stop-ocs-live; do
    [ -f "$f" ] || continue
    if head -n 1 "$f" | grep -qE '^#!.*bash'; then
      if ! bash -n "$f"; then
        echo "[sidekick-iso] Syntax error in: ${f#$WORKDIR/src/}" >&2
        syntax_fail=1
      fi
    fi
  done
  [ "$syntax_fail" -eq 0 ] || die "Bash syntax check failed. Fix the errors above (or pass SKIP_SYNTAX_CHECK=yes)."
else
  log "2/7 Skipping Bash syntax check."
fi

# 3. Scan ISO file list once, then locate and extract filesystem.squashfs
log "3/7 Scanning base ISO and extracting filesystem.squashfs..."
xorriso -indev "$BASE_ISO" -find / 2>/dev/null | sed -e "s|^'||; s|'$||" > "$WORKDIR/iso-files.list"
iso_has_file() {
  grep -Fxq "$1" "$WORKDIR/iso-files.list"
}

SQUASH_ISO_PATH=""
for candidate in /live/filesystem.squashfs /casper/filesystem.squashfs; do
  if iso_has_file "$candidate"; then
    SQUASH_ISO_PATH="$candidate"
    break
  fi
done
[ -n "$SQUASH_ISO_PATH" ] || die "Could not find /live/filesystem.squashfs or /casper/filesystem.squashfs in $BASE_ISO"
log "Found squashfs at: $SQUASH_ISO_PATH"

xorriso -osirrox on -indev "$BASE_ISO" -extract "$SQUASH_ISO_PATH" "$WORKDIR/filesystem.squashfs"

# 4. Unpack squashfs (supports both privileged/Docker and rootless Podman)
log "4/7 Unpacking filesystem.squashfs..."
PSEUDO_DEV_FILE="$WORKDIR/dev-nodes.pf"
CAN_MKNOD="no"
if mknod "$WORKDIR/test-null" c 1 3 2>/dev/null; then
  rm -f "$WORKDIR/test-null"
  CAN_MKNOD="yes"
fi

if [ "$CAN_MKNOD" = "yes" ]; then
  unsquashfs -d "$WORKDIR/squashfs-root" "$WORKDIR/filesystem.squashfs"
else
  log "mknod unavailable (rootless container); recording device nodes for mksquashfs -pf..."
  # Convert c/b device entries from unsquashfs -lln into mksquashfs pseudo-file syntax
  unsquashfs -lln "$WORKDIR/filesystem.squashfs" | perl -ne '
    if (/^([cb])([rwxstST-]{9})\s+(\d+)\/(\d+)\s+(\d+),\s*(\d+)\s+\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}\s+squashfs-root(\/.*)$/) {
      my ($type, $perm, $uid, $gid, $maj, $min, $path) = ($1, $2, $3, $4, $5, $6, $7);
      my @c = split //, $perm;
      my $m = 0;
      $m |= 0400 if $c[0] eq "r"; $m |= 0200 if $c[1] eq "w";
      $m |= 0100 if $c[2] =~ /[xs]/; $m |= 04000 if $c[2] =~ /[sS]/;
      $m |= 0040 if $c[3] eq "r"; $m |= 0020 if $c[4] eq "w";
      $m |= 0010 if $c[5] =~ /[xs]/; $m |= 02000 if $c[5] =~ /[sS]/;
      $m |= 0004 if $c[6] eq "r"; $m |= 0002 if $c[7] eq "w";
      $m |= 0001 if $c[8] =~ /[xt]/; $m |= 01000 if $c[8] =~ /[tT]/;
      printf "%s %s %04o %s %s %s %s\n", $path, $type, $m, $uid, $gid, $maj, $min;
    }
  ' > "$PSEUDO_DEV_FILE"
  unsquashfs -ignore-errors -d "$WORKDIR/squashfs-root" "$WORKDIR/filesystem.squashfs" || true
  [ -d "$WORKDIR/squashfs-root/usr" ] || die "unsquashfs failed to extract root filesystem."
fi

# 5. Install modified Clonezilla files into squashfs-root
log "5/7 Installing Clonezilla scripts and live-boot hooks into squashfs-root..."
(
  cd "$WORKDIR/src"
  make all
  make DESTDIR="$WORKDIR/squashfs-root" install
)

# Also sync live-boot runtime files installed by ocs-live-hook during official live-build
SQROOT="$WORKDIR/squashfs-root"
if [ -d "$WORKDIR/src/setup/files/ocs/ocs-live.d" ]; then
  mkdir -p "$SQROOT/etc/ocs/ocs-live.d"
  cp -af "$WORKDIR/src/setup/files/ocs/ocs-live.d/"* "$SQROOT/etc/ocs/ocs-live.d/"
  chmod 755 "$SQROOT/etc/ocs/ocs-live.d/"*
fi

for hook_bin in start-ocs-live stop-ocs-live; do
  if [ -f "$WORKDIR/src/setup/files/ocs/live-hook/$hook_bin" ]; then
    mkdir -p "$SQROOT/etc/ocs"
    cp -af "$WORKDIR/src/setup/files/ocs/live-hook/$hook_bin" "$SQROOT/etc/ocs/$hook_bin"
    chmod 755 "$SQROOT/etc/ocs/$hook_bin"
  fi
done

if [ -f "$WORKDIR/src/setup/files/ocs/live-hook/systemd/ocs-live/start-ocs-live.service" ] && \
   [ -d "$SQROOT/usr/lib/systemd/system" ]; then
  cp -af "$WORKDIR/src/setup/files/ocs/live-hook/systemd/ocs-live/start-ocs-live.service" \
         "$SQROOT/usr/lib/systemd/system/start-ocs-live.service"
  chmod 644 "$SQROOT/usr/lib/systemd/system/start-ocs-live.service"
fi

if [ -f "$WORKDIR/src/setup/files/ocs/live-hook/systemd/ocs-live/tty-autologin-override.conf" ]; then
  for i in 1 2 3 4 5 6; do
    if [ -d "$SQROOT/etc/systemd/system/getty@tty${i}.service.d" ]; then
      cp -af "$WORKDIR/src/setup/files/ocs/live-hook/systemd/ocs-live/tty-autologin-override.conf" \
             "$SQROOT/etc/systemd/system/getty@tty${i}.service.d/override.conf"
      chmod 644 "$SQROOT/etc/systemd/system/getty@tty${i}.service.d/override.conf"
    fi
  done
fi

if [ -f "$WORKDIR/src/setup/files/ocs/live-hook/systemd/ocs-live/serial-console-autologin.conf" ]; then
  for tty_prefix in ttyS ttyAMA; do
    for i in 0 1 2 3; do
      if [ -d "$SQROOT/etc/systemd/system/serial-getty@${tty_prefix}${i}.service.d" ]; then
        cp -af "$WORKDIR/src/setup/files/ocs/live-hook/systemd/ocs-live/serial-console-autologin.conf" \
               "$SQROOT/etc/systemd/system/serial-getty@${tty_prefix}${i}.service.d/autologin.conf"
        chmod 644 "$SQROOT/etc/systemd/system/serial-getty@${tty_prefix}${i}.service.d/autologin.conf"
      fi
    done
  done
fi

if [ -f "$WORKDIR/src/setup/files/ocs/live-hook/udev/99-ocs-sorted-disks.rules" ] && \
   [ -d "$SQROOT/etc/udev/rules.d" ]; then
  cp -af "$WORKDIR/src/setup/files/ocs/live-hook/udev/99-ocs-sorted-disks.rules" \
         "$SQROOT/etc/udev/rules.d/99-ocs-sorted-disks.rules"
  chmod 644 "$SQROOT/etc/udev/rules.d/99-ocs-sorted-disks.rules"
fi

# Ensure executable bits & root ownership on scripts copied from Windows
for f in "$WORKDIR/src"/sbin/*; do
  bn="$(basename "$f")"
  [ -e "$SQROOT/usr/sbin/$bn" ] && [ ! -L "$SQROOT/usr/sbin/$bn" ] && chmod 755 "$SQROOT/usr/sbin/$bn"
done
for f in "$WORKDIR/src"/bin/*; do
  bn="$(basename "$f")"
  [ -e "$SQROOT/usr/bin/$bn" ] && [ ! -L "$SQROOT/usr/bin/$bn" ] && chmod 755 "$SQROOT/usr/bin/$bn"
done
for f in "$WORKDIR/src"/scripts/sbin/*; do
  bn="$(basename "$f")"
  [ -e "$SQROOT/usr/share/drbl/sbin/$bn" ] && chmod 755 "$SQROOT/usr/share/drbl/sbin/$bn"
done

chown -R 0:0 \
  "$SQROOT/usr/sbin" \
  "$SQROOT/usr/bin" \
  "$SQROOT/usr/share/drbl" \
  "$SQROOT/usr/share/clonezilla" \
  "$SQROOT/etc/drbl" \
  "$SQROOT/etc/ocs" 2>/dev/null || true

# Rebrand DRBL language & keyboard chooser TUI screens inside squashfs-root
for drbl_ui in "$SQROOT/usr/sbin/drbl-langchooser" "$SQROOT/usr/sbin/drbl-kbdchooser"; do
  if [ -f "$drbl_ui" ]; then
    BRAND="$BRAND_NAME" perl -pi -e '
      s|--backtitle\s+"[^"]*"|--backtitle "$ENV{BRAND}"|g;
      s|NCHC Free Software Labs, Taiwan|$ENV{BRAND}|g;
      s|Free Software Labs, NCHC, Taiwan|$ENV{BRAND}|g;
      s|Clonezilla [Ll]ive|$ENV{BRAND}|g;
      s|Clonezilla|$ENV{BRAND}|g;
    ' "$drbl_ui"
  fi
done

# 6. Repack filesystem.squashfs
log "6/7 Repacking filesystem.squashfs (compression: $COMPRESSION)..."
MKSQFS_ARGS=(-noappend)
case "$COMPRESSION" in
  xz)   MKSQFS_ARGS+=(-comp xz -b 1048576) ;;
  zstd) MKSQFS_ARGS+=(-comp zstd -Xcompression-level 3 -b 1048576) ;;
  gzip) MKSQFS_ARGS+=(-comp gzip -b 1048576) ;;
  *)    die "Unsupported COMPRESSION: $COMPRESSION (use xz, zstd, or gzip)" ;;
esac

if [ -s "$PSEUDO_DEV_FILE" ]; then
  MKSQFS_ARGS+=(-pf "$PSEUDO_DEV_FILE")
fi

mksquashfs "$SQROOT" "$WORKDIR/filesystem.squashfs.new" "${MKSQFS_ARGS[@]}"

OUT_DIR="$(dirname "$OUT_ISO")"
mkdir -p "$OUT_DIR"

if [ "$EXPORT_SQUASHFS" = "yes" ]; then
  log "Exporting standalone filesystem.squashfs to $OUT_DIR/filesystem.squashfs..."
  cp -f "$WORKDIR/filesystem.squashfs.new" "$OUT_DIR/filesystem.squashfs"
fi

# 7. Rebuild hybrid BIOS + UEFI ISO using xorriso replay
log "7/7 Building hybrid BIOS + UEFI ISO via xorriso..."
XORRISO_EXTRA=()
UPDATED_FILES=("${SQUASH_ISO_PATH#/}:$WORKDIR/filesystem.squashfs.new")

# Replace squashfs in ISO
XORRISO_EXTRA+=(-rm "$SQUASH_ISO_PATH" -- -map "$WORKDIR/filesystem.squashfs.new" "$SQUASH_ISO_PATH")

# Auto-rebrand base ISO bootloader configs (unless user overrides them in iso-overlay/)
mkdir -p "$WORKDIR/bootcfg"
for bootcfg in /boot/grub/grub.cfg /syslinux/syslinux.cfg /syslinux/isolinux.cfg /isolinux/isolinux.cfg; do
  rel_boot="${bootcfg#/}"
  # Skip if user supplied an explicit custom file in iso-overlay/
  if [ -d "$OVERLAY_DIR" ] && [ -f "$OVERLAY_DIR/$rel_boot" ]; then
    continue
  fi
  if iso_has_file "$bootcfg"; then
    mkdir -p "$WORKDIR/bootcfg/$(dirname "$rel_boot")"
    xorriso -osirrox on -indev "$BASE_ISO" -extract "$bootcfg" "$WORKDIR/bootcfg/$rel_boot" >/dev/null 2>&1
    case "$bootcfg" in
      */grub.cfg)
        BRAND="$BRAND_NAME" perl -pi -e '
          if (/^(\s*(?:menuentry|submenu)\b[^"'\''\n]*(["'\'']))([^"'\'']+)(\2.*)$/) {
            my ($pre, $q, $title, $post) = ($1, $2, $3, $4);
            $title =~ s/Clonezilla [Ll]ive/$ENV{BRAND}/g;
            $title =~ s/Clonezilla/$ENV{BRAND}/g;
            $_ = $pre . $title . $post . "\n";
          }
        ' "$WORKDIR/bootcfg/$rel_boot"
        ;;
      *syslinux.cfg|*isolinux.cfg)
        BRAND="$BRAND_NAME" perl -pi -e '
          if (/^(\s*MENU TITLE\s+).*$/) {
            $_ = $1 . $ENV{BRAND} . "\n";
          } elsif (/^\s*(MENU LABEL|MENU BEGIN)\s+/) {
            s/Clonezilla [Ll]ive/$ENV{BRAND}/g;
            s/Clonezilla/$ENV{BRAND}/g;
          } elsif (/^\s*say\s+/) {
            s/Clonezilla, the OpenSource Clone System\./$ENV{BRAND} (based on Clonezilla)./g;
            s/NCHC Free Software Labs, Taiwan\./$ENV{BRAND}/g;
            s/clonezilla\.org[^\r\n]*/$ENV{BRAND}/g;
          } elsif (/^\s*TEXT HELP\b/ .. /^\s*ENDTEXT\b/) {
            s/Clonezilla [Ll]ive/$ENV{BRAND}/g;
            s/Disclaimer:\s*Clonezilla/Disclaimer: $ENV{BRAND}/g;
          }
        ' "$WORKDIR/bootcfg/$rel_boot"
        ;;
    esac
    log "Rebranded bootloader menu: $bootcfg -> $BRAND_NAME"
    XORRISO_EXTRA+=(-rm "$bootcfg" -- -map "$WORKDIR/bootcfg/$rel_boot" "$bootcfg")
    UPDATED_FILES+=("$rel_boot:$WORKDIR/bootcfg/$rel_boot")
  fi
done

# Apply optional ISO root overlay files (e.g. boot/grub/grub.cfg, syslinux/syslinux.cfg)
if [ -d "$OVERLAY_DIR" ]; then
  mkdir -p "$WORKDIR/overlay"
  while IFS= read -r -d '' src_ov; do
    rel="${src_ov#$OVERLAY_DIR/}"
    case "$(basename "$rel")" in
      .gitkeep|.DS_Store|Thumbs.db) continue ;;
    esac
    mkdir -p "$WORKDIR/overlay/$(dirname "$rel")"
    cp -f "$src_ov" "$WORKDIR/overlay/$rel"
    dos2unix -q "$WORKDIR/overlay/$rel" 2>/dev/null || true
    iso_target="/$rel"
    log "Adding ISO overlay file: $iso_target"
    if iso_has_file "$iso_target"; then
      XORRISO_EXTRA+=(-rm "$iso_target" --)
    fi
    XORRISO_EXTRA+=(-map "$WORKDIR/overlay/$rel" "$iso_target")
    UPDATED_FILES+=("$rel:$WORKDIR/overlay/$rel")
  done < <(find "$OVERLAY_DIR" -type f -print0)
fi

# Update checksum manifests (b3sum.txt / md5sum.txt / sha256sum.txt) if present in base ISO
for sumspec in "b3sum.txt:b3sum" "md5sum.txt:md5sum" "sha256sum.txt:sha256sum"; do
  sumfile="${sumspec%%:*}"
  sumtool="${sumspec##*:}"
  if command -v "$sumtool" >/dev/null 2>&1 && iso_has_file "/$sumfile"; then
    log "Updating /$sumfile checksum manifest..."
    xorriso -osirrox on -indev "$BASE_ISO" -extract "/$sumfile" "$WORKDIR/$sumfile" >/dev/null 2>&1
    for entry in "${UPDATED_FILES[@]}"; do
      relpath="${entry%%:*}"
      localfile="${entry#*:}"
      newhash="$("$sumtool" "$localfile" | awk '{print $1}')"
      RELPATH="$relpath" NEWHASH="$newhash" perl -pi -e '
        my $r = quotemeta($ENV{RELPATH});
        s|^[0-9a-fA-F]+(\s+\.?/?$r\s*)$|$ENV{NEWHASH}$1|;
      ' "$WORKDIR/$sumfile"
    done
    XORRISO_EXTRA+=(-rm "/$sumfile" -- -map "$WORKDIR/$sumfile" "/$sumfile")
  fi
done

if [ -n "$VOLID" ]; then
  XORRISO_EXTRA+=(-volid "$VOLID")
fi

# Build the ISO on fast container-local Linux storage first, then copy out
LOCAL_ISO="$WORKDIR/output.iso"
rm -f "$LOCAL_ISO"

xorriso \
  -indev "$BASE_ISO" \
  -outdev "$LOCAL_ISO" \
  -boot_image any replay \
  -compliance no_emul_toc \
  "${XORRISO_EXTRA[@]}" \
  -commit

TMP_OUT_ISO="$OUT_DIR/.tmp-$(basename "$OUT_ISO")"
rm -f "$TMP_OUT_ISO"
log "Copying built ISO to $OUT_ISO..."
cp -f "$LOCAL_ISO" "$TMP_OUT_ISO"
mv -f "$TMP_OUT_ISO" "$OUT_ISO"
log "SUCCESS! ISO ready at: $OUT_ISO ($(du -h "$OUT_ISO" | awk '{print $1}'))"
