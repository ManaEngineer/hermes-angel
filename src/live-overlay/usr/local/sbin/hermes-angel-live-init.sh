#!/usr/bin/env bash
# Runs early at Live Rescue OS boot before GDM login.
# 1. Updates dynamic linker cache & glib schemas for pre-bundled rescue packages.
# 2. Online-expands the 'writable' ext4 persistence partition to fill its full USB partition if needed.
# 3. Suppresses the Ubuntu Desktop installer nag so the system boots straight into Hermes Angel.
# 4. Mounts the shared HERMES_ANGEL exFAT USB partition at /mnt/hermes-usb for unified config & reports.
# 5. Installs Rescue Desktop shortcuts and prepares /var/lib/hermes-angel ownership.
set -uo pipefail

# 1. Refresh shared library cache + glib schemas
ldconfig 2>/dev/null || true
if command -v glib-compile-schemas >/dev/null 2>&1; then
  glib-compile-schemas /usr/share/glib-2.0/schemas/ 2>/dev/null || true
fi

# 2. Online-expand native 'writable' persistence partition to full partition size on first boot
if [ -b /dev/disk/by-label/writable ] && command -v resize2fs >/dev/null 2>&1; then
  resize2fs /dev/disk/by-label/writable >/dev/null 2>&1 || true
fi

# 3. Disable Ubuntu installer autostart/nag (keep system clean for rescue use)
rm -f /etc/xdg/autostart/ubuntu-desktop-bootstrap*.desktop \
      /etc/xdg/autostart/ubuntu-desktop-installer*.desktop \
      /etc/xdg/autostart/gnome-initial-setup*.desktop \
      /etc/systemd/user/graphical-session.target.wants/ubuntu-desktop-installer.service \
      /etc/systemd/user/graphical-session.target.wants/ubuntu-desktop-bootstrap.service 2>/dev/null || true

# 4. Prepare persistent local state directory
LIVE_USER="ubuntu"
id -u "$LIVE_USER" >/dev/null 2>&1 || LIVE_USER="$(awk -F: '$3==1000{print $1; exit}' /etc/passwd || echo root)"
LIVE_HOME="$(eval echo "~${LIVE_USER}")"

mkdir -p /var/lib/hermes-angel/hermes-home /var/lib/hermes-angel/user-data /mnt/target /mnt/hermes-usb
chown -R "${LIVE_USER}:${LIVE_USER}" /var/lib/hermes-angel 2>/dev/null || true

# 5. Mount the native shared HERMESANGEL exFAT USB partition read-write at /mnt/hermes-usb
MOUNTED_USB=0
for dev in /dev/disk/by-label/HERMESANGEL /dev/disk/by-label/HERMES_ANGEL /dev/mapper/VentoyPart /dev/disk/by-label/Ventoy; do
  if [ -b "$dev" ]; then
    if mount -t exfat -o rw,uid=1000,gid=1000,umask=000 "$dev" /mnt/hermes-usb 2>/dev/null || \
       mount -o rw,uid=1000,gid=1000,umask=000 "$dev" /mnt/hermes-usb 2>/dev/null || \
       mount -o rw "$dev" /mnt/hermes-usb 2>/dev/null; then
      MOUNTED_USB=1
      echo "[hermes-angel-init] Mounted shared USB partition ($dev) at /mnt/hermes-usb"
      break
    fi
  fi
done
if [ "$MOUNTED_USB" -eq 1 ]; then
  mkdir -p /mnt/hermes-usb/HermesAngel/data/hermes-home /mnt/hermes-usb/HermesAngel/reports 2>/dev/null || true
else
  echo "[hermes-angel-init] Shared USB partition not present (using persistent /var/lib/hermes-angel)"
fi

# 6. Populate clean Rescue Desktop shortcuts & remove stock Install Ubuntu icon
if [ -d "$LIVE_HOME" ]; then
  DESKTOP_DIR="${LIVE_HOME}/Desktop"
  mkdir -p "$DESKTOP_DIR" "${LIVE_HOME}/.config"
  rm -f "${DESKTOP_DIR}"/ubuntu-desktop-bootstrap*.desktop "${DESKTOP_DIR}"/ubiquity*.desktop 2>/dev/null || true
  cp -f /opt/hermes-angel/desktop/*.desktop "$DESKTOP_DIR/" 2>/dev/null || true
  chmod 0755 "${DESKTOP_DIR}"/*.desktop 2>/dev/null || true
  echo "yes" > "${LIVE_HOME}/.config/gnome-initial-setup-done"
  chown -R "${LIVE_USER}:${LIVE_USER}" "$DESKTOP_DIR" "${LIVE_HOME}/.config" 2>/dev/null || true
fi

exit 0
