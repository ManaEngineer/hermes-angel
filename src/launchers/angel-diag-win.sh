#!/usr/bin/env bash
# Git Bash / WSL shim for Hermes Angel Windows Diagnostics
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PS_SCRIPT="$(cd "$SCRIPT_DIR/.." && pwd)/angel-diag.ps1"
if command -v cygpath >/dev/null 2>&1; then
  PS_SCRIPT_WIN="$(cygpath -w "$PS_SCRIPT")"
elif command -v wslpath >/dev/null 2>&1; then
  PS_SCRIPT_WIN="$(wslpath -w "$PS_SCRIPT")"
else
  PS_SCRIPT_WIN="$PS_SCRIPT"
fi
exec powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PS_SCRIPT_WIN" "$@"
