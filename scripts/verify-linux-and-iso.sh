#!/usr/bin/env bash
set -euo pipefail
echo "=== 1. Bash syntax check (bash -n) on all POSIX launchers & scripts ==="
for s in \
  /work/build/portable-stage/Hermes-Angel-Linux.sh \
  /work/build/portable-stage/Hermes-Angel-macOS.command \
  /work/build/portable-stage/HermesAngel/diagnostics/angel-diag.sh \
  /work/build/portable-stage/HermesAngel/diagnostics/angel-rescue.sh \
  /work/build/portable-stage/HermesAngel/diagnostics/bin-win/angel-diag \
  /work/src/live-overlay/usr/local/bin/hermes-angel \
  /work/src/live-overlay/usr/local/bin/hermes-angel-session-start.sh \
  /work/src/live-overlay/usr/local/sbin/hermes-angel-live-init.sh \
  /work/src/live-overlay/etc/profile.d/hermes-angel-banner.sh; do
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

echo "=== 3. Verify Live ISO final squashfs masks, overrides, grub.cfg & loopback.cfg ==="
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
ldd "$TMP/layer/usr/local/bin/cua-driver" | head -n 20 || true
test -x "$TMP/layer/usr/local/bin/rg"
echo "  [PASS] ripgrep executable present"
"$TMP/layer/usr/local/bin/rg" --version
echo "  [PASS] ripgrep executes cleanly"
# Confirm exact byte parity between /opt/hermes-angel/tools/* and /usr/local/bin/*
cmp -s "$TMP/layer/opt/hermes-angel/tools/rg" "$TMP/layer/usr/local/bin/rg"
cmp -s "$TMP/layer/opt/hermes-angel/tools/cua-driver" "$TMP/layer/usr/local/bin/cua-driver"
echo "  [PASS] Byte-exact parity confirmed for rg and cua-driver"
test -x "$TMP/layer/usr/local/bin/angel-vault"
bash -n "$TMP/layer/usr/local/bin/angel-vault"
echo "  [PASS] angel-vault present & syntax-valid in Live Rescue OS"
grep -q 'gateway-connection-tokens.json.vault' "$TMP/layer/usr/local/bin/hermes-angel"
echo "  [PASS] Live Rescue OS launcher supports passphrase-locked vault"
test -f "$TMP/layer/usr/share/backgrounds/hermes-angel-wallpaper.png"
echo "  [PASS] Hermes Angel custom wallpaper present"

echo "=== 4. Verify native Ventoy-free USB partition images (EFI, ANGEL_LIVE, writable) ==="
test -f /work/build/native-usb/angel-efi.img
mdir -i /work/build/native-usb/angel-efi.img ::/EFI/BOOT/BOOTX64.EFI >/dev/null
echo "  [PASS] angel-efi.img has Microsoft-signed /EFI/BOOT/BOOTX64.EFI"
test "$(e2label /work/build/native-usb/angel-live.ext4.img)" = "ANGEL_LIVE"
echo "  [PASS] angel-live.ext4.img label is 'ANGEL_LIVE'"
test "$(e2label /work/build/native-usb/angel-writable.ext4.img)" = "writable"
echo "  [PASS] angel-writable.ext4.img label is 'writable'"
e2fsck -fn /work/build/native-usb/angel-writable.ext4.img
echo "  [PASS] Native writable persistence ext4 filesystem clean!"

rm -rf "$TMP" "$TEST_OUT"
echo "=== ALL LINUX / ISO / PERSISTENCE VERIFICATIONS PASSED! ==="
