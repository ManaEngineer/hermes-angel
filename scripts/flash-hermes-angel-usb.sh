#!/usr/bin/env bash
# Hermes Angel — Standalone, Ventoy-Free USB Flasher for Linux & macOS
#
# Creates the exact 4-partition native GPT dual-mode layout:
#   Partition 1: HERMESANGEL (exFAT, visible)         — Portable Host Mode (Windows/Linux/macOS)
#   Partition 2: ANGEL_EFI   (128 MiB FAT32 ESP)      — Microsoft-signed Ubuntu Secure Boot
#   Partition 3: ANGEL_LIVE  (4352 MiB ext4)          — 4-layer Hermes Angel Rescue OS
#   Partition 4: writable    (remaining ext4, >=2 GB) — Native Ubuntu casper persistence
#
# Also supports non-destructive Partition 3 updates:
#   sudo bash scripts/flash-hermes-angel-usb.sh --update-rescue-only /dev/sdX   (Linux)
#   sudo bash scripts/flash-hermes-angel-usb.sh --update-rescue-only /dev/diskN (macOS)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STAGE="${ROOT}/build/portable-stage"
EFI_IMG="${ROOT}/build/native-usb/angel-efi.img"
LIVE_IMG="${ROOT}/build/native-usb/angel-live.ext4.img"
WRIT_IMG="${ROOT}/build/native-usb/angel-writable.ext4.img"

UPDATE_RESCUE_ONLY=0
TARGET_DISK=""
OS="$(uname -s)"

while [ $# -gt 0 ]; do
  case "$1" in
    --update-rescue-only) UPDATE_RESCUE_ONLY=1; shift ;;
    -h|--help)
      echo "Usage: sudo $(basename "$0") [--update-rescue-only] [/dev/sdX | /dev/diskN]"
      exit 0
      ;;
    /dev/*) TARGET_DISK="$1"; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
done

if [ "${EUID:-$(id -u)}" -ne 0 ]; then
  echo "ERROR: Please run with sudo (raw USB partitioning requires root)." >&2
  exit 1
fi

for req in "$EFI_IMG" "$LIVE_IMG" "$WRIT_IMG"; do
  [ -f "$req" ] || { echo "ERROR: Missing build image: $req (run scripts/build-all.sh first)" >&2; exit 1; }
done
if [ "$UPDATE_RESCUE_ONLY" -eq 0 ] && [ ! -d "$STAGE/HermesAngel" ]; then
  echo "ERROR: Missing portable stage: $STAGE (run scripts/build-all.sh first)" >&2
  exit 1
fi

verify_header() {
  local img="$1"
  local dev="$2"
  local label="$3"
  local tmp_img tmp_dev
  tmp_img="$(mktemp)"
  tmp_dev="$(mktemp)"
  dd if="$img" of="$tmp_img" bs=4096 count=1 status=none
  dd if="$dev" of="$tmp_dev" bs=4096 count=1 status=none
  if ! cmp -s "$tmp_img" "$tmp_dev"; then
    rm -f "$tmp_img" "$tmp_dev"
    echo "FATAL: Header read-back verification FAILED for ${label} (${dev})!" >&2
    exit 1
  fi
  rm -f "$tmp_img" "$tmp_dev"
  echo "  [OK] ${label} header verified!"
}

flash_linux() {
  for cmd in lsblk parted mkfs.exfat dd mount umount wipefs blockdev; do
    command -v "$cmd" >/dev/null 2>&1 || { echo "ERROR: Required command '$cmd' not found (install parted, exfatprogs, util-linux)." >&2; exit 1; }
  done

  if [ -z "$TARGET_DISK" ]; then
    echo "=== Connected Removable USB Drives ==="
    lsblk -d -o NAME,TRAN,SIZE,MODEL,RM | awk 'NR==1 || $2=="usb"'
    echo ""
    read -r -p "Enter target USB device path (e.g. /dev/sdb): " TARGET_DISK
  fi

  [ -b "$TARGET_DISK" ] || { echo "ERROR: Not a block device: $TARGET_DISK" >&2; exit 1; }
  local tran rmflag
  tran="$(lsblk -dn -o TRAN "$TARGET_DISK" | tr -d '[:space:]')"
  rmflag="$(lsblk -dn -o RM "$TARGET_DISK" | tr -d '[:space:]')"
  if [ "$tran" != "usb" ] && [ "$rmflag" != "1" ]; then
    echo "SAFETY ABORT: ${TARGET_DISK} is NOT a removable USB drive (TRAN=${tran}, RM=${rmflag})!" >&2
    exit 1
  fi
  if lsblk -n -o MOUNTPOINT "$TARGET_DISK" | grep -qx '/'; then
    echo "SAFETY ABORT: ${TARGET_DISK} hosts the root filesystem!" >&2
    exit 1
  fi

  local part_prefix="$TARGET_DISK"
  [[ "$TARGET_DISK" =~ [0-9]$ ]] && part_prefix="${TARGET_DISK}p"

  if [ "$UPDATE_RESCUE_ONLY" -eq 1 ]; then
    local p3="${part_prefix}3"
    [ -b "$p3" ] || { echo "SAFETY ABORT: Expected 4-partition Hermes Angel USB (${p3} not found)." >&2; exit 1; }
    echo "Updating ONLY hidden Partition 3 (${p3}, ANGEL_LIVE) on ${TARGET_DISK}..."
    echo "Partition 1 (HERMESANGEL / saved logins) and Partition 4 (writable) are NOT touched."
    umount "$p3" 2>/dev/null || true
    dd if="$LIVE_IMG" of="$p3" bs=4M conv=fsync status=progress
    sync
    verify_header "$LIVE_IMG" "$p3" "ANGEL_LIVE"
    echo "[OK] Rescue OS Partition 3 updated cleanly!"
    return 0
  fi

  local disk_bytes efi_mb live_mb data_mb
  disk_bytes="$(blockdev --getsize64 "$TARGET_DISK")"
  efi_mb=$(( ($(stat -c%s "$EFI_IMG") + 1048575) / 1048576 ))
  live_mb=$(( ($(stat -c%s "$LIVE_IMG") + 1048575) / 1048576 ))
  # Reserve ~20% (min 4096 MiB, max 6144 MiB) for writable persistence
  local disk_mb=$(( disk_bytes / 1048576 ))
  local writ_mb=$(( disk_mb / 5 ))
  [ "$writ_mb" -lt 2048 ] && writ_mb=2048
  [ "$writ_mb" -gt 6144 ] && writ_mb=6144
  data_mb=$(( disk_mb - efi_mb - live_mb - writ_mb - 16 ))
  if [ "$data_mb" -lt 6144 ]; then
    echo "ERROR: USB drive too small (${disk_mb} MiB). Need at least 16 GB." >&2
    exit 1
  fi

  echo ""
  echo "================================================================="
  echo "  DESTRUCTIVE OPERATION — TARGET: ${TARGET_DISK}"
  echo "  Size: ${disk_mb} MiB  |  Model: $(lsblk -dn -o MODEL "$TARGET_DISK")"
  echo "  Layout: HERMESANGEL (${data_mb} MiB) + ANGEL_EFI (${efi_mb} MiB) + ANGEL_LIVE (${live_mb} MiB) + writable (~${writ_mb} MiB)"
  echo "================================================================="
  read -r -p "Type YES in ALL CAPS to erase ${TARGET_DISK} and flash Hermes Angel: " confirm
  [ "$confirm" = "YES" ] || { echo "Aborted."; exit 1; }

  echo "[1/5] Unmounting & creating clean 4-partition GPT layout..."
  for mp in $(lsblk -ln -o NAME "$TARGET_DISK" | tail -n +2); do
    umount "/dev/${mp}" 2>/dev/null || true
  done
  wipefs -a "$TARGET_DISK" >/dev/null
  local p1_end=$(( 1 + data_mb ))
  local p2_end=$(( p1_end + efi_mb ))
  local p3_end=$(( p2_end + live_mb ))
  parted -s "$TARGET_DISK" \
    mklabel gpt \
    mkpart HERMESANGEL 1MiB "${p1_end}MiB" \
    mkpart ANGEL_EFI fat32 "${p1_end}MiB" "${p2_end}MiB" \
    set 2 esp on \
    mkpart ANGEL_LIVE ext4 "${p2_end}MiB" "${p3_end}MiB" \
    mkpart writable ext4 "${p3_end}MiB" 100%
  partprobe "$TARGET_DISK" || true
  sleep 2

  local p1="${part_prefix}1" p2="${part_prefix}2" p3="${part_prefix}3" p4="${part_prefix}4"

  echo "[2/5] Writing ANGEL_EFI, ANGEL_LIVE, and writable partition images..."
  dd if="$EFI_IMG"  of="$p2" bs=4M conv=fsync status=progress
  verify_header "$EFI_IMG" "$p2" "ANGEL_EFI"
  dd if="$LIVE_IMG" of="$p3" bs=4M conv=fsync status=progress
  verify_header "$LIVE_IMG" "$p3" "ANGEL_LIVE"
  dd if="$WRIT_IMG" of="$p4" bs=4M conv=fsync status=progress
  verify_header "$WRIT_IMG" "$p4" "writable"

  echo "[3/5] Formatting Partition 1 (${p1}) as HERMESANGEL (exFAT)..."
  mkfs.exfat -n HERMESANGEL "$p1"

  echo "[4/5] Copying Portable Host Mode suite onto HERMESANGEL..."
  local mnt
  mnt="$(mktemp -d)"
  trap 'umount "$mnt" 2>/dev/null || true; rmdir "$mnt" 2>/dev/null || true' EXIT
  mount "$p1" "$mnt"
  cp -r "${STAGE}/." "$mnt/"
  sync
  umount "$mnt"
  rmdir "$mnt"
  trap - EXIT

  echo "[5/5] Done! Your standalone Ventoy-free Hermes Angel USB is ready on ${TARGET_DISK}."
}

flash_macos() {
  if [ -z "$TARGET_DISK" ]; then
    echo "=== Connected External Physical USB Drives ==="
    diskutil list external physical
    echo ""
    read -r -p "Enter target external USB device path (e.g. /dev/disk4): " TARGET_DISK
  fi

  [[ "$TARGET_DISK" =~ ^/dev/disk[0-9]+$ ]] || { echo "ERROR: Expected /dev/diskN, got: $TARGET_DISK" >&2; exit 1; }
  local info
  info="$(diskutil info "$TARGET_DISK")"
  if ! echo "$info" | grep -qi "External"; then
    echo "SAFETY ABORT: ${TARGET_DISK} is NOT an external removable disk!" >&2
    exit 1
  fi
  if echo "$info" | grep -qi "Virtual"; then
    echo "SAFETY ABORT: ${TARGET_DISK} appears to be a virtual/APFS synthesized container, not a physical USB disk!" >&2
    exit 1
  fi

  local rdisk="${TARGET_DISK/\/dev\/disk/\/dev\/rdisk}"

  if [ "$UPDATE_RESCUE_ONLY" -eq 1 ]; then
    local s_data idx p3
    s_data="$(diskutil list "$TARGET_DISK" | awk '/HERMESANGEL/{print $NF; exit}')"
    [ -n "$s_data" ] || { echo "SAFETY ABORT: Could not locate HERMESANGEL partition on ${TARGET_DISK}." >&2; exit 1; }
    idx="${s_data##*s}"
    p3="${rdisk}s$((idx + 2))"
    [ -e "$p3" ] || { echo "SAFETY ABORT: Expected 4-partition Hermes Angel USB (${p3} not found)." >&2; exit 1; }
    echo "Updating ONLY hidden Partition 3 (${p3}, ANGEL_LIVE) on ${TARGET_DISK}..."
    diskutil unmount "${TARGET_DISK}s$((idx + 2))" 2>/dev/null || true
    dd if="$LIVE_IMG" of="$p3" bs=4m
    sync
    verify_header "$LIVE_IMG" "$p3" "ANGEL_LIVE"
    echo "[OK] Rescue OS Partition 3 updated cleanly!"
    return 0
  fi

  local disk_bytes disk_mb efi_mb live_mb writ_mb data_mb
  disk_bytes="$(diskutil info -plist "$TARGET_DISK" | plutil -extract TotalSize raw -)"
  disk_mb=$(( disk_bytes / 1048576 ))
  efi_mb=$(( ($(stat -f%z "$EFI_IMG") + 1048575) / 1048576 ))
  live_mb=$(( ($(stat -f%z "$LIVE_IMG") + 1048575) / 1048576 ))
  writ_mb=$(( disk_mb / 5 ))
  [ "$writ_mb" -lt 2048 ] && writ_mb=2048
  [ "$writ_mb" -gt 6144 ] && writ_mb=6144
  data_mb=$(( disk_mb - efi_mb - live_mb - writ_mb - 64 ))
  if [ "$data_mb" -lt 6144 ]; then
    echo "ERROR: USB drive too small (${disk_mb} MiB). Need at least 16 GB." >&2
    exit 1
  fi

  echo ""
  echo "================================================================="
  echo "  DESTRUCTIVE OPERATION — TARGET: ${TARGET_DISK} (${disk_mb} MiB)"
  echo "  Layout: HERMESANGEL (${data_mb} MiB) + ANGEL_EFI (${efi_mb} MiB) + ANGEL_LIVE (${live_mb} MiB) + writable (~${writ_mb} MiB)"
  echo "================================================================="
  read -r -p "Type YES in ALL CAPS to erase ${TARGET_DISK} and flash Hermes Angel: " confirm
  [ "$confirm" = "YES" ] || { echo "Aborted."; exit 1; }

  echo "[1/4] Creating clean 4-partition GPT layout via diskutil..."
  diskutil unmountDisk "$TARGET_DISK" >/dev/null
  # Note: diskutil auto-creates an EFI partition (s1) when using GPT, so we use explicit raw GUIDs
  diskutil partitionDisk "$TARGET_DISK" GPT \
    ExFAT HERMESANGEL "${data_mb}M" \
    %C12A7328-F81F-11D2-BA4B-00A0C93EC93B% %noformat% "${efi_mb}M" \
    %0FC63DAF-8483-4772-8E79-3D69D8477DE4% %noformat% "${live_mb}M" \
    %0FC63DAF-8483-4772-8E79-3D69D8477DE4% %noformat% R

  # Locate exact partition slices (macOS may insert a 200 MiB EFI slice at s1)
  local s_data s_efi s_live s_writ
  s_data="$(diskutil list "$TARGET_DISK" | awk '/HERMESANGEL/{print $NF; exit}')"
  # Our 3 raw partitions follow immediately after HERMESANGEL
  local idx="${s_data##*s}"
  s_efi="${rdisk}s$((idx + 1))"
  s_live="${rdisk}s$((idx + 2))"
  s_writ="${rdisk}s$((idx + 3))"

  echo "[2/4] Writing ANGEL_EFI (${s_efi}), ANGEL_LIVE (${s_live}), and writable (${s_writ})..."
  diskutil unmountDisk "$TARGET_DISK" >/dev/null
  dd if="$EFI_IMG"  of="$s_efi"  bs=4m
  verify_header "$EFI_IMG"  "$s_efi"  "ANGEL_EFI"
  dd if="$LIVE_IMG" of="$s_live" bs=4m
  verify_header "$LIVE_IMG" "$s_live" "ANGEL_LIVE"
  dd if="$WRIT_IMG" of="$s_writ" bs=4m
  verify_header "$WRIT_IMG" "$s_writ" "writable"

  echo "[3/4] Mounting HERMESANGEL & copying Portable Host Mode suite..."
  diskutil mount "/dev/${s_data}" >/dev/null
  local mnt
  mnt="$(diskutil info -plist "/dev/${s_data}" | plutil -extract MountPoint raw -)"
  cp -R "${STAGE}/." "${mnt}/"
  sync

  echo "[4/4] Done! Safely eject ${TARGET_DISK} before unplugging (diskutil eject ${TARGET_DISK})."
}

case "$OS" in
  Linux)  flash_linux ;;
  Darwin) flash_macos ;;
  *) echo "Unsupported OS for this script: ${OS} (on Windows, use Flash-Hermes-Angel-USB.bat)" >&2; exit 1 ;;
esac
