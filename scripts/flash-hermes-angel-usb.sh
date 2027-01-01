#!/usr/bin/env bash
# Hermes Angel — Standalone, Ventoy-Free USB Flasher for Linux & macOS
#
# Creates the EXACT same 4-partition native GPT dual-mode layout on Linux, macOS, and Windows:
#   Partition 1: HERMESANGEL (exFAT, Microsoft Basic Data EBD0A0A2-..., visible everywhere)
#   Partition 2: ANGEL_EFI   (128 MiB FAT32 ESP C12A7328-..., Microsoft-signed Ubuntu Secure Boot)
#   Partition 3: ANGEL_LIVE  (4352 MiB ext4 0FC63DAF-..., 4-layer Hermes Angel Rescue OS)
#   Partition 4: writable    (remaining ext4 0FC63DAF-..., native Ubuntu casper persistence)
#
# Also supports safe non-destructive Partition 3 updates:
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
  if [ "$OS" = "Linux" ]; then
    blockdev --flushbufs "$dev" 2>/dev/null || true
    dd if="$dev" of="$tmp_dev" bs=4096 count=1 iflag=direct status=none 2>/dev/null || \
      dd if="$dev" of="$tmp_dev" bs=4096 count=1 status=none
  else
    dd if="$dev" of="$tmp_dev" bs=4096 count=1 status=none
  fi
  if ! cmp -s "$tmp_img" "$tmp_dev"; then
    rm -f "$tmp_img" "$tmp_dev"
    echo "FATAL: Header read-back verification FAILED for ${label} (${dev})!" >&2
    exit 1
  fi
  rm -f "$tmp_img" "$tmp_dev"
  echo "  [OK] ${label} header verified!"
}

flash_linux() {
  for cmd in lsblk parted partprobe udevadm mkfs.exfat dd mount umount wipefs blockdev; do
    command -v "$cmd" >/dev/null 2>&1 || { echo "ERROR: Required command '$cmd' not found (install parted, exfatprogs, util-linux)." >&2; exit 1; }
  done

  if [ -z "$TARGET_DISK" ]; then
    echo "=== Connected Removable USB Drives ==="
    lsblk -d -o NAME,TRAN,SIZE,MODEL,RM | awk 'NR==1 || $2=="usb"'
    echo ""
    read -r -p "Enter target USB device path (e.g. /dev/sdb): " TARGET_DISK
  fi

  [ -b "$TARGET_DISK" ] || { echo "ERROR: Not a block device: $TARGET_DISK" >&2; exit 1; }
  local dtype tran rmflag
  dtype="$(lsblk -dn -o TYPE "$TARGET_DISK" | tr -d '[:space:]')"
  tran="$(lsblk -dn -o TRAN "$TARGET_DISK" | tr -d '[:space:]')"
  rmflag="$(lsblk -dn -o RM "$TARGET_DISK" | tr -d '[:space:]')"
  if [ "$dtype" != "disk" ]; then
    echo "SAFETY ABORT: ${TARGET_DISK} is type '${dtype}', not a whole disk (pass /dev/sdX, not /dev/sdX1)!" >&2
    exit 1
  fi
  if [ "$tran" != "usb" ] && [ "$rmflag" != "1" ]; then
    echo "SAFETY ABORT: ${TARGET_DISK} is NOT a removable USB drive (TRAN=${tran}, RM=${rmflag})!" >&2
    exit 1
  fi
  if lsblk -n -o MOUNTPOINT "$TARGET_DISK" | grep -qE '^(/|/boot|/boot/efi|/home|\[SWAP\])$'; then
    echo "SAFETY ABORT: ${TARGET_DISK} hosts a critical OS mountpoint!" >&2
    exit 1
  fi

  local part_prefix="$TARGET_DISK"
  [[ "$TARGET_DISK" =~ [0-9]$ ]] && part_prefix="${TARGET_DISK}p"

  if [ "$UPDATE_RESCUE_ONLY" -eq 1 ]; then
    local p1="${part_prefix}1" p3="${part_prefix}3"
    [ -b "$p1" ] && [ -b "$p3" ] || { echo "SAFETY ABORT: Expected 4-partition Hermes Angel USB (${p1}/${p3} not found)." >&2; exit 1; }
    local lbl1
    lbl1="$(lsblk -dn -o LABEL "$p1" | tr -d '[:space:]')"
    if [ "$lbl1" != "HERMESANGEL" ] && [ "$lbl1" != "HERMES_ANGEL" ]; then
      echo "SAFETY ABORT: Partition 1 (${p1}) label is '${lbl1}', not HERMESANGEL!" >&2
      exit 1
    fi
    local p3_sz img_sz
    p3_sz="$(blockdev --getsize64 "$p3")"
    img_sz="$(stat -c%s "$LIVE_IMG")"
    if [ "$p3_sz" -lt "$img_sz" ]; then
      echo "SAFETY ABORT: Partition 3 (${p3_sz} B) is smaller than angel-live.ext4.img (${img_sz} B)!" >&2
      exit 1
    fi
    echo "Updating ONLY hidden Partition 3 (${p3}, ANGEL_LIVE) on ${TARGET_DISK}..."
    echo "Partition 1 (HERMESANGEL / saved logins) and Partition 4 (writable) will NOT be touched."
    read -r -p "Type YES in ALL CAPS to update ${p3}: " confirm
    [ "$confirm" = "YES" ] || { echo "Aborted."; exit 1; }
    umount "$p3" 2>/dev/null || true
    dd if="$LIVE_IMG" of="$p3" bs=4M conv=fsync status=progress
    sync
    verify_header "$LIVE_IMG" "$p3" "ANGEL_LIVE"
    echo "[OK] Rescue OS Partition 3 updated cleanly!"
    return 0
  fi

  local disk_bytes disk_mb efi_mb live_mb writ_mb data_mb
  disk_bytes="$(blockdev --getsize64 "$TARGET_DISK")"
  disk_mb=$(( disk_bytes / 1048576 ))
  efi_mb=$(( ($(stat -c%s "$EFI_IMG") + 1048575) / 1048576 ))
  live_mb=$(( ($(stat -c%s "$LIVE_IMG") + 1048575) / 1048576 ))
  writ_mb=$(( disk_mb / 5 ))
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
  while IFS= read -r child; do
    [ -n "$child" ] && [ "$child" != "$TARGET_DISK" ] && umount "$child" 2>/dev/null || true
  done < <(lsblk -lnp -o NAME "$TARGET_DISK")
  wipefs -a "$TARGET_DISK" >/dev/null
  local p1_end=$(( 1 + data_mb ))
  local p2_end=$(( p1_end + efi_mb ))
  local p3_end=$(( p2_end + live_mb ))
  # CRITICAL: set 1 msftdata on -> Microsoft Basic Data GUID (EBD0A0A2-...) so Windows auto-mounts HERMESANGEL!
  parted -s "$TARGET_DISK" \
    mklabel gpt \
    mkpart HERMESANGEL 1MiB "${p1_end}MiB" \
    set 1 msftdata on \
    mkpart ANGEL_EFI fat32 "${p1_end}MiB" "${p2_end}MiB" \
    set 2 esp on \
    mkpart ANGEL_LIVE ext4 "${p2_end}MiB" "${p3_end}MiB" \
    mkpart writable ext4 "${p3_end}MiB" 100%
  partprobe "$TARGET_DISK" || true
  udevadm settle --timeout=10 2>/dev/null || sleep 2

  local p1="${part_prefix}1" p2="${part_prefix}2" p3="${part_prefix}3" p4="${part_prefix}4"
  for px in "$p1" "$p2" "$p3" "$p4"; do
    umount "$px" 2>/dev/null || true
  done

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
  for cmd in diskutil gpt newfs_exfat plutil dd; do
    command -v "$cmd" >/dev/null 2>&1 || { echo "ERROR: Required macOS tool '$cmd' not found." >&2; exit 1; }
  done

  if [ -z "$TARGET_DISK" ]; then
    echo "=== Connected External Physical USB Drives ==="
    diskutil list external physical
    echo ""
    read -r -p "Enter target external USB device path (e.g. /dev/disk4): " TARGET_DISK
  fi

  [[ "$TARGET_DISK" =~ ^/dev/disk[0-9]+$ ]] || { echo "ERROR: Expected /dev/diskN, got: $TARGET_DISK" >&2; exit 1; }
  local plist is_internal phys_or_virt
  plist="$(diskutil info -plist "$TARGET_DISK")"
  is_internal="$(printf '%s' "$plist" | plutil -extract Internal raw - 2>/dev/null || echo true)"
  phys_or_virt="$(printf '%s' "$plist" | plutil -extract VirtualOrPhysical raw - 2>/dev/null || echo Virtual)"
  if [ "$is_internal" != "false" ] || [ "$phys_or_virt" != "Physical" ]; then
    echo "SAFETY ABORT: ${TARGET_DISK} is NOT an external physical disk (Internal=${is_internal}, Type=${phys_or_virt})!" >&2
    exit 1
  fi

  local rdisk="${TARGET_DISK/\/dev\/disk/\/dev\/rdisk}"

  if [ "$UPDATE_RESCUE_ONLY" -eq 1 ]; then
    local s_data idx p3 p3_dev p3_sz img_sz
    s_data="$(diskutil list "$TARGET_DISK" | awk '/HERMESANGEL/{print $NF; exit}')"
    [ -n "$s_data" ] || { echo "SAFETY ABORT: Could not locate HERMESANGEL partition on ${TARGET_DISK}." >&2; exit 1; }
    idx="${s_data##*s}"
    p3="${rdisk}s$((idx + 2))"
    p3_dev="${TARGET_DISK}s$((idx + 2))"
    [ -e "$p3" ] || { echo "SAFETY ABORT: Expected 4-partition Hermes Angel USB (${p3} not found)." >&2; exit 1; }
    p3_sz="$(diskutil info -plist "$p3_dev" | plutil -extract TotalSize raw -)"
    img_sz="$(/usr/bin/stat -f%z "$LIVE_IMG")"
    if [ "$p3_sz" -lt "$img_sz" ]; then
      echo "SAFETY ABORT: Partition ${p3_dev} (${p3_sz} B) is smaller than angel-live.ext4.img (${img_sz} B)!" >&2
      exit 1
    fi
    echo "Updating ONLY hidden Partition 3 (${p3}, ANGEL_LIVE) on ${TARGET_DISK}..."
    read -r -p "Type YES in ALL CAPS to update ${p3}: " confirm
    [ "$confirm" = "YES" ] || { echo "Aborted."; exit 1; }
    diskutil unmount "$p3_dev" 2>/dev/null || true
    dd if="$LIVE_IMG" of="$p3" bs=4m
    sync
    verify_header "$LIVE_IMG" "$p3" "ANGEL_LIVE"
    echo "[OK] Rescue OS Partition 3 updated cleanly!"
    return 0
  fi

  local disk_bytes block_size total_sectors
  disk_bytes="$(printf '%s' "$plist" | plutil -extract TotalSize raw -)"
  block_size="$(printf '%s' "$plist" | plutil -extract DeviceBlockSize raw - 2>/dev/null || echo 512)"
  total_sectors=$(( disk_bytes / block_size ))

  local efi_bytes live_bytes disk_mb writ_mb data_mb
  efi_bytes="$(/usr/bin/stat -f%z "$EFI_IMG")"
  live_bytes="$(/usr/bin/stat -f%z "$LIVE_IMG")"
  disk_mb=$(( disk_bytes / 1048576 ))
  local efi_mb=$(( (efi_bytes + 1048575) / 1048576 ))
  local live_mb=$(( (live_bytes + 1048575) / 1048576 ))
  writ_mb=$(( disk_mb / 5 ))
  [ "$writ_mb" -lt 2048 ] && writ_mb=2048
  [ "$writ_mb" -gt 6144 ] && writ_mb=6144
  data_mb=$(( disk_mb - efi_mb - live_mb - writ_mb - 16 ))
  if [ "$data_mb" -lt 6144 ]; then
    echo "ERROR: USB drive too small (${disk_mb} MiB). Need at least 16 GB." >&2
    exit 1
  fi

  # Compute exact 1 MiB-aligned sector ranges using native macOS `gpt` (exact 4-partition layout,
  # zero duplicate 200 MiB EFI slice, exact binary MiB sizes matching Windows & Linux!)
  local spm=$(( 1048576 / block_size ))
  local b1=$(( 1 * spm ))
  local s1=$(( data_mb * spm ))
  local b2=$(( b1 + s1 ))
  local s2=$(( (efi_bytes + block_size - 1) / block_size ))
  # Round s2 up to 1 MiB boundary
  s2=$(( ((s2 + spm - 1) / spm) * spm ))
  local b3=$(( b2 + s2 ))
  local s3=$(( (live_bytes + block_size - 1) / block_size ))
  s3=$(( ((s3 + spm - 1) / spm) * spm ))
  local b4=$(( b3 + s3 ))
  local s4=$(( total_sectors - b4 - spm ))

  echo ""
  echo "================================================================="
  echo "  DESTRUCTIVE OPERATION — TARGET: ${TARGET_DISK} (${disk_mb} MiB)"
  echo "  Layout: HERMESANGEL (${data_mb} MiB) + ANGEL_EFI (${efi_mb} MiB) + ANGEL_LIVE (${live_mb} MiB) + writable (~${writ_mb} MiB)"
  echo "================================================================="
  read -r -p "Type YES in ALL CAPS to erase ${TARGET_DISK} and flash Hermes Angel: " confirm
  [ "$confirm" = "YES" ] || { echo "Aborted."; exit 1; }

  echo "[1/4] Creating exact 4-partition GPT table via macOS gpt..."
  diskutil unmountDisk "$TARGET_DISK" >/dev/null
  gpt destroy "$TARGET_DISK" 2>/dev/null || true
  gpt create -f "$TARGET_DISK"
  gpt add -i 1 -b "$b1" -s "$s1" -t EBD0A0A2-B9E5-4433-87C0-68B6B72699C7 "$TARGET_DISK" >/dev/null
  gpt add -i 2 -b "$b2" -s "$s2" -t C12A7328-F81F-11D2-BA4B-00A0C93EC93B "$TARGET_DISK" >/dev/null
  gpt add -i 3 -b "$b3" -s "$s3" -t 0FC63DAF-8483-4772-8E79-3D69D8477DE4 "$TARGET_DISK" >/dev/null
  gpt add -i 4 -b "$b4" -s "$s4" -t 0FC63DAF-8483-4772-8E79-3D69D8477DE4 "$TARGET_DISK" >/dev/null
  sleep 2
  diskutil unmountDisk "$TARGET_DISK" >/dev/null

  echo "[2/4] Writing ANGEL_EFI (${rdisk}s2), ANGEL_LIVE (${rdisk}s3), and writable (${rdisk}s4)..."
  dd if="$EFI_IMG"  of="${rdisk}s2" bs=4m
  verify_header "$EFI_IMG"  "${rdisk}s2" "ANGEL_EFI"
  dd if="$LIVE_IMG" of="${rdisk}s3" bs=4m
  verify_header "$LIVE_IMG" "${rdisk}s3" "ANGEL_LIVE"
  dd if="$WRIT_IMG" of="${rdisk}s4" bs=4m
  verify_header "$WRIT_IMG" "${rdisk}s4" "writable"

  echo "[3/4] Formatting Partition 1 (${rdisk}s1) as HERMESANGEL (exFAT) & copying Portable Suite..."
  newfs_exfat -v HERMESANGEL "${rdisk}s1" >/dev/null
  diskutil mount "${TARGET_DISK}s1" >/dev/null
  local mnt
  mnt="$(diskutil info -plist "${TARGET_DISK}s1" | plutil -extract MountPoint raw -)"
  cp -R "${STAGE}/." "${mnt}/"
  sync

  echo "[4/4] Done! Safely eject ${TARGET_DISK} before unplugging (diskutil eject ${TARGET_DISK})."
}

case "$OS" in
  Linux)  flash_linux ;;
  Darwin) flash_macos ;;
  *) echo "Unsupported OS for this script: ${OS} (on Windows, use Flash-Hermes-Angel-USB.bat)" >&2; exit 1 ;;
esac
