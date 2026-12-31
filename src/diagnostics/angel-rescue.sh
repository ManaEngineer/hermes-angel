#!/usr/bin/env bash
# Hermes Angel — Live Rescue OS Disk & System Rescue Helper
set -euo pipefail

MOUNT_BASE="/mnt/target"

usage() {
  cat <<'EOF'
Hermes Angel Rescue Helper (angel-rescue)

Usage:
  angel-rescue scan          List all internal disks, partitions, filesystems, and OS detection
  angel-rescue health        Run SMART / NVMe health checks across all physical drives
  angel-rescue mount-ro      Safely mount all detected internal OS/data partitions READ-ONLY under /mnt/target/
  angel-rescue umount        Unmount everything under /mnt/target/
  angel-rescue inspect-win   Inspect mounted Windows partitions (minidumps, version, BitLocker, EFI)
  angel-rescue efi           Display UEFI boot entries (efibootmgr -v)
EOF
}

need_root() {
  if [ "$(id -u)" -ne 0 ]; then
    exec sudo "$0" "$@"
  fi
}

cmd_scan() {
  echo "=== Block Devices & Filesystems ==="
  lsblk -o NAME,SIZE,TYPE,TRAN,FSTYPE,LABEL,UUID,MOUNTPOINT,MODEL
  echo ""
  echo "=== Partition Tables ==="
  for d in /dev/nvme[0-9]n[0-9] /dev/sd[a-z] /dev/vd[a-z]; do
    [ -b "$d" ] || continue
    echo "--- $d ---"
    parted -s "$d" print 2>/dev/null || fdisk -l "$d" 2>/dev/null | head -n 20 || true
  done
}

cmd_health() {
  need_root health
  echo "=== Physical Drive Health (SMART / NVMe) ==="
  for d in /dev/nvme[0-9]n[0-9] /dev/sd[a-z]; do
    [ -b "$d" ] || continue
    echo ">>> $d"
    smartctl -i -H "$d" 2>/dev/null | grep -E 'Model|Serial|Capacity|overall-health|SMART Health' || true
    if [[ "$d" == /dev/nvme* ]] && command -v nvme >/dev/null 2>&1; then
      nvme smart-log "$d" 2>/dev/null | grep -iE 'critical_warning|temperature|available_spare|percentage_used|media_errors|num_err_log' || true
    else
      smartctl -A "$d" 2>/dev/null | grep -iE 'Reallocated|Pending|Uncorrectable|Temperature|Power_On|Wear|Media_Wearout' || true
    fi
    echo ""
  done
}

cmd_mount_ro() {
  need_root mount-ro
  mkdir -p "$MOUNT_BASE"
  while IFS=' ' read -r dev fstype label; do
    [ -n "$dev" ] || continue
    [ -n "$fstype" ] || continue
    case "$fstype" in
      ntfs|ext4|ext3|ext2|btrfs|xfs|vfat|exfat) ;;
      *) continue ;;
    esac
    # Skip Hermes Angel USB partitions and already-mounted partitions
    case "${label:-}" in
      HERMESANGEL|HERMES_ANGEL|ANGEL_EFI|ANGEL_LIVE|writable|casper-rw|Ventoy|VTOYEFI) continue ;;
    esac
    if findmnt -rn -S "$dev" >/dev/null 2>&1; then
      continue
    fi
    base="$(basename "$dev")"
    mp="${MOUNT_BASE}/${base}"
    mkdir -p "$mp"
    if [ "$fstype" = "ntfs" ]; then
      mount -t ntfs-3g -o ro,remove_hiberfile=0 "$dev" "$mp" 2>/dev/null || mount -o ro "$dev" "$mp" 2>/dev/null || rmdir "$mp" 2>/dev/null || true
    else
      mount -o ro "$dev" "$mp" 2>/dev/null || rmdir "$mp" 2>/dev/null || true
    fi
    if findmnt -rn "$mp" >/dev/null 2>&1; then
      echo "[mounted RO] $dev ($fstype, label='${label:-}') -> $mp"
    fi
  done < <(lsblk -rnpo NAME,FSTYPE,LABEL)
}

cmd_umount() {
  need_root umount
  if [ -d "$MOUNT_BASE" ]; then
    for mp in "${MOUNT_BASE}"/*; do
      [ -d "$mp" ] || continue
      if findmnt -rn "$mp" >/dev/null 2>&1; then
        umount "$mp" && echo "[unmounted] $mp"
      fi
      rmdir "$mp" 2>/dev/null || true
    done
  fi
}

cmd_inspect_win() {
  echo "=== Checking Mounted Target Partitions for Windows ==="
  local found=0
  for mp in "${MOUNT_BASE}"/*; do
    [ -d "$mp/Windows/System32" ] || continue
    found=1
    echo ">>> Found Windows installation at: $mp"
    echo "  Users:"
    ls -1 "$mp/Users" 2>/dev/null | sed 's/^/    /' || true
    if [ -d "$mp/Windows/Minidump" ]; then
      echo "  Recent BSOD Minidumps:"
      ls -lt "$mp/Windows/Minidump" 2>/dev/null | head -n 10 | sed 's/^/    /' || true
    else
      echo "  Minidumps: none"
    fi
    if [ -d "$mp/Windows/System32/winevt/Logs" ]; then
      echo "  Event Logs dir exists ($(ls -1 "$mp/Windows/System32/winevt/Logs" | wc -l) files)"
    fi
  done
  if [ "$found" -eq 0 ]; then
    echo "No mounted Windows installations found under ${MOUNT_BASE}. Run 'angel-rescue mount-ro' first."
    echo "Checking for BitLocker encrypted partitions:"
    blkid | grep -i bitlocker || echo "  (none detected)"
  fi
}

cmd_efi() {
  need_root efi
  if command -v efibootmgr >/dev/null 2>&1; then
    efibootmgr -v
  else
    echo "efibootmgr not installed or not booted in UEFI mode."
  fi
}

case "${1:-}" in
  scan) cmd_scan ;;
  health) cmd_health ;;
  mount-ro) cmd_mount_ro ;;
  umount) cmd_umount ;;
  inspect-win) cmd_inspect_win ;;
  efi) cmd_efi ;;
  *) usage; exit 1 ;;
esac
