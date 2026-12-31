#!/usr/bin/env bash
# Hermes Angel — Cross-Platform Linux & macOS Diagnostic Triage Collector
set -uo pipefail

TS="$(date +%Y%m%d-%H%M%S)"
HOST="$(hostname -s 2>/dev/null || hostname || echo unknown)"
OS="$(uname -s)"
ARCH="$(uname -m)"

if [ -n "${1:-}" ]; then
  OUT_ROOT="$1"
elif [ -n "${ANGEL_REPORTS_DIR:-}" ]; then
  OUT_ROOT="$ANGEL_REPORTS_DIR"
elif [ -d "/mnt/hermes-usb/HermesAngel/reports" ] && [ -w "/mnt/hermes-usb/HermesAngel/reports" ]; then
  OUT_ROOT="/mnt/hermes-usb/HermesAngel/reports"
else
  OUT_ROOT="${HOME}/hermes-angel-reports"
fi

REPORT_DIR="${OUT_ROOT}/${HOST}-${TS}"
mkdir -p "$REPORT_DIR"
MD="${REPORT_DIR}/triage-report.md"

LIVE_MODE="no"
[ -f /etc/hermes-angel-release ] && LIVE_MODE="yes"

echo "[Hermes Angel] Collecting diagnostics for ${HOST} (${OS}/${ARCH}, LiveRescue=${LIVE_MODE})..."

have() { command -v "$1" >/dev/null 2>&1; }

{
  echo "# Hermes Angel Diagnostic Report — ${HOST}"
  echo ""
  echo "- **Generated:** $(date -Iseconds 2>/dev/null || date)"
  echo "- **OS:** ${OS} ${ARCH} ($(uname -r))"
  echo "- **Live Rescue Mode:** ${LIVE_MODE}"
  if [ -f /etc/os-release ]; then
    echo "- **Distro:** $(. /etc/os-release && echo "${PRETTY_NAME:-unknown}")"
  elif have sw_vers; then
    echo "- **macOS:** $(sw_vers -productName) $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
  fi
  if [ -d /sys/firmware/efi ]; then
    echo "- **Boot Firmware:** UEFI"
  elif [ "$OS" = "Linux" ]; then
    echo "- **Boot Firmware:** Legacy BIOS"
  fi
  echo "- **Uptime:** $(uptime 2>/dev/null || true)"
  echo ""

  echo "## Hardware & Thermals"
  echo '```'
  if [ "$OS" = "Linux" ]; then
    have lscpu && lscpu | grep -E 'Model name|Socket|Core|Thread|CPU\(s\):|Architecture' || true
    echo "--- Memory ---"
    free -h 2>/dev/null || true
    echo "--- GPUs / PCI ---"
    have lspci && lspci | grep -iE 'vga|3d|display|network|ethernet|nvme|sata' || true
    echo "--- Sensors ---"
    have sensors && sensors 2>/dev/null | head -n 40 || true
  elif [ "$OS" = "Darwin" ]; then
    sysctl -n machdep.cpu.brand_string 2>/dev/null || true
    system_profiler SPHardwareDataType SPDisplaysDataType 2>/dev/null | head -n 45 || true
  fi
  echo '```'
  echo ""

  echo "## Storage, Partitions & Disk Health"
  echo '```'
  if [ "$OS" = "Linux" ]; then
    lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINT,MODEL,SERIAL 2>/dev/null || true
    echo ""
    echo "--- Filesystem Usage ---"
    df -hT -x tmpfs -x devtmpfs -x squashfs 2>/dev/null || df -h
    if have smartctl; then
      echo ""
      echo "--- SMART Health Summary ---"
      for dev in /dev/sd[a-z] /dev/nvme[0-9]n[0-9]; do
        [ -e "$dev" ] || continue
        echo ">>> $dev"
        (smartctl -H -A "$dev" 2>/dev/null || sudo -n smartctl -H -A "$dev" 2>/dev/null || echo "  (requires root)") | grep -iE 'overall-health|Temperature|Percentage Used|Media and Data|Reallocated|Pending|Uncorrectable|Power_On|Available Spare' | head -n 15
      done
    fi
  elif [ "$OS" = "Darwin" ]; then
    diskutil list 2>/dev/null || true
    df -h
  fi
  echo '```'
  echo ""

  echo "## Network & Connectivity"
  echo '```'
  if ping -c 1 -W 2 1.1.1.1 >/dev/null 2>&1; then
    echo "Internet IPv4 (1.1.1.1): OK"
  else
    echo "Internet IPv4 (1.1.1.1): FAILED"
  fi
  if have getent && getent hosts nousresearch.com >/dev/null 2>&1; then
    echo "DNS (nousresearch.com): OK"
  elif have dscacheutil && dscacheutil -q host -a name nousresearch.com | grep -q ip_address; then
    echo "DNS (nousresearch.com): OK"
  else
    echo "DNS (nousresearch.com): FAILED"
  fi
  if [ "$OS" = "Linux" ]; then
    ip -brief addr 2>/dev/null || ifconfig 2>/dev/null || true
    echo "--- Routes ---"
    ip route 2>/dev/null || true
    echo "--- DNS Resolvers ---"
    grep -E '^nameserver' /etc/resolv.conf 2>/dev/null || true
  elif [ "$OS" = "Darwin" ]; then
    ifconfig | grep -E '^[a-z]|inet |status:' | head -n 40
    scutil --dns | grep -E 'nameserver|resolver' | head -n 20
  fi
  echo '```'
  echo ""

  echo "## Top Processes (Memory & CPU)"
  echo '```'
  if [ "$OS" = "Linux" ]; then
    ps aux --sort=-%mem | head -n 16
  else
    ps aux -m | head -n 16
  fi
  echo '```'
  echo ""

  echo "## Recent System Errors"
  echo '```'
  if [ "$OS" = "Linux" ]; then
    if have systemctl; then
      echo "--- Failed Systemd Units ---"
      systemctl --failed --no-pager 2>/dev/null || true
    fi
    if have journalctl; then
      echo "--- journalctl -p err (last 50) ---"
      journalctl -p err -n 50 --no-pager 2>/dev/null || true
    fi
    echo "--- dmesg errors (last 30) ---"
    (dmesg --level=err,crit,alert,emerg 2>/dev/null || sudo -n dmesg --level=err,crit,alert,emerg 2>/dev/null || true) | tail -n 30
  elif [ "$OS" = "Darwin" ]; then
    log show --last 2h --predicate 'eventMessage CONTAINS[c] "panic" OR messageType == 16' --style compact 2>/dev/null | tail -n 40 || true
  fi
  echo '```'
} > "$MD"

echo "[Hermes Angel] Report saved to: ${MD}"
