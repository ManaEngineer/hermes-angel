#!/usr/bin/env bash
# Hermes Angel — Portable Linux Launcher for Nous Hermes Light
# Handles exFAT noexec mounts, missing libfuse2, Ubuntu 24.04 AppArmor userns restrictions,
# passphrase-locked RAM-only Credential Vault, --ephemeral zero-login mode,
# and pre-stages cua-driver, ripgrep, angel-diag, and angel-vault cleanly without host install.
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

EPHEMERAL=0
EXTRA_ARGS=("--no-sandbox")
for arg in "$@"; do
  if [ "$arg" = "--safe-gpu" ]; then
    export HERMES_DESKTOP_DISABLE_GPU=1
    EXTRA_ARGS+=("--disable-gpu")
  elif [ "$arg" = "--ephemeral" ]; then
    EPHEMERAL=1
  else
    EXTRA_ARGS+=("$arg")
  fi
done

BASE_HERMES_HOME="${ANGEL_DIR}/data/hermes-home"
BASE_USER_DATA="${ANGEL_DIR}/data/user-data/${ARCH}"
REPORTS_DIR="${ANGEL_DIR}/reports"
mkdir -p "$BASE_HERMES_HOME" "$BASE_USER_DATA" "$REPORTS_DIR"

# Stage runtime executables into /tmp if USB is mounted noexec or exFAT lacks +x permissions
RUNTIME_TMP="/tmp/hermes-angel-runtime-${UID:-0}"
BIN_TMP="${RUNTIME_TMP}/bin"
mkdir -p "$RUNTIME_TMP" "$BIN_TMP"

# Stage diagnostic & vault scripts with executable permissions
cp -f "${ANGEL_DIR}/diagnostics/angel-diag.sh" "${BIN_TMP}/angel-diag"
chmod +x "${BIN_TMP}/angel-diag"
if [ -f "${ANGEL_DIR}/diagnostics/angel-rescue.sh" ]; then
  cp -f "${ANGEL_DIR}/diagnostics/angel-rescue.sh" "${BIN_TMP}/angel-rescue"
  chmod +x "${BIN_TMP}/angel-rescue"
fi
VAULT_BIN="${BIN_TMP}/angel-vault"
if [ -f "${ANGEL_DIR}/vault/vault.sh" ]; then
  cp -f "${ANGEL_DIR}/vault/vault.sh" "$VAULT_BIN"
  chmod +x "$VAULT_BIN"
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

# Prepare active HERMES_HOME & USER_DATA (Ephemeral vs RAM-only Vault vs Standard)
SESSION_TMP=""
VAULT_ACTIVE=0
VAULT_PASS=""
VAULT_FILE="${BASE_HERMES_HOME}/gateway-connection-tokens.json.vault"
INIT_TOK_HASH=""

RAM_BASE="/tmp"
if [ -d /dev/shm ] && [ -w /dev/shm ]; then
  RAM_BASE="/dev/shm"
fi

cleanup_session() {
  if [ "$VAULT_ACTIVE" -eq 1 ] && [ -n "$SESSION_TMP" ]; then
    local sess_tok="${SESSION_TMP}/hermes-home/gateway-connection-tokens.json"
    if [ -f "$sess_tok" ]; then
      local after_hash
      after_hash="$(sha256sum "$sess_tok" 2>/dev/null | awk '{print $1}' || true)"
      if [ -n "$after_hash" ] && [ "$after_hash" != "$INIT_TOK_HASH" ]; then
        echo "[Hermes Angel Vault] Re-encrypting refreshed login back to USB vault..."
        "$VAULT_BIN" encrypt --in "$sess_tok" --out "$VAULT_FILE" --pass-fd 3 3<<<"$VAULT_PASS" || true
      fi
      dd if=/dev/zero of="$sess_tok" bs=1 count="$(wc -c < "$sess_tok" 2>/dev/null || echo 0)" conv=notrunc 2>/dev/null || true
      rm -f "$sess_tok"
    fi
    # Sync back non-secret config files to USB
    for cfg in gateway-connections.json ui-preferences.json; do
      [ -f "${SESSION_TMP}/hermes-home/${cfg}" ] && cp -f "${SESSION_TMP}/hermes-home/${cfg}" "${BASE_HERMES_HOME}/${cfg}" 2>/dev/null || true
    done
    VAULT_PASS=""
    echo "[Hermes Angel Vault] RAM session wiped; encrypted vault remains locked on USB."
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
  SESSION_TMP="$(mktemp -d "${RAM_BASE}/hermes-angel-vault-XXXXXX")"
  HERMES_HOME_DIR="${SESSION_TMP}/hermes-home"
  USER_DATA_DIR="$BASE_USER_DATA"
  mkdir -p "$HERMES_HOME_DIR"
  # Copy non-secret config & link logs/plugins; decrypted token lives ONLY in RAM (/dev/shm)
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
      INIT_TOK_HASH="$(sha256sum "${HERMES_HOME_DIR}/gateway-connection-tokens.json" | awk '{print $1}')"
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
  SESSION_TMP="$(mktemp -d "${RAM_BASE}/hermes-angel-ephem-XXXXXX")"
  HERMES_HOME_DIR="${SESSION_TMP}/hermes-home"
  USER_DATA_DIR="${SESSION_TMP}/user-data"
  mkdir -p "$HERMES_HOME_DIR" "$USER_DATA_DIR"
  printf '{"on":false,"migrated":true}\n' > "${USER_DATA_DIR}/secure-token-storage.json"
  trap cleanup_session EXIT INT TERM
elif [ "$VAULT_ACTIVE" -ne 1 ]; then
  HERMES_HOME_DIR="$BASE_HERMES_HOME"
  USER_DATA_DIR="$BASE_USER_DATA"
fi

EXTRA_ARGS+=("--user-data-dir=${USER_DATA_DIR}")

export HERMES_HOME="$HERMES_HOME_DIR"
export HERMES_DESKTOP_USER_DATA_DIR="$USER_DATA_DIR"
export HERMES_DESKTOP_TMPDIR="${RUNTIME_TMP}/tmp"
export ANGEL_USB_ROOT="$USB_ROOT"
export ANGEL_REPORTS_DIR="$REPORTS_DIR"
export ANGEL_MODE="$( [ "$EPHEMERAL" -eq 1 ] && echo "ephemeral-linux-${ARCH}" || echo "portable-linux-${ARCH}" )"
export PATH="${BIN_TMP}:${PATH}"
mkdir -p "$HERMES_DESKTOP_TMPDIR"

echo "====================================================="
echo "  HERMES ANGEL  |  Portable Nous Hermes Light (${ARCH})"
echo "====================================================="
echo "  USB Root:     ${USB_ROOT}"
echo "  HERMES_HOME:  ${HERMES_HOME}"
echo "  UserData:     ${HERMES_DESKTOP_USER_DATA_DIR}"
echo "  Reports Dir:  ${ANGEL_REPORTS_DIR}"
echo "  FUSE Mode:    $([ "$USE_EXTRACT" -eq 0 ] && echo 'Native FUSE2' || echo 'Extract-and-Run (FUSE-free)')"
echo "  Vault Mode:   $([ "$EPHEMERAL" -eq 1 ] && echo 'EPHEMERAL (no saved login)' || { [ "$VAULT_ACTIVE" -eq 1 ] && echo "RAM-ONLY UNLOCKED (${RAM_BASE})" || echo 'Standard'; })"
echo "-----------------------------------------------------"

if [ "$VAULT_ACTIVE" -eq 1 ] || [ "$EPHEMERAL" -eq 1 ]; then
  if [ "$USE_EXTRACT" -eq 1 ]; then
    "$RUN_APPIMAGE" --appimage-extract-and-run "${EXTRA_ARGS[@]}"
  else
    "$RUN_APPIMAGE" "${EXTRA_ARGS[@]}"
  fi
else
  if [ "$USE_EXTRACT" -eq 1 ]; then
    exec "$RUN_APPIMAGE" --appimage-extract-and-run "${EXTRA_ARGS[@]}"
  else
    exec "$RUN_APPIMAGE" "${EXTRA_ARGS[@]}"
  fi
fi
