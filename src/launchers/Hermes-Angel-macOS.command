#!/usr/bin/env bash
# Hermes Angel — Portable macOS (Apple Silicon) Launcher for Nous Hermes Light
# Extracts the signed/notarized .app from zip via ditto into /tmp (preserving macOS
# framework symlinks and signatures off exFAT), while keeping all user state on USB.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -d "${SCRIPT_DIR}/HermesAngel" ]; then
  USB_ROOT="${SCRIPT_DIR}"
  ANGEL_DIR="${SCRIPT_DIR}/HermesAngel"
else
  ANGEL_DIR="${SCRIPT_DIR}"
  USB_ROOT="$(dirname "${SCRIPT_DIR}")"
fi

if [ "$(uname -m)" != "arm64" ]; then
  echo "[Hermes Angel] NOTE: Official Hermes Light macOS bundle targets Apple Silicon (arm64)." >&2
fi

ZIP_PATH="${ANGEL_DIR}/bin/mac-arm64/HermesLight-mac-arm64.zip"
if [ ! -f "$ZIP_PATH" ]; then
  echo "[Hermes Angel] ERROR: macOS archive not found at ${ZIP_PATH}" >&2
  exit 1
fi

HERMES_HOME_DIR="${ANGEL_DIR}/data/hermes-home"
USER_DATA_DIR="${ANGEL_DIR}/data/user-data/mac-arm64"
REPORTS_DIR="${ANGEL_DIR}/reports"
mkdir -p "$HERMES_HOME_DIR" "$USER_DATA_DIR" "$REPORTS_DIR"

RUNTIME_TMP="/tmp/hermes-angel-mac-${UID:-0}"
BIN_TMP="${RUNTIME_TMP}/bin"
APP_STAGE="${RUNTIME_TMP}/app"
mkdir -p "$RUNTIME_TMP" "$BIN_TMP" "$APP_STAGE"

# Stage diagnostic helper
cp -f "${ANGEL_DIR}/diagnostics/angel-diag.sh" "${BIN_TMP}/angel-diag"
chmod +x "${BIN_TMP}/angel-diag"

# Stage pre-bundled ripgrep & cua-driver (preserving .app bundle symlinks off exFAT; version-agnostic)
RG_TAR="$(find "${ANGEL_DIR}/tools/mac-arm64" -maxdepth 1 -type f -name 'ripgrep-*-darwin.tar.gz' 2>/dev/null | sort -r | head -n 1 || true)"
RG_STAMP="${RUNTIME_TMP}/.rg-src"
if [ -n "$RG_TAR" ] && { [ ! -x "${BIN_TMP}/rg" ] || [ "$(cat "$RG_STAMP" 2>/dev/null || true)" != "$(basename "$RG_TAR")" ]; }; then
  tar -xzf "$RG_TAR" -C "$RUNTIME_TMP" --strip-components=1 --include='*/rg' 2>/dev/null || \
    tar -xzf "$RG_TAR" -C "$RUNTIME_TMP" --strip-components=1
  if [ -f "${RUNTIME_TMP}/rg" ]; then
    mv -f "${RUNTIME_TMP}/rg" "${BIN_TMP}/rg"
    chmod +x "${BIN_TMP}/rg"
    basename "$RG_TAR" > "$RG_STAMP"
  fi
fi

CUA_TAR="$(find "${ANGEL_DIR}/tools/mac-arm64" -maxdepth 1 -type f -name 'cua-driver-rs-*-darwin-universal.tar.gz' 2>/dev/null | sort -r | head -n 1 || true)"
CUA_STAGE="${RUNTIME_TMP}/cua-driver"
CUA_STAMP="${RUNTIME_TMP}/.cua-src"
if [ -n "$CUA_TAR" ] && { [ ! -L "${BIN_TMP}/cua-driver" ] || [ "$(cat "$CUA_STAMP" 2>/dev/null || true)" != "$(basename "$CUA_TAR")" ]; }; then
  rm -rf "$CUA_STAGE"
  mkdir -p "$CUA_STAGE"
  tar -xzf "$CUA_TAR" -C "$CUA_STAGE"
  if [ -d "${CUA_STAGE}/CuaDriver.app/Contents/MacOS" ]; then
    ln -sf "${CUA_STAGE}/CuaDriver.app/Contents/MacOS/cua-driver" "${BIN_TMP}/cua-driver"
    basename "$CUA_TAR" > "$CUA_STAMP"
  fi
fi

# Extract signed macOS .app using ditto (auto-refreshes when USB zip is updated)
ZIP_SIG="$(stat -f '%z:%m' "$ZIP_PATH" 2>/dev/null || wc -c < "$ZIP_PATH")"
APP_STAMP="${RUNTIME_TMP}/.app-zip-sig"
APP_BUNDLE="$(find "$APP_STAGE" -maxdepth 2 -name "*.app" -type d 2>/dev/null | head -n 1 || true)"
if [ -z "$APP_BUNDLE" ] || [ "$(cat "$APP_STAMP" 2>/dev/null || true)" != "$ZIP_SIG" ]; then
  echo "[Hermes Angel] Extracting signed Hermes Light macOS bundle into ${APP_STAGE} (~2s)..."
  rm -rf "$APP_STAGE"
  mkdir -p "$APP_STAGE"
  ditto -xk "$ZIP_PATH" "$APP_STAGE"
  APP_BUNDLE="$(find "$APP_STAGE" -maxdepth 2 -name "*.app" -type d | head -n 1)"
  printf '%s\n' "$ZIP_SIG" > "$APP_STAMP"
fi

APP_EXEC="$(find "${APP_BUNDLE}/Contents/MacOS" -maxdepth 1 -type f -perm +111 | head -n 1)"

export HERMES_HOME="$HERMES_HOME_DIR"
export HERMES_DESKTOP_USER_DATA_DIR="$USER_DATA_DIR"
export HERMES_DESKTOP_TMPDIR="${RUNTIME_TMP}/tmp"
export ANGEL_USB_ROOT="$USB_ROOT"
export ANGEL_REPORTS_DIR="$REPORTS_DIR"
export ANGEL_MODE="portable-macos-arm64"
export PATH="${BIN_TMP}:${PATH}"
mkdir -p "$HERMES_DESKTOP_TMPDIR"

echo "====================================================="
echo "  HERMES ANGEL  |  Portable Nous Hermes Light (macOS)"
echo "====================================================="
echo "  USB Root:     ${USB_ROOT}"
echo "  HERMES_HOME:  ${HERMES_HOME}"
echo "  UserData:     ${HERMES_DESKTOP_USER_DATA_DIR}"
echo "  Reports Dir:  ${ANGEL_REPORTS_DIR}"
echo "-----------------------------------------------------"

exec "$APP_EXEC" "--user-data-dir=${USER_DATA_DIR}" "$@"
