#!/usr/bin/env bash
# Build custom Hermes Angel Rescue OS Live ISO (x86_64) layered cleanly on official Ubuntu 24.04.5 LTS.
#
# Architecture:
#   - Keeps official Ubuntu 24.04.5 kernel (vmlinuz), initrd, Secure Boot EFI partition,
#     and untouched squashfs layers: minimal -> minimal.standard -> minimal.standard.live
#   - Builds a crisp 4th squashfs layer: minimal.standard.live.angel.squashfs containing:
#       * Pre-extracted official Nous Hermes Light x86_64 (launches in <1.5s, zero FUSE)
#       * Pinned cua-driver v0.82.1 & ripgrep v15.2.0
#       * Curated rescue apt packages + missing transitive deps (computed against base manifests)
#       * Hermes Angel branding (dark mode, custom wallpaper, desktop shortcuts, autostart,
#         Ubuntu installer nag suppression, shared USB bridge, angel-diag & angel-rescue CLIs)
#   - Drops unused offline installer pool/ and non-English langpacks (~2 GB saved)
#   - Repacks hybrid UEFI + Secure Boot + Legacy BIOS ISO using exact Ubuntu 24.04.5 El Torito metadata
set -euo pipefail

ARCH="$(dpkg --print-architecture 2>/dev/null || uname -m)"
if [ "$ARCH" != "amd64" ]; then
  echo "FATAL: build-live-iso.sh must run in a linux/amd64 container (got '${ARCH}'). Build/run Docker with --platform=linux/amd64." >&2
  exit 1
fi

VERSIONS_FILE="${VERSIONS_FILE:-/work/versions.json}"
eval "$(python3 - "$VERSIONS_FILE" <<'PYEOF'
import json, shlex, sys
m = json.load(open(sys.argv[1], encoding="utf-8"))
vals = {
    "BASE_ISO": "/work/cache/" + m["ubuntu_iso"]["filename"],
    "APPIMAGE": "/work/cache/" + m["hermes_light"]["assets"]["linux-x64"]["filename"],
    "CUA_TAR": "/work/cache/" + m["tools"]["cua_driver"]["artifacts"]["linux-x64"]["filename"],
    "RG_TAR": "/work/cache/" + m["tools"]["ripgrep"]["artifacts"]["linux-x64"]["filename"],
    "HERMES_TAG": m["hermes_light"]["tag"],
    "HERMES_DISPLAY_VER": m["hermes_light"].get("display_version", m["hermes_light"]["version"]),
    "CUA_VER": m["tools"]["cua_driver"]["version"],
    "RG_VER": m["tools"]["ripgrep"]["version"],
}
for k, v in vals.items():
    print(f"{k}={shlex.quote(v)}")
PYEOF
)"
OUT_ISO="/work/build/Hermes-Angel-Live-x86_64.iso"

WORK="/tmp/angel-iso-work"
ISO_DIR="${WORK}/iso"
LAYER_DIR="${WORK}/angel-layer"
DEB_DIR="${WORK}/debs"
APP_TMP="${WORK}/appimage-extract"

rm -rf "$WORK"
mkdir -p "$ISO_DIR" "$LAYER_DIR" "$DEB_DIR" "$APP_TMP" /work/build

echo "=== [1/7] Extracting base ISO skeleton & core layers onto fast container FS ==="
# Extract everything EXCEPT heavy unused pool/, dists/, and non-English langpack squashfs files
xorriso -osirrox on -indev "$BASE_ISO" \
  -extract /boot "${ISO_DIR}/boot" \
  -extract /EFI "${ISO_DIR}/EFI" \
  -extract /.disk "${ISO_DIR}/.disk" \
  -extract /casper/vmlinuz "${ISO_DIR}/casper/vmlinuz" \
  -extract /casper/initrd "${ISO_DIR}/casper/initrd" \
  -extract /casper/minimal.squashfs "${ISO_DIR}/casper/minimal.squashfs" \
  -extract /casper/minimal.manifest "${ISO_DIR}/casper/minimal.manifest" \
  -extract /casper/minimal.standard.squashfs "${ISO_DIR}/casper/minimal.standard.squashfs" \
  -extract /casper/minimal.standard.manifest "${ISO_DIR}/casper/minimal.standard.manifest" \
  -extract /casper/minimal.standard.live.squashfs "${ISO_DIR}/casper/minimal.standard.live.squashfs" \
  -extract /casper/minimal.standard.live.manifest "${ISO_DIR}/casper/minimal.standard.live.manifest" \
  -extract /ubuntu "${ISO_DIR}/ubuntu" 2>&1 | tail -n 25

chmod -R u+w "${ISO_DIR}"

echo "=== [2/7] Extracting official Nous Hermes Light Linux x86_64 AppImage ==="
cp -f "$APPIMAGE" "${APP_TMP}/HermesLight.AppImage"
chmod +x "${APP_TMP}/HermesLight.AppImage"
(cd "$APP_TMP" && ./HermesLight.AppImage --appimage-extract >/dev/null)
mkdir -p "${LAYER_DIR}/opt/hermes-angel/hermes-light"
mv "${APP_TMP}/squashfs-root"/* "${LAYER_DIR}/opt/hermes-angel/hermes-light/"
chmod 0755 "${LAYER_DIR}/opt/hermes-angel/hermes-light/AppRun"

echo "=== [3/7] Staging pinned cua-driver v${CUA_VER} & ripgrep v${RG_VER} ==="
mkdir -p "${LAYER_DIR}/opt/hermes-angel/tools" "${LAYER_DIR}/usr/local/bin" "${WORK}/cua" "${WORK}/rg"
tar -xzf "$CUA_TAR" -C "${WORK}/cua"
CUA_BIN="$(find "${WORK}/cua" -maxdepth 4 -type f -name 'cua-driver' | head -n 1)"
if [ -z "$CUA_BIN" ] || [ ! -f "$CUA_BIN" ]; then
  echo "FATAL: Could not find cua-driver binary inside ${CUA_TAR}" >&2
  exit 1
fi
install -m 0755 "$CUA_BIN" "${LAYER_DIR}/opt/hermes-angel/tools/cua-driver"
install -m 0755 "$CUA_BIN" "${LAYER_DIR}/usr/local/bin/cua-driver"
printf '%s\n' "$CUA_VER" > "${LAYER_DIR}/opt/hermes-angel/tools/cua-driver.version"

tar -xzf "$RG_TAR" -C "${WORK}/rg"
RG_BIN="$(find "${WORK}/rg" -maxdepth 4 -type f -name 'rg' | head -n 1)"
if [ -z "$RG_BIN" ] || [ ! -f "$RG_BIN" ]; then
  echo "FATAL: Could not find rg binary inside ${RG_TAR}" >&2
  exit 1
fi
install -m 0755 "$RG_BIN" "${LAYER_DIR}/opt/hermes-angel/tools/rg"
install -m 0755 "$RG_BIN" "${LAYER_DIR}/usr/local/bin/rg"
cp -f "$RG_TAR" "${LAYER_DIR}/opt/hermes-angel/tools/ripgrep.tar.gz"
printf '%s\n' "$RG_VER" > "${LAYER_DIR}/opt/hermes-angel/tools/ripgrep.version"

echo "=== [4/7] Resolving & bundling curated Ubuntu 24.04 rescue packages ==="
apt-get update -qq

# Build set of packages ALREADY present in minimal + minimal.standard + minimal.standard.live
python3 - <<'PYEOF'
import re, subprocess
from pathlib import Path

iso_casper = Path("/tmp/angel-iso-work/iso/casper")
installed = set()
for mf in ("minimal.manifest", "minimal.standard.manifest", "minimal.standard.live.manifest"):
    text = (iso_casper / mf).read_text(encoding="utf-8", errors="ignore")
    for line in text.splitlines():
        if line.startswith(("+++", "---", "@@", " ", "-")):
            continue
        line = line.lstrip("+").strip()
        if not line or line.startswith("snap:"):
            continue
        pkg = line.split()[0].split(":")[0]
        installed.add(pkg)

wanted = [
    "smartmontools",
    "nvme-cli",
    "testdisk",
    "gddrescue",
    "hdparm",
    "lm-sensors",
    "lshw",
    "dmidecode",
    "exfatprogs",
    "chntpw",
    "gdisk",
    "memtester",
    "stress-ng",
    "inxi",
    "ethtool",
    "nmap",
    "mtr-tiny",
    "iperf3",
    "tcpdump",
    "net-tools",
    "bind9-dnsutils",
    "traceroute",
    "whois",
    "openssh-client",
    "wireguard-tools",
    "htop",
    "iotop-c",
    "tmux",
    "jq",
    "git",
    "libfuse2t64",
    "xdotool",
    "scrot",
    "tree",
    "unzip",
    "p7zip-full",
]

# Recursively resolve hard Depends/PreDepends via apt-cache
res = subprocess.run(
    ["apt-cache", "depends", "--recurse", "--no-recommends", "--no-suggests",
     "--no-conflicts", "--no-breaks", "--no-replaces", "--no-enhances", *wanted],
    capture_output=True, text=True, check=True,
)
needed = set(wanted)
for line in res.stdout.splitlines():
    m = re.match(r"^\s*\|?(?:PreDepends|Depends):\s*([a-z0-9][a-z0-9+.-]+)", line)
    if m:
        pkg = m.group(1).split(":")[0]
        if pkg not in installed:
            needed.add(pkg)

# Filter out virtual packages that apt-get download cannot fetch directly
final = sorted(p for p in needed if p not in installed)
print(f"[pkgs] Base ISO has {len(installed)} packages; fetching {len(final)} new rescue/dep packages")
Path("/tmp/angel-iso-work/pkg-list.txt").write_text("\n".join(final) + "\n")
PYEOF

cd "$DEB_DIR"
# Download each resolvable .deb (skip virtual names gracefully)
while IFS= read -r pkg; do
  [ -n "$pkg" ] || continue
  apt-get download "$pkg" >/dev/null 2>&1 || echo "  [skip virtual/unresolvable] $pkg"
done < /tmp/angel-iso-work/pkg-list.txt

DEB_COUNT="$(ls -1 "${DEB_DIR}"/*.deb 2>/dev/null | wc -l)"
if [ "$DEB_COUNT" -eq 0 ]; then
  echo "FATAL: Downloaded 0 .deb packages for Rescue OS!" >&2
  exit 1
fi
echo "[pkgs] Downloaded ${DEB_COUNT} .deb archives; extracting into angel layer..."
for deb in "${DEB_DIR}"/*.deb; do
  [ -f "$deb" ] || continue
  dpkg-deb -x "$deb" "$LAYER_DIR"
done

# dpkg-deb -x skips postinst update-alternatives; wire traceroute -> traceroute.db
if [ -f "${LAYER_DIR}/usr/bin/traceroute.db" ] && [ ! -e "${LAYER_DIR}/usr/bin/traceroute" ]; then
  ln -sf traceroute.db "${LAYER_DIR}/usr/bin/traceroute"
fi

# CRITICAL (Ubuntu 24.04 usr-merge): relocate any legacy /bin, /sbin, /lib, /lib64 files into /usr/*
# and remove top-level directories so the overlay layer NEVER shadows minimal.squashfs usr-merge symlinks!
for d in bin sbin lib lib64; do
  if [ -d "${LAYER_DIR}/${d}" ] && [ ! -L "${LAYER_DIR}/${d}" ]; then
    echo "[usr-merge] Relocating /${d} -> /usr/${d} inside angel overlay layer..."
    mkdir -p "${LAYER_DIR}/usr/${d}"
    cp -a "${LAYER_DIR}/${d}/." "${LAYER_DIR}/usr/${d}/"
    rm -rf "${LAYER_DIR}/${d}"
  fi
done

echo "=== [5/7] Installing Hermes Angel overlay, branding, services & CLI helpers ==="
# Stage static overlay with sanitized permissions (Windows Docker bind mounts expose 0777!)
OVERLAY_STAGE="${WORK}/overlay-stage"
rm -rf "$OVERLAY_STAGE"
mkdir -p "$OVERLAY_STAGE"
cp -r --no-preserve=mode,ownership /work/src/live-overlay/. "${OVERLAY_STAGE}/"
find "$OVERLAY_STAGE" -type d -exec chmod 0755 {} +
find "$OVERLAY_STAGE" -type f -exec chmod 0644 {} +
cp -r --no-preserve=ownership "${OVERLAY_STAGE}/." "${LAYER_DIR}/"
chmod 0755 "${LAYER_DIR}"
cat > "${LAYER_DIR}/etc/hermes-angel-release" <<EOF
HERMES_ANGEL_VERSION="1.0"
HERMES_ANGEL_BASE="Ubuntu 24.04.5 LTS"
HERMES_LIGHT_TAG="${HERMES_TAG}"
HERMES_LIGHT_VERSION="${HERMES_DISPLAY_VER}"
CUA_DRIVER_VERSION="${CUA_VER}"
RIPGREP_VERSION="${RG_VER}"
EOF
chmod 0644 "${LAYER_DIR}/etc/hermes-angel-release"

# Normalize line endings ONLY on text scripts/configs/desktop files (NEVER touch ELF binaries!)
for txt in \
  "${LAYER_DIR}/usr/local/bin/hermes-angel" \
  "${LAYER_DIR}/usr/local/bin/hermes-angel-session-start.sh" \
  "${LAYER_DIR}/usr/local/sbin/hermes-angel-live-init.sh" \
  "${LAYER_DIR}/etc/profile.d/hermes-angel-banner.sh" \
  "${LAYER_DIR}/etc/hermes-angel-release" \
  "${LAYER_DIR}/etc/systemd/system/hermes-angel-live-init.service" \
  "${LAYER_DIR}/etc/xdg/autostart/hermes-angel-session.desktop" \
  "${LAYER_DIR}/usr/share/applications/hermes-angel.desktop" \
  "${LAYER_DIR}/usr/share/glib-2.0/schemas/livecd-rootfs.gschema.override" \
  "${LAYER_DIR}/usr/share/glib-2.0/schemas/zz_99_hermes_angel.gschema.override" \
  "${LAYER_DIR}/opt/hermes-angel/desktop/"*.desktop; do
  [ -f "$txt" ] && sed -i 's/\r$//' "$txt"
done

# Install diagnostic, rescue & vault scripts + troubleshooting skill
install -m 0755 /work/src/diagnostics/angel-diag.sh "${LAYER_DIR}/usr/local/bin/angel-diag"
install -m 0755 /work/src/diagnostics/angel-rescue.sh "${LAYER_DIR}/usr/local/bin/angel-rescue"
install -m 0755 /work/src/vault/vault.sh "${LAYER_DIR}/usr/local/bin/angel-vault"
sed -i 's/\r$//' "${LAYER_DIR}/usr/local/bin/angel-diag" "${LAYER_DIR}/usr/local/bin/angel-rescue" "${LAYER_DIR}/usr/local/bin/angel-vault"
chmod 0755 "${LAYER_DIR}/usr/local/bin/hermes-angel" \
           "${LAYER_DIR}/usr/local/bin/hermes-angel-session-start.sh" \
           "${LAYER_DIR}/usr/local/sbin/hermes-angel-live-init.sh" \
           "${LAYER_DIR}/opt/hermes-angel/desktop/"*.desktop

mkdir -p "${LAYER_DIR}/usr/local/share/hermes-angel"
install -m 0644 /work/src/skills/hermes-angel-troubleshooter/SKILL.md "${LAYER_DIR}/usr/local/share/hermes-angel/SKILL.md"
install -m 0644 /work/src/README-USB.md "${LAYER_DIR}/usr/local/share/hermes-angel/README.md"

# Install wallpaper & app icon
mkdir -p "${LAYER_DIR}/usr/share/backgrounds" "${LAYER_DIR}/usr/share/icons/hicolor/256x256/apps"
install -m 0644 /work/build/branding/hermes-angel-wallpaper.png "${LAYER_DIR}/usr/share/backgrounds/hermes-angel-wallpaper.png"
install -m 0644 /work/build/branding/hermes-angel-icon.png "${LAYER_DIR}/usr/share/icons/hicolor/256x256/apps/hermes-angel.png"

# Enable hermes-angel-live-init.service on boot & mask Ubuntu installer + slow boot md5check
mkdir -p "${LAYER_DIR}/etc/systemd/system/multi-user.target.wants" "${LAYER_DIR}/etc/systemd/user"
ln -sf /etc/systemd/system/hermes-angel-live-init.service \
       "${LAYER_DIR}/etc/systemd/system/multi-user.target.wants/hermes-angel-live-init.service"
ln -sf /dev/null "${LAYER_DIR}/etc/systemd/user/ubuntu-desktop-installer.service"
ln -sf /dev/null "${LAYER_DIR}/etc/systemd/system/snap.ubuntu-desktop-bootstrap.subiquity-server.service"
ln -sf /dev/null "${LAYER_DIR}/etc/systemd/system/casper-md5check.service"

# Set hostname to hermes-angel
echo "hermes-angel" > "${LAYER_DIR}/etc/hostname"
chmod 0644 "${LAYER_DIR}/etc/hostname"

# Safety guard: assert usr-merge symlinks in minimal.squashfs cannot be shadowed
for d in bin sbin lib lib64; do
  if [ -e "${LAYER_DIR}/${d}" ]; then
    echo "FATAL: top-level /${d} exists in overlay layer and would shadow Ubuntu usr-merge symlink!" >&2
    exit 1
  fi
done

# Safety guard: ensure zero world-writable (o+w) files or dirs leaked into overlay layer
WORLD_WRITABLE="$(find "${LAYER_DIR}" ! -type l -perm -0002 | head -n 10 || true)"
if [ -n "$WORLD_WRITABLE" ]; then
  echo "FATAL: World-writable paths found in angel overlay layer:" >&2
  printf '%s\n' "$WORLD_WRITABLE" >&2
  exit 1
fi

echo "=== [6/7] Compressing minimal.standard.live.angel.squashfs (zstd) ==="
mksquashfs "$LAYER_DIR" "${ISO_DIR}/casper/minimal.standard.live.angel.squashfs" \
  -comp zstd -Xcompression-level 15 -all-root -noappend -processors "$(nproc)"
du -sh "${LAYER_DIR}" "${ISO_DIR}/casper/minimal.standard.live.angel.squashfs"

# Write custom Hermes Angel GRUB boot menus (both normal and loopback/Ventoy)
cat > "${ISO_DIR}/boot/grub/grub.cfg" <<'EOF'
set timeout=5
set default=0

loadfont unicode

set menu_color_normal=white/black
set menu_color_highlight=black/light-gray

menuentry "Hermes Angel Rescue OS (Persistent)" {
	set gfxpayload=keep
	linux	/casper/vmlinuz layerfs-path=minimal.standard.live.angel.squashfs persistent username=ubuntu hostname=hermes-angel quiet splash ---
	initrd	/casper/initrd
}
menuentry "Hermes Angel Rescue OS (Safe Graphics - nomodeset)" {
	set gfxpayload=keep
	linux	/casper/vmlinuz layerfs-path=minimal.standard.live.angel.squashfs persistent username=ubuntu hostname=hermes-angel nomodeset ---
	initrd	/casper/initrd
}
menuentry "Hermes Angel Rescue OS (Copy to RAM - Unplug USB after boot)" {
	set gfxpayload=keep
	linux	/casper/vmlinuz layerfs-path=minimal.standard.live.angel.squashfs toram nopersistent username=ubuntu hostname=hermes-angel quiet splash ---
	initrd	/casper/initrd
}
menuentry "Hermes Angel Rescue OS (Ephemeral / No Persistence)" {
	set gfxpayload=keep
	linux	/casper/vmlinuz layerfs-path=minimal.standard.live.angel.squashfs nopersistent username=ubuntu hostname=hermes-angel quiet splash ---
	initrd	/casper/initrd
}
grub_platform
if [ "$grub_platform" = "efi" ]; then
menuentry 'UEFI Firmware Settings' {
	fwsetup
}
else
menuentry 'Test memory (Memtest86+)' {
	linux16 /boot/memtest86+x64.bin
}
fi
EOF

cat > "${ISO_DIR}/boot/grub/loopback.cfg" <<'EOF'
set timeout=5
set default=0

menuentry "Hermes Angel Rescue OS (Persistent)" {
	set gfxpayload=keep
	linux	/casper/vmlinuz layerfs-path=minimal.standard.live.angel.squashfs persistent username=ubuntu hostname=hermes-angel iso-scan/filename=${iso_path} quiet splash ---
	initrd	/casper/initrd
}
menuentry "Hermes Angel Rescue OS (Safe Graphics - nomodeset)" {
	set gfxpayload=keep
	linux	/casper/vmlinuz layerfs-path=minimal.standard.live.angel.squashfs persistent username=ubuntu hostname=hermes-angel nomodeset iso-scan/filename=${iso_path} ---
	initrd	/casper/initrd
}
menuentry "Hermes Angel Rescue OS (Copy to RAM - Unplug USB after boot)" {
	set gfxpayload=keep
	linux	/casper/vmlinuz layerfs-path=minimal.standard.live.angel.squashfs toram nopersistent username=ubuntu hostname=hermes-angel iso-scan/filename=${iso_path} quiet splash ---
	initrd	/casper/initrd
}
menuentry "Hermes Angel Rescue OS (Ephemeral / No Persistence)" {
	set gfxpayload=keep
	linux	/casper/vmlinuz layerfs-path=minimal.standard.live.angel.squashfs nopersistent username=ubuntu hostname=hermes-angel iso-scan/filename=${iso_path} quiet splash ---
	initrd	/casper/initrd
}
EOF

echo "Ubuntu 24.04.5 LTS - Hermes Angel Rescue OS 1.0 (Nous Hermes Light) - amd64" > "${ISO_DIR}/.disk/info"

echo "=== [7/7] Repacking hybrid UEFI + Secure Boot + BIOS ISO with xorriso ==="
# Dynamically locate & extract the EFI System Partition (EF00) from the base Ubuntu ISO
read -r EFI_START EFI_COUNT < <(
  sgdisk -p "$BASE_ISO" 2>/dev/null | awk '$6 == "EF00" { print $2, ($3 - $2 + 1); exit }'
)
if [ -z "${EFI_START:-}" ] || [ -z "${EFI_COUNT:-}" ]; then
  echo "FATAL: Could not locate EF00 EFI System Partition in ${BASE_ISO}" >&2
  exit 1
fi
echo "[efi] Extracting EF00 partition (start=${EFI_START}, sectors=${EFI_COUNT})..."
dd if="$BASE_ISO" bs=512 skip="$EFI_START" count="$EFI_COUNT" of="${WORK}/efi.img" status=none
mdir -i "${WORK}/efi.img" ::/EFI/BOOT >/dev/null || { echo "FATAL: Extracted efi.img has no /EFI/BOOT directory!" >&2; exit 1; }

TMP_ISO="${WORK}/Hermes-Angel-Live-x86_64.iso"
xorriso -as mkisofs \
  -r -V 'HERMES_ANGEL_LIVE' \
  -o "$TMP_ISO" \
  --grub2-mbr --interval:local_fs:0s-15s:zero_mbrpt,zero_gpt:"$BASE_ISO" \
  --protective-msdos-label \
  -partition_cyl_align off \
  -partition_offset 16 \
  --mbr-force-bootable \
  -append_partition 2 28732ac11ff8d211ba4b00a0c93ec93b "${WORK}/efi.img" \
  -appended_part_as_gpt \
  -iso_mbr_part_type a2a0d0ebe5b9334487c068b6b72699c7 \
  -c '/boot.catalog' \
  -b '/boot/grub/i386-pc/eltorito.img' \
  -no-emul-boot -boot-load-size 4 -boot-info-table --grub2-boot-info \
  -eltorito-alt-boot \
  -e '--interval:appended_partition_2:::' \
  -no-emul-boot \
  "$ISO_DIR"

echo "=== Verifying built ISO El Torito & GPT boot headers ==="
xorriso -indev "$TMP_ISO" -report_el_torito plain 2>&1 | tail -n 20

echo "=== Copying final ISO to ${OUT_ISO} ==="
cp -f "$TMP_ISO" "$OUT_ISO"
ls -lh "$OUT_ISO"
rm -rf "$WORK"
echo "=== HERMES ANGEL LIVE ISO BUILD COMPLETE! ==="
