#!/usr/bin/env bash
# Hermes Angel — Portable Linux Launcher for Nous Hermes Light
# Handles exFAT noexec mounts (including spaces in mount points), missing libfuse2,
# Ubuntu 24.04 AppArmor userns restrictions, passphrase-locked RAM-only Credential Vault
# (with zenity/kdialog GUI fallback when launched from a file manager), --ephemeral mode,
# and pre-stages cua-driver, ripgrep, angel-diag, and angel-vault safely without host install.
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
  x86_64|amd64) ARCH="linux-x64"; APPIMAGE_NAME="HermesLight-x86_64.AppImage"; FUSE_ARCH_PAT="x86-64" ;;
  aarch64|arm64) ARCH="linux-arm64"; APPIMAGE_NAME="HermesLight-arm64.AppImage"; FUSE_ARCH_PAT="AArch64|aarch64" ;;
  *) echo "[Hermes Angel] Unsupported Linux architecture: $UNAME_M" >&2; exit 1 ;;
esac

APPIMAGE="${ANGEL_DIR}/bin/${ARCH}/${APPIMAGE_NAME}"
if [ ! -f "$APPIMAGE" ]; then
  echo "[Hermes Angel] ERROR: AppImage not found at ${APPIMAGE}" >&2
  exit 1
fi

EPHEMERAL=0
EXTRA_ARGS=("--no-sandbox")
for arg; do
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

# Safe private per-user runtime staging directory (prevents CWE-377 predictable /tmp hijacking)
umask 077
if [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -d "${XDG_RUNTIME_DIR}" ] && [ -O "${XDG_RUNTIME_DIR}" ] && [ -w "${XDG_RUNTIME_DIR}" ]; then
  RUNTIME_BASE="${XDG_RUNTIME_DIR}/hermes-angel-runtime"
else
  RUNTIME_BASE="/tmp/hermes-angel-runtime-${UID:-$(id -u)}"
fi
if [ -e "$RUNTIME_BASE" ] && { [ -L "$RUNTIME_BASE" ] || [ ! -d "$RUNTIME_BASE" ] || [ ! -O "$RUNTIME_BASE" ]; }; then
  RUNTIME_TMP="$(mktemp -d "/tmp/hermes-angel-runtime-XXXXXX")"
else
  mkdir -p -m 700 "$RUNTIME_BASE"
  chmod 700 "$RUNTIME_BASE"
  RUNTIME_TMP="$RUNTIME_BASE"
fi
BIN_TMP="${RUNTIME_TMP}/bin"
mkdir -p -m 700 "$BIN_TMP"

# Stage diagnostic & vault scripts with executable permissions
cp -f "${ANGEL_DIR}/diagnostics/angel-diag.sh" "${BIN_TMP}/angel-diag"
chmod 700 "${BIN_TMP}/angel-diag"
if [ -f "${ANGEL_DIR}/diagnostics/angel-rescue.sh" ]; then
  cp -f "${ANGEL_DIR}/diagnostics/angel-rescue.sh" "${BIN_TMP}/angel-rescue"
  chmod 700 "${BIN_TMP}/angel-rescue"
fi
VAULT_BIN="${BIN_TMP}/angel-vault"
if [ -f "${ANGEL_DIR}/vault/vault.sh" ]; then
  cp -f "${ANGEL_DIR}/vault/vault.sh" "$VAULT_BIN"
  chmod 700 "$VAULT_BIN"
fi

# Stage pre-bundled cua-driver & ripgrep binaries into executable temp dir (exFAT safe; version-agnostic)
CUA_SRC="$(find "${ANGEL_DIR}/tools/${ARCH}" -maxdepth 2 -type f -name 'cua-driver' 2>/dev/null | sort -r | head -n 1 || true)"
if [ -n "$CUA_SRC" ] && { [ ! -x "${BIN_TMP}/cua-driver" ] || ! cmp -s "$CUA_SRC" "${BIN_TMP}/cua-driver"; }; then
  cp -f "$CUA_SRC" "${BIN_TMP}/cua-driver"
  chmod 700 "${BIN_TMP}/cua-driver"
fi
RG_SRC="$(find "${ANGEL_DIR}/tools/${ARCH}" -maxdepth 2 -type f -name 'rg' 2>/dev/null | sort -r | head -n 1 || true)"
if [ -n "$RG_SRC" ] && { [ ! -x "${BIN_TMP}/rg" ] || ! cmp -s "$RG_SRC" "${BIN_TMP}/rg"; }; then
  cp -f "$RG_SRC" "${BIN_TMP}/rg"
  chmod 700 "${BIN_TMP}/rg"
fi

# Check whether USB is mounted noexec (space-safe via findmnt) or AppImage lacks +x
IS_NOEXEC=0
if command -v findmnt >/dev/null 2>&1; then
  if findmnt -n -o OPTIONS --target "$APPIMAGE" 2>/dev/null | tr ',' '\n' | grep -qx "noexec"; then
    IS_NOEXEC=1
  fi
fi

RUN_APPIMAGE="$APPIMAGE"
if [ ! -x "$APPIMAGE" ] || [ "$IS_NOEXEC" -eq 1 ]; then
  RUN_APPIMAGE="${RUNTIME_TMP}/${APPIMAGE_NAME}"
  if [ ! -x "$RUN_APPIMAGE" ] || [ "$(stat -c%s "$RUN_APPIMAGE" 2>/dev/null || echo 0)" != "$(stat -c%s "$APPIMAGE")" ]; then
    echo "[Hermes Angel] Staging AppImage to ${RUNTIME_TMP} (USB is mounted noexec/exFAT)..."
    cp -f "$APPIMAGE" "$RUN_APPIMAGE"
    chmod 700 "$RUN_APPIMAGE"
  fi
fi

# Detect native arch-matching FUSE2 cleanly (including Debian/openSUSE /sbin/ldconfig)
USE_EXTRACT=1
if [ -e /dev/fuse ]; then
  LDCONFIG_BIN="$(PATH="${PATH}:/sbin:/usr/sbin" command -v ldconfig 2>/dev/null || true)"
  if [ -n "$LDCONFIG_BIN" ] && "$LDCONFIG_BIN" -p 2>/dev/null | grep "libfuse\.so\.2" | grep -qE "$FUSE_ARCH_PAT"; then
    USE_EXTRACT=0
  fi
fi

# Helpers for safe TTY / GUI prompts (works when double-clicked from GUI file managers too!)
has_tty() { (: </dev/tty) 2>/dev/null; }
has_gui() { [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && { command -v zenity >/dev/null 2>&1 || command -v kdialog >/dev/null 2>&1; }; }

gui_warn() {
  local msg="$1"
  if command -v zenity >/dev/null 2>&1 && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
    zenity --warning --title="Hermes Angel" --text="$msg" 2>/dev/null || true
  elif command -v kdialog >/dev/null 2>&1 && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
    kdialog --sorry "$msg" --title "Hermes Angel" 2>/dev/null || true
  else
    echo "[Hermes Angel] $msg" >&2
  fi
}

prompt_vault_pass() {
  local attempt="$1"
  if [ ! -t 0 ] && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
    if command -v zenity >/dev/null 2>&1; then
      local out rc
      set +e
      out="$(zenity --password \
        --title="Unlock Hermes Angel (Attempt ${attempt}/3)" \
        --extra-button="Continue Without Login (Guest)" 2>/dev/null)"
      rc=$?
      set -e
      if [ "$out" = "Continue Without Login (Guest)" ]; then
        printf '__GUEST__'
        return 0
      fi
      [ "$rc" -eq 0 ] || return 1
      printf '%s' "$out"
      return 0
    elif command -v kdialog >/dev/null 2>&1; then
      local out rc
      set +e
      out="$(kdialog --password "Enter Hermes Angel vault passphrase (attempt ${attempt}/3; leave blank for Guest):" --title "Unlock Hermes Angel" 2>/dev/null)"
      rc=$?
      set -e
      [ "$rc" -eq 0 ] || return 1
      if [ -z "$out" ]; then printf '__GUEST__'; else printf '%s' "$out"; fi
      return 0
    fi
  fi
  if ! has_tty; then
    echo "[Hermes Angel] ERROR: Vault is locked, no TTY available, and neither zenity nor kdialog is installed." >&2
    return 1
  fi
  local pw=""
  IFS= read -r -s -p "Enter passphrase (attempt ${attempt}/3, or press Enter for Guest): " pw </dev/tty
  printf '\n' >/dev/tty
  if [ -z "$pw" ]; then
    printf '__GUEST__'
    return 0
  fi
  printf '%s' "$pw"
}

SESSION_TMP=""
VAULT_ACTIVE=0
VAULT_PASS=""
VAULT_FILE="${BASE_HERMES_HOME}/gateway-connection-tokens.json.vault"
PLAIN_TOKEN="${BASE_HERMES_HOME}/gateway-connection-tokens.json"
DISMISS_MARKER="${BASE_HERMES_HOME}/.vault-prompt-dismissed"
INIT_TOK_HASH=""
CLEANED_UP=0
IS_RAM_BACKED=0

RAM_BASE="/tmp"
if [ -d /dev/shm ] && [ -w /dev/shm ]; then
  RAM_BASE="/dev/shm"
  IS_RAM_BACKED=1
fi

cleanup_session() {
  [ "$CLEANED_UP" -eq 1 ] && return 0
  CLEANED_UP=1
  if [ "$VAULT_ACTIVE" -eq 1 ] && [ -n "$SESSION_TMP" ]; then
    local sess_tok="${SESSION_TMP}/hermes-home/gateway-connection-tokens.json"
    if [ -f "$sess_tok" ]; then
      local after_hash
      after_hash="$(sha256sum "$sess_tok" 2>/dev/null | awk '{print $1}' || true)"
      if [ -n "$after_hash" ] && [ "$after_hash" != "$INIT_TOK_HASH" ]; then
        echo "[Hermes Angel Vault] Re-encrypting refreshed login back to USB vault..."
        if ! { printf '%s\n' "$VAULT_PASS" | "$VAULT_BIN" encrypt --in "$sess_tok" --out "$VAULT_FILE" --pass-fd 0; }; then
          gui_warn "Could not save refreshed login back to the USB vault (check if the USB is still connected and writable)."
        fi
      fi
      local sz
      sz="$(wc -c < "$sess_tok" 2>/dev/null | tr -d '[:space:]' || echo 0)"
      [ "$sz" -gt 0 ] 2>/dev/null && dd if=/dev/zero of="$sess_tok" bs=1 count="$sz" conv=notrunc 2>/dev/null || true
      rm -f "$sess_tok"
    fi
    # Sync back non-secret config files created/updated in HERMES_HOME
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

PRESET_PASS=""

# Friendly ONE-TIME offer after first sign-in to protect the saved login
if [ "$EPHEMERAL" -eq 0 ] && [ ! -f "$VAULT_FILE" ] && [ -f "$PLAIN_TOKEN" ] && [ ! -f "$DISMISS_MARKER" ] && [ -x "$VAULT_BIN" ]; then
  if [ -t 0 ] && has_tty; then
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
  elif [ ! -t 0 ] && command -v zenity >/dev/null 2>&1 && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
    set +e
    zenity --question \
      --title="Hermes Angel — Protect Your Saved Login?" \
      --text="Your Hermes Cloud login is saved on this USB so it works on any computer.\n\nLock it with a passphrase in case this USB drive is ever lost or stolen?" \
      --ok-label="Lock with Passphrase" \
      --cancel-label="Keep Instant Launch" 2>/dev/null
    q_rc=$?
    set -e
    if [ "$q_rc" -eq 0 ]; then
      while true; do
        p1="$(zenity --password --title="Hermes Angel — Choose Passphrase (min 6 chars)" 2>/dev/null || true)"
        [ -n "$p1" ] || break
        if [ "${#p1}" -lt 6 ]; then
          gui_warn "Please use at least 6 characters."
          continue
        fi
        p2="$(zenity --password --title="Hermes Angel — Confirm Passphrase" 2>/dev/null || true)"
        if [ "$p1" = "$p2" ]; then
          if printf '%s\n' "$p1" | "$VAULT_BIN" lock --hermes-home "$BASE_HERMES_HOME" --pass-fd 0; then
            PRESET_PASS="$p1"
          fi
          p1="" p2=""
          break
        fi
        gui_warn "Passphrases did not match — please try again."
        p1="" p2=""
      done
    elif [ "$q_rc" -eq 1 ]; then
      printf 'dismissed\n' > "$DISMISS_MARKER"
    fi
  fi
fi

if [ "$EPHEMERAL" -eq 0 ] && [ -f "$VAULT_FILE" ] && [ -x "$VAULT_BIN" ]; then
  SESSION_TMP="$(mktemp -d "${RAM_BASE}/hermes-angel-vault-XXXXXX")"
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

  unlocked=0
  for attempt in 1 2 3; do
    if [ -n "$PRESET_PASS" ]; then
      VAULT_PASS="$PRESET_PASS"
      PRESET_PASS=""
    else
      VAULT_PASS="$(prompt_vault_pass "$attempt")" || { echo "[Hermes Angel] Vault unlock cancelled." >&2; exit 1; }
    fi
    if [ "$VAULT_PASS" = "__GUEST__" ]; then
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
      INIT_TOK_HASH="$(sha256sum "${HERMES_HOME_DIR}/gateway-connection-tokens.json" | awk '{print $1}')"
      VAULT_ACTIVE=1
      unlocked=1
      # Clean up any stale leftover plaintext token on USB from an unclean Windows crash
      if [ -f "$PLAIN_TOKEN" ]; then
        echo "[Hermes Angel Vault] Cleaning up leftover plaintext token on USB..."
        sz="$(wc -c < "$PLAIN_TOKEN" 2>/dev/null | tr -d '[:space:]' || echo 0)"
        [ "$sz" -gt 0 ] 2>/dev/null && dd if=/dev/zero of="$PLAIN_TOKEN" bs=1 count="$sz" conv=notrunc 2>/dev/null || true
        rm -f "$PLAIN_TOKEN"
      fi
      break
    elif [ "$rc" -eq 10 ]; then
      gui_warn "Wrong passphrase (attempt ${attempt}/3)."
    else
      gui_warn "Vault unlock error (code ${rc})."
      exit 1
    fi
  done
  if [ "$unlocked" -ne 1 ]; then
    gui_warn "Too many failed passphrase attempts."
    exit 1
  fi
fi

if [ "$EPHEMERAL" -eq 1 ]; then
  SESSION_TMP="$(mktemp -d "${RAM_BASE}/hermes-angel-ephem-XXXXXX")"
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

EXTRA_ARGS+=("--user-data-dir=${USER_DATA_DIR}")

export HERMES_HOME="$HERMES_HOME_DIR"
export HERMES_DESKTOP_USER_DATA_DIR="$USER_DATA_DIR"
export HERMES_DESKTOP_TMPDIR="${RUNTIME_TMP}/tmp"
export ANGEL_USB_ROOT="$USB_ROOT"
export ANGEL_REPORTS_DIR="$REPORTS_DIR"
export ANGEL_MODE="$( [ "$EPHEMERAL" -eq 1 ] && echo "ephemeral-linux-${ARCH}" || echo "portable-linux-${ARCH}" )"
export PATH="${BIN_TMP}:${PATH}"
mkdir -p -m 700 "$HERMES_DESKTOP_TMPDIR"

VAULT_LABEL="Standard"
if [ "$EPHEMERAL" -eq 1 ]; then
  VAULT_LABEL="EPHEMERAL (no saved login)"
elif [ "$VAULT_ACTIVE" -eq 1 ]; then
  if [ "$IS_RAM_BACKED" -eq 1 ]; then
    VAULT_LABEL="RAM-ONLY UNLOCKED (/dev/shm)"
  else
    VAULT_LABEL="UNLOCKED (private 0700 temp dir)"
  fi
fi

echo "====================================================="
echo "  HERMES ANGEL  |  Portable Nous Hermes Light (${ARCH})"
echo "====================================================="
echo "  USB Root:     ${USB_ROOT}"
echo "  HERMES_HOME:  ${HERMES_HOME}"
echo "  UserData:     ${HERMES_DESKTOP_USER_DATA_DIR}"
echo "  Reports Dir:  ${ANGEL_REPORTS_DIR}"
echo "  FUSE Mode:    $([ "$USE_EXTRACT" -eq 0 ] && echo 'Native FUSE2' || echo 'Extract-and-Run (FUSE-free)')"
echo "  Vault Mode:   ${VAULT_LABEL}"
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
