# Contributing to Hermes Angel

Thanks for helping improve **Hermes Angel**! Here's everything you need to test changes cleanly and keep the repository safe and reproducible.

## Ground Rules
- **Never commit upstream binaries, ISOs, or personal data:** `cache/`, `build/`, `reports/`, `*.iso`, `*.img`, `*.log`, `*.vault`, `gateway-connection-tokens.json`, and `.vault-prompt-dismissed` are gitignored. All official Nous Hermes Light binaries and tools are downloaded from [versions.json](versions.json) during build.
- **Never include real gateway tokens or customer telemetry** in PRs, logs, or issue reports.
- **Preserve strict line endings:** All tracked text files MUST use **LF** line endings except Windows batch files (`*.bat`, `*.cmd`), which MUST use **CRLF** without a UTF-8 BOM. CI enforces this automatically across both Ubuntu and Windows runners.

## Updating Upstream Hermes Light Versions
All version pins live in [versions.json](versions.json). To check or bump against Nous's official release channel manifest (`canary` or `stable`) and matching `pm/lock.json`:

```bash
python3 scripts/upstream_versions.py --check
python3 scripts/upstream_versions.py --check --write --channel canary
```

## Running Local Validation (Same Checks as CI)
```bash
# 1. Python syntax & versions.json
python3 -m py_compile scripts/upstream_versions.py scripts/download-assets.py scripts/build-portable.py scripts/generate-branding.py

# 2. POSIX bash syntax
bash -n scripts/*.sh src/launchers/Hermes-Angel-Linux.sh src/launchers/Hermes-Angel-macOS.command src/launchers/angel-diag-win.sh src/diagnostics/angel-diag.sh src/diagnostics/angel-rescue.sh src/vault/vault.sh src/live-overlay/usr/local/bin/hermes-angel src/live-overlay/usr/local/bin/hermes-angel-session-start.sh src/live-overlay/usr/local/sbin/hermes-angel-live-init.sh src/live-overlay/etc/profile.d/hermes-angel-banner.sh

# 3. Full Rescue OS + QEMU UEFI Secure Boot verification (requires Docker)
bash scripts/build-all.sh --run-qemu-test
```

On Windows, you can also verify a flashed USB stick non-destructively (preserving any saved login or encrypted vault):
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\verify-usb-native.ps1 -DiskNumber <N> -UsbDrive D:
```

## Pull Requests
1. Fork and create a focused feature/fix branch off `main`.
2. Ensure GitHub Actions CI passes cleanly.
3. Describe the platforms/modes you tested (Windows x64/ARM64, macOS, Linux, Direct-Boot Rescue OS, or QEMU OVMF).
