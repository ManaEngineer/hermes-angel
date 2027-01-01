#!/usr/bin/env bash
# Hermes Angel — Portable macOS (Apple Silicon) Launcher for Nous Hermes Light
# Extracts the signed/notarized .app from zip via ditto into /tmp (preserving macOS
# framework symlinks and signatures off exFAT), supports passphrase-locked Credential Vault
# and --ephemeral zero-login mode, while keeping all user state on USB.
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

EPHEMERAL=0
PASS_ARGS=()
for arg in "$@"; do
  if [ "$arg" = "--ephemeral" ]; then
    EPHEMERAL=1
  else
    PASS_ARGS+=("$arg")
  fi
done

BASE_HERMES_HOME="${ANGEL_DIR}/data/hermes-home"
BASE_USER_DATA="${ANGEL_DIR}/data/user-data/mac-arm64"
REPORTS_DIR="${ANGEL_DIR}/reports"
mkdir -p "$BASE_HERMES_HOME" "$BASE_USER_DATA" "$REPORTS_DIR"

RUNTIME_TMP="/tmp/hermes-angel-mac-${UID:-0}"
BIN_TMP="${RUNTIME_TMP}/bin"
APP_STAGE="${RUNTIME_TMP}/app"
mkdir -p "$RUNTIME_TMP" "$BIN_TMP" "$APP_STAGE"

# Stage diagnostic & vault helpers
cp -f "${ANGEL_DIR}/diagnostics/angel-diag.sh" "${BIN_TMP}/angel-diag"
chmod +x "${BIN_TMP}/angel-diag"
VAULT_BIN="${BIN_TMP}/angel-vault"
if [ -f "${ANGEL_DIR}/vault/vault.sh" ]; then
  cp -f "${ANGEL_DIR}/vault/vault.sh" "$VAULT_BIN"
  chmod +x "$VAULT_BIN"
fi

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

# Vault / Ephemeral session isolation (plaintext token NEVER touches USB!)
SESSION_TMP=""
VAULT_ACTIVE=0
VAULT_PASS=""
VAULT_FILE="${BASE_HERMES_HOME}/gateway-connection-tokens.json.vault"
INIT_TOK_HASH=""

cleanup_session() {
  if [ "$VAULT_ACTIVE" -eq 1 ] && [ -n "$SESSION_TMP" ]; then
    local sess_tok="${SESSION_TMP}/hermes-home/gateway-connection-tokens.json"
    if [ -f "$sess_tok" ]; then
      local after_hash
      after_hash="$(shasum -a 256 "$sess_tok" 2>/dev/null | awk '{print $1}' || true)"
      if [ -n "$after_hash" ] && [ "$after_hash" != "$INIT_TOK_HASH" ]; then
        echo "[Hermes Angel Vault] Re-encrypting refreshed login back to USB vault..."
        "$VAULT_BIN" encrypt --in "$sess_tok" --out "$VAULT_FILE" --pass-fd 3 3<<<"$VAULT_PASS" || true
      fi
      dd if=/dev/zero of="$sess_tok" bs=1 count="$(wc -c < "$sess_tok" 2>/dev/null || echo 0)" conv=notrunc 2>/dev/null || true
      rm -f "$sess_tok"
    fi
    for cfg in gateway-connections.json ui-preferences.json; do
      [ -f "${SESSION_TMP}/hermes-home/${cfg}" ] && cp -f "${SESSION_TMP}/hermes-home/${cfg}" "${BASE_HERMES_HOME}/${cfg}" 2>/dev/null || true
    done
    VAULT_PASS=""
    echo "[Hermes Angel Vault] Session wiped; encrypted vault remains locked on USB."
  fi
  if [ -n "$SESSION_TMP" ] && [ -d "$SESSION_TMP" ]; then
    rm -rf "$SESSION_TMP"
  fi
}

PLAIN_TOKEN="${BASE_HERMES_HOME}/gateway-connection-tokens.json"
DISMISS_MARKER="${BASE_HERMES_HOME}/.vault-prompt-dismissed"

# Friendly ONE-TIME offer after first sign-in to protect the saved login
if [ "$EPHEMERAL" -eq 0 ] && [ ! -f "$VAULT_FILE" ] && [ -f "$PLAIN_TOKEN" ] && [ ! -f "$DISMISS_MARKER" ] && [ -x "$VAULT_BIN" ] && [ -t 0 ]; then
  echo "====================================================="
  echo "  HERMES ANGEL  |  Protect Your Saved Login?"
  echo "====================================================="
  echo "  Your Hermes Cloud login is saved on this USB."
  echo "  Lock it with a passphrase in case this USB is ever lost?"
  echo ""
  read -r -p "  [L] Lock with passphrase  /  [K] Keep instant launch (don't ask again): " ans </dev/tty
  case "${ans:-K}" in
    [Ll]*)
      "$VAULT_BIN" lock --hermes-home "$BASE_HERMES_HOME" || true
      ;;
    [Kk]*)
      printf 'dismissed\n' > "$DISMISS_MARKER"
      ;;
  esac
fi

if [ "$EPHEMERAL" -eq 0 ] && [ -f "$VAULT_FILE" ] && [ -x "$VAULT_BIN" ]; then
  umask 077
  SESSION_TMP="$(mktemp -d /tmp/hermes-angel-vault-XXXXXX)"
  HERMES_HOME_DIR="${SESSION_TMP}/hermes-home"
  USER_DATA_DIR="$BASE_USER_DATA"
  mkdir -p "$HERMES_HOME_DIR"
  for cfg in gateway-connections.json ui-preferences.json; do
    [ -f "${BASE_HERMES_HOME}/${cfg}" ] && cp -f "${BASE_HERMES_HOME}/${cfg}" "${HERMES_HOME_DIR}/${cfg}"
  done
  mkdir -p "${BASE_HERMES_HOME}/logs" "${BASE_HERMES_HOME}/desktop-plugins"
  ln -s "${BASE_HERMES_HOME}/logs" "${HERMES_HOME_DIR}/logs"
  ln -s "${BASE_HERMES_HOME}/desktop-plugins" "${HERMES_HOME_DIR}/desktop-plugins"
  trap cleanup_session EXIT INT TERM

  echo "====================================================="
  echo "  HERMES ANGEL  |  Unlock Saved Login"
  echo "====================================================="
  unlocked=0
  for attempt in 1 2 3; do
    read -r -s -p "Enter passphrase (attempt ${attempt}/3, or press Enter for Guest): " VAULT_PASS </dev/tty
    printf '\n' >/dev/tty
    if [ -z "$VAULT_PASS" ]; then
      rm -rf "$SESSION_TMP"
      SESSION_TMP=""
      EPHEMERAL=1
      unlocked=1
      break
    fi
    set +e
    "$VAULT_BIN" decrypt --in "$VAULT_FILE" --out "${HERMES_HOME_DIR}/gateway-connection-tokens.json" --pass-fd 3 3<<<"$VAULT_PASS"
    rc=$?
    set -e
    if [ "$rc" -eq 0 ]; then
      chmod 600 "${HERMES_HOME_DIR}/gateway-connection-tokens.json"
      INIT_TOK_HASH="$(shasum -a 256 "${HERMES_HOME_DIR}/gateway-connection-tokens.json" | awk '{print $1}')"
      VAULT_ACTIVE=1
      unlocked=1
      break
    elif [ "$rc" -eq 10 ]; then
      echo "  Wrong passphrase — try again." >&2
    else
      echo "  Vault unlock error (code ${rc})." >&2
      exit 1
    fi
  done
  if [ "$unlocked" -ne 1 ]; then
    echo "[Hermes Angel] Too many failed attempts." >&2
    exit 1
  fi
fi

if [ "$EPHEMERAL" -eq 1 ]; then
  umask 077
  SESSION_TMP="$(mktemp -d /tmp/hermes-angel-ephem-XXXXXX)"
  HERMES_HOME_DIR="${SESSION_TMP}/hermes-home"
  USER_DATA_DIR="${SESSION_TMP}/user-data"
  mkdir -p "$HERMES_HOME_DIR" "$USER_DATA_DIR"
  printf '{"on":false,"migrated":true}\n' > "${USER_DATA_DIR}/secure-token-storage.json"
  trap cleanup_session EXIT INT TERM
elif [ "$VAULT_ACTIVE" -ne 1 ]; then
  HERMES_HOME_DIR="$BASE_HERMES_HOME"
  USER_DATA_DIR="$BASE_USER_DATA"
fi

export HERMES_HOME="$HERMES_HOME_DIR"
export HERMES_DESKTOP_USER_DATA_DIR="$USER_DATA_DIR"
export HERMES_DESKTOP_TMPDIR="${RUNTIME_TMP}/tmp"
export ANGEL_USB_ROOT="$USB_ROOT"
export ANGEL_REPORTS_DIR="$REPORTS_DIR"
export ANGEL_MODE="$( [ "$EPHEMERAL" -eq 1 ] && echo "ephemeral-macos-arm64" || echo "portable-macos-arm64" )"
export PATH="${BIN_TMP}:${PATH}"
mkdir -p "$HERMES_DESKTOP_TMPDIR"

echo "====================================================="
echo "  HERMES ANGEL  |  Portable Nous Hermes Light (macOS)"
echo "====================================================="
echo "  USB Root:     ${USB_ROOT}"
echo "  HERMES_HOME:  ${HERMES_HOME}"
echo "  UserData:     ${HERMES_DESKTOP_USER_DATA_DIR}"
echo "  Reports Dir:  ${ANGEL_REPORTS_DIR}"
echo "  Vault Mode:   $([ "$EPHEMERAL" -eq 1 ] && echo 'EPHEMERAL (no saved login)' || { [ "$VAULT_ACTIVE" -eq 1 ] && echo 'UNLOCKED (auto-relocks on exit)' || echo 'Standard'; })"
echo "-----------------------------------------------------"

if [ "$VAULT_ACTIVE" -eq 1 ] || [ "$EPHEMERAL" -eq 1 ]; then
  "$APP_EXEC" "--user-data-dir=${USER_DATA_DIR}" "${PASS_ARGS[@]}"
else
  exec "$APP_EXEC" "--user-data-dir=${USER_DATA_DIR}" "${PASS_ARGS[@]}"
fi
