#!/usr/bin/env bash
# Build standalone, Ventoy-free native USB partition images for Hermes Angel:
#   1. build/native-usb/angel-efi.img            (128 MB FAT32 UEFI + Secure Boot ESP)
#   2. build/native-usb/angel-live.ext4.img      (4352 MB ext4 ANGEL_LIVE root with 4 casper layers)
#   3. build/native-usb/angel-writable.ext4.img  (256 MB ext4 'writable' persistence; auto-grows online on first boot)
#
# Also updates build/Hermes-Angel-Live-x86_64.iso so both ISO & native USB stay in sync.
set -euo pipefail

OUT_DIR="/work/build/native-usb"
VERSIONS_FILE="${VERSIONS_FILE:-/work/versions.json}"
BASE_ISO="/work/cache/$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["ubuntu_iso"]["filename"])' "$VERSIONS_FILE")"
WORK="/tmp/native-usb-work"
LIVE_DIR="${WORK}/live-root"
REUSE_ISO=0
if [ "${1:-}" = "--reuse-iso" ]; then
  REUSE_ISO=1
fi

rm -rf "$WORK"
mkdir -p "$OUT_DIR" "$WORK" "$LIVE_DIR"

if [ "$REUSE_ISO" -eq 1 ] && [ -f /work/build/Hermes-Angel-Live-x86_64.iso ]; then
  echo "=== [1/4] Reusing freshly built Hermes Angel Live ISO (--reuse-iso) ==="
else
  echo "=== [1/4] Rebuilding updated Hermes Angel Live ISO (with HERMESANGEL native USB bridge + writable resize2fs) ==="
  bash /work/scripts/build-live-iso.sh
fi

echo "=== [2/4] Building 128 MB FAT32 UEFI + Secure Boot EFI System Partition (angel-efi.img) ==="
EFI_SRC="${WORK}/ubuntu-efi-orig.img"
EFI_IMG="${WORK}/angel-efi.img"
read -r EFI_START EFI_END < <(sgdisk -p "$BASE_ISO" | awk '$6=="EF00"{print $2, $3; exit}')
[ -n "${EFI_START:-}" ] && [ -n "${EFI_END:-}" ] || { echo "FATAL: Could not locate EF00 EFI partition in $BASE_ISO" >&2; exit 1; }
EFI_COUNT=$(( EFI_END - EFI_START + 1 ))
dd if="$BASE_ISO" bs=512 skip="$EFI_START" count="$EFI_COUNT" of="$EFI_SRC" status=none

truncate -s 128M "$EFI_IMG"
mkfs.fat -F 32 -n "ANGEL_EFI" "$EFI_IMG" >/dev/null

# Extract Microsoft-signed Ubuntu shimx64 (bootx64.efi), grubx64.efi, mmx64.efi
mkdir -p "${WORK}/efi-files"
mcopy -i "$EFI_SRC" ::/EFI/boot/bootx64.efi "${WORK}/efi-files/bootx64.efi"
mcopy -i "$EFI_SRC" ::/EFI/boot/grubx64.efi "${WORK}/efi-files/grubx64.efi"
mcopy -i "$EFI_SRC" ::/EFI/boot/mmx64.efi   "${WORK}/efi-files/mmx64.efi"

# Stage GRUB bootstrap config in BOTH /EFI/boot/grub.cfg and /EFI/ubuntu/grub.cfg
# so Ubuntu's signed grubx64.efi always locates ANGEL_LIVE regardless of fw_path.
cat > "${WORK}/efi-files/grub.cfg" <<'EOF'
search --no-floppy --label ANGEL_LIVE --set=root
set prefix=($root)/boot/grub
configfile ($root)/boot/grub/grub.cfg
EOF

mmd -i "$EFI_IMG" ::/EFI ::/EFI/BOOT ::/EFI/ubuntu
mcopy -i "$EFI_IMG" "${WORK}/efi-files/bootx64.efi" ::/EFI/BOOT/BOOTX64.EFI
mcopy -i "$EFI_IMG" "${WORK}/efi-files/grubx64.efi" ::/EFI/BOOT/grubx64.efi
mcopy -i "$EFI_IMG" "${WORK}/efi-files/mmx64.efi"   ::/EFI/BOOT/mmx64.efi
mcopy -i "$EFI_IMG" "${WORK}/efi-files/grub.cfg"    ::/EFI/BOOT/grub.cfg
mcopy -i "$EFI_IMG" "${WORK}/efi-files/grub.cfg"    ::/EFI/ubuntu/grub.cfg

echo "  Verified ANGEL_EFI contents:"
mdir -i "$EFI_IMG" -/ ::

echo "=== [3/4] Building 4352 MB ext4 ANGEL_LIVE partition image (angel-live.ext4.img) ==="
xorriso -osirrox on -indev /work/build/Hermes-Angel-Live-x86_64.iso \
  -extract /boot "${LIVE_DIR}/boot" \
  -extract /.disk "${LIVE_DIR}/.disk" \
  -extract /casper "${LIVE_DIR}/casper" \
  -extract /ubuntu "${LIVE_DIR}/ubuntu" >/dev/null 2>&1 || true

for req in "${LIVE_DIR}/casper/vmlinuz" "${LIVE_DIR}/casper/initrd" "${LIVE_DIR}/casper/minimal.standard.live.angel.squashfs"; do
  [ -s "$req" ] || { echo "FATAL: Missing extracted Rescue OS artifact: $req" >&2; exit 1; }
done

chmod -R u+w "$LIVE_DIR"

# Write native direct-boot GRUB config with explicit label search + font + clean dark menu
cat > "${LIVE_DIR}/boot/grub/grub.cfg" <<'EOF'
set timeout=5
set default=0

search --no-floppy --label ANGEL_LIVE --set=root
set prefix=($root)/boot/grub

if loadfont ($root)/boot/grub/fonts/unicode.pf2 ; then
    set gfxmode=auto
    insmod all_video
    terminal_output gfxterm
fi

set menu_color_normal=white/black
set menu_color_highlight=black/yellow

menuentry "Hermes Angel Rescue OS (Persistent)" {
	set gfxpayload=keep
	linux	/casper/vmlinuz layerfs-path=minimal.standard.live.angel.squashfs persistent username=ubuntu hostname=hermes-angel quiet splash ---
	initrd	/casper/initrd
}
menuentry "Hermes Angel Rescue OS (Safe Graphics - nomodeset)" {
	set gfxpayload=keep
	linux	/casper/vmlinuz layerfs-path=minimal.standard.live.angel.squashfs persistent username=ubuntu hostname=hermes-angel nomodeset ---
	initrd	/casper/initrd
}
menuentry "Hermes Angel Rescue OS (Copy to RAM - Unplug USB after boot)" {
	set gfxpayload=keep
	linux	/casper/vmlinuz layerfs-path=minimal.standard.live.angel.squashfs toram nopersistent username=ubuntu hostname=hermes-angel quiet splash ---
	initrd	/casper/initrd
}
menuentry "Hermes Angel Rescue OS (Ephemeral / No Persistence)" {
	set gfxpayload=keep
	linux	/casper/vmlinuz layerfs-path=minimal.standard.live.angel.squashfs nopersistent username=ubuntu hostname=hermes-angel quiet splash ---
	initrd	/casper/initrd
}
if [ "$grub_platform" = "efi" ]; then
menuentry "UEFI Firmware Settings" {
	fwsetup
}
fi
EOF

# Create 4352 MB journal-less read-only ext4 populated cleanly from LIVE_DIR (~150+ MiB more headroom!)
LIVE_IMG="${WORK}/angel-live.ext4.img"
truncate -s 4352M "$LIVE_IMG"
mkfs.ext4 -q -F -L "ANGEL_LIVE" -m 0 -O ^has_journal -N 4096 -d "$LIVE_DIR" "$LIVE_IMG"
set +e; e2fsck -fy "$LIVE_IMG"; rc=$?; set -e
[ "$rc" -lt 2 ] || { echo "FATAL: e2fsck reported serious errors on ANGEL_LIVE (rc=$rc)" >&2; exit 1; }

echo "=== [4/4] Building 256 MB ext4 'writable' persistence seed image (auto-expands online on boot) ==="
WRIT_IMG="${WORK}/angel-writable.ext4.img"
truncate -s 256M "$WRIT_IMG"
mkfs.ext4 -q -F -L "writable" -m 0 "$WRIT_IMG"
debugfs -w -R "mkdir upper" "$WRIT_IMG" >/dev/null
debugfs -w -R "mkdir work" "$WRIT_IMG" >/dev/null
set +e; e2fsck -fy "$WRIT_IMG"; rc=$?; set -e
[ "$rc" -lt 2 ] || { echo "FATAL: e2fsck reported serious errors on writable (rc=$rc)" >&2; exit 1; }

echo "=== Copying verified partition images to ${OUT_DIR} ==="
cp -f "$EFI_IMG"  "${OUT_DIR}/angel-efi.img"
cp -f "$LIVE_IMG" "${OUT_DIR}/angel-live.ext4.img"
cp -f "$WRIT_IMG" "${OUT_DIR}/angel-writable.ext4.img"

ls -lh "${OUT_DIR}"
rm -rf "$WORK"
echo "=== NATIVE NON-VENTOY PARTITION IMAGES READY! ==="
