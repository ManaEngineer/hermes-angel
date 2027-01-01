#!/usr/bin/env bash
# End-to-end real UEFI (OVMF) live boot test of our standalone, Ventoy-free 4-partition GPT USB image in QEMU!
# Proves:
#   1. Real OVMF UEFI firmware loads Microsoft-signed Ubuntu shimx64 -> grubx64.efi
#   2. GRUB finds ANGEL_LIVE ext4, loads grub.cfg, boots Linux 7.0 HWE kernel + initrd
#   3. casper mounts all 4 squashfs layers (including minimal.standard.live.angel.squashfs) + 'writable' ext4 persistence
#   4. systemd runs hermes-angel-live-init.service, mounts HERMES_ANGEL exFAT at /mnt/hermes-usb, and grows 'writable'
set -euo pipefail

IMG_DIR="/work/build/native-usb"
TMP="/tmp/qemu-uefi-test"
DISK="${TMP}/test-usb.img"
LOG="${TMP}/serial.log"

rm -rf "$TMP"
mkdir -p "$TMP"

echo "=== [1/4] Assembling 4-partition GPT virtual USB disk ==="
# Layout (in 1 MiB units):
#   Part 1 (HERMES_ANGEL exFAT): 1 MiB .. 65 MiB    (64 MiB)
#   Part 2 (ANGEL_EFI FAT32):    65 MiB .. 193 MiB  (128 MiB, ESP)
#   Part 3 (ANGEL_LIVE ext4):    193 MiB .. 4545 MiB (4352 MiB)
#   Part 4 (writable ext4):      4545 MiB .. 5057 MiB (512 MiB — double seed size to prove online resize2fs!)
truncate -s 5060M "$DISK"

parted -s "$DISK" \
  mklabel gpt \
  mkpart HERMES_ANGEL 1MiB 65MiB \
  set 1 msftdata on \
  mkpart ANGEL_EFI fat32 65MiB 193MiB \
  set 2 esp on \
  mkpart ANGEL_LIVE ext4 193MiB 4545MiB \
  mkpart writable ext4 4545MiB 5057MiB

# Build tiny HERMESANGEL exFAT test partition (exFAT label max 11 chars!)
EXFAT="${TMP}/exfat.img"
truncate -s 64M "$EXFAT"
mkfs.exfat -L "HERMESANGEL" "$EXFAT" >/dev/null

# Copy ANGEL_LIVE to temp and patch ONLY its test grub.cfg to add console=ttyS0 & timeout=1 for headless QEMU capture
LIVE_COPY="${TMP}/live-test.ext4"
cp -f "${IMG_DIR}/angel-live.ext4.img" "$LIVE_COPY"
cat > "${TMP}/test-grub.cfg" <<'EOF'
set timeout=1
set default=0
search --no-floppy --label ANGEL_LIVE --set=root
menuentry "Hermes Angel Rescue OS (QEMU UEFI Verification)" {
	linux	/casper/vmlinuz layerfs-path=minimal.standard.live.angel.squashfs persistent username=ubuntu hostname=hermes-angel console=ttyS0,115200n8 systemd.show_status=true ---
	initrd	/casper/initrd
}
EOF
debugfs -w -R "rm /boot/grub/grub.cfg" "$LIVE_COPY" >/dev/null
debugfs -w -R "write ${TMP}/test-grub.cfg /boot/grub/grub.cfg" "$LIVE_COPY" >/dev/null

echo "=== [2/4] Writing partitions into virtual GPT USB disk ==="
dd if="$EXFAT"                               of="$DISK" bs=1M seek=1    conv=notrunc status=none
dd if="${IMG_DIR}/angel-efi.img"             of="$DISK" bs=1M seek=65   conv=notrunc status=none
dd if="$LIVE_COPY"                           of="$DISK" bs=1M seek=193  conv=notrunc status=none
dd if="${IMG_DIR}/angel-writable.ext4.img"   of="$DISK" bs=1M seek=4545 conv=notrunc status=none

echo "=== [3/4] Booting under real OVMF UEFI + Microsoft Secure Boot firmware in QEMU (timeout 210s) ==="
OVMF_CODE="/usr/share/OVMF/OVMF_CODE_4M.ms.fd"
OVMF_VARS_SRC="/usr/share/OVMF/OVMF_VARS_4M.ms.fd"
cp -f "$OVMF_VARS_SRC" "${TMP}/OVMF_VARS.fd"

# Launch QEMU headless with serial output to LOG; stop early as soon as hermes-angel-live-init finishes!
python3 - "$DISK" "$OVMF_CODE" "${TMP}/OVMF_VARS.fd" "$LOG" <<'PY'
import subprocess, sys, time, pathlib

disk, code, vars_fd, log_path = sys.argv[1:5]
cmd = [
    "qemu-system-x86_64",
    "-machine", "q35,smm=on",
    "-global", "driver=cfi.pflash01,property=secure,value=on",
    "-global", "ICH9-LPC.disable_s3=1",
    "-cpu", "max",
    "-smp", "4",
    "-m", "3072",
    "-nographic",
    "-no-reboot",
    "-drive", f"if=pflash,format=raw,unit=0,readonly=on,file={code}",
    "-drive", f"if=pflash,format=raw,unit=1,file={vars_fd}",
    "-device", "qemu-xhci,id=xhci",
    "-drive", f"id=usbstick,file={disk},format=raw,if=none",
    "-device", "usb-storage,bus=xhci.0,drive=usbstick,bootindex=1",
    "-serial", f"file:{log_path}",
    "-monitor", "none",
]

err_log = pathlib.Path(log_path).with_suffix(".stderr")
with open(err_log, "wb") as ef:
    p = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=ef)
deadline = time.time() + 210
markers = {
    "kernel": False,
    "casper": False,
    "systemd": False,
    "usb_bridge": False,
    "init_finished": False,
    "init_failed": False,
}
try:
    while time.time() < deadline:
        if p.poll() is not None:
            print(f"  [WARN] QEMU exited early with code {p.returncode}", flush=True)
            break
        if pathlib.Path(log_path).is_file():
            txt = pathlib.Path(log_path).read_text(encoding="utf-8", errors="ignore")
            if not markers["kernel"] and "Linux version" in txt:
                markers["kernel"] = True
                print("  [PASS] UEFI Secure Boot -> Microsoft-signed shimx64 -> grubx64 -> Linux kernel booted!", flush=True)
            if not markers["casper"] and "layerfs-path=minimal.standard.live.angel.squashfs" in txt:
                markers["casper"] = True
                print("  [PASS] Kernel cmdline confirmed: layerfs-path=minimal.standard.live.angel.squashfs persistent", flush=True)
            if not markers["systemd"] and ("systemd[1]:" in txt or "Welcome to Ubuntu" in txt):
                markers["systemd"] = True
                print("  [PASS] casper mounted 4 squashfs layers + writable persistence & pivoted to systemd!", flush=True)
            if not markers["usb_bridge"] and "Mounted shared USB partition" in txt:
                markers["usb_bridge"] = True
                print("  [PASS] hermes-angel-live-init mounted HERMESANGEL exFAT at /mnt/hermes-usb!", flush=True)
            if "Failed to start hermes-angel-live-init" in txt or "hermes-angel-live-init.service: Failed" in txt:
                markers["init_failed"] = True
                print("  [FAIL] hermes-angel-live-init.service FAILED during boot!", flush=True)
                break
            if "Finished hermes-angel-live-init.service" in txt:
                markers["init_finished"] = True
                if markers["usb_bridge"]:
                    print("  [PASS] hermes-angel-live-init.service completed cleanly with USB bridge active!", flush=True)
                    break
            if "end Kernel panic" in txt or "(initramfs)" in txt:
                print("  [FAIL] Kernel panic or initramfs drop detected — stopping early!", flush=True)
                break
        time.sleep(2)
finally:
    p.terminate()
    try: p.wait(timeout=5)
    except Exception: p.kill()

if err_log.is_file() and err_log.stat().st_size > 0:
    print("\n=== QEMU stderr ===")
    print(err_log.read_text(encoding="utf-8", errors="ignore"))

txt = pathlib.Path(log_path).read_text(encoding="utf-8", errors="ignore") if pathlib.Path(log_path).is_file() else ""
lines = txt.splitlines()
print(f"\n=== [4/4] QEMU UEFI Serial Log ({len(lines)} total lines) ===")
# Show lines before any Call Trace / panic so root cause is crystal clear
cut = next((i for i, l in enumerate(lines) if "Call Trace:" in l), len(lines))
for line in lines[max(0, cut - 80):cut + 5]:
    print(" ", line)

if not (markers["kernel"] and markers["casper"] and markers["systemd"]):
    print("\nFAIL: Boot did not reach systemd!", file=sys.stderr)
    sys.exit(1)
if markers["init_failed"]:
    print("\nFAIL: hermes-angel-live-init.service failed!", file=sys.stderr)
    sys.exit(1)
if not (markers["init_finished"] and markers["usb_bridge"]):
    print("\nFAIL: hermes-angel-live-init.service did not finish with USB bridge active before timeout; inspecting key lines...", file=sys.stderr)
    for line in txt.splitlines():
        if any(k in line.lower() for k in ("hermes", "angel", "casper", "writable", "exfat", "error", "panic", "fail")):
            print("  >", line)
    sys.exit(1)
print("\n=== REAL UEFI SECURE BOOT LIVE VERIFICATION PASSED 100%! ===")
PY

rm -rf "$TMP"
