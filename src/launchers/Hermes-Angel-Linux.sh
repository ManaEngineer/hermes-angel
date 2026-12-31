#!/usr/bin/env bash
# Hermes Angel — Portable Linux Launcher for Nous Hermes Light
# Handles exFAT noexec mounts, missing libfuse2, Ubuntu 24.04 AppArmor userns restrictions,
# and pre-stages cua-driver, ripgrep, and angel-diag cleanly without installing onto the host.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -d "${SCRIPT_DIR}/HermesAngel" ]; then
  USB_ROOT="${SCRIPT_DIR}"
  ANGEL_DIR="${SCRIPT_DIR}/HermesAngel"
else
  ANGEL_DIR="${SCRIPT_DIR}"
  USB_ROOT="$(dirname "${SCRIPT_DIR}")"
fi

UNAME_M="$(uname -m)"
case "$UNAME_M" in
  x86_64|amd64) ARCH="linux-x64"; APPIMAGE_NAME="HermesLight-x86_64.AppImage" ;;
  aarch64|arm64) ARCH="linux-arm64"; APPIMAGE_NAME="HermesLight-arm64.AppImage" ;;
  *) echo "[Hermes Angel] Unsupported Linux architecture: $UNAME_M" >&2; exit 1 ;;
esac

APPIMAGE="${ANGEL_DIR}/bin/${ARCH}/${APPIMAGE_NAME}"
if [ ! -f "$APPIMAGE" ]; then
  echo "[Hermes Angel] ERROR: AppImage not found at ${APPIMAGE}" >&2
  exit 1
fi

HERMES_HOME_DIR="${ANGEL_DIR}/data/hermes-home"
USER_DATA_DIR="${ANGEL_DIR}/data/user-data/${ARCH}"
REPORTS_DIR="${ANGEL_DIR}/reports"
mkdir -p "$HERMES_HOME_DIR" "$USER_DATA_DIR" "$REPORTS_DIR"

# Stage runtime executables into /tmp if USB is mounted noexec or exFAT lacks +x permissions
RUNTIME_TMP="/tmp/hermes-angel-runtime-${UID:-0}"
BIN_TMP="${RUNTIME_TMP}/bin"
mkdir -p "$RUNTIME_TMP" "$BIN_TMP"

# Stage diagnostic scripts with executable permissions
cp -f "${ANGEL_DIR}/diagnostics/angel-diag.sh" "${BIN_TMP}/angel-diag"
chmod +x "${BIN_TMP}/angel-diag"
if [ -f "${ANGEL_DIR}/diagnostics/angel-rescue.sh" ]; then
  cp -f "${ANGEL_DIR}/diagnostics/angel-rescue.sh" "${BIN_TMP}/angel-rescue"
  chmod +x "${BIN_TMP}/angel-rescue"
fi

# Stage pre-bundled cua-driver & ripgrep binaries into executable temp dir (exFAT safe; version-agnostic)
CUA_SRC="$(find "${ANGEL_DIR}/tools/${ARCH}" -maxdepth 2 -type f -name 'cua-driver' 2>/dev/null | sort -r | head -n 1 || true)"
if [ -n "$CUA_SRC" ] && { [ ! -x "${BIN_TMP}/cua-driver" ] || ! cmp -s "$CUA_SRC" "${BIN_TMP}/cua-driver"; }; then
  cp -f "$CUA_SRC" "${BIN_TMP}/cua-driver"
  chmod +x "${BIN_TMP}/cua-driver"
fi
RG_SRC="$(find "${ANGEL_DIR}/tools/${ARCH}" -maxdepth 2 -type f -name 'rg' 2>/dev/null | sort -r | head -n 1 || true)"
if [ -n "$RG_SRC" ] && { [ ! -x "${BIN_TMP}/rg" ] || ! cmp -s "$RG_SRC" "${BIN_TMP}/rg"; }; then
  cp -f "$RG_SRC" "${BIN_TMP}/rg"
  chmod +x "${BIN_TMP}/rg"
fi

# Also ensure AppImage is executable (copy to /tmp if USB is noexec/exFAT)
RUN_APPIMAGE="$APPIMAGE"
if [ ! -x "$APPIMAGE" ] || mount | grep -F " $(df -P "$APPIMAGE" | awk 'NR==2{print $6}') " | grep -q "noexec"; then
  RUN_APPIMAGE="${RUNTIME_TMP}/${APPIMAGE_NAME}"
  if [ ! -x "$RUN_APPIMAGE" ] || [ "$(stat -c%s "$RUN_APPIMAGE" 2>/dev/null || echo 0)" != "$(stat -c%s "$APPIMAGE")" ]; then
    echo "[Hermes Angel] Staging AppImage to ${RUNTIME_TMP} (USB is mounted noexec/exFAT)..."
    cp -f "$APPIMAGE" "$RUN_APPIMAGE"
    chmod +x "$RUN_APPIMAGE"
  fi
fi

# Detect whether FUSE2 is available; fall back seamlessly to --appimage-extract-and-run
USE_EXTRACT=0
if [ ! -e /dev/fuse ] || ! ldconfig -p 2>/dev/null | grep -q "libfuse.so.2"; then
  USE_EXTRACT=1
fi

export HERMES_HOME="$HERMES_HOME_DIR"
export HERMES_DESKTOP_USER_DATA_DIR="$USER_DATA_DIR"
export HERMES_DESKTOP_TMPDIR="${RUNTIME_TMP}/tmp"
export ANGEL_USB_ROOT="$USB_ROOT"
export ANGEL_REPORTS_DIR="$REPORTS_DIR"
export ANGEL_MODE="portable-linux-${ARCH}"
export PATH="${BIN_TMP}:${PATH}"
mkdir -p "$HERMES_DESKTOP_TMPDIR"

EXTRA_ARGS=("--no-sandbox" "--user-data-dir=${USER_DATA_DIR}")
for arg in "$@"; do
  if [ "$arg" = "--safe-gpu" ]; then
    export HERMES_DESKTOP_DISABLE_GPU=1
    EXTRA_ARGS+=("--disable-gpu")
  else
    EXTRA_ARGS+=("$arg")
  fi
done

echo "====================================================="
echo "  HERMES ANGEL  |  Portable Nous Hermes Light (${ARCH})"
echo "====================================================="
echo "  USB Root:     ${USB_ROOT}"
echo "  HERMES_HOME:  ${HERMES_HOME}"
echo "  UserData:     ${HERMES_DESKTOP_USER_DATA_DIR}"
echo "  Reports Dir:  ${ANGEL_REPORTS_DIR}"
echo "  FUSE Mode:    $([ "$USE_EXTRACT" -eq 0 ] && echo 'Native FUSE2' || echo 'Extract-and-Run (FUSE-free)')"
echo "-----------------------------------------------------"

if [ "$USE_EXTRACT" -eq 1 ]; then
  exec "$RUN_APPIMAGE" --appimage-extract-and-run "${EXTRA_ARGS[@]}"
else
  exec "$RUN_APPIMAGE" "${EXTRA_ARGS[@]}"
fi
