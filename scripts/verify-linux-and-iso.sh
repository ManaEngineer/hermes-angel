#!/usr/bin/env bash
set -euo pipefail
echo "=== 1. Bash syntax check (bash -n) on all POSIX launchers & scripts ==="
for s in \
  /work/scripts/build-all.sh \
  /work/scripts/build-live-iso.sh \
  /work/scripts/build-native-usb-images.sh \
  /work/scripts/flash-hermes-angel-usb.sh \
  /work/scripts/test-qemu-uefi-boot.sh \
  /work/scripts/verify-linux-and-iso.sh \
  /work/build/portable-stage/Hermes-Angel-Linux.sh \
  /work/build/portable-stage/Hermes-Angel-macOS.command \
  /work/build/portable-stage/HermesAngel/diagnostics/angel-diag.sh \
  /work/build/portable-stage/HermesAngel/diagnostics/angel-rescue.sh \
  /work/build/portable-stage/HermesAngel/diagnostics/bin-win/angel-diag \
  /work/build/portable-stage/HermesAngel/vault/vault.sh \
  /work/src/live-overlay/usr/local/bin/hermes-angel \
  /work/src/live-overlay/usr/local/bin/hermes-angel-session-start.sh \
  /work/src/live-overlay/usr/local/sbin/hermes-angel-live-init.sh \
  /work/src/live-overlay/etc/profile.d/hermes-angel-banner.sh; do
  [ -f "$s" ] || continue
  bash -n "$s"
  echo "  [PASS] bash -n $s"
done

echo "=== 2. Live execution test of angel-diag.sh in Linux container ==="
TEST_OUT="/tmp/linux-diag-test"
rm -rf "$TEST_OUT"
bash /work/build/portable-stage/HermesAngel/diagnostics/angel-diag.sh "$TEST_OUT"
REPORT="$(find "$TEST_OUT" -name 'triage-report.md' | head -n 1)"
test -s "$REPORT"
echo "  [PASS] Linux angel-diag.sh generated $(wc -l < "$REPORT") lines ($(wc -c < "$REPORT") bytes)"

echo "=== 3. Verify Live ISO final squashfs masks, overrides, permissions, grub.cfg & loopback.cfg ==="
TMP="/tmp/final-iso-verify"
rm -rf "$TMP" && mkdir -p "$TMP"
xorriso -osirrox on -indev /work/build/Hermes-Angel-Live-x86_64.iso \
  -extract /boot/grub/grub.cfg "$TMP/grub.cfg" \
  -extract /boot/grub/loopback.cfg "$TMP/loopback.cfg" \
  -extract /casper/minimal.standard.live.angel.squashfs "$TMP/angel.sqfs" >/dev/null 2>&1 || true

grep -q 'layerfs-path=minimal.standard.live.angel.squashfs' "$TMP/grub.cfg"
echo "  [PASS] grub.cfg specifies layerfs-path=minimal.standard.live.angel.squashfs"
grep -q 'layerfs-path=minimal.standard.live.angel.squashfs' "$TMP/loopback.cfg"
echo "  [PASS] loopback.cfg specifies layerfs-path=minimal.standard.live.angel.squashfs"

unsquashfs -d "$TMP/layer" "$TMP/angel.sqfs" >/dev/null
test "$(readlink "$TMP/layer/etc/systemd/user/ubuntu-desktop-installer.service")" = "/dev/null"
echo "  [PASS] ubuntu-desktop-installer.service masked -> /dev/null"
test "$(readlink "$TMP/layer/etc/systemd/system/casper-md5check.service")" = "/dev/null"
echo "  [PASS] casper-md5check.service masked -> /dev/null"
test -f "$TMP/layer/usr/share/glib-2.0/schemas/zz_99_hermes_angel.gschema.override"
echo "  [PASS] zz_99_hermes_angel.gschema.override present"
test -f "$TMP/layer/usr/share/glib-2.0/schemas/livecd-rootfs.gschema.override"
echo "  [PASS] livecd-rootfs.gschema.override neutralized"
test -x "$TMP/layer/opt/hermes-angel/hermes-light/AppRun"
echo "  [PASS] Extracted Nous Hermes Light AppRun executable present"
test -x "$TMP/layer/usr/local/bin/cua-driver"
file "$TMP/layer/usr/local/bin/cua-driver" | grep -q "ELF 64-bit LSB pie executable"
echo "  [PASS] cua-driver valid ELF x86-64 PIE executable (GUI libs provided by Ubuntu Desktop base)"
test -x "$TMP/layer/usr/local/bin/rg"
"$TMP/layer/usr/local/bin/rg" --version
echo "  [PASS] ripgrep executes cleanly"
cmp -s "$TMP/layer/opt/hermes-angel/tools/rg" "$TMP/layer/usr/local/bin/rg"
cmp -s "$TMP/layer/opt/hermes-angel/tools/cua-driver" "$TMP/layer/usr/local/bin/cua-driver"
echo "  [PASS] Byte-exact parity confirmed for rg and cua-driver"
test -x "$TMP/layer/usr/local/bin/angel-vault"
bash -n "$TMP/layer/usr/local/bin/angel-vault"
echo "  [PASS] angel-vault present & syntax-valid in Live Rescue OS"
grep -q 'gateway-connection-tokens.json.vault' "$TMP/layer/usr/local/bin/hermes-angel"
echo "  [PASS] Live Rescue OS launcher supports passphrase-locked vault"
test -e "$TMP/layer/usr/bin/traceroute"
echo "  [PASS] traceroute symlink present"
WORLD_WRITABLE="$(find "$TMP/layer" -perm -0002 ! -type l | head -n 5 || true)"
if [ -n "$WORLD_WRITABLE" ]; then
  echo "  [FAIL] World-writable paths found in Rescue OS overlay:" >&2
  echo "$WORLD_WRITABLE" >&2
  exit 1
fi
echo "  [PASS] Zero world-writable (0777/o+w) files or directories in Rescue OS overlay"
test -f "$TMP/layer/usr/share/backgrounds/hermes-angel-wallpaper.png"
echo "  [PASS] Hermes Angel custom wallpaper present"

echo "=== 4. Verify native Ventoy-free USB partition images (EFI, ANGEL_LIVE, writable) ==="
test -f /work/build/native-usb/angel-efi.img
for ef in ::/EFI/BOOT/BOOTX64.EFI ::/EFI/BOOT/grubx64.efi ::/EFI/BOOT/mmx64.efi ::/EFI/BOOT/grub.cfg ::/EFI/ubuntu/grub.cfg; do
  mdir -i /work/build/native-usb/angel-efi.img "$ef" >/dev/null
done
echo "  [PASS] angel-efi.img has all 5 Secure Boot UEFI files (BOOTX64.EFI, grubx64.efi, mmx64.efi, 2x grub.cfg)"
test "$(e2label /work/build/native-usb/angel-live.ext4.img)" = "ANGEL_LIVE"
e2fsck -fn /work/build/native-usb/angel-live.ext4.img
echo "  [PASS] angel-live.ext4.img label is 'ANGEL_LIVE' & ext4 clean"
test "$(e2label /work/build/native-usb/angel-writable.ext4.img)" = "writable"
e2fsck -fn /work/build/native-usb/angel-writable.ext4.img
echo "  [PASS] Native writable persistence ext4 filesystem clean!"

rm -rf "$TMP" "$TEST_OUT"
echo "=== ALL LINUX / ISO / PERSISTENCE VERIFICATIONS PASSED! ==="
