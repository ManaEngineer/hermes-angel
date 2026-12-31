# Hermes Angel Live Rescue OS shell environment & quick-reference banner
export HERMES_ANGEL_LIVE=1
if [ -d "/mnt/hermes-usb/HermesAngel/reports" ] && [ -w "/mnt/hermes-usb/HermesAngel/reports" ]; then
  export ANGEL_USB_ROOT="/mnt/hermes-usb"
  export ANGEL_REPORTS_DIR="/mnt/hermes-usb/HermesAngel/reports"
else
  export ANGEL_REPORTS_DIR="${HOME}/hermes-angel-reports"
fi

if [ -t 1 ] && [ -z "${HERMES_ANGEL_BANNER_SHOWN:-}" ]; then
  export HERMES_ANGEL_BANNER_SHOWN=1
  cat <<'EOF'
=========================================================================
  HERMES ANGEL RESCUE OS  |  Powered by Nous Hermes Light + Ubuntu 24.04
=========================================================================
  hermes-angel          Launch Nous Hermes Light GUI
  angel-diag            Run full hardware/disk/network/log triage report
  angel-rescue scan     List all internal drives & partitions
  angel-rescue health   Check SMART & NVMe health on all physical drives
  angel-rescue mount-ro Mount internal Windows/Linux drives READ-ONLY
  angel-rescue inspect-win  Inspect unbootable Windows dumps & BitLocker
  Tools ready: gparted, smartctl, nvme, testdisk, ddrescue, chntpw,
               efibootmgr, gdisk, hdparm, sensors, nmap, mtr, rg, cua-driver
=========================================================================
EOF
fi
