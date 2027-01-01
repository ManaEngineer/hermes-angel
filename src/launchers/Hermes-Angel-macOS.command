#!/usr/bin/env bash
# Hermes Angel — Portable macOS (Apple Silicon) Launcher for Nous Hermes Light
# Compatible with stock macOS Bash 3.2.57 (no empty-array set -u crashes, no /tmp here-strings).
# Uses macOS native /usr/bin/tar, /usr/bin/stat, PlistBuddy, and per-user TMPDIR staging.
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
for arg; do
  if [ "$arg" = "--ephemeral" ]; then
    EPHEMERAL=1
  elif [ "$arg" = "--safe-gpu" ]; then
    export HERMES_DESKTOP_DISABLE_GPU=1
    PASS_ARGS+=("--disable-gpu")
  else
    PASS_ARGS+=("$arg")
  fi
done

BASE_HERMES_HOME="${ANGEL_DIR}/data/hermes-home"
BASE_USER_DATA="${ANGEL_DIR}/data/user-data/mac-arm64"
REPORTS_DIR="${ANGEL_DIR}/reports"
mkdir -p "$BASE_HERMES_HOME" "$BASE_USER_DATA" "$REPORTS_DIR"

# Safe private per-user runtime staging (macOS TMPDIR is already per-user /var/folders/...)
umask 077
USER_TMP_ROOT="${TMPDIR:-/tmp}"
USER_TMP_ROOT="${USER_TMP_ROOT%/}"
RUNTIME_BASE="${USER_TMP_ROOT}/hermes-angel-mac-${UID:-$(id -u)}"
if [ -e "$RUNTIME_BASE" ] && { [ -L "$RUNTIME_BASE" ] || [ ! -d "$RUNTIME_BASE" ] || [ ! -O "$RUNTIME_BASE" ]; }; then
  RUNTIME_TMP="$(mktemp -d "${USER_TMP_ROOT}/hermes-angel-mac-XXXXXX")"
else
  mkdir -p -m 700 "$RUNTIME_BASE"
  chmod 700 "$RUNTIME_BASE"
  RUNTIME_TMP="$RUNTIME_BASE"
fi
BIN_TMP="${RUNTIME_TMP}/bin"
APP_STAGE="${RUNTIME_TMP}/app"
mkdir -p -m 700 "$BIN_TMP" "$APP_STAGE"

# Stage diagnostic & vault helpers
cp -f "${ANGEL_DIR}/diagnostics/angel-diag.sh" "${BIN_TMP}/angel-diag"
chmod 700 "${BIN_TMP}/angel-diag"
VAULT_BIN="${BIN_TMP}/angel-vault"
if [ -f "${ANGEL_DIR}/vault/vault.sh" ]; then
  cp -f "${ANGEL_DIR}/vault/vault.sh" "$VAULT_BIN"
  chmod 700 "$VAULT_BIN"
fi

# Stage pre-bundled ripgrep & cua-driver using stock macOS /usr/bin/tar (immune to Homebrew GNU tar!)
RG_TAR="$(find "${ANGEL_DIR}/tools/mac-arm64" -maxdepth 1 -type f -name 'ripgrep-*-darwin.tar.gz' 2>/dev/null | sort -r | head -n 1 || true)"
RG_STAMP="${RUNTIME_TMP}/.rg-src"
if [ -n "$RG_TAR" ] && { [ ! -x "${BIN_TMP}/rg" ] || [ "$(cat "$RG_STAMP" 2>/dev/null || true)" != "$(basename "$RG_TAR")" ]; }; then
  RG_TMP="${RUNTIME_TMP}/rg-extract"
  rm -rf "$RG_TMP" && mkdir -p -m 700 "$RG_TMP"
  /usr/bin/tar -xzf "$RG_TAR" -C "$RG_TMP"
  RG_FOUND="$(find "$RG_TMP" -maxdepth 3 -type f -name 'rg' | head -n 1 || true)"
  if [ -n "$RG_FOUND" ]; then
    cp -f "$RG_FOUND" "${BIN_TMP}/rg"
    chmod 700 "${BIN_TMP}/rg"
    basename "$RG_TAR" > "$RG_STAMP"
  fi
  rm -rf "$RG_TMP"
fi

CUA_TAR="$(find "${ANGEL_DIR}/tools/mac-arm64" -maxdepth 1 -type f -name 'cua-driver-rs-*-darwin-universal.tar.gz' 2>/dev/null | sort -r | head -n 1 || true)"
CUA_STAGE="${RUNTIME_TMP}/cua-driver"
CUA_STAMP="${RUNTIME_TMP}/.cua-src"
if [ -n "$CUA_TAR" ] && { [ ! -x "${BIN_TMP}/cua-driver" ] || [ "$(cat "$CUA_STAMP" 2>/dev/null || true)" != "$(basename "$CUA_TAR")" ]; }; then
  rm -rf "$CUA_STAGE"
  mkdir -p -m 700 "$CUA_STAGE"
  /usr/bin/tar -xzf "$CUA_TAR" -C "$CUA_STAGE"
  CUA_FOUND="$(find "$CUA_STAGE" -maxdepth 5 -type f -path '*/CuaDriver.app/Contents/MacOS/cua-driver' | head -n 1 || true)"
  if [ -n "$CUA_FOUND" ]; then
    ln -sf "$CUA_FOUND" "${BIN_TMP}/cua-driver"
    basename "$CUA_TAR" > "$CUA_STAMP"
  fi
fi

# Extract signed macOS .app using ditto (auto-refreshes when USB zip is updated; uses /usr/bin/stat)
ZIP_SIG="$(/usr/bin/stat -f '%z:%m' "$ZIP_PATH" 2>/dev/null || wc -c < "$ZIP_PATH")"
APP_STAMP="${RUNTIME_TMP}/.app-zip-sig"
APP_BUNDLE="$(find "$APP_STAGE" -maxdepth 2 -name "*.app" -type d 2>/dev/null | head -n 1 || true)"
if [ -z "$APP_BUNDLE" ] || [ "$(cat "$APP_STAMP" 2>/dev/null || true)" != "$ZIP_SIG" ]; then
  echo "[Hermes Angel] Extracting signed Hermes Light macOS bundle into ${APP_STAGE} (~2s)..."
  rm -rf "$APP_STAGE"
  mkdir -p -m 700 "$APP_STAGE"
  ditto -xk "$ZIP_PATH" "$APP_STAGE"
  APP_BUNDLE="$(find "$APP_STAGE" -maxdepth 2 -name "*.app" -type d | head -n 1 || true)"
  printf '%s\n' "$ZIP_SIG" > "$APP_STAMP"
fi

if [ -z "$APP_BUNDLE" ]; then
  echo "[Hermes Angel] ERROR: Could not find .app bundle inside ${ZIP_PATH}" >&2
  exit 1
fi

# Read CFBundleExecutable authoritatively (avoids GNU/BSD find -perm +111 incompatibility)
EXEC_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "${APP_BUNDLE}/Contents/Info.plist" 2>/dev/null || true)"
if [ -n "$EXEC_NAME" ] && [ -x "${APP_BUNDLE}/Contents/MacOS/${EXEC_NAME}" ]; then
  APP_EXEC="${APP_BUNDLE}/Contents/MacOS/${EXEC_NAME}"
else
  APP_EXEC="$(find "${APP_BUNDLE}/Contents/MacOS" -maxdepth 1 -type f | head -n 1 || true)"
fi
if [ -z "$APP_EXEC" ] || [ ! -x "$APP_EXEC" ]; then
  echo "[Hermes Angel] ERROR: Could not locate executable inside ${APP_BUNDLE}" >&2
  exit 1
fi

# Vault / Ephemeral session isolation (plaintext token never written to USB!)
SESSION_TMP=""
VAULT_ACTIVE=0
VAULT_PASS=""
VAULT_FILE="${BASE_HERMES_HOME}/gateway-connection-tokens.json.vault"
PLAIN_TOKEN="${BASE_HERMES_HOME}/gateway-connection-tokens.json"
DISMISS_MARKER="${BASE_HERMES_HOME}/.vault-prompt-dismissed"
INIT_TOK_HASH=""
CLEANED_UP=0
PRESET_PASS=""

cleanup_session() {
  [ "$CLEANED_UP" -eq 1 ] && return 0
  CLEANED_UP=1
  if [ "$VAULT_ACTIVE" -eq 1 ] && [ -n "$SESSION_TMP" ]; then
    local sess_tok="${SESSION_TMP}/hermes-home/gateway-connection-tokens.json"
    if [ -f "$sess_tok" ]; then
      local after_hash
      after_hash="$(shasum -a 256 "$sess_tok" 2>/dev/null | awk '{print $1}' || true)"
      if [ -n "$after_hash" ] && [ "$after_hash" != "$INIT_TOK_HASH" ]; then
        echo "[Hermes Angel Vault] Re-encrypting refreshed login back to USB vault..."
        if ! { printf '%s\n' "$VAULT_PASS" | "$VAULT_BIN" encrypt --in "$sess_tok" --out "$VAULT_FILE" --pass-fd 0; }; then
          echo "[Hermes Angel Vault] WARNING: Failed to save refreshed login back to USB vault!" >&2
        fi
      fi
      local sz
      sz="$(wc -c < "$sess_tok" 2>/dev/null | tr -d '[:space:]' || echo 0)"
      [ "$sz" -gt 0 ] 2>/dev/null && dd if=/dev/zero of="$sess_tok" bs=1 count="$sz" conv=notrunc 2>/dev/null || true
      rm -f "$sess_tok"
    fi
    for f in "${SESSION_TMP}/hermes-home"/*.json; do
      [ -f "$f" ] || continue
      local bn
      bn="$(basename "$f")"
      [ "$bn" = "gateway-connection-tokens.json" ] && continue
      cp -f "$f" "${BASE_HERMES_HOME}/${bn}" 2>/dev/null || true
    done
    VAULT_PASS=""
    echo "[Hermes Angel Vault] Session wiped; encrypted vault remains locked on USB."
  fi
  if [ -n "$SESSION_TMP" ] && [ -d "$SESSION_TMP" ]; then
    rm -rf "$SESSION_TMP"
  fi
}

# Friendly ONE-TIME offer after first sign-in to protect the saved login
if [ "$EPHEMERAL" -eq 0 ] && [ ! -f "$VAULT_FILE" ] && [ -f "$PLAIN_TOKEN" ] && [ ! -f "$DISMISS_MARKER" ] && [ -x "$VAULT_BIN" ] && [ -t 0 ]; then
  echo "====================================================="
  echo "  HERMES ANGEL  |  Protect Your Saved Login?"
  echo "====================================================="
  echo "  Your Hermes Cloud login is saved on this USB."
  echo "  Lock it with a passphrase in case this USB is ever lost?"
  echo ""
  IFS= read -r -p "  [L] Lock with passphrase  /  [K] Keep instant launch (don't ask again): " ans </dev/tty
  case "${ans:-K}" in
    [Ll]*)
      p1="" p2=""
      while true; do
        IFS= read -r -s -p "Enter NEW vault passphrase (min 6 chars): " p1 </dev/tty; printf '\n' >/dev/tty
        [ "${#p1}" -ge 6 ] || { echo "Use at least 6 characters." >&2; continue; }
        IFS= read -r -s -p "Confirm NEW vault passphrase: " p2 </dev/tty; printf '\n' >/dev/tty
        [ "$p1" = "$p2" ] && break
        echo "Passphrases did not match. Try again." >&2
      done
      if printf '%s\n' "$p1" | "$VAULT_BIN" lock --hermes-home "$BASE_HERMES_HOME" --pass-fd 0; then
        PRESET_PASS="$p1"
      fi
      p1="" p2=""
      ;;
    [Kk]*)
      printf 'dismissed\n' > "$DISMISS_MARKER"
      ;;
  esac
fi

if [ "$EPHEMERAL" -eq 0 ] && [ -f "$VAULT_FILE" ] && [ -x "$VAULT_BIN" ]; then
  SESSION_TMP="$(mktemp -d "${USER_TMP_ROOT}/hermes-angel-vault-XXXXXX")"
  HERMES_HOME_DIR="${SESSION_TMP}/hermes-home"
  USER_DATA_DIR="$BASE_USER_DATA"
  mkdir -p -m 700 "$HERMES_HOME_DIR"
  for f in "${BASE_HERMES_HOME}"/*.json; do
    [ -f "$f" ] || continue
    bn="$(basename "$f")"
    [ "$bn" = "gateway-connection-tokens.json" ] && continue
    cp -f "$f" "${HERMES_HOME_DIR}/${bn}"
  done
  mkdir -p "${BASE_HERMES_HOME}/logs" "${BASE_HERMES_HOME}/desktop-plugins"
  ln -s "${BASE_HERMES_HOME}/logs" "${HERMES_HOME_DIR}/logs"
  ln -s "${BASE_HERMES_HOME}/desktop-plugins" "${HERMES_HOME_DIR}/desktop-plugins"
  trap cleanup_session EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM

  echo "====================================================="
  echo "  HERMES ANGEL  |  Unlock Saved Login"
  echo "====================================================="
  unlocked=0
  for attempt in 1 2 3; do
    if [ -n "$PRESET_PASS" ]; then
      VAULT_PASS="$PRESET_PASS"
      PRESET_PASS=""
    else
      IFS= read -r -s -p "Enter passphrase (attempt ${attempt}/3, or press Enter for Guest): " VAULT_PASS </dev/tty
      printf '\n' >/dev/tty
    fi
    if [ -z "$VAULT_PASS" ]; then
      rm -rf "$SESSION_TMP"
      SESSION_TMP=""
      EPHEMERAL=1
      unlocked=1
      break
    fi
    set +e
    printf '%s\n' "$VAULT_PASS" | "$VAULT_BIN" decrypt --in "$VAULT_FILE" --out "${HERMES_HOME_DIR}/gateway-connection-tokens.json" --pass-fd 0
    rc=$?
    set -e
    if [ "$rc" -eq 0 ]; then
      chmod 600 "${HERMES_HOME_DIR}/gateway-connection-tokens.json"
      INIT_TOK_HASH="$(shasum -a 256 "${HERMES_HOME_DIR}/gateway-connection-tokens.json" | awk '{print $1}')"
      VAULT_ACTIVE=1
      unlocked=1
      if [ -f "$PLAIN_TOKEN" ]; then
        echo "[Hermes Angel Vault] Cleaning up leftover plaintext token on USB..."
        sz="$(wc -c < "$PLAIN_TOKEN" 2>/dev/null | tr -d '[:space:]' || echo 0)"
        [ "$sz" -gt 0 ] 2>/dev/null && dd if=/dev/zero of="$PLAIN_TOKEN" bs=1 count="$sz" conv=notrunc 2>/dev/null || true
        rm -f "$PLAIN_TOKEN"
      fi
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
  SESSION_TMP="$(mktemp -d "${USER_TMP_ROOT}/hermes-angel-ephem-XXXXXX")"
  HERMES_HOME_DIR="${SESSION_TMP}/hermes-home"
  USER_DATA_DIR="${SESSION_TMP}/user-data"
  mkdir -p -m 700 "$HERMES_HOME_DIR" "$USER_DATA_DIR"
  printf '{"on":false,"migrated":true}\n' > "${USER_DATA_DIR}/secure-token-storage.json"
  trap cleanup_session EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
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
mkdir -p -m 700 "$HERMES_DESKTOP_TMPDIR"

echo "====================================================="
echo "  HERMES ANGEL  |  Portable Nous Hermes Light (macOS)"
echo "====================================================="
echo "  USB Root:     ${USB_ROOT}"
echo "  HERMES_HOME:  ${HERMES_HOME}"
echo "  UserData:     ${HERMES_DESKTOP_USER_DATA_DIR}"
echo "  Reports Dir:  ${ANGEL_REPORTS_DIR}"
echo "  Vault Mode:   $([ "$EPHEMERAL" -eq 1 ] && echo 'EPHEMERAL (no saved login)' || { [ "$VAULT_ACTIVE" -eq 1 ] && echo 'UNLOCKED (private 0700 session dir, auto-relocks on exit)' || echo 'Standard'; })"
echo "-----------------------------------------------------"

if [ "$VAULT_ACTIVE" -eq 1 ] || [ "$EPHEMERAL" -eq 1 ]; then
  "$APP_EXEC" "--user-data-dir=${USER_DATA_DIR}" ${PASS_ARGS[@]+"${PASS_ARGS[@]}"}
else
  exec "$APP_EXEC" "--user-data-dir=${USER_DATA_DIR}" ${PASS_ARGS[@]+"${PASS_ARGS[@]}"}
fi
