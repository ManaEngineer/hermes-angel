#!/usr/bin/env bash
# Runs once per graphical session login: ensures normal dock & desktop icons, applies dark Hermes Angel theme, then launches Nous Hermes Light.
set -uo pipefail

# Restore full GNOME desktop dock & Desktop Icons extension (in case any cached setting stayed off)
gsettings set org.gnome.shell.extensions.dash-to-dock dock-fixed true 2>/dev/null || true
gsettings set org.gnome.shell.extensions.dash-to-dock intellihide true 2>/dev/null || true
gnome-extensions enable ding@rastersoft.com 2>/dev/null || true

# Mark Desktop launchers trusted for GNOME DING extension
for f in "${HOME}/Desktop/"*.desktop; do
  [ -f "$f" ] || continue
  gio set "$f" metadata::trusted true 2>/dev/null || true
done

# Enforce Hermes Angel wallpaper & dark theme cleanly in live session
gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark' 2>/dev/null || true
gsettings set org.gnome.desktop.background picture-uri 'file:///usr/share/backgrounds/hermes-angel-wallpaper.png' 2>/dev/null || true
gsettings set org.gnome.desktop.background picture-uri-dark 'file:///usr/share/backgrounds/hermes-angel-wallpaper.png' 2>/dev/null || true
gsettings set org.gnome.desktop.session idle-delay 0 2>/dev/null || true
gsettings set org.gnome.desktop.screensaver lock-enabled false 2>/dev/null || true

# Launch Hermes Angel (Nous Hermes Light) cleanly once GNOME Shell settles
sleep 3
if ! pgrep -f "hermes-light" >/dev/null 2>&1; then
  nohup /usr/local/bin/hermes-angel >/tmp/hermes-angel-autostart.log 2>&1 &
fi
